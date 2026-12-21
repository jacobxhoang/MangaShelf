//
//  StandInsWebView.swift
//  MangaShelf
//
//  Stand-ins for android.webkit: a WebView an extension opens a guarded page
//  in, which really loads through the app's browser view, and the clients it
//  reports that page to — how Tachimanga lets an extension's own verification
//  and login pages run.
//

import Foundation

final class NativeWebSettings {
    var javaScriptEnabled = true
    var domStorageEnabled = true
    var databaseEnabled = true
    var userAgentString: String?
    var loadWithOverviewMode = true
    var useWideViewPort = true
    var supportZoom = true
    var builtInZoomControls = false
    var javaScriptCanOpenWindowsAutomatically = true
    var mixedContentMode = 0
    var cacheMode = -1
}

final class NativeWebView {
    var url = ""
    var title = ""
    var html = ""
    var userAgent: String
    var client: UInt32 = 0
    var chromeClient: UInt32 = 0
    var settings = NativeWebSettings()
    var destroyed = false

    init(userAgent: String) {
        self.userAgent = userAgent
    }
}

extension VirtualMachine {
    func webView(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeWebView {
        guard let view = payload(at: handle(arguments, index), as: NativeWebView.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not a WebView")
        }
        return view
    }

    func webSettings(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeWebSettings {
        guard let settings = payload(at: handle(arguments, index), as: NativeWebSettings.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not WebSettings")
        }
        return settings
    }

    /// The JSON a ValueCallback receives for a JavaScript result.
    func jsonLiteral(_ value: Any?) -> String {
        guard let value else { return "null" }
        if let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return "null"
    }

    func installWebViewStandIns() {
        let baseUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

        for constructor in [
            "android.webkit.WebView.<init>(Landroid/content/Context;)V",
            "android.webkit.WebView.<init>(Landroid/content/Context;Landroid/util/AttributeSet;)V",
            "android.webkit.WebView.<init>(Landroid/content/Context;Landroid/util/AttributeSet;I)V",
            "android.webkit.WebView.<init>(Landroid/content/Context;Landroid/util/AttributeSet;II)V",
        ] {
            register(constructor) { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("WebView.<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeWebView(userAgent: vm.webUserAgent ?? baseUserAgent)
                return .void
            }
        }
        register("android.webkit.WebViewClient.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("WebViewClient.<init>") }
            return .void
        }
        register("android.webkit.WebChromeClient.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("WebChromeClient.<init>") }
            return .void
        }

        register("android.webkit.WebView.setWebViewClient(Landroid/webkit/WebViewClient;)V") { vm, args in
            try vm.webView(args, 0, "WebView.setWebViewClient").client = vm.handle(args, 1)
            return .void
        }
        register("android.webkit.WebView.setWebChromeClient(Landroid/webkit/WebChromeClient;)V") { vm, args in
            try vm.webView(args, 0, "WebView.setWebChromeClient").chromeClient = vm.handle(args, 1)
            return .void
        }
        register("android.webkit.WebView.getSettings()Landroid/webkit/WebSettings;") { vm, args in
            let view = try vm.webView(args, 0, "WebView.getSettings")
            return .object(vm.allocateForeign("android.webkit.WebSettings", view.settings))
        }
        register("android.webkit.WebView.loadUrl(Ljava/lang/String;)V") { vm, args in
            vm.loadWebView(vm.handle(args, 0), address: vm.text(args, 1))
            return .void
        }
        register("android.webkit.WebView.loadUrl(Ljava/lang/String;Ljava/util/Map;)V") { vm, args in
            vm.loadWebView(vm.handle(args, 0), address: vm.text(args, 1))
            return .void
        }
        register("android.webkit.WebView.loadData(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)V") { vm, args in
            vm.showWebView(vm.handle(args, 0), html: vm.text(args, 1))
            return .void
        }
        register("android.webkit.WebView.loadDataWithBaseURL(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)V") { vm, args in
            vm.showWebView(vm.handle(args, 0), html: vm.text(args, 2))
            return .void
        }
        register("android.webkit.WebView.evaluateJavascript(Ljava/lang/String;Landroid/webkit/ValueCallback;)V") { vm, args in
            let view = try vm.webView(args, 0, "WebView.evaluateJavascript")
            let script = vm.text(args, 1)
            let callback = vm.handle(args, 2)
            let answer = vm.webViewScript(view, script: script)
            if callback != 0 {
                _ = try? vm.call(
                    method: "onReceiveValue",
                    descriptor: "(Ljava/lang/Object;)V",
                    on: callback,
                    arguments: [.object(vm.stringHandle(vm.jsonLiteral(answer)))]
                )
            }
            return .void
        }
        register("android.webkit.WebView.post(Ljava/lang/Runnable;)Z") { vm, args in
            let runnable = vm.handle(args, 1)
            _ = try? vm.call(method: "run", descriptor: "()V", on: runnable, arguments: [])
            return .int(1)
        }
        register("android.webkit.WebView.reload()V") { vm, args in
            if let view = vm.payload(at: vm.handle(args, 0), as: NativeWebView.self), !view.url.isEmpty {
                vm.loadWebView(vm.handle(args, 0), address: view.url)
            }
            return .void
        }
        register("android.webkit.WebView.stopLoading()V") { _, _ in .void }
        register("android.webkit.WebView.destroy()V") { vm, args in
            if let view = vm.payload(at: vm.handle(args, 0), as: NativeWebView.self) { view.destroyed = true }
            return .void
        }
        register("android.webkit.WebView.clearCache(Z)V") { _, _ in .void }
        register("android.webkit.WebView.clearHistory()V") { _, _ in .void }
        register("android.webkit.WebView.clearFormData()V") { _, _ in .void }
        register("android.webkit.WebView.setBackgroundColor(I)V") { _, _ in .void }
        register("android.webkit.WebView.setInitialScale(I)V") { _, _ in .void }
        register("android.webkit.WebView.setVisibility(I)V") { _, _ in .void }
        register("android.webkit.WebView.requestFocus()Z") { _, _ in .int(1) }
        register("android.webkit.WebView.getUrl()Ljava/lang/String;") { vm, args in
            guard let view = vm.payload(at: vm.handle(args, 0), as: NativeWebView.self) else { return .object(0) }
            return view.url.isEmpty ? .object(0) : .object(vm.stringHandle(view.url))
        }
        register("android.webkit.WebView.getOriginalUrl()Ljava/lang/String;") { vm, args in
            guard let view = vm.payload(at: vm.handle(args, 0), as: NativeWebView.self) else { return .object(0) }
            return view.url.isEmpty ? .object(0) : .object(vm.stringHandle(view.url))
        }
        register("android.webkit.WebView.getTitle()Ljava/lang/String;") { vm, args in
            guard let view = vm.payload(at: vm.handle(args, 0), as: NativeWebView.self) else { return .object(0) }
            return view.title.isEmpty ? .object(0) : .object(vm.stringHandle(view.title))
        }
        register("android.webkit.WebView.getProgress()I") { _, _ in .int(100) }

        let settings = "android.webkit.WebSettings"
        register("\(settings).setJavaScriptEnabled(Z)V") { vm, args in
            try vm.webSettings(args, 0, "WebSettings.setJavaScriptEnabled").javaScriptEnabled = vm.int(args, 1) != 0
            return .void
        }
        register("\(settings).setDomStorageEnabled(Z)V") { vm, args in
            try vm.webSettings(args, 0, "WebSettings.setDomStorageEnabled").domStorageEnabled = vm.int(args, 1) != 0
            return .void
        }
        register("\(settings).setDatabaseEnabled(Z)V") { vm, args in
            try vm.webSettings(args, 0, "WebSettings.setDatabaseEnabled").databaseEnabled = vm.int(args, 1) != 0
            return .void
        }
        register("\(settings).setUserAgentString(Ljava/lang/String;)V") { vm, args in
            let settings = try vm.webSettings(args, 0, "WebSettings.setUserAgentString")
            settings.userAgentString = vm.handle(args, 1) == 0 ? nil : vm.text(args, 1)
            return .void
        }
        register("\(settings).getUserAgentString()Ljava/lang/String;") { vm, args in
            let settings = try vm.webSettings(args, 0, "WebSettings.getUserAgentString")
            return .object(vm.stringHandle(settings.userAgentString ?? vm.webUserAgent ?? baseUserAgent))
        }
        for method in [
            "setLoadWithOverviewMode", "setUseWideViewPort", "setSupportZoom", "setBuiltInZoomControls",
            "setJavaScriptCanOpenWindowsAutomatically", "setDisplayZoomControls", "setAllowFileAccess",
            "setAllowContentAccess", "setMediaPlaybackRequiresUserGesture", "setSaveFormData",
            "setAppCacheEnabled", "setLoadsImagesAutomatically", "setBlockNetworkImage",
        ] {
            register("\(settings).\(method)(Z)V") { _, _ in .void }
        }
        for (method, type) in [
            ("setMixedContentMode", "I"), ("setCacheMode", "I"),
        ] {
            register("\(settings).\(method)(\(type))V") { _, _ in .void }
        }
    }

    /// Loads a page the way the WebView would: for real, through the app's
    /// browser view, then reports it to the view's client.
    func loadWebView(_ handle: UInt32, address: String) {
        guard let view = payload(at: handle, as: NativeWebView.self) else { return }
        view.url = address
        view.html = ""
        let userAgent = view.settings.userAgentString ?? view.userAgent
        if let solve = webChallenge, let outcome = solve(address, userAgent) {
            view.html = outcome.html
            view.title = outcome.title
            if !outcome.finalURL.isEmpty { view.url = outcome.finalURL }
            for cookie in outcome.cookies {
                WebCookieStore.shared.store(cookie)
            }
        }
        notifyWebClient(view, handle: handle, started: true)
        notifyWebClient(view, handle: handle, started: false)
    }

    /// Shows HTML the extension handed over instead of a page from the web.
    func showWebView(_ handle: UInt32, html: String) {
        guard let view = payload(at: handle, as: NativeWebView.self) else { return }
        view.html = html
        notifyWebClient(view, handle: handle, started: true)
        notifyWebClient(view, handle: handle, started: false)
    }

    func notifyWebClient(_ view: NativeWebView, handle: UInt32, started: Bool) {
        guard view.client != 0, !view.url.isEmpty else { return }
        let method = started ? "onPageStarted" : "onPageFinished"
        let descriptor = "(Landroid/webkit/WebView;Ljava/lang/String;)V"
        if responds(to: method, descriptor: descriptor, on: view.client) {
            _ = try? call(
                method: method,
                descriptor: descriptor,
                on: view.client,
                arguments: [.object(handle), .object(stringHandle(view.url))]
            )
        }
    }

    /// Answers the JavaScript an extension checks a loaded page with: its
    /// HTML, its title and its cookies, as JSON.
    func webViewScript(_ view: NativeWebView, script: String) -> Any? {
        let lower = script.lowercased()
        if lower.contains("outerhtml") || lower.contains("documentelement.innerhtml") || lower.contains("document.body.innerhtml") {
            return view.html
        }
        if lower.contains("document.title") {
            return view.title
        }
        if lower.contains("document.cookie") {
            let host = URL(string: view.url)?.host ?? ""
            let header = URL(string: view.url).flatMap { WebCookieStore.shared.header(for: $0) } ?? ""
            return header.isEmpty ? "\(host)=" : header
        }
        if lower.contains("document.readystate") {
            return "complete"
        }
        return nil
    }
}
