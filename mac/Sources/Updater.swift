import AppKit
import SwiftUI

/// Downloads the latest release from GitHub and replaces the running app with it.
@MainActor
final class Updater: ObservableObject {
    @Published var available: Int?
    @Published var busy = false
    @Published var message = ""

    let current = Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    private var download: URL?

    func check(manual: Bool = false) async {
        guard let url = URL(string: "https://api.github.com/repos/eslamSha3ban/werouter/releases/latest") else { return }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, _) = try? await URLSession.shared.data(for: request) else {
            if manual { message = tr("مش قادر أوصل للتحديثات", "Can't reach the update server") }
            return
        }
        let root = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let build = Int((root["tag_name"] as? String ?? "").replacingOccurrences(of: "build-", with: "")) ?? 0
        let assets = root["assets"] as? [[String: Any]] ?? []
        let zip = assets.first { ($0["name"] as? String) == "WERouter-Mac.zip" }
        if build > current, let zip, let link = URL(string: (zip["browser_download_url"] as? String ?? "")) {
            download = link
            available = build
            message = ""
        } else if manual {
            message = tr("انت على آخر نسخة", "You have the latest version")
        }
    }

    private func run(_ tool: String, _ arguments: [String]) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { finished in
                if finished.terminationStatus == 0 { done.resume() }
                else { done.resume(throwing: CocoaError(.executableLoad)) }
            }
            do { try process.run() } catch {
                process.terminationHandler = nil
                done.resume(throwing: error)
            }
        }
    }

    func install() async {
        guard let download, !busy else { return }
        let target = Bundle.main.bundleURL
        guard !target.path.contains("/AppTranslocation/"),
              FileManager.default.isWritableFile(atPath: target.deletingLastPathComponent().path) else {
            message = tr("انقل التطبيق لفولدر Applications وافتحه من هناك", "Move the app to Applications and open it from there")
            return
        }
        busy = true
        message = tr("بينزّل التحديث…", "Downloading update…")
        do {
            let (file, _) = try await URLSession.shared.download(from: download)
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try await run("/usr/bin/ditto", ["-x", "-k", file.path, folder.path])
            let fresh = folder.appendingPathComponent("WERouter.app")
            guard Bundle(url: fresh)?.bundleIdentifier == Bundle.main.bundleIdentifier else {
                throw CocoaError(.fileReadCorruptFile)
            }
            try await run("/usr/bin/codesign", ["--verify", "--deep", fresh.path])
            // Swap the app after this process has quit, restoring the old one if the move fails.
            let script = """
            while /bin/kill -0 "$1" 2>/dev/null; do sleep 0.3; done
            rm -rf "$3.old"
            if mv "$3" "$3.old"; then mv "$2" "$3" || mv "$3.old" "$3"; fi
            rm -rf "$3.old"
            /usr/bin/xattr -cr "$3"
            /usr/bin/open "$3"
            """
            let swap = Process()
            swap.executableURL = URL(fileURLWithPath: "/bin/sh")
            swap.arguments = ["-c", script, "werouter", "\(ProcessInfo.processInfo.processIdentifier)", fresh.path, target.path]
            try swap.run()
            NSApp.terminate(nil)
        } catch {
            message = tr("التحديث فشل: ", "Update failed: ") + error.localizedDescription
            busy = false
            let alert = NSAlert()
            alert.messageText = message
            alert.runModal()
        }
    }
}
