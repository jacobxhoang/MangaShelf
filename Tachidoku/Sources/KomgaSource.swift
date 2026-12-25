//
//  KomgaSource.swift
//  Tachidoku
//
//  A Komga library as a source: its series are titles, its books chapters, its pages images.
//

import Foundation

struct ServerAccount: Codable, Hashable, Identifiable, Sendable {
    enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case komga

        var id: String { rawValue }

        var title: String {
            switch self {
            case .komga: return "Komga"
            }
        }

        var symbol: String {
            switch self {
            case .komga: return "books.vertical"
            }
        }
    }

    var id = UUID()
    var kind: Kind = .komga
    var name: String = "Komga"
    var url: String = ""
    var username: String = ""
    var password: String = ""
}

struct ServerError: LocalizedError {
    let message: String

    var errorDescription: String? { message }
}

final class KomgaSource: MangaSource, @unchecked Sendable {
    let account: ServerAccount

    init(account: ServerAccount) {
        self.account = account
    }

    var id: String { "komga:\(account.id.uuidString)" }
    var name: String { account.name.isEmpty ? account.kind.title : account.name }
    var summary: String { account.url }
    var symbol: String { account.kind.symbol }
    var language: String { "all" }
    var kind: SourceKind { .manga }
    var supportsLatest: Bool { false }

    private var base: URL? {
        var text = account.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.hasSuffix("/") { text += "/" }
        return URL(string: text)
    }

    private var authorization: String {
        "Basic " + Data("\(account.username):\(account.password)".utf8).base64EncodedString()
    }

    private var headers: [String: String] {
        ["Authorization": authorization]
    }

    // MARK: - Requests

    private func request(_ path: String, query: [URLQueryItem] = []) async throws -> Any {
        guard let base else { throw ServerError(message: "The server address is not a URL.") }
        guard let target = URL(string: path, relativeTo: base),
              var components = URLComponents(url: target, resolvingAgainstBaseURL: false)
        else {
            throw ServerError(message: "The server address is not a URL.")
        }
        if !query.isEmpty { components.queryItems = query }
        guard let url = components.url else {
            throw ServerError(message: "The server address is not a URL.")
        }

        var request = URLRequest(url: url)
        request.setValue(authorization, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw ServerError(message: "The server answered nothing.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw ServerError(
                message: http.statusCode == 401
                    ? "Komga refused the sign-in."
                    : "Komga answered HTTP \(http.statusCode)."
            )
        }
        return try JSONSerialization.jsonObject(with: data)
    }

    // MARK: - MangaSource

    func popular() async throws -> [Manga] {
        try await series(search: nil)
    }

    func latest() async throws -> [Manga] {
        try await series(search: nil)
    }

    func search(_ query: String) async throws -> [Manga] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return try await series(search: trimmed.isEmpty ? nil : trimmed)
    }

    func details(for manga: Manga) async throws -> Manga {
        guard let dict = try? await request("api/v1/series/\(manga.url)") as? [String: Any],
              let fresh = self.manga(from: dict)
        else { return manga }
        return manga.merging(fresh)
    }

    func chapters(for manga: Manga) async throws -> [Chapter] {
        let json = try await request(
            "api/v1/series/\(manga.url)/books",
            query: [
                URLQueryItem(name: "page", value: "0"),
                URLQueryItem(name: "size", value: "1000"),
            ]
        )
        let content = (json as? [String: Any])?["content"] as? [[String: Any]] ?? []
        var rows: [(chapter: Chapter, number: Double)] = []
        for (index, book) in content.enumerated() {
            guard let bookID = book["id"] as? String, !bookID.isEmpty else { continue }
            let metadata = book["metadata"] as? [String: Any] ?? [:]
            let title = (metadata["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let name = title.isEmpty
                ? ((book["name"] as? String) ?? "Chapter \(index + 1)")
                : title
            let number = (metadata["numberSort"] as? NSNumber)?.doubleValue
                ?? Double((metadata["number"] as? String) ?? "")
                ?? Double(index + 1)
            let chapter = Chapter(
                mangaID: manga.id,
                url: bookID,
                name: name,
                number: number,
                dateUpload: Date(timeIntervalSince1970: 0)
            )
            rows.append((chapter, number))
        }
        return rows.sorted { $0.number < $1.number }.map(\.chapter)
    }

    func pages(for chapter: Chapter, in manga: Manga) async throws -> [PageRef] {
        let json = try await request("api/v1/books/\(chapter.url)/pages")
        let pages: [[String: Any]]
        if let list = json as? [[String: Any]] {
            pages = list
        } else if let list = json as? [Any] {
            pages = list.compactMap { $0 as? [String: Any] }
        } else {
            pages = []
        }
        guard let base else { return [] }
        return pages.enumerated().compactMap { index, page in
            let number = (page["number"] as? NSNumber)?.intValue ?? index
            guard let url = URL(
                string: "api/v1/books/\(chapter.url)/pages/\(number)",
                relativeTo: base
            )?.absoluteURL else { return nil }
            return PageRef(
                id: "\(chapter.id)|\(index)",
                index: index,
                kind: .remoteAuth(url, headers)
            )
        }
    }

    func coverHeaders(for url: URL) -> [String: String] {
        headers
    }

    // MARK: - Reading the JSON

    private func series(search: String?) async throws -> [Manga] {
        var query = [
            URLQueryItem(name: "page", value: "0"),
            URLQueryItem(name: "size", value: "50"),
        ]
        if let search {
            query.append(URLQueryItem(name: "search", value: search))
        }
        let json = try await request("api/v1/series", query: query)
        let content = (json as? [String: Any])?["content"] as? [[String: Any]] ?? []
        return content.compactMap { manga(from: $0) }
    }

    private func manga(from dict: [String: Any]) -> Manga? {
        guard let seriesID = dict["id"] as? String, !seriesID.isEmpty else { return nil }
        let metadata = dict["metadata"] as? [String: Any] ?? [:]
        let metadataTitle = (metadata["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = (dict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = !metadataTitle.isEmpty ? metadataTitle : (!name.isEmpty ? name : "Untitled")
        let summary = (metadata["summary"] as? String) ?? ""
        let genres = Self.strings(metadata["genres"]) ?? Self.strings(dict["genres"]) ?? []
        let status = Manga.Status.from((metadata["status"] as? String) ?? (dict["status"] as? String))
        let thumbnail = base.flatMap {
            URL(string: "api/v1/series/\(seriesID)/thumbnail", relativeTo: $0)?.absoluteURL
        }
        return Manga(
            sourceID: id,
            url: seriesID,
            title: title,
            author: "",
            artist: "",
            summary: summary,
            genres: genres,
            status: status,
            coverSeed: Manga.stableSeed(title),
            thumbnailURL: thumbnail
        )
    }

    private static func strings(_ value: Any?) -> [String]? {
        guard let value else { return nil }
        if let list = value as? [String] { return list }
        guard let list = value as? [Any] else { return nil }
        let names = list.compactMap { item -> String? in
            if let text = item as? String { return text }
            if let dict = item as? [String: Any] { return dict["name"] as? String }
            return nil
        }
        return names.isEmpty ? nil : names
    }
}
