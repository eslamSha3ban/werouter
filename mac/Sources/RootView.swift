import SwiftUI

enum Panel: String, CaseIterable, Identifiable {
    case home, devices, usage, speed, settings
    var id: String { rawValue }
    var title: String {
        switch self {
        case .home: return tr("الرئيسية", "Home")
        case .devices: return tr("الأجهزة", "Devices")
        case .usage: return tr("الاستهلاك", "Usage")
        case .speed: return tr("السرعة", "Speed")
        case .settings: return tr("الإعدادات", "Settings")
        }
    }
    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .devices: return "laptopcomputer.and.iphone"
        case .usage: return "chart.bar.fill"
        case .speed: return "speedometer"
        case .settings: return "slider.horizontal.3"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updater: Updater
    @State private var section = Panel.home
    @State private var adding = false

    var body: some View {
        ZStack {
            Backdrop()
            if model.lines.isEmpty {
                AddLineView().frame(maxWidth: 420)
            } else {
                HStack(spacing: 0) {
                    sidebar
                    page.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            if updater.busy {
                VStack(spacing: 12) {
                    ProgressView()
                    Text(updater.message)
                }
                .padding(28)
                .glass(RoundedRectangle(cornerRadius: 20))
            }
        }
        .sheet(isPresented: $adding) {
            AddLineView().frame(width: 420, height: 460).background(Backdrop())
        }
        .alert("WE Router", isPresented: Binding(get: { model.message != nil },
                                                  set: { if !$0 { model.message = nil } })) {
            Button(tr("تمام", "OK"), role: .cancel) {}
        } message: { Text(model.message ?? "") }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            Spacer().frame(height: 24)
            ForEach(Panel.allCases) { item in
                Button { section = item } label: {
                    Label(item.title, systemImage: item.icon)
                        .font(.system(size: 14, weight: .medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(section == item ? Theme.accent.opacity(0.35) : .clear,
                                    in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            if updater.available != nil {
                Button(tr("ثبّت التحديث", "Install update"), systemImage: "arrow.down.circle.fill") {
                    Task { await updater.install() }
                }
                .buttonStyle(.borderedProminent)
            }
            Menu {
                ForEach(model.lines) { line in
                    Button(line.name) { model.select(line) }
                }
                Divider()
                Button(tr("إضافة راوتر", "Add router")) { adding = true }
            } label: {
                Label(model.line?.name ?? "", systemImage: "wifi.router")
            }
            HStack(spacing: 6) {
                if model.busy { ProgressView().controlSize(.small) }
                else { Circle().fill(model.connected ? .green : .gray).frame(width: 8, height: 8) }
                Text(model.connected ? tr("متصل", "Connected") : tr("غير متصل", "Not connected"))
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button { model.refresh(manual: true) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 190)
        .frame(maxHeight: .infinity)
        .background(.black.opacity(0.25))
    }

    @ViewBuilder
    private var page: some View {
        switch section {
        case .home: HomeView()
        case .devices: DevicesView()
        case .usage: UsageView()
        case .speed: SpeedView(test: model.speed)
        case .settings: SettingsView()
        }
    }
}

struct AddLineView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var password = ""

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "wifi.router.fill")
                .font(.system(size: 46))
                .frame(width: 104, height: 104)
                .glass(Circle())
            Text(tr("إضافة راوتر", "Add router")).font(.largeTitle.bold())
            Field(title: tr("اسم الراوتر (البيت، الشغل...)", "Router name (Home, Work...)"), text: $name)
            Field(title: tr("باسورد الراوتر", "Router password"), text: $password, secret: true)
            Button(tr("حفظ", "Save")) {
                model.addLine(name: name.isEmpty ? tr("البيت", "Home") : name, password: password)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(password.isEmpty)
            if !model.lines.isEmpty {
                Button(tr("إلغاء", "Cancel")) { dismiss() }
            }
        }
        .padding(32)
    }
}

struct HomeView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Page(title: model.line?.name ?? "WE Router") {
            if !model.status.isEmpty {
                Label(model.status, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .card()
            }
            HStack(spacing: 14) {
                Stat(title: tr("متصل", "Online"), value: "\(model.onlineCount)", icon: "wifi", color: .green)
                Stat(title: tr("محظور", "Blocked"), value: "\(model.blocked.count)", icon: "hand.raised.fill", color: .red)
                Stat(title: tr("استهلاك النهارده", "Used today"), value: bytesText(model.today), icon: "arrow.down.circle.fill")
                Stat(title: tr("متبقي في الباقة", "Plan left"),
                     value: model.quota.map { String(format: "%.1f GB", $0.remain) } ?? "—", icon: "chart.pie.fill", color: .cyan)
            }
            Card(title: tr("متصلين دلوقتي", "Online now"), icon: "dot.radiowaves.left.and.right") {
                if model.onlineCount == 0 {
                    Text(tr("مفيش أجهزة لسه", "No devices yet")).foregroundStyle(.secondary)
                }
                ForEach(model.devices.filter(\.online)) { device in
                    HStack {
                        Image(systemName: "circle.fill").font(.system(size: 7)).foregroundStyle(.green)
                        Text(model.name(device))
                        Spacer()
                        SignalView(stat: model.stats[device.mac])
                        Text(device.IpAddr).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                }
            }
            if let seconds = model.uptime {
                Text(tr("الراوتر شغال من", "Router up for") + " " + duration(seconds / 60))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

func duration(_ minutes: Int) -> String {
    let days = minutes / 1440, hours = minutes % 1440 / 60, rest = minutes % 60
    if days > 0 { return tr("\(days) يوم و\(hours) ساعة", "\(days)d \(hours)h") }
    if hours > 0 { return tr("\(hours) ساعة و\(rest) دقيقة", "\(hours)h \(rest)m") }
    return tr("\(rest) دقيقة", "\(rest)m")
}

struct SignalView: View {
    let stat: DeviceStat?

    var body: some View {
        if let signal = stat?.signal {
            Label(signal >= -60 ? tr("ممتازة", "Great") : signal >= -72 ? tr("كويسة", "Good") : tr("ضعيفة", "Weak"),
                  systemImage: "wifi")
                .font(.caption)
                .foregroundStyle(signal >= -60 ? .green : signal >= -72 ? .yellow : .red)
                .help("\(signal) dBm")
        }
    }
}
