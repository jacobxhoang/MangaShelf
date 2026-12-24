//
//  ReadingTime.swift
//  Yomu
//
//  How long the reader was open, by the day it was read on. Mihon's Statistics counts
//  time read; a library and its read marks do not say how long a chapter was on screen for,
//  so the reader keeps it here in a small file of its own beside the library.
//

import Foundation
import Observation

@Observable
final class ReadingTime {
    /// Seconds read on each day, by the day it was read on: "yyyy-MM-dd" in the local calendar.
    private(set) var days: [String: Double] = [:]

    private let file: URL
    private let saveQueue = DispatchQueue(label: "Yomu.reading-time.save", qos: .utility)
    private var didLoad = false

    init(root: URL) {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        file = root.appendingPathComponent("reading-time.json")
    }

    /// Reads the days kept on disk off the main thread: the first screen does not wait
    /// for the file.
    @MainActor
    func loadIfNeeded() async {
        guard !didLoad else { return }
        didLoad = true

        let file = self.file
        let stored = await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: file),
                  let stored = try? JSONDecoder().decode([String: Double].self, from: data)
            else { return [String: Double]() }
            return stored
        }.value

        if days.isEmpty { days = stored }
    }

    /// Seconds read today.
    var today: Double {
        days[Self.dayKey(Date())] ?? 0
    }

    /// Seconds read this week, counting from the start of the week (Sunday in the US).
    var thisWeek: Double {
        guard let week = Calendar.current.dateInterval(of: .weekOfYear, for: Date()) else {
            return today
        }
        return days.reduce(0) { total, entry in
            guard let day = Self.date(from: entry.key), week.contains(day) else { return total }
            return total + entry.value
        }
    }

    /// Seconds read in all.
    var allTime: Double {
        days.values.reduce(0, +)
    }

    /// Days with a minute or more of reading.
    var daysRead: Int {
        days.values.filter { $0 >= 60 }.count
    }

    /// Adds the time a chapter was on screen for to today, and keeps it.
    func record(_ seconds: Double, on date: Date = Date()) {
        guard seconds >= 1 else { return }
        let key = Self.dayKey(date)
        days[key, default: 0] += seconds
        save()
    }

    /// Puts back the days a backup holds.
    func restore(_ days: [String: Double]) {
        self.days = days
        save()
    }

    private func save() {
        let snapshot = days
        let file = self.file
        saveQueue.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: file, options: .atomic)
        }
    }

    /// The key a day is kept under, in the local calendar.
    static func dayKey(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d",
                      components.year ?? 0, components.month ?? 0, components.day ?? 0)
    }

    /// The day a key stands for, in the local calendar.
    static func date(from key: String) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var components = DateComponents()
        components.year = parts[0]
        components.month = parts[1]
        components.day = parts[2]
        return Calendar.current.date(from: components)
    }

    /// "2 h 15 min", "45 min", or "30 s" — the way Mihon's statistics writes a length of time.
    static func formatted(_ seconds: Double) -> String {
        let total = max(Int(seconds.rounded()), 0)
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        if hours > 0 {
            return minutes > 0 ? "\(hours) h \(minutes) min" : "\(hours) h"
        }
        if minutes > 0 { return "\(minutes) min" }
        return "\(total) s"
    }
}
