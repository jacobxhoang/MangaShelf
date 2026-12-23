//
//  AppStore.swift
//  Yomu
//
//  Library, reading progress and settings, kept in a small JSON file in the
//  app's container.
//

import Foundation
import Observation

@Observable
final class AppStore {
    var library: [LibraryEntry] = []
    var progress: [String: ReadingProgress] = [:]
    var readChapters: Set<String> = []
    var settings = Settings()
    var selectedTab: AppTab = .library

    let demoSource = DemoSource()
    let suwayomiSource = SuwayomiSource()
    private(set) var localSource: LocalSource
    private let scriptLibrary: ScriptLibrary
    let extensionStore: ExtensionStore
    let extensionRepositories: ExtensionRepositories
    let downloads: DownloadStore

    /// How long the reader was open, by the day: Mihon's statistics adds it up as time read.
    let readingTime: ReadingTime

    /// Sources that run entirely on this device, as JavaScript files.
    private(set) var scriptedSources: [ScriptedSource] = []
    private(set) var scriptErrors: [String] = []

    /// Extensions the Nobu host installed (its JVM runs their own code), and the sources they
    /// provide, the way Mihon lists them on Android.
    private(set) var hostInstalled: [NobuInstalled] = []
    private(set) var hostSources: [NobuRuntimeSource] = []
    private(set) var hostError: String?

    private let directory: URL
    private let stateURL: URL
    private var removedSampleBooks = false

    // MARK: - Lifecycle

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory

        directory = base.appendingPathComponent("Yomu", isDirectory: true)
        Self.adoptLegacyDirectory(in: base)
        stateURL = directory.appendingPathComponent("state.json")
        localSource = LocalSource(root: directory.appendingPathComponent("Local", isDirectory: true))
        scriptLibrary = ScriptLibrary(
            root: directory.appendingPathComponent("Scripts", isDirectory: true),
            runtime: ScriptRuntime()
        )
        extensionStore = .shared
        extensionRepositories = ExtensionRepositories(
            storeURL: directory
                .appendingPathComponent("Extensions", isDirectory: true)
                .appendingPathComponent("repositories.json")
        )
        downloads = DownloadStore(
            root: directory.appendingPathComponent("Downloads", isDirectory: true)
        )
        readingTime = ReadingTime(
            root: directory.appendingPathComponent("ReadingTime", isDirectory: true)
        )

        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        load()
        suwayomiSource.serverAddress = settings.serverURL
        reloadScriptedSources()

        downloads.sourceLookup = { [weak self] id in self?.source(id: id) }

        // Builds that carry the extension runtime start the Nobu host now, so Browse lists the
        // sources of the extensions it installed.
        if ExtensionRuntime.shared.isBundled {
            Task { [weak self] in await self?.refreshHost() }
        }
    }

    /// The app was called MangaShelf before: what it kept in that folder — the library, the
    /// imported extensions, the downloads — moves into the new one the first time it opens.
    private static func adoptLegacyDirectory(in base: URL) {
        let fileManager = FileManager.default
        let legacy = base.appendingPathComponent("MangaShelf", isDirectory: true)
        let current = base.appendingPathComponent("Yomu", isDirectory: true)
        guard fileManager.fileExists(atPath: legacy.path),
              !fileManager.fileExists(atPath: current.appendingPathComponent("state.json").path)
        else { return }
        if !fileManager.fileExists(atPath: current.path) {
            try? fileManager.moveItem(at: legacy, to: current)
            return
        }
        // A folder already made under the new name (by the extension store, say) keeps its
        // places; the rest come over from the old one.
        let items = (try? fileManager.contentsOfDirectory(at: legacy, includingPropertiesForKeys: nil)) ?? []
        for item in items {
            let target = current.appendingPathComponent(item.lastPathComponent)
            guard !fileManager.fileExists(atPath: target.path) else { continue }
            try? fileManager.moveItem(at: item, to: target)
        }
    }

    // MARK: - The Nobu host

    /// Starts the Nobu host (the extensions' own code on the embedded JVM, in
    /// ExtensionRuntime/) and reads what it installed and what those extensions provide.
    @MainActor
    func refreshHost() async {
        guard ExtensionRuntime.shared.isBundled else { return }
        do {
            // Extensions and the app's web views must wear the same user agent: Cloudflare
            // ties its clearance to the browser that earned it.
            let _: String? = try? await ExtensionRuntime.shared.call(
                "setUserAgent",
                ["userAgent": extensionStore.userAgent]
            )
            let installed: NobuList<NobuInstalled> = try await ExtensionRuntime.shared.call("installed")
            let sources: NobuList<NobuSourceInfo> = try await ExtensionRuntime.shared.call("sources")
            hostInstalled = installed.items
            // The app reads manga; an anime extension's sources are left to a later build.
            hostSources = sources.items
                .filter { $0.kind == .manga }
                .map { NobuRuntimeSource(info: $0) }
            hostError = nil
        } catch {
            hostError = error.localizedDescription
        }
    }

    /// Removes an extension the Nobu host installed, with its converted classes.
    @MainActor
    func removeHostExtension(_ item: NobuInstalled) async {
        guard ExtensionRuntime.shared.isBundled else { return }
        let _: Bool? = try? await ExtensionRuntime.shared.call("uninstall", ["package": item.packageName])
        await refreshHost()
    }

    /// A repository entry for an installed extension, when a repository offers a newer build.
    /// Its `versionCode` is the one the repository publishes.
    func update(for item: NobuInstalled) -> (repository: ExtensionRepositories.Repository, entry: RepositoryExtension)? {
        guard let (repository, entry) = extensionRepositories.entry(for: item.packageName) else {
            return nil
        }
        guard entry.versionCode > 0, entry.versionCode > item.versionCode else { return nil }
        return (repository, entry)
    }

    /// How many installed extensions have a newer build in one of the repositories.
    var extensionUpdateCount: Int {
        hostInstalled.reduce(0) { $0 + (update(for: $1) == nil ? 0 : 1) }
    }

    /// Installs a repository's newer build of an extension the host already has.
    @MainActor
    func updateHostExtension(_ item: NobuInstalled) async throws {
        guard let (repository, entry) = update(for: item) else { return }

        let _: NobuInstalled = try await ExtensionRuntime.shared.call(
            "install",
            ["repo": repository.urlString, "package": entry.packageName]
        )
        await refreshHost()
    }

    // MARK: - Sources

    var sources: [any MangaSource] {
        var items: [any MangaSource] = scriptedSources.map { $0 as any MangaSource }
        items.append(contentsOf: runtimeSources.map { $0 as any MangaSource })
        items.append(suwayomiSource)
        items.append(demoSource)
        items.append(localSource)
        return items
    }

    /// Imported extensions that run on this device: the sources the Nobu host runs (the
    /// extensions' own code on the embedded JVM) and, for packages the host doesn't have,
    /// the app's interpreter.
    var runtimeSources: [any MangaSource] {
        var items: [any MangaSource] = hostSources.map { $0 as any MangaSource }
        let hosted = Set(hostSources.map(\.packageName))

        for item in extensionStore.extensions where !hosted.contains(item.packageName) {
            guard item.hasDex, item.sourceClasses.contains(where: { !$0.isEmpty }) else { continue }
            items.append(RuntimeSource(item: item, packageURL: extensionStore.packageURL(for: item)))
        }
        return items
    }

    func source(id: String) -> (any MangaSource)? {
        if let scripted = scriptedSources.first(where: { $0.id == id }) { return scripted }
        if let runtime = runtimeSources.first(where: { $0.id == id }) { return runtime }
        if id == suwayomiSource.id { return suwayomiSource }
        if id == demoSource.id { return demoSource }
        if id == localSource.id { return localSource }
        return nil
    }

    var sourceSummaries: [SourceSummary] {
        var items: [SourceSummary] = scriptedSources.map { SourceSummary(source: $0, itemCount: 0) }
        items.append(contentsOf: runtimeSources.map { SourceSummary(source: $0, itemCount: 0) })

        // Only offered once an address is saved, so it never looks broken.
        let address = settings.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !address.isEmpty, suwayomiSource.isConfigured {
            items.append(SourceSummary(source: suwayomiSource, itemCount: 0))
        }

        items.append(SourceSummary(source: demoSource, itemCount: DemoSource.allMangas.count))
        items.append(SourceSummary(source: localSource, itemCount: localSource.collectionCount))
        return items
    }

    // MARK: - On-device sources

    /// Reads the installed script sources off the main thread: compiling the bundled example's
    /// JavaScript on the main thread held up the first screen.
    func reloadScriptedSources() {
        let library = scriptLibrary
        Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                library.loadAll()
            }.value
            guard let self else { return }
            scriptedSources = result.sources
            scriptErrors = result.errors
        }
    }

    func importScript(url: URL) throws -> ScriptedSource {
        let source = try scriptLibrary.install(fileURL: url)
        scriptedSources.removeAll { $0.id == source.id }
        scriptedSources.insert(source, at: 0)
        return source
    }

    func removeScript(_ source: ScriptedSource) {
        guard !source.isBuiltIn else { return }
        scriptLibrary.remove(source)
        scriptedSources.removeAll { $0.id == source.id }
    }

    // MARK: - Library

    func isInLibrary(_ manga: Manga) -> Bool {
        library.contains { $0.manga.id == manga.id }
    }

    func addToLibrary(_ manga: Manga) {
        guard !isInLibrary(manga) else { return }
        library.insert(LibraryEntry(manga: manga, dateAdded: Date()), at: 0)
        save()
    }

    /// What a source just said about a title, kept in the library's copy of it, so the author,
    /// the tags and the cover are there the next time it is opened.
    func updateStoredManga(_ manga: Manga) {
        guard let index = library.firstIndex(where: { $0.manga.id == manga.id }) else { return }
        let merged = library[index].manga.merging(manga)
        guard merged != library[index].manga else { return }
        library[index].manga = merged
        save()
    }

    func removeFromLibrary(_ manga: Manga) {
        library.removeAll { $0.manga.id == manga.id }
        progress[manga.id] = nil
        updates[manga.id] = nil
        save()
    }

    // MARK: - Migrating

    /// Moves a title to another source: the new entry takes the old one's place in the library,
    /// with its date added and categories, and what was read carries over by chapter number once
    /// the new source's chapter list is known.
    @MainActor
    func migrate(_ manga: Manga, to replacement: Manga) {
        guard manga.id != replacement.id else { return }

        let oldEntry = library.first(where: { $0.manga.id == manga.id })
        let readNumbers = readChapterNumbers(of: manga)
        let lastRead = history.first { $0.manga.id == manga.id && readChapters.contains($0.chapter.id) }
            ?? history.first { $0.manga.id == manga.id }

        removeFromLibrary(manga)

        var entry = oldEntry ?? LibraryEntry(manga: replacement, dateAdded: Date())
        entry.manga = replacement
        entry.knownChapterNumber = nil
        entry.knownChapterDate = nil
        entry.unreadCount = nil
        entry.readNumbersToApply = readNumbers.isEmpty ? nil : readNumbers
        entry.resumeNumber = lastRead?.chapter.number
        entry.resumePage = lastRead?.page
        library.insert(entry, at: 0)

        save()
    }

    /// The chapter numbers of a title that are marked read.
    private func readChapterNumbers(of manga: Manga) -> [Double] {
        Set(history.filter { $0.manga.id == manga.id && readChapters.contains($0.chapter.id) }
            .map(\.chapter.number))
            .sorted()
    }

    /// Applies what a migrated title carried over, now that its new chapter list is in hand:
    /// the chapters read, and the chapter and page it was left on.
    @MainActor
    func applyMigratedState(_ chapters: [Chapter], manga: Manga) {
        guard !chapters.isEmpty,
              let index = library.firstIndex(where: { $0.manga.id == manga.id })
        else { return }

        var changed = false

        if let numbers = library[index].readNumbersToApply, !numbers.isEmpty {
            for chapter in chapters where numbers.contains(where: { abs($0 - chapter.number) < 0.001 }) {
                readChapters.insert(chapter.id)
            }
            library[index].readNumbersToApply = nil
            changed = true
        }

        if let number = library[index].resumeNumber,
           let chapter = chapters.min(by: { abs($0.number - number) < abs($1.number - number) }),
           abs(chapter.number - number) < 0.001 {
            // The page count of the new source's chapter is not known yet; the reader fills it
            // in as soon as it opens.
            progress[manga.id] = ReadingProgress(
                chapterURL: chapter.url,
                pageIndex: max(library[index].resumePage ?? 0, 0),
                totalPages: 0,
                updated: Date()
            )
            library[index].resumeNumber = nil
            library[index].resumePage = nil
            changed = true
        }

        if changed { save() }
    }

    // MARK: - Updates

    /// Chapters the library has not been shown yet, by manga id. Kept across launches until
    /// they are opened, the way Mihon keeps its update list.
    private(set) var updates: [String: [Chapter]] = [:]
    private(set) var isCheckingUpdates = false
    /// How many titles the running check has looked at, of `updateTotal`.
    private(set) var updateProgress = 0
    private(set) var updateTotal = 0
    private(set) var lastUpdateCheck: Date?

    var newChapterCount: Int {
        updates.values.reduce(0) { $0 + $1.count }
    }

    func newChapters(for manga: Manga) -> [Chapter] {
        updates[manga.id] ?? []
    }

    /// Whether new chapters of a title should be downloaded as the update check finds them.
    func autoDownloads(_ manga: Manga) -> Bool {
        library.first(where: { $0.manga.id == manga.id })?.autoDownload ?? false
    }

    func setAutoDownload(_ enabled: Bool, for manga: Manga) {
        guard let index = library.firstIndex(where: { $0.manga.id == manga.id }) else { return }
        library[index].autoDownload = enabled ? true : nil
        save()
    }

    /// Asks every source in the library for its chapter list and keeps what is newer than the
    /// newest chapter already seen. A title checked for the first time is only marked as seen:
    /// its whole list is not "new".
    @MainActor
    func checkForUpdates() async {
        guard !isCheckingUpdates, !library.isEmpty else { return }

        isCheckingUpdates = true
        updateProgress = 0

        let jobs: [UpdateJob] = library.compactMap { entry in
            guard let source = source(id: entry.manga.sourceID) else { return nil }
            return UpdateJob(
                id: entry.id,
                manga: entry.manga,
                source: source,
                number: entry.knownChapterNumber,
                date: entry.knownChapterDate,
                read: readChapters
            )
        }
        updateTotal = jobs.count

        let found = await withTaskGroup(of: (String, [Chapter], Chapter?, Int).self) { group in
            var next = 0
            let width = ExtensionRuntime.workerCount

            while next < min(width, jobs.count) {
                let job = jobs[next]
                next += 1
                group.addTask { await Self.inspect(job) }
            }

            var results: [(String, [Chapter], Chapter?, Int)] = []
            for await result in group {
                self.updateProgress += 1
                results.append(result)

                if next < jobs.count {
                    let job = jobs[next]
                    next += 1
                    group.addTask { await Self.inspect(job) }
                }
            }
            return results
        }

        for (id, fresh, newest, unread) in found {
            guard let index = library.firstIndex(where: { $0.id == id }) else { continue }

            if let newest {
                library[index].knownChapterNumber = newest.number
                library[index].knownChapterDate = max(
                    library[index].knownChapterDate ?? .distantPast,
                    newest.dateUpload
                )
            }

            library[index].unreadCount = unread

            // Newest first, whoever's list order the source used, and never unbounded.
            updates[id] = Array(fresh.sorted { $0.number > $1.number }.prefix(100))

            // A title set to download its new chapters gets them now, the way Mihon's
            // library does.
            if library[index].autoDownload == true, !fresh.isEmpty {
                let manga = library[index].manga
                downloads.enqueue(chapters: fresh, manga: manga)
            }
        }

        lastUpdateCheck = Date()
        isCheckingUpdates = false
        save()
    }

    /// One title to check: its source, its chapter list and what was already seen.
    private struct UpdateJob {
        let id: String
        let manga: Manga
        let source: any MangaSource
        let number: Double?
        let date: Date?
        /// The chapters already read, for the title's unread count.
        let read: Set<String>
    }

    /// Asks the source once and answers with what is new, the newest chapter of all, and how
    /// many chapters are still unread.
    private nonisolated static func inspect(
        _ job: UpdateJob
    ) async -> (String, [Chapter], Chapter?, Int) {
        guard let list = try? await job.source.chapters(for: job.manga) else {
            return (job.id, [], nil, 0)
        }

        let newest = list.max { $0.number < $1.number }
        let unread = list.reduce(0) { $0 + (job.read.contains($1.id) ? 0 : 1) }
        return (job.id, fresh(list, lastNumber: job.number, lastDate: job.date), newest, unread)
    }

    /// A chapter newer than the newest already seen: by number, or by date for the sources that
    /// number their chapters in a way numbers can't compare (-1, all the same).
    nonisolated static func fresh(
        _ chapters: [Chapter],
        lastNumber: Double?,
        lastDate: Date?
    ) -> [Chapter] {
        guard let lastNumber, let lastDate else { return [] }

        let byNumber = chapters.filter { $0.number.isFinite && $0.number > lastNumber + 0.0001 }
        if !byNumber.isEmpty { return byNumber }

        return chapters.filter { $0.dateUpload > lastDate.addingTimeInterval(60) }
    }

    /// Opens an update: the chapter leaves the list, so it is not offered again.
    func clearUpdate(_ chapter: Chapter, for manga: Manga) {
        guard updates[manga.id] != nil else { return }
        settleUpdate(for: chapter, mangaID: manga.id)
        save()
    }

    /// A chapter that has been read is no longer an update.
    private func settleUpdate(for chapter: Chapter, mangaID: String) {
        guard var list = updates[mangaID] else { return }
        list.removeAll { $0.url == chapter.url }
        updates[mangaID] = list.isEmpty ? nil : list
    }

    // MARK: - Categories

    /// The shelves the library is filed under (Mihon's categories).
    private(set) var categories: [LibraryCategory] = []

    @discardableResult
    func addCategory(named name: String) -> LibraryCategory? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let existing = categories.first(where: {
            $0.name.compare(trimmed, options: .caseInsensitive) == .orderedSame
        }) {
            return existing
        }

        let category = LibraryCategory(id: UUID().uuidString, name: trimmed)
        categories.append(category)
        save()
        return category
    }

    func renameCategory(_ category: LibraryCategory, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = categories.firstIndex(where: { $0.id == category.id })
        else { return }

        categories[index].name = trimmed
        save()
    }

    /// Removes a shelf; the titles that were on it stay in the library.
    func removeCategory(_ category: LibraryCategory) {
        categories.removeAll { $0.id == category.id }

        for index in library.indices {
            library[index].categoryIDs = library[index].categoryIDs.filter { $0 != category.id }
        }

        save()
    }

    func categoryIDs(for manga: Manga) -> [String] {
        library.first(where: { $0.manga.id == manga.id })?.categoryIDs ?? []
    }

    /// The categories a title is filed under, in the order they were made.
    func categories(of manga: Manga) -> [LibraryCategory] {
        let ids = Set(categoryIDs(for: manga))
        return categories.filter { ids.contains($0.id) }
    }

    func setCategories(_ ids: [String], for manga: Manga) {
        guard let index = library.firstIndex(where: { $0.manga.id == manga.id }) else { return }
        guard library[index].categoryIDs != ids else { return }

        library[index].categoryIDs = ids
        save()
    }

    // MARK: - History

    /// Chapters that have been opened, newest first. The list Mihon keeps of everything read.
    private(set) var history: [HistoryEntry] = []
    /// The most a history entry's manga is remembered: a long list should stay small.
    private static let historyLimit = 300

    /// Records a chapter being opened or turned: the entry moves to the top with the page it
    /// reached.
    func recordHistory(manga: Manga, chapter: Chapter, page: Int, total: Int) {
        guard total > 0 else { return }

        let entry = HistoryEntry(
            manga: manga,
            chapter: chapter,
            page: min(max(page, 0), total - 1),
            total: total,
            date: Date()
        )

        history.removeAll { $0.id == entry.id }
        history.insert(entry, at: 0)
        if history.count > Self.historyLimit {
            history.removeLast(history.count - Self.historyLimit)
        }
        save()
    }

    func removeFromHistory(_ entry: HistoryEntry) {
        history.removeAll { $0.id == entry.id }
        save()
    }

    func clearHistory() {
        guard !history.isEmpty else { return }
        history.removeAll()
        save()
    }

    // MARK: - Reading progress

    func readingProgress(for manga: Manga) -> ReadingProgress? {
        progress[manga.id]
    }

    func isRead(_ chapter: Chapter) -> Bool {
        readChapters.contains(chapter.id)
    }

    func updateProgress(manga: Manga, chapter: Chapter, page: Int, total: Int) {
        guard total > 0 else { return }
        let clamped = min(max(page, 0), total - 1)

        progress[manga.id] = ReadingProgress(
            chapterURL: chapter.url,
            pageIndex: clamped,
            totalPages: total,
            updated: Date()
        )

        if clamped >= total - 1 {
            readChapters.insert(chapter.id)
            settleUpdate(for: chapter, mangaID: manga.id)
        }

        save()
    }

    func markRead(_ chapter: Chapter, manga: Manga) {
        readChapters.insert(chapter.id)
        settleUpdate(for: chapter, mangaID: manga.id)
        save()
    }

    /// Every chapter of a title at once, as Mihon's "Mark all as read" does.
    func markAllRead(_ chapters: [Chapter], manga: Manga) {
        guard !chapters.isEmpty else { return }
        for chapter in chapters { readChapters.insert(chapter.id) }
        save()
    }

    func markUnread(_ chapter: Chapter) {
        readChapters.remove(chapter.id)
        save()
    }

    func resetProgress() {
        progress.removeAll()
        readChapters.removeAll()
        save()
    }

    // MARK: - Import

    /// Copies the picked files in off the main thread: a folder or archive of pages takes a
    /// moment to unpack and copy, and the screen stays live while it does.
    @MainActor
    func importLocal(urls: [URL]) async throws -> [Manga] {
        // Security-scoped access is taken on the thread the files were picked on and kept
        // while the background copy runs.
        let scopes = urls.map { ($0, $0.startAccessingSecurityScopedResource()) }
        defer { for (url, scoped) in scopes where scoped { url.stopAccessingSecurityScopedResource() } }

        let local = localSource
        let mangas = try await Task.detached(priority: .userInitiated) {
            try local.importURLs(urls, scoped: true)
        }.value

        for manga in mangas {
            addToLibrary(manga)
        }
        return mangas
    }

    // MARK: - Backup

    /// When a backup was last written or restored, for the screen's caption.
    private(set) var lastBackup: Date?

    /// A backup file: the library, where each title was left, the chapters read, the settings
    /// and the history. Files written under the app's old name still restore.
    struct Backup: Codable {
        var format = "Yomu backup"
        var version = 1
        var exported = Date()
        var library: [LibraryEntry] = []
        var progress: [String: ReadingProgress] = [:]
        var readChapters: Set<String> = []
        var settings = Settings()
        var history: [HistoryEntry] = []
        var categories: [LibraryCategory] = []
        /// Optional so a backup written before reading time existed still restores.
        var readingTime: [String: Double]? = nil
    }

    enum BackupError: LocalizedError {
        case notABackup

        var errorDescription: String? {
            "That file is not a Yomu backup."
        }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// The whole of what the app holds, as the text of a backup file.
    func backupData() throws -> Data {
        try Self.encoder.encode(
            Backup(
                exported: Date(),
                library: library,
                progress: progress,
                readChapters: readChapters,
                settings: settings,
                history: history,
                categories: categories,
                readingTime: readingTime.days.isEmpty ? nil : readingTime.days
            )
        )
    }

    /// Notes that a backup has just been written, for the screen's caption.
    func markBackedUp() {
        lastBackup = Date()
        save()
    }

    /// Replaces the library, progress, settings and history with what a backup holds.
    @MainActor
    func restore(from data: Data) throws {
        // Backups written under the app's old name restore too.
        let formats: Set<String> = ["Yomu backup", "MangaShelf backup"]
        guard let backup = try? Self.decoder.decode(Backup.self, from: data),
              formats.contains(backup.format)
        else { throw BackupError.notABackup }

        library = backup.library
        progress = backup.progress
        readChapters = backup.readChapters
        settings = backup.settings
        history = backup.history
        categories = backup.categories
        readingTime.restore(backup.readingTime ?? [:])
        updates = [:]
        lastBackup = Date()
        suwayomiSource.serverAddress = settings.serverURL
        save()
    }

    // MARK: - Persistence

    private struct PersistedState: Codable {
        var library: [LibraryEntry] = []
        var progress: [String: ReadingProgress] = [:]
        var readChapters: Set<String> = []
        var settings = Settings()
        /// The sample titles the app seeded into the library on first launch are gone.
        var removedSampleBooks: Bool? = nil
        /// Optional so a state file written before updates existed still loads.
        var updates: [String: [Chapter]]? = nil
        var lastUpdateCheck: Date? = nil
        var history: [HistoryEntry]? = nil
        var lastBackup: Date? = nil
        var categories: [LibraryCategory]? = nil
        var readingTime: [String: Double]? = nil
    }

    private let saveQueue = DispatchQueue(label: "Yomu.save", qos: .utility)
    private let saveLock = NSLock()
    private var pendingState: PersistedState?
    private var isSaving = false

    /// Writes the state to disk off the main thread. Saves come in bursts — every page turn
    /// saves progress, and a mode change saves the settings — so only the newest state is
    /// written: the reader never waits on the disk.
    func save() {
        suwayomiSource.serverAddress = settings.serverURL

        let state = PersistedState(
            library: library,
            progress: progress,
            readChapters: readChapters,
            settings: settings,
            removedSampleBooks: removedSampleBooks ? true : nil,
            updates: updates.isEmpty ? nil : updates,
            lastUpdateCheck: lastUpdateCheck,
            history: history.isEmpty ? nil : history,
            lastBackup: lastBackup,
            categories: categories.isEmpty ? nil : categories,
            readingTime: readingTime.days.isEmpty ? nil : readingTime.days
        )

        saveLock.lock()
        pendingState = state
        if isSaving {
            saveLock.unlock()
            return
        }
        isSaving = true
        saveLock.unlock()

        saveQueue.async { [weak self] in self?.drainSaves() }
    }

    /// Writes the newest state, then again if another one came in while it was writing.
    private func drainSaves() {
        while true {
            saveLock.lock()
            let state = pendingState
            pendingState = nil
            if state == nil { isSaving = false }
            saveLock.unlock()

            guard let state else { return }
            guard let data = try? JSONEncoder().encode(state) else { continue }
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    /// Waits for the queued writes: used when the app is about to be suspended, so the last
    /// page read and the last setting reach the disk.
    func flush() {
        saveQueue.sync {}
    }

    private func load() {
        guard
            let data = try? Data(contentsOf: stateURL),
            let state = try? JSONDecoder().decode(PersistedState.self, from: data)
        else { return }

        library = state.library
        progress = state.progress
        readChapters = state.readChapters
        settings = state.settings
        removedSampleBooks = state.removedSampleBooks ?? false
        updates = state.updates ?? [:]
        lastUpdateCheck = state.lastUpdateCheck
        history = state.history ?? []
        lastBackup = state.lastBackup
        categories = state.categories ?? []
        readingTime.restore(state.readingTime ?? [:])

        // Installs from before the sample titles were taken out drop them once.
        if !removedSampleBooks {
            removedSampleBooks = true
            removeSampleBooks()
            save()
        }
    }

    /// The app seeded four sample titles into the library on first launch: they are
    /// taken out of installs that still have them, with what was read of them.
    private func removeSampleBooks() {
        let sample = demoSource.id
        let ids = Set(library.filter { $0.manga.sourceID == sample }.map(\.manga.id))
        guard !ids.isEmpty else { return }
        library.removeAll { $0.manga.sourceID == sample }
        for id in ids {
            progress[id] = nil
            updates[id] = nil
        }
        readChapters = readChapters.filter { chapterID in
            !ids.contains { chapterID.hasPrefix($0 + "|") }
        }
        history.removeAll { ids.contains($0.manga.id) }
    }
}
