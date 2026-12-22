//
//  SuwayomiSource.swift
//  Yomu
//
//  Runs real Mihon extensions — through a Suwayomi server, which installs the
//  extension APKs and serves their pages. The app is the client.
//

import Foundation

final class SuwayomiSource: MangaSource {
    let id = "suwayomi"
    let name = "Mihon extensions"
    let summary = "Every Mihon extension installed on your Suwayomi server."
    let symbol = "server.rack"

    /// Set from the app's settings; empty means "not configured yet".
    var serverAddress: String = ""

    // MARK: - Configuration

    var isConfigured: Bool { baseURL != nil }

    var baseURL: URL? {
        let raw = serverAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }

        var text = raw
        if !text.contains("://") {
            text = "http://" + text
        }
        while text.hasSuffix("/") {
            text.removeLast()
        }
        return URL(string: text)
    }

    private let clientLock = NSLock()
    private var cachedClient: (address: String, client: SuwayomiClient)?

    /// One client per server address, kept so its connections and cookies carry from one call
    /// to the next instead of a fresh session per request.
    private var client: SuwayomiClient? {
        guard let base = baseURL else { return nil }
        let address = base.absoluteString

        clientLock.lock()
        defer { clientLock.unlock() }

        if let cachedClient, cachedClient.address == address {
            return cachedClient.client
        }

        let fresh = SuwayomiClient(baseURL: base)
        cachedClient = (address, fresh)
        return fresh
    }

    private func configuredClient() throws -> SuwayomiClient {
        guard let client else {
            throw SuwayomiError(
                message: "Add your Suwayomi server address under More → Mihon extensions, then try again."
            )
        }
        return client
    }

    /// Asks the server who it is, for the Test connection button.
    func about() async throws -> String {
        let data = try await configuredClient().run(
            "query About { aboutServer { name version } }",
            returning: AboutServerData.self
        )
        return "\(data.aboutServer.name) \(data.aboutServer.version)"
    }

    // MARK: - MangaSource

    func popular() async throws -> [Manga] { [] }

    func search(_ query: String) async throws -> [Manga] { [] }

    /// The sources of every Mihon extension the server has installed.
    func subSources() async throws -> [SubSource] {
        let data = try await configuredClient().run(
            "query Sources { sources { nodes { id name lang supportsLatest } } }",
            returning: SourcesData.self
        )

        return data.sources.nodes
            .map {
                SubSource(
                    id: $0.id,
                    name: $0.name,
                    language: $0.lang,
                    supportsLatest: $0.supportsLatest ?? false
                )
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func popular(in subSource: String) async throws -> [Manga] {
        try await browse(subSource: subSource, type: "POPULAR")
    }

    func latest(in subSource: String) async throws -> [Manga] {
        try await browse(subSource: subSource, type: "LATEST")
    }

    func search(_ query: String, in subSource: String) async throws -> [Manga] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return try await browse(subSource: subSource, type: trimmed.isEmpty ? "POPULAR" : "SEARCH", query: trimmed)
    }

    /// The title's own page on the server: author, artist, tags and description.
    func details(for manga: Manga) async throws -> Manga {
        guard let mangaID = Int(manga.url) else {
            throw SuwayomiError(message: "This entry is missing its server id.")
        }

        let query = """
        mutation Details($id: Int!) {
          fetchMangaAndChapters(input: {id: $id, fetchManga: true, fetchChapters: false}) {
            manga { id title author artist description genre status thumbnailUrl url sourceId }
          }
        }
        """

        let data = try await configuredClient().run(
            query,
            variables: ["id": mangaID],
            returning: MangaDetailsData.self
        )

        return manga.merging(self.manga(from: data.fetchMangaAndChapters.manga))
    }

    func chapters(for manga: Manga) async throws -> [Chapter] {
        guard let mangaID = Int(manga.url) else {
            throw SuwayomiError(message: "This entry is missing its server id.")
        }

        let query = """
        mutation Details($id: Int!) {
          fetchMangaAndChapters(input: {id: $id, fetchManga: true, fetchChapters: true}) {
            manga { id title }
            chapters { id name chapterNumber uploadDate pageCount isRead lastPageRead sourceOrder }
          }
        }
        """

        let data = try await configuredClient().run(
            query,
            variables: ["id": mangaID],
            returning: MangaAndChaptersData.self
        )

        return data.fetchMangaAndChapters.chapters.map { dto in
            // A server that left every chapter at -1 gets its numbers read from their names.
            let number = ChapterNumberParser.parse(
                title: manga.title,
                name: dto.name,
                number: dto.chapterNumber
            )
            return Chapter(
                mangaID: manga.id,
                url: String(dto.id),
                name: dto.name,
                number: number,
                dateUpload: Self.date(fromMillis: dto.uploadDate)
            )
        }
    }

    func pages(for chapter: Chapter, in manga: Manga) async throws -> [PageRef] {
        guard let chapterID = Int(chapter.url) else {
            throw SuwayomiError(message: "This chapter is missing its server id.")
        }

        let query = """
        mutation Pages($chapterId: Int!) {
          fetchChapterPages(input: {chapterId: $chapterId}) { pages }
        }
        """

        let data = try await configuredClient().run(
            query,
            variables: ["chapterId": chapterID],
            returning: ChapterPagesData.self
        )

        let urls = data.fetchChapterPages.pages.compactMap(resolve)
        guard !urls.isEmpty else {
            throw SuwayomiError(message: "The extension returned no pages for this chapter.")
        }

        return urls.enumerated().map { index, url in
            PageRef(id: "\(chapter.id)#\(index)", index: index, kind: .remote(url))
        }
    }

    // MARK: - Browsing an extension

    private func browse(subSource: String, type: String, query: String? = nil) async throws -> [Manga] {
        let gql = """
        mutation Browse($source: LongString!, $page: Int!, $query: String) {
          fetchSourceManga(input: {source: $source, type: \(type), page: $page, query: $query}) {
            hasNextPage
            mangas { id title author artist description genre status thumbnailUrl url sourceId }
          }
        }
        """

        var variables: [String: Any] = ["source": subSource, "page": 1]
        if let query {
            variables["query"] = query
        }

        let data = try await configuredClient().run(
            gql,
            variables: variables,
            returning: SourceMangaData.self
        )

        return data.fetchSourceManga.mangas.map { manga(from: $0, subSource: subSource) }
    }

    // MARK: - Mapping

    private func manga(from dto: MangaDTO, subSource: String? = nil) -> Manga {
        var manga = Manga(
            sourceID: id,
            url: String(dto.id),
            title: dto.title,
            author: Manga.plainNames(dto.author ?? ""),
            artist: Manga.plainNames(dto.artist ?? ""),
            summary: dto.description ?? "",
            genres: dto.genre ?? [],
            status: Manga.Status.from(dto.status),
            coverSeed: DemoSource.stableSeed(String(dto.id)),
            thumbnailURL: dto.thumbnailUrl.flatMap(resolve)
        )
        // Which extension on the server this came from: its tags search there.
        manga.subSourceID = dto.sourceId ?? subSource
        return manga
    }

    private static func date(fromMillis raw: String) -> Date {
        Date(timeIntervalSince1970: (Double(raw) ?? 0) / 1000)
    }

    /// Suwayomi answers with absolute URLs, but relative ones are resolved too.
    private func resolve(_ path: String) -> URL? {
        guard let base = baseURL else { return nil }

        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let absolute = URL(string: trimmed), absolute.scheme != nil {
            return absolute
        }

        return URL(string: trimmed, relativeTo: base)?.absoluteURL
    }
}
