//
//  ChapterNumberParser.swift
//  Yomu
//
//  Reads a chapter's number out of its name, as Mihon's ChapterRecognition does. Some sources
//  leave every chapter at -1 and say the number in the name instead ("Chapter 12.5", "Page
//  392"), which is what put "-1" in every row of a title's chapter list.
//

import Foundation

enum ChapterNumberParser {
    /// Words right before a chapter's number: the number after one of them is the chapter's.
    /// "Page" is there for the sources that number their chapters that way.
    private static let keywords = try! NSRegularExpression(
        pattern: #"(?i)\b(?:chapter|chap|chp|ch|episode|ep|page|pg|p|c|no|number|#)\s*\.?\s*#?"#
    )
    private static let number = try! NSRegularExpression(pattern: #"\d+(?:[.,]\d{1,2})?"#)
    private static let date = try! NSRegularExpression(pattern: #"\b\d{1,4}[-/.]\d{1,2}[-/.]\d{1,4}\b"#)
    private static let volume = try! NSRegularExpression(pattern: #"(?i)\b(?:volume|vol|v)\s*\.?\s*\d+(?:[.,]\d{1,2})?"#)

    /// The chapter's number: the one the source gave when it gave one, else the one its name
    /// carries, else -1.
    static func parse(title: String, name: String, number given: Double) -> Double {
        if given.isFinite, given >= 0 { return given }

        var text = cleaned(name)
        // The title's own numbers ("Mob Psycho 100", "86") are not the chapter's: cut it out.
        let titleText = cleaned(title)
        if !titleText.isEmpty, text.hasPrefix(titleText) {
            text = String(text.dropFirst(titleText.count))
        }

        // "Chapter 12" or "Page 392.5": the number right after the word is the one.
        if let match = keywords.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) {
            let rest = (text as NSString).substring(from: match.range.upperBound)
            if let found = number.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
               let value = numberValue((rest as NSString).substring(with: found.range)) {
                return value
            }
        }

        // Otherwise the numbers left once a volume ("Vol. 3") and a date ("2024-12-21") go.
        var rest = text
        for expression in [volume, date] {
            rest = expression.stringByReplacingMatches(
                in: rest,
                range: NSRange(rest.startIndex..., in: rest),
                withTemplate: " "
            )
        }

        let matches = number.matches(in: rest, range: NSRange(rest.startIndex..., in: rest))
        for match in matches {
            let token = (rest as NSString).substring(with: match.range)
            guard let value = numberValue(token) else { continue }
            // A year beside other numbers is a date, not the chapter.
            if matches.count > 1, token.count == 4, value >= 1900, value <= 2100 { continue }
            return value
        }

        return -1
    }

    /// The text with its escapes turned into plain characters, lowercased.
    private static func cleaned(_ text: String) -> String {
        var cleaned = text
        if cleaned.contains("&") {
            cleaned = cleaned
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&apos;", with: "'")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&nbsp;", with: " ")
            if cleaned.contains("&#") {
                cleaned = cleaned.replacingOccurrences(
                    of: #"&#(x?[0-9a-f]+);"#,
                    with: " ",
                    options: [.regularExpression, .caseInsensitive]
                )
            }
        }
        return cleaned.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func numberValue(_ token: String) -> Double? {
        Double(token.replacingOccurrences(of: ",", with: "."))
    }
}
