import SwiftUI

struct DeviceItem: Identifiable {
    let id: String
    let mac: String
    let name: String
    let ip: String?
    let online: Bool
}

struct DevicesView: View {
    @EnvironmentObject var model: AppModel
    @State private var search = ""
    @State private var filter = 0
    @State private var renaming: String?
    @State private var newName = ""
    @State private var blocking: String?

    private var items: [DeviceItem] {
        var list = model.devices.map {
            DeviceItem(id: $0.id, mac: $0.mac, name: model.name($0), ip: $0.IpAddr, online: $0.online)
        }
        for mac in model.blocked.subtracting(model.devices.map(\.mac)).sorted() {
            list.append(DeviceItem(id: mac, mac: mac, name: model.names[mac] ?? tr("جهاز محظور", "Blocked device"),
                                   ip: nil, online: false))
        }
        return list.filter { item in
            (filter == 0 || (filter == 1 && item.online) || (filter == 2 && model.blocked.contains(item.mac))) &&
            (search.isEmpty || "\(item.name) \(item.ip ?? "") \(item.mac)".localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        Page(title: tr("الأجهزة", "Devices")) {
            HStack {
                Field(title: tr("دوّر بالاسم أو IP أو MAC", "Search name, IP or MAC"), text: $search)
                Picker("", selection: $filter) {
                    Text(tr("الكل", "All")).tag(0)
                    Text(tr("متصل", "Online")).tag(1)
                    Text(tr("محظور", "Blocked")).tag(2)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
            }
            ForEach(items) { item in row(item) }
        }
        .alert(tr("اسم الجهاز", "Device name"), isPresented: Binding(
            get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(tr("مثلاً: موبايل ماما", "e.g. Mum's phone"), text: $newName)
            Button(tr("حفظ", "Save")) { if let mac = renaming { model.rename(mac, newName) } }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        }
        .confirmationDialog(tr("اتأكد إنه مش الماك ده أو موبايلك", "Make sure it is not this Mac or your phone"),
                            isPresented: Binding(get: { blocking != nil }, set: { if !$0 { blocking = nil } })) {
            Button(tr("حظر الجهاز", "Block device"), role: .destructive) {
                if let mac = blocking { model.run { try await model.router.block(mac) } }
            }
        } message: { Text(blocking ?? "") }
    }

    private func row(_ item: DeviceItem) -> some View {
        let isBlocked = model.blocked.contains(item.mac)
        let stat = model.stats[item.mac]
        return HStack(spacing: 14) {
            Image(systemName: isBlocked ? "hand.raised.fill" : stat?.port.hasPrefix("LAN") == true ? "cable.connector" : "iphone")
                .font(.title2)
                .foregroundStyle(isBlocked ? Color.red : item.online ? .green : .gray)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(item.name).font(.headline)
                    if model.newMacs.contains(item.mac) {
                        Text(tr("جديد", "New")).font(.caption2.bold())
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Theme.accent, in: Capsule())
                    }
                }
                Text([item.ip, item.mac].compactMap { $0 }.joined(separator: " • "))
                    .font(.caption.monospaced()).foregroundStyle(.secondary)
                    .textSelection(.enabled)
                if item.online, let text = details(stat), !text.isEmpty {
                    Text(text).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if item.online { SignalView(stat: stat) }
            Button(tr("سمّي", "Rename")) {
                newName = model.names[item.mac] ?? ""
                renaming = item.mac
            }
            Button(isBlocked ? tr("فك الحظر", "Unblock") : tr("حظر", "Block")) {
                if isBlocked { model.run { try await model.router.unblock(item.mac) } }
                else { blocking = item.mac }
            }
            .tint(isBlocked ? .green : .red)
            .disabled(model.busy)
        }
        .card()
    }

    private func details(_ stat: DeviceStat?) -> String? {
        guard let stat else { return nil }
        var parts: [String] = []
        if stat.port == "SSID1" { parts.append("2.4GHz") }
        if stat.port == "SSID5" { parts.append("5GHz") }
        if stat.port.hasPrefix("LAN") { parts.append(tr("سلك", "Cable")) }
        if let speed = stat.speed { parts.append("\(speed) Mbps") }
        if let minutes = stat.minutes { parts.append(tr("متصل من ", "Connected for ") + duration(minutes)) }
        return parts.joined(separator: " • ")
    }
}
