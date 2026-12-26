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
    /// False until the state file has been read: the first screen shows its placeholders
    /// until then, instead of waiting for the disk before drawing anything.
    private(set) var isLoaded = false

    private let scriptLibrary: ScriptLibrary
    let extensionStore: ExtensionStore
    let extensionRepositories: ExtensionRepositories
    let downloads: DownloadStore
    /// Titles linked to MyAnimeList or AniList, by the title's id.
    var trackerLinks: [String: TrackerLink] = [:]

    @ObservationIgnored private var trackerStore: TrackerStore?

    /// MyAnimeList and AniList sign-ins and requests, made when first looked at.
    @MainActor
    var trackers: TrackerStore {
        if let trackerStore { return trackerStore }
        let store = TrackerStore()
        trackerStore = store
        return store
    }

    /// How long the reader was open, by the day: Mihon's statistics adds it up as time read.
    let readingTime: ReadingTime
    /// The chapters and details a title last came back with: a title opens with its chapter
    /// count and list at once while the source is asked again.
    let chaptersCache: ChapterCache
    /// CBZ archives imported from Files.
    let localFiles: LocalLibrarySource
    /// Yomitan dictionaries for looking words up while reading.
    let dictionary: DictionaryStore

    /// Sources that run entirely on this device, as JavaScript files.
    private(set) var scriptedSources: [ScriptedSource] = []
    private(set) var scriptErrors: [String] = []

    /// Extensions the Tachidoku host installed (its JVM runs their own code), and the sources they
    /// provide, the way Mihon lists them on Android.
    private(set) var hostInstalled: [YomuInstalled] = []
    private(set) var hostSources: [YomuRuntimeSource] = []
    private(set) var hostError: String?

    private let directory: URL
    private let stateURL: URL
    private let hostCacheURL: URL
    private let discoveryURL: URL
    @ObservationIgnored private var stateLoadTask: Task<Void, Never>?
    @ObservationIgnored private var discoveredSources: [String: [RuntimeSourceDescriptor]] = [:]
    @ObservationIgnored private var discoveryAttempted = Set<String>()
    private(set) var discoveryRevision = 0
    private var removedSampleBooks = false
    private var removedLocalBooks = false

    // MARK: - Lifecycle

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory

        directory = base.appendingPathComponent("Tachidoku", isDirectory: true)
        Self.adoptLegacyDirectory(in: base)
        stateURL = directory.appendingPathComponent("state.json")
        hostCacheURL = directory.appendingPathComponent("host-cache.json")
        discoveryURL = directory.appendingPathComponent("extension-sources.json")
        scriptLibrary = ScriptLibrary(
            root: directory.appendingPathComponent("Scripts", isDirectory: true)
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
        chaptersCache = ChapterCache(
            root: directory.appendingPathComponent("Chapters", isDirectory: true)
        )
        localFiles = LocalLibrarySource(
            root: directory.appendingPathComponent("LocalFiles", isDirectory: true)
        )
        dictionary = DictionaryStore(
            root: directory.appendingPathComponent("Dictionaries", isDirectory: true)
        )

        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        downloads.sourceLookup = { [weak self] id in self?.source(id: id) }
        reloadScriptedSources()

        // Nothing is read on the launch thread: the first frame draws from the defaults and
        // fills in as the files are read on threads of their own.
        stateLoadTask = Task { @MainActor [weak self] in
            await self?.loadPersistedState()
        }

        // Builds that carry the extension runtime start the Tachidoku host straight away: the VM
        // boots on its own thread while the first screen draws, so the extensions and their
        // sources are ready as soon as the host can answer. The check is the C call itself,
        // so a build without the runtime makes no threads at all.
        if yomu_jvm_is_bundled() {
            Task.detached(priority: .userInitiated) {
                _ = try? await ExtensionRuntime.shared.start()
            }
        }
    }

    /// Waits for the state and the saved lists to be read: screens that look up a stored record
    /// (the repository icon addresses, for one) ask before they read.
    func waitUntilLoaded() async {
        await stateLoadTask?.value
    }

    /// Reads the state file, the imported packages and the other lists off the main thread,
    /// then puts them in place: the library and settings first, since the first screen shows
    /// them, and the updates, history and packages after it.
    @MainActor
    private func loadPersistedState() async {
        let stateURL = self.stateURL
        let hostCacheURL = self.hostCacheURL
        let readsHostCache = yomu_jvm_is_bundled()

        // The state and the host's last lists are read side by side: the shelf needs the
        // state, and the extensions and their sources come from the cache until the VM answers.
        let stateTask = Task.detached(priority: .userInitiated) {
            Self.readState(at: stateURL)
        }
        let discoveryURL = self.discoveryURL
        let discoveryTask = Task.detached(priority: .utility) {
            Self.readDiscoveredSources(at: discoveryURL)
        }
        var hostCacheTask: Task<HostCache?, Never>?
        if readsHostCache {
            hostCacheTask = Task.detached(priority: .userInitiated) {
                Self.readHostCache(at: hostCacheURL)
            }
        }
        let state = await stateTask.value

        if let state {
            library = state.library
            progress = state.progress
            readChapters = state.readChapters
            settings = state.settings
            settings.tabs = AppTab.normalized(settings.tabs)
            removedSampleBooks = state.removedSampleBooks ?? false
            removedLocalBooks = state.removedLocalBooks ?? false
            updates = state.updates ?? [:]
            lastUpdateCheck = state.lastUpdateCheck
            history = state.history ?? []
            sanitizeHistory()
            recentSearches = state.recentSearches ?? []
            lastBackup = state.lastBackup
            categories = state.categories ?? []
            readingTime.restore(state.readingTime ?? [:])
            lastAutomaticBackup = state.lastAutomaticBackup
            trackerLinks = state.trackerLinks ?? [:]
            selectedTab = Self.startingTab(for: settings, lastOpened: state.lastOpenedTab)
        }

        if state != nil {
            // Installs from before the sample titles were taken out drop them once.
            if !removedSampleBooks {
                removedSampleBooks = true
                removeSampleBooks()
                save()
            }

            // Installs from before the local-file source was taken out drop its old imports
            // once; titles imported from Files now keep their archive beside them.
            if !removedLocalBooks {
                removedLocalBooks = true
                let stale = library
                    .filter {
                        $0.manga.sourceID == LocalLibrarySource.sourceID
                            && !localFiles.contains(url: $0.manga.url)
                    }
                    .map(\.manga.id)
                if !stale.isEmpty {
                    let ids = Set(stale)
                    library.removeAll { ids.contains($0.manga.id) }
                    save()
                }
            }
        }

        downloads.parallelDownloads = settings.parallelDownloads
        applyImageSettings()
        invalidateSourceCache()

        isLoaded = true

        if let hostCache = await hostCacheTask?.value,
           hostInstalled.isEmpty, hostSources.isEmpty {
            hostInstalled = hostCache.installed
            hostSources = hostCache.sources.map { YomuRuntimeSource(info: $0) }
            invalidateSourceCache()
        }
        if yomu_jvm_is_bundled() {
            // Read the host once the cached lists are in place, so unchanged packages keep their
            // cached sources instead of being class-loaded again on every launch.
            Task { @MainActor [weak self] in
                await self?.refreshHost()
            }
        }
        // The side files are read side by side: each waits on the disk, and one after another
        // added their waits together to the first screen.
        async let extensionsLoaded: Void = extensionStore.loadIfNeeded()
        async let downloadsLoaded: Void = downloads.loadIfNeeded()
        async let readingTimeLoaded: Void = readingTime.loadIfNeeded()
        async let repositoriesLoaded: Void = extensionRepositories.loadSaved()
        async let backupsLoaded: Void = refreshAutomaticBackups()
        async let dictionaryLoaded: Void = dictionary.load()
        _ = await (
            extensionsLoaded,
            downloadsLoaded,
            readingTimeLoaded,
            repositoriesLoaded,
            backupsLoaded,
            dictionaryLoaded
        )
        if let loaded = await discoveryTask.value, !loaded.isEmpty {
            discoveredSources = loaded
            invalidateSourceCache()
        }
        warmRuntimeExtensions()
        await runScheduledBackupIfNeeded()
    }

    /// Builds each on-device extension's machine after the first screen, so the first time
    /// one of its sources is opened it does not wait for the machine to be made. Packages whose
    /// sources have not been listed yet are asked what sources they build, so a factory that
    /// hands out several (or a source with its own name and language) shows up as it is.
    @MainActor
    private func warmRuntimeExtensions() {
        let sources = runtimeSources.compactMap { source -> RuntimeSource? in
            if let runtime = source as? RuntimeSource { return runtime }
            if let combined = source as? FallbackSource { return combined.primary as? RuntimeSource }
            return nil
        }
        let pending = extensionStore.extensions.filter { item in
            guard item.hasDex, item.sourceClasses.contains(where: { !$0.isEmpty }) else { return false }
            let key = Self.discoveryKey(for: item)
            return discoveredSources[key] == nil && !discoveryAttempted.contains(key)
        }
        for item in pending { discoveryAttempted.insert(Self.discoveryKey(for: item)) }
        guard !sources.isEmpty || !pending.isEmpty else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            for source in sources { source.warmUp() }
            for item in pending {
                guard let self else { return }
                let url = self.extensionStore.packageURL(for: item)
                let found = await Task.detached(priority: .utility) {
                    RuntimeSource.discoverSources(item: item, packageURL: url)
                }.value
                let key = Self.discoveryKey(for: item)
                guard !found.isEmpty else { continue }
                self.discoveredSources[key] = found
                self.invalidateSourceCache()
                self.discoveryRevision += 1
                self.saveDiscoveredSources()
            }
        }
    }

    private static func discoveryKey(for item: InstalledExtension) -> String {
        "\(item.packageName)|\(item.versionName)|\(item.fileName)"
    }

    private static func readDiscoveredSources(
        at url: URL
    ) -> [String: [RuntimeSourceDescriptor]]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode([String: [RuntimeSourceDescriptor]].self, from: data)
    }

    private func saveDiscoveredSources() {
        let snapshot = discoveredSources
        let url = discoveryURL
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        Task.detached(priority: .utility) {
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Class-loads each installed extension on the host after the first screen, three at a
    /// time, so a library of several extensions is ready without waiting for each one in turn
    /// and without keeping every worker busy when the first source is opened.
    private func warmHostExtensions(_ packages: [String]) {
        guard !packages.isEmpty else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(1200))
            await withTaskGroup(of: Void.self) { group in
                var next = 0
                let width = 3
                while next < min(width, packages.count) {
                    let package = packages[next]
                    next += 1
                    group.addTask {
                        let _: YomuWarm? = try? await ExtensionRuntime.shared.call("warm", ["package": package])
                    }
                }
                for await _ in group {
                    guard next < packages.count else { continue }
                    let package = packages[next]
                    next += 1
                    group.addTask {
                        let _: YomuWarm? = try? await ExtensionRuntime.shared.call("warm", ["package": package])
                    }
                }
            }
        }
    }

    private nonisolated static func readState(at url: URL) -> PersistedState? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data)
        else { return nil }
        return state
    }

    /// The app was called Yomu and, before that, MangaShelf: what it kept in those folders — the
    /// library, the imported extensions, the downloads — moves into the new one the first time it opens.
    private static func adoptLegacyDirectory(in base: URL) {
        let fileManager = FileManager.default
        let current = base.appendingPathComponent("Tachidoku", isDirectory: true)
        guard !fileManager.fileExists(atPath: current.appendingPathComponent("state.json").path) else { return }
        for old in ["Yomu", "MangaShelf"] {
            let legacy = base.appendingPathComponent(old, isDirectory: true)
            guard fileManager.fileExists(atPath: legacy.path) else { continue }
            if !fileManager.fileExists(atPath: current.path) {
                try? fileManager.moveItem(at: legacy, to: current)
                continue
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
    }

    // MARK: - The Tachidoku host

    /// What the host last said it installed and offers, kept beside the state so the next
    /// launch shows the extensions and their sources at once while the VM starts.
    private struct HostCache: Codable {
        var installed: [YomuInstalled] = []
        var sources: [YomuSourceInfo] = []
    }

    private nonisolated static func readHostCache(at url: URL) -> HostCache? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let cache = try? JSONDecoder().decode(HostCache.self, from: data)
        else { return nil }
        return cache
    }

    private func saveHostCache(_ cache: HostCache) {
        let url = hostCacheURL
        Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(cache) else { return }
            try? data.write(to: url, options: .atomic)
        }
    }

    @ObservationIgnored private var hostRefresh: Task<Void, Never>?
    @ObservationIgnored private var hostRefreshID = 0

    /// Starts the Yomu host (the extensions' own code on the embedded JVM, in
    /// ExtensionRuntime/) and reads what it installed and what those extensions provide.
    /// Refreshes run one after another: one asked for while another is running reads the
    /// host after it, so a list changed by an install never flashes the old one back.
    @MainActor
    func refreshHost() async {
        guard yomu_jvm_is_bundled() else { return }
        let previous = hostRefresh
        hostRefreshID += 1
        let id = hostRefreshID
        let task = Task { @MainActor [weak self] in
            _ = await previous?.value
            guard let self else { return }
            await self.loadHost()
        }
        hostRefresh = task
        await task.value
        if hostRefreshID == id { hostRefresh = nil }
    }

    @MainActor
    private func loadHost() async {
        do {
            // Extensions and the app's web views must wear the same user agent: Cloudflare
            // ties its clearance to the browser that earned it.
            let _: String? = try? await ExtensionRuntime.shared.call(
                "setUserAgent",
                ["userAgent": extensionStore.userAgent]
            )
            let installed: YomuList<YomuInstalled> = try await ExtensionRuntime.shared.call("installed")
            let previousInstalled = hostInstalled
            let installedItems = installed.items
            hostInstalled = installedItems

            // Building an extension's sources loads its classes on the embedded VM: the slow part
            // of this list. A package whose installed build hasn't changed keeps its cached
            // sources, and the host loads that extension's classes only when its source is first
            // used. Only new or updated packages are built here.
            let packages = installedItems.map(\.packageName)
            let installedByPackage = Dictionary(
                installedItems.map { ($0.packageName, $0) },
                uniquingKeysWith: { _, latest in latest }
            )
            let previousByPackage = Dictionary(
                previousInstalled.map { ($0.packageName, $0) },
                uniquingKeysWith: { _, latest in latest }
            )
            let cachedByPackage = Dictionary(grouping: hostSources, by: \.packageName).mapValues { sources in
                sources.map(\.info)
            }
            var byPackage: [String: [YomuSourceInfo]] = [:]
            var needsLoading: [String] = []
            for package in packages {
                if let cached = cachedByPackage[package], !cached.isEmpty,
                   previousByPackage[package] == installedByPackage[package] {
                    byPackage[package] = cached
                } else {
                    needsLoading.append(package)
                }
            }

            // A package at a time lets several load side by side instead of one after another,
            // in batches of four so other calls still have workers to run on.
            for start in stride(from: 0, to: needsLoading.count, by: 4) {
                let batch = needsLoading[start..<min(start + 4, needsLoading.count)]
                await withTaskGroup(of: (String, [YomuSourceInfo]).self) { group in
                    for package in batch {
                        group.addTask {
                            let list: YomuList<YomuSourceInfo>? = try? await ExtensionRuntime.shared.call(
                                "sources",
                                ["package": package]
                            )
                            return (package, list?.items ?? [])
                        }
                    }
                    for await (package, sources) in group {
                        byPackage[package] = sources
                    }
                }
            }

            let sources = packages.flatMap { byPackage[$0] ?? [] }
            let changed = installedItems != previousInstalled
                || hostSources.count != sources.count
                || zip(hostSources, sources).contains { pair in pair.0.info != pair.1 }
            hostSources = sources.map { YomuRuntimeSource(info: $0) }
            invalidateSourceCache()
            hostError = nil
            if changed { saveHostCache(HostCache(installed: hostInstalled, sources: sources)) }
            warmHostExtensions(packages)
            Task { @MainActor [weak self] in
                await self?.installMissingInterpreterCopies()
            }
        } catch {
            hostError = error.localizedDescription
        }
    }

    /// Removes an extension the Yomu host installed, with its converted classes and the copy
    /// the interpreter reads.
    @MainActor
    func removeHostExtension(_ item: YomuInstalled) async {
        guard ExtensionRuntime.shared.isBundled else { return }
        let _: Bool? = try? await ExtensionRuntime.shared.call("uninstall", ["package": item.packageName])
        hostInstalled.removeAll { $0.packageName == item.packageName }
        if let local = extensionStore.extensions.first(where: { $0.packageName == item.packageName }) {
            extensionStore.remove(local)
        }
        await refreshHost()
    }

    /// A repository entry for an installed extension, when a repository offers a newer build.
    /// Its `versionCode` is the one the repository publishes.
    func update(for item: YomuInstalled) -> (repository: ExtensionRepositories.Repository, entry: RepositoryExtension)? {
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

    /// The params a host install takes: the entry's own addresses and the repository's key go
    /// along, so the host does not download and read the whole index again to find them.
    func hostInstallParams(
        for entry: RepositoryExtension,
        in repository: ExtensionRepositories.Repository
    ) -> [String: String] {
        // The view may have been opened before the index named the repository's key.
        let current = extensionRepositories.repositories.first { $0.id == repository.id } ?? repository
        var params = ["repo": current.urlString, "package": entry.packageName]
        if let name = current.name, !name.isEmpty { params["repoName"] = name }
        if let signingKey = current.signingKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !signingKey.isEmpty {
            params["signingKey"] = signingKey
        } else {
            // Classic Aniyomi repositories that publish no key: the user added this repository,
            // so its signer is trusted the way Mihon asks to trust a repository without one.
            params["trust"] = "true"
        }
        guard let apkURL = entry.apkURL, apkURL != entry.jarURL else { return params }

        params["apkUrl"] = apkURL.absoluteString
        params["name"] = entry.name
        params["versionName"] = entry.version
        params["versionCode"] = String(entry.versionCode)
        if let jarURL = entry.jarURL { params["jarUrl"] = jarURL.absoluteString }
        if let iconURL = entry.iconURL { params["iconUrl"] = iconURL.absoluteString }
        return params
    }

    /// Installs a repository's newer build of an extension the host already has.
    @MainActor
    func updateHostExtension(_ item: YomuInstalled) async throws {
        guard let (repository, entry) = update(for: item) else { return }

        do {
            try await installHostPackage(entry, in: repository)
        } catch {
            // An index entry can name a package the repository has since moved: read the
            // catalogue again and try the address it gives now, once.
            guard ExtensionRuntime.isMissingDownload(error) else { throw error }
            await extensionRepositories.refresh(repository)
            guard let (freshRepository, fresh) = update(for: item),
                  let freshURL = fresh.apkURL, freshURL != entry.apkURL
            else { throw error }
            try await installHostPackage(fresh, in: freshRepository)
        }
        await refreshHost()
    }

    /// Installs one repository entry: the host checks and converts it for the embedded JVM,
    /// and a manga package is also kept for the interpreter, which runs it first. The download
    /// for the interpreter starts alongside the host's so both share the wait.
    @MainActor
    func installHostPackage(
        _ entry: RepositoryExtension,
        in repository: ExtensionRepositories.Repository
    ) async throws {
        let params = hostInstallParams(for: entry, in: repository)
        let apkURL = entry.apkURL
        let download = apkURL.map { url in
            Task.detached(priority: .utility) {
                try? await Self.downloadPackage(url)
            }
        }
        do {
            let _: YomuInstalled = try await ExtensionRuntime.shared.call("install", params)
            let packageData: Data?
            if let download {
                packageData = await download.value
            } else {
                packageData = nil
            }
            if let data = packageData, let apkURL {
                let fileExtension = apkURL.pathExtension.isEmpty
                    ? "apk"
                    : apkURL.pathExtension.lowercased()
                _ = try? await extensionStore.install(data: data, fileExtension: fileExtension)
            }
        } catch {
            download?.cancel()
            throw error
        }
    }

    /// Packages whose interpreter copy was already asked for this session, and the address it
    /// was asked from: an extension installed before the interpreter had priority has only the
    /// host's copy, so its package is fetched once into the interpreter's store.
    @ObservationIgnored private var attemptedInterpreterPackages: [String: String] = [:]

    @MainActor
    func installMissingInterpreterCopies() async {
        guard ExtensionRuntime.shared.isBundled else { return }
        await extensionStore.loadIfNeeded()
        let installed = Set(extensionStore.extensions.map(\.packageName))
        for item in hostInstalled {
            guard !installed.contains(item.packageName),
                  let url = interpreterPackageURL(for: item),
                  attemptedInterpreterPackages[item.packageName] != url.absoluteString
            else { continue }
            attemptedInterpreterPackages[item.packageName] = url.absoluteString
            guard let data = try? await Self.downloadPackage(url) else { continue }
            // The extension may have been removed, or installed again, while the package downloaded.
            guard hostInstalled.contains(where: { $0.packageName == item.packageName }),
                  !extensionStore.extensions.contains(where: { $0.packageName == item.packageName })
            else { continue }
            let fileExtension = url.pathExtension.isEmpty
                ? "apk"
                : url.pathExtension.lowercased()
            _ = try? await extensionStore.install(data: data, fileExtension: fileExtension)
            invalidateSourceCache()
        }
    }

    private func interpreterPackageURL(for item: YomuInstalled) -> URL? {
        if let url = extensionRepositories.entry(for: item.packageName)?.entry.apkURL {
            return url
        }
        guard let base = item.repoBaseUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !base.isEmpty else {
            return nil
        }
        var root = base
        if !root.hasSuffix("/") { root += "/" }
        guard let rootURL = URL(string: root) else { return nil }
        let encoded = item.packageName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
            ?? item.packageName
        guard let url = URL(string: "apk/\(encoded).apk", relativeTo: rootURL)?.absoluteURL else { return nil }
        return ExtensionRepositories.contentURL(url)
    }

    private nonisolated static func downloadPackage(_ url: URL) async throws -> Data {
        let data = try await fetchPackage(url)
        if let text = String(data: data.prefix(200), encoding: .utf8),
           text.hasPrefix("version https://git-lfs.github.com/spec/v1") {
            let media = ExtensionRepositories.contentURL(url)
            if media != url { return try await fetchPackage(media) }
        }
        return data
    }

    private nonisolated static func fetchPackage(_ url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw RepositoryError.badResponse(http.statusCode)
        }
        return data
    }

    // MARK: - Sources

    var sources: [any MangaSource] {
        var items: [any MangaSource] = scriptedSources.map { $0 as any MangaSource }
        items.append(contentsOf: runtimeSources)
        let disabled = Set(settings.disabledSources)
        return items.filter { source in
            if disabled.contains(source.id) { return false }
            if let combined = source as? FallbackSource, disabled.contains(combined.fallback.id) {
                return false
            }
            return true
        }
    }

    /// Lookups and listings built once and kept until the scripts, host sources or imported
    /// packages change: a row asks for its source on every redraw, and building it each time
    /// made the interpreter packages again for nothing.
    @ObservationIgnored private var cachedRuntimeSources: [any MangaSource] = []
    @ObservationIgnored private var sourceLookup: [String: any MangaSource] = [:]
    @ObservationIgnored private var sourceCacheRevision = -1
    @ObservationIgnored private var sourceCacheDirty = true
    @ObservationIgnored private var cachedSummaries: [SourceSummary] = []
    @ObservationIgnored private var summaryCacheRepositoriesRevision = -1

    private func invalidateSourceCache() {
        sourceCacheDirty = true
    }

    private func rebuildSourceCacheIfNeeded() {
        _ = discoveryRevision
        let revision = extensionStore.revision
        guard sourceCacheDirty || sourceCacheRevision != revision else { return }
        sourceCacheDirty = false
        sourceCacheRevision = revision

        var lookup: [String: any MangaSource] = [:]
        for source in scriptedSources { lookup[source.id] = source }

        let builtIn: [any MangaSource] = [localFiles]
            + settings.servers.map { KomgaSource(account: $0) as any MangaSource }
        for source in builtIn { lookup[source.id] = source }

        // The interpreter runs each imported extension first, manga and anime alike. Where the
        // host also has a source for that package, the two become one source: the interpreter
        // answers, and the host's JVM takes over for whatever the interpreter cannot get.
        var interpreterByPackageKind: [String: [RuntimeSource]] = [:]
        var interpreterEntries: [(package: String, source: RuntimeSource)] = []
        for item in extensionStore.extensions {
            guard item.hasDex, item.sourceClasses.contains(where: { !$0.isEmpty }) else { continue }
            let descriptors: [RuntimeSourceDescriptor]
            if let found = discoveredSources[Self.discoveryKey(for: item)], !found.isEmpty {
                descriptors = found
            } else {
                descriptors = item.sourceClasses.enumerated().map { index, className in
                    RuntimeSourceDescriptor(sourceClass: className, index: 0, name: nil, language: nil)
                }
            }
            let packageURL = extensionStore.packageURL(for: item)
            for (position, descriptor) in descriptors.enumerated() {
                let source = RuntimeSource(
                    item: item,
                    packageURL: packageURL,
                    sourceClass: descriptor.sourceClass,
                    idSuffix: position == 0 ? "" : ":\(position)",
                    sourceIndex: descriptor.index,
                    nameOverride: descriptor.name,
                    languageOverride: descriptor.language
                )
                interpreterByPackageKind["\(item.packageName)|\(source.kind.rawValue)", default: []]
                    .append(source)
                interpreterEntries.append((item.packageName, source))
            }
        }

        var runtime: [any MangaSource] = []
        runtime.reserveCapacity(builtIn.count + hostSources.count + interpreterEntries.count)
        runtime.append(contentsOf: builtIn)
        var usedInterpreters = Set<String>()
        var pairingCursor: [String: Int] = [:]
        for host in hostSources {
            let key = "\(host.packageName)|\(host.kind.rawValue)"
            let interpreters = interpreterByPackageKind[key] ?? []
            let cursor = pairingCursor[key] ?? 0
            if cursor < interpreters.count {
                let interpreter = interpreters[cursor]
                pairingCursor[key] = cursor + 1
                usedInterpreters.insert(interpreter.id)
                let combined = FallbackSource(primary: interpreter, fallback: host)
                runtime.append(combined)
                lookup[combined.id] = combined
                // Titles saved under the host source's older id still open this source.
                lookup[host.id] = combined
            } else {
                runtime.append(host)
                lookup[host.id] = host
            }
        }
        for entry in interpreterEntries where !usedInterpreters.contains(entry.source.id) {
            runtime.append(entry.source)
            lookup[entry.source.id] = entry.source
        }
        cachedRuntimeSources = runtime
        sourceLookup = lookup
        cachedSummaries = []
        scheduleDiscoveryIfNeeded()
    }

    /// Lists a newly seen extension's sources in the background, so a package installed after
    /// launch still shows every source its factory builds.
    private func scheduleDiscoveryIfNeeded() {
        let pending = extensionStore.extensions.filter { item in
            guard item.hasDex, item.sourceClasses.contains(where: { !$0.isEmpty }) else { return false }
            let key = Self.discoveryKey(for: item)
            return discoveredSources[key] == nil && !discoveryAttempted.contains(key)
        }
        guard !pending.isEmpty else { return }
        for item in pending { discoveryAttempted.insert(Self.discoveryKey(for: item)) }
        let packageURLs = Dictionary(
            pending.map { ($0.id, extensionStore.packageURL(for: $0)) },
            uniquingKeysWith: { first, _ in first }
        )
        Task { @MainActor [weak self] in
            guard let self else { return }
            var updates: [String: [RuntimeSourceDescriptor]] = [:]
            for item in pending {
                guard let url = packageURLs[item.id] else { continue }
                let found = await Task.detached(priority: .utility) {
                    RuntimeSource.discoverSources(item: item, packageURL: url)
                }.value
                if !found.isEmpty { updates[Self.discoveryKey(for: item)] = found }
            }
            guard !updates.isEmpty else { return }
            for (key, found) in updates { self.discoveredSources[key] = found }
            self.invalidateSourceCache()
            self.discoveryRevision += 1
            self.saveDiscoveredSources()
        }
    }

    /// Imported extensions that run on this device: the sources the Yomu host runs (the
    /// extensions' own code on the embedded JVM) and, for packages the host doesn't have,
    /// the app's interpreter.
    var runtimeSources: [any MangaSource] {
        rebuildSourceCacheIfNeeded()
        return cachedRuntimeSources
    }

    func source(id: String) -> (any MangaSource)? {
        rebuildSourceCacheIfNeeded()
        if let found = sourceLookup[id] { return found }
        // Titles saved under an older source id prefix still open: match the host source's own id.
        if let suffix = id.split(separator: ":").last,
           let host = hostSources.first(where: { $0.sourceID == String(suffix) }) {
            return sourceLookup[host.id] ?? host
        }
        return nil
    }

    var sourceSummaries: [SourceSummary] {
        rebuildSourceCacheIfNeeded()
        let repositoriesRevision = extensionRepositories.revision
        if !cachedSummaries.isEmpty, summaryCacheRepositoriesRevision == repositoriesRevision {
            return cachedSummaries
        }
        var items: [SourceSummary] = scriptedSources.map { summary(for: $0) }
        // Local files are listed on the Extensions page instead of among the sources.
        items.append(contentsOf: cachedRuntimeSources
            .filter { $0.id != LocalLibrarySource.sourceID }
            .map { summary(for: $0) })
        cachedSummaries = items
        summaryCacheRepositoriesRevision = repositoriesRevision
        return items
    }

    /// A source as Browse lists it. An extension that doesn't say its language itself gets the
    /// one the repository lists for its package.
    private func summary(for source: any MangaSource) -> SourceSummary {
        var language = source.language
        if language.isEmpty, !source.packageName.isEmpty,
           let entry = extensionRepositories.entry(for: source.packageName)?.entry {
            language = entry.language
        }
        return SourceSummary(source: source, itemCount: 0, language: language)
    }

    // MARK: - Source icons

    /// The icon for an extension's source or row: the repository catalogue's icon (remembered
    /// across launches), or the classic icon path beside the repository it was installed from.
    func iconURL(for source: SourceSummary) -> URL? {
        iconURL(forPackage: source.packageName)
    }

    func iconURL(forPackage packageName: String, repoBaseURL: String? = nil) -> URL? {
        guard !packageName.isEmpty else { return nil }
        if let url = extensionRepositories.iconURL(for: packageName) { return url }
        let base = (repoBaseURL?.isEmpty == false ? repoBaseURL : nil)
            ?? hostInstalled.first { $0.packageName == packageName }?.repoBaseUrl
        guard let base, !base.isEmpty else { return nil }
        var root = base.trimmingCharacters(in: .whitespacesAndNewlines)
        if !root.hasSuffix("/") { root += "/" }
        guard let rootURL = URL(string: root) else { return nil }
        let encoded = packageName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? packageName
        return URL(string: "icon/\(encoded).png", relativeTo: rootURL)?.absoluteURL
    }

    /// The packages of the sources Browse lists that still have no icon address, so Browse can
    /// read the repository indices for them.
    var sourcePackagesMissingIcon: [String] {
        var missing: [String] = []
        for source in runtimeSources {
            let packageName = source.packageName
            guard !packageName.isEmpty,
                  extensionRepositories.iconURL(for: packageName) == nil,
                  !missing.contains(packageName)
            else { continue }
            missing.append(packageName)
        }
        return missing
    }

    // MARK: - On-device sources

    /// Reads the installed script sources off the main thread: compiling their JavaScript on
    /// the main thread held up the first screen.
    func reloadScriptedSources() {
        let library = scriptLibrary
        Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                library.loadAll()
            }.value
            guard let self else { return }
            scriptedSources = result.sources
            scriptErrors = result.errors
            invalidateSourceCache()
        }
    }

    func importScript(url: URL) throws -> ScriptedSource {
        let source = try scriptLibrary.install(fileURL: url)
        scriptedSources.removeAll { $0.id == source.id }
        scriptedSources.insert(source, at: 0)
        invalidateSourceCache()
        return source
    }

    func removeScript(_ source: ScriptedSource) {
        scriptLibrary.remove(source)
        scriptedSources.removeAll { $0.id == source.id }
        invalidateSourceCache()
    }

    // MARK: - Local files and servers

    /// Imports a CBZ archive from Files, adds it to the library and returns its title.
    @MainActor
    func importLocalFile(url: URL) async throws -> Manga {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let name = url.deletingPathExtension().lastPathComponent
        let source = localFiles
        let manga = try await Task.detached(priority: .userInitiated) {
            let data = try Data(contentsOf: url)
            return try source.importArchive(data: data, name: name)
        }.value
        invalidateSourceCache()
        addToLibrary(manga)
        return manga
    }

    @MainActor
    func removeLocalFile(_ manga: Manga) {
        localFiles.remove(manga)
        removeFromLibrary(manga)
        invalidateSourceCache()
    }

    func addServer(_ account: ServerAccount) {
        settings.servers.append(account)
        save()
        invalidateSourceCache()
    }

    func removeServer(_ account: ServerAccount) {
        settings.servers.removeAll { $0.id == account.id }
        save()
        invalidateSourceCache()
    }

    func isSourceDisabled(_ id: String) -> Bool {
        if settings.disabledSources.contains(id) { return true }
        if let combined = source(id: id) as? FallbackSource {
            return settings.disabledSources.contains(combined.fallback.id)
        }
        return false
    }

    func setSource(_ id: String, enabled: Bool) {
        var aliases = [id]
        if let combined = source(id: id) as? FallbackSource {
            aliases.append(combined.fallback.id)
        }
        if enabled {
            settings.disabledSources.removeAll { aliases.contains($0) }
        } else if !settings.disabledSources.contains(id) {
            settings.disabledSources.append(id)
        }
        save()
        invalidateSourceCache()
    }

    // MARK: - Library

    func isInLibrary(_ manga: Manga) -> Bool {
        library.contains { $0.manga.id == manga.id }
    }

    func addToLibrary(_ manga: Manga) {
        guard !isInLibrary(manga) else { return }
        var entry = LibraryEntry(manga: manga, dateAdded: Date())
        let defaultCategory = settings.aidoku.defaultCategory
        if !defaultCategory.isEmpty, defaultCategory != "none",
           categories.contains(where: { $0.id == defaultCategory }) {
            entry.categoryIDs = [defaultCategory]
        }
        library.insert(entry, at: 0)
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

    /// Notes how many chapters a library title has and how many of them are unread, now that
    /// its chapter list is in hand: the library's list shows both without asking again.
    func recordChapterList(_ chapters: [Chapter], for manga: Manga) {
        guard let index = library.firstIndex(where: { $0.manga.id == manga.id }) else { return }
        let count = chapters.count
        let unread = chapters.reduce(0) { $0 + (readChapters.contains($1.id) ? 0 : 1) }
        guard library[index].chapterCount != count || library[index].unreadCount != unread else { return }
        library[index].chapterCount = count
        library[index].unreadCount = unread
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

    /// Whether a title is kept at the top of the library.
    func isPinned(_ manga: Manga) -> Bool {
        library.first(where: { $0.manga.id == manga.id })?.pinned ?? false
    }

    /// Pins a title above the chosen sort order, or lets it fall back into it.
    func setPinned(_ pinned: Bool, for manga: Manga) {
        guard let index = library.firstIndex(where: { $0.manga.id == manga.id }) else { return }
        let value: Bool? = pinned ? true : nil
        guard library[index].pinned != value else { return }
        library[index].pinned = value
        save()
    }

    func togglePinned(_ manga: Manga) {
        setPinned(!isPinned(manga), for: manga)
    }

    /// Asks every source in the library for its chapter list and keeps what is newer than the
    /// newest chapter already seen. A title checked for the first time is only marked as seen:
    /// its whole list is not "new".
    @MainActor
    func checkForUpdates() async {
        guard !isCheckingUpdates, !library.isEmpty else { return }

        isCheckingUpdates = true
        updateProgress = 0
        // However the check ends — even if the screen that asked for it goes away — the
        // spinner and the pull-to-refresh release the library afterwards.
        defer { isCheckingUpdates = false }

        let jobs: [UpdateJob] = library.compactMap { entry in
            guard let source = source(id: entry.manga.sourceID) else { return nil }
            return UpdateJob(
                id: entry.id,
                manga: entry.manga,
                source: source,
                number: entry.knownChapterNumber,
                date: entry.knownChapterDate,
                read: readChapters,
                cache: chaptersCache
            )
        }
        updateTotal = jobs.count

        let found = await withTaskGroup(of: (String, [Chapter]?, Chapter?, Int?, Int?).self) { group in
            var next = 0
            let width = ExtensionRuntime.workerCount

            while next < min(width, jobs.count) {
                let job = jobs[next]
                next += 1
                group.addTask { await Self.inspect(job) }
            }

            var results: [(String, [Chapter]?, Chapter?, Int?, Int?)] = []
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

        for (id, fresh, newest, unread, total) in found {
            guard let index = library.firstIndex(where: { $0.id == id }) else { continue }
            // A check that failed says nothing about the title: what was known stays.
            guard let fresh else { continue }

            if let newest {
                library[index].knownChapterNumber = newest.number
                library[index].knownChapterDate = max(
                    library[index].knownChapterDate ?? .distantPast,
                    newest.dateUpload
                )
            }

            if let unread { library[index].unreadCount = unread }
            if let total { library[index].chapterCount = total }

            // Newest first, whoever's list order the source used, and never unbounded.
            let list = Array(fresh.sorted { $0.number > $1.number }.prefix(100))
            updates[id] = list.isEmpty ? nil : list

            // A title set to download its new chapters gets them now, the way Mihon's
            // library does.
            if library[index].autoDownload == true, !fresh.isEmpty {
                let manga = library[index].manga
                downloads.enqueue(chapters: fresh, manga: manga)
            }
        }

        lastUpdateCheck = Date()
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
        /// Where the list goes so opening the title shows it without asking again.
        let cache: ChapterCache
    }

    /// Asks the source once and answers with what is new, the newest chapter of all, how
    /// many chapters are still unread, and how many the title has in all. A failed check
    /// answers nil for all of them so what was known about the title is left alone.
    private nonisolated static func inspect(
        _ job: UpdateJob
    ) async -> (String, [Chapter]?, Chapter?, Int?, Int?) {
        guard let list = try? await job.source.chapters(for: job.manga) else {
            return (job.id, nil, nil, nil, nil)
        }
        if !list.isEmpty {
            job.cache.update(mangaID: job.id, chapters: list)
        }

        let newest = list.max { $0.number < $1.number }
        let unread = list.reduce(0) { $0 + (job.read.contains($1.id) ? 0 : 1) }
        return (job.id, fresh(list, lastNumber: job.number, lastDate: job.date), newest, unread, list.count)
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

    // MARK: - Source listings

    /// What a source's popular or latest list last answered, kept for the session so reopening a
    /// source shows its titles at once while the source is asked again.
    @ObservationIgnored private var listingCache: [String: [Manga]] = [:]
    @ObservationIgnored private var listingCacheOrder: [String] = []
    private static let listingCacheLimit = 40

    func cachedListing(for key: String) -> [Manga]? {
        listingCache[key]
    }

    func storeListing(_ mangas: [Manga], for key: String) {
        guard !mangas.isEmpty else { return }
        listingCache[key] = mangas
        listingCacheOrder.removeAll { $0 == key }
        listingCacheOrder.append(key)
        while listingCacheOrder.count > Self.listingCacheLimit {
            let oldest = listingCacheOrder.removeFirst()
            listingCache.removeValue(forKey: oldest)
        }
    }

    /// The page list a chapter answered with this session, so opening it again — or coming back
    /// to it from the next chapter — shows its pages at once instead of asking the source again.
    @ObservationIgnored private var pageCache: [String: [PageRef]] = [:]
    @ObservationIgnored private var pageCacheOrder: [String] = []
    private static let pageCacheLimit = 24

    func cachedPages(for chapter: Chapter) -> [PageRef]? {
        pageCache[chapter.id]
    }

    func storePages(_ pages: [PageRef], for chapter: Chapter) {
        guard !pages.isEmpty else { return }
        pageCache[chapter.id] = pages
        pageCacheOrder.removeAll { $0 == chapter.id }
        pageCacheOrder.append(chapter.id)
        while pageCacheOrder.count > Self.pageCacheLimit {
            let oldest = pageCacheOrder.removeFirst()
            pageCache.removeValue(forKey: oldest)
        }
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

    /// Removes every chapter of a title from the history, as Aidoku's remove-all does.
    func removeMangaFromHistory(_ manga: Manga) {
        history.removeAll { $0.manga.id == manga.id }
        save()
    }

    func clearHistory() {
        guard !history.isEmpty else { return }
        history.removeAll()
        save()
    }

    /// Keeps the history to one entry per chapter, newest first, and within its limit: a state
    /// or backup file written by an older build can carry duplicates, which would break lists
    /// that identify rows by chapter.
    private func sanitizeHistory() {
        var seen = Set<String>()
        var cleaned: [HistoryEntry] = []
        for entry in history.sorted(by: { $0.date > $1.date }) {
            guard seen.insert(entry.id).inserted else { continue }
            cleaned.append(entry)
            if cleaned.count >= Self.historyLimit { break }
        }
        history = cleaned
    }

    // MARK: - Recent searches

    /// The last searches made in Browse, newest first, offered when a search field is tapped.
    private(set) var recentSearches: [String] = []
    private static let recentSearchLimit = 20

    /// Keeps a search at the top of the list, replacing an older copy of the same text.
    func recordSearch(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        recentSearches.removeAll {
            $0.compare(trimmed, options: .caseInsensitive) == .orderedSame
        }
        recentSearches.insert(trimmed, at: 0)
        if recentSearches.count > Self.recentSearchLimit {
            recentSearches.removeLast(recentSearches.count - Self.recentSearchLimit)
        }
        save()
    }

    func removeRecentSearch(_ query: String) {
        recentSearches.removeAll {
            $0.compare(query, options: .caseInsensitive) == .orderedSame
        }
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
            if readChapters.insert(chapter.id).inserted {
                adjustUnreadCount(for: manga.id, by: -1)
                syncTracker(mangaID: manga.id, chapterNumber: chapter.number)
            }
            settleUpdate(for: chapter, mangaID: manga.id)
        }

        save()
    }

    func markRead(_ chapter: Chapter, manga: Manga) {
        if readChapters.insert(chapter.id).inserted {
            adjustUnreadCount(for: manga.id, by: -1)
            syncTracker(mangaID: manga.id, chapterNumber: chapter.number)
        }
        if settings.aidoku.deleteDownloadAfterReading {
            downloads.remove(key: chapter.id)
        }
        settleUpdate(for: chapter, mangaID: manga.id)
        save()
    }

    // MARK: - Settings actions

    /// Clears the tracker links kept for titles, as the settings page's Clear Tracked Manga does.
    func clearTrackedManga() {
        trackerLinks.removeAll()
        save()
    }

    /// Clears the images kept on disk and the network cache.
    @MainActor
    func clearNetworkCache() async {
        await Task.detached(priority: .userInitiated) {
            ImageStore.shared.clear()
        }.value
        URLCache.shared.removeAllCachedResponses()
        HTTPCookieStorage.shared.removeCookies(since: .distantPast)
    }

    /// Takes the history entries whose titles are no longer in the library.
    func clearHistoryExcludingLibrary() {
        let ids = Set(library.map(\.manga.id))
        history.removeAll { !ids.contains($0.manga.id) }
        save()
    }

    /// Returns every setting to its default, keeping the library and reading progress.
    func resetSettings() {
        settings = Settings()
        downloads.parallelDownloads = settings.parallelDownloads
        invalidateSourceCache()
        save()
    }

    /// Clears the library, history and settings, as the settings page's reset does.
    func resetAll() {
        library.removeAll()
        progress.removeAll()
        readChapters.removeAll()
        history.removeAll()
        recentSearches.removeAll()
        categories.removeAll()
        updates.removeAll()
        trackerLinks.removeAll()
        readingTime.restore([:])
        settings = Settings()
        downloads.parallelDownloads = settings.parallelDownloads
        invalidateSourceCache()
        save()
    }

    /// Keeps the count the library list and its unread filter show in step as chapters are
    /// marked read or unread, without asking the source again.
    private func adjustUnreadCount(for mangaID: String, by delta: Int) {
        guard let index = library.firstIndex(where: { $0.manga.id == mangaID }),
              let unread = library[index].unreadCount
        else { return }
        var updated = max(unread + delta, 0)
        if let count = library[index].chapterCount {
            updated = min(updated, count)
        }
        guard updated != unread else { return }
        library[index].unreadCount = updated
    }

    /// Every chapter of a title at once, as Mihon's "Mark all as read" does.
    func markAllRead(_ chapters: [Chapter], manga: Manga) {
        guard !chapters.isEmpty else { return }
        var newlyRead: [Chapter] = []
        for chapter in chapters {
            if readChapters.insert(chapter.id).inserted { newlyRead.append(chapter) }
            settleUpdate(for: chapter, mangaID: manga.id)
        }
        if !newlyRead.isEmpty {
            adjustUnreadCount(for: manga.id, by: -newlyRead.count)
            if let highest = newlyRead
                .filter({ TrackerLink.chapterProgress($0.number) != nil })
                .map(\.number)
                .max() {
                syncTracker(mangaID: manga.id, chapterNumber: highest)
            }
        }
        save()
    }

    func markUnread(_ chapter: Chapter) {
        guard readChapters.remove(chapter.id) != nil else { return }
        adjustUnreadCount(for: chapter.mangaID, by: 1)
        save()
    }

    func resetProgress() {
        progress.removeAll()
        readChapters.removeAll()
        for index in library.indices {
            if let count = library[index].chapterCount {
                library[index].unreadCount = count
            }
        }
        save()
    }

    // MARK: - Tracking

    func trackerLink(for manga: Manga, service: TrackerService) -> TrackerLink? {
        guard let link = trackerLinks[manga.id], link.service == service else { return nil }
        return link
    }

    /// Whether a title is tracked as a manga or an anime, by the kind of source it comes from.
    func trackerMedia(for manga: Manga) -> TrackerMedia {
        source(id: manga.sourceID)?.kind == .anime ? .anime : .manga
    }

    @MainActor
    func linkTracker(manga: Manga, service: TrackerService, result: TrackerSearchResult) async throws {
        let link = try await trackers.fetchLink(
            entryID: result.id,
            on: service,
            media: trackerMedia(for: manga)
        )
        trackerLinks[manga.id] = link
        save()
    }

    @MainActor
    func refreshTrackerLink(for manga: Manga, service: TrackerService) async throws {
        guard let link = trackerLink(for: manga, service: service) else { return }
        let updated = try await trackers.refresh(link)
        trackerLinks[manga.id] = updated
        save()
    }

    /// Pulls the linked entry's current score and progress as a title's page opens.
    @MainActor
    func refreshTrackerLinks(for manga: Manga) async {
        guard let link = trackerLinks[manga.id], trackers.isSignedIn(link.service) else { return }
        guard let updated = try? await trackers.refresh(link) else { return }
        guard let current = trackerLinks[manga.id],
              current.service == link.service,
              current.entryID == link.entryID
        else { return }
        trackerLinks[manga.id] = updated
        save()
    }

    @MainActor
    func unlinkTracker(for manga: Manga, service: TrackerService) {
        guard trackerLinks[manga.id]?.service == service else { return }
        trackerLinks.removeValue(forKey: manga.id)
        save()
    }

    @MainActor
    func signOutTracker(_ service: TrackerService) {
        trackers.signOut(of: service)
        trackerLinks = trackerLinks.filter { $0.value.service != service }
        save()
    }

    /// Sends a chapter that has just been read to the service the title is linked to.
    private func syncTracker(mangaID: String, chapterNumber: Double) {
        guard let link = trackerLinks[mangaID],
              let progress = TrackerLink.chapterProgress(chapterNumber)
        else { return }
        Task { @MainActor in
            guard trackers.isSignedIn(link.service) else { return }
            guard let updated = try? await trackers.sendProgress(progress, link: link) else { return }
            guard let current = trackerLinks[mangaID],
                  current.service == link.service,
                  current.entryID == link.entryID
            else { return }
            trackerLinks[mangaID] = updated
            save()
        }
    }

    // MARK: - Backup

    /// When a backup was last written or restored, for the screen's caption.
    private(set) var lastBackup: Date?

    /// A backup file: the library, where each title was left, the chapters read, the settings
    /// and the history. Files written under the app's old name still restore.
    struct Backup: Codable {
        var format = "Tachidoku backup"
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
        /// Optional so a backup written before tracking existed still restores.
        var trackerLinks: [String: TrackerLink]? = nil
    }

    enum BackupError: LocalizedError {
        case notABackup

        var errorDescription: String? {
            "That file is not a Tachidoku backup."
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
        try Self.encoder.encode(backupSnapshot(exported: Date()))
    }

    /// The backup encoded on a thread of its own, so exporting a large library does not hold
    /// up the screen that asked for it.
    func exportBackupData() async throws -> Data {
        let snapshot = backupSnapshot(exported: Date())
        return try await Task.detached(priority: .userInitiated) {
            try Self.encoder.encode(snapshot)
        }.value
    }

    /// The whole of what the app holds as a backup value, ready to encode on any thread.
    private func backupSnapshot(exported: Date = Date()) -> Backup {
        Backup(
            exported: exported,
            library: library,
            progress: progress,
            readChapters: readChapters,
            settings: settings,
            history: history,
            categories: categories,
            readingTime: readingTime.days.isEmpty ? nil : readingTime.days,
            trackerLinks: trackerLinks.isEmpty ? nil : trackerLinks
        )
    }

    /// Notes that a backup has just been written, for the screen's caption.
    func markBackedUp() {
        lastBackup = Date()
        save()
    }

    // MARK: - Automatic backups

    /// One backup the app wrote on its schedule into its own folder.
    struct AutomaticBackup: Identifiable, Hashable, Sendable {
        let url: URL
        let date: Date
        let size: Int64

        var id: String { url.path }
    }

    private(set) var automaticBackups: [AutomaticBackup] = []
    private var lastAutomaticBackup: Date?
    private static let automaticBackupLimit = 5

    private var automaticBackupDirectory: URL {
        directory.appendingPathComponent("Backups", isDirectory: true)
    }

    /// Refreshes the list of automatic backups from the app's folder.
    @MainActor
    func refreshAutomaticBackups() async {
        let directory = automaticBackupDirectory
        automaticBackups = await Task.detached(priority: .utility) {
            Self.automaticBackupFiles(in: directory)
        }.value
    }

    /// Writes a backup when the chosen interval has passed since the last one. The app can't
    /// run in the background, so this is asked as it opens and as it comes back to the front.
    @MainActor
    func runScheduledBackupIfNeeded(now: Date = Date()) async {
        guard isLoaded, let interval = settings.backupSchedule.interval else { return }
        if let last = lastAutomaticBackup, now.timeIntervalSince(last) < interval { return }
        var snapshot = backupSnapshot(exported: now)
        if !settings.aidoku.autoBackupLibraryEntries { snapshot.library = [] }
        if !settings.aidoku.autoBackupChapters {
            snapshot.progress = [:]
            snapshot.readChapters = []
        }
        if !settings.aidoku.autoBackupTracking { snapshot.trackerLinks = nil }
        if !settings.aidoku.autoBackupHistory { snapshot.history = [] }
        if !settings.aidoku.autoBackupCategories { snapshot.categories = [] }
        if !settings.aidoku.autoBackupReadingSessions { snapshot.readingTime = nil }
        if !settings.aidoku.autoBackupSettings { snapshot.settings = Settings() }

        let directory = automaticBackupDirectory
        let url = directory.appendingPathComponent("Tachidoku auto \(Int(now.timeIntervalSince1970)).json")
        let backups = await Task.detached(priority: .utility) { () -> [AutomaticBackup]? in
            guard let data = try? Self.encoder.encode(snapshot) else { return nil }
            let manager = FileManager.default
            try? manager.createDirectory(at: directory, withIntermediateDirectories: true)
            guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
            let list = Self.automaticBackupFiles(in: directory)
            for old in list.dropFirst(Self.automaticBackupLimit) {
                try? manager.removeItem(at: old.url)
            }
            return Array(list.prefix(Self.automaticBackupLimit))
        }.value
        guard let backups else { return }

        automaticBackups = backups
        lastAutomaticBackup = now
        save()
    }

    /// Deletes one automatic backup from the app's folder.
    func removeAutomaticBackup(_ backup: AutomaticBackup) {
        automaticBackups.removeAll { $0.id == backup.id }
        let url = backup.url
        Task.detached(priority: .utility) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private nonisolated static func automaticBackupFiles(in directory: URL) -> [AutomaticBackup] {
        let manager = FileManager.default
        guard let urls = try? manager.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        return urls
            .filter { $0.pathExtension.lowercased() == "json" }
            .compactMap { url -> AutomaticBackup? in
                guard let values = try? url.resourceValues(
                    forKeys: [.contentModificationDateKey, .fileSizeKey]
                ) else { return nil }
                return AutomaticBackup(
                    url: url,
                    date: values.contentModificationDate ?? .distantPast,
                    size: Int64(values.fileSize ?? 0)
                )
            }
            .sorted { $0.date > $1.date }
    }

    /// Replaces the library, progress, settings and history with what a backup holds.
    @MainActor
    func restore(from data: Data) throws {
        // Backups written under the app's old name restore too.
        let formats: Set<String> = ["Tachidoku backup", "Yomu backup", "MangaShelf backup"]
        guard let backup = try? Self.decoder.decode(Backup.self, from: data),
              formats.contains(backup.format)
        else { throw BackupError.notABackup }
        apply(backup)
    }

    /// Replaces what the app holds with a backup, decoded on a thread of its own first so a
    /// large file does not pause the screen while it is read.
    @MainActor
    func restoreFromBackupData(_ data: Data) async throws {
        let formats: Set<String> = ["Tachidoku backup", "Yomu backup", "MangaShelf backup"]
        let backup = try await Task.detached(priority: .userInitiated) { () throws -> Backup in
            guard let backup = try? Self.decoder.decode(Backup.self, from: data),
                  formats.contains(backup.format)
            else { throw BackupError.notABackup }
            return backup
        }.value
        apply(backup)
    }

    @MainActor
    private func apply(_ backup: Backup) {
        library = backup.library
        progress = backup.progress
        readChapters = backup.readChapters
        settings = backup.settings
        history = backup.history
        sanitizeHistory()
        categories = backup.categories
        readingTime.restore(backup.readingTime ?? [:])
        trackerLinks = backup.trackerLinks ?? [:]
        updates = [:]
        // Backups written while the sample shelf existed can name titles it seeded; a local
        // title whose archive is not in this install is dropped too.
        removeBooks(from: "demo")
        let missingLocal = Set(
            library
                .filter {
                    $0.manga.sourceID == LocalLibrarySource.sourceID
                        && !localFiles.contains(url: $0.manga.url)
                }
                .map(\.manga.id)
        )
        if !missingLocal.isEmpty {
            library.removeAll { missingLocal.contains($0.manga.id) }
        }
        downloads.parallelDownloads = settings.parallelDownloads
        invalidateSourceCache()
        lastBackup = Date()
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
        /// The local-file imports an earlier build kept in the library are gone.
        var removedLocalBooks: Bool? = nil
        /// Optional so a state file written before updates existed still loads.
        var updates: [String: [Chapter]]? = nil
        var lastUpdateCheck: Date? = nil
        var history: [HistoryEntry]? = nil
        var recentSearches: [String]? = nil
        var lastBackup: Date? = nil
        var lastAutomaticBackup: Date? = nil
        var categories: [LibraryCategory]? = nil
        var readingTime: [String: Double]? = nil
        var trackerLinks: [String: TrackerLink]? = nil
        var lastOpenedTab: AppTab? = nil
    }

    /// The tab the app opens with: the chosen default when it is shown, else the last tab
    /// left open, else the first tab in the bar.
    private static func startingTab(for settings: Settings, lastOpened: AppTab?) -> AppTab {
        let tabs = AppTab.normalized(settings.tabs)
        if let chosen = settings.defaultTab.tab, tabs.contains(chosen) {
            return chosen
        }
        if settings.defaultTab == .lastOpened, let lastOpened, tabs.contains(lastOpened) {
            return lastOpened
        }
        return tabs.first ?? .library
    }

    private let saveQueue = DispatchQueue(label: "Yomu.save", qos: .utility)
    private let saveCondition = NSCondition()
    private var pendingState: PersistedState?
    private var isSaving = false
    private var flushRequested = false
    private var lastSaveAt = Date.distantPast
    /// How close together state writes may land while something changes quickly, as scrolling a
    /// webtoon does: the newest state always wins, and page turns never wait on the disk.
    private static let minimumSaveInterval: TimeInterval = 0.4
    private let saveEncoder = JSONEncoder()

    /// Writes the state to disk off the main thread. Saves come in bursts — every page turn
    /// saves progress, and a mode change saves the settings — so only the newest state is
    /// written, at most a few times a second: the reader never waits on the disk.
    /// Passes the reader's image processing choices to the store that decodes pages.
    private func applyImageSettings() {
        ImageStore.shared.configurePages(
            ImageStore.PageProcessing(
                downsample: settings.aidoku.downsampleImages,
                upscale: settings.aidoku.upscaleImages,
                upscaleMaxHeight: CGFloat(settings.aidoku.upscaleMaxHeight),
                upscaleQuality: settings.aidoku.upscaleQuality
            )
        )
    }

    func save() {
        downloads.parallelDownloads = settings.parallelDownloads
        applyImageSettings()
        let state = PersistedState(
            library: library,
            progress: progress,
            readChapters: readChapters,
            settings: settings,
            removedSampleBooks: removedSampleBooks ? true : nil,
            removedLocalBooks: removedLocalBooks ? true : nil,
            updates: updates.isEmpty ? nil : updates,
            lastUpdateCheck: lastUpdateCheck,
            history: history.isEmpty ? nil : history,
            recentSearches: recentSearches.isEmpty ? nil : recentSearches,
            lastBackup: lastBackup,
            lastAutomaticBackup: lastAutomaticBackup,
            categories: categories.isEmpty ? nil : categories,
            readingTime: readingTime.days.isEmpty ? nil : readingTime.days,
            trackerLinks: trackerLinks.isEmpty ? nil : trackerLinks,
            lastOpenedTab: selectedTab
        )

        saveCondition.lock()
        pendingState = state
        if isSaving {
            saveCondition.unlock()
            return
        }
        isSaving = true
        saveCondition.unlock()

        saveQueue.async { [weak self] in self?.drainSaves() }
    }

    /// Writes the newest state, then again if another one came in while it was writing. Waiting
    /// between writes lets the page turns of a quick scroll share one write.
    private func drainSaves() {
        saveCondition.lock()
        while true {
            guard let state = pendingState else {
                isSaving = false
                saveCondition.unlock()
                return
            }
            let wait = Self.minimumSaveInterval - Date().timeIntervalSince(lastSaveAt)
            if wait > 0, !flushRequested {
                _ = saveCondition.wait(until: Date().addingTimeInterval(wait))
                continue
            }
            pendingState = nil
            flushRequested = false
            saveCondition.unlock()

            if let data = try? saveEncoder.encode(state) {
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try? data.write(to: stateURL, options: .atomic)
            }

            saveCondition.lock()
            lastSaveAt = Date()
        }
    }

    /// Waits for the queued writes: used when the app is about to be suspended, so the last
    /// page read and the last setting reach the disk.
    func flush() {
        saveCondition.lock()
        if pendingState != nil || isSaving {
            flushRequested = true
            saveCondition.broadcast()
        }
        saveCondition.unlock()
        saveQueue.sync {}
    }

    /// The app seeded four sample titles into the library on first launch: they are
    /// taken out of installs that still have them, with what was read of them.
    private func removeSampleBooks() {
        removeBooks(from: "demo")
    }

    /// The local-file source is gone: its imports leave the library with what was read of
    /// them, and the folder they were copied into is removed.
    private func removeLocalBooks() {
        removeBooks(from: LocalLibrarySource.sourceID)
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("Local", isDirectory: true))
    }

    /// Takes a source's titles out of the library, with what was read of them.
    private func removeBooks(from source: String) {
        let ids = Set(library.filter { $0.manga.sourceID == source }.map(\.manga.id))
        guard !ids.isEmpty else { return }
        library.removeAll { $0.manga.sourceID == source }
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
