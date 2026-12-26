//
//  LocalLibrarySource.swift
//  Tachidoku
//
//  CBZ archives imported from Files: one title and one chapter per archive, pages on disk.
//

import Foundation

final class LocalLibrarySource: MangaSource, @unchecked Sendable {
    struct Book: Codable, Hashable {
        var id: String
        var title: String
        var pages: Int
        var added: Date
        var author: String = ""
        var summary: String = ""
    }

    let root: URL
    private let indexURL: URL
    private let lock = NSLock()
    private var storedBooks: [Book] = []

    init(root: URL) {
        self.root = root
        indexURL = root.appendingPathComponent("index.json")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if let data = try? Data(contentsOf: indexURL),
           let books = try? JSONDecoder().decode([Book].self, from: data) {
            storedBooks = books
        }
    }

    /// The source's fixed id: the local-files entry lives on the Extensions page, not in the
    /// source lists, and library titles still look their source up by this id.
    static let sourceID = "local"

    var id: String { Self.sourceID }
    var name: String { "Local files" }
    var summary: String { "CBZ archives imported from Files." }
    var symbol: String { "folder" }
    var language: String { "all" }
    var kind: SourceKind { .manga }
    var supportsLatest: Bool { false }

    private var books: [Book] {
        lock.lock()
        defer { lock.unlock() }
        return storedBooks
    }

    private func updateBooks(_ change: (inout [Book]) -> Void) {
        lock.lock()
        change(&storedBooks)
        let snapshot = storedBooks
        lock.unlock()
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    func popular() async throws -> [Manga] {
        books
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            .map(manga(from:))
    }

    func latest() async throws -> [Manga] { try await popular() }

    func search(_ query: String) async throws -> [Manga] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return try await popular() }
        return books
            .filter { $0.title.localizedCaseInsensitiveContains(trimmed) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            .map(manga(from:))
    }

    func chapters(for manga: Manga) async throws -> [Chapter] {
        guard let book = book(for: manga) else { return [] }
        return [
            Chapter(
                mangaID: manga.id,
                url: book.id,
                name: "Chapter 1",
                number: 1,
                dateUpload: book.added
            )
        ]
    }

    func pages(for chapter: Chapter, in manga: Manga) async throws -> [PageRef] {
        guard let book = book(for: manga) else { return [] }
        return pageFiles(for: book.id).enumerated().map { index, url in
            PageRef(id: "\(chapter.id)|\(index)", index: index, kind: .file(url))
        }
    }

    func coverURL(for manga: Manga) -> URL? {
        guard let book = book(for: manga) else { return nil }
        return pageFiles(for: book.id).first
    }

    // MARK: - Importing

    /// Reads a CBZ archive and writes its pages under the source's folder.
    func importArchive(data: Data, name: String) throws -> Manga {
        let archive = try ZipArchive(data: data)
        let entries = archive.entries.filter { entry in
            guard !entry.name.hasSuffix("/"), !entry.name.hasPrefix("__MACOSX/") else { return false }
            let last = (entry.name as NSString).lastPathComponent
            guard !last.hasPrefix(".") else { return false }
            return Self.isImage((entry.name as NSString).pathExtension)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        guard !entries.isEmpty else { throw ZipError.corrupted("no images") }

        let id = UUID().uuidString
        let folder = folder(for: id)
        let pages = pagesFolder(for: id)
        try FileManager.default.createDirectory(at: pages, withIntermediateDirectories: true)
        do {
            for (index, entry) in entries.enumerated() {
                let ext = (entry.name as NSString).pathExtension.lowercased()
                let file = pages.appendingPathComponent(
                    String(format: "%05d.%@", index, ext.isEmpty ? "jpg" : ext)
                )
                try archive.data(for: entry).write(to: file, options: .atomic)
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }

        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let book = Book(
            id: id,
            title: title.isEmpty ? "Local manga" : title,
            pages: entries.count,
            added: Date()
        )
        updateBooks { $0.insert(book, at: 0) }
        return manga(from: book)
    }

    func remove(_ manga: Manga) {
        guard let book = book(for: manga) else { return }
        updateBooks { $0.removeAll { $0.id == book.id } }
        try? FileManager.default.removeItem(at: folder(for: book.id))
    }

    /// Whether a library title still has its archive in the source's folder.
    func contains(url: String) -> Bool {
        books.contains { $0.id == url }
    }

    // MARK: - Files

    private func folder(for id: String) -> URL {
        root.appendingPathComponent(id, isDirectory: true)
    }

    private func pagesFolder(for id: String) -> URL {
        root.appendingPathComponent(id, isDirectory: true).appendingPathComponent("Pages", isDirectory: true)
    }

    private func pageFiles(for id: String) -> [URL] {
        let directory = root
            .appendingPathComponent(id, isDirectory: true)
            .appendingPathComponent("Pages", isDirectory: true)
        let items = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return items
            .filter { Self.isImage($0.pathExtension) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    private func book(for manga: Manga) -> Book? {
        let id = manga.url
        return books.first { $0.id == id }
    }

    private func manga(from book: Book) -> Manga {
        Manga(
            sourceID: id,
            url: book.id,
            title: book.title,
            author: book.author,
            artist: "",
            summary: book.summary,
            genres: [],
            status: .unknown,
            coverSeed: Manga.stableSeed(book.title)
        )
    }

    private static func isImage(_ ext: String) -> Bool {
        ["jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "heif", "tif", "tiff"].contains(ext.lowercased())
    }
}
