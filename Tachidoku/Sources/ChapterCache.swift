//
//  ChapterCache.swift
//  Yomu
//
//  The chapters and details a title last came back with, kept beside the library so a
//  title opens with its chapter count and list at once while the source is asked again.
//

import CryptoKit
import Foundation

/// What a title last answered with: its chapter list and its details. Mihon keeps this in
/// its database; here it is a small file per title in the app's folder, trimmed to the
/// most recently updated ones, with the current entries also in memory.
final class ChapterCache: @unchecked Sendable {
    struct Entry: Codable, Equatable {
        var chapters: [Chapter] = []
        var details: Manga?
        var updated: Date?
        /// An anime's seasons, so a title that lists seasons opens on them at once.
        var seasons: [Manga]?
    }

    /// How many titles' files are kept; the oldest are dropped past this.
    private static let limit = 150
    private static let writesPerPrune = 40
    private static let queue = DispatchQueue(label: "Yomu.chapters.cache", qos: .utility)
    private static var writesSincePrune = 0

    private let root: URL
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    /// Titles whose file has been looked for already, so an empty one is not read twice.
    private var checked: Set<String> = []

    init(root: URL) {
        self.root = root
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// What is kept for a title: from memory, or read from its file the first time it is
    /// asked for. Nil when nothing was kept.
    func entry(for mangaID: String) async -> Entry? {
        lock.lock()
        if let known = entries[mangaID] {
            lock.unlock()
            return known
        }
        if checked.contains(mangaID) {
            lock.unlock()
            return nil
        }
        lock.unlock()

        let url = fileURL(for: mangaID)
        let loaded = await Task.detached(priority: .userInitiated) {
            Self.read(at: url)
        }.value

        lock.lock()
        checked.insert(mangaID)
        if let loaded, entries[mangaID] == nil {
            entries[mangaID] = loaded
        }
        let entry = entries[mangaID]
        lock.unlock()
        return entry
    }

    /// Keeps what a source or the app's own store just answered. Passing only chapters or
    /// only details leaves the other as it was kept.
    func update(mangaID: String, chapters: [Chapter]? = nil, details: Manga? = nil, seasons: [Manga]? = nil) {
        lock.lock()
        let previous = entries[mangaID]
        var entry = previous ?? Entry()
        if let chapters { entry.chapters = chapters }
        if let details { entry.details = details }
        if let seasons { entry.seasons = seasons }
        entry.updated = Date()
        entries[mangaID] = entry
        checked.insert(mangaID)
        // A title opened again usually answers with the same list and record it had: keep the
        // fresh timestamp in memory, but do not encode and write the same file all over again.
        let unchanged = previous != nil
            && previous?.chapters == entry.chapters
            && previous?.details == entry.details
            && previous?.seasons == entry.seasons
        lock.unlock()
        guard !unchanged else { return }

        let url = fileURL(for: mangaID)
        let snapshot = entry
        let root = root
        Self.queue.async {
            Self.write(snapshot, to: url)
            Self.writesSincePrune += 1
            if Self.writesSincePrune >= Self.writesPerPrune {
                Self.writesSincePrune = 0
                Self.prune(root)
            }
        }
    }

    private func fileURL(for mangaID: String) -> URL {
        let digest = SHA256.hash(data: Data(mangaID.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent("\(name).json")
    }

    private static func read(at url: URL) -> Entry? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let entry = try? JSONDecoder().decode(Entry.self, from: data)
        else { return nil }
        return entry
    }

    private static func write(_ entry: Entry, to url: URL) {
        guard let data = try? JSONEncoder().encode(entry) else { return }
        try? data.write(to: url, options: .atomic)
    }

    /// Keeps the folder to the most recently updated titles.
    private static func prune(_ root: URL) {
        let manager = FileManager.default
        guard let files = try? manager.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ), files.count > limit else { return }

        let dated = files.map { file -> (url: URL, date: Date) in
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                ?? .distantPast
            return (file, date)
        }.sorted { $0.date > $1.date }

        for file in dated.dropFirst(limit) {
            try? manager.removeItem(at: file.url)
        }
    }
}
