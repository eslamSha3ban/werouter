import Foundation
import JavaScriptCore
import CryptoKit
import Security

struct Device: Decodable, Identifiable {
    let HostName: String?
    let IpAddr: String
    let MacAddr: String
    let DevStatus: String
    var id: String { MacAddr + IpAddr }
    var mac: String { MacAddr.lowercased() }
    var online: Bool { DevStatus == "Online" }
    var name: String {
        guard let n = HostName, !n.isEmpty, n != "--" else { return tr("جهاز غير معروف", "Unknown device") }
        return n
    }
}

struct RouterError: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

/// Accepts the router's self-signed certificate, for the router address only, and remembers it.
/// A different certificate later (another network using the same address) is refused, so the
/// password is never sent to a stranger's router.
final class TrustDelegate: NSObject, URLSessionDelegate, URLSessionTaskDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var account = "admin"
    private var changed = false

    func use(_ account: String) { lock.withLock { self.account = account; changed = false } }
    var certificateChanged: Bool { lock.withLock { changed } }

    static func forget(_ account: String) { UserDefaults.standard.removeObject(forKey: "cert-" + account) }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.host == "192.168.1.1",
              let trust = challenge.protectionSpace.serverTrust,
              let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first
        else { completionHandler(.performDefaultHandling, nil); return }
        let print = SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02x", $0) }.joined()
        let key = "cert-" + lock.withLock { account }
        if let known = UserDefaults.standard.string(forKey: key), known != print {
            lock.withLock { changed = true }
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        UserDefaults.standard.set(print, forKey: key)
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

actor RouterClient {
    private let host = "https://192.168.1.1"
    private let igd = "InternetGatewayDevice."
    private let macDir = "/html/bbsp/wlanmacfilter/"
    private let macFile = "RequestFile=html/bbsp/wlanmacfilter/wlanmacfilter.asp"
    private var cookies: [String: String] = [:]
    private var password = ""
    private var account = "admin"
    private let session: URLSession
    private let trust = TrustDelegate()

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.httpMaximumConnectionsPerHost = 1
        config.timeoutIntervalForRequest = 15
        session = URLSession(configuration: config, delegate: trust, delegateQueue: nil)
    }

    func use(password: String, account: String) {
        self.password = password
        self.account = account
        trust.use(account)
        cookies = [:]
    }

    // MARK: HTTP

    private func post(_ path: String, _ form: [(String, String)] = []) async throws -> String {
        var request = URLRequest(url: URL(string: host + path)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(host + String(path.split(separator: "?")[0]), forHTTPHeaderField: "Referer")
        request.setValue(cookies.map { "\($0.key)=\($0.value)" }.joined(separator: "; "),
                         forHTTPHeaderField: "Cookie")
        if !form.isEmpty { request.httpBody = Data(encode(form).utf8) }

        let data: Data, response: URLResponse
        do { (data, response) = try await session.data(for: request) }
        catch {
            if trust.certificateChanged { throw CertificateChanged() }
            throw error
        }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw RouterError(tr("الراوتر رفض الطلب", "The router rejected the request"))
        }
        let headers = http.allHeaderFields as? [String: String] ?? [:]
        for c in HTTPCookie.cookies(withResponseHeaderFields: headers, for: request.url!) {
            cookies[c.name] = c.value
        }
        return String(decoding: data, as: UTF8.self)
    }

    private func encode(_ form: [(String, String)]) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return form.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&")
    }

    private func login() async throws {
        cookies = ["Cookie": "body:Language:english:id=-1"]
        let raw = try await post("/asp/GetRandCount.asp")
        let token = raw.filter { $0.isHexDigit }
        _ = try await post("/login.cgi", [
            ("UserName", "admin"),
            ("PassWord", Data(password.utf8).base64EncodedString()),
            ("Language", "english"),
            ("x.X_HW_Token", token)
        ])
    }

    private func page(_ path: String) async throws -> (text: String, token: String) {
        let text = try await post(path)
        guard let tag = matches(text, "<input[^>]*onttoken[^>]*>").first?.first,
              let value = matches(tag, "value=[\"']([^\"']+)").first, value.count > 1
        else { throw RouterError(tr("تعذر فتح الإعدادات. اتأكد من الباسورد", "Can't open settings. Check the password")) }
        return (text, value[1])
    }

    // MARK: Parsing

    private func matches(_ text: String, _ pattern: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { i in
                m.range(at: i).location == NSNotFound ? "" : ns.substring(with: m.range(at: i))
            }
        }
    }

    private func unhex(_ text: String) -> String {
        var result = text
        for m in matches(text, "\\\\x([0-9a-f]{2})") {
            if let code = UInt8(m[1], radix: 16) {
                result = result.replacingOccurrences(of: m[0], with: String(UnicodeScalar(code)))
            }
        }
        return result
    }

    private func args(_ text: String, _ name: String) -> [[String]] {
        matches(text, "new \(name)\\(([^)]*)\\)").map { m in
            matches(m[1], "\"([^\"]*)\"").map { unhex($0[1]) }
        }
    }

    // MARK: Devices

    func devices() async throws -> [Device] {
        try await login()
        let text = try await post("/html/bbsp/common/GetLanUserDevInfo.asp")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.hasPrefix("<"), let js = JSContext() else {
            throw RouterError(tr("فشل تسجيل الدخول. متكررش المحاولة كتير", "Sign-in failed. Don't retry too many times"))
        }
        js.evaluateScript(text)
        guard let json = js.evaluateScript("JSON.stringify(UserDevinfo.filter(Boolean))")?.toString(),
              let list = try? JSONDecoder().decode([Device].self, from: Data(json.utf8))
        else { throw RouterError(tr("تعذر قراءة الأجهزة", "Can't read the devices")) }
        return list.sorted { $0.online && !$1.online }
    }

    private func macPage() async throws -> (text: String, token: String) {
        try await page(macDir + "wlanmacfilter.asp")
    }

    func blockedMacs() async throws -> Set<String> {
        let f = try await macPage()
        return Set(args(f.text, "stMacFilter").filter { $0.count > 3 }.map { $0[3].lowercased() })
    }

    func block(_ mac: String) async throws {
        try await login()
        var f = try await macPage()
        let policies = args(f.text, "stAttachConf").compactMap { $0.count > 1 ? $0[1] : nil }
        guard !policies.isEmpty, policies.allSatisfy({ $0 == "0" }) else {
            throw RouterError(tr("الفلتر مش Blacklist، مغيرتش حاجة", "Filter is not in Blacklist mode, nothing changed"))
        }
        for ssid in ["SSID-1", "SSID-5"] {
            f = try await macPage()
            _ = try await post(macDir + "add.cgi?x=\(igd)X_HW_Security.WLANMacFilter&" + macFile, [
                ("x.SourceMACAddress", mac), ("x.SSIDName", ssid),
                ("x.Enable", "1"), ("x.X_HW_Token", f.token)
            ])
        }
        f = try await macPage()
        _ = try await post(macDir + "set.cgi?x=\(igd)X_HW_Security&" + macFile,
                           [("x.WlanMacFilterRight", "1"), ("x.X_HW_Token", f.token)])
    }

    func unblock(_ mac: String) async throws {
        try await login()
        let f = try await macPage()
        var form = args(f.text, "stMacFilter")
            .filter { $0.count > 3 && $0[3].lowercased() == mac }
            .map { ($0[0], "") }
        form.append(("x.X_HW_Token", f.token))
        _ = try await post(macDir + "del.cgi?" + macFile, form)
    }

    // MARK: Details (read only, call right after devices() while signed in)

    private func details(_ path: String) async -> String? {
        guard let text = try? await post(path), !text.contains("Waiting...") else { return nil }
        return text
    }

    /// Signal, link speed, port and connection time for each device.
    func deviceStats() async -> [String: DeviceStat] {
        guard let text = await details("/html/bbsp/userdevinfo/userdetdevinfo.asp") else { return [:] }
        var result: [String: DeviceStat] = [:]
        for a in args(text, "USERDev") where a.count >= 12 {
            let time = a[8].split(separator: ":").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            result[a[2].lowercased()] = DeviceStat(
                port: a[3].uppercased(),
                minutes: time.count == 2 ? time[0] * 60 + time[1] : nil,
                signal: Int(a[10]).flatMap { (-100 ... -1).contains($0) ? $0 : nil },
                speed: Int(a[11]).flatMap { $0 > 0 ? $0 : nil })
        }
        return result
    }

    /// Total bytes through the internet connection since it came up.
    func wanBytes() async -> (down: UInt64, up: UInt64)? {
        guard let text = await details("/html/bbsp/waninfo/waninfo.asp") else { return nil }
        var best: (down: UInt64, up: UInt64)?
        for a in args(text, "WANStats") where a.count >= 7 {
            guard let down = UInt64(a[6]), let up = UInt64(a[2]) else { continue }
            if best == nil || down + up > best!.down + best!.up { best = (down, up) }
        }
        return best
    }

    func uptime() async -> Int? {
        guard let text = await details("/html/ssmp/deviceinfo/deviceinfo.asp") else { return nil }
        return matches(text, "uptime\\s*=\\s*'(\\d+)'").first.flatMap { $0.count > 1 ? Int($0[1]) : nil }
    }

    func reboot() async throws {
        try await login()
        let f = try await page("/html/ssmp/reset/reset.asp")
        do {
            _ = try await post("/html/ssmp/reset/set.cgi?x=\(igd)X_HW_DEBUG.SMP.DM.ResetBoard&RequestFile=html/ssmp/reset/reset.asp",
                               [("x.X_HW_Token", f.token)])
        } catch let error as URLError where error.code == .networkConnectionLost || error.code == .timedOut {
            // The router goes down while answering.
        }
    }

    // MARK: Settings

    /// Changes one band (1 = 2.4 GHz, 5 = 5 GHz) or both in one request.
    func setWifi(bands: [Int], name: String?, password key: String?) async throws {
        try await login()
        let f = try await page("/html/amp/wlanbasic/WlanBasic.asp?2G")
        let base = igd + "LANDevice.1.WLANConfiguration."
        let usesPassphrase = !matches(f.text, "kppUsedFlag\\s*=\\s*['\"]1['\"]").isEmpty
        var query: [String] = []
        var form: [(String, String)] = []
        for band in bands {
            let (s, k) = band == 1 ? ("y", "k") : ("u", "l")
            if let name {
                query.append("\(s)=\(base)\(band)")
                form.append(("\(s).SSID", name))
            }
            if let key {
                query.append("\(k)=\(base)\(band).PreSharedKey.1")
                form.append(("\(k).PreSharedKey", key))
                if usesPassphrase { form.append(("\(k).KeyPassphrase", key)) }
            }
        }
        guard !query.isEmpty else { return }
        form.append(("x.X_HW_Token", f.token))
        query.append("RequestFile=html/amp/wlanbasic/WlanBasic.asp")
        do {
            _ = try await post("/html/amp/wlanbasic/set.cgi?" + query.joined(separator: "&"), form)
        } catch let error as URLError where error.code == .networkConnectionLost || error.code == .timedOut {
            // The router drops Wi-Fi while applying the change.
        }
    }

    func setRouterPassword(_ value: String) async throws {
        try await login()
        let file = "/html/ssmp/accoutcfg/accountadmin.asp"
        let f = try await page(file)
        guard let user = args(f.text, "stModifyUserInfo").first(where: { $0.count > 1 && $0[1] == "admin" })
        else { throw RouterError(tr("مستخدم admin مش موجود", "admin user not found")) }
        let reply = unhex(try await post(
            "/html/ssmp/accoutcfg/setajax.cgi?x=\(user[0])&RequestFile=html/ssmp/accoutcfg/accountadmin.asp",
            [("x.OldPassword", password), ("x.Password", value), ("x.X_HW_Token", f.token)]))
        guard !matches(reply, "result[\"']?\\s*:\\s*[\"']?0\\b").isEmpty else {
            throw RouterError(tr("الراوتر رفض الباسورد الجديد", "The router rejected the new password"))
        }
        password = value
        Vault.save(value, account)
    }

    func setLine(user: String, secret: String) async throws {
        try await login()
        let info = unhex(try await post("/html/bbsp/common/wan_list_info.asp"))
        let found = Set(matches(info, "InternetGatewayDevice\\.WANDevice\\.\\d+\\.WANConnectionDevice\\.\\d+\\.WANPPPConnection\\.\\d+").map { $0[0] })
        guard found.count == 1, let domain = found.first else {
            throw RouterError(tr("مش قادر أحدد اتصال PPPoE، مغيرتش حاجة", "Can't identify the PPPoE connection, nothing changed"))
        }
        let f = try await page("/html/bbsp/wan/wan.asp")
        let full = user.contains("@") ? user : user + "@tedata.net.eg"
        _ = try await post("/html/bbsp/wan/set.cgi?y=\(domain)&RequestFile=html/bbsp/wan/wan.asp",
                           [("y.Username", full), ("y.Password", secret), ("x.X_HW_Token", f.token)])
    }
}

struct DeviceStat {
    let port: String
    let minutes: Int?
    let signal: Int?
    let speed: Int?
}

struct CertificateChanged: LocalizedError {
    var errorDescription: String? {
        tr("شهادة الراوتر اتغيرت. لو انت على شبكة بيتك وغيرت الراوتر أو عملتله ريستور، دوس «ثق في الراوتر» من الإعدادات",
           "The router certificate changed. If this is your home network and you reset or replaced the router, press Trust router in Settings")
    }
}

/// Secrets live in files only this user can read. The Mac build has no fixed signature,
/// so the Keychain would ask for permission after every update.
enum Vault {
    private static func file(_ account: String) -> URL { Store.folder.appendingPathComponent(account) }
    static func save(_ value: String, _ account: String) {
        FileManager.default.createFile(atPath: file(account).path, contents: Data(value.utf8),
                                       attributes: [.posixPermissions: 0o600])
    }
    static func load(_ account: String) -> String? { try? String(contentsOf: file(account), encoding: .utf8) }
    static func delete(_ account: String) { try? FileManager.default.removeItem(at: file(account)) }
}
