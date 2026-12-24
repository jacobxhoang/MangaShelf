//
//  RuntimeSource.swift
//  Yomu
//
//  An imported Mihon extension as a source of its own: the app's popular,
//  search, chapters and pages all go through the interpreter, which runs the
//  extension's own bytecode on this device.
//

import Foundation

final class RuntimeSource: MangaSource {
    let id: String
    let name: String
    let summary = ""
    let symbol = "shippingbox"
    let packageName: String

    private let packageURL: URL
    private let sourceClass: String

    init(item: InstalledExtension, packageURL: URL) {
        id = "runtime:\(item.packageName)"
        name = item.displayName
        packageName = item.packageName
        self.packageURL = packageURL
        self.sourceClass = item.sourceClasses.first ?? "keiyoushi.source.Generated"
    }

    // MARK: - MangaSource

    func popular() async throws -> [Manga] {
        try await perform { vm, source in
            let outcome = try vm.call(
                method: "getPopularManga",
                descriptor: "(ILkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [.int(1), .object(0)]
            )
            return Self.mangas(from: outcome, vm: vm, sourceID: self.id)
        }
    }

    func search(_ query: String) async throws -> [Manga] {
        try await search(query, filters: [])
    }

    func search(_ query: String, filters: [SourceFilter]) async throws -> [Manga] {
        try await perform { vm, source in
            let filterList = Self.filtersHandle(vm: vm, source: source)
            if !filters.isEmpty {
                vm.applySourceFilters(filters, to: filterList)
            }
            let outcome = try vm.call(
                method: "getSearchManga",
                descriptor: "(ILjava/lang/String;Leu/kanade/tachiyomi/source/model/FilterList;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [
                    .int(1),
                    .object(vm.stringHandle(query)),
                    .object(filterList),
                    .object(0),
                ]
            )
            return Self.mangas(from: outcome, vm: vm, sourceID: self.id)
        }
    }

    /// The source's own search filters, for the sheet above its results.
    func filters() async throws -> [SourceFilter] {
        try await perform { vm, source in
            vm.filterRows(from: Self.filtersHandle(vm: vm, source: source))
        }
    }

    func details(for manga: Manga) async throws -> Manga {
        try await perform { vm, source in
            let mangaHandle = Self.handle(for: manga, vm: vm)

            // fetchDetails = true, fetchChapters = false: the title page on the site, which
            // carries the author, artist, tags and description a listing leaves out.
            let outcome = try vm.call(
                method: "getMangaUpdate",
                descriptor: "(Leu/kanade/tachiyomi/source/model/SManga;Ljava/util/List;ZZLkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [
                    .object(mangaHandle),
                    .object(vm.listHandle([])),
                    .int(1),
                    .int(0),
                    .object(0),
                ]
            )

            guard case .object(let updateHandle) = outcome.value,
                  let update = vm.payload(at: updateHandle, as: NativeMangaUpdate.self),
                  let fresh = Self.manga(from: update.manga, vm: vm, sourceID: self.id)
            else { return manga }

            return manga.merging(fresh)
        }
    }

    func chapters(for manga: Manga) async throws -> [Chapter] {
        try await perform { vm, source in
            let mangaHandle = Self.handle(for: manga, vm: vm)

            let outcome = try vm.call(
                method: "getMangaUpdate",
                descriptor: "(Leu/kanade/tachiyomi/source/model/SManga;Ljava/util/List;ZZLkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [
                    .object(mangaHandle),
                    .object(vm.listHandle([])),
                    .int(0),
                    .int(1),
                    .object(0),
                ]
            )
            return Self.chapters(from: outcome, vm: vm, mangaID: manga.id, title: manga.title)
        }
    }

    func pages(for chapter: Chapter, in manga: Manga) async throws -> [PageRef] {
        try await perform { vm, source in
            let chapterHandle = vm.allocateForeign(
                "eu.kanade.tachiyomi.source.model.SChapter",
                NativeChapter()
            )
            if let payload = vm.payload(at: chapterHandle, as: NativeChapter.self) {
                payload.url = vm.stringHandle(chapter.url)
                payload.name = vm.stringHandle(chapter.name)
                // The whole chapter goes along, as Mihon hands it over: Guya-based sources
                // pick a scanlation group's pages by its scanlator.
                payload.chapterNumber = Float(chapter.number)
                payload.dateUpload = Int64(chapter.dateUpload.timeIntervalSince1970 * 1000)
                if let scanlator = chapter.scanlator, !scanlator.isEmpty {
                    payload.scanlator = vm.stringHandle(scanlator)
                }
                if let memo = chapter.memo, !memo.isEmpty {
                    payload.memo = (try? vm.jsonHandle(fromText: memo)) ?? 0
                }
            }

            let outcome = try vm.call(
                method: "getPageList",
                descriptor: "(Leu/kanade/tachiyomi/source/model/SChapter;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [.object(chapterHandle), .object(0)]
            )
            let base = (try? vm.call(
                method: "getBaseUrl",
                descriptor: "()Ljava/lang/String;",
                on: source
            )).flatMap { outcome -> String? in
                if case .object(let handle) = outcome.value { return vm.string(at: handle) }
                return nil
            }
            return Self.pages(
                from: outcome,
                vm: vm,
                chapterID: chapter.id,
                baseURL: base
            )
        }
    }

    // MARK: - Running the package

    /// A package read once: its DEX and the archive its assets come from. Both are plain
    /// data, so every call reuses them instead of reading and unpacking the package again.
    private struct Package {
        let dex: DexFile
        let archive: ZipArchive
    }

    private struct LoadedPackage {
        let size: Int
        let modified: Date?
        let package: Package
    }

    private static let packageLock = NSLock()
    private static var packages: [String: (size: Int, modified: Date?, package: Package)] = [:]

    /// The package's DEX and archive, read the first time and again only when the file changed
    /// (an extension was updated). Its size and date are read in the same go, so a call stats
    /// the file once.
    private static func loadedPackage(at url: URL) throws -> LoadedPackage {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        let modified = attributes[.modificationDate] as? Date

        packageLock.lock()
        let cached = packages[url.path]
        packageLock.unlock()
        if let cached, cached.size == size, cached.modified == modified {
            return LoadedPackage(size: size, modified: modified, package: cached.package)
        }

        let data = try Data(contentsOf: url)
        let archive = try ZipArchive(data: data)

        guard let dexName = archive.names
            .filter({ $0.hasPrefix("classes") && $0.hasSuffix(".dex") })
            .sorted()
            .first
        else { throw DexError.notDex }

        let dex = try DexFile(data: archive.data(forName: dexName))
        let package = Package(dex: dex, archive: archive)

        packageLock.lock()
        packages[url.path] = (size, modified, package)
        packageLock.unlock()
        return LoadedPackage(size: size, modified: modified, package: package)
    }

    /// A machine and its source, kept between calls: the extension is built once
    /// and its setup runs once, and every call after that reuses it.
    private final class Session {
        let vm: VirtualMachine
        let source: UInt32
        /// A machine is not thread-safe: one call on a source waits for the one
        /// before it.
        let lock = NSRecursiveLock()

        init(vm: VirtualMachine, source: UInt32) {
            self.vm = vm
            self.source = source
        }
    }

    private struct SessionEntry {
        let size: Int
        let modified: Date?
        let sessions: [Session]
    }

    /// How many machines one source keeps: enough for the calls it makes at the
    /// same time (a title's details and its chapters open together), no more.
    private static let sessionLimit = 4

    private static let sessionLock = NSLock()
    private static var sessions: [String: SessionEntry] = [:]

    private func perform<T>(
        _ body: @escaping (VirtualMachine, UInt32) throws -> T
    ) async throws -> T {
        let url = packageURL
        let className = sourceClass
        let key = url.path + "#" + className

        return try await Task.detached(priority: .userInitiated) {
            let loaded = try Self.loadedPackage(at: url)
            let session = try Self.acquire(
                key: key,
                url: url,
                className: className,
                package: loaded.package,
                size: loaded.size,
                modified: loaded.modified
            )
            defer { session.lock.unlock() }
            session.vm.startCall()
            return try body(session.vm, session.source)
        }.value
    }

    /// Builds the package's machine and its source ahead of the first call, in the background,
    /// so opening the extension does not wait for them.
    nonisolated func warmUp() {
        let url = packageURL
        let className = sourceClass
        let key = url.path + "#" + className
        Task.detached(priority: .utility) {
            guard let loaded = try? Self.loadedPackage(at: url) else { return }
            if let session = try? Self.acquire(
                key: key,
                url: url,
                className: className,
                package: loaded.package,
                size: loaded.size,
                modified: loaded.modified
            ) {
                session.lock.unlock()
            }
        }
    }

    /// A machine and source for a package, ready for one call. The first call
    /// builds it and its setup runs once; the calls that follow take a machine
    /// kept from before. A machine is not thread-safe, so a call at the same
    /// time as another on the same source gets a machine of its own.
    private static func acquire(
        key: String,
        url: URL,
        className: String,
        package: Package,
        size: Int,
        modified: Date?
    ) throws -> Session {
        sessionLock.lock()
        if let entry = sessions[key], entry.size == size, entry.modified == modified {
            for session in entry.sessions where session.lock.try() {
                sessionLock.unlock()
                return session
            }
            if entry.sessions.count >= sessionLimit, let busy = entry.sessions.first {
                // Every machine is busy: wait for one outside the global lock, so other
                // sources are not held up while this one's machine finishes.
                sessionLock.unlock()
                busy.lock.lock()
                return busy
            }
        }
        sessionLock.unlock()

        // Built outside the lock: making a machine and running its setup is slow, and
        // other sources' calls must not queue behind it.
        let session = try make(url: url, className: className, package: package)
        session.lock.lock()
        sessionLock.lock()
        let existing = sessions[key]
        let kept = existing?.size == size && existing?.modified == modified ? existing!.sessions : []
        if kept.count < sessionLimit {
            sessions[key] = SessionEntry(size: size, modified: modified, sessions: kept + [session])
        }
        sessionLock.unlock()
        return session
    }

    /// Builds a machine and its source: the extension's setup runs here, once.
    private static func make(url: URL, className: String, package: Package) throws -> Session {
        let vm = VirtualMachine(dex: package.dex)
        vm.resources = { name in try? package.archive.data(forName: name) }
        vm.webUserAgent = browserUserAgent
        vm.webChallenge = { url, userAgent in
            WebChallenge.shared.solve(url: url, userAgent: userAgent)
        }
        // An extension that loads its site's own script in a web view gets a page the app
        // really runs: the script executes and the Java objects the extension gave it hear
        // what it sends back.
        vm.makeLivePage = {
            HostLivePage.open()
        }
        var source = try vm.instantiate(className: className)
        // Newer packages hand their sources out from a factory: the class the
        // package names makes them, and the first one is the source asked for.
        if !vm.responds(to: "getName", descriptor: "()Ljava/lang/String;", on: source),
           vm.responds(to: "createSources", descriptor: "()Ljava/util/List;", on: source) {
            let outcome = try vm.call(
                method: "createSources",
                descriptor: "()Ljava/util/List;",
                on: source
            )
            if case .object(let list) = outcome.value,
               let first = vm.elements(of: list)?.first, first != 0 {
                source = first
            }
        }
        return Session(vm: vm, source: source)
    }

    // MARK: - Turning the extension's objects into the app's

    /// The source's own filters, as it builds them with their defaults. Search expects a real
    /// FilterList (many extensions call `filters.isEmpty()`), and one built by the source also
    /// carries the filter objects its search casts them to. A source whose filter list can't be
    /// built gets an empty one rather than a null.
    private static func filtersHandle(vm: VirtualMachine, source: UInt32) -> UInt32 {
        if let outcome = try? vm.call(
            method: "getFilterList",
            descriptor: "()Leu/kanade/tachiyomi/source/model/FilterList;",
            on: source
        ), case .object(let handle) = outcome.value, handle != 0 {
            return handle
        }
        return vm.allocateForeign(
            "eu.kanade.tachiyomi.source.model.FilterList",
            NativeList([])
        )
    }

    /// The title as the extension's own SManga, with the notes it keeps on it.
    private static func handle(for manga: Manga, vm: VirtualMachine) -> UInt32 {
        let handle = vm.allocateForeign(
            "eu.kanade.tachiyomi.source.model.SManga",
            NativeManga()
        )
        if let payload = vm.payload(at: handle, as: NativeManga.self) {
            payload.url = vm.stringHandle(manga.url)
            payload.title = vm.stringHandle(manga.title)
            if let memo = manga.memo, !memo.isEmpty {
                payload.memo = (try? vm.jsonHandle(fromText: memo)) ?? 0
            }
        }
        return handle
    }

    private static func mangas(
        from outcome: VirtualMachine.Outcome,
        vm: VirtualMachine,
        sourceID: String
    ) -> [Manga] {
        guard case .object(let handle) = outcome.value,
              let page = vm.payload(at: handle, as: NativeMangasPage.self),
              let items = vm.elements(of: page.mangas)
        else { return [] }

        return items.compactMap { item in
            manga(from: item, vm: vm, sourceID: sourceID)
        }
    }

    /// One SManga, as the app's title.
    private static func manga(from handle: UInt32, vm: VirtualMachine, sourceID: String) -> Manga? {
        guard let value = vm.payload(at: handle, as: NativeManga.self) else { return nil }
        let url = vm.string(at: value.url) ?? ""
        guard !url.isEmpty else { return nil }

        let status: Manga.Status
        switch value.status {
        case 1: status = .ongoing
        case 2: status = .completed
        default: status = .unknown
        }

        var genres: [String] = []
        if let genreItems = vm.elements(of: value.genres) {
            genres = Manga.tags(genreItems.compactMap { vm.string(at: $0) })
        }

        var manga = Manga(
            sourceID: sourceID,
            url: url,
            title: vm.string(at: value.title) ?? url,
            author: Manga.plainNames(vm.string(at: value.author) ?? ""),
            artist: Manga.plainNames(vm.string(at: value.artist) ?? ""),
            summary: vm.string(at: value.description) ?? "",
            genres: genres,
            status: status,
            coverSeed: abs(url.hashValue % 1000)
        )
        if let thumbnail = vm.string(at: value.thumbnailURL), let link = URL(string: thumbnail) {
            manga.thumbnailURL = link
        }
        if let json = vm.jsonElement(at: value.memo), json.kind == .object || json.kind == .array {
            let text = vm.jsonText(from: value.memo)
            if !text.isEmpty { manga.memo = text }
        }
        return manga
    }

    private static func chapters(
        from outcome: VirtualMachine.Outcome,
        vm: VirtualMachine,
        mangaID: String,
        title: String
    ) -> [Chapter] {
        guard case .object(let handle) = outcome.value,
              let update = vm.payload(at: handle, as: NativeMangaUpdate.self),
              let items = vm.elements(of: update.chapters)
        else { return [] }

        return items.compactMap { item in
            guard let value = vm.payload(at: item, as: NativeChapter.self) else { return nil }
            let url = vm.string(at: value.url) ?? ""
            guard !url.isEmpty else { return nil }

            // The source may leave every chapter at -1; the number is then in its name.
            let name = vm.string(at: value.name) ?? "Chapter"
            let number = ChapterNumberParser.parse(
                title: title,
                name: name,
                number: Double(value.chapterNumber)
            )
            let uploaded = value.dateUpload > 0
                ? Date(timeIntervalSince1970: Double(value.dateUpload) / 1000)
                : Date()

            return Chapter(
                mangaID: mangaID,
                url: url,
                name: name,
                number: number,
                dateUpload: uploaded,
                scanlator: {
                    guard let text = vm.string(at: value.scanlator), !text.isEmpty else { return nil }
                    return text
                }(),
                memo: {
                    guard let json = vm.jsonElement(at: value.memo), json.kind == .object || json.kind == .array else {
                        return nil
                    }
                    let text = vm.jsonText(from: value.memo)
                    return text.isEmpty ? nil : text
                }()
            )
        }
    }

    private static func pages(
        from outcome: VirtualMachine.Outcome,
        vm: VirtualMachine,
        chapterID: String,
        baseURL: String?
    ) -> [PageRef] {
        guard case .object(let handle) = outcome.value,
              let items = vm.elements(of: handle)
        else { return [] }

        return items.enumerated().compactMap { index, item in
            guard let value = vm.payload(at: item, as: NativePage.self) else { return nil }
            let address = vm.string(at: value.imageUrl) ?? vm.string(at: value.url) ?? ""
            guard let url = pageURL(address, pageURL: vm.string(at: value.url), baseURL: baseURL)
            else { return nil }
            return PageRef(id: "\(chapterID)|\(index)", index: Int(value.index), kind: .remote(url))
        }
    }

    /// Where a page is read from. An extension may hand over a path rather than a whole
    /// address — MangaDex does — and Mihon resolves it against the source's base URL; the page's
    /// own url is asked first, since a source whose images come from another host (a CDN, an
    /// at-home server) names that host there.
    private static func pageURL(_ address: String, pageURL: String?, baseURL: String?) -> URL? {
        let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let url = URL(string: trimmed), url.scheme != nil {
            return url
        }

        // The first whole address the page's own url carries: an at-home server names itself
        // before the chapter's address, separated from it.
        for piece in (pageURL ?? "").components(separatedBy: ",") {
            let candidate = piece.trimmingCharacters(in: .whitespaces)
            guard let url = URL(string: candidate), url.scheme != nil, let host = url.host else { continue }
            if let resolved = URL(string: "\(url.scheme ?? "https")://\(host)\(trimmed)") {
                return resolved
            }
        }

        if let baseURL,
           let base = URL(string: baseURL),
           let resolved = URL(string: trimmed, relativeTo: base) {
            return resolved.absoluteURL
        }

        return URL(string: trimmed)
    }
}
