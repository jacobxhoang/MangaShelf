import Foundation
import UIKit
import WebKit

/// Passes Cloudflare's browser check in a hidden web view, so most blocked sources work without asking
/// anything. Checks that want a tap still need "Verify in Browser".
final class CloudflareSolver {
    static let shared = CloudflareSolver()

    private var running: [String: Task<Bool, Never>] = [:]
    private var failures: [String: Date] = [:]
    private static let timeout: TimeInterval = 14
    private static let retryAfter: TimeInterval = 120

    /// Whether the site of `url` let the app through. Callers for the same site share one check.
    func solve(_ url: URL) async -> Bool {
        guard let host = url.host(), UIApplication.shared.applicationState == .active else { return false }
        if let task = running[host] { return await task.value }
        if let failed = failures[host], Date().timeIntervalSince(failed) < Self.retryAfter { return false }
        let task = Task { await run(url) }
        running[host] = task
        let passed = await task.value
        running[host] = nil
        failures[host] = passed ? nil : Date()
        return passed
    }

    private func run(_ url: URL) async -> Bool {
        let store = ExtensionStore.shared
        await store.removeClearance(for: url)
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 390, height: 844), configuration: configuration)
        webView.customUserAgent = store.userAgent
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        webView.alpha = 0.02
        guard let window = Self.window else { return false }
        window.insertSubview(webView, at: 0)
        defer {
            webView.stopLoading()
            webView.removeFromSuperview()
        }
        webView.load(URLRequest(url: url))

        let started = Date()
        while Date().timeIntervalSince(started) < Self.timeout {
            try? await Task.sleep(for: .milliseconds(500))
            let cookies = await store.webViewCookies(for: url)
            guard cookies.contains(where: \.isSiteClearance) else { continue }
            do {
                try await store.passCookiesToHost(cookies, for: url)
                return true
            } catch {
                return false
            }
        }
        return false
    }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first { $0.isKeyWindow }
    }
}

extension HTTPCookie {
    /// The cookie a site's browser check sets once it passes: Cloudflare's, or Anubis's proof of work.
    nonisolated var isSiteClearance: Bool {
        name == "cf_clearance" || name.hasSuffix("anubis-auth")
    }
}
