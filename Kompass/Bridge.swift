import UIKit
import WebKit

/// window.KompassAndroid on iOS (see ios-bridge.js): the same contract as Bridge.java in Kompass for Android, so the
/// shared native-shim.js / host.js / browser.ks run unchanged. Results are JSON {"r": value} or {"e": "message"}.
final class Bridge {
    unowned let vc: MainViewController
    let data: URL, scripts: URL, userKs: URL, shippedKs: URL
    let www: URL

    init(_ vc: MainViewController) {
        self.vc = vc
        www = vc.www
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Kompass")
        data = support.appendingPathComponent("data")
        scripts = docs.appendingPathComponent("scripts")      // visible in the Files app (On My iPhone > Kompass)
        userKs = docs.appendingPathComponent("browser.ks")
        shippedKs = support.appendingPathComponent("browser.ks.shipped")
        for d in [data, scripts, support] { try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true) }
    }

    // ---------------------------------------------------------------- JSON helpers
    static func json(_ v: Any?) -> String {
        let o: Any = v ?? NSNull()
        if let d = try? JSONSerialization.data(withJSONObject: o, options: [.fragmentsAllowed]), let s = String(data: d, encoding: .utf8) { return s }
        return "null"
    }
    static func ok(_ kv: [String: Any]) -> [String: Any] { kv }

    static func safeName(_ n: String) -> String {
        var s = String(n.map { c -> Character in (c.isASCII && (c.isLetter || c.isNumber || c == "_" || c == "." || c == "-")) ? c : "_" })
        if s.count > 80 { s = String(s.prefix(80)) }
        if s.isEmpty || s == "." || s == ".." { s = "_" }
        return s
    }
    func read(_ u: URL) -> String? { try? String(contentsOf: u, encoding: .utf8) }
    func write(_ u: URL, _ s: String) throws { try s.write(to: u, atomically: true, encoding: .utf8) }

    /// prompt("kompass-read:<path inside www>") — bundled files for the shim (sync XHR does not work on file:// here)
    func readBundled(_ rel: String) -> String? {
        if rel.contains("..") { return nil }
        let u = www.appendingPathComponent(rel)
        return read(u)
    }

    // Same upgrade rule as main.js / Bridge.java: keep the user's edited browser.ks, replace an unmodified older shipped copy.
    func browserSource() -> String {
        let dflt = readBundled("ks/browser.ks") ?? ""
        guard let cur = read(userKs) else { try? write(userKs, dflt); try? write(shippedKs, dflt); return dflt }
        if cur != dflt {
            let prev = read(shippedKs)
            try? write(shippedKs, dflt)
            if let p = prev, p == cur { try? write(userKs, dflt); return dflt }
        }
        return cur
    }

    // ---------------------------------------------------------------- synchronous calls
    func callSync(_ payload: String) -> String {
        guard let pd = payload.data(using: .utf8), let p = try? JSONSerialization.jsonObject(with: pd) as? [String: Any], let m = p["m"] as? String else { return "{\"e\":\"bad call\"}" }
        let argsJson = p["a"] as? String ?? "[]"
        let a = (try? JSONSerialization.jsonObject(with: argsJson.data(using: .utf8) ?? Data(), options: [.fragmentsAllowed]) as? [Any]) ?? []
        do { return Bridge.json(["r": try dispatch(m, a) ?? NSNull()]) }
        catch { return Bridge.json(["e": m + ": " + error.localizedDescription]) }
    }

    struct BridgeError: LocalizedError { let msg: String; var errorDescription: String? { msg } }
    func s(_ a: [Any], _ i: Int) -> String { i < a.count ? (a[i] as? String ?? (a[i] is NSNull ? "" : "\(a[i])")) : "" }
    func n(_ a: [Any], _ i: Int) -> Double { i < a.count ? ((a[i] as? NSNumber)?.doubleValue ?? 0) : 0 }
    func b(_ a: [Any], _ i: Int) -> Bool { i < a.count ? ((a[i] as? NSNumber)?.boolValue ?? false) : false }

    func dispatch(_ m: String, _ a: [Any]) throws -> Any? {
        switch m {
        case "browserSource": return browserSource()
        case "saveBrowserSource": try write(userKs, s(a, 0)); return true
        case "paths": return ["data": data.path, "scripts": scripts.path, "browserKs": userKs.path]
        case "load": return read(data.appendingPathComponent(Bridge.safeName(s(a, 0)) + ".json")) ?? NSNull()
        case "save": try write(data.appendingPathComponent(Bridge.safeName(s(a, 0)) + ".json"), s(a, 1)); return true
        case "listScripts":
            let l = (try? FileManager.default.contentsOfDirectory(atPath: scripts.path)) ?? []
            return l.filter { $0.hasSuffix(".ks") }.sorted()
        case "readScript": return read(scripts.appendingPathComponent(Bridge.safeName(s(a, 0)))) ?? NSNull()
        case "writeScript":
            var f = Bridge.safeName(s(a, 0)); if !f.hasSuffix(".ks") { f += ".ks" }
            try write(scripts.appendingPathComponent(f), s(a, 1)); return f
        case "adblock":
            if a.count > 0, !(a[0] is NSNull) { vc.tabs.blockOn = b(a, 0) }
            return ["on": vc.tabs.blockOn, "blocked": vc.tabs.blocked]
        case "openExternal": let u = s(a, 0); if u.hasPrefix("http://") || u.hasPrefix("https://") { vc.openExternal(u) }; return true
        case "copyText": UIPasteboard.general.string = s(a, 0); return true
        case "toast": vc.toast(s(a, 0)); return true
        case "quit": return true                                   // iOS apps don't quit themselves
        case "setFullscreen": return true                          // host.js hides the browser chrome itself
        case "webDebugging": return true                           // Safari > Develop (iOS 16.4+, inspectable)
        // ---- native web tabs
        case "tabCreate": vc.tabs.create(Int(n(a, 0))); return true
        case "tabRect": vc.tabs.rect(Int(n(a, 0)), n(a, 1), n(a, 2), n(a, 3), n(a, 4), b(a, 5)); return true
        case "tabLoad": vc.tabs.load(Int(n(a, 0)), s(a, 1)); return true
        case "tabBack": vc.tabs.view(Int(n(a, 0)))?.goBack(); return true
        case "tabForward": vc.tabs.view(Int(n(a, 0)))?.goForward(); return true
        case "tabReload": vc.tabs.view(Int(n(a, 0)))?.reload(); return true
        case "tabStop": vc.tabs.view(Int(n(a, 0)))?.stopLoading(); return true
        case "tabZoom": vc.tabs.zoom(Int(n(a, 0)), n(a, 1)); return true
        case "tabFind": vc.tabs.find(Int(n(a, 0)), s(a, 1)); return true
        case "tabMute": vc.tabs.view(Int(n(a, 0)))?.evaluateJavaScript("document.querySelectorAll('video,audio').forEach(function(m){m.muted=\(b(a, 1))})", completionHandler: nil); return true
        case "tabDestroy": vc.tabs.destroy(Int(n(a, 0))); return true
        // ---- password vault: not in the iPhone build yet (passwords never reach KampfScript anyway)
        case "pwStatus": return ["exists": false, "unlocked": false, "count": 0]
        case "pwUnlock", "pwList", "pwSave", "pwDelete", "pwReveal", "pwCopy": return ["ok": false, "error": "The password vault is not in Kompass for iPhone yet"]
        case "pwLock": return true
        case "pwGenerate":
            let chars = Array("abcdefghijkmnopqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789!@#$%&*-_=+?")
            let len = max(8, min(64, Int(n(a, 0)) == 0 ? 20 : Int(n(a, 0))))
            return String((0..<len).map { _ in chars[Int.random(in: 0..<chars.count)] })
        default: throw BridgeError(msg: "unknown method")
        }
    }

    // ---------------------------------------------------------------- asynchronous calls
    func callAsync(_ m: String, _ argsJson: String, _ done: @escaping (Any) -> Void) {
        let a = (try? JSONSerialization.jsonObject(with: argsJson.data(using: .utf8) ?? Data(), options: [.fragmentsAllowed]) as? [Any]) ?? []
        let fail = { (e: String) in done(["ok": false, "error": e]) }
        switch m {
        case "http":
            guard let q = a.first as? [String: Any], let us = q["url"] as? String, us.hasPrefix("https://"), let url = URL(string: us) else { done(["error": "only https"]); return }
            var r = URLRequest(url: url, timeoutInterval: 45)
            r.httpMethod = q["method"] as? String ?? "GET"
            r.setValue("Kompass-iOS/" + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"), forHTTPHeaderField: "User-Agent")
            if let h = q["headers"] as? [String: Any] { for (k, v) in h { r.setValue("\(v)", forHTTPHeaderField: k) } }
            if let body = q["body"] as? String { r.httpBody = body.data(using: .utf8) }
            let noRedirect = q["noRedirect"] as? Bool ?? false
            let session = noRedirect ? URLSession(configuration: .default, delegate: NoRedirect(), delegateQueue: nil) : URLSession.shared
            session.dataTask(with: r) { d, resp, err in
                if let err = err { done(["error": err.localizedDescription]); return }
                let st = (resp as? HTTPURLResponse)?.statusCode ?? 0
                if noRedirect, st >= 300, st < 400 { done(["error": "redirect not allowed (HTTP \(st))"]); return }
                done(["status": st, "body": String(data: d ?? Data(), encoding: .utf8) ?? ""])
            }.resume()
        case "clearBrowsingData":
            DispatchQueue.main.async {
                WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
                    try? FileManager.default.removeItem(at: self.data.appendingPathComponent("history.json")); done(true)
                }
            }
        case "saveTextFile":
            do { let u = try saveToDocuments(Bridge.safeName(s(a, 0)), Data(s(a, 1).utf8)); DispatchQueue.main.async { self.vc.toast("Saved to Files › Kompass › \(u.lastPathComponent)") }; done(u.path) }
            catch { fail(error.localizedDescription) }
        case "saveFile":
            let name = Bridge.safeName(s(a, 0)); let d = s(a, 1)
            var buf: Data
            if d.hasPrefix("data:"), let comma = d.firstIndex(of: ","), d[..<comma].hasSuffix(";base64") { buf = Data(base64Encoded: String(d[d.index(after: comma)...]), options: .ignoreUnknownCharacters) ?? Data() }
            else { buf = Data(d.utf8) }
            do { let u = try saveToDocuments(name, buf); DispatchQueue.main.async { self.vc.toast("Saved to Files › Kompass › \(u.lastPathComponent)") }; done(["ok": true, "path": u.path, "name": name, "bytes": buf.count]) }
            catch { fail(error.localizedDescription) }
        case "openFile": fail("Opening files is not in Kompass for iPhone yet")
        default: fail("unknown async method " + m)
        }
    }

    func saveToDocuments(_ name: String, _ d: Data) throws -> URL {
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let u = dir.appendingPathComponent(name)
        try d.write(to: u, options: .atomic)
        return u
    }
}

final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse, newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}
