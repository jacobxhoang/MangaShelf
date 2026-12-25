//
//  DictionaryStore.swift
//  Tachidoku
//
//  Yomitan-compatible term dictionaries and OCR of a reader page for lookups.
//

import Foundation
import Observation
import UIKit
import Vision

@Observable
final class DictionaryStore: @unchecked Sendable {
    struct DictionaryInfo: Codable, Hashable, Identifiable, Sendable {
        var id: String
        var name: String
        var termCount: Int
    }

    struct Entry: Codable, Hashable, Sendable, Identifiable {
        let term: String
        let reading: String
        let gloss: String

        var id: String { "\(term)|\(reading)" }
    }

    enum DictionaryError: LocalizedError {
        case unreadable
        case empty

        var errorDescription: String? {
            switch self {
            case .unreadable: return "That file is not a dictionary archive."
            case .empty: return "No dictionary entries were found in that file."
            }
        }
    }

    let root: URL
    private let indexURL: URL
    @ObservationIgnored private let lock = NSLock()
    @ObservationIgnored private var storedBanks: [String: [Entry]] = [:]
    private(set) var dictionaries: [DictionaryInfo] = []
    /// Words saved from a lookup, kept for review in the vocabulary page.
    private(set) var vocabulary: [Entry] = []

    private var vocabularyURL: URL { root.appendingPathComponent("vocabulary.json") }

    init(root: URL) {
        self.root = root
        indexURL = root.appendingPathComponent("index.json")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// Reads the imported dictionaries off the main thread.
    @MainActor
    func load() async {
        let root = self.root
        let indexURL = self.indexURL
        let loaded = await Task.detached(priority: .utility) { () -> ([DictionaryInfo], [String: [Entry]], [Entry]) in
            let words = (try? Data(contentsOf: root.appendingPathComponent("vocabulary.json")))
                .flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
            guard let data = try? Data(contentsOf: indexURL),
                  let info = try? JSONDecoder().decode([DictionaryInfo].self, from: data)
            else { return ([], [:], words) }
            var banks: [String: [Entry]] = [:]
            for item in info {
                let file = root.appendingPathComponent("\(item.id).json")
                guard let bankData = try? Data(contentsOf: file),
                      let entries = try? JSONDecoder().decode([Entry].self, from: bankData)
                else { continue }
                banks[item.id] = entries
            }
            return (info, banks, words)
        }.value

        lock.lock()
        storedBanks = loaded.1
        lock.unlock()
        dictionaries = loaded.0
        vocabulary = loaded.2
    }

    @MainActor
    func addToVocabulary(_ entry: Entry) {
        guard !vocabulary.contains(entry) else { return }
        vocabulary.insert(entry, at: 0)
        saveVocabulary()
    }

    @MainActor
    func removeFromVocabulary(_ entry: Entry) {
        vocabulary.removeAll { $0 == entry }
        saveVocabulary()
    }

    private func saveVocabulary() {
        if let data = try? JSONEncoder().encode(vocabulary) {
            try? data.write(to: vocabularyURL, options: .atomic)
        }
    }

    /// Imports a Yomitan ZIP archive (`term_bank_*.json` files inside).
    @MainActor
    func importDictionary(data: Data, name: String) async throws -> DictionaryInfo {
        let parsed = try await Task.detached(priority: .userInitiated) {
            try Self.parse(data: data)
        }.value
        guard !parsed.isEmpty else { throw DictionaryError.empty }

        let info = DictionaryInfo(id: UUID().uuidString, name: name, termCount: parsed.count)
        let file = root.appendingPathComponent("\(info.id).json")
        if let encoded = try? JSONEncoder().encode(parsed) {
            try? encoded.write(to: file, options: .atomic)
        }

        lock.lock()
        storedBanks[info.id] = parsed
        lock.unlock()
        dictionaries.append(info)

        if let encoded = try? JSONEncoder().encode(dictionaries) {
            try? encoded.write(to: indexURL, options: .atomic)
        }
        return info
    }

    @MainActor
    func remove(_ info: DictionaryInfo) {
        try? FileManager.default.removeItem(at: root.appendingPathComponent("\(info.id).json"))
        lock.lock()
        storedBanks[info.id] = nil
        lock.unlock()
        dictionaries.removeAll { $0.id == info.id }
        if let encoded = try? JSONEncoder().encode(dictionaries) {
            try? encoded.write(to: indexURL, options: .atomic)
        }
    }

    /// Finds the dictionary entries for the words in a query. The longest matching term comes
    /// first, so a compound word is shown before its parts.
    func lookup(_ query: String, limit: Int = 30) -> [Entry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        lock.lock()
        let all = storedBanks.values.flatMap { $0 }
        lock.unlock()
        guard !all.isEmpty else { return [] }

        let needle = trimmed.lowercased()
        var found: [(entry: Entry, score: Int)] = []
        for entry in all {
            guard !entry.term.isEmpty, entry.term.count <= needle.count else { continue }
            let term = entry.term.lowercased()
            if needle == term {
                found.append((entry, 10_000))
            } else if needle.contains(term) {
                found.append((entry, term.count * 10))
            } else if needle.count >= 2, term.contains(needle) {
                found.append((entry, 1))
            }
        }
        found.sort { left, right in
            if left.score != right.score { return left.score > right.score }
            if left.entry.term.count != right.entry.term.count {
                return left.entry.term.count > right.entry.term.count
            }
            return left.entry.term < right.entry.term
        }

        var seen = Set<String>()
        var results: [Entry] = []
        for item in found {
            let key = "\(item.entry.term)|\(item.entry.reading)"
            guard seen.insert(key).inserted else { continue }
            results.append(item.entry)
            if results.count >= limit { break }
        }
        return results
    }

    private static func parse(data: Data) throws -> [Entry] {
        let archive: ZipArchive
        do {
            archive = try ZipArchive(data: data)
        } catch {
            throw DictionaryError.unreadable
        }

        let banks = archive.entries
            .map(\.name)
            .filter {
                let file = ($0 as NSString).lastPathComponent
                return file.hasPrefix("term_bank_") && file.hasSuffix(".json")
            }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }

        var entries: [Entry] = []
        for bank in banks {
            guard let bankData = try? archive.data(forName: bank),
                  let raw = try? JSONSerialization.jsonObject(with: bankData) as? [[Any]]
            else { continue }
            for item in raw {
                guard item.count > 5,
                      let term = item[0] as? String,
                      !term.isEmpty
                else { continue }
                let reading = (item[1] as? String) ?? ""
                let gloss = plain(item[5]).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !gloss.isEmpty else { continue }
                entries.append(Entry(term: term, reading: reading, gloss: String(gloss.prefix(400))))
            }
        }
        return entries
    }

    private static func plain(_ value: Any) -> String {
        if let text = value as? String { return text }
        if let list = value as? [Any] {
            return list.map(plain).filter { !$0.isEmpty }.joined(separator: "; ")
        }
        if let dict = value as? [String: Any] {
            if let text = dict["text"] as? String { return text }
            if let content = dict["content"] { return plain(content) }
        }
        return ""
    }
}

/// Reads the text on a reader page with the system's text recognizer.
enum PageTextRecognizer {
    static func recognize(in image: UIImage) async -> [String] {
        guard let cgImage = image.cgImage else { return [] }
        return await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            request.automaticallyDetectsLanguage = true
            request.recognitionLanguages = ["ja-JP", "en-US"]
            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            try? handler.perform([request])
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        }.value
    }
}
