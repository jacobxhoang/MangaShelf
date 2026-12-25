//
//  UserFacingError.swift
//  Tachidoku
//
//  Turns system and network errors into sentences that say what happened and what to do,
//  instead of showing NSURLErrorDomain and "The operation couldn't be completed" in the UI.
//

import Foundation

enum UserFacingError {
    /// A sentence for an error the reader can act on. Errors that are already clear, such as
    /// one from an extension saying what the source answered, are kept as they are.
    static func message(for error: Error, fallback: String) -> String {
        if error is CancellationError { return "The request was cancelled." }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff:
                return "You're offline. Check your connection and try again."
            case .timedOut:
                return "The source took too long to answer. Try again."
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return "The source couldn't be reached. Check your connection and try again."
            case .networkConnectionLost:
                return "The connection dropped. Try again."
            case .cancelled:
                return "The request was cancelled."
            default:
                return fallback
            }
        }
        return sanitize(error.localizedDescription, fallback: fallback)
    }

    /// Clears the boilerplate out of an error string that was already turned into text and
    /// stored, such as a failed download's reason.
    static func sanitize(_ description: String, fallback: String) -> String {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        let markers = [
            "NSURLErrorDomain",
            "NSPOSIXErrorDomain",
            "NSLocalizedDescription",
            "The operation couldn’t be completed",
            "The operation couldn't be completed",
            "Error Domain="
        ]
        if markers.contains(where: { trimmed.contains($0) }) {
            if trimmed.contains("not connected to the Internet") || trimmed.contains("-1009") {
                return "You're offline. Check your connection and try again."
            }
            if trimmed.contains("timed out") || trimmed.contains("-1001") {
                return "The source took too long to answer. Try again."
            }
            if trimmed.contains("Could not connect") || trimmed.contains("Connection refused") {
                return "The source couldn't be reached. Check your connection and try again."
            }
            return fallback
        }
        return trimmed
    }
}
