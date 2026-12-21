//
//  AppLogging.swift
//  MangaShelf
//
//  The app's logging as Nobuyomi's extension runtime uses it: AppLogger.plugin for
//  the log, and AppLogMessage.withoutAddresses for the text of a message.
//

import Foundation
import OSLog

enum AppLogger {
    static let plugin = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "app.MangaShelf",
        category: "Plugin"
    )
}

enum AppLogMessage {
    /// The text with memory addresses (0x1a2b...) taken out, so the same fault reads alike.
    static func withoutAddresses(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "0x[0-9a-fA-F]+") else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }
}
