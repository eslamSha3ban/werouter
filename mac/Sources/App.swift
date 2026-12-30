import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// The app stays in the menu bar to keep counting usage after the window closes.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@main
struct WERouterApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()
    @StateObject private var updater = Updater()
    @AppStorage("lang") private var lang = "ar"

    var body: some Scene {
        Window("WE Router", id: "main") {
            RootView()
                .modifier(Localized(lang: lang))
                .environmentObject(model)
                .environmentObject(updater)
                .frame(minWidth: 860, minHeight: 580)
                .task {
                    model.askNotifications()
                    await updater.check()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(after: .toolbar) {
                Button(tr("تحديث البيانات", "Refresh")) { model.refresh(manual: true) }
                    .keyboardShortcut("r")
            }
        }

        MenuBarExtra("WE Router", systemImage: "wifi.router") {
            MenuPanel()
                .modifier(Localized(lang: lang))
                .environmentObject(model)
        }
        .menuBarExtraStyle(.window)
    }
}

struct Localized: ViewModifier {
    let lang: String
    func body(content: Content) -> some View {
        content
            .id(lang)
            .environment(\.layoutDirection, lang == "en" ? .leftToRight : .rightToLeft)
            .environment(\.locale, Locale(identifier: lang))
            .preferredColorScheme(.dark)
            .tint(Theme.accent)
    }
}

struct MenuPanel: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle().fill(model.connected ? .green : .gray).frame(width: 8, height: 8)
                Text(model.line?.name ?? "WE Router").font(.headline)
                Spacer()
                Button { model.refresh(manual: true) } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain)
            }
            row(tr("أجهزة متصلة", "Online devices"), "\(model.onlineCount)")
            row(tr("استهلاك النهارده", "Used today"), bytesText(model.today))
            if let q = model.quota { row(tr("متبقي في الباقة", "Plan left"), String(format: "%.1f GB", q.remain)) }
            Divider()
            Button(tr("افتح التطبيق", "Open app")) {
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
            }
            Button(tr("إغلاق", "Quit")) { NSApp.terminate(nil) }
        }
        .padding(14)
        .frame(width: 250)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).bold()
        }
    }
}
