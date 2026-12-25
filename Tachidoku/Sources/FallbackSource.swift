//
//  FallbackSource.swift
//  Yomu
//
//  A source with a second way to work: the app's own interpreter first, and
//  when it cannot get a listing, a chapter list or pages out of an extension,
//  the Yomu host running the same extension on its embedded JVM.
//

import Foundation

final class FallbackSource: MangaSource {
    let primary: any MangaSource
    let fallback: any MangaSource

    init(primary: any MangaSource, fallback: any MangaSource) {
        self.primary = primary
        self.fallback = fallback
    }

    var id: String { primary.id }
    var name: String { primary.name.isEmpty ? fallback.name : primary.name }
    var summary: String { primary.summary.isEmpty ? fallback.summary : primary.summary }
    var symbol: String { primary.symbol }
    var language: String { primary.language.isEmpty ? fallback.language : primary.language }
    var packageName: String { primary.packageName.isEmpty ? fallback.packageName : primary.packageName }
    var kind: SourceKind { primary.kind }
    var supportsLatest: Bool { primary.supportsLatest || fallback.supportsLatest }

    func popular() async throws -> [Manga] {
        try await popular(page: 1).mangas
    }

    func popular(page: Int) async throws -> SourceListing {
        let listing = try await firstPage(
            { try await primary.popular(page: page) },
            { try await fallback.popular(page: page) }
        )
        return SourceListing(mangas: normalized(listing.mangas), hasNextPage: listing.hasNextPage)
    }

    /// The interpreter has no latest list of its own, so the host's extension answers it when
    /// the extension has one; without one, the source's popular list stands in.
    func latest() async throws -> [Manga] {
        try await latest(page: 1).mangas
    }

    func latest(page: Int) async throws -> SourceListing {
        let listing: SourceListing
        if primary.supportsLatest {
            listing = try await firstPage(
                { try await primary.latest(page: page) },
                { try await fallback.latest(page: page) }
            )
        } else if fallback.supportsLatest {
            listing = try await fallback.latest(page: page)
        } else {
            listing = try await primary.latest(page: page)
        }
        return SourceListing(mangas: normalized(listing.mangas), hasNextPage: listing.hasNextPage)
    }

    func search(_ query: String) async throws -> [Manga] {
        try await search(query, filters: [], page: 1).mangas
    }

    func search(_ query: String, filters: [SourceFilter]) async throws -> [Manga] {
        try await search(query, filters: filters, page: 1).mangas
    }

    func search(_ query: String, filters: [SourceFilter], page: Int) async throws -> SourceListing {
        let listing = try await firstPage(
            { try await primary.search(query, filters: filters, page: page) },
            { try await fallback.search(query, filters: filters, page: page) }
        )
        return SourceListing(mangas: normalized(listing.mangas), hasNextPage: listing.hasNextPage)
    }

    func filters() async throws -> [SourceFilter] {
        try await first(
            { try await primary.filters() },
            { try await fallback.filters() }
        )
    }

    func details(for manga: Manga) async throws -> Manga {
        let fresh: Manga
        do {
            fresh = try await primary.details(for: manga)
        } catch {
            return try await hostDetails(for: manga)
        }
        // The interpreter returned without adding anything: the host may still read the
        // title's page when the listing left the details out.
        if fresh == manga, lacksDetails(manga) {
            return try await hostDetails(for: manga)
        }
        return adopting(fresh, sourceID: manga.sourceID)
    }

    private func hostDetails(for manga: Manga) async throws -> Manga {
        let host = try await fallback.details(for: manga)
        return adopting(host, sourceID: manga.sourceID)
    }

    func chapters(for manga: Manga) async throws -> [Chapter] {
        try await first(
            { try await primary.chapters(for: manga) },
            { try await fallback.chapters(for: manga) }
        )
    }

    func pages(for chapter: Chapter, in manga: Manga) async throws -> [PageRef] {
        try await first(
            { try await primary.pages(for: chapter, in: manga) },
            { try await fallback.pages(for: chapter, in: manga) }
        )
    }

    func seasons(for manga: Manga) async throws -> [Manga] {
        let list = try await first(
            { try await primary.seasons(for: manga) },
            { try await fallback.seasons(for: manga) }
        )
        return list.map { adopting($0, sourceID: manga.sourceID) }
    }

    func hosters(for episode: Chapter, in manga: Manga) async throws -> [VideoHoster] {
        var primaryList: [VideoHoster] = []
        var primaryError: Error?
        do {
            primaryList = try await primary.hosters(for: episode, in: manga)
        } catch {
            primaryError = error
        }
        if !primaryList.isEmpty {
            let needsHost = primaryList.contains { hoster in
                hoster.videos.isEmpty || hoster.videos.contains { video in
                    video.url.contains("localhost:1")
                }
            }
            if !needsHost { return primaryList }
            if let hostList = try? await fallback.hosters(for: episode, in: manga), !hostList.isEmpty {
                return hostList
            }
            return primaryList
        }
        if let hostList = try? await fallback.hosters(for: episode, in: manga), !hostList.isEmpty {
            return hostList
        }
        if let primaryError { throw primaryError }
        return primaryList
    }

    func resolve(hoster: VideoHoster, in manga: Manga) async throws -> VideoHoster {
        if hoster.lazyKey == nil {
            do {
                let resolved = try await primary.resolve(hoster: hoster, in: manga)
                if resolved != hoster { return resolved }
            } catch {
                // The host works it out below.
            }
        }
        return try await fallback.resolve(hoster: hoster, in: manga)
    }

    /// The interpreter has no combined update: its details and chapter list are asked one
    /// after another, and whichever half it cannot answer comes from the host's combined call.
    func titleUpdate(for manga: Manga) async throws -> TitleUpdateResult {
        var result = TitleUpdateResult()
        do {
            result = try await primary.titleUpdate(for: manga)
        } catch {
            result.detailsError = error.localizedDescription
            result.itemsError = error.localizedDescription
        }
        result.details = result.details.map { adopting($0, sourceID: manga.sourceID) }
        result.seasons = result.seasons?.map { adopting($0, sourceID: manga.sourceID) }

        let missingDetails = result.details == nil
            || (result.details == manga && lacksDetails(manga))
        let wantsSeasons = (result.details ?? manga).hasSeasons == true
        let missingList: Bool
        if wantsSeasons {
            missingList = result.seasons == nil || result.seasons?.isEmpty == true
        } else {
            missingList = result.items == nil || result.items?.isEmpty == true
        }
        guard missingDetails || missingList else { return result }

        do {
            var fresh = try await fallback.titleUpdate(for: manga)
            fresh.details = fresh.details.map { adopting($0, sourceID: manga.sourceID) }
            fresh.seasons = fresh.seasons?.map { adopting($0, sourceID: manga.sourceID) }

            if missingDetails {
                if let details = fresh.details {
                    result.details = details
                    result.detailsError = nil
                } else if result.detailsError == nil {
                    result.detailsError = fresh.detailsError
                }
            }
            if missingList {
                if (result.details ?? manga).hasSeasons == true {
                    if let seasons = fresh.seasons {
                        result.seasons = seasons
                        result.seasonsError = nil
                    } else if result.seasonsError == nil {
                        result.seasonsError = fresh.seasonsError
                    }
                } else if let items = fresh.items {
                    result.items = items
                    result.itemsError = nil
                } else if result.itemsError == nil {
                    result.itemsError = fresh.itemsError
                }
            }
        } catch {
            let message = error.localizedDescription
            if missingDetails, result.detailsError == nil { result.detailsError = message }
            if missingList {
                if wantsSeasons {
                    if result.seasonsError == nil { result.seasonsError = message }
                } else if result.itemsError == nil {
                    result.itemsError = message
                }
            }
        }
        return result
    }

    /// The extension's preference screen: the interpreter builds it first when it can, and the
    /// host's copy answers when the extension built none.
    func preferences() async throws -> [SourcePreference] {
        do {
            let rows = try await primary.preferences()
            if !rows.isEmpty { return rows }
        } catch {
            // The host's copy below may still build the screen.
        }
        return try await fallback.preferences()
    }

    func setPreference(_ key: String, value: String) async throws -> [SourcePreference] {
        if let rows = try? await primary.preferences(), !rows.isEmpty {
            return try await primary.setPreference(key, value: value)
        }
        return try await fallback.setPreference(key, value: value)
    }

    func coverURL(for manga: Manga) -> URL? {
        primary.coverURL(for: manga) ?? fallback.coverURL(for: manga)
    }

    func coverHeaders(for url: URL) -> [String: String] {
        let headers = primary.coverHeaders(for: url)
        return headers.isEmpty ? fallback.coverHeaders(for: url) : headers
    }

    func webURL(for manga: Manga) -> URL? {
        fallback.webURL(for: manga) ?? primary.webURL(for: manga)
    }

    /// Runs the first way; if it throws or finds nothing, the second. When
    /// both fail the first one's error is the one reported: it says what the
    /// extension expected and did not find.
    private func first<T>(
        _ primaryWork: () async throws -> [T],
        _ fallbackWork: () async throws -> [T]
    ) async throws -> [T] {
        var primaryError: Error?
        do {
            let found = try await primaryWork()
            if !found.isEmpty { return found }
        } catch {
            primaryError = error
        }

        do {
            return try await fallbackWork()
        } catch {
            throw primaryError ?? error
        }
    }

    /// The same for a page of a listing: a page the first way could not fetch, or that found
    /// nothing, comes from the second.
    private func firstPage(
        _ primaryWork: () async throws -> SourceListing,
        _ fallbackWork: () async throws -> SourceListing
    ) async throws -> SourceListing {
        var primaryError: Error?
        do {
            let found = try await primaryWork()
            if !found.mangas.isEmpty { return found }
        } catch {
            primaryError = error
        }

        do {
            return try await fallbackWork()
        } catch {
            throw primaryError ?? error
        }
    }

    /// A title the host answered under its own source id, moved to this source's id so the
    /// app looks this source up for it; a title opened under an older id keeps that id.
    private func adopting(_ manga: Manga, sourceID: String) -> Manga {
        guard manga.sourceID != sourceID else { return manga }
        return Manga(
            sourceID: sourceID,
            url: manga.url,
            title: manga.title,
            author: manga.author,
            artist: manga.artist,
            summary: manga.summary,
            genres: manga.genres,
            status: manga.status,
            coverSeed: manga.coverSeed,
            thumbnailURL: manga.thumbnailURL,
            memo: manga.memo,
            subSourceID: manga.subSourceID,
            hasSeasons: manga.hasSeasons,
            seasonNumber: manga.seasonNumber
        )
    }

    private func normalized(_ mangas: [Manga]) -> [Manga] {
        mangas.map { adopting($0, sourceID: id) }
    }

    private func lacksDetails(_ manga: Manga) -> Bool {
        manga.summary.isEmpty
            && manga.author.isEmpty
            && manga.artist.isEmpty
            && manga.genres.isEmpty
    }
}
