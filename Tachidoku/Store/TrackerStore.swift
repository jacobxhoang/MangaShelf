//
//  TrackerStore.swift
//  Yomu
//
//  MyAnimeList and AniList: signing in, linking a title, and sending progress as it is read.
//

import AuthenticationServices
import Foundation
import Observation
import Security
import UIKit

enum TrackerService: String, Codable, CaseIterable, Identifiable {
    case myAnimeList
    case aniList

    var id: String { rawValue }

    var title: String {
        switch self {
        case .myAnimeList: return "MyAnimeList"
        case .aniList: return "AniList"
        }
    }

    var symbol: String {
        switch self {
        case .myAnimeList: return "list.bullet.rectangle"
        case .aniList: return "chart.bar"
        }
    }

    /// The app's callback address, entered as the redirect URL in the service's app settings.
    var redirectURI: String {
        switch self {
        case .myAnimeList: return "yomu://oauth/mal"
        case .aniList: return "yomu://oauth/anilist"
        }
    }

    var clientIDKey: String {
        switch self {
        case .myAnimeList: return "MAL_CLIENT_ID"
        case .aniList: return "ANILIST_CLIENT_ID"
        }
    }

    var clientSecretKey: String {
        switch self {
        case .myAnimeList: return "MAL_CLIENT_SECRET"
        case .aniList: return "ANILIST_CLIENT_SECRET"
        }
    }
}

/// Whether an entry is a manga (chapters, read) or an anime (episodes, watched).
enum TrackerMedia: String, Codable, Hashable, Sendable {
    case manga
    case anime

    var unit: String { self == .anime ? "episodes" : "chapters" }

    /// What the service calls an entry in progress.
    var activeStatus: String { self == .anime ? "watching" : "reading" }
}

/// A title linked to an entry on a tracking service, with what the service holds for it.
struct TrackerLink: Codable, Hashable {
    let service: TrackerService
    let entryID: Int
    var entryTitle: String
    var score: Double?
    var progress: Int?
    var total: Int?
    var status: String?
    var updatedAt: Date?
    /// Manga when unset: links made before anime tracking existed are manga links.
    var media: TrackerMedia? = nil

    var resolvedMedia: TrackerMedia { media ?? .manga }
}

extension TrackerLink {
    /// The chapter progress a chapter number stands for, or nil when the source gave none.
    static func chapterProgress(_ number: Double) -> Int? {
        guard number.isFinite, number >= 0 else { return nil }
        return Int(number.rounded(.down))
    }

    var progressText: String {
        let done = progress ?? 0
        let unit = resolvedMedia.unit
        if let total, total > 0 {
            return "\(done) / \(total) \(unit)"
        }
        return done == 0 ? "Not started" : "\(done) \(unit)"
    }

    var scoreText: String? {
        guard let score, score > 0 else { return nil }
        let value = score.formatted(.number.precision(.fractionLength(0...1)))
        switch service {
        case .myAnimeList: return "Score \(value) / 10"
        case .aniList: return "Score \(value) / 100"
        }
    }

    var statusText: String? {
        guard let status, !status.isEmpty else { return nil }
        let anime = resolvedMedia == .anime
        switch status.lowercased() {
        case "reading", "current": return anime ? "Watching" : "Reading"
        case "completed": return "Completed"
        case "on_hold", "paused": return "On hold"
        case "dropped": return "Dropped"
        case "plan_to_read", "planning": return anime ? "Plan to watch" : "Plan to read"
        case "repeating": return anime ? "Rewatching" : "Repeating"
        default: return status.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    var summary: String {
        [progressText, scoreText].compactMap { $0 }.joined(separator: " · ")
    }
}

/// One title a search of a tracking service found.
struct TrackerSearchResult: Identifiable, Hashable {
    let id: Int
    let title: String
    let subtitle: String?
}

enum TrackerError: LocalizedError {
    case notConfigured(TrackerService, key: String)
    case notSignedIn(TrackerService)
    case cancelled
    case message(String)

    var errorDescription: String? {
        switch self {
        case .notConfigured(let service, let key):
            return "\(service.title) is not set up yet. Enter \(key) in the app and try again."
        case .notSignedIn(let service):
            return "Sign in to \(service.title) to continue."
        case .cancelled:
            return "Sign in was cancelled."
        case .message(let text):
            return text
        }
    }
}

private struct TrackerAccount: Codable {
    var accessToken: String
    var refreshToken: String?
    var expiresAt: Date?
}

private struct TrackerTokenResponse: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Double?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
    }
}

private struct MALListStatus: Decodable {
    let status: String?
    let score: Int?
    let numChaptersRead: Int?
    let numEpisodesWatched: Int?
}

private struct MALMangaDetail: Decodable {
    let id: Int
    let title: String
    let numChapters: Int?
    let numEpisodes: Int?
    let myListStatus: MALListStatus?
}

private struct MALSearchResponse: Decodable {
    struct Item: Decodable {
        let node: Node
    }
    struct Node: Decodable {
        let id: Int
        let title: String
        let numChapters: Int?
        let numEpisodes: Int?
        let startDate: String?
    }
    let data: [Item]
}

private struct AniListEnvelope<Payload: Decodable>: Decodable {
    let data: Payload?
    let errors: [AniListError]?
}

private struct AniListError: Decodable {
    let message: String
}

private struct AniListSearchPayload: Decodable {
    struct Page: Decodable {
        let media: [AniListMedia]?
    }
    let page: Page?
    enum CodingKeys: String, CodingKey { case page = "Page" }
}

private struct AniListMediaPayload: Decodable {
    let media: AniListMedia?
    enum CodingKeys: String, CodingKey { case media = "Media" }
}

private struct AniListEntryPayload: Decodable {
    let entry: AniListEntry?
    enum CodingKeys: String, CodingKey { case entry = "SaveMediaListEntry" }
}

private struct AniListMedia: Decodable {
    struct Title: Decodable {
        let userPreferred: String?
    }
    struct FuzzyDate: Decodable {
        let year: Int?
    }
    let id: Int
    let title: Title?
    let chapters: Int?
    let episodes: Int?
    let startDate: FuzzyDate?
    let mediaListEntry: AniListEntry?
}

private struct AniListEntry: Decodable {
    let status: String?
    let score: Double?
    let progress: Int?
}

@Observable
@MainActor
final class TrackerStore {
    /// The services with a saved sign-in.
    private(set) var signedIn: Set<TrackerService> = []

    private var accounts: [TrackerService: TrackerAccount] = [:]
    private var webSession: ASWebAuthenticationSession?
    private let presenter = TrackerAuthPresenter()

    init() {
        for service in TrackerService.allCases {
            guard let account = Self.readAccount(for: service) else { continue }
            accounts[service] = account
            signedIn.insert(service)
        }
    }

    func isSignedIn(_ service: TrackerService) -> Bool {
        accounts[service] != nil
    }

    // MARK: - Sign in

    func signIn(to service: TrackerService) async throws {
        let clientID = try clientID(for: service)
        let secret = ApiKeyManager.shared.get(key: service.clientSecretKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let authorizeURL: URL
        var verifier: String?
        var state: String?

        switch service {
        case .myAnimeList:
            let codeVerifier = Self.randomString(length: 64)
            let codeState = Self.randomString(length: 32)
            verifier = codeVerifier
            state = codeState
            var components = URLComponents(string: "https://myanimelist.net/v1/oauth2/authorize")!
            components.queryItems = [
                URLQueryItem(name: "response_type", value: "code"),
                URLQueryItem(name: "client_id", value: clientID),
                URLQueryItem(name: "state", value: codeState),
                URLQueryItem(name: "redirect_uri", value: service.redirectURI),
                URLQueryItem(name: "code_challenge", value: codeVerifier),
                URLQueryItem(name: "code_challenge_method", value: "plain"),
            ]
            guard let url = components.url else {
                throw TrackerError.message("The sign-in address could not be made.")
            }
            authorizeURL = url

        case .aniList:
            guard let secret, !secret.isEmpty else {
                throw TrackerError.notConfigured(service, key: service.clientSecretKey)
            }
            var components = URLComponents(string: "https://anilist.co/api/v2/oauth/authorize")!
            components.queryItems = [
                URLQueryItem(name: "client_id", value: clientID),
                URLQueryItem(name: "redirect_uri", value: service.redirectURI),
                URLQueryItem(name: "response_type", value: "code"),
            ]
            guard let url = components.url else {
                throw TrackerError.message("The sign-in address could not be made.")
            }
            authorizeURL = url
        }

        let callback = try await authenticate(url: authorizeURL, callbackScheme: "yomu")
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func item(_ name: String) -> String? {
            items.first(where: { $0.name == name })?.value
        }

        if let error = item("error") {
            throw TrackerError.message(item("error_description") ?? error)
        }
        if let state, item("state") != state {
            throw TrackerError.message("The sign-in response did not match the request.")
        }
        guard let code = item("code"), !code.isEmpty else {
            throw TrackerError.message("The service did not send a sign-in code.")
        }

        let account: TrackerAccount
        switch service {
        case .myAnimeList:
            account = try await exchangeMALCode(
                code,
                verifier: verifier ?? "",
                clientID: clientID,
                secret: secret
            )
        case .aniList:
            account = try await exchangeAniListCode(code, clientID: clientID, secret: secret ?? "")
        }

        save(account, for: service)
    }

    func signOut(of service: TrackerService) {
        deleteAccount(for: service)
    }

    private func authenticate(url: URL, callbackScheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: callbackScheme
            ) { [weak self] callback, error in
                Task { @MainActor in
                    self?.webSession = nil
                    if let callback {
                        continuation.resume(returning: callback)
                    } else if let error = error as? ASWebAuthenticationSessionError,
                              error.code == .canceledLogin {
                        continuation.resume(throwing: TrackerError.cancelled)
                    } else {
                        continuation.resume(
                            throwing: error ?? TrackerError.message("Sign in failed.")
                        )
                    }
                }
            }
            session.presentationContextProvider = presenter
            session.prefersEphemeralWebBrowserSession = false
            webSession = session
            if !session.start() {
                webSession = nil
                continuation.resume(throwing: TrackerError.message("The sign-in page could not be opened."))
            }
        }
    }

    private func exchangeMALCode(
        _ code: String,
        verifier: String,
        clientID: String,
        secret: String?
    ) async throws -> TrackerAccount {
        var fields: [(String, String)] = [
            ("grant_type", "authorization_code"),
            ("code", code),
            ("redirect_uri", TrackerService.myAnimeList.redirectURI),
            ("code_verifier", verifier),
            ("client_id", clientID),
        ]
        if let secret, !secret.isEmpty {
            fields.append(("client_secret", secret))
        }
        let request = try Self.formRequest(
            url: URL(string: "https://myanimelist.net/v1/oauth2/token")!,
            fields: fields
        )
        let token = try await Self.tokenResponse(for: request, service: .myAnimeList)
        return TrackerAccount(
            accessToken: token.accessToken,
            refreshToken: token.refreshToken,
            expiresAt: token.expiresIn.map { Date().addingTimeInterval($0) }
        )
    }

    private func exchangeAniListCode(
        _ code: String,
        clientID: String,
        secret: String
    ) async throws -> TrackerAccount {
        let request = try Self.jsonRequest(
            url: URL(string: "https://anilist.co/api/v2/oauth/token")!,
            body: [
                "grant_type": "authorization_code",
                "client_id": clientID,
                "client_secret": secret,
                "redirect_uri": TrackerService.aniList.redirectURI,
                "code": code,
            ],
            token: nil
        )
        let token = try await Self.tokenResponse(for: request, service: .aniList)
        return TrackerAccount(
            accessToken: token.accessToken,
            refreshToken: token.refreshToken,
            expiresAt: token.expiresIn.map { Date().addingTimeInterval($0) }
        )
    }

    private func clientID(for service: TrackerService) throws -> String {
        guard let id = ApiKeyManager.shared.get(key: service.clientIDKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty
        else {
            throw TrackerError.notConfigured(service, key: service.clientIDKey)
        }
        return id
    }

    // MARK: - Tokens

    private func validToken(for service: TrackerService, forceRefresh: Bool = false) async throws -> String {
        guard let account = accounts[service] else {
            throw TrackerError.notSignedIn(service)
        }
        switch service {
        case .myAnimeList:
            let expiresSoon = account.expiresAt.map { $0.timeIntervalSinceNow < 300 } ?? false
            if forceRefresh || expiresSoon {
                guard let refresh = account.refreshToken, !refresh.isEmpty else {
                    if forceRefresh {
                        deleteAccount(for: service)
                        throw TrackerError.notSignedIn(service)
                    }
                    return account.accessToken
                }
                do {
                    return try await refreshMAL(refreshToken: refresh)
                } catch {
                    deleteAccount(for: service)
                    throw TrackerError.notSignedIn(service)
                }
            }
            return account.accessToken
        case .aniList:
            if forceRefresh {
                deleteAccount(for: service)
                throw TrackerError.notSignedIn(service)
            }
            return account.accessToken
        }
    }

    private func refreshMAL(refreshToken: String) async throws -> String {
        let clientID = try clientID(for: .myAnimeList)
        let secret = ApiKeyManager.shared.get(key: TrackerService.myAnimeList.clientSecretKey)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var fields: [(String, String)] = [
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", clientID),
        ]
        if let secret, !secret.isEmpty {
            fields.append(("client_secret", secret))
        }
        let request = try Self.formRequest(
            url: URL(string: "https://myanimelist.net/v1/oauth2/token")!,
            fields: fields
        )
        let token = try await Self.tokenResponse(for: request, service: .myAnimeList)
        let account = TrackerAccount(
            accessToken: token.accessToken,
            refreshToken: token.refreshToken ?? refreshToken,
            expiresAt: token.expiresIn.map { Date().addingTimeInterval($0) }
        )
        save(account, for: .myAnimeList)
        return account.accessToken
    }

    // MARK: - Linked entries

    func fetchLink(entryID: Int, on service: TrackerService, media: TrackerMedia = .manga) async throws -> TrackerLink {
        switch service {
        case .myAnimeList:
            let kind = media == .anime ? "anime" : "manga"
            var components = URLComponents(string: "https://api.myanimelist.net/v2/\(kind)/\(entryID)")!
            components.queryItems = [
                URLQueryItem(name: "fields", value: "id,title,num_chapters,num_episodes,my_list_status"),
            ]
            guard let url = components.url else {
                throw TrackerError.message("The title's address could not be made.")
            }
            let data = try await authorizedData(service: .myAnimeList) { token in
                var request = URLRequest(url: url)
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                return request
            }
            return try Self.read({ try Self.parseMALMangaDetail(data, media: media) }, service: .myAnimeList)

        case .aniList:
            let type = media == .anime ? "ANIME" : "MANGA"
            let query = """
            query ($id: Int) {
              Media(id: $id, type: \(type)) {
                id
                title { userPreferred }
                chapters
                episodes
                mediaListEntry { status score progress }
              }
            }
            """
            let data = try await authorizedData(service: .aniList) { token in
                try Self.jsonRequest(
                    url: URL(string: "https://graphql.anilist.co")!,
                    body: ["query": query, "variables": ["id": entryID]],
                    token: token
                )
            }
            return try Self.read({ try Self.parseAniListMedia(data, media: media) }, service: .aniList)
        }
    }

    func refresh(_ link: TrackerLink) async throws -> TrackerLink {
        try await fetchLink(entryID: link.entryID, on: link.service, media: link.resolvedMedia)
    }

    func search(_ query: String, on service: TrackerService, media: TrackerMedia = .manga) async throws -> [TrackerSearchResult] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }

        switch service {
        case .myAnimeList:
            let kind = media == .anime ? "anime" : "manga"
            var components = URLComponents(string: "https://api.myanimelist.net/v2/\(kind)")!
            components.queryItems = [
                URLQueryItem(name: "q", value: text),
                URLQueryItem(name: "limit", value: "10"),
                URLQueryItem(name: "fields", value: "id,title,num_chapters,num_episodes,start_date"),
            ]
            guard let url = components.url else { return [] }
            let data = try await authorizedData(service: .myAnimeList) { token in
                var request = URLRequest(url: url)
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                return request
            }
            return try Self.read({ try Self.parseMALSearch(data, media: media) }, service: .myAnimeList)

        case .aniList:
            let type = media == .anime ? "ANIME" : "MANGA"
            let query = """
            query ($search: String) {
              Page(perPage: 10) {
                media(search: $search, type: \(type)) {
                  id
                  title { userPreferred }
                  chapters
                  episodes
                  startDate { year }
                }
              }
            }
            """
            let data = try await authorizedData(service: .aniList) { token in
                try Self.jsonRequest(
                    url: URL(string: "https://graphql.anilist.co")!,
                    body: ["query": query, "variables": ["search": text]],
                    token: token
                )
            }
            return try Self.read({ try Self.parseAniListSearch(data, media: media) }, service: .aniList)
        }
    }

    /// Sends a chapter or episode count to the service, keeping the entry's status in step.
    func sendProgress(_ progress: Int, link: TrackerLink) async throws -> TrackerLink {
        let target = max(progress, link.progress ?? 0)
        let media = link.resolvedMedia

        switch link.service {
        case .myAnimeList:
            let status = Self.isComplete(target: target, total: link.total, status: link.status, completeValue: "completed")
                ? "completed"
                : media.activeStatus
            let progressField = media == .anime ? "num_episodes_watched" : "num_chapters_read"
            let body = [
                ("status", status),
                (progressField, String(target)),
            ]
            .map { "\(Self.percentEncoded($0.0))=\(Self.percentEncoded($0.1))" }
            .joined(separator: "&")
            .data(using: .utf8)
            let kind = media == .anime ? "anime" : "manga"
            let url = URL(string: "https://api.myanimelist.net/v2/\(kind)/\(link.entryID)/my_list_status")!
            let data = try await authorizedData(service: .myAnimeList) { token in
                var request = URLRequest(url: url)
                request.httpMethod = "PUT"
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                request.httpBody = body
                return request
            }
            return try Self.read({ try Self.parseMALStatus(data, updating: link) }, service: .myAnimeList)

        case .aniList:
            let status = Self.isComplete(target: target, total: link.total, status: link.status, completeValue: "completed")
                ? "COMPLETED"
                : "CURRENT"
            let query = """
            mutation ($mediaId: Int, $progress: Int, $status: MediaListStatus) {
              SaveMediaListEntry(mediaId: $mediaId, progress: $progress, status: $status) {
                id
                status
                score
                progress
              }
            }
            """
            let data = try await authorizedData(service: .aniList) { token in
                try Self.jsonRequest(
                    url: URL(string: "https://graphql.anilist.co")!,
                    body: [
                        "query": query,
                        "variables": [
                            "mediaId": link.entryID,
                            "progress": target,
                            "status": status,
                        ],
                    ],
                    token: token
                )
            }
            return try Self.read({ try Self.parseAniListEntry(data, updating: link) }, service: .aniList)
        }
    }

    // MARK: - Requests

    private func authorizedData(
        service: TrackerService,
        makeRequest: @escaping (String) throws -> URLRequest
    ) async throws -> Data {
        var token = try await validToken(for: service)
        var (data, response) = try await URLSession.shared.data(for: makeRequest(token))

        if let http = response as? HTTPURLResponse, http.statusCode == 401 {
            token = try await validToken(for: service, forceRefresh: true)
            (data, response) = try await URLSession.shared.data(for: makeRequest(token))
        }

        guard let http = response as? HTTPURLResponse else {
            throw TrackerError.message("\(service.title) did not answer.")
        }
        guard (200..<300).contains(http.statusCode) else {
            throw TrackerError.message(
                Self.serviceMessage(from: data) ?? "\(service.title) answered \(http.statusCode)."
            )
        }
        return data
    }

    private static func tokenResponse(for request: URLRequest, service: TrackerService) async throws -> TrackerTokenResponse {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw TrackerError.message(
                serviceMessage(from: data) ?? "\(service.title) did not accept the sign in."
            )
        }
        do {
            return try JSONDecoder().decode(TrackerTokenResponse.self, from: data)
        } catch {
            throw TrackerError.message("\(service.title) sent a sign-in answer Tachidoku could not read.")
        }
    }

    private nonisolated static func formRequest(url: URL, fields: [(String, String)]) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = fields
            .map { "\(percentEncoded($0.0))=\(percentEncoded($0.1))" }
            .joined(separator: "&")
            .data(using: .utf8)
        return request
    }

    private nonisolated static func jsonRequest(url: URL, body: [String: Any], token: String?) throws -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    private nonisolated static func percentEncoded(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private nonisolated static func serviceMessage(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let errors = object["errors"] as? [[String: Any]],
           let message = errors.first?["message"] as? String {
            return message
        }
        if let message = object["message"] as? String { return message }
        if let error = object["error_description"] as? String { return error }
        if let error = object["error"] as? String { return error }
        return nil
    }

    private nonisolated static func read<T>(_ work: () throws -> T, service: TrackerService) throws -> T {
        do {
            return try work()
        } catch let error as TrackerError {
            throw error
        } catch {
            throw TrackerError.message("\(service.title) sent an answer Tachidoku could not read.")
        }
    }

    private nonisolated static func isComplete(
        target: Int,
        total: Int?,
        status: String?,
        completeValue: String
    ) -> Bool {
        if let total, total > 0, target >= total { return true }
        return status?.caseInsensitiveCompare(completeValue) == .orderedSame
    }

    private nonisolated static func randomString(length: Int) -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in alphabet.randomElement(using: &generator)! })
    }

    // MARK: - Answers

    nonisolated static func parseMALSearch(_ data: Data, media: TrackerMedia = .manga) throws -> [TrackerSearchResult] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let response = try decoder.decode(MALSearchResponse.self, from: data)
        return response.data.map { item in
            let node = item.node
            let year = node.startDate?.split(separator: "-").first.map(String.init)
            var pieces: [String] = []
            if let year { pieces.append(year) }
            let total = media == .anime ? node.numEpisodes : node.numChapters
            if let total, total > 0 {
                pieces.append("\(total) \(media.unit)")
            }
            return TrackerSearchResult(
                id: node.id,
                title: node.title,
                subtitle: pieces.isEmpty ? nil : pieces.joined(separator: " · ")
            )
        }
    }

    nonisolated static func parseMALMangaDetail(_ data: Data, media: TrackerMedia = .manga) throws -> TrackerLink {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let detail = try decoder.decode(MALMangaDetail.self, from: data)
        let list = detail.myListStatus
        var score: Double?
        if let value = list?.score, value > 0 {
            score = Double(value)
        }
        let rawTotal = media == .anime ? detail.numEpisodes : detail.numChapters
        let total: Int? = (rawTotal ?? 0) > 0 ? rawTotal : nil
        let progress = media == .anime ? list?.numEpisodesWatched : list?.numChaptersRead
        return TrackerLink(
            service: .myAnimeList,
            entryID: detail.id,
            entryTitle: detail.title,
            score: score,
            progress: progress,
            total: total,
            status: list?.status,
            updatedAt: Date(),
            media: media
        )
    }

    nonisolated static func parseMALStatus(_ data: Data, updating link: TrackerLink) throws -> TrackerLink {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let status = try decoder.decode(MALListStatus.self, from: data)
        var updated = link
        if let value = status.status {
            updated.status = value
        }
        if let score = status.score {
            updated.score = score > 0 ? Double(score) : nil
        }
        let progress = link.resolvedMedia == .anime ? status.numEpisodesWatched : status.numChaptersRead
        if let progress {
            updated.progress = progress
        }
        updated.updatedAt = Date()
        return updated
    }

    private nonisolated static func decodeAniList<Payload: Decodable>(
        _ type: Payload.Type,
        from data: Data
    ) throws -> Payload {
        let envelope = try JSONDecoder().decode(AniListEnvelope<Payload>.self, from: data)
        if let error = envelope.errors?.first {
            throw TrackerError.message(error.message)
        }
        guard let payload = envelope.data else {
            throw TrackerError.message("AniList sent an answer Tachidoku could not read.")
        }
        return payload
    }

    nonisolated static func parseAniListSearch(_ data: Data, media: TrackerMedia = .manga) throws -> [TrackerSearchResult] {
        let payload = try decodeAniList(AniListSearchPayload.self, from: data)
        return (payload.page?.media ?? []).map { item in
            var pieces: [String] = []
            if let year = item.startDate?.year {
                pieces.append(String(year))
            }
            let total = media == .anime ? item.episodes : item.chapters
            if let total, total > 0 {
                pieces.append("\(total) \(media.unit)")
            }
            return TrackerSearchResult(
                id: item.id,
                title: item.title?.userPreferred ?? "Untitled",
                subtitle: pieces.isEmpty ? nil : pieces.joined(separator: " · ")
            )
        }
    }

    nonisolated static func parseAniListMedia(_ data: Data, media: TrackerMedia = .manga) throws -> TrackerLink {
        let payload = try decodeAniList(AniListMediaPayload.self, from: data)
        guard let item = payload.media else {
            throw TrackerError.message("AniList does not have that title.")
        }
        let entry = item.mediaListEntry
        let score = entry?.score.flatMap { $0 > 0 ? $0 : nil }
        let rawTotal = media == .anime ? item.episodes : item.chapters
        let total: Int? = (rawTotal ?? 0) > 0 ? rawTotal : nil
        return TrackerLink(
            service: .aniList,
            entryID: item.id,
            entryTitle: item.title?.userPreferred ?? "Untitled",
            score: score,
            progress: entry?.progress,
            total: total,
            status: entry?.status,
            updatedAt: Date(),
            media: media
        )
    }

    nonisolated static func parseAniListEntry(_ data: Data, updating link: TrackerLink) throws -> TrackerLink {
        let payload = try decodeAniList(AniListEntryPayload.self, from: data)
        guard let entry = payload.entry else {
            throw TrackerError.message("AniList did not save the update.")
        }
        var updated = link
        if let status = entry.status {
            updated.status = status
        }
        if let score = entry.score {
            updated.score = score > 0 ? score : nil
        }
        if let progress = entry.progress {
            updated.progress = progress
        }
        updated.updatedAt = Date()
        return updated
    }

    // MARK: - Keychain

    private static let keychainService = Bundle.main.bundleIdentifier ?? "com.projectname.apiKeys"

    private static func accountName(for service: TrackerService) -> String {
        "TRACKER_TOKEN_\(service.rawValue)"
    }

    private static func readAccount(for service: TrackerService) -> TrackerAccount? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: accountName(for: service),
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data
        else { return nil }
        return try? JSONDecoder().decode(TrackerAccount.self, from: data)
    }

    private func save(_ account: TrackerAccount, for service: TrackerService) {
        accounts[service] = account
        signedIn.insert(service)
        let data = try? JSONEncoder().encode(account)
        Self.writeTokenData(data, account: Self.accountName(for: service))
    }

    private func deleteAccount(for service: TrackerService) {
        accounts[service] = nil
        signedIn.remove(service)
        Self.writeTokenData(nil, account: Self.accountName(for: service))
    }

    private static func writeTokenData(_ data: Data?, account: String) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard let data else { return }
        var add = base
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// Presents the sign-in sheet over the app's key window.
private final class TrackerAuthPresenter: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            return scenes.flatMap(\.windows).first(where: \.isKeyWindow)
                ?? scenes.flatMap(\.windows).first
                ?? UIWindow(frame: .zero)
        }
    }
}
