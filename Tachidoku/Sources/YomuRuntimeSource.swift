//
//  YomuRuntimeSource.swift
//  Yomu
//
//  A source run by the Yomu host: the extension's own Kotlin code on the JVM
//  embedded in the app (ExtensionRuntime/), the way Mihon runs it on Android.
//  Every call is one of the host's methods, JSON in and JSON out (HostApi).
//

import Foundation

// MARK: - The host's answers

// The JSON the host sends back (ExtensionHost's Dto.kt and ExtensionRegistry.kt).
// Keep these in step with those files: new fields are optional, existing ones stay.

nonisolated enum YomuKind: String, Codable, Sendable {
    case manga = "MANGA"
    case anime = "ANIME"
}

/// One source an installed extension provides (SourceDto).
nonisolated struct YomuSourceInfo: Codable, Sendable, Hashable, Identifiable {
    let id: String
    let name: String
    let lang: String
    let kind: YomuKind
    let packageName: String
    let supportsLatest: Bool
    let baseUrl: String?
    /// Headers for loading covers (Referer, user agent).
    let headers: [String: String]?
    /// Its chapters are text.
    let novel: Bool?
}

/// An extension the host installed (ExtensionRegistry's InstalledExtension).
nonisolated struct YomuInstalled: Codable, Sendable, Hashable, Identifiable {
    var id: String { packageName }

    let packageName: String
    let name: String
    let kind: YomuKind
    let versionName: String
    let versionCode: Int64
    let libVersion: Double
    let sourceClassNames: [String]
    let repoBaseUrl: String?
    let nsfw: Bool
}

/// The answer of a host background warm-up call (WarmDto).
nonisolated struct YomuWarm: Codable, Sendable {
    let ok: Bool
}

/// A title as listed in browse and search (EntryDto).
nonisolated struct YomuEntry: Codable, Sendable, Hashable {
    let url: String
    let title: String
    let thumbnailUrl: String?
    let author: String?
    let artist: String?
    let description: String?
    let genres: [String]
    let status: Int
    let initialized: Bool
    /// Data the extension keeps with the title; passed back unchanged.
    let memo: String?
    /// The anime has seasons, each an entry of its own with episodes (extension-lib 16).
    let hasSeasons: Bool?
    /// Which season this entry is, when the source says.
    let seasonNumber: Double?
}

nonisolated struct YomuEntriesPage: Codable, Sendable {
    let entries: [YomuEntry]
    let hasNextPage: Bool

    /// One entry that can't be read is left out instead of failing the whole page.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var list = try container.nestedUnkeyedContainer(forKey: .entries)
        var entries: [YomuEntry] = []
        while !list.isAtEnd {
            if let entry = try? list.decode(YomuEntry.self) {
                entries.append(entry)
            } else if (try? list.decode(Skipped.self)) == nil {
                break
            }
        }
        self.entries = entries
        hasNextPage = try container.decodeIfPresent(Bool.self, forKey: .hasNextPage) ?? false
    }

    /// Reads any one value, to step past an entry that didn't decode.
    private nonisolated struct Skipped: Decodable {
        init(from decoder: any Decoder) throws {}
    }
}

/// One title update (TitleUpdateDto): the details and the chapter or episode/season list, with
/// each half's error kept apart.
nonisolated struct YomuTitleUpdate: Codable, Sendable {
    let details: YomuEntry?
    let detailsError: String?
    let items: [YomuItem]?
    let itemsError: String?
    let seasons: [YomuEntry]?
    let seasonsError: String?
}

/// A chapter (ItemDto).
nonisolated struct YomuItem: Codable, Sendable, Hashable {
    let url: String
    let name: String
    let number: Double
    let dateUpload: Int64
    let scanlator: String?
    let summary: String?
    let previewUrl: String?
    let memo: String?
    /// Whether an anime source marks the episode as filler.
    let filler: Bool?
}

/// A page of a chapter (PageDto). `url` and `imageUrl` are opaque: passed back unchanged.
nonisolated struct YomuPage: Codable, Sendable, Hashable {
    let index: Int
    let url: String
    let imageUrl: String?
    let headers: [String: String]?
}

/// A page image the host downloaded into its cache; the app reads the file directly.
nonisolated struct YomuImage: Codable, Sendable {
    let path: String
    let contentType: String?
    let size: Int64
}

/// Reads a list one item at a time, leaving out one that can't be read instead of failing all.
nonisolated struct YomuList<Item: Decodable>: Decodable {
    let items: [Item]

    init(from decoder: any Decoder) throws {
        var list = try decoder.unkeyedContainer()
        var items: [Item] = []
        while !list.isAtEnd {
            if let item = try? list.decode(Item.self) {
                items.append(item)
            } else if (try? list.decode(Skipped.self)) == nil {
                break
            }
        }
        self.items = items
    }

    private nonisolated struct Skipped: Decodable {
        init(from decoder: any Decoder) throws {}
    }
}

// MARK: - Calling the host

/// Calls one of the host's methods for a source. A site that is busy, or that answers with a
/// browser check, is asked once more: by itself for a busy site, after the check is passed in a
/// web view for a challenge.
nonisolated func yomuSourceCall<Result: Decodable>(
    _ method: String,
    _ params: [String: String],
    priority: Bool = false
) async throws -> Result {
    do {
        return try await ExtensionRuntime.shared.call(method, params, priority: priority)
    } catch let ExtensionRuntime.RuntimeError.host(message, type)
        where ExtensionFailure(message: message, type: type).isTransient {
        let busy = ExtensionFailure(message: message, type: type) == .http(429)
        try await Task.sleep(for: .seconds(busy ? 3 : 1.5))
        return try await ExtensionRuntime.shared.call(method, params, priority: priority)
    } catch let ExtensionRuntime.RuntimeError.cloudflare(url, message) {
        var passed = await CloudflareSolver.shared.solve(url)
        if !passed { passed = await CloudflarePrompt.shared.ask(url) }
        guard passed else { throw ExtensionRuntime.RuntimeError.cloudflare(url: url, message: message) }
        return try await ExtensionRuntime.shared.call(method, params, priority: priority)
    }
}

/// Downloads one page through the extension on the host: its client, headers, cookies and any
/// unscrambling, as Mihon does. With a destination the host writes the image there directly,
/// so a page is written and read once instead of landing in two caches.
enum YomuPageImage {
    nonisolated static func file(
        sourceID: String,
        packageName: String,
        index: Int,
        url: String,
        imageUrl: String?,
        destination: URL? = nil
    ) async throws -> URL {
        var params = ["source": sourceID, "package": packageName, "index": String(index), "url": url]
        if let imageUrl, !imageUrl.isEmpty { params["imageUrl"] = imageUrl }
        if let destination { params["cachePath"] = destination.path }
        let image: YomuImage = try await yomuSourceCall("image", params)
        return URL(fileURLWithPath: image.path)
    }

    nonisolated static func data(
        sourceID: String,
        packageName: String,
        index: Int,
        url: String,
        imageUrl: String?
    ) async throws -> Data {
        let image = try await file(
            sourceID: sourceID,
            packageName: packageName,
            index: index,
            url: url,
            imageUrl: imageUrl
        )
        return try Data(contentsOf: image)
    }
}

// MARK: - The source

/// An installed extension's source, run by the Yomu host.
final class YomuRuntimeSource: MangaSource {
    let id: String
    let name: String
    let summary: String
    let symbol: String

    let info: YomuSourceInfo

    /// What the host calls `source`: its own id for the source.
    var sourceID: String { info.id }
    var packageName: String { info.packageName }
    var language: String { info.lang }
    var kind: SourceKind { info.kind == .anime ? .anime : .manga }
    /// Whether the extension has a latest list worth a switch in Browse.
    var supportsLatest: Bool { info.supportsLatest }

    func coverHeaders(for url: URL) -> [String: String] { info.headers ?? [:] }

    private var isAnime: Bool { info.kind == .anime }

    init(info: YomuSourceInfo) {
        self.info = info
        id = "yomu:\(info.id)"
        name = info.name
        summary = ""
        symbol = info.kind == .anime ? "play.rectangle" : "shippingbox"
    }

    // MARK: - MangaSource

    func popular() async throws -> [Manga] {
        try await popular(page: 1).mangas
    }

    func popular(page: Int) async throws -> SourceListing {
        let result: YomuEntriesPage = try await sourceCall("popular", ["page": String(page)])
        return listing(from: result)
    }

    func latest() async throws -> [Manga] {
        try await latest(page: 1).mangas
    }

    func latest(page: Int) async throws -> SourceListing {
        let result: YomuEntriesPage = try await sourceCall("latest", ["page": String(page)])
        return listing(from: result)
    }

    func search(_ query: String) async throws -> [Manga] {
        try await search(query, filters: [], page: 1).mangas
    }

    /// The filters the extension offers, for the filter sheet above the results.
    func filters() async throws -> [SourceFilter] {
        let list: YomuList<SourceFilter> = try await sourceCall("filters")
        return list.items
    }

    /// A search with the user's chosen filters, sent back the way Mihon sends them: the whole
    /// list in order, only the values changed.
    func search(_ query: String, filters: [SourceFilter]) async throws -> [Manga] {
        try await search(query, filters: filters, page: 1).mangas
    }

    func search(_ query: String, filters: [SourceFilter], page: Int) async throws -> SourceListing {
        var params = ["page": String(page), "query": query]
        if !filters.isEmpty,
           let data = try? JSONEncoder().encode(filters),
           let text = String(data: data, encoding: .utf8) {
            params["filters"] = text
        }
        let result: YomuEntriesPage = try await sourceCall("search", params)
        return listing(from: result)
    }

    /// The title's own page on the site: the author, artist, tags and description a listing
    /// leaves out. The host asks the extension the way Mihon does (`fetchDetails`).
    func details(for manga: Manga) async throws -> Manga {
        var params = ["url": manga.url, "title": manga.title]
        if let memo = manga.memo, !memo.isEmpty { params["memo"] = memo }
        // Anime sources that list seasons need their fetch type to keep it through the details call.
        if isAnime { params["seasons"] = manga.hasSeasons == true ? "true" : "false" }
        let entry: YomuEntry = try await sourceCall("details", params, priority: true)
        guard var fresh = self.manga(from: entry) else { return manga }
        // A season entry holds episodes, even if its source marks every anime as having seasons.
        if manga.seasonNumber != nil { fresh.hasSeasons = nil }
        return manga.merging(fresh)
    }

    func chapters(for manga: Manga) async throws -> [Chapter] {
        var params = ["url": manga.url, "title": manga.title]
        if let memo = manga.memo, !memo.isEmpty { params["memo"] = memo }
        if isAnime { params["seasons"] = manga.hasSeasons == true ? "true" : "false" }
        let items: YomuList<YomuItem> = try await sourceCall(isAnime ? "episodes" : "chapters", params)
        return chapterItems(from: items.items, manga: manga)
    }

    /// A title's details and its chapter, episode or season list in one host call (the combined
    /// update). A source that reads both from one page only asks the site once.
    func titleUpdate(for manga: Manga) async throws -> TitleUpdateResult {
        let wantsSeasons = isAnime && manga.hasSeasons == true
        var params = ["url": manga.url, "title": manga.title]
        if let memo = manga.memo, !memo.isEmpty { params["memo"] = memo }
        if isAnime { params["seasons"] = wantsSeasons ? "true" : "false" }

        let update: YomuTitleUpdate = try await sourceCall("titleUpdate", params, priority: true)
        var result = TitleUpdateResult()
        if let entry = update.details, let fresh = self.manga(from: entry) {
            var merged = manga.merging(fresh)
            // A season entry holds episodes, even if its source marks every anime as having seasons.
            if manga.seasonNumber != nil { merged.hasSeasons = nil }
            result.details = merged
        } else if let message = update.detailsError {
            result.detailsError = ExtensionFailure.describe(message: message, type: nil)
        }

        if wantsSeasons {
            if let message = update.seasonsError {
                result.seasonsError = ExtensionFailure.describe(message: message, type: nil)
            } else if let entries = update.seasons {
                result.seasons = seasonEntries(from: entries, of: manga)
            } else {
                result.seasons = []
            }
        } else if let message = update.itemsError {
            result.itemsError = ExtensionFailure.describe(message: message, type: nil)
        } else if let items = update.items {
            result.items = chapterItems(from: items, manga: manga)
        }
        return result
    }

    private func chapterItems(from items: [YomuItem], manga: Manga) -> [Chapter] {
        items.compactMap { item in
            guard !item.url.isEmpty else { return nil }
            let name = item.name.isEmpty ? (isAnime ? "Episode" : "Chapter") : item.name
            // The host works the number out from the name the way Mihon and Aniyomi do; a title
            // it still couldn't number is tried again here.
            let number = ChapterNumberParser.parse(title: manga.title, name: name, number: item.number)
            return Chapter(
                mangaID: manga.id,
                url: item.url,
                name: name,
                number: number,
                dateUpload: item.dateUpload > 0
                    ? Date(timeIntervalSince1970: TimeInterval(item.dateUpload) / 1000)
                    : Date(),
                scanlator: item.scanlator?.isEmpty == false ? item.scanlator : nil,
                memo: item.memo?.isEmpty == false ? item.memo : nil,
                summary: item.summary?.isEmpty == false ? item.summary : nil,
                previewURL: item.previewUrl.flatMap { $0.isEmpty ? nil : URL(string: $0) },
                filler: item.filler == true ? true : nil
            )
        }
    }

    /// The seasons an Aniyomi extension lists instead of episodes (extension-lib 16).
    func seasons(for manga: Manga) async throws -> [Manga] {
        var params = ["url": manga.url, "title": manga.title]
        if let memo = manga.memo, !memo.isEmpty { params["memo"] = memo }
        let list: YomuList<YomuEntry> = try await sourceCall("seasons", params, priority: true)
        return seasonEntries(from: list.items, of: manga)
    }

    private func seasonEntries(from entries: [YomuEntry], of manga: Manga) -> [Manga] {
        entries.compactMap { entry in
            guard var season = self.manga(from: entry) else { return nil }
            // A season holds episodes, not another list of seasons.
            season.hasSeasons = nil
            return season
        }
    }

    /// The servers and streams an anime episode can be watched from.
    func hosters(for episode: Chapter, in manga: Manga) async throws -> [VideoHoster] {
        var params = [
            "url": episode.url,
            "name": episode.name,
            "number": String(episode.number),
            "dateUpload": String(Int64(episode.dateUpload.timeIntervalSince1970 * 1000)),
            "filler": episode.filler == true ? "true" : "false",
        ]
        if let scanlator = episode.scanlator, !scanlator.isEmpty { params["scanlator"] = scanlator }
        if let summary = episode.summary, !summary.isEmpty { params["summary"] = summary }
        if let preview = episode.previewURL?.absoluteString, !preview.isEmpty { params["previewUrl"] = preview }
        if let memo = episode.memo, !memo.isEmpty { params["memo"] = memo }

        let list: YomuList<VideoHoster> = try await sourceCall("videos", params, priority: true)
        return list.items
    }

    /// Asks a lazy server for its streams once the user picks it.
    func resolve(hoster: VideoHoster, in manga: Manga) async throws -> VideoHoster {
        guard let lazyKey = hoster.lazyKey, !lazyKey.isEmpty else { return hoster }
        return try await sourceCall("hoster", ["hoster": lazyKey])
    }

    /// The extension's preference screen (Mihon's ConfigurableSource, Aniyomi's ConfigurableAnimeSource).
    func preferences() async throws -> [SourcePreference] {
        let list: YomuList<SourcePreference> = try await sourceCall("preferences")
        return list.items
    }

    func setPreference(_ key: String, value: String) async throws -> [SourcePreference] {
        let list: YomuList<SourcePreference> = try await sourceCall("setPreference", ["key": key, "value": value])
        return list.items
    }

    func pages(for chapter: Chapter, in manga: Manga) async throws -> [PageRef] {
        // The whole chapter goes along, as Mihon hands it to the extension: sources pick a
        // scanlation group's pages by its scanlator, and keep data in its memo.
        var params = [
            "url": chapter.url,
            "name": chapter.name,
            "number": String(chapter.number),
            "dateUpload": String(Int64(chapter.dateUpload.timeIntervalSince1970 * 1000)),
        ]
        if let scanlator = chapter.scanlator, !scanlator.isEmpty { params["scanlator"] = scanlator }
        if let memo = chapter.memo, !memo.isEmpty { params["memo"] = memo }

        let list: YomuList<YomuPage> = try await sourceCall("pages", params, priority: true)
        return list.items.map { page in
            PageRef(
                id: "\(chapter.id)|\(page.index)",
                index: page.index,
                kind: .hosted(
                    sourceID: info.id,
                    packageName: info.packageName,
                    index: page.index,
                    url: page.url,
                    imageUrl: page.imageUrl
                )
            )
        }
    }

    // MARK: - Asking the host

    /// The title's page on the site, built from the extension's base URL the way the extension
    /// builds its own requests.
    func webURL(for manga: Manga) -> URL? {
        guard let base = info.baseUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !base.isEmpty else {
            return nil
        }
        if let direct = URL(string: manga.url), direct.scheme != nil { return direct }

        var trimmedBase = base
        while trimmedBase.hasSuffix("/") { trimmedBase.removeLast() }
        let path = manga.url.hasPrefix("/") ? manga.url : "/" + manga.url
        return URL(string: trimmedBase + path)
    }

    private func sourceCall<Result: Decodable>(
        _ method: String,
        _ params: [String: String] = [:],
        priority: Bool = false
    ) async throws -> Result {
        var body = params
        body["source"] = info.id
        body["package"] = info.packageName
        return try await yomuSourceCall(method, body, priority: priority)
    }

    private func mangas(from page: YomuEntriesPage) -> [Manga] {
        page.entries.compactMap(manga(from:))
    }

    private func listing(from page: YomuEntriesPage) -> SourceListing {
        let items = mangas(from: page)
        return SourceListing(mangas: items, hasNextPage: page.hasNextPage && !items.isEmpty)
    }

    /// One entry of a listing or a details call, as the app's title.
    private func manga(from entry: YomuEntry) -> Manga? {
        guard !entry.url.isEmpty else { return nil }

        let status: Manga.Status
        switch entry.status {
        case 1: status = .ongoing
        case 2: status = .completed
        case 6: status = .hiatus
        default: status = .unknown
        }

        var manga = Manga(
            sourceID: id,
            url: entry.url,
            title: entry.title.isEmpty ? entry.url : entry.title,
            author: Manga.plainNames(entry.author ?? ""),
            artist: Manga.plainNames(entry.artist ?? ""),
            summary: entry.description ?? "",
            genres: Manga.tags(entry.genres),
            status: status,
            coverSeed: abs(entry.url.hashValue % 1000)
        )
        if let thumbnail = entry.thumbnailUrl, !thumbnail.isEmpty, let link = URL(string: thumbnail) {
            manga.thumbnailURL = link
        }
        // Passed back with the next calls: extension-lib 1.6 sources keep data in it.
        if let memo = entry.memo, !memo.isEmpty { manga.memo = memo }
        if entry.hasSeasons == true { manga.hasSeasons = true }
        if let season = entry.seasonNumber { manga.seasonNumber = season }
        return manga
    }
}
