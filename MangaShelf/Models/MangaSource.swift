//
//  MangaSource.swift
//  MangaShelf
//
//  The one seam a real source (a server, a scraper, a local folder) plugs into.
//

import Foundation

protocol MangaSource {
    var id: String { get }
    var name: String { get }
    var summary: String { get }
    var symbol: String { get }

    func popular() async throws -> [Manga]
    func search(_ query: String) async throws -> [Manga]
    func chapters(for manga: Manga) async throws -> [Chapter]
    func pages(for chapter: Chapter, in manga: Manga) async throws -> [PageRef]

    /// A cover that already exists on disk, if the source has one.
    func coverURL(for manga: Manga) -> URL?

    /// A source that holds other sources — a Suwayomi server and its extensions.
    func subSources() async throws -> [SubSource]
    func popular(in subSource: String) async throws -> [Manga]
    func search(_ query: String, in subSource: String) async throws -> [Manga]
}

extension MangaSource {
    func coverURL(for manga: Manga) -> URL? { nil }
    func subSources() async throws -> [SubSource] { [] }
    func popular(in subSource: String) async throws -> [Manga] { [] }
    func search(_ query: String, in subSource: String) async throws -> [Manga] { [] }
}

/// One extension inside a source that holds several (a Mihon extension on Suwayomi).
struct SubSource: Identifiable, Hashable {
    let id: String
    let name: String
    let language: String
}

/// A source as the UI needs to see it, without dragging an existential through every list.
struct SourceSummary: Identifiable, Hashable {
    let id: String
    let name: String
    let summary: String
    let symbol: String
    let itemCount: Int

    init(source: MangaSource, itemCount: Int) {
        self.id = source.id
        self.name = source.name
        self.summary = source.summary
        self.symbol = source.symbol
        self.itemCount = itemCount
    }
}
