//
//  WebChallengePrompt.swift
//  Yomu
//
//  A check the hidden browser view couldn't pass on its own — one that wants a
//  tap, a captcha's box — shown over the screen that asked for it. The site's
//  clearance cookie is watched for; once it is set, the page is the answer.
//

import Foundation
import SwiftUI
import UIKit
import WebKit

@MainActor
final class WebChallengePrompt {
    static let shared = WebChallengePrompt()

    /// Sites whose check the reader closed, and when: they aren't asked again
    /// for a while.
    private var declined: [String: Date] = [:]
    private static let askAgainAfter: TimeInterval = 90

    /// Shows the check for `address` and returns what the page came to be, or
    /// nil when the reader closed it.
    func ask(address: URL, userAgent: String) async -> WebChallengeResult? {
        guard UIApplication.shared.applicationState == .active, let host = address.host,
              let top = Self.topController() else { return nil }
        if let closed = declined[host], Date().timeIntervalSince(closed) < Self.askAgainAfter { return nil }

        let browser = WebChallengeBrowser()
        let result = await withCheckedContinuation { (continuation: CheckedContinuation<WebChallengeResult?, Never>) in
            let session = PromptSession(continuation: continuation)
            let holder = ControllerHolder()
            let view = WebChallengePromptView(
                address: address,
                userAgent: userAgent,
                browser: browser,
                onFinished: { page in
                    holder.controller?.dismiss(animated: true)
                    session.finish(page)
                },
                onClose: {
                    holder.controller?.dismiss(animated: true)
                    session.finish(nil)
                }
            )
            let controller = UIHostingController(rootView: view)
            // Closing goes through Cancel or Done, so the outcome is always known.
            controller.isModalInPresentation = true
            holder.controller = controller
            top.present(controller, animated: true)
        }
        declined[host] = result == nil ? Date() : nil
        return result
    }

    /// The view controller on top: a check opened from the reader or player
    /// shows over it.
    private static func topController() -> UIViewController? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
        var top = window?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        return top
    }

    private final class PromptSession {
        var continuation: CheckedContinuation<WebChallengeResult?, Never>?

        init(continuation: CheckedContinuation<WebChallengeResult?, Never>) {
            self.continuation = continuation
        }

        func finish(_ page: WebChallengeResult?) {
            continuation?.resume(returning: page)
            continuation = nil
        }
    }

    private final class ControllerHolder {
        weak var controller: UIViewController?
    }
}

/// The web view of a page the reader is passing a check in: its address, its
/// cookies and what it came to be are read off it.
@MainActor
final class WebChallengeBrowser {
    weak var webView: WKWebView?

    /// The page as it is now: its HTML, title, address and cookies.
    func page() async -> WebChallengeResult? {
        guard let webView, let address = webView.url else { return nil }
        let title = await evaluate("document.title", in: webView)
        let html = await evaluate("document.documentElement.outerHTML", in: webView)
        let cookies = await WebChallengeResult.cookies(of: webView)
        return WebChallengeResult(html: html, title: title, finalURL: address.absoluteString, cookies: cookies)
    }

    /// Whether the site set its clearance cookie: the check is past.
    func isCleared(for address: URL) async -> Bool {
        guard let webView else { return false }
        let host = address.host ?? ""
        let cookies = await WebChallengeResult.cookies(of: webView)
        return cookies.contains { cookie in
            guard cookie.name == "cf_clearance" || cookie.name.hasSuffix("anubis-auth") else { return false }
            let domain = cookie.domain.hasPrefix(".") ? String(cookie.domain.dropFirst()) : cookie.domain
            return domain.isEmpty || host == domain || host.hasSuffix("." + domain)
        }
    }

    private func evaluate(_ script: String, in webView: WKWebView) async -> String {
        await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(script) { value, _ in
                continuation.resume(returning: value as? String ?? "")
            }
        }
    }
}

private struct WebChallengePromptView: View {
    let address: URL
    let userAgent: String
    let browser: WebChallengeBrowser
    let onFinished: (WebChallengeResult) -> Void
    let onClose: () -> Void

    @State private var finished = false

    var body: some View {
        NavigationStack {
            WebChallengePromptPage(browser: browser, address: address, userAgent: userAgent)
                .navigationTitle("Verify you are human")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") {
                            guard !finished else { return }
                            finished = true
                            onClose()
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            guard !finished else { return }
                            finished = true
                            Task {
                                if let page = await browser.page() {
                                    onFinished(page)
                                } else {
                                    onClose()
                                }
                            }
                        }
                    }
                }
        }
        .task(id: address) {
            while !Task.isCancelled, !finished {
                try? await Task.sleep(for: .milliseconds(500))
                guard !finished else { return }
                if await browser.isCleared(for: address) {
                    finished = true
                    if let page = await browser.page() {
                        onFinished(page)
                    } else {
                        onClose()
                    }
                    return
                }
            }
        }
    }
}

private struct WebChallengePromptPage: UIViewRepresentable {
    let browser: WebChallengeBrowser
    let address: URL
    let userAgent: String

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = userAgent
        browser.webView = webView
        webView.load(URLRequest(url: address))
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {}
}
