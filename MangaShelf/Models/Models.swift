//
//  Models.swift
//  MangaShelf
//

import Foundation

// MARK: - Manga

struct Manga: Codable, Hashable, Identifiable {
    enum Status: String, Codable, CaseIterable {
        case ongoing
        case completed
        case hiatus
        case unknown

        var title: String {
            switch self {
            case .ongoing: return "Ongoing"
            case .completed: return "Completed"
            case .hiatus: return "On hiatus"
            case .unknown: return "Unknown"
            }
        }
    }

    let sourceID: String
    let url: String
    var title: String
    var author: String
    var artist: String
    var summary: String
    var genres: [String]
    var status: Status
    var coverSeed: Int
    /// Set when the source serves its covers over the network (Suwayomi).
    var thumbnailURL: URL? = nil
    /// The extension's own notes on the title, as JS object text, kept so a
    /// later call (chapters, pages) hands the title back the way it came.
    var memo: String? = nil

    /// Stable identity across sessions: source plus the source-side url.
    var id: String { "\(sourceID)|\(url)" }

    var authorLine: String {
        author.isEmpty ? "Unknown author" : author
    }
}

// MARK: - Chapter
struct Chapter: Codable, Hashable, Identifiable {
    let mangaID: String
    let url: String
    var name: String
    var number: Double
    var dateUpload: Date
    /// The scanlation group the chapter is from (some sources pick a group's pages by it).
    var scanlator: String? = nil
    /// The extension's own notes on the chapter, as JS object text.
    var memo: String? = nil

    var id: String { "\(mangaID)|\(url)" }
}

// MARK: - Pages

struct PageRef: Identifiable, Hashable {
    enum Kind: Hashable {
        /// A page drawn on device by the demo source.
        case generated(seed: Int)
        /// An image already on disk, from a local import.
        case file(URL)
        /// An image served over the network, from a Suwayomi server.
        case remote(URL)
        /// A page an extension downloads itself on the Nobu host: its client, headers, cookies
        /// and any unscrambling. `sourceID` is the host's source, `"source"` in its calls.
        case hosted(sourceID: String, index: Int, url: String, imageUrl: String?)
    }

    let id: String
    let index: Int
    let kind: Kind
}

// MARK: - Library

struct LibraryEntry: Codable, Hashable, Identifiable {
    var manga: Manga
    var dateAdded: Date

    var id: String { manga.id }
}

// MARK: - Reading

struct ReadingProgress: Codable, Hashable {
    var chapterURL: String
    var pageIndex: Int
    var totalPages: Int
    var updated: Date
}

enum ReadingMode: String, Codable, CaseIterable, Identifiable {
    case pagedLTR
    case pagedRTL
    case webtoon

    var id: String { rawValue }

    var title: String {
        switch self {
        case .pagedLTR: return "Left to right"
        case .pagedRTL: return "Right to left"
        case .webtoon: return "Webtoon"
        }
    }

    var symbol: String {
        switch self {
        case .pagedLTR: return "book"
        case .pagedRTL: return "arrow.left.and.right"
        case .webtoon: return "rectangle.stack"
        }
    }

    var isPaged: Bool { self != .webtoon }
}

// MARK: - Status mapping

extension Manga.Status {
    /// Mihon and Suwayomi spell statuses in upper case enum names.
    static func from(_ raw: String?) -> Manga.Status {
        switch raw?.uppercased() {
        case "ONGOING": return .ongoing
        case "COMPLETED", "PUBLISHING_FINISHED": return .completed
        case "ON_HIATUS", "HIATUS": return .hiatus
        default: return .unknown
        }
    }
}

// MARK: - Settings

struct Settings: Codable, Hashable {
    var readingMode: ReadingMode = .pagedLTR
    var showPageNumber: Bool = true
    /// Two pages side by side in the paged modes.
    var doublePage: Bool = false
    /// Address of the Suwayomi server running the Mihon extensions.
    var serverURL: String = ""

    init() {}

    private enum CodingKeys: String, CodingKey {
        case readingMode
        case showPageNumber
        case doublePage
        case serverURL
    }

    /// Decoded key by key so a settings file written by an older build still loads.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        readingMode = try container.decodeIfPresent(ReadingMode.self, forKey: .readingMode) ?? .pagedLTR
        showPageNumber = try container.decodeIfPresent(Bool.self, forKey: .showPageNumber) ?? true
        doublePage = try container.decodeIfPresent(Bool.self, forKey: .doublePage) ?? false
        serverURL = try container.decodeIfPresent(String.self, forKey: .serverURL) ?? ""
    }
}

// MARK: - Tabs

enum AppTab: Hashable {
    case library
    case browse
    case more
}
