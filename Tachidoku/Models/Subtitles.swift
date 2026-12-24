//
//  Subtitles.swift
//  Tachidoku
//
//  Subtitle tracks an anime extension hands along with a video (WebVTT, SubRip or ASS),
//  turned into the cues the player shows over the video.
//

import Foundation

struct SubtitleCue: Hashable, Sendable {
    let start: Double
    let end: Double
    let text: String
}

enum Subtitles {
    /// The cues in a subtitle file, whatever its format; empty when nothing could be read.
    nonisolated static func cues(in data: Data) -> [SubtitleCue] {
        let text: String?
        if let utf8 = String(data: data, encoding: .utf8) {
            text = utf8
        } else if let utf16 = String(data: data, encoding: .utf16) {
            text = utf16
        } else {
            text = String(decoding: data, as: UTF8.self)
        }
        return cues(in: text ?? "")
    }

    nonisolated static func cues(in text: String) -> [SubtitleCue] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
        if normalized.contains("[Events]") || normalized.contains("Dialogue:") {
            return assCues(in: normalized)
        }
        return timedCues(in: normalized)
    }

    /// WebVTT and SubRip share their timing lines ("00:00:01.000 --> 00:00:03.000"); the cue's
    /// text is the lines that follow until the next blank one.
    private nonisolated static func timedCues(in text: String) -> [SubtitleCue] {
        var cues: [SubtitleCue] = []
        let lines = text.components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            let line = lines[index]
            guard let arrow = line.range(of: "-->") else {
                index += 1
                continue
            }
            let startText = String(line[..<arrow.lowerBound]).trimmingCharacters(in: .whitespaces)
            let rest = String(line[arrow.upperBound...]).trimmingCharacters(in: .whitespaces)
            // A WebVTT timing line may carry cue settings after the end time.
            let endText = rest.split(separator: " ", maxSplits: 1).first.map(String.init) ?? rest
            index += 1
            var payload: [String] = []
            while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).isEmpty {
                payload.append(lines[index])
                index += 1
            }
            guard let start = time(startText), let end = time(endText), end > start else { continue }
            let body = clean(payload.joined(separator: "\n"))
            if !body.isEmpty {
                cues.append(SubtitleCue(start: start, end: end, text: body))
            }
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// Advanced SubStation Alpha: "Dialogue: Layer,Start,End,Style,Name,MarginL,MarginR,MarginV,Effect,Text".
    private nonisolated static func assCues(in text: String) -> [SubtitleCue] {
        var cues: [SubtitleCue] = []
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("Dialogue:") else { continue }
            let body = line.dropFirst("Dialogue:".count)
            let fields = body.split(separator: ",", maxSplits: 9, omittingEmptySubsequences: false)
            guard fields.count >= 10 else { continue }
            let startText = fields[1].trimmingCharacters(in: .whitespaces)
            let endText = fields[2].trimmingCharacters(in: .whitespaces)
            guard let start = time(startText), let end = time(endText), end > start else { continue }
            var payload = String(fields[9])
            payload = payload.replacingOccurrences(of: "\\N", with: "\n")
            payload = payload.replacingOccurrences(of: "\\n", with: "\n")
            payload = payload.replacingOccurrences(of: "\\h", with: " ")
            let cleaned = clean(payload)
            if !cleaned.isEmpty {
                cues.append(SubtitleCue(start: start, end: end, text: cleaned))
            }
        }
        return cues.sorted { $0.start < $1.start }
    }

    /// Removes markup: WebVTT/SubRip tags like <i>, <c.class>, <00:01:02.000> and ASS override
    /// blocks like {\pos(10,20)}.
    private nonisolated static func clean(_ text: String) -> String {
        var result = text
        for pattern in ["\\{[^}]*\\}", "<[^>]*>"] {
            result = result.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return result
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A timing as subtitle files write it: "hh:mm:ss.mmm", "hh:mm:ss,mmm", "mm:ss.mmm" or
    /// ASS's "h:mm:ss.cc".
    nonisolated static func time(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count >= 2, parts.count <= 3 else { return nil }
        guard let seconds = Double(parts[parts.count - 1].replacingOccurrences(of: ",", with: ".")) else {
            return nil
        }
        guard let minutes = Int(parts[parts.count - 2]) else { return nil }
        let hours = parts.count == 3 ? Int(parts[0]) : 0
        guard let hours, hours >= 0, minutes >= 0, seconds >= 0 else { return nil }
        return Double(hours) * 3600 + Double(minutes) * 60 + seconds
    }
}
