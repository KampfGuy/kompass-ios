import UIKit
import WebKit

/// Kompass for iPhone main screen: one full-screen WKWebView runs the KampfScript runtime (lang.js + host.js +
/// browser.ks + the phone addon) from the app bundle (www/). Web pages open in separate native WKWebViews (WebTabs)
/// laid over the UI's page area. Only the UI web view gets the Kompass bridge; web content never does.
final class MainViewController: UIViewController, WKUIDelegate, WKNavigationDelegate, WKScriptMessageHandler {
    var ui: WKWebView!
    var tabs: WebTabs!
    var bridge: Bridge!
    var uiReady = false
    var pendingURL: String?
    let www = Bundle.main.url(forResource: "www", withExtension: nil)!

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(red: 0.09, green: 0.07, blue: 0.047, alpha: 1)
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        cfg.userContentController.add(self, name: "kompass")
        ui = WKWebView(frame: view.bounds, configuration: cfg)
        ui.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        ui.isOpaque = false
        ui.backgroundColor = view.backgroundColor
        ui.scrollView.contentInsetAdjustmentBehavior = .never   // full screen; the page uses env(safe-area-inset-*)
        ui.scrollView.bounces = false
        ui.scrollView.isScrollEnabled = false
        ui.uiDelegate = self
        ui.navigationDelegate = self
        if #available(iOS 16.4, *) { ui.isInspectable = true }
        view.addSubview(ui)
        tabs = WebTabs(self)
        bridge = Bridge(self)
        // test hook: `xcrun simctl launch booted com.kampfguy.kompass -KompassOpen https://...` opens a tab at start
        if let u = UserDefaults.standard.string(forKey: "KompassOpen"), u.hasPrefix("http") { pendingURL = u }
        ui.loadFileURL(www.appendingPathComponent("index.html"), allowingReadAccessTo: www)
    }

    func openTab(_ url: String) {
        if uiReady { emit("open-tab", Bridge.json(url)) } else { pendingURL = url }
    }

    /// window.__kvr.emit(name, json) in the UI.
    func emit(_ ev: String, _ json: String) {
        js("window.__kvr&&window.__kvr.emit(\(Bridge.json(ev)),\(Bridge.json(json)))")
    }
    func js(_ code: String) {
        if Thread.isMainThread { ui.evaluateJavaScript(code, completionHandler: nil) }
        else { DispatchQueue.main.async { self.ui.evaluateJavaScript(code, completionHandler: nil) } }
    }

    func openExternal(_ s: String) {
        guard let u = URL(string: s) else { return }
        UIApplication.shared.open(u, options: [:], completionHandler: nil)
    }

    func toast(_ text: String) {
        let l = PaddedLabel()
        l.text = text; l.numberOfLines = 0; l.textAlignment = .center
        l.font = .systemFont(ofSize: 15, weight: .medium); l.textColor = .white
        l.backgroundColor = UIColor(white: 0.12, alpha: 0.95); l.layer.cornerRadius = 14; l.clipsToBounds = true
        l.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(l)
        NSLayoutConstraint.activate([
            l.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            l.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -40),
            l.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -90),
        ])
        UIView.animate(withDuration: 0.3, delay: 2.6, options: [], animations: { l.alpha = 0 }, completion: { _ in l.removeFromSuperview() })
    }

    // ---- WKNavigationDelegate (UI web view): never navigates away from Kompass itself
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let u = a.request.url else { decisionHandler(.cancel); return }
        if u.isFileURL { decisionHandler(.allow); return }
        if u.scheme == "http" || u.scheme == "https" {
            if a.targetFrame?.isMainFrame ?? true { openTab(u.absoluteString); decisionHandler(.cancel); return }
            decisionHandler(.allow); return     // iframes inside KampfScript pages
        }
        if u.scheme == "about" || u.scheme == "data" || u.scheme == "blob" { decisionHandler(.allow); return }
        openExternal(u.absoluteString); decisionHandler(.cancel)
    }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) {
        uiReady = true
        if let p = pendingURL { pendingURL = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { self.emit("open-tab", Bridge.json(p)) } }
    }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { w.reload() }

    // ---- the synchronous bridge: prompt("kompass-bridge:{...}") / prompt("kompass-read:path") answered right here
    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        if w === ui, prompt.hasPrefix("kompass-bridge:") {
            completionHandler(bridge.callSync(String(prompt.dropFirst("kompass-bridge:".count)))); return
        }
        if w === ui, prompt.hasPrefix("kompass-read:") {
            completionHandler(bridge.readBundled(String(prompt.dropFirst("kompass-read:".count)))); return
        }
        // a real prompt() from a page
        let a = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
        a.addTextField { $0.text = defaultText }
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(nil) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(a.textFields?.first?.text) })
        present(a, animated: true)
    }
    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        present(a, animated: true)
    }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let a = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in completionHandler(false) })
        a.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        present(a, animated: true)
    }

    // ---- async bridge calls: webkit.messageHandlers.kompass.postMessage({id, m, a})
    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let d = message.body as? [String: Any], let id = d["id"] as? Int, let m = d["m"] as? String else { return }
        let a = d["a"] as? String ?? "[]"
        bridge.callAsync(m, a) { result in
            let payload = Bridge.json(["r": result])
            self.js("window.__kvr&&window.__kvr.done(\(id),\(Bridge.json(payload)))")
        }
    }
}

final class PaddedLabel: UILabel {
    override func drawText(in rect: CGRect) { super.drawText(in: rect.inset(by: UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 16))) }
    override var intrinsicContentSize: CGSize { let s = super.intrinsicContentSize; return CGSize(width: s.width + 32, height: s.height + 20) }
}
