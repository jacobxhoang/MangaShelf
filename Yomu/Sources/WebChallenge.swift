//
//  WebChallenge.swift
//  Yomu
//
//  The browser behind the runtime: a real web view opens the page a site
//  guards, lets its scripts and its verification run, and hands back the
//  cookies it earned — the way Tachimanga gets past Cloudflare.
//

import Foundation
import UIKit
import WebKit

final class WebChallenge {
    static let shared = WebChallenge()

    private init() {}

    /// How long the hidden view waits for a page to clear on its own.
    private static let quietTimeout: TimeInterval = 14

    /// Opens a page for real and waits until its challenge is past. A check the
    /// hidden view can't pass — one that wants a tap, a captcha's box — is
    /// shown over the app for the reader to pass, and the page it comes to is
    /// the answer.
    func solve(url: String, userAgent: String) -> WebChallengeResult? {
        guard let address = URL(string: url) else { return nil }
        let box = OutcomeBox()
        let done = DispatchSemaphore(value: 0)
        Task { @MainActor in
            let quick = await WebChallengePage.open(address: address, userAgent: userAgent, timeout: WebChallenge.quietTimeout)
            if let quick, !quick.isChallenge {
                box.result = quick
            } else {
                box.result = await WebChallengePrompt.shared.ask(address: address, userAgent: userAgent) ?? quick
            }
            done.signal()
        }
        done.wait()
        return box.result
    }
}

private final class OutcomeBox: @unchecked Sendable {
    var result: WebChallengeResult?
}

/// One page, loaded for real in WebKit.
@MainActor
private final class WebChallengePage: NSObject, WKNavigationDelegate, WKUIDelegate {
    private let webView: WKWebView

    private init(webView: WKWebView) {
        self.webView = webView
    }

    static func open(address: URL, userAgent: String, timeout: TimeInterval = 30) async -> WebChallengeResult? {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore.default()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        let webView = WKWebView(
            frame: CGRect(x: 0, y: 0, width: 1280, height: 1600),
            configuration: configuration
        )
        webView.customUserAgent = userAgent

        let page = WebChallengePage(webView: webView)
        webView.navigationDelegate = page
        webView.uiDelegate = page

        // The page has to be in the window to be treated as live: a web view
        // no one laid out gets its timers and frames throttled, and a
        // challenge that runs on either never clears.
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow } ?? UIApplication.shared.keyWindow
        if let window {
            webView.frame = CGRect(x: -2_000, y: 0, width: 1280, height: 1600)
            webView.alpha = 0.01
            window.addSubview(webView)
        }
        defer { webView.removeFromSuperview() }

        await page.seedCookies(for: address)
        webView.load(URLRequest(url: address))

        let past = await page.waitUntilPast(host: address.host ?? "", deadline: Date().addingTimeInterval(timeout))
        let html = (await page.evaluate("document.documentElement.outerHTML")) as? String ?? ""
        let title = (await page.evaluate("document.title")) as? String ?? ""
        let cookies = await page.cookies()
        webView.stopLoading()

        guard past || !html.isEmpty else { return nil }
        return WebChallengeResult(
            html: html,
            title: title,
            finalURL: webView.url?.absoluteString ?? address.absoluteString,
            cookies: cookies
        )
    }

    /// Puts the cookies the runtime already holds in front of the page, so a
    /// remembered login or a challenge cleared before is there from the start.
    func seedCookies(for address: URL) async {
        let existing = WebCookieStore.shared.cookies(for: address)
        guard !existing.isEmpty else { return }
        let store = webView.configuration.websiteDataStore.httpCookieStore
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let group = DispatchGroup()
            for stored in existing {
                var properties: [HTTPCookiePropertyKey: Any] = [
                    .name: stored.name,
                    .value: stored.value,
                    .domain: stored.domain.isEmpty ? (address.host ?? "") : stored.domain,
                    .path: stored.path,
                ]
                if let expires = stored.expiresAt {
                    properties[.expires] = Date(timeIntervalSince1970: expires)
                }
                if stored.secure {
                    properties[HTTPCookiePropertyKey("Secure")] = "TRUE"
                }
                guard let cookie = HTTPCookie(properties: properties) else { continue }
                group.enter()
                store.setCookie(cookie) { group.leave() }
            }
            group.notify(queue: .main) { continuation.resume() }
        }
    }

    private func evaluate(_ script: String) async -> Any? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Any?, Never>) in
            webView.evaluateJavaScript(script) { value, _ in
                continuation.resume(returning: value)
            }
        }
    }

    private func cookies() async -> [StoredCookie] {
        let all: [HTTPCookie] = await withCheckedContinuation { continuation in
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
        return all.map { WebCookieStore.stored($0) }
    }

    /// Waits for the page to settle past whatever stood in front of it: the
    /// challenge titles, then a beat on the page that finally loads.
    private func waitUntilPast(host: String, deadline: Date) async -> Bool {
        var settledAt: Date?
        while Date() < deadline {
            try? await Task.sleep(nanoseconds: 400_000_000)
            let title = (await evaluate("document.title")) as? String ?? ""
            let ready = (await evaluate("document.readyState")) as? String ?? ""
            let challenged = WebChallengeResult.isChallengeTitle(title)
            if ready == "complete", !challenged, !webView.isLoading {
                if settledAt == nil { settledAt = Date() }
                if let settledAt, Date().timeIntervalSince(settledAt) > 1.0 {
                    return true
                }
            } else {
                settledAt = nil
            }
        }
        return false
    }

    // MARK: - WKUIDelegate: a dialog is answered, never left waiting

    func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        completionHandler()
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
    }

    func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        completionHandler(defaultText)
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        decisionHandler(.allow)
    }
}
