import Foundation
import JavaScriptCore
import UIKit
import WebKit

/// Web views for extensions: Android's WebView, on WKWebView. The extension host sends commands
/// (HostWebView.kt) and gets events back through `webViewEvent`. The views are attached to the
/// app's window behind everything else, since WebKit suspends pages that aren't in a window.
/// What extensions add through Android's WebView support library (message bridges, scripts in
/// worlds, headers for some origins) is put in pages by `HostPageScripts`.
final class HostWebViews: NSObject {
    static let shared = HostWebViews()

    private var views: [String: HostWebView] = [:]

    /// Lets the host use web views. Call before the runtime starts.
    nonisolated static func install() {
        nobu_set_web_handler(hostWebViewCommand)
    }

    fileprivate func run(_ command: String, _ data: Data) {
        guard let params = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = params["id"] as? String else { return }
        switch command {
        case "create":
            views[id] = HostWebView(id: id)
        case "destroy":
            views.removeValue(forKey: id)?.close()
        default:
            // An extension may load right after creating, or keep using a view the app dropped.
            let view = views[id] ?? HostWebView(id: id)
            views[id] = view
            view.run(command, params)
        }
    }
}

/// Called on Java threads: hands the command to the main thread, in order, and returns.
nonisolated private func hostWebViewCommand(_ command: UnsafePointer<CChar>?, _ params: UnsafePointer<CChar>?) {
    guard let command, let params else { return }
    let name = String(cString: command)
    let data = Data(bytes: params, count: strlen(params))
    DispatchQueue.main.async {
        MainActor.assumeIsolated { HostWebViews.shared.run(name, data) }
    }
}

/// One extension's web view.
private final class HostWebView: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
    private let id: String
    private let webView: WKWebView
    private var watching = false
    private var seenRequests: Set<String> = []
    /// The address the extension asked for; only later navigations are offered to it.
    private var requestedURL: String?
    /// The extension's JavaScript interfaces: their names and methods.
    private var interfaces: [String: [String]] = [:]
    /// Message bridges, document scripts and a profile's headers, as the host sends them.
    private var bridges: [[String: Any]] = []
    private var documentScripts: [[String: Any]] = []
    private var extraHeaders: [[String: Any]] = []
    /// Frames that sent bridge messages, by origin, so replies and scripts go back to them.
    private var frames: [String: WKFrameInfo] = [:]

    init(id: String) {
        self.id = id
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        webView.alpha = 0.02
        Self.window?.insertSubview(webView, at: 0)
    }

    func close() {
        webView.stopLoading()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
        webView.configuration.userContentController.removeAllUserScripts()
        webView.removeFromSuperview()
    }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
    }

    // MARK: - Commands

    func run(_ command: String, _ params: [String: Any]) {
        switch command {
        case "load":
            Task { await load(params) }
        case "evaluate":
            evaluate(params)
        case "scripts":
            applyScripts(params["state"] as? [String: Any] ?? [:])
            installScripts()
        case "reply":
            reply(params)
        case "postMessage":
            webView.evaluateJavaScript(
                HostPageScripts.postMessage(
                    type: params["type"] as? Int ?? 0,
                    data: params["data"] as? String ?? "",
                    targetOrigin: params["origin"] as? String ?? "*"
                ),
                in: nil,
                in: .page
            )
        case "stop":
            webView.stopLoading()
        case "reload":
            webView.reload()
        case "back":
            webView.goBack()
        case "forward":
            webView.goForward()
        default:
            break
        }
    }

    private func load(_ params: [String: Any]) async {
        if webView.superview == nil { Self.window?.insertSubview(webView, at: 0) }
        webView.customUserAgent = params["userAgent"] as? String
        interfaces = params["interfaces"] as? [String: [String]] ?? [:]
        watching = params["watchRequests"] as? Bool ?? false
        seenRequests = []
        frames = [:]
        if let state = params["scripts"] as? [String: Any] { applyScripts(state) }
        installScripts()
        for cookie in (params["cookies"] as? [[String: Any]] ?? []).compactMap(Self.cookie(from:)) {
            await webView.configuration.websiteDataStore.httpCookieStore.setCookie(cookie)
        }
        let address = params["url"] as? String ?? "about:blank"
        requestedURL = address
        if let html = params["html"] as? String {
            webView.loadHTMLString(html, baseURL: URL(string: address))
            return
        }
        guard let url = URL(string: address) ?? URL(string: address.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "") else {
            send("failed", ["url": address, "message": "Not an address"])
            return
        }
        var request = URLRequest(url: url)
        for (name, value) in params["headers"] as? [String: String] ?? [:] {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let body = (params["body"] as? String).flatMap({ Data(base64Encoded: $0) }) {
            request.httpMethod = "POST"
            request.httpBody = body
        }
        webView.load(request)
    }

    private func evaluate(_ params: [String: Any]) {
        let script = params["script"] as? String ?? ""
        let request = params["request"] as? String ?? ""
        guard params["world"] != nil || params["frame"] != nil else {
            // Android's evaluateJavascript: the page's world in the main frame, null when it throws.
            webView.evaluateJavaScript(script) { [weak self] value, _ in
                self?.send("result", ["request": request, "value": Self.json(value)])
            }
            return
        }
        let key = params["frame"] as? String ?? "main"
        let frame = key == "main" ? nil : frames[key]
        if key != "main" && frame == nil {
            send("result", ["request": request, "value": "null", "error": "The frame is gone", "frameGone": true])
            return
        }
        let world = HostPageScripts.world(params["world"] as? String ?? "")
        webView.evaluateJavaScript(script, in: frame, in: world) { [weak self] result in
            switch result {
            case .success(let value):
                self?.send("result", ["request": request, "value": Self.json(value)])
            case .failure(let error) where (error as? WKError)?.code == .javaScriptResultTypeIsUnsupported:
                // It ran; its value (undefined, a function) has no JSON form.
                self?.send("result", ["request": request, "value": "null"])
            case .failure(let error):
                self?.send("result", ["request": request, "value": "null", "error": error.localizedDescription])
            }
        }
    }

    /// A bridge's reply, in the frame and world its message came from.
    private func reply(_ params: [String: Any]) {
        guard let object = params["object"] as? String else { return }
        let key = params["frame"] as? String ?? "main"
        let frame = key == "main" ? nil : frames[key]
        if key != "main" && frame == nil { return }
        webView.evaluateJavaScript(
            HostPageScripts.reply(object: object, type: params["type"] as? Int ?? 0, data: params["data"] as? String ?? ""),
            in: frame,
            in: HostPageScripts.world(params["world"] as? String ?? "")
        )
    }

    /// A value as Android's evaluateJavascript gives it: JSON text.
    private static func json(_ value: Any?) -> String {
        guard let value, !(value is NSNull) else { return "null" }
        if JSONSerialization.isValidJSONObject([value]),
           let data = try? JSONSerialization.data(withJSONObject: [value], options: [.fragmentsAllowed]),
           let text = String(bytes: data, encoding: .utf8) {
            return String(text.dropFirst().dropLast())
        }
        return "null"
    }

    // MARK: - Scripts

    private func applyScripts(_ state: [String: Any]) {
        bridges = state["bridges"] as? [[String: Any]] ?? []
        documentScripts = state["scripts"] as? [[String: Any]] ?? []
        extraHeaders = state["headers"] as? [[String: Any]] ?? []
    }

    /// Puts everything the extension asked for in the pages loaded from now on. As on Android, the
    /// bridges come before any document script, which may use them.
    private func installScripts() {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.removeAllScriptMessageHandlers()
        var bridgedWorlds: Set<String> = []
        for bridge in bridges {
            guard let name = bridge["object"] as? String else { continue }
            let worldName = bridge["world"] as? String ?? ""
            let world = HostPageScripts.world(worldName)
            if bridgedWorlds.insert(worldName).inserted {
                controller.add(self, contentWorld: world, name: "nobuMessage")
            }
            controller.addUserScript(WKUserScript(
                source: HostPageScripts.bridge(name: name, rules: bridge["rules"] as? [String] ?? []),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false,
                in: world
            ))
        }
        if !interfaces.isEmpty,
           let data = try? JSONSerialization.data(withJSONObject: interfaces),
           let json = String(bytes: data, encoding: .utf8) {
            // Interface calls return a value at once; a prompt is the one call that waits for the app.
            controller.addUserScript(WKUserScript(source: """
            (function () {
                var interfaces = \(json);
                Object.keys(interfaces).forEach(function (name) {
                    var target = window[name] = window[name] || {};
                    interfaces[name].forEach(function (method) {
                        target[method] = function () {
                            var answer = window.prompt('nobu-host:' + JSON.stringify({
                                interface: name, method: method, args: Array.prototype.slice.call(arguments)
                            }));
                            return answer ? JSON.parse(answer) : undefined;
                        };
                    });
                });
            })();
            """, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        if !extraHeaders.isEmpty {
            controller.addUserScript(WKUserScript(
                source: HostPageScripts.headers(extraHeaders),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: false
            ))
        }
        if watching {
            controller.add(self, name: "nobuRequest")
            controller.addUserScript(WKUserScript(source: Self.watchScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        for script in documentScripts {
            guard let source = script["source"] as? String else { continue }
            controller.addUserScript(WKUserScript(
                source: HostPageScripts.guarded(source, rules: script["rules"] as? [String] ?? []),
                injectionTime: script["atStart"] as? Bool == false ? .atDocumentEnd : .atDocumentStart,
                forMainFrameOnly: false,
                in: HostPageScripts.world(script["world"] as? String ?? "")
            ))
        }
    }

    /// Reports the requests a page makes: fetch and XMLHttpRequest with their headers, the rest by address.
    private static let watchScript = """
    (function () {
        function report(address, method, headers) {
            try {
                window.webkit.messageHandlers.nobuRequest.postMessage({
                    url: new URL(address, document.baseURI).href, method: method || 'GET', headers: headers || {}
                });
            } catch (e) {}
        }
        var originalFetch = window.fetch;
        if (originalFetch) {
            window.fetch = function (input, options) {
                try {
                    var request = new Request(input, options);
                    var headers = {};
                    request.headers.forEach(function (value, name) { headers[name] = value; });
                    report(request.url, request.method, headers);
                } catch (e) {}
                return originalFetch.apply(this, arguments);
            };
        }
        var open = XMLHttpRequest.prototype.open;
        var send = XMLHttpRequest.prototype.send;
        var setHeader = XMLHttpRequest.prototype.setRequestHeader;
        XMLHttpRequest.prototype.open = function (method, address) {
            this.__nobu = { method: method, url: address, headers: {} };
            return open.apply(this, arguments);
        };
        XMLHttpRequest.prototype.setRequestHeader = function (name, value) {
            if (this.__nobu) this.__nobu.headers[name] = value;
            return setHeader.apply(this, arguments);
        };
        XMLHttpRequest.prototype.send = function () {
            if (this.__nobu) report(this.__nobu.url, this.__nobu.method, this.__nobu.headers);
            return send.apply(this, arguments);
        };
        try {
            new PerformanceObserver(function (list) {
                list.getEntries().forEach(function (entry) { report(entry.name, 'GET', {}); });
            }).observe({ type: 'resource', buffered: true });
        } catch (e) {}
    })();
    """

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "nobuMessage" { return receiveBridgeMessage(message) }
        guard let body = message.body as? [String: Any], let address = body["url"] as? String else { return }
        reportRequest(address, method: body["method"] as? String ?? "GET", headers: body["headers"] as? [String: String] ?? [:], mainFrame: false)
    }

    /// A page's `postMessage` on a bridge: to the extension's listener, with where it came from.
    private func receiveBridgeMessage(_ message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let object = body["object"] as? String else { return }
        let frame = message.frameInfo
        let origin = Self.origin(of: frame.securityOrigin)
        let key = frame.isMainFrame ? "main" : "frame " + origin
        if !frame.isMainFrame { frames[key] = frame }
        send("message", [
            "world": message.world.name ?? "", "object": object, "type": body["type"] as? Int ?? 0,
            "data": body["data"] as? String ?? "", "origin": origin, "mainFrame": frame.isMainFrame, "frame": key
        ])
    }

    private static func origin(of origin: WKSecurityOrigin) -> String {
        guard !origin.protocol.isEmpty else { return "null" }
        return origin.protocol + "://" + origin.host + (origin.port == 0 ? "" : ":\(origin.port)")
    }

    private func reportRequest(_ address: String, method: String, headers: [String: String], mainFrame: Bool) {
        // A fetch is seen twice: when it starts (with its headers) and as a finished resource.
        guard seenRequests.insert(method + " " + address).inserted else { return }
        send("request", ["url": address, "method": method, "headers": headers, "mainFrame": mainFrame])
    }

    // MARK: - Navigation

    func webView(
        _ webView: WKWebView,
        decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
    ) {
        let mainFrame = action.targetFrame?.isMainFrame ?? true
        guard let address = action.request.url?.absoluteString else { return decisionHandler(.allow) }
        // A profile's headers for this origin: the page is asked for again with them.
        if mainFrame, let headers = missingHeaders(for: action.request) {
            var request = action.request
            for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
            decisionHandler(.cancel)
            webView.load(request)
            return
        }
        if watching {
            reportRequest(address, method: action.request.httpMethod ?? "GET", headers: action.request.allHTTPHeaderFields ?? [:], mainFrame: mainFrame)
        }
        let isRequested = address == requestedURL || address.hasPrefix("about:")
        requestedURL = mainFrame ? nil : requestedURL
        guard mainFrame, !isRequested, action.navigationType != .reload else { return decisionHandler(.allow) }
        ask("override", ["url": address, "method": action.request.httpMethod ?? "GET", "mainFrame": mainFrame,
                         "headers": action.request.allHTTPHeaderFields ?? [:]]) { answer in
            decisionHandler(answer == "true" ? .cancel : .allow)
        }
    }

    /// Headers a profile adds for the request's origin that it lacks (GETs only: they can be sent again).
    private func missingHeaders(for request: URLRequest) -> [String: String]? {
        guard !extraHeaders.isEmpty, (request.httpMethod ?? "GET") == "GET", request.httpBody == nil, let url = request.url else { return nil }
        var missing: [String: String] = [:]
        for header in extraHeaders {
            guard let name = header["name"] as? String, let value = header["value"] as? String,
                  request.value(forHTTPHeaderField: name) == nil,
                  HostPageScripts.originAllowed(header["rules"] as? [String] ?? [], url) else { continue }
            missing[name] = value
        }
        return missing.isEmpty ? nil : missing
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation?) {
        send("started", ["url": webView.url?.absoluteString ?? ""])
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation?) {
        Task {
            let url = webView.url
            var cookies: [[String: Any]] = []
            if let url { cookies = await ExtensionStore.shared.webViewCookies(for: url).map(ExtensionStore.json(for:)) }
            send("finished", ["url": url?.absoluteString ?? "", "title": webView.title ?? "", "cookies": cookies])
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation?, withError error: Error) {
        fail(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation?, withError error: Error) {
        fail(error)
    }

    private func fail(_ error: Error) {
        // A navigation replaced by another one isn't a failure.
        if (error as NSError).code == NSURLErrorCancelled { return }
        send("failed", ["url": webView.url?.absoluteString ?? "", "message": error.localizedDescription])
    }

    /// Opens what a page would open in a new window in the same one.
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for action: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        webView.load(action.request)
        return nil
    }

    // MARK: - Dialogs

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (String?) -> Void
    ) {
        let marker = "nobu-host:"
        guard prompt.hasPrefix(marker),
              let call = try? JSONSerialization.jsonObject(with: Data(prompt.dropFirst(marker.count).utf8)) as? [String: Any] else {
            return completionHandler(nil)
        }
        ask("call", call) { answer in
            completionHandler(answer == "null" ? nil : answer)
        }
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable () -> Void
    ) {
        completionHandler()
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping @MainActor @Sendable (Bool) -> Void
    ) {
        completionHandler(true)
    }

    // MARK: - Events

    private func send(_ type: String, _ data: [String: Any]) {
        ask(type, data) { _ in }
    }

    /// Sends an event and passes the host's JSON answer on.
    private func ask(_ type: String, _ data: [String: Any], then: @escaping @MainActor @Sendable (String) -> Void) {
        let payload = (try? JSONSerialization.data(withJSONObject: data)).flatMap { String(bytes: $0, encoding: .utf8) } ?? "{}"
        ExtensionRuntime.shared.postEvent("webViewEvent", ["id": id, "type": type, "data": payload]) { answer in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { then(answer) }
            }
        }
    }

    private static func cookie(from json: [String: Any]) -> HTTPCookie? {
        guard let name = json["name"] as? String, let value = json["value"] as? String, let domain = json["domain"] as? String else { return nil }
        var properties: [HTTPCookiePropertyKey: Any] = [
            .name: name, .value: value, .domain: domain, .path: json["path"] as? String ?? "/"
        ]
        if json["secure"] as? Bool == true { properties[.secure] = "TRUE" }
        if let expires = json["expiresAt"] as? NSNumber {
            properties[.expires] = Date(timeIntervalSince1970: expires.doubleValue / 1000)
        }
        return HTTPCookie(properties: properties)
    }
}
