//
//  MangaSource.swift
//  Yomu
//
//  The one seam a real source (a server, a scraper, a local folder) plugs into.
//

import Foundation

protocol MangaSource {
    var id: String { get }
    var name: String { get }
    var summary: String { get }
    var symbol: String { get }
    /// The source's language code, when it has one ("en", "ja", "all").
    var language: String { get }
    /// The extension package a source belongs to, when it comes from one.
    var packageName: String { get }

    func popular() async throws -> [Manga]
    /// The source's newest titles, the second half of Browse in Mihon; its popular list when
    /// it has none to offer.
    func latest() async throws -> [Manga]
    /// Whether the source has a latest list of its own, so Browse can offer the switch.
    var supportsLatest: Bool { get }
    func search(_ query: String) async throws -> [Manga]
    /// A search narrowed by the source's own filters, in the order `filters()` returned them.
    func search(_ query: String, filters: [SourceFilter]) async throws -> [Manga]
    /// The filters the source offers (Mihon's Filter list); empty when it has none.
    func filters() async throws -> [SourceFilter]
    /// A title's full record: author, artist, tags, description, status, cover. Lists carry
    /// little more than a title and a thumbnail, so the title page asks for the rest here.
    func details(for manga: Manga) async throws -> Manga
    func chapters(for manga: Manga) async throws -> [Chapter]
    func pages(for chapter: Chapter, in manga: Manga) async throws -> [PageRef]

    /// A cover that already exists on disk, if the source has one.
    func coverURL(for manga: Manga) -> URL?

    /// A source that holds other sources — a Suwayomi server and its extensions.
    func subSources() async throws -> [SubSource]
    func popular(in subSource: String) async throws -> [Manga]
    /// The newest titles of one of a server's extensions, when it has a latest list.
    func latest(in subSource: String) async throws -> [Manga]
    func search(_ query: String, in subSource: String) async throws -> [Manga]
}

extension MangaSource {
    var language: String { "" }
    var packageName: String { "" }
    func coverURL(for manga: Manga) -> URL? { nil }
    /// A source with no latest list of its own shows its popular one.
    func latest() async throws -> [Manga] { try await popular() }
    var supportsLatest: Bool { false }
    /// A source that has nothing more to say about a title keeps the copy it was given.
    func details(for manga: Manga) async throws -> Manga { manga }
    /// A source without filters searches the way it always does.
    func search(_ query: String, filters: [SourceFilter]) async throws -> [Manga] {
        try await search(query)
    }
    func filters() async throws -> [SourceFilter] { [] }
    /// Where a title lives on the site, when the app can tell: used for Share and for opening
    /// it in a browser.
    func webURL(for manga: Manga) -> URL? { nil }
    func subSources() async throws -> [SubSource] { [] }
    func popular(in subSource: String) async throws -> [Manga] { [] }
    func latest(in subSource: String) async throws -> [Manga] { try await popular(in: subSource) }
    func search(_ query: String, in subSource: String) async throws -> [Manga] { [] }
}

/// One extension inside a source that holds several (a Mihon extension on Suwayomi).
struct SubSource: Identifiable, Hashable {
    let id: String
    let name: String
    let language: String
    /// Whether the extension has a latest list of its own.
    var supportsLatest: Bool = false
}

/// A source as the UI needs to see it, without dragging an existential through every list.
struct SourceSummary: Identifiable, Hashable {
    let id: String
    let name: String
    let summary: String
    let symbol: String
    let language: String
    let packageName: String
    let itemCount: Int

    init(source: MangaSource, itemCount: Int, language: String? = nil) {
        self.id = source.id
        self.name = source.name
        self.summary = source.summary
        self.symbol = source.symbol
        let override = language?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.language = override.isEmpty ? source.language : override
        self.packageName = source.packageName
        self.itemCount = itemCount
    }
}
