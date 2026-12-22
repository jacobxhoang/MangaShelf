import Foundation

/// What went wrong when an extension asked its site for something, read from the error it threw, so
/// the screen can say it plainly ("the site refused the request") instead of showing "HTTP error 400".
nonisolated enum ExtensionFailure: Equatable, Sendable {
    /// The site answered with this HTTP status.
    case http(Int)
    case timedOut
    /// The site's address couldn't be reached at all.
    case unreachable
    case insecureConnection
    case other

    init(message: String, type: String?) {
        let type = type ?? ""
        if let status = Self.status(in: message) {
            self = .http(status)
        } else if type.hasSuffix("SocketTimeoutException") || type.hasSuffix("TimeoutException")
            || message.range(of: "timed out|timeout", options: [.regularExpression, .caseInsensitive]) != nil {
            self = .timedOut
        } else if type.hasSuffix("UnknownHostException") || type.hasSuffix("ConnectException")
            || type.hasSuffix("NoRouteToHostException")
            || message.range(of: "Unable to resolve host|Failed to connect", options: [.regularExpression, .caseInsensitive]) != nil {
            self = .unreachable
        } else if type.contains("SSL") || message.contains("SSLHandshake") || message.contains("CertPath") {
            self = .insecureConnection
        } else {
            self = .other
        }
    }

    /// The status in messages like "HTTP error 400", "HTTP 503 for …", "status code 404" or
    /// "Response code: 429"; nil when there is none.
    static func status(in message: String) -> Int? {
        let pattern = #"(?i)(?:\bHTTP(?:\s+error)?|status(?:\s+code)?|response\s+code)\s*[:=]?\s*\(?([1-5][0-9]{2})\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: message, range: NSRange(message.startIndex..., in: message)),
              let range = Range(match.range(at: 1), in: message),
              let code = Int(message[range]), code >= 400 else { return nil }
        return code
    }

    /// Worth asking once more by itself: the site is busy or briefly down, or the request timed out.
    var isTransient: Bool {
        switch self {
        case .http(let code): code == 408 || code == 429 || (500...599).contains(code) && code != 501
        case .timedOut: true
        case .unreachable, .insecureConnection, .other: false
        }
    }

    /// What happened and what may help, in a sentence or two; nil when nothing better than the
    /// extension's own words can be said.
    var explanation: String? {
        switch self {
        case .http(400):
            String(localized: "The site didn't accept the extension's request (HTTP 400). The site may have changed, so an update of the extension may fix it. Try again, or try another source.")
        case .http(let code) where code == 401 || code == 403:
            String(localized: "The site refused access (HTTP \(code)). Open its website from the source's menu to sign in or pass its check, then try again.")
        case .http(let code) where code == 404 || code == 410:
            String(localized: "The site no longer has this page (HTTP \(code)). It may have moved: refresh the title, or search for it again.")
        case .http(429):
            String(localized: "The site is getting too many requests (HTTP 429). Wait a minute, then try again.")
        case .http(let code) where code >= 500:
            String(localized: "The site is having trouble right now (HTTP \(code)). Try again in a little while.")
        case .http(let code):
            String(localized: "The site turned the request down (HTTP \(code)). Try again, or try another source.")
        case .timedOut:
            String(localized: "The site took too long to answer. Check your connection and try again.")
        case .unreachable:
            String(localized: "The site couldn't be reached. Check your connection; the site may also be down.")
        case .insecureConnection:
            String(localized: "A secure connection to the site couldn't be made. Try again, or try another source.")
        case .other:
            nil
        }
    }

    /// The plain explanation, with the extension's own words under it when they say more than the
    /// status alone.
    static func describe(message: String, type: String?) -> String {
        guard let explanation = ExtensionFailure(message: message, type: type).explanation else { return message }
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        let onlyStatus = trimmed.range(of: #"(?i)^HTTP(\s+error)?\s*[0-9]{3}\.?$"#, options: .regularExpression) != nil
        return trimmed.isEmpty || onlyStatus ? explanation : "\(explanation)\n\(trimmed)"
    }
}
