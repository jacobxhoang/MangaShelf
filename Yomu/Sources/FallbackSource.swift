//
//  FallbackSource.swift
//  Yomu
//
//  A source with a second way to work: the app's own interpreter first, and
//  when it cannot get a listing, a chapter list or pages out of an extension,
//  the Nobu host running the same extension on its embedded JVM.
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
    var name: String { primary.name }
    var summary: String { primary.summary }
    var symbol: String { primary.symbol }
    var language: String { primary.language }
    var packageName: String { primary.packageName }
    var kind: SourceKind { primary.kind }

    func popular() async throws -> [Manga] {
        try await first(
            { try await primary.popular() },
            { try await fallback.popular() }
        )
    }

    func search(_ query: String) async throws -> [Manga] {
        try await first(
            { try await primary.search(query) },
            { try await fallback.search(query) }
        )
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
        try await first(
            { try await primary.seasons(for: manga) },
            { try await fallback.seasons(for: manga) }
        )
    }

    func hosters(for episode: Chapter, in manga: Manga) async throws -> [VideoHoster] {
        try await first(
            { try await primary.hosters(for: episode, in: manga) },
            { try await fallback.hosters(for: episode, in: manga) }
        )
    }

    func resolve(hoster: VideoHoster, in manga: Manga) async throws -> VideoHoster {
        do {
            return try await primary.resolve(hoster: hoster, in: manga)
        } catch {
            return try await fallback.resolve(hoster: hoster, in: manga)
        }
    }

    func coverURL(for manga: Manga) -> URL? {
        primary.coverURL(for: manga) ?? fallback.coverURL(for: manga)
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
}
