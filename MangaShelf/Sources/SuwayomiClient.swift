//
//  SuwayomiClient.swift
//  MangaShelf
//
//  A small GraphQL client for a Suwayomi server, the process that actually
//  installs and runs Mihon extension APKs. Field names follow Suwayomi's
//  schema, the same one Mihon generates its own client from.
//

import Foundation

struct SuwayomiError: LocalizedError {
    let message: String

    var errorDescription: String? { message }
}

final class SuwayomiClient {
    let baseURL: URL
    private let session: URLSession

    init(baseURL: URL) {
        self.baseURL = baseURL

        let configuration = URLSessionConfiguration.default
        configuration.timeoutIntervalForRequest = 30
        configuration.waitsForConnectivity = false
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: configuration)
    }

    private var endpoint: URL {
        baseURL.appendingPathComponent("api").appendingPathComponent("graphql")
    }

    func run<T: Decodable>(
        _ query: String,
        variables: [String: Any] = [:],
        returning type: T.Type = T.self
    ) async throws -> T {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        var payload: [String: Any] = ["query": query]
        if !variables.isEmpty {
            payload["variables"] = variables
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SuwayomiError(
                message: "Could not reach \(baseURL.absoluteString). Check that Suwayomi is running and that the address is right."
            )
        }

        guard let http = response as? HTTPURLResponse else {
            throw SuwayomiError(message: "The server sent an unexpected response.")
        }

        switch http.statusCode {
        case 200..<300:
            break
        case 401, 403:
            throw SuwayomiError(
                message: "The server wants a login. Set Suwayomi’s auth mode to NONE, or use a server without a password."
            )
        case 404:
            throw SuwayomiError(
                message: "No GraphQL endpoint at \(endpoint.absoluteString). Is this a Suwayomi server?"
            )
        default:
            throw SuwayomiError(message: "The server answered with status \(http.statusCode).")
        }

        let envelope: Envelope<T>
        do {
            envelope = try JSONDecoder().decode(Envelope<T>.self, from: data)
        } catch {
            throw SuwayomiError(message: "The server’s answer could not be read.")
        }

        if let message = envelope.errors?.first?.message {
            throw SuwayomiError(message: message)
        }

        guard let value = envelope.data else {
            throw SuwayomiError(message: "The server returned no data.")
        }

        return value
    }

    private struct Envelope<T: Decodable>: Decodable {
        let data: T?
        let errors: [GraphQLError]?
    }

    private struct GraphQLError: Decodable {
        let message: String
    }
}

// MARK: - Response shapes

struct Nodes<T: Decodable>: Decodable {
    let nodes: [T]
}

struct SourcesData: Decodable {
    struct Source: Decodable {
        let id: String
        let name: String
        let lang: String
        let supportsLatest: Bool?
    }

    let sources: Nodes<Source>
}

struct MangaDTO: Decodable {
    let id: Int
    let title: String
    let author: String?
    let artist: String?
    let description: String?
    let genre: [String]?
    let status: String?
    let thumbnailUrl: String?
    let url: String?
    let sourceId: String?
}

struct ChapterDTO: Decodable {
    let id: Int
    let name: String
    let chapterNumber: Double
    let uploadDate: String
    let pageCount: Int?
    let isRead: Bool?
    let lastPageRead: Int?
    let sourceOrder: Int?
}

struct SourceMangaData: Decodable {
    struct Payload: Decodable {
        let hasNextPage: Bool
        let mangas: [MangaDTO]
    }

    let fetchSourceManga: Payload
}

struct MangaAndChaptersData: Decodable {
    struct Payload: Decodable {
        let manga: MangaDTO
        let chapters: [ChapterDTO]
    }

    let fetchMangaAndChapters: Payload
}

/// A title's own page: the same call with chapters left out.
struct MangaDetailsData: Decodable {
    struct Payload: Decodable {
        let manga: MangaDTO
    }

    let fetchMangaAndChapters: Payload
}

struct ChapterPagesData: Decodable {
    struct Payload: Decodable {
        let pages: [String]
    }

    let fetchChapterPages: Payload
}

struct AboutServerData: Decodable {
    struct Payload: Decodable {
        let name: String
        let version: String
    }

    let aboutServer: Payload
}
