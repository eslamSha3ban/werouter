import SwiftUI
import WebKit

struct Quota: Codable {
    var total: Double
    var used: Double
    var remain: Double
    var expire: Date
    var updated: Date
    var plan: String?
    var number: String?

    var daysLeft: Int {
        max(0, Calendar.current.dateComponents([.day], from: .now, to: expire).day ?? 0)
    }

    static func parse(_ text: String) -> Quota? {
        guard let root = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let items = root["body"] as? [[String: Any]], !items.isEmpty else { return nil }
        func sum(_ key: String) -> Double {
            items.reduce(0) { $0 + (($1[key] as? NSNumber)?.doubleValue ?? 0) }
        }
        guard let ms = items.compactMap({ ($0["expireTime"] as? NSNumber)?.doubleValue }).min(),
              sum("total") > 0 else { return nil }
        return Quota(total: sum("total"), used: sum("used"), remain: sum("remain"),
                     expire: Date(timeIntervalSince1970: ms / 1000), updated: .now)
    }

}

/// My WE sign-in details, saved on this Mac for each account.
struct WELogin {
    let vault: String
    var failedKey: String { "weFailed-" + vault }
    var saved: (user: String, password: String)? {
        guard let user = Vault.load(vault + "-we-user"),
              let password = Vault.load(vault + "-we-pass") else { return nil }
        return (user, password)
    }

    func save(user: String, password: String) {
        Vault.save(user, vault + "-we-user")
        Vault.save(password, vault + "-we-pass")
        UserDefaults.standard.removeObject(forKey: failedKey)
    }

    func delete() {
        Vault.delete(vault + "-we-user")
        Vault.delete(vault + "-we-pass")
        UserDefaults.standard.removeObject(forKey: failedKey)
    }

    /// Fills the WE sign-in form once. Skipped after a failed try, to protect the account.
    var script: String? {
        guard !UserDefaults.standard.bool(forKey: failedKey), let saved,
              let data = try? JSONSerialization.data(withJSONObject: [saved.user, saved.password])
        else { return nil }
        return """
        (function (login) {
          if (location.protocol !== 'https:' || location.hostname !== 'my.te.eg') return;
          var setValue = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
          function fill(input, value) {
            input.focus();
            setValue.call(input, value);
            input.dispatchEvent(new Event('input', { bubbles: true }));
            input.dispatchEvent(new Event('change', { bubbles: true }));
            input.blur();
          }
          var filled = false, tries = 0;
          var timer = setInterval(function () {
            if (++tries > 60) return clearInterval(timer);
            var secret = document.querySelector('input[type=password]');
            if (!secret) return;
            var inputs = Array.prototype.slice.call(document.querySelectorAll('input'));
            var user = inputs.slice(0, inputs.indexOf(secret)).filter(function (i) {
              return ['text', 'tel', 'number'].indexOf(i.type) >= 0;
            }).pop();
            if (!user) return;
            if (!filled) {
              fill(user, login[0]);
              fill(secret, login[1]);
              filled = true;
              return;
            }
            var button = Array.prototype.slice.call(document.querySelectorAll('button')).filter(function (b) {
              return /^(login|log in|sign in|تسجيل الدخول|دخول)$/i.test(b.textContent.trim());
            })[0];
            if (button && !button.disabled) {
              clearInterval(timer);
              window.webkit.messageHandlers.quota.postMessage('submitted');
              button.click();
            }
          }, 500);
        })(\(String(decoding: data, as: UTF8.self)));
        """
    }
}

enum WEPage {
    private static let hook = """
    (function () {
      function send(url, text) {
        if (String(url).indexOf('queryFreeUnit') >= 0) {
          window.webkit.messageHandlers.quota.postMessage(text);
        }
      }
      var open = XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open = function (method, url) {
        this.addEventListener('load', function () { send(url, this.responseText); });
        return open.apply(this, arguments);
      };
      var original = window.fetch;
      window.fetch = function () {
        return original.apply(this, arguments).then(function (r) {
          r.clone().text().then(function (t) { send(r.url, t); });
          return r;
        });
      };
    })();
    """

    /// Reads the line number and plan name shown on the WE home page.
    private static let details = """
    (function () {
      var tries = 0;
      var timer = setInterval(function () {
        if (++tries > 80) return clearInterval(timer);
        if (!document.body) return;
        var rows = document.body.innerText.split('\\n').map(function (t) { return t.trim(); }).filter(Boolean);
        function after(labels) {
          for (var i = 0; i < rows.length - 1; i++) {
            for (var j = 0; j < labels.length; j++) {
              if (rows[i].indexOf(labels[j]) === 0) return rows[i + 1];
            }
          }
          return '';
        }
        var plan = after(['Your Current Plan', 'باقتك الحالية']);
        if (!plan) return;
        var number = rows.filter(function (t) { return /^0\\d{7,10}$/.test(t); })[0] || '';
        clearInterval(timer);
        window.webkit.messageHandlers.quota.postMessage('info:' + JSON.stringify([plan, number]));
      }, 500);
    })();
    """

    final class Coordinator: NSObject, WKScriptMessageHandler {
        private var quota: Quota?
        private var info: [String]?
        private var sent = false

        private func deliver() {
            guard !sent, var result = quota else { return }
            sent = true
            if let info, info.count == 2 {
                result.plan = info[0]
                result.number = info[1].isEmpty ? nil : info[1]
            }
            onQuota(result)
        }

        let onQuota: (Quota) -> Void
        let login: WELogin
        init(_ login: WELogin, _ onQuota: @escaping (Quota) -> Void) {
            self.login = login
            self.onQuota = onQuota
        }

        func userContentController(_ controller: WKUserContentController,
                                   didReceive message: WKScriptMessage) {
            let host = message.frameInfo.securityOrigin.host
            guard host == "my.te.eg" || host.hasSuffix(".te.eg"),
                  let text = message.body as? String else { return }
            if text == "submitted" {
                UserDefaults.standard.set(true, forKey: login.failedKey)
                return
            }
            if text.hasPrefix("info:") {
                info = try? JSONDecoder().decode([String].self, from: Data(text.dropFirst(5).utf8))
                deliver()
                return
            }
            guard let new = Quota.parse(text) else { return }
            UserDefaults.standard.removeObject(forKey: login.failedKey)
            quota = new
            if info != nil { deliver() }
            else {
                // Give the page a moment to show the plan name.
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { self.deliver() }
            }
        }
    }

    /// A web view that signs in to my.te.eg and reports the quota. It identifies as a phone,
    /// because the form filling was proven on the mobile site.
    @MainActor
    static func make(storeID: UUID, vault: String, onQuota: @escaping (Quota) -> Void) -> WKWebView {
        let coordinator = Coordinator(WELogin(vault: vault), onQuota)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore(forIdentifier: storeID)
        config.userContentController.addUserScript(
            WKUserScript(source: hook, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.add(coordinator, name: "quota")
        config.userContentController.addUserScript(
            WKUserScript(source: details, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        if let script = coordinator.login.script {
            config.userContentController.addUserScript(
                WKUserScript(source: script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        }
        let view = WKWebView(frame: CGRect(x: 0, y: 0, width: 420, height: 700), configuration: config)
        view.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        view.load(URLRequest(url: URL(string: "https://my.te.eg")!))
        return view
    }

    static func close(_ view: WKWebView) {
        view.stopLoading()
        view.configuration.userContentController.removeScriptMessageHandler(forName: "quota")
    }
}

struct WEWebView: NSViewRepresentable {
    let storeID: UUID
    let vault: String
    let onQuota: (Quota) -> Void

    func makeNSView(context: Context) -> WKWebView {
        WEPage.make(storeID: storeID, vault: vault, onQuota: onQuota)
    }
    func updateNSView(_ view: WKWebView, context: Context) {}
    static func dismantleNSView(_ view: WKWebView, coordinator: ()) { WEPage.close(view) }
}

/// Reads the quota in the background, in a window kept off screen so it works with the app closed.
@MainActor
final class WEFetcher {
    private var window: NSWindow?
    private var view: WKWebView?

    func start(storeID: UUID, vault: String, onQuota: @escaping (Quota) -> Void) {
        stop()
        let page = WEPage.make(storeID: storeID, vault: vault, onQuota: onQuota)
        let hidden = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 420, height: 700),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        hidden.isReleasedWhenClosed = false
        hidden.ignoresMouseEvents = true
        hidden.collectionBehavior = [.transient, .ignoresCycle]
        hidden.contentView = page
        hidden.orderBack(nil)
        window = hidden
        view = page
    }

    func stop() {
        if let view { WEPage.close(view) }
        window?.close()
        window = nil
        view = nil
    }
}
