//
//  AppStore.swift
//  MangaShelf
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
    private var didSeed = false

    // MARK: - Lifecycle

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory

        directory = base.appendingPathComponent("MangaShelf", isDirectory: true)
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

        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        load()
        seedIfNeeded()
        suwayomiSource.serverAddress = settings.serverURL
        reloadScriptedSources()

        downloads.sourceLookup = { [weak self] id in self?.source(id: id) }

        // Builds that carry the extension runtime start the Nobu host now, so Browse lists the
        // sources of the extensions it installed.
        if ExtensionRuntime.shared.isBundled {
            Task { [weak self] in await self?.refreshHost() }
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

    func reloadScriptedSources() {
        let result = scriptLibrary.loadAll()
        scriptedSources = result.sources
        scriptErrors = result.errors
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

    func removeFromLibrary(_ manga: Manga) {
        library.removeAll { $0.manga.id == manga.id }
        progress[manga.id] = nil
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
        }

        save()
    }

    func markRead(_ chapter: Chapter, manga: Manga) {
        readChapters.insert(chapter.id)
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

    func importLocal(urls: [URL]) throws -> [Manga] {
        let mangas = try localSource.importURLs(urls)
        for manga in mangas {
            addToLibrary(manga)
        }
        return mangas
    }

    // MARK: - Persistence

    private struct PersistedState: Codable {
        var library: [LibraryEntry] = []
        var progress: [String: ReadingProgress] = [:]
        var readChapters: Set<String> = []
        var settings = Settings()
        var didSeed = false
    }

    private let saveQueue = DispatchQueue(label: "MangaShelf.save", qos: .utility)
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
            didSeed: didSeed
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
        didSeed = state.didSeed
    }

    /// A first launch should not land on an empty shelf.
    private func seedIfNeeded() {
        guard !didSeed else { return }
        didSeed = true

        for manga in DemoSource.allMangas.prefix(4) {
            library.append(LibraryEntry(manga: manga, dateAdded: Date()))
        }

        save()
    }
}
