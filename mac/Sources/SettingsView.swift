import CoreImage.CIFilterBuiltins
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updater: Updater
    @AppStorage("lang") private var lang = "ar"
    @AppStorage("interval") private var interval = 60
    @AppStorage("notify") private var notify = true
    @State private var band = 0
    @State private var ssid = ""
    @State private var wifi = ""
    @State private var routerPass = ""
    @State private var lineUser = ""
    @State private var linePass = ""
    @State private var savedPass = ""
    @State private var qrName = ""
    @State private var qrPass = ""
    @State private var confirmLine = false
    @State private var confirmWifi = false
    @State private var confirmDelete = false
    @State private var confirmReboot = false

    private var wifiValid: Bool {
        (!ssid.isEmpty || !wifi.isEmpty) && ssid.utf8.count <= 32 &&
        (wifi.isEmpty || (8...63).contains(wifi.count))
    }

    var body: some View {
        Page(title: tr("الإعدادات", "Settings")) {
            appCard
            wifiCard
            qrCard
            routerCard
            lineCard
            toolsCard
        }
        .onAppear {
            qrName = Vault.load("qr-name") ?? ""
            qrPass = Vault.load("qr-pass") ?? ""
        }
    }

    private var appCard: some View {
        Card(title: tr("التطبيق", "App"), icon: "gearshape") {
            Picker(tr("اللغة", "Language"), selection: $lang) {
                Text("العربية").tag("ar")
                Text("English").tag("en")
            }
            Picker(tr("تحديث البيانات", "Refresh every"), selection: $interval) {
                Text(tr("30 ثانية", "30 seconds")).tag(30)
                Text(tr("دقيقة", "1 minute")).tag(60)
                Text(tr("5 دقايق", "5 minutes")).tag(300)
                Text(tr("يدوي", "Manual")).tag(0)
            }
            Toggle(tr("نبّهني لما جهاز جديد يدخل", "Notify me about new devices"), isOn: $notify)
            HStack {
                Text(tr("النسخة", "Build") + " \(updater.current)")
                Spacer()
                if !updater.message.isEmpty { Text(updater.message).font(.caption).foregroundStyle(.secondary) }
                Button(tr("دوّر على تحديث", "Check for updates")) { Task { await updater.check(manual: true) } }
                if updater.available != nil {
                    Button(tr("ثبّت", "Install")) { Task { await updater.install() } }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private var qrCard: some View {
        Card(title: tr("QR للضيوف", "Guest QR code"), icon: "qrcode") {
            Text(tr("اكتب اسم وباسورد الشبكة، والضيف يصور الكود بالكاميرا ويدخل",
                    "Enter the network name and password; guests scan it with their camera"))
                .font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 16) {
                VStack {
                    Field(title: tr("اسم الشبكة", "Network name"), text: $qrName)
                    Field(title: tr("الباسورد", "Password"), text: $qrPass, secret: true)
                    Button(tr("احفظ", "Save")) {
                        Vault.save(qrName, "qr-name")
                        Vault.save(qrPass, "qr-pass")
                    }
                }
                if !qrName.isEmpty, qrPass.count >= 8, let image = qrImage {
                    Image(nsImage: image)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 150, height: 150)
                        .padding(8)
                        .background(.white, in: RoundedRectangle(cornerRadius: 12))
                }
            }
        }
    }

    private var qrImage: NSImage? {
        func escape(_ text: String) -> String {
            var result = ""
            for c in text {
                if "\\;,:\"".contains(c) { result.append("\\") }
                result.append(c)
            }
            return result
        }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data("WIFI:T:WPA;S:\(escape(qrName));P:\(escape(qrPass));;".utf8)
        guard let output = filter.outputImage?.transformed(by: .init(scaleX: 8, y: 8)),
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: output.extent.width, height: output.extent.height))
    }

    private var toolsCard: some View {
        Card(title: tr("أدوات", "Tools"), icon: "wrench.and.screwdriver") {
            HStack {
                Field(title: tr("باسورد الراوتر المحفوظ في التطبيق غلط؟ اكتب الصح", "Saved router password wrong? Enter the right one"),
                      text: $savedPass, secret: true)
                Button(tr("حفظ", "Save")) { model.updatePassword(savedPass); savedPass = "" }
                    .disabled(savedPass.isEmpty)
            }
            HStack {
                Button(tr("ثق في الراوتر", "Trust router")) { model.trustRouter() }
                Button(tr("صفحة الراوتر", "Router web page")) {
                    NSWorkspace.shared.open(URL(string: "https://192.168.1.1")!)
                }
                Button(tr("إعادة تشغيل الراوتر", "Restart router")) { confirmReboot = true }
                    .disabled(model.busy)
                Spacer()
                Button(tr("حذف الراوتر ده", "Remove this router"), role: .destructive) { confirmDelete = true }
            }
        }
        .confirmationDialog(tr("النت هيفصل حوالي دقيقتين", "The internet drops for about two minutes"), isPresented: $confirmReboot) {
            Button(tr("أعد التشغيل", "Restart"), role: .destructive) {
                model.run {
                    try await model.router.reboot()
                    model.message = tr("اتبعت أمر إعادة التشغيل", "Restart command sent")
                }
            }
        }
        .confirmationDialog(tr("تحذف الراوتر من التطبيق؟", "Remove this router from the app?"), isPresented: $confirmDelete) {
            Button(tr("حذف", "Remove"), role: .destructive) { if let line = model.line { model.delete(line) } }
        }
    }

    private var bandName: String {
        band == 1 ? "2.4GHz" : band == 5 ? "5GHz" : tr("الترددين", "both bands")
    }

    private var wifiCard: some View {
        Card(title: tr("الواي فاي", "Wi-Fi"), icon: "wifi") {
            Picker("", selection: $band) {
                Text(tr("الاتنين", "Both")).tag(0)
                Text("2.4GHz").tag(1)
                Text("5GHz").tag(5)
            }
            .pickerStyle(.segmented)
            Text(band == 0
                 ? tr("نفس الاسم والباسورد للترددين، ويشتغلوا كشبكة واحدة",
                      "Same name and password on both, working as one network")
                 : tr("التغيير على \(bandName) بس", "Changes \(bandName) only"))
                .font(.caption)
                .foregroundStyle(.secondary)
            Field(title: tr("اسم الشبكة الجديد (اختياري)", "New network name (optional)"), text: $ssid)
            Field(title: tr("الباسورد الجديد (اختياري)", "New password (optional)"), text: $wifi)
            Button(tr("طبّق", "Apply")) { confirmWifi = true }
                .buttonStyle(.borderedProminent)
                .disabled(!wifiValid || model.busy)
        }
        .onChange(of: band) { ssid = ""; wifi = "" }
        .alert(tr("الأجهزة المتصلة هتفصل", "Connected devices will disconnect"), isPresented: $confirmWifi) {
            Button(tr("طبّق", "Apply") + " (" + bandName + ")", role: .destructive) {
                model.run {
                    try await model.router.setWifi(bands: band == 0 ? [1, 5] : [band],
                                                   name: ssid.isEmpty ? nil : ssid,
                                                   password: wifi.isEmpty ? nil : wifi)
                    model.message = tr("اتبعت. ادخل على الشبكة من جديد واتأكد",
                                       "Sent. Reconnect to the network and check")
                    ssid = ""
                    wifi = ""
                }
            }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        }
    }

    private var routerCard: some View {
        Card(title: tr("باسورد دخول الراوتر", "Router login password"), icon: "lock.fill") {
            Field(title: tr("الباسورد الجديد", "New password"), text: $routerPass)
            apply(tr("غيّر", "Change"), !routerPass.isEmpty) {
                try await model.router.setRouterPassword(routerPass)
                model.message = tr("اتغير واتحفظ", "Changed and saved")
                routerPass = ""
            }
        }
    }

    private var lineCard: some View {
        Card(title: tr("بيانات اتصال الإنترنت (PPPoE)", "Internet login (PPPoE)"), icon: "globe") {
            Field(title: tr("اليوزر", "Username"), text: $lineUser)
            Field(title: tr("الباسورد", "Password"), text: $linePass)
            Button(tr("غيّر", "Change")) { confirmLine = true }
                .buttonStyle(.borderedProminent)
                .disabled(lineUser.isEmpty || linePass.isEmpty || model.busy)
        }
        .alert(tr("لو البيانات غلط النت هيفصل", "Wrong details will cut your internet"), isPresented: $confirmLine) {
            Button(tr("غيّر", "Change"), role: .destructive) {
                model.run {
                    try await model.router.setLine(user: lineUser, secret: linePass)
                    model.message = tr("اتبعت. استنى دقيقة وجرب النت", "Sent. Wait a minute, then test the internet")
                    linePass = ""
                }
            }
            Button(tr("إلغاء", "Cancel"), role: .cancel) {}
        }
    }

    private func apply(_ title: String, _ enabled: Bool,
                       action: @escaping () async throws -> Void) -> some View {
        Button(title) { model.run(action) }
            .buttonStyle(.borderedProminent)
            .disabled(!enabled || model.busy)
    }
}
