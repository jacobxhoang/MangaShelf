//
//  DownloadStore.swift
//  Yomu
//
//  Chapters kept offline: a chapter's pages are fetched once and written into
//  the app's container, so the reader can show them with no network at all.
//  What is queued, downloading, downloaded or failed is held here.
//

import CryptoKit
import Foundation
import Observation

enum DownloadError: LocalizedError {
    case noSource
    case empty
    case http(Int)
    case unreadable

    var errorDescription: String? {
        switch self {
        case .noSource:
            return "The source for this chapter is no longer available."
        case .empty:
            return "The chapter has no pages to download."
        case .http(let status):
            return "A page answered with status \(status)."
        case .unreadable:
            return "A page could not be read as an image."
        }
    }
}

@Observable
final class DownloadStore {
    enum State: Equatable {
        case queued
        case downloading
        case downloaded
        case failed(String)
    }

    struct Entry: Codable, Identifiable, Hashable {
        var id: String { key }

        let key: String
        let mangaID: String
        let chapterURL: String
        let chapterName: String
        let mangaTitle: String
        let chapterNumber: Double
        let dateUpload: Date
        let pageCount: Int
        let byteCount: Int64
        let completedAt: Date
        /// The title as it was when the chapter was saved: a download opens in the reader
        /// even offline, or after the title has left the library.
        var manga: Manga? = nil
    }

    struct Pending: Identifiable {
        var id: String { key }

        let key: String
        let mangaID: String
        let chapterName: String
        let mangaTitle: String
        var state: State
    }

    private(set) var entries: [Entry] = []
    private(set) var pending: [Pending] = []

    /// Finds the source a queued chapter belongs to, set by the app store.
    var sourceLookup: ((String) -> (any MangaSource)?)?

    private let root: URL
    private let metadataURL: URL
    private var didLoad = false
    private var jobs: [Job] = []
    private var isRunning = false

    /// The jobs that failed, by chapter: asking again needs the chapter and its title, which the
    /// queue has already dropped by then.
    private var failedJobs: [String: Job] = [:]

    /// Lookups kept beside the lists, so a chapter row answers "downloaded?" in constant time on
    /// every redraw instead of scanning every entry and pending job.
    @ObservationIgnored private var entryByKey: [String: Entry] = [:]
    @ObservationIgnored private var pendingStates: [String: State] = [:]
    private let saveQueue = DispatchQueue(label: "Yomu.downloads.save", qos: .utility)

    private struct Job {
        let chapter: Chapter
        let manga: Manga
    }

    init(root: URL) {
        self.root = root
        metadataURL = root.appendingPathComponent("downloads.json")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// Reads what was downloaded off the main thread: the first screen does not wait for
    /// the disk.
    @MainActor
    func loadIfNeeded() async {
        guard !didLoad else { return }
        didLoad = true

        let metadataURL = self.metadataURL
        let root = self.root
        let saved = await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: metadataURL),
                  let saved = try? JSONDecoder().decode([Entry].self, from: data)
            else { return [Entry]() }

            return saved.filter {
                FileManager.default.fileExists(atPath: Self.folderURL(for: $0.key, root: root).path)
            }
        }.value

        let known = Set(entries.map(\.key))
        entries = saved.filter { !known.contains($0.key) } + entries
        refreshLookups()
    }

    private func refreshLookups() {
        var byKey: [String: Entry] = [:]
        byKey.reserveCapacity(entries.count)
        for entry in entries { byKey[entry.key] = entry }
        entryByKey = byKey

        var states: [String: State] = [:]
        states.reserveCapacity(pending.count)
        for item in pending { states[item.key] = item.state }
        pendingStates = states
    }

    // MARK: - What there is

    var totalSize: Int64 {
        entries.reduce(0) { $0 + $1.byteCount }
    }

    var summary: String {
        if entries.isEmpty {
            return pending.isEmpty ? "None" : "\(pending.count) in progress"
        }

        let size = ByteCountFormatter.string(fromByteCount: totalSize, countStyle: .file)
        let chapters = entries.count == 1 ? "1 chapter" : "\(entries.count) chapters"
        return "\(chapters) · \(size)"
    }

    func entries(for mangaID: String) -> [Entry] {
        entries.filter { $0.mangaID == mangaID }
    }

    func pendingCount(for mangaID: String) -> Int {
        pending.filter { $0.mangaID == mangaID }.count
    }

    func state(of chapter: Chapter) -> State? {
        if entryByKey[chapter.id] != nil { return .downloaded }
        return pendingStates[chapter.id]
    }

    /// Whether a chapter can be asked for now: not downloaded and not waiting.
    func canDownload(_ chapter: Chapter) -> Bool {
        guard let state = state(of: chapter) else { return true }
        if case .failed = state { return true }
        return false
    }

    /// Whether a chapter's download failed, so the row can offer to ask again.
    func didFail(_ chapter: Chapter) -> Bool {
        guard let state = state(of: chapter) else { return false }
        if case .failed = state { return true }
        return false
    }

    /// How many chapters a download of theirs went wrong for.
    var failedCount: Int {
        pending.reduce(0) { total, item in
            if case .failed = item.state { return total + 1 }
            return total
        }
    }

    /// Asks again for a chapter whose download failed.
    func retry(key: String) {
        guard let job = failedJobs[key] else { return }
        failedJobs[key] = nil
        pending.removeAll { $0.key == key }
        pendingStates[key] = nil
        enqueue(job.chapter, manga: job.manga)
    }

    /// Asks again for every chapter whose download failed.
    func retryAllFailed() {
        // The keys are taken first: asking again changes the waiting list as it goes.
        for key in failedKeys {
            retry(key: key)
        }
    }

    private var failedKeys: [String] {
        pending.compactMap { item in
            if case .failed = item.state { return item.key }
            return nil
        }
    }

    /// A downloaded chapter's pages, read from the container. Nil when there is
    /// no complete copy.
    func pages(for chapter: Chapter) -> [PageRef]? {
        guard let entry = entryByKey[chapter.id] else { return nil }

        let folder = folderURL(for: chapter.id)
        return (0..<entry.pageCount).map { index in
            let file = folder.appendingPathComponent(Self.fileName(for: index))
            return PageRef(id: "\(chapter.id)|downloaded|\(index)", index: index, kind: .file(file))
        }
    }

    // MARK: - Asking for downloads

    func enqueue(_ chapter: Chapter, manga: Manga) {
        guard canDownload(chapter) else { return }

        let key = chapter.id
        pending.removeAll { $0.key == key }
        pending.append(
            Pending(
                key: key,
                mangaID: chapter.mangaID,
                chapterName: chapter.name,
                mangaTitle: manga.title,
                state: .queued
            )
        )
        pendingStates[key] = .queued
        jobs.append(Job(chapter: chapter, manga: manga))
        start()
    }

    func enqueue(chapters: [Chapter], manga: Manga) {
        for chapter in chapters {
            enqueue(chapter, manga: manga)
        }
    }

    func remove(_ entry: Entry) {
        entries.removeAll { $0.key == entry.key }
        entryByKey[entry.key] = nil
        // Removed here and now: a chapter asked for again straight after would otherwise have
        // its new files deleted by a cleanup that had not run yet.
        try? FileManager.default.removeItem(at: folderURL(for: entry.key))
        save()
    }

    /// Removes a download by its chapter, or drops a chapter that is waiting.
    func remove(key: String) {
        if let entry = entryByKey[key] {
            remove(entry)
        } else {
            jobs.removeAll { $0.chapter.id == key }
            pending.removeAll { $0.key == key }
            pendingStates[key] = nil
            failedJobs[key] = nil
        }
    }

    // MARK: - The queue

    private func start() {
        guard !isRunning else { return }
        isRunning = true
        Task { @MainActor in
            await self.run()
        }
    }

    /// Chapters downloading side by side, so a queue of them keeps the extension runtime and the
    /// network busy instead of waiting for one chapter's page list before starting the next.
    /// Turned off in settings for servers that limit parallel requests.
    var parallelDownloads = true

    @MainActor
    private func run() async {
        while !jobs.isEmpty {
            let width = parallelDownloads ? 2 : 1
            let batch = Array(jobs.prefix(width))
            jobs.removeFirst(batch.count)
            await withTaskGroup(of: Void.self) { group in
                for job in batch {
                    group.addTask { @MainActor in
                        await self.process(job)
                    }
                }
            }
        }
        isRunning = false
    }

    @MainActor
    private func process(_ job: Job) async {
        let key = job.chapter.id
        setState(.downloading, for: key)

        do {
            let entry = try await download(job)
            failedJobs[key] = nil

            if pendingStates[key] != nil {
                entries.append(entry)
                entryByKey[entry.key] = entry
                pending.removeAll { $0.key == key }
                pendingStates[key] = nil
                save()
            } else {
                // The chapter was removed while it was downloading.
                try? FileManager.default.removeItem(at: folderURL(for: key))
            }
        } catch {
            // Kept so the row can be asked for again: the queue no longer holds the chapter.
            failedJobs[key] = job
            setState(.failed(error.localizedDescription), for: key)
        }
    }

    private func setState(_ state: State, for key: String) {
        guard let index = pending.firstIndex(where: { $0.key == key }) else { return }
        pending[index].state = state
        pendingStates[key] = state
    }

    // MARK: - Writing the pages

    /// How many pages download at the same time: as many as the host has workers.
    private static let parallelDownloads = ExtensionRuntime.workerCount

    @MainActor
    private func download(_ job: Job) async throws -> Entry {
        guard let source = sourceLookup?(job.manga.sourceID) else {
            throw DownloadError.noSource
        }

        let pages = try await source.pages(for: job.chapter, in: job.manga)
        guard !pages.isEmpty else { throw DownloadError.empty }

        let folder = folderURL(for: job.chapter.id)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        var byteCount: Int64 = 0
        var index = 0
        while index < pages.count {
            let end = min(index + Self.parallelDownloads, pages.count)
            let start = index
            index = end

            // A few pages download at once: the chapter is ready in a third of the waiting.
            let written = try await withThrowingTaskGroup(of: Int64.self) { group -> Int64 in
                for position in start..<end {
                    let page = pages[position]
                    let file = folder.appendingPathComponent(Self.fileName(for: position))
                    group.addTask { [self] in
                        try await self.write(page, manga: job.manga, chapter: job.chapter, to: file)
                    }
                }
                var total: Int64 = 0
                for try await count in group {
                    total += count
                }
                return total
            }
            byteCount += written
        }

        // The title snapshot only needs what opening the downloaded pages uses: the full
        // description and tags would be repeated for every chapter of the same title.
        var snapshot = job.manga
        snapshot.author = ""
        snapshot.artist = ""
        snapshot.summary = ""
        snapshot.genres = []

        return Entry(
            key: job.chapter.id,
            mangaID: job.chapter.mangaID,
            chapterURL: job.chapter.url,
            chapterName: job.chapter.name,
            mangaTitle: job.manga.title,
            chapterNumber: job.chapter.number,
            dateUpload: job.chapter.dateUpload,
            pageCount: pages.count,
            byteCount: byteCount,
            completedAt: Date(),
            manga: snapshot
        )
    }

    /// Writes one page to its offline file. Extension pages go straight there through the host,
    /// so the bytes are written once and never duplicated in the host's cache.
    private func write(_ page: PageRef, manga: Manga, chapter: Chapter, to file: URL) async throws -> Int64 {
        if case let .hosted(sourceID, packageName, index, url, imageUrl) = page.kind {
            let downloaded = try await YomuPageImage.file(
                sourceID: sourceID,
                packageName: packageName,
                index: index,
                url: url,
                imageUrl: imageUrl,
                destination: file
            )
            if downloaded.standardizedFileURL != file.standardizedFileURL {
                let manager = FileManager.default
                try? manager.removeItem(at: file)
                try manager.copyItem(at: downloaded, to: file)
                let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return Int64(size)
            }
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return Int64(size)
        }
        let data = try await content(of: page, manga: manga, chapter: chapter)
        try data.write(to: file, options: .atomic)
        return Int64(data.count)
    }

    private func content(of page: PageRef, manga: Manga, chapter: Chapter) async throws -> Data {
        switch page.kind {
        case .remote(let url):
            let (data, response) = try await URLSession.shared.data(from: url)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw DownloadError.http(http.statusCode)
            }
            return data

        case .remoteAuth(let url, let headers):
            var request = URLRequest(url: url)
            for (key, value) in headers {
                request.setValue(value, forHTTPHeaderField: key)
            }
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw DownloadError.http(http.statusCode)
            }
            return data

        case .file(let url):
            return try Data(contentsOf: url)

        case .hosted(let sourceID, let packageName, let index, let url, let imageUrl):
            return try await YomuPageImage.data(
                sourceID: sourceID,
                packageName: packageName,
                index: index,
                url: url,
                imageUrl: imageUrl
            )

        case .interpreted(let packageName, let packageURL, let sourceClass, let sourceIndex, let index, let url, let imageUrl):
            _ = packageName
            return try await RuntimeSource.fetchImageData(
                packageURL: packageURL,
                sourceClass: sourceClass,
                sourceIndex: sourceIndex,
                index: index,
                pageURL: url,
                imageURL: imageUrl
            )

        case .generated:
            let image = await ImageStore.shared.pageImage(for: page, manga: manga, chapter: chapter)
            guard let data = image.pngData() else { throw DownloadError.unreadable }
            return data
        }
    }

    // MARK: - Files

    private static func fileName(for index: Int) -> String {
        String(format: "%04d.img", index)
    }

    private func folderURL(for key: String) -> URL {
        Self.folderURL(for: key, root: root)
    }

    private static func folderURL(for key: String, root: URL) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8))
        let name = digest.map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent(name, isDirectory: true)
    }

    // MARK: - Persistence

    private func save() {
        let snapshot = entries
        let url = metadataURL
        saveQueue.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }
}
