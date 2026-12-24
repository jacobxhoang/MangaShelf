//
//  MangaSource.swift
//  Yomu
//
//  The one seam a real source (a server, a scraper, a local folder) plugs into.
//

import Foundation

/// Whether a source serves manga chapters or anime episodes.
enum SourceKind: String, Codable, Hashable, Sendable {
    case manga
    case anime
}

protocol MangaSource {
    var id: String { get }
    var name: String { get }
    var summary: String { get }
    var symbol: String { get }
    /// The source's language code, when it has one ("en", "ja", "all").
    var language: String { get }
    /// The extension package a source belongs to, when it comes from one.
    var packageName: String { get }
    /// Manga chapters with pages, or anime episodes with streams.
    var kind: SourceKind { get }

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
    /// An anime title whose seasons each hold their own episodes (Aniyomi extension-lib 16).
    func seasons(for manga: Manga) async throws -> [Manga]
    /// The servers and streams an anime episode can be watched from.
    func hosters(for episode: Chapter, in manga: Manga) async throws -> [VideoHoster]
    /// Asks a lazy server for its streams once the user picks it.
    func resolve(hoster: VideoHoster, in manga: Manga) async throws -> VideoHoster
    /// A title's details and its chapter, episode or season list, asked together when the source
    /// can answer them in one go (extension-lib's combined update).
    func titleUpdate(for manga: Manga) async throws -> TitleUpdateResult
    /// The source's own settings (an extension's preference screen); empty when it has none.
    func preferences() async throws -> [SourcePreference]
    /// Saves one setting and answers with the source's settings as they are now.
    func setPreference(_ key: String, value: String) async throws -> [SourcePreference]

    /// A cover that already exists on disk, if the source has one.
    func coverURL(for manga: Manga) -> URL?
    /// Headers a cover request needs (Referer, user agent), for sources whose sites check them.
    func coverHeaders(for url: URL) -> [String: String]

    /// A source that holds other sources.
    func subSources() async throws -> [SubSource]
    func popular(in subSource: String) async throws -> [Manga]
    /// The newest titles of one of a server's extensions, when it has a latest list.
    func latest(in subSource: String) async throws -> [Manga]
    func search(_ query: String, in subSource: String) async throws -> [Manga]
}

extension MangaSource {
    var language: String { "" }
    var packageName: String { "" }
    var kind: SourceKind { .manga }
    func seasons(for manga: Manga) async throws -> [Manga] { [] }
    func hosters(for episode: Chapter, in manga: Manga) async throws -> [VideoHoster] { [] }
    func resolve(hoster: VideoHoster, in manga: Manga) async throws -> VideoHoster { hoster }
    /// Sources that don't have a combined call get the same two answers separately.
    func titleUpdate(for manga: Manga) async throws -> TitleUpdateResult {
        var result = TitleUpdateResult()
        do {
            result.details = try await details(for: manga)
        } catch {
            result.detailsError = error.localizedDescription
        }
        if (result.details ?? manga).hasSeasons == true {
            do {
                result.seasons = try await seasons(for: manga)
            } catch {
                result.seasonsError = error.localizedDescription
            }
        } else {
            do {
                result.items = try await chapters(for: manga)
            } catch {
                result.itemsError = error.localizedDescription
            }
        }
        return result
    }
    func preferences() async throws -> [SourcePreference] { [] }
    func setPreference(_ key: String, value: String) async throws -> [SourcePreference] { try await preferences() }
    func coverURL(for manga: Manga) -> URL? { nil }
    func coverHeaders(for url: URL) -> [String: String] { [:] }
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

/// What one title update answered: the details and the chapter, episode or season list it uses.
/// Each part keeps its own error, so one side failing still leaves the other on screen.
struct TitleUpdateResult {
    var details: Manga?
    var detailsError: String?
    var items: [Chapter]?
    var itemsError: String?
    var seasons: [Manga]?
    var seasonsError: String?
}

/// One extension inside a source that holds several.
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
    let kind: SourceKind

    init(source: MangaSource, itemCount: Int, language: String? = nil) {
        self.id = source.id
        self.name = source.name
        self.summary = source.summary
        self.symbol = source.symbol
        let override = language?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.language = override.isEmpty ? source.language : override
        self.packageName = source.packageName
        self.itemCount = itemCount
        self.kind = source.kind
    }
}
