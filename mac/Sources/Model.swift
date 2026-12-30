import SwiftUI
import UserNotifications
import WebKit

/// Returns the Arabic or English text for the chosen language.
func tr(_ ar: String, _ en: String) -> String {
    UserDefaults.standard.string(forKey: "lang") == "en" ? en : ar
}

struct Line: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var vault: String
}

extension Line {
    var quotaFile: String { "quota-" + vault + ".json" }
    var usageFile: String { "we-usage-" + vault + ".json" }
}

@MainActor
final class AppModel: ObservableObject {
    @Published var lines: [Line] = []
    @Published var currentID: UUID?
    @Published var devices: [Device] = []
    @Published var stats: [String: DeviceStat] = [:]
    @Published var blocked: Set<String> = []
    @Published var names: [String: String] = [:]
    @Published var newMacs: Set<String> = []
    @Published var usage = UsageLog()
    @Published var quota: Quota?
    @Published var fetchingQuota = false
    @Published var needsLogin = false
    @Published var uptime: Int?
    @Published var speeds: [SpeedRecord] = []
    @Published var busy = false
    @Published var connected = false
    @Published var updated: Date?
    @Published var status = ""
    @Published var message: String?

    let router = RouterClient()
    let speed = SpeedTest()
    private let defaults = UserDefaults.standard
    private var queue: Task<Void, Never>?
    private var pending = 0
    private var timer: Task<Void, Never>?
    private let fetcher = WEFetcher()
    private var fetchID = UUID()
    private var lastFetch = Date.distantPast

    var line: Line? { lines.first { $0.id == currentID } ?? lines.first }
    var onlineCount: Int { devices.filter(\.online).count }
    var today: UInt64 { usage.days[UsageLog.key(Date())] ?? 0 }

    init() {
        lines = Store.read([Line].self, "lines.json") ?? []
        currentID = defaults.string(forKey: "current").flatMap(UUID.init(uuidString:))
        names = Store.read([String: String].self, "names.json") ?? [:]
        speeds = Store.read([SpeedRecord].self, "speeds.json") ?? []
        speed.finished = { [weak self] down, up, ping in
            guard let self else { return }
            self.speeds.insert(SpeedRecord(date: Date(), down: down ?? 0, up: up ?? 0, ping: ping ?? 0), at: 0)
            self.speeds = Array(self.speeds.prefix(30))
            Store.write(self.speeds, "speeds.json")
        }
        loadUsage()
        if let line, WELogin(vault: line.vault).saved != nil { DispatchQueue.main.async { self.refreshQuota() } }
        timer = Task { [weak self] in
            var last = Date.distantPast
            while !Task.isCancelled {
                guard let self else { return }
                let every = self.defaults.object(forKey: "interval") as? Int ?? 60
                if every > 0, Date().timeIntervalSince(last) >= Double(every) {
                    last = Date()
                    self.refresh()
                }
                // WE updates its figures slowly, so twice an hour is enough.
                if self.quota != nil, Date().timeIntervalSince(self.lastFetch) >= 1800 {
                    self.refreshQuota()
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    func name(_ device: Device) -> String { names[device.mac] ?? device.name }

    func rename(_ mac: String, _ value: String) {
        let clean = value.trimmingCharacters(in: .whitespaces)
        names[mac] = clean.isEmpty ? nil : clean
        Store.write(names, "names.json")
    }

    private func persist() {
        Store.write(lines, "lines.json")
        defaults.set(currentID?.uuidString, forKey: "current")
    }

    /// Router requests run one at a time, so a refresh never mixes with a change.
    private func enqueue(_ work: @escaping () async -> Void) {
        let previous = queue
        pending += 1
        busy = true
        queue = Task {
            await previous?.value
            await work()
            pending -= 1
            busy = pending > 0
        }
    }

    /// Runs a change the user asked for, then reloads.
    func run(_ work: @escaping () async throws -> Void) {
        enqueue {
            do {
                try await work()
            } catch {
                self.message = error.localizedDescription
                return
            }
            try? await self.reload()
        }
    }

    // MARK: Accounts

    func addLine(name: String, password: String) {
        let vault = UUID().uuidString
        Vault.save(password, vault)
        let new = Line(name: name, vault: vault)
        lines.append(new)
        select(new)
    }

    func select(_ new: Line) {
        currentID = new.id
        persist()
        devices = []; stats = [:]; blocked = []; newMacs = []
        stopFetching(); needsLogin = false; lastFetch = .distantPast; uptime = nil; updated = nil; connected = false; status = ""
        loadUsage()
        refresh(manual: true)
        if quota != nil || WELogin(vault: new.vault).saved != nil { refreshQuota() }
    }

    func delete(_ old: Line) {
        Vault.delete(old.vault)
        stopFetching()
        WELogin(vault: old.vault).delete()
        try? FileManager.default.removeItem(at: Store.folder.appendingPathComponent(old.quotaFile))
        Task { try? await WKWebsiteDataStore.remove(forIdentifier: old.id) }
        TrustDelegate.forget(old.vault)
        defaults.removeObject(forKey: "failed-" + old.vault)
        lines.removeAll { $0.id == old.id }
        if let next = lines.first { select(next) }
        else { currentID = nil; devices = []; persist() }
    }

    func updatePassword(_ value: String) {
        guard let line else { return }
        Vault.save(value, line.vault)
        refresh(manual: true)
    }

    func trustRouter() {
        guard let line else { return }
        TrustDelegate.forget(line.vault)
        refresh(manual: true)
    }

    // MARK: Router

    /// Automatic sign-in stops after a rejected password, so the router never locks itself.
    func refresh(manual: Bool = false) {
        guard let line, manual || pending == 0 else { return }
        let failedKey = "failed-" + line.vault
        if !manual && defaults.bool(forKey: failedKey) { return }
        enqueue {
            guard self.line?.id == line.id else { return }
            await self.router.use(password: Vault.load(line.vault) ?? "", account: line.vault)
            do {
                try await self.reload()
                self.defaults.set(false, forKey: failedKey)
            } catch {
                self.connected = false
                if error is URLError {
                    self.status = tr("الراوتر مش موجود على الشبكة دي", "The router is not on this network")
                } else if error is CertificateChanged {
                    self.status = error.localizedDescription
                } else {
                    self.defaults.set(true, forKey: failedKey)
                    self.status = tr("مقدرتش أدخل الراوتر. راجع الباسورد من الإعدادات",
                                     "Can't sign in. Check the password in Settings")
                }
                if manual { self.message = self.status }
            }
        }
    }

    private func reload() async throws {
        guard let line else { return }
        let list = try await router.devices()
        let blockedList = try await router.blockedMacs()
        let details = await router.deviceStats()
        let up = await router.uptime()
        guard self.line?.id == line.id else { return }
        devices = list
        blocked = blockedList
        stats = details
        uptime = up
        connected = true
        status = ""
        updated = Date()
        noticeNewDevices(line)
    }

    private func loadUsage() {
        usage = line.flatMap { Store.read(UsageLog.self, $0.usageFile) } ?? UsageLog()
        quota = line.flatMap { Store.read(Quota.self, $0.quotaFile) }
    }

    // MARK: WE account

    func refreshQuota(manual: Bool = false) {
        guard let line, !fetchingQuota else { return }
        if manual { defaults.removeObject(forKey: WELogin(vault: line.vault).failedKey) }
        needsLogin = false
        fetchingQuota = true
        lastFetch = Date()
        let id = UUID()
        fetchID = id
        fetcher.start(storeID: line.id, vault: line.vault) { [weak self] quota in
            self?.received(quota, for: line)
        }
        Task {
            try? await Task.sleep(for: .seconds(45))
            guard fetchID == id, fetchingQuota else { return }
            stopFetching()
            needsLogin = true
        }
    }

    func stopFetching() {
        fetcher.stop()
        fetchingQuota = false
        fetchID = UUID()
    }

    func received(_ new: Quota, for target: Line) {
        guard lines.contains(target) else { return }
        var log = Store.read(UsageLog.self, target.usageFile) ?? UsageLog()
        log.add(used: new.used)
        Store.write(log, target.usageFile)
        Store.write(new, target.quotaFile)
        guard target.id == line?.id else { return }
        usage = log
        quota = new
        needsLogin = false
        stopFetching()
    }

    /// New sign-in details: drop the old WE session first.
    func saveWELogin(user: String, password: String) {
        guard let line else { return }
        stopFetching()
        WELogin(vault: line.vault).save(user: user, password: password)
        Task {
            await WKWebsiteDataStore(forIdentifier: line.id)
                .removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
            refreshQuota(manual: true)
        }
    }

    private func noticeNewDevices(_ line: Line) {
        let file = "known-" + line.vault + ".json"
        let saved = Store.read(Set<String>.self, file)
        let current = Set(devices.map(\.mac))
        if let saved {
            let fresh = current.subtracting(saved)
            newMacs.formUnion(fresh)
            if defaults.object(forKey: "notify") as? Bool ?? true {
                for device in devices where fresh.contains(device.mac) { notify(device) }
            }
        }
        Store.write((saved ?? []).union(current), file)
    }

    private func notify(_ device: Device) {
        let content = UNMutableNotificationContent()
        content.title = tr("جهاز جديد على الشبكة", "New device on your network")
        content.body = "\(name(device)) • \(device.IpAddr)"
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: device.mac, content: content, trigger: nil))
    }

    func askNotifications() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
}
