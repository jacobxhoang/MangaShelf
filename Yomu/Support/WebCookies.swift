//
//  WebCookies.swift
//  Yomu
//
//  The cookies the runtime keeps: one store shared by the HTTP client, an
//  extension's CookieManager and CookieJar, and the app's browser view, so a
//  challenge solved once is remembered by every request that follows.
//

import Foundation
import WebKit

/// One cookie, as a site handed it over.
struct StoredCookie {
    var name: String
    var value: String
    var domain: String
    var path: String
    var expiresAt: TimeInterval?
    var secure: Bool
    var httpOnly: Bool

    var isExpired: Bool {
        guard let expiresAt else { return false }
        return expiresAt < Date().timeIntervalSince1970
    }
}

/// What a browser view hands back once a page has loaded, scripts and all.
struct WebChallengeResult {
    var html: String = ""
    var title: String = ""
    var finalURL: String = ""
    var cookies: [StoredCookie] = []

    /// The titles a check stands behind: Cloudflare's, Anubis's and the rest.
    static let challengeTitles: [String] = [
        "just a moment", "attention required", "checking your browser",
        "verify you are human", "verifying you are human", "please wait",
        "请稍候", "稍等", "confirmation",
    ]

    static func isChallengeTitle(_ title: String) -> Bool {
        let lower = title.lowercased()
        return challengeTitles.contains { lower.contains($0) }
    }

    /// Whether this page is the check itself, not the page behind it: a title
    /// or markup no browser would show a reader as content.
    var isChallenge: Bool {
        if Self.isChallengeTitle(title) { return true }
        let lower = String(html.prefix(8192)).lowercased()
        return lower.contains("challenge-platform") || lower.contains("cf-chl")
            || lower.contains("__cf_chl") || lower.contains("cf-turnstile")
            || lower.contains("verify you are human") || lower.contains("h-captcha")
    }
}

/// The cookies of a page loaded in a browser view, handed back as a cookie store
/// would: a challenge solved in it is kept by every request that follows.
extension WebChallengeResult {
    static func cookies(of webView: WKWebView) async -> [StoredCookie] {
        let all: [HTTPCookie] = await withCheckedContinuation { continuation in
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
        return all.map { WebCookieStore.stored($0) }
    }
}

final class WebCookieStore {
    static let shared = WebCookieStore()

    private let lock = NSLock()
    private var cookies: [StoredCookie] = []

    private init() {}

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        cookies.removeAll()
    }

    func store(_ cookie: StoredCookie) {
        guard !cookie.name.isEmpty, !cookie.isExpired else { return }
        lock.lock()
        defer { lock.unlock() }
        if let index = cookies.firstIndex(where: {
            $0.name == cookie.name && $0.domain == cookie.domain && $0.path == cookie.path
        }) {
            cookies[index] = cookie
        } else {
            cookies.append(cookie)
        }
    }

    func cookies(for url: URL) -> [StoredCookie] {
        guard let host = url.host?.lowercased() else { return [] }
        let path = url.path.isEmpty ? "/" : url.path
        let secure = url.scheme?.lowercased() == "https"
        lock.lock()
        defer { lock.unlock() }
        return cookies.filter { cookie in
            if cookie.isExpired { return false }
            if cookie.secure && !secure { return false }
            let domain = cookie.domain.lowercased()
            let bare = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
            let hostMatches = bare.isEmpty || host == bare || host.hasSuffix("." + bare)
            let cookiePath = cookie.path.isEmpty ? "/" : cookie.path
            let pathMatches = cookiePath == "/" || path.hasPrefix(cookiePath)
            return hostMatches && pathMatches
        }
    }

    func header(for url: URL) -> String? {
        let matching = cookies(for: url)
        guard !matching.isEmpty else { return nil }
        return matching.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    /// Keeps the cookies a response set, as the URL loading system read them.
    func store(response: URLResponse?, for url: URL) {
        guard let response, let http = response as? HTTPURLResponse else { return }
        var fields: [String: String] = [:]
        for (key, value) in http.allHeaderFields {
            fields["\(key)"] = "\(value)"
        }
        let found = HTTPCookie.cookies(withResponseHeaderFields: fields, for: url)
        for cookie in found {
            store(Self.stored(cookie))
        }
    }

    static func stored(_ cookie: HTTPCookie) -> StoredCookie {
        StoredCookie(
            name: cookie.name,
            value: cookie.value,
            domain: cookie.domain,
            path: cookie.path.isEmpty ? "/" : cookie.path,
            expiresAt: cookie.expiresDate?.timeIntervalSince1970,
            secure: cookie.isSecure,
            httpOnly: cookie.isHTTPOnly
        )
    }

    /// A Set-Cookie header line, as CookieManager.setCookie takes it.
    static func parse(setCookie header: String, for url: URL) -> StoredCookie? {
        let parts = header.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let first = parts.first, let equals = first.firstIndex(of: "=") else { return nil }
        let name = String(first[..<equals]).trimmingCharacters(in: .whitespaces)
        let value = String(first[first.index(after: equals)...]).trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }

        var domain = url.host ?? ""
        var path = "/"
        var expires: TimeInterval?
        var secure = false
        var httpOnly = false
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "GMT")
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"

        for part in parts.dropFirst() {
            let lower = part.lowercased()
            if lower == "secure" {
                secure = true
            } else if lower == "httponly" {
                httpOnly = true
            } else if lower.hasPrefix("domain=") {
                domain = String(part.dropFirst("domain=".count))
            } else if lower.hasPrefix("path=") {
                path = String(part.dropFirst("path=".count))
            } else if lower.hasPrefix("max-age=") {
                if let seconds = TimeInterval(String(part.dropFirst("max-age=".count))) {
                    expires = Date().timeIntervalSince1970 + seconds
                }
            } else if lower.hasPrefix("expires=") {
                let text = String(part.dropFirst("expires=".count))
                if let date = formatter.date(from: text) {
                    expires = date.timeIntervalSince1970
                }
            }
        }
        return StoredCookie(
            name: name,
            value: value,
            domain: domain,
            path: path.isEmpty ? "/" : path,
            expiresAt: expires,
            secure: secure,
            httpOnly: httpOnly
        )
    }
}

/// An okhttp3.Cookie: one the cookie jar handed an extension.
final class NativeCookie {
    let stored: StoredCookie

    init(_ stored: StoredCookie) {
        self.stored = stored
    }
}
