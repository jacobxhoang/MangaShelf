//
//  StandInsTime.swift
//  Yomu
//
//  Stand-ins for the date and time libraries extensions reach for: java.util's
//  Calendar, Date, TimeZone and SimpleDateFormat, java.text's Collator, and
//  java.time's LocalDate, LocalDateTime, LocalTime, ZonedDateTime,
//  OffsetDateTime, Instant, ZoneId, ZoneOffset, Duration and DateTimeFormatter.
//

import Foundation

// MARK: - Payloads

final class NativeDate {
    var millis: Int64

    init(millis: Int64) {
        self.millis = millis
    }
}

final class NativeZone {
    let identifier: String
    let fixedSeconds: Int?

    init(_ identifier: String, fixedSeconds: Int? = nil) {
        self.identifier = identifier
        self.fixedSeconds = fixedSeconds
    }

    var timeZone: TimeZone {
        if let fixedSeconds, let zone = TimeZone(secondsFromGMT: fixedSeconds) { return zone }
        return TimeZone(identifier: identifier) ?? TimeZone(secondsFromGMT: 0) ?? TimeZone.current
    }

    func offsetSeconds(at date: Date) -> Int {
        if let fixedSeconds { return fixedSeconds }
        return timeZone.secondsFromGMT(for: date)
    }
}

final class NativeCalendar {
    var millis: Int64
    var zone: NativeZone

    init(millis: Int64, zone: NativeZone) {
        self.millis = millis
        self.zone = zone
    }
}

final class NativeSimpleDateFormat {
    var pattern: String
    var locale: String
    var zone: NativeZone?

    init(pattern: String, locale: String = "en_US_POSIX") {
        self.pattern = pattern
        self.locale = locale
    }
}

/// The parts of a local date and time, as java.time keeps them.
struct TimeFields: Equatable {
    var year = 1970
    var month = 1
    var day = 1
    var hour = 0
    var minute = 0
    var second = 0
    var nanos = 0
}

/// A value of java.time: a local date, time or date-time, a zoned or offset
/// date-time, or an instant.
final class NativeTemporal {
    enum Kind {
        case date
        case time
        case dateTime
        case zoned
        case offsetDateTime
        case instant
    }

    let kind: Kind
    var fields: TimeFields
    /// The zone of a zoned value, and the fixed offset of an offset value.
    var zone: NativeZone?
    var offsetSeconds: Int
    /// The moment itself, for an instant.
    var epochMillis: Int64

    init(
        kind: Kind,
        fields: TimeFields = TimeFields(),
        zone: NativeZone? = nil,
        offsetSeconds: Int = 0,
        epochMillis: Int64 = 0
    ) {
        self.kind = kind
        self.fields = fields
        self.zone = zone
        self.offsetSeconds = offsetSeconds
        self.epochMillis = epochMillis
    }

    /// The moment this value stands for, in milliseconds past the epoch.
    var millis: Int64 {
        switch kind {
        case .instant:
            return epochMillis
        case .zoned:
            guard let zone else { return TimeMath.millis(from: fields, offsetSeconds: 0) }
            return TimeMath.millis(from: fields, zone: zone)
        case .offsetDateTime:
            return TimeMath.millis(from: fields, offsetSeconds: offsetSeconds)
        case .date, .time, .dateTime:
            return TimeMath.millis(from: fields, offsetSeconds: 0)
        }
    }

    /// The offset a zoned value stands at where its zone puts it.
    var zonedOffsetSeconds: Int {
        guard let zone else { return offsetSeconds }
        if let fixed = zone.fixedSeconds { return fixed }
        let approx = TimeMath.millis(from: fields, offsetSeconds: 0)
        return zone.offsetSeconds(at: Date(timeIntervalSince1970: Double(approx) / 1000))
    }

    /// The fields a value reads as: an instant reads in UTC.
    var readableFields: TimeFields {
        if kind == .instant {
            return TimeMath.fields(fromMillis: epochMillis, offsetSeconds: 0)
        }
        return fields
    }
}

/// A java.time.Duration: a length of time, in nanoseconds.
final class NativeTimeDuration {
    var nanos: Int64

    init(nanos: Int64) {
        self.nanos = nanos
    }
}

/// A java.time.format.DateTimeFormatter, or the builder that makes one.
final class NativeDateTimeFormatter {
    var pattern: String?
    var locale: String
    var zone: NativeZone?

    init(pattern: String?, locale: String = "en_US_POSIX", zone: NativeZone? = nil) {
        self.pattern = pattern
        self.locale = locale
        self.zone = zone
    }
}

final class NativeFormatterBuilder {
    var pattern = ""
    var locale: String?
    var zone: NativeZone?
}

// MARK: - Time arithmetic

enum TimeMath {
    /// A Gregorian calendar fixed at an offset from UTC, so the same fields
    /// always read the same way, whatever the device's own zone is doing.
    static func calendar(offsetSeconds: Int) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: offsetSeconds) ?? TimeZone(identifier: "UTC") ?? TimeZone.current
        return calendar
    }

    static func date(from fields: TimeFields, calendar: Calendar) -> Date {
        var components = DateComponents()
        components.year = fields.year
        components.month = fields.month
        components.day = fields.day
        components.hour = fields.hour
        components.minute = fields.minute
        components.second = fields.second
        return calendar.date(from: components) ?? Date(timeIntervalSince1970: 0)
    }

    static func millis(from fields: TimeFields, offsetSeconds: Int) -> Int64 {
        let date = date(from: fields, calendar: calendar(offsetSeconds: offsetSeconds))
        return Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    static func millis(from fields: TimeFields, zone: NativeZone) -> Int64 {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone.timeZone
        let date = date(from: fields, calendar: calendar)
        return Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    static func fields(fromMillis millis: Int64, offsetSeconds: Int) -> TimeFields {
        fields(fromMillis: millis, calendar: calendar(offsetSeconds: offsetSeconds))
    }

    static func fields(fromMillis millis: Int64, calendar: Calendar) -> TimeFields {
        let seconds = Int64((Double(millis) / 1000).rounded(.down))
        let remainder = millis - seconds * 1000
        let date = Date(timeIntervalSince1970: Double(seconds))
        let parts = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: date
        )
        var fields = TimeFields()
        fields.year = parts.year ?? 1970
        fields.month = parts.month ?? 1
        fields.day = parts.day ?? 1
        fields.hour = parts.hour ?? 0
        fields.minute = parts.minute ?? 0
        fields.second = parts.second ?? 0
        fields.nanos = Int(min(max(remainder, 0), 999)) * 1_000_000
        return fields
    }
}

// MARK: - Zones and offsets

enum TimeZones {
    /// A zone from the text that names it: an id, "UTC", "Z" or an offset.
    static func named(_ text: String) -> NativeZone? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let upper = trimmed.uppercased()
        if upper == "Z" || upper == "UTC" || upper == "GMT" || upper == "UT" || upper == "GMT0" {
            return NativeZone("UTC", fixedSeconds: 0)
        }
        for prefix in ["GMT", "UTC", "UT"] where upper.hasPrefix(prefix) && upper.count > prefix.count {
            let rest = String(trimmed.dropFirst(prefix.count))
            if rest.hasPrefix("+") || rest.hasPrefix("-") {
                return offset(rest)
            }
        }
        if trimmed.hasPrefix("+") || trimmed.hasPrefix("-") {
            return offset(trimmed)
        }
        if TimeZone(identifier: trimmed) != nil {
            return NativeZone(trimmed)
        }
        if let zone = TimeZone(abbreviation: trimmed) {
            return NativeZone(trimmed, fixedSeconds: zone.secondsFromGMT())
        }
        return nil
    }

    /// A fixed offset such as "+09:00", "-0530" or "+05".
    static func offset(_ text: String) -> NativeZone? {
        let chars = Array(text)
        guard let first = chars.first, first == "+" || first == "-" else { return nil }
        let sign = first == "-" ? -1 : 1
        let rest = String(chars.dropFirst())
        guard !rest.isEmpty else { return nil }

        var hours = 0
        var minutes = 0
        var seconds = 0

        if rest.contains(":") {
            let parts = rest.split(separator: ":").map(String.init)
            guard let h = Int(parts.first ?? "") else { return nil }
            hours = h
            if parts.count > 1 { minutes = Int(parts[1]) ?? 0 }
            if parts.count > 2 { seconds = Int(parts[2]) ?? 0 }
        } else {
            guard rest.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
            switch rest.count {
            case 1, 2:
                hours = Int(rest) ?? 0
            case 3:
                hours = Int(rest.prefix(1)) ?? 0
                minutes = Int(rest.suffix(2)) ?? 0
            case 4:
                hours = Int(rest.prefix(2)) ?? 0
                minutes = Int(rest.suffix(2)) ?? 0
            case 6:
                hours = Int(rest.prefix(2)) ?? 0
                minutes = Int(rest.dropFirst(2).prefix(2)) ?? 0
                seconds = Int(rest.suffix(2)) ?? 0
            default:
                return nil
            }
        }

        let total = sign * (hours * 3600 + minutes * 60 + seconds)
        return NativeZone(offsetText(total), fixedSeconds: total)
    }

    /// A fixed offset written the way ZoneOffset prints it: "Z" or "+09:00".
    static func offsetText(_ seconds: Int) -> String {
        if seconds == 0 { return "Z" }
        let sign = seconds < 0 ? "-" : "+"
        let magnitude = Swift.abs(seconds)
        let hours = magnitude / 3600
        let minutes = (magnitude % 3600) / 60
        let remainder = magnitude % 60
        if remainder > 0 {
            return String(format: "%@%02d:%02d:%02d", sign, hours, minutes, remainder)
        }
        return String(format: "%@%02d:%02d", sign, hours, minutes)
    }

    /// A fixed offset written the way ZoneId prints it: "+09:00" or "Z".
    static func zoneText(_ seconds: Int) -> String {
        offsetText(seconds)
    }
}

// MARK: - Patterns

struct ParsedTime {
    var fields = TimeFields()
    var offsetSeconds: Int?
    var zone: NativeZone?
    var hasDate = false
    var hasTime = false
    var isPM: Bool?
    var dayOfYear: Int?
}

/// java.time's pattern letters: the same ones DateFormatter knows, with a
/// few renamed, so a pattern can be handed to it after a small rewrite.
enum TimePattern {
    static func icuPattern(_ pattern: String) -> String {
        let chars = Array(pattern)
        var out = ""
        var index = 0
        var inQuote = false

        while index < chars.count {
            let ch = chars[index]
            if ch == "'" {
                if index + 1 < chars.count, chars[index + 1] == "'" {
                    out.append("'")
                    index += 2
                    continue
                }
                inQuote.toggle()
                out.append("'")
                index += 1
                continue
            }
            if inQuote {
                out.append(ch)
                index += 1
                continue
            }
            if ch.isLetter {
                var count = 0
                var probe = index
                while probe < chars.count, chars[probe] == ch {
                    count += 1
                    probe += 1
                }
                out += convertRun(ch, count)
                index = probe
                continue
            }
            out.append(ch)
            index += 1
        }
        return out
    }

    private static func convertRun(_ ch: Character, _ count: Int) -> String {
        let replacement: Character
        switch ch {
        case "u", "Y":
            replacement = "y"
        case "L":
            replacement = "M"
        case "e", "c":
            replacement = "E"
        default:
            replacement = ch
        }
        return String(repeating: replacement, count: count)
    }

    static func format(_ temporal: NativeTemporal, pattern: String, locale: String, zone: NativeZone?) -> String {
        let (date, displayZone) = displayValue(temporal, zone: zone)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: locale.isEmpty ? "en_US_POSIX" : locale)
        formatter.timeZone = displayZone.timeZone
        formatter.dateFormat = icuPattern(pattern)
        return formatter.string(from: date)
    }

    static func format(date: Date, pattern: String, locale: String, zone: NativeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: locale.isEmpty ? "en_US_POSIX" : locale)
        formatter.timeZone = zone.timeZone
        formatter.dateFormat = icuPattern(pattern)
        return formatter.string(from: date)
    }

    /// The moment to show and the zone to show it in.
    static func displayValue(_ temporal: NativeTemporal, zone: NativeZone?) -> (Date, NativeZone) {
        switch temporal.kind {
        case .instant:
            let chosen = zone ?? NativeZone("UTC", fixedSeconds: 0)
            return (Date(timeIntervalSince1970: Double(temporal.epochMillis) / 1000), chosen)
        case .zoned, .offsetDateTime:
            let offset = temporal.kind == .zoned ? temporal.zonedOffsetSeconds : temporal.offsetSeconds
            let ownZone = temporal.kind == .zoned
                ? (temporal.zone ?? NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset))
                : NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset)
            let chosen = zone ?? ownZone
            return (Date(timeIntervalSince1970: Double(temporal.millis) / 1000), chosen)
        case .date, .time, .dateTime:
            let chosen = NativeZone("UTC", fixedSeconds: 0)
            let moment = TimeMath.millis(from: temporal.fields, offsetSeconds: 0)
            return (Date(timeIntervalSince1970: Double(moment) / 1000), chosen)
        }
    }

    /// Reads text with a pattern; falls back to the shapes sites usually write.
    static func parsed(_ text: String, pattern: String?, locale: String, zone: NativeZone?) -> ParsedTime? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if let pattern, !pattern.isEmpty {
            var value = ParsedTime()
            if read(trimmed, into: &value, pattern: pattern, locale: locale) {
                return value
            }
            return nil
        }

        // No pattern: an ISO 8601 form, read by the system's own reader.
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = iso.date(from: trimmed)
        if date == nil {
            iso.formatOptions = [.withInternetDateTime]
            date = iso.date(from: trimmed)
        }
        if let date {
            let millis = Int64((date.timeIntervalSince1970 * 1000).rounded())
            var value = ParsedTime()
            value.fields = TimeMath.fields(fromMillis: millis, offsetSeconds: 0)
            value.offsetSeconds = 0
            value.zone = NativeZone("UTC", fixedSeconds: 0)
            value.hasDate = true
            value.hasTime = trimmed.contains("T") || trimmed.contains(":")
            return value
        }

        for fallback in [
            "yyyy-MM-dd",
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd'T'HH:mm",
            "dd/MM/yyyy",
            "MM/dd/yyyy",
            "yyyy/MM/dd",
        ] {
            var value = ParsedTime()
            if read(trimmed, into: &value, pattern: fallback, locale: "en_US_POSIX") {
                return value
            }
        }
        return nil
    }

    static func read(_ text: String, into value: inout ParsedTime, pattern: String, locale: String) -> Bool {
        var reader = TimePatternReader(pattern: Array(pattern), text: Array(text), locale: locale)
        var result = value
        guard reader.run(into: &result) else { return false }
        value = result
        return true
    }
}

private struct TimePatternReader {
    static let englishMonths = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December",
    ]
    static let englishShortMonths = [
        "Jan", "Feb", "Mar", "Apr", "May", "Jun",
        "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
    ]
    static let englishDays = [
        "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday",
    ]
    static let englishShortDays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    let pattern: [Character]
    var p = 0
    let text: [Character]
    var t = 0

    let monthCandidates: [(name: String, month: Int)]
    let dayCandidates: [String]
    let amSymbol: String
    let pmSymbol: String

    init(pattern: [Character], text: [Character], locale: String) {
        self.pattern = pattern
        self.text = text

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: locale.isEmpty ? "en_US_POSIX" : locale)
        let localeMonths = formatter.monthSymbols ?? []
        let localeShortMonths = formatter.shortMonthSymbols ?? []
        let localeDays = formatter.weekdaySymbols ?? []
        let localeShortDays = formatter.shortWeekdaySymbols ?? []
        amSymbol = formatter.amSymbol ?? "AM"
        pmSymbol = formatter.pmSymbol ?? "PM"

        var months: [(name: String, month: Int)] = []
        for (list, offset) in [(localeMonths, 0), (localeShortMonths, 0), (TimePatternReader.englishMonths, 0), (TimePatternReader.englishShortMonths, 0)] {
            for (index, name) in list.enumerated() where index < 12 {
                let cleaned = name.trimmingCharacters(in: CharacterSet(charactersIn: "."))
                guard !cleaned.isEmpty else { continue }
                let month = (index + offset) % 12 + 1
                months.append((cleaned, month))
            }
        }
        monthCandidates = months.sorted { left, right in
            if left.name.count == right.name.count { return left.month < right.month }
            return left.name.count > right.name.count
        }
        dayCandidates = (localeDays + localeShortDays + TimePatternReader.englishDays + TimePatternReader.englishShortDays)
            .filter { !$0.isEmpty }
            .sorted { $0.count > $1.count }
    }

    mutating func run(into result: inout ParsedTime) -> Bool {
        guard read(into: &result, closing: nil) else { return false }
        guard t == text.count else { return false }

        if let isPM = result.isPM {
            if isPM {
                if result.fields.hour < 12 { result.fields.hour += 12 }
            } else if result.fields.hour == 12 {
                result.fields.hour = 0
            }
        }

        // A day of the year stands for a date once the year is known.
        if let dayOfYear = result.dayOfYear, result.hasDate == false {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? TimeZone.current
            var components = DateComponents()
            components.year = result.fields.year
            components.day = dayOfYear
            if let date = calendar.date(from: components) {
                let parts = calendar.dateComponents([.month, .day], from: date)
                result.fields.month = parts.month ?? 1
                result.fields.day = parts.day ?? 1
                result.hasDate = true
            }
        }
        return true
    }

    private mutating func read(into result: inout ParsedTime, closing: Character?) -> Bool {
        while p < pattern.count {
            let ch = pattern[p]

            if let closing, ch == closing {
                return true
            }

            if ch == "'" {
                if !readQuote() { return false }
                continue
            }

            if ch == "[" {
                let mark = p
                let textMark = t
                p += 1
                var attempt = result
                if read(into: &attempt, closing: "]") {
                    result = attempt
                    p += 1
                } else {
                    t = textMark
                    p = mark + 1
                    var depth = 0
                    while p < pattern.count {
                        if pattern[p] == "[" { depth += 1 }
                        if pattern[p] == "]" {
                            if depth == 0 { p += 1; break }
                            depth -= 1
                        }
                        p += 1
                    }
                }
                continue
            }

            if ch == "]" {
                p += 1
                continue
            }

            if ch.isLetter {
                var count = 0
                while p < pattern.count, pattern[p] == ch {
                    count += 1
                    p += 1
                }
                if !readField(ch, count, into: &result) { return false }
                continue
            }

            p += 1
            if ch.isWhitespace {
                while t < text.count, text[t].isWhitespace { t += 1 }
            } else {
                guard t < text.count, text[t] == ch else { return false }
                t += 1
            }
        }
        return closing == nil
    }

    private mutating func readQuote() -> Bool {
        p += 1
        if p < pattern.count, pattern[p] == "'" {
            p += 1
            guard t < text.count, text[t] == "'" else { return false }
            t += 1
            return true
        }
        while p < pattern.count {
            let ch = pattern[p]
            if ch == "'" {
                if p + 1 < pattern.count, pattern[p + 1] == "'" {
                    p += 2
                    guard t < text.count, text[t] == "'" else { return false }
                    t += 1
                    continue
                }
                p += 1
                return true
            }
            p += 1
            if ch.isWhitespace {
                while t < text.count, text[t].isWhitespace { t += 1 }
            } else {
                guard t < text.count, text[t] == ch else { return false }
                t += 1
            }
        }
        return true
    }

    private mutating func readField(_ ch: Character, _ count: Int, into result: inout ParsedTime) -> Bool {
        switch ch {
        case "y", "u":
            let limit = count == 2 ? 2 : Swift.max(count, 4)
            guard let value = readNumber(min: 1, max: limit, signed: true) else { return false }
            if count == 2, value >= 0, value < 100 {
                result.fields.year = 2000 + value
            } else {
                result.fields.year = value
            }
            result.hasDate = true
            return true

        case "M", "L":
            if count <= 2 {
                guard let value = readNumber(min: 1, max: 2), (1...12).contains(value) else { return false }
                result.fields.month = value
            } else {
                guard let month = readMonth() else { return false }
                result.fields.month = month
            }
            result.hasDate = true
            return true

        case "d":
            guard let value = readNumber(min: 1, max: 2), (1...31).contains(value) else { return false }
            result.fields.day = value
            result.hasDate = true
            return true

        case "D":
            guard let value = readNumber(min: 1, max: 3) else { return false }
            result.dayOfYear = value
            return true

        case "H", "k", "h", "K":
            guard let value = readNumber(min: 1, max: 2) else { return false }
            result.fields.hour = (ch == "k" && value == 24) ? 0 : value
            result.hasTime = true
            return true

        case "m":
            guard let value = readNumber(min: 1, max: 2), (0...59).contains(value) else { return false }
            result.fields.minute = value
            result.hasTime = true
            return true

        case "s":
            guard let value = readNumber(min: 1, max: 2), (0...60).contains(value) else { return false }
            result.fields.second = value
            result.hasTime = true
            return true

        case "S":
            // A fraction of a second reads as many digits as the text has,
            // whatever the pattern's count: the sites write more of them than
            // the pattern asks for.
            guard let value = readFraction(max: 9) else { return false }
            result.fields.nanos = value
            result.hasTime = true
            return true

        case "a":
            if match(amSymbol) {
                result.isPM = false
                return true
            }
            if match(pmSymbol) {
                result.isPM = true
                return true
            }
            if match("AM") {
                result.isPM = false
                return true
            }
            if match("PM") {
                result.isPM = true
                return true
            }
            return false

        case "E", "e", "c":
            if matchAny(dayCandidates) { return true }
            return skipLetters()

        case "G":
            for era in ["Anno Domini", "Before Christ", "AD", "BC", "CE", "BCE"] where match(era) {
                return true
            }
            return skipLetters()

        case "z":
            return readZoneName(into: &result)

        case "V":
            if count >= 2 {
                return readZoneID(into: &result)
            }
            for name in ["UTC", "GMT", "Z"] where match(name) {
                result.offsetSeconds = 0
                result.zone = NativeZone("UTC", fixedSeconds: 0)
                return true
            }
            return true

        case "X", "x", "Z":
            return readOffset(into: &result, localized: false)

        case "O":
            return readOffset(into: &result, localized: true)

        case "w", "W", "Q", "q", "F":
            return readNumber(min: count, max: count) != nil

        case "n", "N":
            return readNumber(min: 1, max: 9) != nil

        default:
            return skipLetters()
        }
    }

    private mutating func readNumber(min: Int, max: Int, signed: Bool = false) -> Int? {
        let start = t
        var sign = 1
        if signed, t < text.count, text[t] == "-" || text[t] == "+" {
            if text[t] == "-" { sign = -1 }
            t += 1
        }
        var value = 0
        var digits = 0
        while t < text.count, digits < max, text[t].isASCII, text[t].isNumber, let digit = text[t].wholeNumberValue {
            value = value * 10 + digit
            digits += 1
            t += 1
        }
        guard digits >= min else {
            t = start
            return nil
        }
        return sign * value
    }

    private mutating func readFraction(max: Int) -> Int? {
        var value = 0
        var digits = 0
        while t < text.count, digits < max, text[t].isASCII, text[t].isNumber, let digit = text[t].wholeNumberValue {
            value = value * 10 + digit
            digits += 1
            t += 1
        }
        guard digits > 0 else { return nil }
        var nanos = value
        for _ in digits..<9 { nanos *= 10 }
        return nanos
    }

    private mutating func match(_ literal: String) -> Bool {
        guard !literal.isEmpty else { return false }
        let lowered = Array(literal.lowercased())
        guard t + lowered.count <= text.count else { return false }
        for (offset, expected) in lowered.enumerated() {
            let actual = text[t + offset].lowercased().first ?? text[t + offset]
            if actual != expected { return false }
        }
        t += lowered.count
        return true
    }

    private mutating func matchAny(_ candidates: [String]) -> Bool {
        for candidate in candidates where !candidate.isEmpty {
            let saved = t
            if match(candidate) { return true }
            t = saved
        }
        return false
    }

    private mutating func readMonth() -> Int? {
        for candidate in monthCandidates {
            let saved = t
            if match(candidate.name) { return candidate.month }
            t = saved
        }
        return nil
    }

    private mutating func skipLetters() -> Bool {
        while t < text.count, text[t].isLetter { t += 1 }
        return true
    }

    private func isZoneCharacter(_ ch: Character) -> Bool {
        ch.isLetter || ch.isNumber || ch == "/" || ch == "_" || ch == "+" || ch == "-" || ch == "." || ch == ":"
    }

    private mutating func readZoneID(into result: inout ParsedTime) -> Bool {
        let start = t
        while t < text.count, isZoneCharacter(text[t]) { t += 1 }
        guard t > start else { return false }
        let name = String(text[start..<t])
        guard let zone = TimeZones.named(name) else {
            t = start
            return false
        }
        result.zone = zone
        if let fixed = zone.fixedSeconds { result.offsetSeconds = fixed }
        return true
    }

    private mutating func readZoneName(into result: inout ParsedTime) -> Bool {
        let start = t
        while t < text.count, isZoneCharacter(text[t]) { t += 1 }
        guard t > start else { return false }
        let name = String(text[start..<t])
        if let zone = TimeZones.named(name) {
            result.zone = zone
            if let fixed = zone.fixedSeconds { result.offsetSeconds = fixed }
        }
        return true
    }

    private mutating func readOffset(into result: inout ParsedTime, localized: Bool) -> Bool {
        let start = t

        if localized {
            for prefix in ["GMT", "UTC", "UT"] where match(prefix) {
                if t >= text.count || !(text[t] == "+" || text[t] == "-") {
                    result.offsetSeconds = 0
                    result.zone = NativeZone("UTC", fixedSeconds: 0)
                    return true
                }
                break
            }
            if t == start {
                t = start
                return false
            }
        }

        if t < text.count, text[t] == "Z" || text[t] == "z" {
            t += 1
            result.offsetSeconds = 0
            result.zone = NativeZone("UTC", fixedSeconds: 0)
            return true
        }

        guard t < text.count, text[t] == "+" || text[t] == "-" else {
            t = start
            return false
        }

        let sign: Int = text[t] == "-" ? -1 : 1
        t += 1
        guard let hours = readNumber(min: 2, max: 2) else {
            t = start
            return false
        }
        var minutes = 0
        var seconds = 0
        if t < text.count, text[t] == ":" {
            t += 1
            if let value = readNumber(min: 2, max: 2) { minutes = value }
            if t < text.count, text[t] == ":" {
                t += 1
                if let value = readNumber(min: 2, max: 2) { seconds = value }
            }
        } else if t < text.count, text[t].isASCII, text[t].isNumber, let value = readNumber(min: 2, max: 2) {
            minutes = value
        }

        let total = sign * (hours * 3600 + minutes * 60 + seconds)
        result.offsetSeconds = total
        result.zone = NativeZone(TimeZones.offsetText(total), fixedSeconds: total)
        return true
    }
}

// MARK: - Reading values

extension VirtualMachine {
    /// A double argument, from the two register words it takes.
    func double(_ arguments: [UInt32], _ index: Int) -> Double {
        let low = handle(arguments, index)
        let high = handle(arguments, index + 1)
        return Double(bitPattern: UInt64(low) | UInt64(high) << 32)
    }

    func float(_ arguments: [UInt32], _ index: Int) -> Float {
        Float(bitPattern: handle(arguments, index))
    }

    func temporal(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeTemporal {
        guard let value = payload(at: handle(arguments, index), as: NativeTemporal.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not a date or time")
        }
        return value
    }

    func timeFormatter(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeDateTimeFormatter {
        guard let value = payload(at: handle(arguments, index), as: NativeDateTimeFormatter.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not a DateTimeFormatter")
        }
        return value
    }

    func timeZoneValue(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeZone {
        if let zone = payload(at: handle(arguments, index), as: NativeZone.self) { return zone }
        if let enumerator = payload(at: handle(arguments, index), as: NativeEnum.self) {
            return NativeZone(enumerator.name, fixedSeconds: 0)
        }
        throw InterpreterError.malformed("\(name) on a value that is not a zone")
    }

    func calendarValue(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeCalendar {
        guard let value = payload(at: handle(arguments, index), as: NativeCalendar.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not a Calendar")
        }
        return value
    }

    func dateValue(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeDate {
        guard let value = payload(at: handle(arguments, index), as: NativeDate.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not a Date")
        }
        return value
    }

    /// The time zone a formatter or a locale-holder names, if it names one.
    func timeZoneNamed(_ text: String) -> NativeZone? {
        TimeZones.named(text)
    }

    func temporalHandle(_ kind: NativeTemporal.Kind, _ fields: TimeFields, zone: NativeZone? = nil, offsetSeconds: Int = 0, epochMillis: Int64 = 0) -> UInt32 {
        let name: String
        switch kind {
        case .date: name = "java.time.LocalDate"
        case .time: name = "java.time.LocalTime"
        case .dateTime: name = "java.time.LocalDateTime"
        case .zoned: name = "java.time.ZonedDateTime"
        case .offsetDateTime: name = "java.time.OffsetDateTime"
        case .instant: name = "java.time.Instant"
        }
        return allocateForeign(
            name,
            NativeTemporal(kind: kind, fields: fields, zone: zone, offsetSeconds: offsetSeconds, epochMillis: epochMillis)
        )
    }

    /// Makes the value a typed parse asked for out of what the text held.
    func temporalFromParsed(_ parsed: ParsedTime, kind: NativeTemporal.Kind, fallbackZone: NativeZone?, name: String) throws -> RuntimeValue {
        switch kind {
        case .date:
            return .object(temporalHandle(.date, parsed.fields))
        case .time:
            return .object(temporalHandle(.time, parsed.fields))
        case .dateTime:
            return .object(temporalHandle(.dateTime, parsed.fields))
        case .instant:
            let millis: Int64
            if let zone = parsed.zone ?? fallbackZone {
                if let fixed = zone.fixedSeconds {
                    millis = TimeMath.millis(from: parsed.fields, offsetSeconds: fixed)
                } else {
                    millis = TimeMath.millis(from: parsed.fields, zone: zone)
                }
            } else if let offset = parsed.offsetSeconds {
                millis = TimeMath.millis(from: parsed.fields, offsetSeconds: offset)
            } else {
                millis = TimeMath.millis(from: parsed.fields, offsetSeconds: 0)
            }
            return .object(temporalHandle(.instant, parsed.fields, epochMillis: millis))
        case .offsetDateTime:
            let offset = parsed.offsetSeconds ?? parsed.zone?.fixedSeconds ?? fallbackZone?.fixedSeconds ?? 0
            let zone = NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset)
            return .object(temporalHandle(.offsetDateTime, parsed.fields, zone: zone, offsetSeconds: offset))
        case .zoned:
            var zone = parsed.zone ?? fallbackZone
            if zone == nil, let offset = parsed.offsetSeconds {
                zone = NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset)
            }
            let chosen = zone ?? NativeZone("UTC", fixedSeconds: 0)
            return .object(temporalHandle(
                .zoned,
                parsed.fields,
                zone: chosen,
                offsetSeconds: chosen.fixedSeconds ?? 0
            ))
        }
    }

    /// Reads text with a formatter, for the typed parse methods.
    func parsedTemporal(_ arguments: [UInt32], textIndex: Int, formatterIndex: Int, name: String) throws -> ParsedTime {
        let text = text(arguments, textIndex)
        var pattern: String?
        var locale = "en_US_POSIX"
        var zone: NativeZone?
        if let formatter = payload(at: handle(arguments, formatterIndex), as: NativeDateTimeFormatter.self) {
            pattern = formatter.pattern
            locale = formatter.locale
            zone = formatter.zone
        }
        guard let parsed = TimePattern.parsed(text, pattern: pattern, locale: locale, zone: zone) else {
            throw InterpreterError.javaException("DateTimeParseException: \(name) could not read \"\(text)\"")
        }
        return parsed
    }

    func formatterZone(_ arguments: [UInt32], _ index: Int) -> NativeZone? {
        payload(at: handle(arguments, index), as: NativeDateTimeFormatter.self)?.zone
    }

    func formatterLocale(_ arguments: [UInt32], _ index: Int) -> String {
        payload(at: handle(arguments, index), as: NativeDateTimeFormatter.self)?.locale ?? "en_US_POSIX"
    }
}

// MARK: - Install

extension VirtualMachine {
    func installTimeStandIns() {
        installClockStandIns()
        installTimeZoneStandIns()
        installCalendarStandIns()
        installDateStandIns()
        installSimpleDateFormatStandIns()
        installCollatorStandIns()
        installJavaTimeStandIns()
        installFormatterStandIns()
        installRandomStandIns()
    }

    // MARK: Clock and system

    private func installClockStandIns() {
        register("java.lang.System.currentTimeMillis()J") { _, _ in
            .long(Int64((Date().timeIntervalSince1970 * 1000).rounded()))
        }
        register("java.lang.System.nanoTime()J") { _, _ in
            .long(Int64(ProcessInfo.processInfo.systemUptime * 1_000_000_000))
        }
        register("java.lang.System.lineSeparator()Ljava/lang/String;") { vm, _ in
            .object(vm.stringHandle("\n"))
        }
        register("java.lang.System.identityHashCode(Ljava/lang/Object;)I") { vm, args in
            .int(Int32(bitPattern: vm.handle(args, 0)))
        }
        // System properties: what an extension asks about the machine it runs on.
        func systemProperty(_ name: String) -> String? {
            switch name {
            case "os.name": return "Linux"
            case "os.arch": return "aarch64"
            case "file.separator": return "/"
            case "path.separator": return ":"
            case "line.separator": return "\n"
            case "file.encoding", "native.encoding": return "UTF-8"
            case "java.version", "java.specification.version": return "21"
            case "java.class.version": return "65.0"
            case "java.io.tmpdir", "user.dir": return NSTemporaryDirectory()
            case "user.home": return NSHomeDirectory()
            case "http.agent": return browserUserAgent
            default: return nil
            }
        }
        register("java.lang.System.getProperty(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            guard let value = systemProperty(vm.text(args, 0)) else { return .object(0) }
            return .object(vm.stringHandle(value))
        }
        register("java.lang.System.getProperty(Ljava/lang/String;Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            if let value = systemProperty(vm.text(args, 0)) { return .object(vm.stringHandle(value)) }
            return .object(vm.handle(args, 1))
        }
        register("java.lang.System.getenv(Ljava/lang/String;)Ljava/lang/String;") { vm, args in
            guard let value = ProcessInfo.processInfo.environment[vm.text(args, 0)] else { return .object(0) }
            return .object(vm.stringHandle(value))
        }
        register("java.lang.System.arraycopy(Ljava/lang/Object;ILjava/lang/Object;II)V") { vm, args in
            let source = vm.handle(args, 0)
            let sourceIndex = Int(vm.int(args, 1))
            let target = vm.handle(args, 2)
            let targetIndex = Int(vm.int(args, 3))
            let count = Int(vm.int(args, 4))
            guard case .array(let from)? = vm.object(at: source),
                  case .array(let to)? = vm.object(at: target),
                  sourceIndex >= 0, targetIndex >= 0, count >= 0,
                  sourceIndex + count <= from.words.count, targetIndex + count <= to.words.count
            else { return .void }
            let slice = Array(from.words[sourceIndex..<(sourceIndex + count)])
            to.words.replaceSubrange(targetIndex..<(targetIndex + count), with: slice)
            return .void
        }
        register("java.lang.Thread.sleep(J)V") { vm, args in
            let millis = vm.long(args, 0)
            if millis > 0, millis < 5_000 {
                Thread.sleep(forTimeInterval: Double(millis) / 1000)
            }
            return .void
        }
        register("java.lang.Thread.currentThread()Ljava/lang/Thread;") { vm, _ in
            .object(vm.runtimeInstance("java.lang.Thread"))
        }
        register("java.lang.Thread.getName()Ljava/lang/String;") { vm, _ in
            .object(vm.stringHandle("main"))
        }
        register("java.lang.Thread.interrupt()V") { _, _ in .void }
    }

    // MARK: TimeZone and Locale

    private func installTimeZoneStandIns() {
        register("java.util.TimeZone.getTimeZone(Ljava/lang/String;)Ljava/util/TimeZone;") { vm, args in
            let name = vm.text(args, 0)
            let zone = TimeZones.named(name) ?? NativeZone("UTC", fixedSeconds: 0)
            return .object(vm.allocateForeign("java.util.TimeZone", zone))
        }
        register("java.util.TimeZone.getDefault()Ljava/util/TimeZone;") { vm, _ in
            .object(vm.allocateForeign("java.util.TimeZone", NativeZone(TimeZone.current.identifier, fixedSeconds: TimeZone.current.secondsFromGMT())))
        }
        register("java.util.TimeZone.getID()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(try vm.timeZoneValue(args, 0, "TimeZone.getID").identifier))
        }
        register("java.util.TimeZone.getRawOffset()I") { vm, args in
            let zone = try vm.timeZoneValue(args, 0, "TimeZone.getRawOffset")
            return .int(Int32(zone.fixedSeconds ?? zone.timeZone.secondsFromGMT()))
        }
        register("java.util.TimeZone.getOffset(J)I") { vm, args in
            let zone = try vm.timeZoneValue(args, 0, "TimeZone.getOffset")
            let millis = vm.long(args, 1)
            let date = Date(timeIntervalSince1970: Double(millis) / 1000)
            let offset = zone.fixedSeconds ?? zone.timeZone.secondsFromGMT(for: date)
            return .int(Int32(offset * 1000))
        }

        let locales: [String: String] = [
            "US": "en_US", "UK": "en_GB", "ENGLISH": "en", "JAPAN": "ja_JP", "JAPANESE": "ja",
            "CHINESE": "zh", "SIMPLIFIED_CHINESE": "zh_CN", "TRADITIONAL_CHINESE": "zh_TW",
            "FRENCH": "fr", "FRANCE": "fr_FR", "GERMAN": "de", "GERMANY": "de_DE",
            "ITALIAN": "it", "ITALY": "it_IT", "KOREAN": "ko", "KOREA": "ko_KR",
            "SPANISH": "es", "ROOT": "", "CANADA": "en_CA", "CANADA_FRENCH": "fr_CA",
            "PRC": "zh_CN", "TAIWAN": "zh_TW", "PORTUGUESE": "pt", "DUTCH": "nl",
            "RUSSIAN": "ru", "ARABIC": "ar", "TURKISH": "tr", "VIETNAMESE": "vi",
            "THAI": "th", "INDONESIAN": "id", "HINDI": "hi", "POLISH": "pl",
            "UKRAINIAN": "uk", "GREEK": "el", "CZECH": "cs", "SWEDISH": "sv",
            "NORWEGIAN": "no", "DANISH": "da", "FINNISH": "fi", "HEBREW": "he",
            "ROMANIAN": "ro", "HUNGARIAN": "hu", "SLOVAK": "sk", "BULGARIAN": "bg",
            "CATALAN": "ca", "CROATIAN": "hr", "LITHUANIAN": "lt", "LATVIAN": "lv",
            "ESTONIAN": "et", "SLOVENIAN": "sl", "SERBIAN": "sr", "MALAY": "ms",
            "FILIPINO": "fil", "PERSIAN": "fa", "BENGALI": "bn", "TAMIL": "ta",
            "TELUGU": "te", "MARATHI": "mr", "GUJARATI": "gu", "KANNADA": "kn",
        ]
        for (name, tag) in locales {
            libraryStaticFields["java.util.Locale.\(name)"] = UInt64(
                allocateForeign("java.util.Locale", NativeLocale(tag))
            )
        }
    }

    // MARK: Calendar

    private func installCalendarStandIns() {
        let constants: [String: Int32] = [
            "ERA": 0, "YEAR": 1, "MONTH": 2, "WEEK_OF_YEAR": 3, "WEEK_OF_MONTH": 4,
            "DATE": 5, "DAY_OF_MONTH": 5, "DAY_OF_YEAR": 6, "DAY_OF_WEEK": 7,
            "DAY_OF_WEEK_IN_MONTH": 8, "AM_PM": 9, "HOUR": 10, "HOUR_OF_DAY": 11,
            "MINUTE": 12, "SECOND": 13, "MILLISECOND": 14, "ZONE_OFFSET": 15, "DST_OFFSET": 16,
            "SUNDAY": 1, "MONDAY": 2, "TUESDAY": 3, "WEDNESDAY": 4, "THURSDAY": 5,
            "FRIDAY": 6, "SATURDAY": 7,
            "JANUARY": 0, "FEBRUARY": 1, "MARCH": 2, "APRIL": 3, "MAY": 4, "JUNE": 5,
            "JULY": 6, "AUGUST": 7, "SEPTEMBER": 8, "OCTOBER": 9, "NOVEMBER": 10, "DECEMBER": 11,
            "AM": 0, "PM": 1, "ALL_STYLES": 0, "SHORT": 1, "LONG": 2,
        ]
        for (name, value) in constants {
            libraryStaticFields["java.util.Calendar.\(name)"] = UInt64(bitPattern: Int64(value))
            libraryStaticFields["java.util.GregorianCalendar.\(name)"] = UInt64(bitPattern: Int64(value))
        }

        for owner in ["java.util.Calendar", "java.util.GregorianCalendar"] {
            register("\(owner).getInstance()Ljava/util/Calendar;") { vm, _ in
                vm.calendarHandle(millis: Int64((Date().timeIntervalSince1970 * 1000).rounded()))
            }
            register("\(owner).getInstance(Ljava/util/TimeZone;)Ljava/util/Calendar;") { vm, args in
                let zone = (try? vm.timeZoneValue(args, 0, "Calendar.getInstance")) ?? NativeZone("UTC", fixedSeconds: 0)
                return vm.calendarHandle(millis: Int64((Date().timeIntervalSince1970 * 1000).rounded()), zone: zone)
            }
            register("\(owner).getInstance(Ljava/util/Locale;)Ljava/util/Calendar;") { vm, _ in
                vm.calendarHandle(millis: Int64((Date().timeIntervalSince1970 * 1000).rounded()))
            }
            register("\(owner).<init>()V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Calendar.<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeCalendar(
                    millis: Int64((Date().timeIntervalSince1970 * 1000).rounded()),
                    zone: NativeZone(TimeZone.current.identifier, fixedSeconds: TimeZone.current.secondsFromGMT())
                )
                return .void
            }
            register("\(owner).get(I)I") { vm, args in
                .int(vm.calendarField(try vm.calendarValue(args, 0, "Calendar.get"), Int(vm.int(args, 1))))
            }
            register("\(owner).set(III)V") { vm, args in
                let calendar = try vm.calendarValue(args, 0, "Calendar.set")
                var fields = vm.calendarFields(calendar)
                fields.year = Int(vm.int(args, 1))
                fields.month = Int(vm.int(args, 2)) + 1
                fields.day = Int(vm.int(args, 3))
                vm.setCalendar(calendar, fields: fields)
                return .void
            }
            register("\(owner).set(IIIII)V") { vm, args in
                let calendar = try vm.calendarValue(args, 0, "Calendar.set")
                var fields = vm.calendarFields(calendar)
                fields.year = Int(vm.int(args, 1))
                fields.month = Int(vm.int(args, 2)) + 1
                fields.day = Int(vm.int(args, 3))
                fields.hour = Int(vm.int(args, 4))
                fields.minute = Int(vm.int(args, 5))
                vm.setCalendar(calendar, fields: fields)
                return .void
            }
            register("\(owner).set(IIIIII)V") { vm, args in
                let calendar = try vm.calendarValue(args, 0, "Calendar.set")
                var fields = vm.calendarFields(calendar)
                fields.year = Int(vm.int(args, 1))
                fields.month = Int(vm.int(args, 2)) + 1
                fields.day = Int(vm.int(args, 3))
                fields.hour = Int(vm.int(args, 4))
                fields.minute = Int(vm.int(args, 5))
                fields.second = Int(vm.int(args, 6))
                vm.setCalendar(calendar, fields: fields)
                return .void
            }
            register("\(owner).set(II)V") { vm, args in
                let calendar = try vm.calendarValue(args, 0, "Calendar.set")
                var fields = vm.calendarFields(calendar)
                let field = Int(vm.int(args, 1))
                let value = Int(vm.int(args, 2))
                switch field {
                case 1: fields.year = value
                case 2: fields.month = value + 1
                case 5: fields.day = value
                case 10: fields.hour = fields.hour >= 12 ? min(value + 12, 23) : value
                case 11: fields.hour = value
                case 12: fields.minute = value
                case 13: fields.second = value
                default: break
                }
                vm.setCalendar(calendar, fields: fields)
                return .void
            }
            register("\(owner).add(II)V") { vm, args in
                let calendar = try vm.calendarValue(args, 0, "Calendar.add")
                let field = Int(vm.int(args, 1))
                let amount = Int(vm.int(args, 2))
                vm.addToCalendar(calendar, field: field, amount: amount)
                return .void
            }
            register("\(owner).getTimeInMillis()J") { vm, args in
                .long(try vm.calendarValue(args, 0, "Calendar.getTimeInMillis").millis)
            }
            register("\(owner).setTimeInMillis(J)V") { vm, args in
                let calendar = try vm.calendarValue(args, 0, "Calendar.setTimeInMillis")
                calendar.millis = vm.long(args, 1)
                return .void
            }
            register("\(owner).getTime()Ljava/util/Date;") { vm, args in
                let calendar = try vm.calendarValue(args, 0, "Calendar.getTime")
                return .object(vm.allocateForeign("java.util.Date", NativeDate(millis: calendar.millis)))
            }
            register("\(owner).setTime(Ljava/util/Date;)V") { vm, args in
                let calendar = try vm.calendarValue(args, 0, "Calendar.setTime")
                if let date = vm.payload(at: vm.handle(args, 1), as: NativeDate.self) {
                    calendar.millis = date.millis
                }
                return .void
            }
            register("\(owner).getTimeZone()Ljava/util/TimeZone;") { vm, args in
                let calendar = try vm.calendarValue(args, 0, "Calendar.getTimeZone")
                return .object(vm.allocateForeign("java.util.TimeZone", calendar.zone))
            }
            register("\(owner).setTimeZone(Ljava/util/TimeZone;)V") { vm, args in
                let calendar = try vm.calendarValue(args, 0, "Calendar.setTimeZone")
                if let zone = vm.payload(at: vm.handle(args, 1), as: NativeZone.self) {
                    calendar.zone = zone
                }
                return .void
            }
            register("\(owner).clear()V") { _, _ in .void }
            register("\(owner).getTimeZone()Ljava/util/TimeZone;") { vm, args in
                let calendar = try vm.calendarValue(args, 0, "Calendar.getTimeZone")
                return .object(vm.allocateForeign("java.util.TimeZone", calendar.zone))
            }
        }
    }

    private func calendarHandle(millis: Int64, zone: NativeZone? = nil) -> RuntimeValue {
        let chosen = zone ?? NativeZone(TimeZone.current.identifier, fixedSeconds: TimeZone.current.secondsFromGMT())
        return .object(allocateForeign("java.util.Calendar", NativeCalendar(millis: millis, zone: chosen)))
    }

    private func calendarFields(_ calendar: NativeCalendar) -> TimeFields {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = calendar.zone.timeZone
        return TimeMath.fields(fromMillis: calendar.millis, calendar: cal)
    }

    private func setCalendar(_ calendar: NativeCalendar, fields: TimeFields) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = calendar.zone.timeZone
        let date = TimeMath.date(from: fields, calendar: cal)
        calendar.millis = Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    private func calendarField(_ calendar: NativeCalendar, _ field: Int) -> Int32 {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = calendar.zone.timeZone
        let date = Date(timeIntervalSince1970: Double(calendar.millis) / 1000)
        let fields = calendarFields(calendar)
        switch field {
        case 0:
            return Int32(cal.component(.era, from: date))
        case 1:
            return Int32(fields.year)
        case 2:
            return Int32(fields.month - 1)
        case 3:
            return Int32(cal.component(.weekOfYear, from: date))
        case 4:
            return Int32(cal.component(.weekOfMonth, from: date))
        case 5:
            return Int32(fields.day)
        case 6:
            return Int32(cal.ordinality(of: .day, in: .year, for: date) ?? 1)
        case 7:
            return Int32(cal.component(.weekday, from: date))
        case 9:
            return fields.hour < 12 ? 0 : 1
        case 10:
            return Int32(fields.hour % 12)
        case 11:
            return Int32(fields.hour)
        case 12:
            return Int32(fields.minute)
        case 13:
            return Int32(fields.second)
        case 14:
            return Int32(fields.nanos / 1_000_000)
        case 15:
            return Int32(calendar.zone.offsetSeconds(at: date) * 1000)
        case 16:
            return Int32(calendar.zone.timeZone.daylightSavingTimeOffset(for: date) * 1000)
        default:
            return 0
        }
    }

    private func addToCalendar(_ calendar: NativeCalendar, field: Int, amount: Int) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = calendar.zone.timeZone
        let date = Date(timeIntervalSince1970: Double(calendar.millis) / 1000)
        var unit: Calendar.Component?
        switch field {
        case 1: unit = .year
        case 2: unit = .month
        case 3: unit = .weekOfYear
        case 5: unit = .day
        case 11, 10: unit = .hour
        case 12: unit = .minute
        case 13: unit = .second
        default: unit = nil
        }
        if let unit, let moved = cal.date(byAdding: unit, value: amount, to: date) {
            calendar.millis = Int64((moved.timeIntervalSince1970 * 1000).rounded())
        } else if field == 14 {
            calendar.millis += Int64(amount)
        }
    }

    // MARK: java.util.Date

    private func installDateStandIns() {
        register("java.util.Date.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Date.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeDate(millis: Int64((Date().timeIntervalSince1970 * 1000).rounded()))
            return .void
        }
        register("java.util.Date.<init>(J)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Date.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeDate(millis: vm.long(args, 1))
            return .void
        }
        register("java.util.Date.getTime()J") { vm, args in
            .long(try vm.dateValue(args, 0, "Date.getTime").millis)
        }
        register("java.util.Date.setTime(J)V") { vm, args in
            try vm.dateValue(args, 0, "Date.setTime").millis = vm.long(args, 1)
            return .void
        }
        register("java.util.Date.compareTo(Ljava/util/Date;)I") { vm, args in
            let left = try vm.dateValue(args, 0, "Date.compareTo").millis
            let right = try vm.dateValue(args, 1, "Date.compareTo").millis
            return .int(left == right ? 0 : (left < right ? -1 : 1))
        }
        register("java.util.Date.before(Ljava/util/Date;)Z") { vm, args in
            .int(try vm.dateValue(args, 0, "Date.before").millis < vm.dateValue(args, 1, "Date.before").millis ? 1 : 0)
        }
        register("java.util.Date.after(Ljava/util/Date;)Z") { vm, args in
            .int(try vm.dateValue(args, 0, "Date.after").millis > vm.dateValue(args, 1, "Date.after").millis ? 1 : 0)
        }
        register("java.util.Date.toInstant()Ljava/time/Instant;") { vm, args in
            let millis = try vm.dateValue(args, 0, "Date.toInstant").millis
            return .object(vm.temporalHandle(.instant, TimeMath.fields(fromMillis: millis, offsetSeconds: 0), epochMillis: millis))
        }
        register("java.util.Date.from(Ljava/time/Instant;)Ljava/util/Date;") { vm, args in
            let instant = try vm.temporal(args, 0, "Date.from")
            return .object(vm.allocateForeign("java.util.Date", NativeDate(millis: instant.millis)))
        }
    }

    // MARK: SimpleDateFormat

    private func installSimpleDateFormatStandIns() {
        register("java.text.SimpleDateFormat.<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("SimpleDateFormat.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeSimpleDateFormat(pattern: vm.text(args, 1))
            return .void
        }
        register("java.text.SimpleDateFormat.<init>(Ljava/lang/String;Ljava/util/Locale;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("SimpleDateFormat.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeSimpleDateFormat(
                pattern: vm.text(args, 1),
                locale: vm.localeTag(vm.handle(args, 2)) ?? "en_US_POSIX"
            )
            return .void
        }
        register("java.text.SimpleDateFormat.parse(Ljava/lang/String;)Ljava/util/Date;") { vm, args in
            guard let format = vm.payload(at: vm.handle(args, 0), as: NativeSimpleDateFormat.self) else {
                return .object(0)
            }
            let text = vm.text(args, 1)
            guard let parsed = TimePattern.parsed(text, pattern: format.pattern, locale: format.locale, zone: format.zone) else {
                throw InterpreterError.javaException("ParseException: SimpleDateFormat could not read \"\(text)\"")
            }
            let millis = TimeMath.millis(from: parsed.fields, offsetSeconds: parsed.offsetSeconds ?? 0)
            return .object(vm.allocateForeign("java.util.Date", NativeDate(millis: millis)))
        }
        register("java.text.SimpleDateFormat.format(Ljava/util/Date;)Ljava/lang/String;") { vm, args in
            guard let format = vm.payload(at: vm.handle(args, 0), as: NativeSimpleDateFormat.self) else {
                return .object(vm.stringHandle(""))
            }
            let date = try vm.dateValue(args, 1, "SimpleDateFormat.format")
            let zone = format.zone ?? NativeZone("UTC", fixedSeconds: 0)
            let text = TimePattern.format(
                date: Date(timeIntervalSince1970: Double(date.millis) / 1000),
                pattern: format.pattern,
                locale: format.locale,
                zone: zone
            )
            return .object(vm.stringHandle(text))
        }
        register("java.text.SimpleDateFormat.setTimeZone(Ljava/util/TimeZone;)V") { vm, args in
            if let format = vm.payload(at: vm.handle(args, 0), as: NativeSimpleDateFormat.self),
               let zone = vm.payload(at: vm.handle(args, 1), as: NativeZone.self) {
                format.zone = zone
            }
            return .void
        }
        register("java.text.SimpleDateFormat.setLenient(Z)V") { _, _ in .void }
        register("java.text.SimpleDateFormat.applyPattern(Ljava/lang/String;)V") { vm, args in
            if let format = vm.payload(at: vm.handle(args, 0), as: NativeSimpleDateFormat.self) {
                format.pattern = vm.text(args, 1)
            }
            return .void
        }
    }

    func localeTag(_ handle: UInt32) -> String? {
        if let locale = payload(at: handle, as: NativeLocale.self) { return locale.tag }
        if let enumerator = payload(at: handle, as: NativeEnum.self) {
            return enumerator.name
        }
        if let text = string(at: handle) { return text }
        return nil
    }

    func installDateValueStandIns() {
        installDateStandIns()
    }

    // MARK: Collator

    private func installCollatorStandIns() {
        for owner in ["java.text.Collator", "java.text.RuleBasedCollator"] {
            register("\(owner).getInstance()Ljava/text/Collator;") { vm, _ in
                .object(vm.allocateForeign("java.text.Collator", NSNull()))
            }
            register("\(owner).getInstance(Ljava/util/Locale;)Ljava/text/Collator;") { vm, _ in
                .object(vm.allocateForeign("java.text.Collator", NSNull()))
            }
            register("\(owner).compare(Ljava/lang/String;Ljava/lang/String;)I") { vm, args in
                let left = vm.text(args, 1)
                let right = vm.text(args, 2)
                let result = left.compare(right)
                return .int(result == .orderedSame ? 0 : (result == .orderedAscending ? -1 : 1))
            }
            // The two-object form a sort comparator goes through.
            register("\(owner).compare(Ljava/lang/Object;Ljava/lang/Object;)I") { vm, args in
                let left = vm.string(at: vm.handle(args, 1)) ?? ""
                let right = vm.string(at: vm.handle(args, 2)) ?? ""
                let result = left.compare(right)
                return .int(result == .orderedSame ? 0 : (result == .orderedAscending ? -1 : 1))
            }
            register("\(owner).setStrength(I)V") { _, _ in .void }
        }
    }

    // MARK: Random

    private func installRandomStandIns() {
        for owner in ["kotlin.random.Random$Default", "kotlin.random.Random"] {
            register("\(owner).nextInt()I") { _, _ in
                .int(Int32.random(in: Int32.min...Int32.max))
            }
            register("\(owner).nextInt(I)I") { vm, args in
                let until = vm.int(args, 1)
                guard until > 0 else {
                    throw InterpreterError.javaException("IllegalArgumentException: bound must be positive")
                }
                return .int(Int32.random(in: 0..<until))
            }
            register("\(owner).nextInt(II)I") { vm, args in
                let from = vm.int(args, 1)
                let until = vm.int(args, 2)
                guard from < until else {
                    throw InterpreterError.javaException("IllegalArgumentException: bound must be positive")
                }
                return .int(Int32.random(in: from..<until))
            }
            register("\(owner).nextLong()J") { _, _ in
                .long(Int64.random(in: Int64.min...Int64.max))
            }
            register("\(owner).nextLong(J)J") { vm, args in
                let until = vm.long(args, 1)
                guard until > 0 else {
                    throw InterpreterError.javaException("IllegalArgumentException: bound must be positive")
                }
                return .long(Int64.random(in: 0..<until))
            }
            register("\(owner).nextLong(JJ)J") { vm, args in
                let from = vm.long(args, 1)
                let until = vm.long(args, 3)
                guard from < until else {
                    throw InterpreterError.javaException("IllegalArgumentException: bound must be positive")
                }
                return .long(Int64.random(in: from..<until))
            }
            register("\(owner).nextDouble()D") { _, _ in
                .double(Double.random(in: 0..<1))
            }
            register("\(owner).nextDouble(DD)D") { vm, args in
                let from = vm.double(args, 1)
                let until = vm.double(args, 3)
                guard from < until else { return .double(from) }
                return .double(Double.random(in: from..<until))
            }
            register("\(owner).nextFloat()F") { _, _ in
                .float(Float.random(in: 0..<1))
            }
            register("\(owner).nextBoolean()Z") { _, _ in
                .int(Bool.random() ? 1 : 0)
            }
            register("\(owner).nextBytes(I)[B") { vm, args in
                let count = Swift.max(Int(vm.int(args, 1)), 0)
                var generator = SystemRandomNumberGenerator()
                var bytes: [UInt32] = []
                bytes.reserveCapacity(count)
                for _ in 0..<count {
                    bytes.append(UInt32(UInt8.random(in: 0...255, using: &generator)))
                }
                return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[B", words: bytes))))
            }
            register("\(owner).nextBytes([B)V") { vm, args in
                guard case .array(let array)? = vm.object(at: vm.handle(args, 1)) else { return .void }
                var generator = SystemRandomNumberGenerator()
                for index in 0..<array.words.count {
                    array.words[index] = UInt32(UInt8.random(in: 0...255, using: &generator))
                }
                return .void
            }
            register("\(owner).nextInt([I)I") { vm, args in
                guard case .array(let array)? = vm.object(at: vm.handle(args, 1)), !array.words.isEmpty else {
                    throw InterpreterError.javaException("NoSuchElementException: empty array")
                }
                return .int(Int32(bitPattern: array.words.randomElement() ?? 0))
            }
        }
    }
}



// MARK: - java.time

extension VirtualMachine {
    private func installJavaTimeStandIns() {
        installZoneStandIns()
        installTemporalHelpers()
        installLocalDateStandIns()
        installLocalTimeStandIns()
        installLocalDateTimeStandIns()
        installZonedDateTimeStandIns()
        installOffsetDateTimeStandIns()
        installInstantStandIns()
        installDurationStandIns()
    }

    // MARK: Zones

    private func installZoneStandIns() {
        libraryStaticFields["java.time.ZoneOffset.UTC"] = UInt64(
            allocateForeign("java.time.ZoneOffset", NativeZone("Z", fixedSeconds: 0))
        )
        // The days and months as their enums list them: values() and valueOf().
        let weekdays = ["MONDAY", "TUESDAY", "WEDNESDAY", "THURSDAY", "FRIDAY", "SATURDAY", "SUNDAY"]
        register("java.time.DayOfWeek.values()[Ljava/time/DayOfWeek;") { vm, _ in
            let handles = weekdays.enumerated().map { ordinal, name in
                vm.allocateForeign("java.time.DayOfWeek", NativeEnum(name, Int32(ordinal + 1)))
            }
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/time/DayOfWeek;", words: handles))))
        }
        register("java.time.DayOfWeek.valueOf(Ljava/lang/String;)Ljava/time/DayOfWeek;") { vm, args in
            let text = vm.text(args, 0).uppercased()
            guard let index = weekdays.firstIndex(of: text) else {
                throw InterpreterError.javaException("IllegalArgumentException: No enum constant java.time.DayOfWeek.\(text)")
            }
            return .object(vm.allocateForeign("java.time.DayOfWeek", NativeEnum(text, Int32(index + 1))))
        }
        let months = [
            "JANUARY", "FEBRUARY", "MARCH", "APRIL", "MAY", "JUNE",
            "JULY", "AUGUST", "SEPTEMBER", "OCTOBER", "NOVEMBER", "DECEMBER",
        ]
        register("java.time.Month.values()[Ljava/time/Month;") { vm, _ in
            let handles = months.enumerated().map { ordinal, name in
                vm.allocateForeign("java.time.Month", NativeEnum(name, Int32(ordinal + 1)))
            }
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/time/Month;", words: handles))))
        }
        register("java.time.Month.valueOf(Ljava/lang/String;)Ljava/time/Month;") { vm, args in
            let text = vm.text(args, 0).uppercased()
            guard let index = months.firstIndex(of: text) else {
                throw InterpreterError.javaException("IllegalArgumentException: No enum constant java.time.Month.\(text)")
            }
            return .object(vm.allocateForeign("java.time.Month", NativeEnum(text, Int32(index + 1))))
        }

        register("java.time.ZoneId.of(Ljava/lang/String;)Ljava/time/ZoneId;") { vm, args in
            let text = vm.text(args, 0)
            guard let zone = TimeZones.named(text) else {
                throw InterpreterError.javaException("ZoneRulesException: Unknown time-zone ID: \(text)")
            }
            return .object(vm.allocateForeign("java.time.ZoneId", zone))
        }
        register("java.time.ZoneId.of(Ljava/lang/String;Ljava/util/Set;)Ljava/time/ZoneId;") { vm, args in
            let text = vm.text(args, 0)
            guard let zone = TimeZones.named(text) else {
                throw InterpreterError.javaException("ZoneRulesException: Unknown time-zone ID: \(text)")
            }
            return .object(vm.allocateForeign("java.time.ZoneId", zone))
        }
        register("java.time.ZoneId.ofOffset(Ljava/lang/String;Ljava/time/ZoneOffset;)Ljava/time/ZoneId;") { vm, args in
            let prefix = vm.text(args, 0).uppercased()
            let zone = (try? vm.timeZoneValue(args, 1, "ZoneId.ofOffset")) ?? NativeZone("UTC", fixedSeconds: 0)
            let offset = zone.fixedSeconds ?? 0
            if prefix == "UTC" || prefix == "GMT" {
                let name = (prefix == "UTC" || offset == 0) ? prefix : "GMT"
                return .object(vm.allocateForeign("java.time.ZoneId", NativeZone(name, fixedSeconds: offset)))
            }
            return .object(vm.allocateForeign("java.time.ZoneId", NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset)))
        }
        register("java.time.ZoneId.systemDefault()Ljava/time/ZoneId;") { vm, _ in
            .object(vm.allocateForeign("java.time.ZoneId", NativeZone(TimeZone.current.identifier, fixedSeconds: TimeZone.current.secondsFromGMT())))
        }
        register("java.time.ZoneId.getAvailableZoneIds()Ljava/util/Set;") { vm, _ in
            .object(vm.listHandle(TimeZone.knownTimeZoneIdentifiers.map { vm.stringHandle($0) }))
        }
        register("java.time.ZoneOffset.of(Ljava/lang/String;)Ljava/time/ZoneOffset;") { vm, args in
            let text = vm.text(args, 0)
            guard let zone = TimeZones.named(text) else {
                throw InterpreterError.javaException("DateTimeException: Invalid ID for ZoneOffset, invalid format: \(text)")
            }
            return .object(vm.allocateForeign("java.time.ZoneOffset", zone))
        }
        register("java.time.ZoneOffset.ofHours(I)Ljava/time/ZoneOffset;") { vm, args in
            let hours = Int(vm.int(args, 0))
            guard (-18...18).contains(hours) else {
                throw InterpreterError.javaException("DateTimeException: Zone offset hours not in valid range")
            }
            let total = hours * 3600
            return .object(vm.allocateForeign("java.time.ZoneOffset", NativeZone(TimeZones.offsetText(total), fixedSeconds: total)))
        }
        register("java.time.ZoneOffset.ofHoursMinutes(II)Ljava/time/ZoneOffset;") { vm, args in
            let hours = Int(vm.int(args, 0))
            let minutes = Int(vm.int(args, 1))
            let sign = hours < 0 || minutes < 0 ? -1 : 1
            let total = sign * (abs(hours) * 3600 + abs(minutes) * 60)
            return .object(vm.allocateForeign("java.time.ZoneOffset", NativeZone(TimeZones.offsetText(total), fixedSeconds: total)))
        }
        register("java.time.ZoneOffset.ofHoursMinutesSeconds(III)Ljava/time/ZoneOffset;") { vm, args in
            let hours = Int(vm.int(args, 0))
            let minutes = Int(vm.int(args, 1))
            let seconds = Int(vm.int(args, 2))
            let sign = hours < 0 || minutes < 0 || seconds < 0 ? -1 : 1
            let total = sign * (abs(hours) * 3600 + abs(minutes) * 60 + abs(seconds))
            return .object(vm.allocateForeign("java.time.ZoneOffset", NativeZone(TimeZones.offsetText(total), fixedSeconds: total)))
        }
        register("java.time.ZoneOffset.ofTotalSeconds(I)Ljava/time/ZoneOffset;") { vm, args in
            let total = Int(vm.int(args, 0))
            return .object(vm.allocateForeign("java.time.ZoneOffset", NativeZone(TimeZones.offsetText(total), fixedSeconds: total)))
        }
        register("java.time.ZoneOffset.getTotalSeconds()I") { vm, args in
            let zone = try vm.timeZoneValue(args, 0, "ZoneOffset.getTotalSeconds")
            return .int(Int32(zone.fixedSeconds ?? 0))
        }
        for owner in ["java.time.ZoneId", "java.time.ZoneOffset"] {
            register("\(owner).toString()Ljava/lang/String;") { vm, args in
                let zone = try vm.timeZoneValue(args, 0, "\(owner).toString")
                return .object(vm.stringHandle(zone.fixedSeconds.map(TimeZones.offsetText) ?? zone.identifier))
            }
        }
        register("java.time.ZoneId.getId()Ljava/lang/String;") { vm, args in
            let zone = try vm.timeZoneValue(args, 0, "ZoneId.getId")
            return .object(vm.stringHandle(zone.identifier))
        }
        register("java.time.ZoneOffset.getId()Ljava/lang/String;") { vm, args in
            let zone = try vm.timeZoneValue(args, 0, "ZoneOffset.getId")
            return .object(vm.stringHandle(zone.fixedSeconds.map(TimeZones.offsetText) ?? zone.identifier))
        }
    }

    // MARK: Shared helpers

    func monthConstant(_ month: Int) -> UInt32 {
        let names = [
            "JANUARY", "FEBRUARY", "MARCH", "APRIL", "MAY", "JUNE",
            "JULY", "AUGUST", "SEPTEMBER", "OCTOBER", "NOVEMBER", "DECEMBER",
        ]
        let index = Swift.min(Swift.max(month - 1, 0), 11)
        return enumConstant(owner: "java.time.Month", names: names, wanted: names[index])
    }

    func dayOfWeekConstant(_ weekday: Int) -> UInt32 {
        let names = ["MONDAY", "TUESDAY", "WEDNESDAY", "THURSDAY", "FRIDAY", "SATURDAY", "SUNDAY"]
        let index = ((weekday + 5) % 7 + 7) % 7
        return enumConstant(owner: "java.time.DayOfWeek", names: names, wanted: names[index])
    }

    func weekday(_ fields: TimeFields) -> Int {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? TimeZone.current
        let date = TimeMath.date(from: fields, calendar: calendar)
        return calendar.component(.weekday, from: date)
    }

    func dayOfYear(_ fields: TimeFields) -> Int32 {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? TimeZone.current
        let date = TimeMath.date(from: fields, calendar: calendar)
        return Int32(calendar.ordinality(of: .day, in: .year, for: date) ?? 1)
    }

    func sameTemporal(_ left: NativeTemporal, _ right: NativeTemporal) -> Bool {
        if left.kind == .instant || right.kind == .instant { return left.millis == right.millis }
        return left.kind == right.kind && left.fields == right.fields && left.zone?.identifier == right.zone?.identifier
    }

    func sameInstance(_ lhs: UInt32, _ rhs: UInt32) -> Bool {
        if lhs == rhs { return true }
        if let left = payload(at: lhs, as: NativeTemporal.self), let right = payload(at: rhs, as: NativeTemporal.self) {
            return sameTemporal(left, right)
        }
        if let left = payload(at: lhs, as: NativeDate.self), let right = payload(at: rhs, as: NativeDate.self) {
            return left.millis == right.millis
        }
        if let left = payload(at: lhs, as: NativeEnum.self), let right = payload(at: rhs, as: NativeEnum.self) {
            return left.name == right.name
        }
        if let left = payload(at: lhs, as: NativeZone.self), let right = payload(at: rhs, as: NativeZone.self) {
            return left.identifier == right.identifier && left.fixedSeconds == right.fixedSeconds
        }
        if let left = payload(at: lhs, as: NativeTimeDuration.self), let right = payload(at: rhs, as: NativeTimeDuration.self) {
            return left.nanos == right.nanos
        }
        if let left = payload(at: lhs, as: NativeKClass.self), let right = payload(at: rhs, as: NativeKClass.self) {
            return left.name == right.name
        }
        if let left = payload(at: lhs, as: NativePair.self), let right = payload(at: rhs, as: NativePair.self) {
            return sameInstance(left.first, right.first) && sameInstance(left.second, right.second)
        }
        if let left = payload(at: lhs, as: NativeTriple.self), let right = payload(at: rhs, as: NativeTriple.self) {
            return sameInstance(left.first, right.first)
                && sameInstance(left.second, right.second)
                && sameInstance(left.third, right.third)
        }
        return false
    }

    func formattedTemporal(_ value: NativeTemporal, _ formatter: NativeDateTimeFormatter, name: String) throws -> String {
        if let pattern = formatter.pattern {
            return TimePattern.format(value, pattern: pattern, locale: formatter.locale, zone: formatter.zone)
        }
        switch value.kind {
        case .instant:
            let date = Date(timeIntervalSince1970: Double(value.epochMillis) / 1000)
            let iso = ISO8601DateFormatter()
            iso.formatOptions = value.epochMillis % 1000 == 0
                ? [.withInternetDateTime]
                : [.withInternetDateTime, .withFractionalSeconds]
            return iso.string(from: date)
        case .zoned, .offsetDateTime:
            let offset = value.kind == .zoned ? value.zonedOffsetSeconds : value.offsetSeconds
            let date = Date(timeIntervalSince1970: Double(value.millis) / 1000)
            return TimePattern.format(
                date: date,
                pattern: "yyyy-MM-dd'T'HH:mm:ssXXX",
                locale: formatter.locale,
                zone: NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset)
            )
        case .date:
            return Self.dateText(value.fields)
        case .dateTime:
            return Self.dateText(value.fields) + "T" + Self.timeText(value.fields)
        case .time:
            return Self.timeText(value.fields)
        }
    }

    func defaultTemporalText(_ value: NativeTemporal) -> String {
        switch value.kind {
        case .instant:
            let date = Date(timeIntervalSince1970: Double(value.epochMillis) / 1000)
            let iso = ISO8601DateFormatter()
            iso.formatOptions = value.epochMillis % 1000 == 0
                ? [.withInternetDateTime]
                : [.withInternetDateTime, .withFractionalSeconds]
            return iso.string(from: date)
        case .date:
            return Self.dateText(value.fields)
        case .time:
            return Self.timeText(value.fields)
        case .dateTime:
            return Self.dateText(value.fields) + "T" + Self.timeText(value.fields)
        case .zoned:
            let offset = value.zonedOffsetSeconds
            let text = TimeZones.offsetText(offset)
            if let zone = value.zone, zone.fixedSeconds == nil {
                return Self.dateText(value.fields) + "T" + Self.timeText(value.fields) + text + "[" + zone.identifier + "]"
            }
            return Self.dateText(value.fields) + "T" + Self.timeText(value.fields) + text
        case .offsetDateTime:
            return Self.dateText(value.fields) + "T" + Self.timeText(value.fields) + TimeZones.offsetText(value.offsetSeconds)
        }
    }

    static func dateText(_ fields: TimeFields) -> String {
        String(format: "%04d-%02d-%02d", fields.year, fields.month, fields.day)
    }

    static func timeText(_ fields: TimeFields) -> String {
        var text = String(format: "%02d:%02d", fields.hour, fields.minute)
        if fields.second != 0 || fields.nanos != 0 {
            text += String(format: ":%02d", fields.second)
        }
        if fields.nanos != 0 {
            let fraction = String(format: "%09d", fields.nanos)
            var trimmed = fraction
            while trimmed.hasSuffix("0") { trimmed.removeLast() }
            text += "." + trimmed
        }
        return text
    }

    func shiftTemporal(_ value: NativeTemporal, unit: Calendar.Component, amount: Int) -> RuntimeValue {
        switch value.kind {
        case .instant:
            let seconds: Int64
            switch unit {
            case .day: seconds = 86_400
            case .hour: seconds = 3_600
            case .minute: seconds = 60
            case .second: seconds = 1
            default: seconds = 86_400
            }
            let moved = value.epochMillis + Int64(amount) * seconds * 1000
            return .object(temporalHandle(.instant, value.fields, epochMillis: moved))
        case .zoned:
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = value.zone?.timeZone ?? TimeZone(secondsFromGMT: 0) ?? TimeZone.current
            let date = TimeMath.date(from: value.fields, calendar: calendar)
            let moved = calendar.date(byAdding: unit, value: amount, to: date) ?? date
            let millis = Int64((moved.timeIntervalSince1970 * 1000).rounded())
            let fields = TimeMath.fields(fromMillis: millis, calendar: calendar)
            let zone = value.zone ?? NativeZone("UTC", fixedSeconds: 0)
            return .object(temporalHandle(.zoned, fields, zone: zone, offsetSeconds: zone.fixedSeconds ?? 0))
        case .offsetDateTime, .date, .time, .dateTime:
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? TimeZone.current
            let date = TimeMath.date(from: value.fields, calendar: calendar)
            let moved = calendar.date(byAdding: unit, value: amount, to: date) ?? date
            let millis = Int64((moved.timeIntervalSince1970 * 1000).rounded())
            let fields = TimeMath.fields(fromMillis: millis, offsetSeconds: 0)
            switch value.kind {
            case .date: return .object(temporalHandle(.date, fields))
            case .time: return .object(temporalHandle(.time, fields))
            case .dateTime: return .object(temporalHandle(.dateTime, fields))
            default:
                return .object(temporalHandle(.offsetDateTime, fields, zone: value.zone, offsetSeconds: value.offsetSeconds))
            }
        }
    }

    func shiftTemporalByUnit(_ value: NativeTemporal, unit: String, amount: Int64) -> RuntimeValue? {
        switch unit {
        case "NANOS":
            if value.kind == .instant {
                return .object(temporalHandle(.instant, value.fields, epochMillis: value.epochMillis + amount / 1_000_000))
            }
            return shiftTemporal(value, unit: .second, amount: Int(amount / 1_000_000_000))
        case "MICROS":
            if value.kind == .instant {
                return .object(temporalHandle(.instant, value.fields, epochMillis: value.epochMillis + amount / 1_000))
            }
            return shiftTemporal(value, unit: .second, amount: Int(amount / 1_000_000))
        case "MILLIS":
            if value.kind == .instant {
                return .object(temporalHandle(.instant, value.fields, epochMillis: value.epochMillis + amount))
            }
            return shiftTemporal(value, unit: .second, amount: Int(amount / 1_000))
        case "SECONDS":
            if value.kind == .instant {
                return .object(temporalHandle(.instant, value.fields, epochMillis: value.epochMillis + amount * 1000))
            }
            return shiftTemporal(value, unit: .second, amount: Int(amount))
        case "MINUTES":
            return shiftTemporal(value, unit: .minute, amount: Int(amount))
        case "HOURS":
            return shiftTemporal(value, unit: .hour, amount: Int(amount))
        case "HALF_DAYS":
            return shiftTemporal(value, unit: .hour, amount: Int(amount) * 12)
        case "DAYS":
            return shiftTemporal(value, unit: .day, amount: Int(amount))
        case "WEEKS":
            return shiftTemporal(value, unit: .day, amount: Int(amount) * 7)
        case "MONTHS":
            return shiftTemporal(value, unit: .month, amount: Int(amount))
        case "YEARS":
            return shiftTemporal(value, unit: .year, amount: Int(amount))
        case "DECADES":
            return shiftTemporal(value, unit: .year, amount: Int(amount) * 10)
        case "CENTURIES":
            return shiftTemporal(value, unit: .year, amount: Int(amount) * 100)
        case "MILLENNIA":
            return shiftTemporal(value, unit: .year, amount: Int(amount) * 1000)
        default:
            return nil
        }
    }

    func replacingTemporal(_ value: NativeTemporal, _ change: (inout TimeFields) -> Void) -> RuntimeValue {
        var fields = value.fields
        change(&fields)
        switch value.kind {
        case .date:
            return .object(temporalHandle(.date, fields))
        case .time:
            return .object(temporalHandle(.time, fields))
        case .dateTime:
            return .object(temporalHandle(.dateTime, fields))
        case .zoned:
            return .object(temporalHandle(.zoned, fields, zone: value.zone, offsetSeconds: value.offsetSeconds))
        case .offsetDateTime:
            return .object(temporalHandle(.offsetDateTime, fields, zone: value.zone, offsetSeconds: value.offsetSeconds))
        case .instant:
            return .object(temporalHandle(.instant, fields, epochMillis: value.millis))
        }
    }

    // MARK: Shared registration

    private func registerDateGetters(_ owner: String) {
        register("\(owner).getYear()I") { vm, args in
            .int(Int32(try vm.temporal(args, 0, "\(owner).getYear").readableFields.year))
        }
        register("\(owner).getMonthValue()I") { vm, args in
            .int(Int32(try vm.temporal(args, 0, "\(owner).getMonthValue").readableFields.month))
        }
        register("\(owner).getMonth()Ljava/time/Month;") { vm, args in
            let month = try vm.temporal(args, 0, "\(owner).getMonth").readableFields.month
            return .object(vm.monthConstant(month))
        }
        register("\(owner).getDayOfMonth()I") { vm, args in
            .int(Int32(try vm.temporal(args, 0, "\(owner).getDayOfMonth").readableFields.day))
        }
        register("\(owner).getDayOfYear()I") { vm, args in
            .int(vm.dayOfYear(try vm.temporal(args, 0, "\(owner).getDayOfYear").readableFields))
        }
        register("\(owner).getDayOfWeek()Ljava/time/DayOfWeek;") { vm, args in
            let weekday = vm.weekday(try vm.temporal(args, 0, "\(owner).getDayOfWeek").readableFields)
            return .object(vm.dayOfWeekConstant(weekday))
        }
    }

    private func registerTimeGetters(_ owner: String) {
        register("\(owner).getHour()I") { vm, args in
            .int(Int32(try vm.temporal(args, 0, "\(owner).getHour").readableFields.hour))
        }
        register("\(owner).getMinute()I") { vm, args in
            .int(Int32(try vm.temporal(args, 0, "\(owner).getMinute").readableFields.minute))
        }
        register("\(owner).getSecond()I") { vm, args in
            .int(Int32(try vm.temporal(args, 0, "\(owner).getSecond").readableFields.second))
        }
        register("\(owner).getNano()I") { vm, args in
            .int(Int32(try vm.temporal(args, 0, "\(owner).getNano").readableFields.nanos))
        }
    }

    private func registerComparisons(_ owner: String, _ parameters: [String]) {
        for parameter in parameters {
            register("\(owner).compareTo(\(parameter))I") { vm, args in
                let left = try vm.temporal(args, 0, "\(owner).compareTo").millis
                let right = try vm.temporal(args, 1, "\(owner).compareTo").millis
                return .int(left == right ? 0 : (left < right ? -1 : 1))
            }
            register("\(owner).isBefore(\(parameter))Z") { vm, args in
                let left = try vm.temporal(args, 0, "\(owner).isBefore").millis
                let right = try vm.temporal(args, 1, "\(owner).isBefore").millis
                return .int(left < right ? 1 : 0)
            }
            register("\(owner).isAfter(\(parameter))Z") { vm, args in
                let left = try vm.temporal(args, 0, "\(owner).isAfter").millis
                let right = try vm.temporal(args, 1, "\(owner).isAfter").millis
                return .int(left > right ? 1 : 0)
            }
            register("\(owner).isEqual(\(parameter))Z") { vm, args in
                let left = try vm.temporal(args, 0, "\(owner).isEqual").millis
                let right = try vm.temporal(args, 1, "\(owner).isEqual").millis
                return .int(left == right ? 1 : 0)
            }
        }
        register("\(owner).equals(Ljava/lang/Object;)Z") { vm, args in
            guard let left = vm.payload(at: vm.handle(args, 0), as: NativeTemporal.self),
                  let right = vm.payload(at: vm.handle(args, 1), as: NativeTemporal.self)
            else { return .int(0) }
            return .int(vm.sameTemporal(left, right) ? 1 : 0)
        }
    }

    private func registerStdTemporal(_ owner: String, parameters: [String]) {
        registerComparisons(owner, parameters + ["Ljava/lang/Object;"])
        register("\(owner).toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.defaultTemporalText(try vm.temporal(args, 0, "\(owner).toString"))))
        }
        register("\(owner).format(Ljava/time/format/DateTimeFormatter;)Ljava/lang/String;") { vm, args in
            let value = try vm.temporal(args, 0, "\(owner).format")
            let formatter = try vm.timeFormatter(args, 1, "\(owner).format")
            return .object(vm.stringHandle(try vm.formattedTemporal(value, formatter, name: "\(owner).format")))
        }
    }

    private func registerPlusMinus(_ owner: String, _ methods: [(String, Calendar.Component)]) {
        for (method, unit) in methods {
            register("\(owner).\(method)(J)") { vm, args in
                let value = try vm.temporal(args, 0, "\(owner).\(method)")
                let amount = Int(truncatingIfNeeded: vm.long(args, 1))
                return vm.shiftTemporal(value, unit: unit, amount: amount)
            }
        }
    }

    private func installTemporalHelpers() {
        let temporal = "Ljava/time/temporal/TemporalAccessor;"
        register("java.time.LocalDate.from(\(temporal))Ljava/time/LocalDate;") { vm, args in
            .object(vm.temporalHandle(.date, try vm.temporal(args, 0, "LocalDate.from").readableFields))
        }
        register("java.time.LocalDateTime.from(\(temporal))Ljava/time/LocalDateTime;") { vm, args in
            .object(vm.temporalHandle(.dateTime, try vm.temporal(args, 0, "LocalDateTime.from").readableFields))
        }
        register("java.time.LocalTime.from(\(temporal))Ljava/time/LocalTime;") { vm, args in
            .object(vm.temporalHandle(.time, try vm.temporal(args, 0, "LocalTime.from").readableFields))
        }
        register("java.time.ZonedDateTime.from(\(temporal))Ljava/time/ZonedDateTime;") { vm, args in
            let value = try vm.temporal(args, 0, "ZonedDateTime.from")
            if value.kind == .zoned || value.kind == .offsetDateTime {
                let offset = value.kind == .zoned ? value.zonedOffsetSeconds : value.offsetSeconds
                let zone = value.zone ?? NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset)
                return .object(vm.temporalHandle(.zoned, value.fields, zone: zone, offsetSeconds: offset))
            }
            let zone = value.zone ?? NativeZone("UTC", fixedSeconds: 0)
            return .object(vm.temporalHandle(
                .zoned,
                value.readableFields,
                zone: zone,
                offsetSeconds: zone.fixedSeconds ?? 0
            ))
        }
        register("java.time.OffsetDateTime.from(\(temporal))Ljava/time/OffsetDateTime;") { vm, args in
            let value = try vm.temporal(args, 0, "OffsetDateTime.from")
            let offset = value.kind == .zoned ? value.zonedOffsetSeconds : (value.zone?.fixedSeconds ?? value.offsetSeconds)
            return .object(vm.temporalHandle(
                .offsetDateTime,
                value.readableFields,
                zone: NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset),
                offsetSeconds: offset
            ))
        }
        register("java.time.Instant.from(\(temporal))Ljava/time/Instant;") { vm, args in
            let value = try vm.temporal(args, 0, "Instant.from")
            return .object(vm.temporalHandle(.instant, value.readableFields, epochMillis: value.millis))
        }
    }
}



extension VirtualMachine {
    private func registerWith(_ owner: String, _ returnType: String, _ method: String, _ apply: @escaping (inout TimeFields, Int) -> Void) {
        register("\(owner).\(method)(I)\(returnType)") { vm, args in
            let value = try vm.temporal(args, 0, "\(owner).\(method)")
            let newValue = Int(vm.int(args, 1))
            return vm.replacingTemporal(value) { fields in
                apply(&fields, newValue)
            }
        }
    }

    private func registerShifts(_ owner: String, _ returnType: String, _ methods: [(method: String, unit: Calendar.Component, sign: Int)]) {
        for entry in methods {
            register("\(owner).\(entry.method)(J)\(returnType)") { vm, args in
                let value = try vm.temporal(args, 0, "\(owner).\(entry.method)")
                let amount = Int(truncatingIfNeeded: vm.long(args, 1)) * entry.sign
                return vm.shiftTemporal(value, unit: entry.unit, amount: amount)
            }
        }
    }

    private func registerUnitArithmetic(_ owner: String, _ returnType: String) {
        register("\(owner).plus(JLjava/time/temporal/TemporalUnit;)\(returnType)") { vm, args in
            let value = try vm.temporal(args, 0, "\(owner).plus")
            let amount = vm.long(args, 1)
            let unit = vm.payload(at: vm.handle(args, 3), as: NativeEnum.self)?.name ?? "DAYS"
            guard let moved = vm.shiftTemporalByUnit(value, unit: unit, amount: amount) else {
                throw InterpreterError.javaException("UnsupportedTemporalTypeException: \(unit)")
            }
            return moved
        }
        register("\(owner).minus(JLjava/time/temporal/TemporalUnit;)\(returnType)") { vm, args in
            let value = try vm.temporal(args, 0, "\(owner).minus")
            let amount = vm.long(args, 1)
            let unit = vm.payload(at: vm.handle(args, 3), as: NativeEnum.self)?.name ?? "DAYS"
            let negated = amount == Int64.min ? Int64.max : -amount
            guard let moved = vm.shiftTemporalByUnit(value, unit: unit, amount: negated) else {
                throw InterpreterError.javaException("UnsupportedTemporalTypeException: \(unit)")
            }
            return moved
        }
    }

    // MARK: LocalDate

    func installLocalDateStandIns() {
        let owner = "java.time.LocalDate"
        let type = "Ljava/time/LocalDate;"

        register("\(owner).parse(Ljava/lang/CharSequence;)\(type)") { vm, args in
            let parsed = try vm.parsedTemporal(args, textIndex: 0, formatterIndex: -1, name: "LocalDate.parse")
            return try vm.temporalFromParsed(parsed, kind: .date, fallbackZone: nil, name: "LocalDate.parse")
        }
        register("\(owner).parse(Ljava/lang/CharSequence;Ljava/time/format/DateTimeFormatter;)\(type)") { vm, args in
            let parsed = try vm.parsedTemporal(args, textIndex: 0, formatterIndex: 1, name: "LocalDate.parse")
            return try vm.temporalFromParsed(parsed, kind: .date, fallbackZone: vm.formatterZone(args, 1), name: "LocalDate.parse")
        }
        register("\(owner).of(III)\(type)") { vm, args in
            var fields = TimeFields()
            fields.year = Int(vm.int(args, 0))
            fields.month = Int(vm.int(args, 1))
            fields.day = Int(vm.int(args, 2))
            return .object(vm.temporalHandle(.date, fields))
        }
        register("\(owner).now()\(type)") { vm, _ in
            let millis = Int64((Date().timeIntervalSince1970 * 1000).rounded())
            let fields = TimeMath.fields(fromMillis: millis, offsetSeconds: TimeZone.current.secondsFromGMT())
            return .object(vm.temporalHandle(.date, fields))
        }
        register("\(owner).now(Ljava/time/ZoneId;)\(type)") { vm, args in
            let zone = (try? vm.timeZoneValue(args, 0, "LocalDate.now")) ?? NativeZone("UTC", fixedSeconds: 0)
            let millis = Int64((Date().timeIntervalSince1970 * 1000).rounded())
            let offset = zone.fixedSeconds ?? zone.timeZone.secondsFromGMT(for: Date())
            return .object(vm.temporalHandle(.date, TimeMath.fields(fromMillis: millis, offsetSeconds: offset)))
        }
        register("\(owner).ofEpochDay(J)\(type)") { vm, args in
            let days = vm.long(args, 0)
            return .object(vm.temporalHandle(.date, TimeMath.fields(fromMillis: days * 86_400_000, offsetSeconds: 0)))
        }
        register("\(owner).toEpochDay()J") { vm, args in
            let millis = try vm.temporal(args, 0, "LocalDate.toEpochDay").millis
            return .long(Int64((Double(millis) / 86_400_000).rounded(.down)))
        }
        register("\(owner).atStartOfDay()Ljava/time/LocalDateTime;") { vm, args in
            var fields = try vm.temporal(args, 0, "LocalDate.atStartOfDay").fields
            fields.hour = 0
            fields.minute = 0
            fields.second = 0
            fields.nanos = 0
            return .object(vm.temporalHandle(.dateTime, fields))
        }
        register("\(owner).atStartOfDay(Ljava/time/ZoneId;)Ljava/time/ZonedDateTime;") { vm, args in
            var fields = try vm.temporal(args, 0, "LocalDate.atStartOfDay").fields
            fields.hour = 0
            fields.minute = 0
            fields.second = 0
            fields.nanos = 0
            let zone = (try? vm.timeZoneValue(args, 1, "LocalDate.atStartOfDay")) ?? NativeZone("UTC", fixedSeconds: 0)
            return .object(vm.temporalHandle(.zoned, fields, zone: zone, offsetSeconds: zone.fixedSeconds ?? 0))
        }
        register("\(owner).atTime(II)Ljava/time/LocalDateTime;") { vm, args in
            var fields = try vm.temporal(args, 0, "LocalDate.atTime").fields
            fields.hour = Int(vm.int(args, 1))
            fields.minute = Int(vm.int(args, 2))
            fields.second = 0
            fields.nanos = 0
            return .object(vm.temporalHandle(.dateTime, fields))
        }
        register("\(owner).atTime(III)Ljava/time/LocalDateTime;") { vm, args in
            var fields = try vm.temporal(args, 0, "LocalDate.atTime").fields
            fields.hour = Int(vm.int(args, 1))
            fields.minute = Int(vm.int(args, 2))
            fields.second = Int(vm.int(args, 3))
            fields.nanos = 0
            return .object(vm.temporalHandle(.dateTime, fields))
        }
        register("\(owner).atTime(ILjava/time/LocalTime;)Ljava/time/LocalDateTime;") { vm, args in
            var fields = try vm.temporal(args, 1, "LocalDate.atTime").fields
            fields.nanos = (Int(vm.int(args, 0)) % 1_000_000) * 1_000_000
            return .object(vm.temporalHandle(.dateTime, fields))
        }
        register("\(owner).atTime(Ljava/time/LocalTime;)Ljava/time/LocalDateTime;") { vm, args in
            var fields = try vm.temporal(args, 0, "LocalDate.atTime").fields
            let time = try vm.temporal(args, 1, "LocalDate.atTime").fields
            fields.hour = time.hour
            fields.minute = time.minute
            fields.second = time.second
            fields.nanos = time.nanos
            return .object(vm.temporalHandle(.dateTime, fields))
        }
        register("\(owner).isLeapYear()Z") { vm, args in
            let year = try vm.temporal(args, 0, "LocalDate.isLeapYear").fields.year
            let leap = (year % 4 == 0 && year % 100 != 0) || year % 400 == 0
            return .int(leap ? 1 : 0)
        }
        register("\(owner).lengthOfMonth()I") { vm, args in
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? TimeZone.current
            let value = try vm.temporal(args, 0, "LocalDate.lengthOfMonth")
            let date = TimeMath.date(from: value.fields, calendar: calendar)
            return .int(Int32(calendar.range(of: .day, in: .month, for: date)?.count ?? 30))
        }

        registerDateGetters(owner)
        registerStdTemporal(owner, parameters: ["Ljava/time/chrono/ChronoLocalDate;", type])
        registerShifts(owner, type, [
            ("plusDays", .day, 1), ("minusDays", .day, -1),
            ("plusWeeks", .day, 7), ("minusWeeks", .day, -7),
            ("plusMonths", .month, 1), ("minusMonths", .month, -1),
            ("plusYears", .year, 1), ("minusYears", .year, -1),
        ])
        registerUnitArithmetic(owner, type)
        registerWith(owner, type, "withYear") { fields, value in fields.year = value }
        registerWith(owner, type, "withMonth") { fields, value in fields.month = value }
        registerWith(owner, type, "withDayOfMonth") { fields, value in fields.day = value }
        register("\(owner).withDayOfYear(I)\(type)") { vm, args in
            let value = try vm.temporal(args, 0, "LocalDate.withDayOfYear")
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? TimeZone.current
            var components = DateComponents()
            components.year = value.fields.year
            components.day = Int(vm.int(args, 1))
            let date = calendar.date(from: components) ?? Date(timeIntervalSince1970: 0)
            let parts = calendar.dateComponents([.month, .day], from: date)
            var fields = value.fields
            fields.month = parts.month ?? 1
            fields.day = parts.day ?? 1
            return .object(vm.temporalHandle(.date, fields))
        }
    }

    // MARK: LocalTime

    func installLocalTimeStandIns() {
        let owner = "java.time.LocalTime"
        let type = "Ljava/time/LocalTime;"

        libraryStaticFields["\(owner).MIDNIGHT"] = UInt64(allocateForeign(owner, NativeTemporal(kind: .time)))
        libraryStaticFields["\(owner).NOON"] = UInt64(allocateForeign(owner, NativeTemporal(kind: .time, fields: TimeFields(hour: 12))))
        libraryStaticFields["\(owner).MIN"] = UInt64(allocateForeign(owner, NativeTemporal(kind: .time)))
        libraryStaticFields["\(owner).MAX"] = UInt64(allocateForeign(
            owner,
            NativeTemporal(kind: .time, fields: TimeFields(hour: 23, minute: 59, second: 59, nanos: 999_999_999))
        ))

        register("\(owner).parse(Ljava/lang/CharSequence;)\(type)") { vm, args in
            let parsed = try vm.parsedTemporal(args, textIndex: 0, formatterIndex: -1, name: "LocalTime.parse")
            return try vm.temporalFromParsed(parsed, kind: .time, fallbackZone: nil, name: "LocalTime.parse")
        }
        register("\(owner).parse(Ljava/lang/CharSequence;Ljava/time/format/DateTimeFormatter;)\(type)") { vm, args in
            let parsed = try vm.parsedTemporal(args, textIndex: 0, formatterIndex: 1, name: "LocalTime.parse")
            return try vm.temporalFromParsed(parsed, kind: .time, fallbackZone: vm.formatterZone(args, 1), name: "LocalTime.parse")
        }
        register("\(owner).of(II)\(type)") { vm, args in
            var fields = TimeFields()
            fields.hour = Int(vm.int(args, 0))
            fields.minute = Int(vm.int(args, 1))
            return .object(vm.temporalHandle(.time, fields))
        }
        register("\(owner).of(III)\(type)") { vm, args in
            var fields = TimeFields()
            fields.hour = Int(vm.int(args, 0))
            fields.minute = Int(vm.int(args, 1))
            fields.second = Int(vm.int(args, 2))
            return .object(vm.temporalHandle(.time, fields))
        }
        register("\(owner).of(IIII)\(type)") { vm, args in
            var fields = TimeFields()
            fields.hour = Int(vm.int(args, 0))
            fields.minute = Int(vm.int(args, 1))
            fields.second = Int(vm.int(args, 2))
            fields.nanos = Int(vm.int(args, 3))
            return .object(vm.temporalHandle(.time, fields))
        }
        register("\(owner).now()\(type)") { vm, _ in
            let millis = Int64((Date().timeIntervalSince1970 * 1000).rounded())
            let fields = TimeMath.fields(fromMillis: millis, offsetSeconds: TimeZone.current.secondsFromGMT())
            return .object(vm.temporalHandle(.time, fields))
        }
        register("\(owner).now(Ljava/time/ZoneId;)\(type)") { vm, args in
            let zone = (try? vm.timeZoneValue(args, 0, "LocalTime.now")) ?? NativeZone("UTC", fixedSeconds: 0)
            let millis = Int64((Date().timeIntervalSince1970 * 1000).rounded())
            let offset = zone.fixedSeconds ?? zone.timeZone.secondsFromGMT(for: Date())
            return .object(vm.temporalHandle(.time, TimeMath.fields(fromMillis: millis, offsetSeconds: offset)))
        }
        register("\(owner).ofSecondOfDay(J)\(type)") { vm, args in
            let seconds = vm.long(args, 0)
            var fields = TimeFields()
            fields.hour = Int((seconds / 3600) % 24)
            fields.minute = Int((seconds / 60) % 60)
            fields.second = Int(seconds % 60)
            return .object(vm.temporalHandle(.time, fields))
        }
        register("\(owner).toSecondOfDay()I") { vm, args in
            let fields = try vm.temporal(args, 0, "LocalTime.toSecondOfDay").fields
            return .int(Int32(fields.hour * 3600 + fields.minute * 60 + fields.second))
        }
        register("\(owner).toNanoOfDay()J") { vm, args in
            let fields = try vm.temporal(args, 0, "LocalTime.toNanoOfDay").fields
            let seconds = fields.hour * 3600 + fields.minute * 60 + fields.second
            return .long(Int64(seconds) * 1_000_000_000 + Int64(fields.nanos))
        }

        registerTimeGetters(owner)
        registerStdTemporal(owner, parameters: [type])
        registerShifts(owner, type, [
            ("plusHours", .hour, 1), ("minusHours", .hour, -1),
            ("plusMinutes", .minute, 1), ("minusMinutes", .minute, -1),
            ("plusSeconds", .second, 1), ("minusSeconds", .second, -1),
        ])
        registerWith(owner, type, "withHour") { fields, value in fields.hour = value % 24 }
        registerWith(owner, type, "withMinute") { fields, value in fields.minute = value % 60 }
        registerWith(owner, type, "withSecond") { fields, value in fields.second = value % 60 }
        registerWith(owner, type, "withNano") { fields, value in fields.nanos = value }
    }

    // MARK: LocalDateTime

    func installLocalDateTimeStandIns() {
        let owner = "java.time.LocalDateTime"
        let type = "Ljava/time/LocalDateTime;"

        register("\(owner).parse(Ljava/lang/CharSequence;)\(type)") { vm, args in
            let parsed = try vm.parsedTemporal(args, textIndex: 0, formatterIndex: -1, name: "LocalDateTime.parse")
            return try vm.temporalFromParsed(parsed, kind: .dateTime, fallbackZone: nil, name: "LocalDateTime.parse")
        }
        register("\(owner).parse(Ljava/lang/CharSequence;Ljava/time/format/DateTimeFormatter;)\(type)") { vm, args in
            let parsed = try vm.parsedTemporal(args, textIndex: 0, formatterIndex: 1, name: "LocalDateTime.parse")
            return try vm.temporalFromParsed(parsed, kind: .dateTime, fallbackZone: vm.formatterZone(args, 1), name: "LocalDateTime.parse")
        }
        register("\(owner).of(IIIII)\(type)") { vm, args in
            var fields = TimeFields()
            fields.year = Int(vm.int(args, 0))
            fields.month = Int(vm.int(args, 1))
            fields.day = Int(vm.int(args, 2))
            fields.hour = Int(vm.int(args, 3))
            fields.minute = Int(vm.int(args, 4))
            return .object(vm.temporalHandle(.dateTime, fields))
        }
        register("\(owner).of(IIIIII)\(type)") { vm, args in
            var fields = TimeFields()
            fields.year = Int(vm.int(args, 0))
            fields.month = Int(vm.int(args, 1))
            fields.day = Int(vm.int(args, 2))
            fields.hour = Int(vm.int(args, 3))
            fields.minute = Int(vm.int(args, 4))
            fields.second = Int(vm.int(args, 5))
            return .object(vm.temporalHandle(.dateTime, fields))
        }
        register("\(owner).of(IIIIIII)\(type)") { vm, args in
            var fields = TimeFields()
            fields.year = Int(vm.int(args, 0))
            fields.month = Int(vm.int(args, 1))
            fields.day = Int(vm.int(args, 2))
            fields.hour = Int(vm.int(args, 3))
            fields.minute = Int(vm.int(args, 4))
            fields.second = Int(vm.int(args, 5))
            fields.nanos = Int(vm.int(args, 6))
            return .object(vm.temporalHandle(.dateTime, fields))
        }
        register("\(owner).of(Ljava/time/LocalDate;Ljava/time/LocalTime;)\(type)") { vm, args in
            var fields = try vm.temporal(args, 0, "LocalDateTime.of").fields
            let time = try vm.temporal(args, 1, "LocalDateTime.of").fields
            fields.hour = time.hour
            fields.minute = time.minute
            fields.second = time.second
            fields.nanos = time.nanos
            return .object(vm.temporalHandle(.dateTime, fields))
        }
        register("\(owner).ofEpochSecond(JILjava/time/ZoneOffset;)\(type)") { vm, args in
            let seconds = vm.long(args, 0)
            let offset = (try? vm.timeZoneValue(args, 3, "LocalDateTime.ofEpochSecond"))?.fixedSeconds ?? 0
            let millis = seconds * 1000 + Int64(vm.int(args, 2)) / 1_000_000
            let fields = TimeMath.fields(fromMillis: millis, offsetSeconds: offset)
            return .object(vm.temporalHandle(.dateTime, fields))
        }
        register("\(owner).now()\(type)") { vm, _ in
            let millis = Int64((Date().timeIntervalSince1970 * 1000).rounded())
            let fields = TimeMath.fields(fromMillis: millis, offsetSeconds: TimeZone.current.secondsFromGMT())
            return .object(vm.temporalHandle(.dateTime, fields))
        }
        register("\(owner).now(Ljava/time/ZoneId;)\(type)") { vm, args in
            let zone = (try? vm.timeZoneValue(args, 0, "LocalDateTime.now")) ?? NativeZone("UTC", fixedSeconds: 0)
            let millis = Int64((Date().timeIntervalSince1970 * 1000).rounded())
            let offset = zone.fixedSeconds ?? zone.timeZone.secondsFromGMT(for: Date())
            return .object(vm.temporalHandle(.dateTime, TimeMath.fields(fromMillis: millis, offsetSeconds: offset)))
        }
        register("\(owner).toInstant(Ljava/time/ZoneOffset;)Ljava/time/Instant;") { vm, args in
            let value = try vm.temporal(args, 0, "LocalDateTime.toInstant")
            let offset = (try? vm.timeZoneValue(args, 1, "LocalDateTime.toInstant"))?.fixedSeconds ?? 0
            let millis = TimeMath.millis(from: value.fields, offsetSeconds: offset)
            return .object(vm.temporalHandle(.instant, value.fields, epochMillis: millis))
        }
        register("\(owner).toEpochSecond(Ljava/time/ZoneOffset;)J") { vm, args in
            let value = try vm.temporal(args, 0, "LocalDateTime.toEpochSecond")
            let offset = (try? vm.timeZoneValue(args, 1, "LocalDateTime.toEpochSecond"))?.fixedSeconds ?? 0
            let millis = TimeMath.millis(from: value.fields, offsetSeconds: offset)
            return .long(Int64((Double(millis) / 1000).rounded(.down)))
        }
        register("\(owner).atZone(Ljava/time/ZoneId;)Ljava/time/ZonedDateTime;") { vm, args in
            let value = try vm.temporal(args, 0, "LocalDateTime.atZone")
            let zone = try vm.timeZoneValue(args, 1, "LocalDateTime.atZone")
            return .object(vm.temporalHandle(.zoned, value.fields, zone: zone, offsetSeconds: zone.fixedSeconds ?? 0))
        }
        register("\(owner).atOffset(Ljava/time/ZoneOffset;)Ljava/time/OffsetDateTime;") { vm, args in
            let value = try vm.temporal(args, 0, "LocalDateTime.atOffset")
            let zone = try vm.timeZoneValue(args, 1, "LocalDateTime.atOffset")
            let offset = zone.fixedSeconds ?? 0
            return .object(vm.temporalHandle(
                .offsetDateTime,
                value.fields,
                zone: NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset),
                offsetSeconds: offset
            ))
        }
        register("\(owner).toLocalDate()Ljava/time/LocalDate;") { vm, args in
            .object(vm.temporalHandle(.date, try vm.temporal(args, 0, "LocalDateTime.toLocalDate").fields))
        }
        register("\(owner).toLocalTime()Ljava/time/LocalTime;") { vm, args in
            .object(vm.temporalHandle(.time, try vm.temporal(args, 0, "LocalDateTime.toLocalTime").fields))
        }

        registerDateGetters(owner)
        registerTimeGetters(owner)
        registerStdTemporal(owner, parameters: ["Ljava/time/chrono/ChronoLocalDateTime;", type])
        registerShifts(owner, type, [
            ("plusDays", .day, 1), ("minusDays", .day, -1),
            ("plusWeeks", .day, 7), ("minusWeeks", .day, -7),
            ("plusMonths", .month, 1), ("minusMonths", .month, -1),
            ("plusYears", .year, 1), ("minusYears", .year, -1),
            ("plusHours", .hour, 1), ("minusHours", .hour, -1),
            ("plusMinutes", .minute, 1), ("minusMinutes", .minute, -1),
            ("plusSeconds", .second, 1), ("minusSeconds", .second, -1),
        ])
        registerUnitArithmetic(owner, type)
        registerWith(owner, type, "withYear") { fields, value in fields.year = value }
        registerWith(owner, type, "withMonth") { fields, value in fields.month = value }
        registerWith(owner, type, "withDayOfMonth") { fields, value in fields.day = value }
        registerWith(owner, type, "withHour") { fields, value in fields.hour = value }
        registerWith(owner, type, "withMinute") { fields, value in fields.minute = value }
        registerWith(owner, type, "withSecond") { fields, value in fields.second = value }
        registerWith(owner, type, "withNano") { fields, value in fields.nanos = value }
    }

    // MARK: ZonedDateTime

    func installZonedDateTimeStandIns() {
        let owner = "java.time.ZonedDateTime"
        let type = "Ljava/time/ZonedDateTime;"

        register("\(owner).parse(Ljava/lang/CharSequence;)\(type)") { vm, args in
            let parsed = try vm.parsedTemporal(args, textIndex: 0, formatterIndex: -1, name: "ZonedDateTime.parse")
            return try vm.temporalFromParsed(parsed, kind: .zoned, fallbackZone: nil, name: "ZonedDateTime.parse")
        }
        register("\(owner).parse(Ljava/lang/CharSequence;Ljava/time/format/DateTimeFormatter;)\(type)") { vm, args in
            let parsed = try vm.parsedTemporal(args, textIndex: 0, formatterIndex: 1, name: "ZonedDateTime.parse")
            return try vm.temporalFromParsed(parsed, kind: .zoned, fallbackZone: vm.formatterZone(args, 1), name: "ZonedDateTime.parse")
        }
        register("\(owner).now()\(type)") { vm, _ in
            let zone = NativeZone(TimeZone.current.identifier, fixedSeconds: TimeZone.current.secondsFromGMT())
            let millis = Int64((Date().timeIntervalSince1970 * 1000).rounded())
            return .object(vm.temporalHandle(.zoned, TimeMath.fields(fromMillis: millis, offsetSeconds: zone.fixedSeconds ?? 0), zone: zone, offsetSeconds: zone.fixedSeconds ?? 0))
        }
        register("\(owner).now(Ljava/time/ZoneId;)\(type)") { vm, args in
            let zone = (try? vm.timeZoneValue(args, 0, "ZonedDateTime.now")) ?? NativeZone("UTC", fixedSeconds: 0)
            let millis = Int64((Date().timeIntervalSince1970 * 1000).rounded())
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone.timeZone
            let fields = TimeMath.fields(fromMillis: millis, calendar: calendar)
            return .object(vm.temporalHandle(.zoned, fields, zone: zone, offsetSeconds: zone.fixedSeconds ?? 0))
        }
        register("\(owner).toInstant()Ljava/time/Instant;") { vm, args in
            let value = try vm.temporal(args, 0, "ZonedDateTime.toInstant")
            return .object(vm.temporalHandle(.instant, value.fields, epochMillis: value.millis))
        }
        register("\(owner).toEpochSecond()J") { vm, args in
            let millis = try vm.temporal(args, 0, "ZonedDateTime.toEpochSecond").millis
            return .long(Int64((Double(millis) / 1000).rounded(.down)))
        }
        register("\(owner).toLocalDate()Ljava/time/LocalDate;") { vm, args in
            .object(vm.temporalHandle(.date, try vm.temporal(args, 0, "ZonedDateTime.toLocalDate").fields))
        }
        register("\(owner).toLocalTime()Ljava/time/LocalTime;") { vm, args in
            .object(vm.temporalHandle(.time, try vm.temporal(args, 0, "ZonedDateTime.toLocalTime").fields))
        }
        register("\(owner).toLocalDateTime()Ljava/time/LocalDateTime;") { vm, args in
            .object(vm.temporalHandle(.dateTime, try vm.temporal(args, 0, "ZonedDateTime.toLocalDateTime").fields))
        }
        register("\(owner).toOffsetDateTime()Ljava/time/OffsetDateTime;") { vm, args in
            let value = try vm.temporal(args, 0, "ZonedDateTime.toOffsetDateTime")
            let offset = value.zonedOffsetSeconds
            return .object(vm.temporalHandle(
                .offsetDateTime,
                value.fields,
                zone: NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset),
                offsetSeconds: offset
            ))
        }
        register("\(owner).getOffset()Ljava/time/ZoneOffset;") { vm, args in
            let offset = try vm.temporal(args, 0, "ZonedDateTime.getOffset").zonedOffsetSeconds
            return .object(vm.allocateForeign("java.time.ZoneOffset", NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset)))
        }
        register("\(owner).getZone()Ljava/time/ZoneId;") { vm, args in
            let zone = try vm.temporal(args, 0, "ZonedDateTime.getZone").zone ?? NativeZone("UTC", fixedSeconds: 0)
            return .object(vm.allocateForeign("java.time.ZoneId", zone))
        }
        register("\(owner).withZoneSameInstant(Ljava/time/ZoneId;)\(type)") { vm, args in
            let value = try vm.temporal(args, 0, "ZonedDateTime.withZoneSameInstant")
            let zone = try vm.timeZoneValue(args, 1, "ZonedDateTime.withZoneSameInstant")
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone.timeZone
            let fields = TimeMath.fields(fromMillis: value.millis, calendar: calendar)
            return .object(vm.temporalHandle(.zoned, fields, zone: zone, offsetSeconds: zone.fixedSeconds ?? 0))
        }
        register("\(owner).withZoneSameLocal(Ljava/time/ZoneId;)\(type)") { vm, args in
            let value = try vm.temporal(args, 0, "ZonedDateTime.withZoneSameLocal")
            let zone = try vm.timeZoneValue(args, 1, "ZonedDateTime.withZoneSameLocal")
            return .object(vm.temporalHandle(.zoned, value.fields, zone: zone, offsetSeconds: zone.fixedSeconds ?? 0))
        }
        register("\(owner).withFixedOffsetZone()\(type)") { vm, args in
            let value = try vm.temporal(args, 0, "ZonedDateTime.withFixedOffsetZone")
            let offset = value.zonedOffsetSeconds
            return .object(vm.temporalHandle(
                .zoned,
                value.fields,
                zone: NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset),
                offsetSeconds: offset
            ))
        }

        registerDateGetters(owner)
        registerTimeGetters(owner)
        registerStdTemporal(owner, parameters: ["Ljava/time/chrono/ChronoZonedDateTime;", type])
        registerShifts(owner, type, [
            ("plusDays", .day, 1), ("minusDays", .day, -1),
            ("plusWeeks", .day, 7), ("minusWeeks", .day, -7),
            ("plusMonths", .month, 1), ("minusMonths", .month, -1),
            ("plusYears", .year, 1), ("minusYears", .year, -1),
            ("plusHours", .hour, 1), ("minusHours", .hour, -1),
            ("plusMinutes", .minute, 1), ("minusMinutes", .minute, -1),
            ("plusSeconds", .second, 1), ("minusSeconds", .second, -1),
        ])
        registerUnitArithmetic(owner, type)
        registerWith(owner, type, "withYear") { fields, value in fields.year = value }
        registerWith(owner, type, "withMonth") { fields, value in fields.month = value }
        registerWith(owner, type, "withDayOfMonth") { fields, value in fields.day = value }
        registerWith(owner, type, "withHour") { fields, value in fields.hour = value }
        registerWith(owner, type, "withMinute") { fields, value in fields.minute = value }
        registerWith(owner, type, "withSecond") { fields, value in fields.second = value }
        registerWith(owner, type, "withNano") { fields, value in fields.nanos = value }
    }

    // MARK: OffsetDateTime

    func installOffsetDateTimeStandIns() {
        let owner = "java.time.OffsetDateTime"
        let type = "Ljava/time/OffsetDateTime;"

        register("\(owner).parse(Ljava/lang/CharSequence;)\(type)") { vm, args in
            let parsed = try vm.parsedTemporal(args, textIndex: 0, formatterIndex: -1, name: "OffsetDateTime.parse")
            return try vm.temporalFromParsed(parsed, kind: .offsetDateTime, fallbackZone: nil, name: "OffsetDateTime.parse")
        }
        register("\(owner).parse(Ljava/lang/CharSequence;Ljava/time/format/DateTimeFormatter;)\(type)") { vm, args in
            let parsed = try vm.parsedTemporal(args, textIndex: 0, formatterIndex: 1, name: "OffsetDateTime.parse")
            return try vm.temporalFromParsed(parsed, kind: .offsetDateTime, fallbackZone: vm.formatterZone(args, 1), name: "OffsetDateTime.parse")
        }
        register("\(owner).now()\(type)") { vm, _ in
            let offset = TimeZone.current.secondsFromGMT()
            let millis = Int64((Date().timeIntervalSince1970 * 1000).rounded())
            let fields = TimeMath.fields(fromMillis: millis, offsetSeconds: offset)
            return .object(vm.temporalHandle(.offsetDateTime, fields, zone: NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset), offsetSeconds: offset))
        }
        register("\(owner).now(Ljava/time/ZoneId;)\(type)") { vm, args in
            let zone = (try? vm.timeZoneValue(args, 0, "OffsetDateTime.now")) ?? NativeZone("UTC", fixedSeconds: 0)
            let millis = Int64((Date().timeIntervalSince1970 * 1000).rounded())
            let offset = zone.fixedSeconds ?? zone.timeZone.secondsFromGMT(for: Date())
            let fields = TimeMath.fields(fromMillis: millis, offsetSeconds: offset)
            return .object(vm.temporalHandle(.offsetDateTime, fields, zone: NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset), offsetSeconds: offset))
        }
        register("\(owner).of(Ljava/time/LocalDateTime;Ljava/time/ZoneOffset;)\(type)") { vm, args in
            let local = try vm.temporal(args, 0, "OffsetDateTime.of")
            let offset = (try? vm.timeZoneValue(args, 1, "OffsetDateTime.of"))?.fixedSeconds ?? 0
            return .object(vm.temporalHandle(.offsetDateTime, local.fields, zone: NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset), offsetSeconds: offset))
        }
        register("\(owner).of(IIIIIIILjava/time/ZoneOffset;)\(type)") { vm, args in
            var fields = TimeFields()
            fields.year = Int(vm.int(args, 0))
            fields.month = Int(vm.int(args, 1))
            fields.day = Int(vm.int(args, 2))
            fields.hour = Int(vm.int(args, 3))
            fields.minute = Int(vm.int(args, 4))
            fields.second = Int(vm.int(args, 5))
            fields.nanos = Int(vm.int(args, 6))
            let offset = (try? vm.timeZoneValue(args, 7, "OffsetDateTime.of"))?.fixedSeconds ?? 0
            return .object(vm.temporalHandle(.offsetDateTime, fields, zone: NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset), offsetSeconds: offset))
        }
        register("\(owner).toInstant()Ljava/time/Instant;") { vm, args in
            let value = try vm.temporal(args, 0, "OffsetDateTime.toInstant")
            return .object(vm.temporalHandle(.instant, value.fields, epochMillis: value.millis))
        }
        register("\(owner).toEpochSecond()J") { vm, args in
            let millis = try vm.temporal(args, 0, "OffsetDateTime.toEpochSecond").millis
            return .long(Int64((Double(millis) / 1000).rounded(.down)))
        }
        register("\(owner).toLocalDate()Ljava/time/LocalDate;") { vm, args in
            .object(vm.temporalHandle(.date, try vm.temporal(args, 0, "OffsetDateTime.toLocalDate").fields))
        }
        register("\(owner).toLocalTime()Ljava/time/LocalTime;") { vm, args in
            .object(vm.temporalHandle(.time, try vm.temporal(args, 0, "OffsetDateTime.toLocalTime").fields))
        }
        register("\(owner).toLocalDateTime()Ljava/time/LocalDateTime;") { vm, args in
            .object(vm.temporalHandle(.dateTime, try vm.temporal(args, 0, "OffsetDateTime.toLocalDateTime").fields))
        }
        register("\(owner).toZonedDateTime()Ljava/time/ZonedDateTime;") { vm, args in
            let value = try vm.temporal(args, 0, "OffsetDateTime.toZonedDateTime")
            let offset = value.offsetSeconds
            return .object(vm.temporalHandle(.zoned, value.fields, zone: NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset), offsetSeconds: offset))
        }
        register("\(owner).getOffset()Ljava/time/ZoneOffset;") { vm, args in
            let offset = try vm.temporal(args, 0, "OffsetDateTime.getOffset").offsetSeconds
            return .object(vm.allocateForeign("java.time.ZoneOffset", NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset)))
        }
        register("\(owner).withOffsetSameInstant(Ljava/time/ZoneOffset;)\(type)") { vm, args in
            let value = try vm.temporal(args, 0, "OffsetDateTime.withOffsetSameInstant")
            let offset = (try? vm.timeZoneValue(args, 1, "OffsetDateTime.withOffsetSameInstant"))?.fixedSeconds ?? 0
            let fields = TimeMath.fields(fromMillis: value.millis, offsetSeconds: offset)
            return .object(vm.temporalHandle(.offsetDateTime, fields, zone: NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset), offsetSeconds: offset))
        }
        register("\(owner).withOffsetSameLocal(Ljava/time/ZoneOffset;)\(type)") { vm, args in
            let value = try vm.temporal(args, 0, "OffsetDateTime.withOffsetSameLocal")
            let offset = (try? vm.timeZoneValue(args, 1, "OffsetDateTime.withOffsetSameLocal"))?.fixedSeconds ?? 0
            return .object(vm.temporalHandle(.offsetDateTime, value.fields, zone: NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset), offsetSeconds: offset))
        }

        registerDateGetters(owner)
        registerTimeGetters(owner)
        registerStdTemporal(owner, parameters: [type])
        registerShifts(owner, type, [
            ("plusDays", .day, 1), ("minusDays", .day, -1),
            ("plusWeeks", .day, 7), ("minusWeeks", .day, -7),
            ("plusMonths", .month, 1), ("minusMonths", .month, -1),
            ("plusYears", .year, 1), ("minusYears", .year, -1),
            ("plusHours", .hour, 1), ("minusHours", .hour, -1),
            ("plusMinutes", .minute, 1), ("minusMinutes", .minute, -1),
            ("plusSeconds", .second, 1), ("minusSeconds", .second, -1),
        ])
        registerUnitArithmetic(owner, type)
        registerWith(owner, type, "withYear") { fields, value in fields.year = value }
        registerWith(owner, type, "withMonth") { fields, value in fields.month = value }
        registerWith(owner, type, "withDayOfMonth") { fields, value in fields.day = value }
        registerWith(owner, type, "withHour") { fields, value in fields.hour = value }
        registerWith(owner, type, "withMinute") { fields, value in fields.minute = value }
        registerWith(owner, type, "withSecond") { fields, value in fields.second = value }
        registerWith(owner, type, "withNano") { fields, value in fields.nanos = value }
    }

    // MARK: Instant

    func installInstantStandIns() {
        let owner = "java.time.Instant"
        let type = "Ljava/time/Instant;"

        register("\(owner).parse(Ljava/lang/CharSequence;)\(type)") { vm, args in
            let parsed = try vm.parsedTemporal(args, textIndex: 0, formatterIndex: -1, name: "Instant.parse")
            return try vm.temporalFromParsed(parsed, kind: .instant, fallbackZone: nil, name: "Instant.parse")
        }
        register("\(owner).now()\(type)") { vm, _ in
            let millis = Int64((Date().timeIntervalSince1970 * 1000).rounded())
            return .object(vm.temporalHandle(.instant, TimeMath.fields(fromMillis: millis, offsetSeconds: 0), epochMillis: millis))
        }
        register("\(owner).ofEpochSecond(J)\(type)") { vm, args in
            let millis = vm.long(args, 0) * 1000
            return .object(vm.temporalHandle(.instant, TimeMath.fields(fromMillis: millis, offsetSeconds: 0), epochMillis: millis))
        }
        register("\(owner).ofEpochSecond(JJ)\(type)") { vm, args in
            let millis = vm.long(args, 0) * 1000 + vm.long(args, 2) / 1_000_000
            return .object(vm.temporalHandle(.instant, TimeMath.fields(fromMillis: millis, offsetSeconds: 0), epochMillis: millis))
        }
        register("\(owner).ofEpochMilli(J)\(type)") { vm, args in
            let millis = vm.long(args, 0)
            return .object(vm.temporalHandle(.instant, TimeMath.fields(fromMillis: millis, offsetSeconds: 0), epochMillis: millis))
        }
        register("\(owner).toEpochMilli()J") { vm, args in
            .long(try vm.temporal(args, 0, "Instant.toEpochMilli").epochMillis)
        }
        register("\(owner).getEpochSecond()J") { vm, args in
            let value = try vm.temporal(args, 0, "Instant.getEpochSecond")
            return .long(Int64((Double(value.epochMillis) / 1000).rounded(.down)))
        }
        register("\(owner).atOffset(Ljava/time/ZoneOffset;)Ljava/time/OffsetDateTime;") { vm, args in
            let value = try vm.temporal(args, 0, "Instant.atOffset")
            let offset = (try? vm.timeZoneValue(args, 1, "Instant.atOffset"))?.fixedSeconds ?? 0
            let fields = TimeMath.fields(fromMillis: value.epochMillis, offsetSeconds: offset)
            return .object(vm.temporalHandle(
                .offsetDateTime,
                fields,
                zone: NativeZone(TimeZones.offsetText(offset), fixedSeconds: offset),
                offsetSeconds: offset
            ))
        }
        register("\(owner).atZone(Ljava/time/ZoneId;)Ljava/time/ZonedDateTime;") { vm, args in
            let value = try vm.temporal(args, 0, "Instant.atZone")
            let zone = try vm.timeZoneValue(args, 1, "Instant.atZone")
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone.timeZone
            let fields = TimeMath.fields(fromMillis: value.epochMillis, calendar: calendar)
            return .object(vm.temporalHandle(.zoned, fields, zone: zone, offsetSeconds: zone.fixedSeconds ?? 0))
        }
        register("\(owner).plusSeconds(J)\(type)") { vm, args in
            let value = try vm.temporal(args, 0, "Instant.plusSeconds")
            return .object(vm.temporalHandle(.instant, value.fields, epochMillis: value.epochMillis + vm.long(args, 1) * 1000))
        }
        register("\(owner).minusSeconds(J)\(type)") { vm, args in
            let value = try vm.temporal(args, 0, "Instant.minusSeconds")
            return .object(vm.temporalHandle(.instant, value.fields, epochMillis: value.epochMillis - vm.long(args, 1) * 1000))
        }
        register("\(owner).plusMillis(J)\(type)") { vm, args in
            let value = try vm.temporal(args, 0, "Instant.plusMillis")
            return .object(vm.temporalHandle(.instant, value.fields, epochMillis: value.epochMillis + vm.long(args, 1)))
        }
        register("\(owner).minusMillis(J)\(type)") { vm, args in
            let value = try vm.temporal(args, 0, "Instant.minusMillis")
            return .object(vm.temporalHandle(.instant, value.fields, epochMillis: value.epochMillis - vm.long(args, 1)))
        }
        register("\(owner).plusNanos(J)\(type)") { vm, args in
            let value = try vm.temporal(args, 0, "Instant.plusNanos")
            return .object(vm.temporalHandle(.instant, value.fields, epochMillis: value.epochMillis + vm.long(args, 1) / 1_000_000))
        }
        register("\(owner).minusNanos(J)\(type)") { vm, args in
            let value = try vm.temporal(args, 0, "Instant.minusNanos")
            return .object(vm.temporalHandle(.instant, value.fields, epochMillis: value.epochMillis - vm.long(args, 1) / 1_000_000))
        }
        register("\(owner).plus(Ljava/time/temporal/TemporalAmount;)\(type)") { vm, args in
            let value = try vm.temporal(args, 0, "Instant.plus")
            let delta = vm.payload(at: vm.handle(args, 1), as: NativeTimeDuration.self)?.nanos ?? 0
            return .object(vm.temporalHandle(.instant, value.fields, epochMillis: value.epochMillis + delta / 1_000_000))
        }
        register("\(owner).minus(Ljava/time/temporal/TemporalAmount;)\(type)") { vm, args in
            let value = try vm.temporal(args, 0, "Instant.minus")
            let delta = vm.payload(at: vm.handle(args, 1), as: NativeTimeDuration.self)?.nanos ?? 0
            return .object(vm.temporalHandle(.instant, value.fields, epochMillis: value.epochMillis - delta / 1_000_000))
        }

        registerTimeGetters(owner)
        registerStdTemporal(owner, parameters: [type])
        registerUnitArithmetic(owner, type)
    }

    // MARK: Duration

    func installDurationStandIns() {
        let owner = "java.time.Duration"
        let type = "Ljava/time/Duration;"

        register("\(owner).ofSeconds(J)\(type)") { vm, args in
            .object(vm.allocateForeign(owner, NativeTimeDuration(nanos: vm.long(args, 0) * 1_000_000_000)))
        }
        register("\(owner).ofSeconds(JJ)\(type)") { vm, args in
            .object(vm.allocateForeign(owner, NativeTimeDuration(nanos: vm.long(args, 0) * 1_000_000_000 + vm.long(args, 2))))
        }
        register("\(owner).ofMinutes(J)\(type)") { vm, args in
            .object(vm.allocateForeign(owner, NativeTimeDuration(nanos: vm.long(args, 0) * 60_000_000_000)))
        }
        register("\(owner).ofHours(J)\(type)") { vm, args in
            .object(vm.allocateForeign(owner, NativeTimeDuration(nanos: vm.long(args, 0) * 3_600_000_000_000)))
        }
        register("\(owner).ofDays(J)\(type)") { vm, args in
            .object(vm.allocateForeign(owner, NativeTimeDuration(nanos: vm.long(args, 0) * 86_400_000_000_000)))
        }
        register("\(owner).ofMillis(J)\(type)") { vm, args in
            .object(vm.allocateForeign(owner, NativeTimeDuration(nanos: vm.long(args, 0) * 1_000_000)))
        }
        register("\(owner).ofNanos(J)\(type)") { vm, args in
            .object(vm.allocateForeign(owner, NativeTimeDuration(nanos: vm.long(args, 0))))
        }
        register("\(owner).between(Ljava/time/temporal/Temporal;Ljava/time/temporal/Temporal;)\(type)") { vm, args in
            let left = try vm.temporal(args, 0, "Duration.between")
            let right = try vm.temporal(args, 1, "Duration.between")
            return .object(vm.allocateForeign(owner, NativeTimeDuration(nanos: (right.millis - left.millis) * 1_000_000)))
        }
        register("\(owner).toMillis()J") { vm, args in
            .long((vm.payload(at: vm.handle(args, 0), as: NativeTimeDuration.self)?.nanos ?? 0) / 1_000_000)
        }
        register("\(owner).toSeconds()J") { vm, args in
            .long((vm.payload(at: vm.handle(args, 0), as: NativeTimeDuration.self)?.nanos ?? 0) / 1_000_000_000)
        }
        register("\(owner).getSeconds()J") { vm, args in
            .long((vm.payload(at: vm.handle(args, 0), as: NativeTimeDuration.self)?.nanos ?? 0) / 1_000_000_000)
        }
        register("\(owner).getNano()I") { vm, args in
            .int(Int32((vm.payload(at: vm.handle(args, 0), as: NativeTimeDuration.self)?.nanos ?? 0) % 1_000_000_000))
        }
        register("\(owner).toMinutes()J") { vm, args in
            .long((vm.payload(at: vm.handle(args, 0), as: NativeTimeDuration.self)?.nanos ?? 0) / 60_000_000_000)
        }
        register("\(owner).toHours()J") { vm, args in
            .long((vm.payload(at: vm.handle(args, 0), as: NativeTimeDuration.self)?.nanos ?? 0) / 3_600_000_000_000)
        }
        register("\(owner).isZero()Z") { vm, args in
            .int((vm.payload(at: vm.handle(args, 0), as: NativeTimeDuration.self)?.nanos ?? 0) == 0 ? 1 : 0)
        }
        register("\(owner).isNegative()Z") { vm, args in
            .int((vm.payload(at: vm.handle(args, 0), as: NativeTimeDuration.self)?.nanos ?? 0) < 0 ? 1 : 0)
        }
        register("\(owner).plus(\(type))\(type)") { vm, args in
            let left = vm.payload(at: vm.handle(args, 0), as: NativeTimeDuration.self)?.nanos ?? 0
            let right = vm.payload(at: vm.handle(args, 1), as: NativeTimeDuration.self)?.nanos ?? 0
            return .object(vm.allocateForeign(owner, NativeTimeDuration(nanos: left + right)))
        }
        register("\(owner).minus(\(type))\(type)") { vm, args in
            let left = vm.payload(at: vm.handle(args, 0), as: NativeTimeDuration.self)?.nanos ?? 0
            let right = vm.payload(at: vm.handle(args, 1), as: NativeTimeDuration.self)?.nanos ?? 0
            return .object(vm.allocateForeign(owner, NativeTimeDuration(nanos: left - right)))
        }
        register("\(owner).toString()Ljava/lang/String;") { vm, args in
            let nanos = vm.payload(at: vm.handle(args, 0), as: NativeTimeDuration.self)?.nanos ?? 0
            return .object(vm.stringHandle("PT\(Double(nanos) / 1_000_000_000)S"))
        }
    }

    // MARK: DateTimeFormatter

    func installFormatterStandIns() {
        let owner = "java.time.format.DateTimeFormatter"
        let type = "Ljava/time/format/DateTimeFormatter;"

        register("\(owner).ofPattern(Ljava/lang/String;)\(type)") { vm, args in
            .object(vm.allocateForeign(owner, NativeDateTimeFormatter(pattern: vm.text(args, 0))))
        }
        register("\(owner).ofPattern(Ljava/lang/String;Ljava/util/Locale;)\(type)") { vm, args in
            let locale = vm.localeTag(vm.handle(args, 1)) ?? "en_US_POSIX"
            return .object(vm.allocateForeign(owner, NativeDateTimeFormatter(pattern: vm.text(args, 0), locale: locale)))
        }
        register("\(owner).format(Ljava/time/temporal/TemporalAccessor;)Ljava/lang/String;") { vm, args in
            let formatter = try vm.timeFormatter(args, 0, "DateTimeFormatter.format")
            let value = try vm.temporal(args, 1, "DateTimeFormatter.format")
            return .object(vm.stringHandle(try vm.formattedTemporal(value, formatter, name: "DateTimeFormatter.format")))
        }
        register("\(owner).parse(Ljava/lang/CharSequence;)Ljava/time/temporal/TemporalAccessor;") { vm, args in
            let formatter = try vm.timeFormatter(args, 0, "DateTimeFormatter.parse")
            let text = vm.text(args, 1)
            guard let parsed = TimePattern.parsed(text, pattern: formatter.pattern, locale: formatter.locale, zone: formatter.zone) else {
                throw InterpreterError.javaException("DateTimeParseException: could not read \"\(text)\"")
            }
            let kind: NativeTemporal.Kind = parsed.hasDate ? (parsed.hasTime ? .dateTime : .date) : .time
            return .object(vm.temporalHandle(
                kind,
                parsed.fields,
                zone: parsed.zone ?? formatter.zone,
                offsetSeconds: parsed.offsetSeconds ?? 0
            ))
        }
        // parse(text) { query }: the parsed time is handed to the query, as the
        // lambda (e.g. LocalDate::from) asks.
        register("\(owner).parse(Ljava/lang/CharSequence;Ljava/time/temporal/TemporalQuery;)Ljava/lang/Object;") { vm, args in
            let formatter = try vm.timeFormatter(args, 0, "DateTimeFormatter.parse")
            let text = vm.text(args, 1)
            guard let parsed = TimePattern.parsed(text, pattern: formatter.pattern, locale: formatter.locale, zone: formatter.zone) else {
                throw InterpreterError.javaException("DateTimeParseException: could not read \"\(text)\"")
            }
            let kind: NativeTemporal.Kind = parsed.hasDate ? (parsed.hasTime ? .dateTime : .date) : .time
            let temporal = vm.temporalHandle(
                kind,
                parsed.fields,
                zone: parsed.zone ?? formatter.zone,
                offsetSeconds: parsed.offsetSeconds ?? 0
            )
            let query = vm.handle(args, 2)
            if query != 0,
               vm.responds(to: "queryFrom", descriptor: "(Ljava/time/temporal/TemporalAccessor;)Ljava/lang/Object;", on: query) {
                let outcome = try vm.call(
                    method: "queryFrom",
                    descriptor: "(Ljava/time/temporal/TemporalAccessor;)Ljava/lang/Object;",
                    on: query,
                    arguments: [.object(temporal)]
                )
                return outcome.value
            }
            return .object(temporal)
        }
        register("\(owner).withLocale(Ljava/util/Locale;)\(type)") { vm, args in
            let formatter = try vm.timeFormatter(args, 0, "DateTimeFormatter.withLocale")
            let copy = NativeDateTimeFormatter(
                pattern: formatter.pattern,
                locale: vm.localeTag(vm.handle(args, 1)) ?? formatter.locale,
                zone: formatter.zone
            )
            return .object(vm.allocateForeign(owner, copy))
        }
        register("\(owner).withZone(Ljava/time/ZoneId;)\(type)") { vm, args in
            let formatter = try vm.timeFormatter(args, 0, "DateTimeFormatter.withZone")
            let copy = NativeDateTimeFormatter(pattern: formatter.pattern, locale: formatter.locale, zone: nil)
            if let zone = try? vm.timeZoneValue(args, 1, "DateTimeFormatter.withZone") {
                copy.zone = zone
            }
            return .object(vm.allocateForeign(owner, copy))
        }
        register("\(owner).getZone()Ljava/time/ZoneId;") { vm, args in
            let formatter = try vm.timeFormatter(args, 0, "DateTimeFormatter.getZone")
            guard let zone = formatter.zone else { return .object(0) }
            return .object(vm.allocateForeign("java.time.ZoneId", zone))
        }
        register("\(owner).withResolverStyle(Ljava/time/format/ResolverStyle;)\(type)") { vm, args in
            .object(vm.handle(args, 0))
        }
        register("\(owner).toString()Ljava/lang/String;") { vm, args in
            let formatter = try vm.timeFormatter(args, 0, "DateTimeFormatter.toString")
            return .object(vm.stringHandle(formatter.pattern ?? "ISO"))
        }

        let iso: [String: String] = [
            "ISO_LOCAL_DATE": "yyyy-MM-dd",
            "ISO_LOCAL_TIME": "HH:mm:ss",
            "ISO_LOCAL_DATE_TIME": "yyyy-MM-dd'T'HH:mm:ss",
            "ISO_OFFSET_DATE_TIME": "yyyy-MM-dd'T'HH:mm:ssXXX",
            "ISO_OFFSET_DATE": "yyyy-MM-ddXXX",
            "ISO_ZONED_DATE_TIME": "yyyy-MM-dd'T'HH:mm:ssXXX",
            "ISO_INSTANT": "yyyy-MM-dd'T'HH:mm:ss'Z'",
            "ISO_DATE": "yyyy-MM-ddXXX",
            "ISO_DATE_TIME": "yyyy-MM-dd'T'HH:mm:ssXXX",
            "RFC_1123_DATE_TIME": "EEE, dd MMM yyyy HH:mm:ss zzz",
        ]
        for (name, pattern) in iso {
            libraryStaticFields["\(owner).\(name)"] = UInt64(
                allocateForeign(owner, NativeDateTimeFormatter(pattern: pattern))
            )
        }

        installFormatterBuilderStandIns()
    }

    private func installFormatterBuilderStandIns() {
        let owner = "java.time.format.DateTimeFormatterBuilder"
        let type = "Ljava/time/format/DateTimeFormatterBuilder;"

        register("\(owner).<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("DateTimeFormatterBuilder.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeFormatterBuilder()
            return .void
        }
        register("\(owner).appendPattern(Ljava/lang/String;)\(type)") { vm, args in
            if let builder = vm.payload(at: vm.handle(args, 0), as: NativeFormatterBuilder.self) {
                builder.pattern += vm.text(args, 1)
            }
            return .object(vm.handle(args, 0))
        }
        register("\(owner).appendLiteral(Ljava/lang/String;)\(type)") { vm, args in
            if let builder = vm.payload(at: vm.handle(args, 0), as: NativeFormatterBuilder.self) {
                let text = vm.text(args, 1)
                builder.pattern += "'" + text.replacingOccurrences(of: "'", with: "''") + "'"
            }
            return .object(vm.handle(args, 0))
        }
        register("\(owner).appendOffsetId()\(type)") { vm, args in
            if let builder = vm.payload(at: vm.handle(args, 0), as: NativeFormatterBuilder.self) {
                builder.pattern += "XXX"
            }
            return .object(vm.handle(args, 0))
        }
        register("\(owner).appendOffset(Ljava/lang/String;Ljava/lang/String;)\(type)") { vm, args in
            if let builder = vm.payload(at: vm.handle(args, 0), as: NativeFormatterBuilder.self) {
                let pattern = vm.text(args, 1)
                builder.pattern += pattern == "Z" ? "XXX" : (pattern.contains(":") ? "XXX" : "Z")
            }
            return .object(vm.handle(args, 0))
        }
        register("\(owner).appendZoneId()\(type)") { vm, args in
            if let builder = vm.payload(at: vm.handle(args, 0), as: NativeFormatterBuilder.self) {
                builder.pattern += "VV"
            }
            return .object(vm.handle(args, 0))
        }
        register("\(owner).appendZoneOrOffsetId()\(type)") { vm, args in
            if let builder = vm.payload(at: vm.handle(args, 0), as: NativeFormatterBuilder.self) {
                builder.pattern += "VV"
            }
            return .object(vm.handle(args, 0))
        }
        register("\(owner).appendLocalizedOffset(Ljava/time/format/TextStyle;)\(type)") { vm, args in
            if let builder = vm.payload(at: vm.handle(args, 0), as: NativeFormatterBuilder.self) {
                builder.pattern += "O"
            }
            return .object(vm.handle(args, 0))
        }
        register("\(owner).appendValue(Ljava/time/temporal/TemporalField;)\(type)") { vm, args in
            if let builder = vm.payload(at: vm.handle(args, 0), as: NativeFormatterBuilder.self) {
                let name = vm.payload(at: vm.handle(args, 1), as: NativeEnum.self)?.name ?? ""
                builder.pattern += Self.fieldPattern(name, width: 0)
            }
            return .object(vm.handle(args, 0))
        }
        register("\(owner).appendValue(Ljava/time/temporal/TemporalField;I)\(type)") { vm, args in
            if let builder = vm.payload(at: vm.handle(args, 0), as: NativeFormatterBuilder.self) {
                let name = vm.payload(at: vm.handle(args, 1), as: NativeEnum.self)?.name ?? ""
                builder.pattern += Self.fieldPattern(name, width: Int(vm.int(args, 2)))
            }
            return .object(vm.handle(args, 0))
        }
        register("\(owner).appendText(Ljava/time/temporal/TemporalField;)\(type)") { vm, args in
            if let builder = vm.payload(at: vm.handle(args, 0), as: NativeFormatterBuilder.self) {
                let name = vm.payload(at: vm.handle(args, 1), as: NativeEnum.self)?.name ?? ""
                switch name {
                case "MONTH_OF_YEAR": builder.pattern += "MMM"
                case "DAY_OF_WEEK": builder.pattern += "EEE"
                case "AMPM_OF_DAY": builder.pattern += "a"
                default: builder.pattern += "MMM"
                }
            }
            return .object(vm.handle(args, 0))
        }
        register("\(owner).appendFraction(Ljava/time/temporal/TemporalField;IIZ)\(type)") { vm, args in
            if let builder = vm.payload(at: vm.handle(args, 0), as: NativeFormatterBuilder.self) {
                let minimum = Int(vm.int(args, 2))
                let maximum = Int(vm.int(args, 3))
                let decimalPoint = vm.int(args, 4) != 0
                let width = Swift.min(Swift.max(maximum, minimum), 9)
                if decimalPoint { builder.pattern += "." }
                builder.pattern += String(repeating: "S", count: Swift.max(width, 1))
            }
            return .object(vm.handle(args, 0))
        }
        for method in [
            "parseCaseInsensitive", "parseCaseSensitive", "parseLenient", "parseStrict",
            "optionalStart", "optionalEnd",
        ] {
            register("\(owner).\(method)()\(type)") { vm, args in
                if let builder = vm.payload(at: vm.handle(args, 0), as: NativeFormatterBuilder.self) {
                    switch method {
                    case "optionalStart": builder.pattern += "["
                    case "optionalEnd": builder.pattern += "]"
                    default: break
                    }
                }
                return .object(vm.handle(args, 0))
            }
        }
        register("\(owner).toFormatter()Ljava/time/format/DateTimeFormatter;") { vm, args in
            let builder = vm.payload(at: vm.handle(args, 0), as: NativeFormatterBuilder.self)
            let formatter = NativeDateTimeFormatter(
                pattern: builder?.pattern ?? "",
                locale: builder?.locale ?? "en_US_POSIX",
                zone: builder?.zone
            )
            return .object(vm.allocateForeign("java.time.format.DateTimeFormatter", formatter))
        }
        register("\(owner).toFormatter(Ljava/util/Locale;)Ljava/time/format/DateTimeFormatter;") { vm, args in
            let builder = vm.payload(at: vm.handle(args, 0), as: NativeFormatterBuilder.self)
            let formatter = NativeDateTimeFormatter(
                pattern: builder?.pattern ?? "",
                locale: vm.localeTag(vm.handle(args, 1)) ?? builder?.locale ?? "en_US_POSIX",
                zone: builder?.zone
            )
            return .object(vm.allocateForeign("java.time.format.DateTimeFormatter", formatter))
        }
    }

    static func fieldPattern(_ name: String, width: Int) -> String {
        switch name {
        case "YEAR", "YEAR_OF_ERA":
            return String(repeating: "y", count: width > 0 ? width : 4)
        case "MONTH_OF_YEAR":
            return String(repeating: "M", count: width > 0 ? width : 2)
        case "DAY_OF_MONTH":
            return String(repeating: "d", count: width > 0 ? width : 2)
        case "HOUR_OF_DAY", "CLOCK_HOUR_OF_DAY":
            return String(repeating: "H", count: width > 0 ? width : 2)
        case "MINUTE_OF_HOUR":
            return String(repeating: "m", count: width > 0 ? width : 2)
        case "SECOND_OF_MINUTE":
            return String(repeating: "s", count: width > 0 ? width : 2)
        case "NANO_OF_SECOND":
            return String(repeating: "S", count: Swift.max(width, 3))
        case "DAY_OF_WEEK":
            return "EEE"
        case "AMPM_OF_DAY":
            return "a"
        default:
            return ""
        }
    }
}
