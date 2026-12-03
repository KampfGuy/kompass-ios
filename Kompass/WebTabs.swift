import UIKit
import WebKit

/// The real web pages: one native WKWebView per Kompass tab, laid over the <kompass-webview> placeholder that
/// browser.ks put in its page area (the shim reports its rectangle in device pixels). Web content NEVER gets the bridge.
/// Events go back to host.js as Electron-like webview events through window.__kvr.tab(id, ev, json).
final class WebTabs: NSObject, WKNavigationDelegate, WKUIDelegate {
    unowned let vc: MainViewController
    var views: [Int: WKWebView] = [:]
    var blockOn = true
    var blocked = 0
    private var observers: [Int: [NSKeyValueObservation]] = [:]
    private var blockRules: WKContentRuleList?

    init(_ vc: MainViewController) {
        self.vc = vc
        super.init()
        compileBlocklist()
    }

    /// The Kompass blocklist (ks/blocklist.txt) as a WebKit content blocker for third-party requests.
    private func compileBlocklist() {
        guard let txt = try? String(contentsOf: vc.www.appendingPathComponent("ks/blocklist.txt"), encoding: .utf8) else { return }
        let hosts = txt.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty && !$0.hasPrefix("#") }
        let rules: [[String: Any]] = hosts.prefix(45000).map { h in
            ["trigger": ["url-filter": "^https?://([^/]*\\.)?" + NSRegularExpression.escapedPattern(for: h) + "[:/]", "load-type": ["third-party"]], "action": ["type": "block"]]
        }
        guard let d = try? JSONSerialization.data(withJSONObject: rules), let s = String(data: d, encoding: .utf8) else { return }
        WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "kompass-blocklist", encodedContentRuleList: s) { list, _ in
            self.blockRules = list
            if let l = list { for v in self.views.values where self.blockOn { v.configuration.userContentController.add(l) } }
        }
    }

    func view(_ id: Int) -> WKWebView? { views[id] }

    private func send(_ id: Int, _ ev: String, _ d: [String: Any]) {
        var d = d
        if let v = views[id] { d["canBack"] = v.canGoBack; d["canFwd"] = v.canGoForward }
        vc.js("window.__kvr&&window.__kvr.tab(\(id),\(Bridge.json(ev)),\(Bridge.json(Bridge.json(d))))")
    }
    private func idOf(_ w: WKWebView) -> Int? { views.first(where: { $0.value === w })?.key }

    func create(_ id: Int) {
        if views[id] != nil { return }
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        cfg.websiteDataStore = .default()
        if blockOn, let l = blockRules { cfg.userContentController.add(l) }
        let v = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: cfg)
        v.navigationDelegate = self
        v.uiDelegate = self
        v.allowsBackForwardNavigationGestures = true      // iOS edge swipe = back / forward
        v.allowsLinkPreview = true
        v.isHidden = true
        if #available(iOS 16.4, *) { v.isInspectable = true }
        vc.view.addSubview(v)
        views[id] = v
        observers[id] = [
            v.observe(\.title, options: [.new]) { [weak self] w, _ in self?.send(id, "title", ["title": w.title ?? ""]) },
            v.observe(\.url, options: [.new]) { [weak self] w, _ in if let u = w.url?.absoluteString { self?.send(id, "navigate-in-page", ["url": u]) } },
        ]
    }

    func rect(_ id: Int, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ visible: Bool) {
        guard let v = views[id] else { return }
        if !visible { v.isHidden = true; return }
        let sc = Double(UIScreen.main.scale)    // the shim sends CSS px * devicePixelRatio
        v.frame = CGRect(x: x / sc, y: y / sc, width: max(1, w / sc), height: max(1, h / sc))
        if v.isHidden { v.isHidden = false; vc.view.bringSubviewToFront(v) }
    }

    func load(_ id: Int, _ url: String) {
        guard let v = views[id], let u = URL(string: url) else { return }
        if u.scheme == "http" || u.scheme == "https" || url == "about:blank" { v.load(URLRequest(url: u)) }
    }
    func zoom(_ id: Int, _ f: Double) {
        views[id]?.evaluateJavaScript("document.documentElement.style.webkitTextSizeAdjust='\(Int(max(0.3, min(3, f)) * 100))%'", completionHandler: nil)
    }
    func find(_ id: Int, _ q: String) {
        // JS window.find: WKWebView.find(_:configuration:) trips a WebKit bug (libswiftWebKit missing) in the iOS 18.5 simulator
        guard let v = views[id], !q.isEmpty else { return }
        let js = "window.find(" + Bridge.json(q) + ", false, false, true)"
        v.evaluateJavaScript(js, completionHandler: nil)
    }
    func destroy(_ id: Int) {
        guard let v = views.removeValue(forKey: id) else { return }
        observers.removeValue(forKey: id)
        v.stopLoading(); v.removeFromSuperview()
    }

    // ---- WKNavigationDelegate
    func webView(_ w: WKWebView, didStartProvisionalNavigation n: WKNavigation!) {
        guard let id = idOf(w) else { return }
        send(id, "start", [:]); send(id, "navigate", ["url": w.url?.absoluteString ?? ""])
    }
    func webView(_ w: WKWebView, didCommit n: WKNavigation!) { if let id = idOf(w) { send(id, "navigate", ["url": w.url?.absoluteString ?? ""]) } }
    func webView(_ w: WKWebView, didFinish n: WKNavigation!) { if let id = idOf(w) { send(id, "stop", ["url": w.url?.absoluteString ?? ""]) } }
    func webView(_ w: WKWebView, didFailProvisionalNavigation n: WKNavigation!, withError e: Error) {
        guard let id = idOf(w) else { return }
        let ns = e as NSError
        if ns.code == NSURLErrorCancelled { return }
        send(id, "fail", ["code": ns.code, "description": ns.localizedDescription]); send(id, "stop", [:])
    }
    func webView(_ w: WKWebView, decidePolicyFor a: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let u = a.request.url, let sc = u.scheme?.lowercased() else { decisionHandler(.cancel); return }
        if ["http", "https", "about", "data", "blob"].contains(sc) { decisionHandler(.allow); return }
        vc.openExternal(u.absoluteString); decisionHandler(.cancel)          // tel:, mailto:, itms-apps: ... -> iOS
    }
    func webView(_ w: WKWebView, decidePolicyFor r: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        if r.isForMainFrame, !r.canShowMIMEType, let u = r.response.url {     // a download: hand it to Safari
            vc.toast("Downloading in Safari…"); vc.openExternal(u.absoluteString); decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }
    func webViewWebContentProcessDidTerminate(_ w: WKWebView) { w.reload() }

    // ---- target=_blank / window.open -> a new Kompass tab
    func webView(_ w: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures f: WKWindowFeatures) -> WKWebView? {
        if let u = a.request.url?.absoluteString, u.hasPrefix("http") { vc.emit("open-tab", Bridge.json(u)) }
        return nil
    }
    func webView(_ w: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        vc.webView(w, runJavaScriptAlertPanelWithMessage: message, initiatedByFrame: frame, completionHandler: completionHandler)
    }
    func webView(_ w: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        vc.webView(w, runJavaScriptConfirmPanelWithMessage: message, initiatedByFrame: frame, completionHandler: completionHandler)
    }
    func webView(_ w: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        vc.webView(w, runJavaScriptTextInputPanelWithPrompt: prompt, defaultText: defaultText, initiatedByFrame: frame, completionHandler: completionHandler)
    }
}
