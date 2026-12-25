//
//  Models.swift
//  Yomu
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
    /// Set when the source serves its covers over the network.
    var thumbnailURL: URL? = nil
    /// The extension's own notes on the title, as JS object text, kept so a
    /// later call (chapters, pages) hands the title back the way it came.
    var memo: String? = nil
    /// The extension inside a source that holds several,
    /// so its tags can be searched in the extension they came from.
    var subSourceID: String? = nil
    /// An anime source that lists seasons before episodes (Aniyomi extension-lib 16).
    var hasSeasons: Bool? = nil
    /// Which season an anime season entry is, when the source says.
    var seasonNumber: Double? = nil

    /// Stable identity across sessions: source plus the source-side url.
    var id: String { "\(sourceID)|\(url)" }

    /// The author and the artist, as Mihon's title page shows them.
    var byline: String {
        let names = [author, artist]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard let first = names.first else { return "Unknown author" }
        guard names.count > 1, names[1] != first else { return first }
        return "\(first) · \(names[1])"
    }

    /// The status under a grid cell, when the source said one: a listing from many
    /// extensions leaves it out, and "Unknown" under every cover is just noise.
    var statusSubtitle: String? {
        status == .unknown ? nil : status.title
    }

    /// A source's author or artist as names. Some extensions send the site's own HTML
    /// (a link for each author), so the tags come out and the entities go back to
    /// their characters: "A, B" rather than the markup around them.
    static func plainNames(_ text: String) -> String {
        guard text.contains("<") || text.contains("&") else { return text }
        var plain = ""
        var insideTag = false
        for character in text {
            if character == "<" { insideTag = true; continue }
            if character == ">" { insideTag = false; continue }
            if !insideTag { plain.append(character) }
        }
        for (entity, character) in [
            ("&amp;", "&"), ("&#39;", "'"), ("&#x27;", "'"), ("&apos;", "'"),
            ("&quot;", "\""), ("&lt;", "<"), ("&gt;", ">"), ("&nbsp;", " "),
        ] {
            plain = plain.replacingOccurrences(of: entity, with: character)
        }
        return plain
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: ", ")
    }

    /// A source's tags as the list the title page shows. Mihon's own source model keeps the
    /// tags as one comma-joined string and splits it on the way in, so an extension that sets
    /// "Action, Comedy" means two tags, not one.
    static func tags(_ values: [String]) -> [String] {
        var tags: [String] = []
        for value in values {
            guard value.contains(",") else {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { tags.append(trimmed) }
                continue
            }
            for piece in value.split(separator: ",") {
                let trimmed = piece.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { tags.append(trimmed) }
            }
        }
        return tags
    }

    /// A cover seed drawn from a title: the same text always gives the same colours, across
    /// launches, unlike `hashValue` which changes with every run.
    static func stableSeed(_ string: String) -> Int {
        var hash = 7
        for scalar in string.unicodeScalars {
            hash = (hash &* 31 &+ Int(scalar.value)) & 0x7fff_ffff
        }
        return hash
    }

    /// Whether the title's tags call it a webtoon, a long strip or a manhwa.
    var isWebtoonTagged: Bool {
        genres.contains { tag in
            let normalized = tag.lowercased()
                .components(separatedBy: CharacterSet.alphanumerics.inverted)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            return normalized.contains("webtoon")
                || normalized.contains("long strip")
                || normalized.contains("manhwa")
        }
    }

    /// What a source said later, laid over what is already known: a details call may leave
    /// fields empty (Mihon keeps its stored copy), so nothing learnt is lost.
    func merging(_ fresh: Manga) -> Manga {
        var merged = self
        if !fresh.title.isEmpty { merged.title = fresh.title }
        if !fresh.author.isEmpty { merged.author = fresh.author }
        if !fresh.artist.isEmpty { merged.artist = fresh.artist }
        if !fresh.summary.isEmpty { merged.summary = fresh.summary }
        if !fresh.genres.isEmpty { merged.genres = fresh.genres }
        if fresh.status != .unknown { merged.status = fresh.status }
        if let thumbnail = fresh.thumbnailURL { merged.thumbnailURL = thumbnail }
        if let memo = fresh.memo, !memo.isEmpty { merged.memo = memo }
        if let subSource = fresh.subSourceID { merged.subSourceID = subSource }
        if fresh.hasSeasons == true { merged.hasSeasons = true }
        if let season = fresh.seasonNumber { merged.seasonNumber = season }
        return merged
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
    /// An episode's description, when an anime source provides one.
    var summary: String? = nil
    /// An episode's preview picture, when the source provides one.
    var previewURL: URL? = nil
    /// Whether an anime source marks the episode as filler.
    var filler: Bool? = nil

    var id: String { "\(mangaID)|\(url)" }
}

extension Chapter {
    /// The chapter's number as it is shown: "12" or "12.5", and a dash when the source gave
    /// none — some sources leave every chapter at -1.
    var numberText: String {
        guard number.isFinite, number >= 0 else { return "–" }
        if abs(number.rounded() - number) < 0.001 { return "\(Int(number.rounded()))" }
        return number.formatted(.number.precision(.fractionLength(1...2)))
    }
}

/// One order for chapter lists everywhere: by number, and for sources that give every chapter
/// the same number, by upload date. The detail list and the reader's next chapter share it so
/// the two can never disagree.
enum ChapterOrdering {
    static func sorted(_ chapters: [Chapter], newestFirst: Bool) -> [Chapter] {
        chapters.sorted { left, right in
            if abs(left.number - right.number) > 0.0001 {
                return newestFirst ? left.number > right.number : left.number < right.number
            }
            if left.dateUpload != right.dateUpload {
                return newestFirst ? left.dateUpload > right.dateUpload : left.dateUpload < right.dateUpload
            }
            return newestFirst ? left.url > right.url : left.url < right.url
        }
    }
}

// MARK: - Video

/// One subtitle or audio track an anime extension offers with a stream.
struct VideoTrack: Codable, Hashable, Sendable {
    let url: String
    let lang: String
}

/// An opening, ending or recap in an episode, in seconds.
struct VideoTimestamp: Codable, Hashable, Sendable {
    let start: Double
    let end: Double
    let name: String
    let type: String
}

/// One video stream of an episode, as the host's VideoDto describes it.
struct VideoStream: Codable, Hashable, Sendable, Identifiable {
    let url: String
    let quality: String
    let resolution: Int?
    let headers: [String: String]
    let subtitles: [VideoTrack]
    let audio: [VideoTrack]
    let preferred: Bool
    let timestamps: [VideoTimestamp]
    let playerOptions: [String: String]

    var id: String { "\(url)|\(quality)" }

    init(
        url: String,
        quality: String,
        resolution: Int?,
        headers: [String: String],
        subtitles: [VideoTrack],
        audio: [VideoTrack],
        preferred: Bool,
        timestamps: [VideoTimestamp],
        playerOptions: [String: String]
    ) {
        self.url = url
        self.quality = quality
        self.resolution = resolution
        self.headers = headers
        self.subtitles = subtitles
        self.audio = audio
        self.preferred = preferred
        self.timestamps = timestamps
        self.playerOptions = playerOptions
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = try container.decode(String.self, forKey: .url)
        quality = try container.decodeIfPresent(String.self, forKey: .quality) ?? ""
        resolution = try container.decodeIfPresent(Int.self, forKey: .resolution)
        headers = try container.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
        subtitles = try container.decodeIfPresent([VideoTrack].self, forKey: .subtitles) ?? []
        audio = try container.decodeIfPresent([VideoTrack].self, forKey: .audio) ?? []
        preferred = try container.decodeIfPresent(Bool.self, forKey: .preferred) ?? false
        timestamps = try container.decodeIfPresent([VideoTimestamp].self, forKey: .timestamps) ?? []
        playerOptions = try container.decodeIfPresent([String: String].self, forKey: .playerOptions) ?? [:]
    }

    /// A readable label for the quality menu.
    var qualityLabel: String {
        let trimmed = quality.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        if let resolution, resolution > 0 { return "\(resolution)p" }
        return "Stream"
    }
}

/// A server an anime extension found streams on (the host's HosterDto).
struct VideoHoster: Codable, Hashable, Sendable, Identifiable {
    let name: String
    let url: String
    let videos: [VideoStream]
    let error: String?
    /// A server only asked when chosen: pass this back to the host for its videos.
    let lazyKey: String?

    var id: String { "\(name)|\(url)" }

    init(name: String, url: String, videos: [VideoStream], error: String?, lazyKey: String?) {
        self.name = name
        self.url = url
        self.videos = videos
        self.error = error
        self.lazyKey = lazyKey
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? "Server"
        url = try container.decodeIfPresent(String.self, forKey: .url) ?? ""
        videos = try container.decodeIfPresent([VideoStream].self, forKey: .videos) ?? []
        error = try container.decodeIfPresent(String.self, forKey: .error)
        lazyKey = try container.decodeIfPresent(String.self, forKey: .lazyKey)
    }
}

// MARK: - Pages

struct PageRef: Identifiable, Hashable {
    enum Kind: Hashable {
        /// A page drawn on device, as a scripted source asks with "demo:<seed>".
        case generated(seed: Int)
        /// An image already on disk, such as a downloaded page.
        case file(URL)
        /// An image served over the network.
        case remote(URL)
        /// An image on a server that needs its sign-in headers (Komga).
        case remoteAuth(URL, [String: String])
        /// A page an extension downloads itself on the Yomu host: its client, headers, cookies
        /// and any unscrambling. `sourceID` is the host's source, `"source"` in its calls;
        /// `packageName` lets the host load only that extension's classes when it is asked for.
        case hosted(sourceID: String, packageName: String, index: Int, url: String, imageUrl: String?)
        /// A page fetched through the extension's own client on the app's interpreter: its
        /// interceptors, headers, cookies and any unscrambling of the image address.
        case interpreted(
            packageName: String,
            packageURL: URL,
            sourceClass: String,
            sourceIndex: Int,
            index: Int,
            url: String,
            imageUrl: String?
        )
    }

    let id: String
    let index: Int
    let kind: Kind
}

// MARK: - Library

struct LibraryEntry: Codable, Hashable, Identifiable {
    var manga: Manga
    var dateAdded: Date
    /// The newest chapter the library had seen when it last looked, so the next check knows
    /// which chapters are new. Nil until the first check.
    var knownChapterNumber: Double? = nil
    var knownChapterDate: Date? = nil
    /// Chapters not read yet, counted by the last update check.
    var unreadCount: Int? = nil
    /// How many chapters the title has, from the last time its chapter list was read.
    var chapterCount: Int? = nil
    /// The categories this title is filed under. Optional so a state file written before
    /// categories existed still loads.
    var categories: [String]? = nil
    /// Chapter numbers to mark read once the new source's chapter list arrives: what a title
    /// migrated from another source had read.
    var readNumbersToApply: [Double]? = nil
    /// The chapter number and page to carry over from the source a title was migrated from.
    var resumeNumber: Double? = nil
    var resumePage: Int? = nil
    /// Download new chapters of this title as an update check finds them.
    var autoDownload: Bool? = nil
    /// Kept at the top of the library, ahead of the chosen sort order.
    var pinned: Bool? = nil

    var id: String { manga.id }

    var categoryIDs: [String] {
        get { categories ?? [] }
        set { categories = newValue.isEmpty ? nil : newValue }
    }
}

/// A shelf in the library, as Mihon's categories are: a title can sit in several at once.
struct LibraryCategory: Codable, Hashable, Identifiable {
    var id: String
    var name: String
}

// MARK: - History

/// A chapter that has been opened, with where it was left.
struct HistoryEntry: Codable, Hashable, Identifiable {
    var manga: Manga
    let chapter: Chapter
    var page: Int
    var total: Int
    var date: Date

    var id: String { chapter.id }
}

// MARK: - Reading

struct ReadingProgress: Codable, Hashable {
    var chapterURL: String
    var pageIndex: Int
    var totalPages: Int
    var updated: Date
}

enum ReadingMode: String, Codable, CaseIterable, Identifiable {
    case automatic
    case pagedLTR
    case pagedRTL
    case vertical
    case webtoon
    case continuous

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "Automatic"
        case .pagedLTR: return "Left to right"
        case .pagedRTL: return "Right to left"
        case .vertical: return "Vertical"
        case .webtoon: return "Webtoon"
        case .continuous: return "Continuous with gaps"
        }
    }

    var symbol: String {
        switch self {
        case .automatic: return "wand.and.stars"
        case .pagedLTR: return "book"
        case .pagedRTL: return "arrow.left.and.right"
        case .vertical: return "arrow.up.and.down"
        case .webtoon: return "rectangle.stack"
        case .continuous: return "square.stack.3d.down.right"
        }
    }

    var isPaged: Bool {
        self == .pagedLTR || self == .pagedRTL || self == .vertical
    }

    /// The modes shown in a vertical scroll: webtoon (pages meet as one strip) and continuous
    /// with gaps (the same scroll, with space between the pages).
    var isWebtoonLike: Bool {
        self == .webtoon || self == .continuous
    }

    /// Automatic picks a direction from the source's language, right to left for Japanese and
    /// Chinese titles and left to right for the rest.
    static func resolved(_ mode: ReadingMode, language: String?) -> ReadingMode {
        guard mode == .automatic else { return mode }
        let code = (language ?? "").lowercased()
        return code.hasPrefix("ja") || code.hasPrefix("zh") ? .pagedRTL : .pagedLTR
    }
}

// MARK: - Chapter list

/// The order a title's chapters are listed in (Mihon's chapter sort setting).
enum ChapterOrder: String, Codable, CaseIterable, Identifiable {
    case newest
    case oldest

    var id: String { rawValue }

    var title: String {
        switch self {
        case .newest: return "Newest first"
        case .oldest: return "Oldest first"
        }
    }

    var symbol: String {
        switch self {
        case .newest: return "arrow.down"
        case .oldest: return "arrow.up"
        }
    }
}

/// Which of a title's chapters the chapter list shows.
enum ChapterFilter: String, Codable, CaseIterable, Identifiable {
    case all
    case unread
    case downloaded

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All chapters"
        case .unread: return "Unread"
        case .downloaded: return "Downloaded"
        }
    }
}

/// Where a tap in the paged reader goes: the edges turn pages with the middle for the menu,
/// the same reversed so the edges open the menu and the middle turns pages, or only the edges
/// acting and the middle left alone.
enum ReaderTapLayout: String, Codable, CaseIterable, Identifiable {
    case edgesAndCenter
    case reversed
    case edgesOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .edgesAndCenter: return "Edges turn pages"
        case .reversed: return "Reversed"
        case .edgesOnly: return "Edges only"
        }
    }
}

/// How often the app writes an automatic backup into its own folder.
enum BackupSchedule: String, Codable, CaseIterable, Identifiable {
    case off
    case daily
    case weekly
    case monthly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "Off"
        case .daily: return "Daily"
        case .weekly: return "Weekly"
        case .monthly: return "Monthly"
        }
    }

    /// How long passes between backups; nil when they are off.
    var interval: TimeInterval? {
        switch self {
        case .off: return nil
        case .daily: return 24 * 60 * 60
        case .weekly: return 7 * 24 * 60 * 60
        case .monthly: return 30 * 24 * 60 * 60
        }
    }

    /// Whether a backup has never been made or the interval has passed.
    func isDue(last: Date?, now: Date = Date()) -> Bool {
        guard let interval else { return false }
        guard let last else { return true }
        return now.timeIntervalSince(last) >= interval
    }
}

/// The colour behind a page in the reader (Mihon's reader background).
enum ReaderBackground: String, Codable, CaseIterable, Identifiable {
    case system
    case black
    case dim
    case white
    case auto

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .black: return "Black"
        case .dim: return "Dim"
        case .white: return "White"
        case .auto: return "Auto"
        }
    }
}

/// The order the library shows its titles in (Mihon's library sort).
enum LibrarySort: String, Codable, CaseIterable, Identifiable {
    case title
    case recentlyRead
    case dateAdded

    var id: String { rawValue }

    var title: String {
        switch self {
        case .title: return "Title"
        case .recentlyRead: return "Recently read"
        case .dateAdded: return "Date added"
        }
    }
}

/// Which titles of the library are shown.
enum LibraryFilter: String, Codable, CaseIterable, Identifiable {
    case all
    case unread
    case offline

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: return "All titles"
        case .unread: return "With unread chapters"
        case .offline: return "Available offline"
        }
    }
}

/// How the library lays its titles out: the cover grid, or a compact list.
enum LibraryDisplayMode: String, Codable, CaseIterable, Identifiable {
    case covers
    case list

    var id: String { rawValue }

    var title: String {
        switch self {
        case .covers: return "Covers"
        case .list: return "List"
        }
    }

    var symbol: String {
        switch self {
        case .covers: return "square.grid.2x2"
        case .list: return "list.bullet"
        }
    }
}

// MARK: - Status mapping

extension Manga.Status {
    /// Mihon extensions spell statuses in upper case enum names.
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
    /// In webtoon mode, carry on into the next chapter's pages below the one being read.
    var webtoonNextChapter: Bool = true
    /// How a title's chapter list is sorted and filtered; both are remembered the way
    /// Mihon remembers its chapter settings.
    var chapterOrder: ChapterOrder = .newest
    var chapterFilter: ChapterFilter = .all
    /// Keep the screen awake while a chapter is open.
    var keepScreenOn: Bool = true
    /// How the library is ordered and what it leaves out; both are remembered.
    var librarySort: LibrarySort = .title
    var libraryFilter: LibraryFilter = .all
    /// The library's cover grid or compact list; remembered between launches.
    var libraryDisplay: LibraryDisplayMode = .covers
    /// The colour behind a page while reading.
    var readerBackground: ReaderBackground = .black
    /// Where taps in the paged reader go; remembered between launches.
    var readerTapLayout: ReaderTapLayout = .edgesAndCenter
    /// How often the app keeps an automatic backup in its own folder.
    var backupSchedule: BackupSchedule = .off
    /// Reading without keeping history, progress, read marks, statistics or tracker progress.
    var incognito: Bool = false
    /// How much the reader dims the pages, from 0 (off) to 1 (nearly black).
    var readerBrightness: Double = 0
    /// Media servers (Komga) added to Browse.
    var servers: [ServerAccount] = []
    /// Sources turned off in Browse: their titles stay in the library.
    var disabledSources: [String] = []
    /// Download two chapters at once when the source allows it.
    var parallelDownloads: Bool = true
    /// The tabs shown in the tab bar, in order.
    var tabs: [AppTab] = AppTab.defaultTabs
    /// Whether the tab bar shows a label under each icon.
    var showsTabLabels: Bool = true
    /// Which tab the app opens on: the last one used, or a fixed tab.
    var defaultTab: DefaultTab = .lastOpened
    /// Opening a title tagged webtoon, long strip or manhwa starts in Webtoon mode.
    var autoWebtoonMode: Bool = false
    /// The aidoku settings pages: appearance, library, reader, dictionary, downloads and more.
    var aidoku = AidokuSettings()

    init() {}

    private enum CodingKeys: String, CodingKey {
        case readingMode
        case showPageNumber
        case doublePage
        case webtoonNextChapter
        case chapterOrder
        case chapterFilter
        case keepScreenOn
        case librarySort
        case libraryFilter
        case libraryDisplay
        case readerBackground
        case readerTapLayout
        case backupSchedule
        case incognito
        case readerBrightness
        case servers
        case disabledSources
        case parallelDownloads
        case tabs
        case showsTabLabels
        case defaultTab
        case autoWebtoonMode
        case aidoku
    }

    /// Decoded key by key so a settings file written by an older build still loads.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        readingMode = try container.decodeIfPresent(ReadingMode.self, forKey: .readingMode) ?? .pagedLTR
        showPageNumber = try container.decodeIfPresent(Bool.self, forKey: .showPageNumber) ?? true
        doublePage = try container.decodeIfPresent(Bool.self, forKey: .doublePage) ?? false
        webtoonNextChapter = try container.decodeIfPresent(Bool.self, forKey: .webtoonNextChapter) ?? true
        chapterOrder = try container.decodeIfPresent(ChapterOrder.self, forKey: .chapterOrder) ?? .newest
        chapterFilter = try container.decodeIfPresent(ChapterFilter.self, forKey: .chapterFilter) ?? .all
        keepScreenOn = try container.decodeIfPresent(Bool.self, forKey: .keepScreenOn) ?? true
        librarySort = try container.decodeIfPresent(LibrarySort.self, forKey: .librarySort) ?? .title
        libraryFilter = try container.decodeIfPresent(LibraryFilter.self, forKey: .libraryFilter) ?? .all
        libraryDisplay = try container.decodeIfPresent(LibraryDisplayMode.self, forKey: .libraryDisplay) ?? .covers
        readerBackground = try container.decodeIfPresent(ReaderBackground.self, forKey: .readerBackground) ?? .black
        readerTapLayout = try container.decodeIfPresent(ReaderTapLayout.self, forKey: .readerTapLayout) ?? .edgesAndCenter
        backupSchedule = try container.decodeIfPresent(BackupSchedule.self, forKey: .backupSchedule) ?? .off
        incognito = try container.decodeIfPresent(Bool.self, forKey: .incognito) ?? false
        readerBrightness = min(max(try container.decodeIfPresent(Double.self, forKey: .readerBrightness) ?? 0, 0), 1)
        servers = try container.decodeIfPresent([ServerAccount].self, forKey: .servers) ?? []
        disabledSources = try container.decodeIfPresent([String].self, forKey: .disabledSources) ?? []
        parallelDownloads = try container.decodeIfPresent(Bool.self, forKey: .parallelDownloads) ?? true
        tabs = AppTab.normalized(try container.decodeIfPresent([AppTab].self, forKey: .tabs) ?? AppTab.defaultTabs)
        showsTabLabels = try container.decodeIfPresent(Bool.self, forKey: .showsTabLabels) ?? true
        defaultTab = try container.decodeIfPresent(DefaultTab.self, forKey: .defaultTab) ?? .lastOpened
        autoWebtoonMode = try container.decodeIfPresent(Bool.self, forKey: .autoWebtoonMode) ?? false
        aidoku = try container.decodeIfPresent(AidokuSettings.self, forKey: .aidoku) ?? AidokuSettings()
    }
}

// MARK: - Tabs

enum AppTab: String, Codable, CaseIterable, Identifiable, Hashable {
    case library
    case updates
    case browse
    case history
    case downloads
    case more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .library: return "Library"
        case .updates: return "Updates"
        case .browse: return "Browse"
        case .history: return "History"
        case .downloads: return "Downloads"
        case .more: return "Settings"
        }
    }

    var systemImage: String {
        switch self {
        case .library: return "books.vertical"
        case .updates: return "bolt"
        case .browse: return "square.grid.2x2"
        case .history: return "clock.arrow.circlepath"
        case .downloads: return "arrow.down.circle"
        case .more: return "gearshape"
        }
    }

    /// The tabs a fresh install starts with: Updates has a tab of its own, Downloads is optional.
    static let defaultTabs: [AppTab] = [.library, .updates, .browse, .history, .more]

    /// The tab bar holds at most five destinations: six or more makes SwiftUI add its own
    /// overflow "More" tab, which would collide with the app's Settings tab.
    static let maxTabs = 5

    /// The tabs in the order given, without repeats, capped at the bar's limit, at least one.
    static func normalized(_ tabs: [AppTab]) -> [AppTab] {
        var seen = Set<AppTab>()
        let unique = tabs.filter { seen.insert($0).inserted }
        let limited = Array(unique.prefix(maxTabs))
        return limited.isEmpty ? defaultTabs : limited
    }
}

/// The tab the app opens on: the one left open last, or one chosen in settings.
enum DefaultTab: String, Codable, CaseIterable, Identifiable {
    case lastOpened
    case library
    case updates
    case browse
    case history
    case downloads
    case more

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lastOpened: return "Last opened tab"
        case .library: return "Library"
        case .updates: return "Updates"
        case .browse: return "Browse"
        case .history: return "History"
        case .downloads: return "Downloads"
        case .more: return "Settings"
        }
    }

    var tab: AppTab? {
        switch self {
        case .lastOpened: return nil
        case .library: return .library
        case .updates: return .updates
        case .browse: return .browse
        case .history: return .history
        case .downloads: return .downloads
        case .more: return .more
        }
    }

    init(tab: AppTab) {
        switch tab {
        case .library: self = .library
        case .updates: self = .updates
        case .browse: self = .browse
        case .history: self = .history
        case .downloads: self = .downloads
        case .more: self = .more
        }
    }
}
