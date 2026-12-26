//
//  RuntimeSource.swift
//  Yomu
//
//  An imported Mihon extension as a source of its own: the app's popular,
//  search, chapters and pages all go through the interpreter, which runs the
//  extension's own bytecode on this device.
//

import Foundation

/// One source an extension package offers, found by letting its class or factory build its
/// sources once: the manifest class, the index its factory placed it at, and its own name.
struct RuntimeSourceDescriptor: Codable, Hashable, Sendable {
    let sourceClass: String
    let index: Int
    let name: String?
    let language: String?
}

final class RuntimeSource: MangaSource {
    let id: String
    let name: String
    let summary = ""
    let symbol: String
    let packageName: String
    let kind: SourceKind
    let language: String
    var supportsLatest: Bool { true }

    private let packageURL: URL
    private let sourceClass: String
    private let sourceIndex: Int

    init(
        item: InstalledExtension,
        packageURL: URL,
        sourceClass: String? = nil,
        idSuffix: String = "",
        sourceIndex: Int = 0,
        nameOverride: String? = nil,
        languageOverride: String? = nil
    ) {
        id = "runtime:\(item.packageName)\(idSuffix)"
        let discovered = nameOverride?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        name = discovered.isEmpty ? item.displayName : discovered
        language = languageOverride ?? ""
        packageName = item.packageName
        kind = item.packageName.contains(".animeextension.") ? .anime : .manga
        symbol = item.packageName.contains(".animeextension.") ? "play.rectangle" : "shippingbox"
        self.packageURL = packageURL
        self.sourceClass = sourceClass ?? item.sourceClasses.first ?? "keiyoushi.source.Generated"
        self.sourceIndex = sourceIndex
    }

    // MARK: - MangaSource

    func popular() async throws -> [Manga] {
        try await popular(page: 1).mangas
    }

    func popular(page: Int) async throws -> SourceListing {
        let isAnime = kind == .anime
        return try await perform { vm, source in
            let outcome = try vm.call(
                method: isAnime ? "getPopularAnime" : "getPopularManga",
                descriptor: "(ILkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [.int(Int32(page)), .object(0)]
            )
            return Self.listing(from: outcome, vm: vm, sourceID: self.id)
        }
    }

    func latest() async throws -> [Manga] {
        try await latest(page: 1).mangas
    }

    func latest(page: Int) async throws -> SourceListing {
        try await perform { vm, source in
            let outcome = try vm.call(
                method: "getLatestUpdates",
                descriptor: "(ILkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [.int(Int32(page)), .object(0)]
            )
            return Self.listing(from: outcome, vm: vm, sourceID: self.id)
        }
    }

    func search(_ query: String) async throws -> [Manga] {
        try await search(query, filters: [])
    }

    func search(_ query: String, filters: [SourceFilter]) async throws -> [Manga] {
        try await search(query, filters: filters, page: 1).mangas
    }

    func search(_ query: String, filters: [SourceFilter], page: Int) async throws -> SourceListing {
        let isAnime = kind == .anime
        return try await perform { vm, source in
            let filterList = Self.filtersHandle(vm: vm, source: source, kind: isAnime ? .anime : .manga)
            if !filters.isEmpty {
                vm.applySourceFilters(filters, to: filterList)
            }
            let outcome: VirtualMachine.Outcome
            if isAnime {
                outcome = try vm.call(
                    method: "getSearchAnime",
                    descriptor: "(ILjava/lang/String;Leu/kanade/tachiyomi/animesource/model/AnimeFilterList;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                    on: source,
                    arguments: [
                        .int(Int32(page)),
                        .object(vm.stringHandle(query)),
                        .object(filterList),
                        .object(0),
                    ]
                )
            } else {
                outcome = try vm.call(
                    method: "getSearchManga",
                    descriptor: "(ILjava/lang/String;Leu/kanade/tachiyomi/source/model/FilterList;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                    on: source,
                    arguments: [
                        .int(Int32(page)),
                        .object(vm.stringHandle(query)),
                        .object(filterList),
                        .object(0),
                    ]
                )
            }
            return Self.listing(from: outcome, vm: vm, sourceID: self.id)
        }
    }

    /// The source's own search filters, for the sheet above its results.
    func filters() async throws -> [SourceFilter] {
        let sourceKind = kind
        return try await perform { vm, source in
            vm.filterRows(from: Self.filtersHandle(vm: vm, source: source, kind: sourceKind))
        }
    }

    func details(for manga: Manga) async throws -> Manga {
        if kind == .anime {
            return try await animeDetails(for: manga)
        }
        return try await perform { vm, source in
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
                  let parts = try vm.resolveMangaUpdate(updateHandle),
                  let fresh = Self.manga(from: parts.manga, vm: vm, sourceID: self.id)
            else { return manga }

            return manga.merging(fresh)
        }
    }

    private func animeDetails(for manga: Manga) async throws -> Manga {
        try await perform { vm, source in
            let input = Self.animeHandle(for: manga, vm: vm)
            if let outcome = try? vm.call(
                method: "getAnimeEpisodeUpdate",
                descriptor: "(Leu/kanade/tachiyomi/animesource/model/SAnime;Ljava/util/List;ZZLkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [.object(input), .object(vm.listHandle([])), .int(1), .int(0), .object(0)]
            ), case .object(let updateHandle) = outcome.value,
               let parts = try? vm.resolveMangaUpdate(updateHandle),
               let fresh = Self.anime(from: parts.manga, vm: vm, sourceID: self.id) {
                return manga.merging(fresh)
            }
            let outcome = try vm.call(
                method: "getAnimeDetails",
                descriptor: "(Leu/kanade/tachiyomi/animesource/model/SAnime;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [.object(input), .object(0)]
            )
            guard case .object(let handle) = outcome.value,
                  let fresh = Self.anime(from: handle, vm: vm, sourceID: self.id)
            else { return manga }
            return manga.merging(fresh)
        }
    }

    func chapters(for manga: Manga) async throws -> [Chapter] {
        if kind == .anime {
            return try await animeEpisodes(for: manga)
        }
        return try await perform { vm, source in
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
            guard case .object(let updateHandle) = outcome.value,
                  let parts = try vm.resolveMangaUpdate(updateHandle)
            else { return [] }
            let descriptor = "(Leu/kanade/tachiyomi/source/model/SChapter;Leu/kanade/tachiyomi/source/model/SManga;)V"
            if vm.responds(to: "prepareNewChapter", descriptor: descriptor, on: source),
               let handles = vm.elements(of: parts.chapters) {
                for handle in handles {
                    _ = try? vm.call(
                        method: "prepareNewChapter",
                        descriptor: descriptor,
                        on: source,
                        arguments: [.object(handle), .object(mangaHandle)]
                    )
                }
            }
            return Self.chapters(from: parts.chapters, vm: vm, mangaID: manga.id, title: manga.title)
        }
    }

    private func animeEpisodes(for manga: Manga) async throws -> [Chapter] {
        try await perform { vm, source in
            let input = Self.animeHandle(for: manga, vm: vm)
            if let outcome = try? vm.call(
                method: "getAnimeEpisodeUpdate",
                descriptor: "(Leu/kanade/tachiyomi/animesource/model/SAnime;Ljava/util/List;ZZLkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [.object(input), .object(vm.listHandle([])), .int(0), .int(1), .object(0)]
            ), case .object(let updateHandle) = outcome.value,
               let parts = try? vm.resolveMangaUpdate(updateHandle) {
                let descriptor = "(Leu/kanade/tachiyomi/animesource/model/SEpisode;Leu/kanade/tachiyomi/animesource/model/SAnime;)V"
                if vm.responds(to: "prepareNewEpisode", descriptor: descriptor, on: source),
                   let handles = vm.elements(of: parts.chapters) {
                    for handle in handles {
                        _ = try? vm.call(
                            method: "prepareNewEpisode",
                            descriptor: descriptor,
                            on: source,
                            arguments: [.object(handle), .object(input)]
                        )
                    }
                }
                let episodes = Self.episodes(
                    from: parts.chapters,
                    vm: vm,
                    mangaID: manga.id,
                    title: manga.title
                )
                if !episodes.isEmpty { return episodes }
            }
            let outcome = try vm.call(
                method: "getEpisodeList",
                descriptor: "(Leu/kanade/tachiyomi/animesource/model/SAnime;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [.object(input), .object(0)]
            )
            guard case .object(let handle) = outcome.value else { return [] }
            return Self.episodes(from: handle, vm: vm, mangaID: manga.id, title: manga.title)
        }
    }

    func seasons(for manga: Manga) async throws -> [Manga] {
        guard kind == .anime else { return [] }
        return try await perform { vm, source in
            let input = Self.animeHandle(for: manga, vm: vm)
            if let outcome = try? vm.call(
                method: "getAnimeSeasonUpdate",
                descriptor: "(Leu/kanade/tachiyomi/animesource/model/SAnime;Ljava/util/List;ZZLkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [.object(input), .object(vm.listHandle([])), .int(0), .int(1), .object(0)]
            ), case .object(let updateHandle) = outcome.value,
               let parts = try? vm.resolveMangaUpdate(updateHandle) {
                let seasons = Self.animes(from: parts.chapters, vm: vm, sourceID: self.id)
                if !seasons.isEmpty { return seasons }
            }
            let outcome = try vm.call(
                method: "getSeasonList",
                descriptor: "(Leu/kanade/tachiyomi/animesource/model/SAnime;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [.object(input), .object(0)]
            )
            guard case .object(let handle) = outcome.value else { return [] }
            return Self.animes(from: handle, vm: vm, sourceID: self.id)
        }
    }

    // MARK: - Anime streams

    func hosters(for episode: Chapter, in manga: Manga) async throws -> [VideoHoster] {
        guard kind == .anime else { return [] }
        return try await perform { vm, source in
            let animeHandle = Self.animeHandle(for: manga, vm: vm)
            let episodeHandle = Self.episodeHandle(for: episode, vm: vm)
            var hosters: [VideoHoster] = []
            var hosterHandles: [UInt32] = []
            if let outcome = try? vm.call(
                method: "getHosterList",
                descriptor: "(Leu/kanade/tachiyomi/animesource/model/SEpisode;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [.object(episodeHandle), .object(0)]
            ), case .object(let handle) = outcome.value {
                hosterHandles = vm.elements(of: handle) ?? []
            }
            if !hosterHandles.isEmpty {
                let listed = vm.listHandle(hosterHandles)
                if let outcome = try? vm.call(
                    method: "sortHosters",
                    descriptor: "(Ljava/util/List;)Ljava/util/List;",
                    on: source,
                    arguments: [.object(listed)]
                ), case .object(let sorted) = outcome.value, let elements = vm.elements(of: sorted) {
                    hosterHandles = elements
                }
            }
            if hosterHandles.isEmpty {
                var videos = try Self.videoHandles(
                    from: source,
                    episode: episodeHandle,
                    hoster: 0,
                    vm: vm
                )
                videos = Self.sortedVideos(videos, source: source, vm: vm)
                let streams = Self.streams(from: videos, source: source, vm: vm, sourceHeaders: vm.sourceHeaders(source))
                if !streams.isEmpty {
                    hosters.append(VideoHoster(name: "Servers", url: "", videos: streams, error: nil, lazyKey: nil))
                }
                return hosters
            }
            for hosterHandle in hosterHandles {
                guard let payload = vm.payload(at: hosterHandle, as: NativeHoster.self) else { continue }
                let name = vm.string(at: payload.hosterName) ?? "Server"
                let url = vm.string(at: payload.hosterUrl) ?? ""
                var videos = vm.elements(of: payload.videoList) ?? []
                if videos.isEmpty {
                    videos = try Self.videoHandles(
                        from: source,
                        episode: episodeHandle,
                        hoster: hosterHandle,
                        vm: vm
                    )
                }
                videos = Self.sortedVideos(videos, source: source, vm: vm)
                let streams = Self.streams(from: videos, source: source, vm: vm, sourceHeaders: vm.sourceHeaders(source))
                if !streams.isEmpty || hosters.isEmpty {
                    hosters.append(VideoHoster(
                        name: name,
                        url: url,
                        videos: streams,
                        error: streams.isEmpty ? "This server gave no videos" : nil,
                        lazyKey: nil
                    ))
                }
            }
            return hosters
        }
    }

    private static func sortedVideos(_ handles: [UInt32], source: UInt32, vm: VirtualMachine) -> [UInt32] {
        guard !handles.isEmpty else { return handles }
        let list = vm.listHandle(handles)
        guard let outcome = try? vm.call(
            method: "sortVideos",
            descriptor: "(Ljava/util/List;)Ljava/util/List;",
            on: source,
            arguments: [.object(list)]
        ), case .object(let sorted) = outcome.value, let elements = vm.elements(of: sorted) else {
            return handles
        }
        return elements
    }

    private static func videoHandles(
        from source: UInt32,
        episode: UInt32,
        hoster: UInt32,
        vm: VirtualMachine
    ) throws -> [UInt32] {
        let outcome: VirtualMachine.Outcome
        if hoster != 0 {
            outcome = try vm.call(
                method: "getVideoList",
                descriptor: "(Leu/kanade/tachiyomi/animesource/model/Hoster;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [.object(hoster), .object(0)]
            )
        } else {
            outcome = try vm.call(
                method: "getVideoList",
                descriptor: "(Leu/kanade/tachiyomi/animesource/model/SEpisode;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                on: source,
                arguments: [.object(episode), .object(0)]
            )
        }
        guard case .object(let handle) = outcome.value else { return [] }
        return vm.elements(of: handle) ?? []
    }

    private static func streams(
        from handles: [UInt32],
        source: UInt32,
        vm: VirtualMachine,
        sourceHeaders: UInt32
    ) -> [VideoStream] {
        var streams: [VideoStream] = []
        for handle in handles {
            var resolved = handle
            guard let payload = vm.payload(at: handle, as: NativeVideo.self) else { continue }
            let initialURL = vm.string(at: payload.videoUrl) ?? ""
            if initialURL == "null" || initialURL.isEmpty {
                if let outcome = try? vm.call(
                    method: "getVideoUrl",
                    descriptor: "(Leu/kanade/tachiyomi/animesource/model/Video;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                    on: source,
                    arguments: [.object(handle), .object(0)]
                ), case .object(let urlHandle) = outcome.value, let real = vm.string(at: urlHandle), !real.isEmpty, real != "null" {
                    payload.videoUrl = vm.stringHandle(real)
                }
            }
            if !payload.initialized,
               let outcome = try? vm.call(
                   method: "resolveVideo",
                   descriptor: "(Leu/kanade/tachiyomi/animesource/model/Video;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                   on: source,
                   arguments: [.object(handle), .object(0)]
               ), case .object(let resolvedHandle) = outcome.value {
                if resolvedHandle == 0 { continue }
                resolved = resolvedHandle
            }
            guard let video = vm.payload(at: resolved, as: NativeVideo.self) else { continue }
            let url = vm.string(at: video.videoUrl) ?? ""
            if url.isEmpty || url == "null" { continue }
            let headers: [String: String]
            if let native = vm.payload(at: video.headers, as: NativeHeaders.self) {
                headers = Dictionary(native.entries, uniquingKeysWith: { _, latest in latest })
            } else if let native = vm.payload(at: sourceHeaders, as: NativeHeaders.self) {
                headers = Dictionary(native.entries, uniquingKeysWith: { _, latest in latest })
            } else {
                headers = [:]
            }
            let titles = vm.string(at: video.videoTitle) ?? ""
            let subtitles = (vm.elements(of: video.subtitleTracks) ?? []).compactMap { item -> VideoTrack? in
                guard let track = vm.payload(at: item, as: NativeTrack.self),
                      let url = vm.string(at: track.url) else { return nil }
                return VideoTrack(url: url, lang: vm.string(at: track.lang) ?? "")
            }
            let audio = (vm.elements(of: video.audioTracks) ?? []).compactMap { item -> VideoTrack? in
                guard let track = vm.payload(at: item, as: NativeTrack.self),
                      let url = vm.string(at: track.url) else { return nil }
                return VideoTrack(url: url, lang: vm.string(at: track.lang) ?? "")
            }
            let timestamps = (vm.elements(of: video.timestamps) ?? []).compactMap { item -> VideoTimestamp? in
                guard let stamp = vm.payload(at: item, as: NativeTimestamp.self) else { return nil }
                return VideoTimestamp(
                    start: stamp.start,
                    end: stamp.end,
                    name: vm.string(at: stamp.name) ?? "",
                    type: vm.enumName(stamp.type) ?? "Other"
                )
            }
            var playerOptions: [String: String] = [:]
            for pairHandle in vm.elements(of: video.mpvArgs) ?? [] {
                guard let pair = vm.payload(at: pairHandle, as: NativePair.self) else { continue }
                if let key = vm.string(at: pair.first), let value = vm.string(at: pair.second) {
                    playerOptions[key] = value
                }
            }
            var resolution: Int?
            if let box = vm.payload(at: video.resolution, as: NativeBox.self) {
                resolution = Int(Int32(bitPattern: box.bits))
            }
            streams.append(VideoStream(
                url: url,
                quality: titles,
                resolution: resolution,
                headers: headers,
                subtitles: subtitles,
                audio: audio,
                preferred: video.preferred,
                timestamps: timestamps,
                playerOptions: playerOptions
            ))
        }
        return streams
    }

    func resolve(hoster: VideoHoster, in manga: Manga) async throws -> VideoHoster {
        if hoster.lazyKey == nil { return hoster }
        return try await hosters(for: Chapter(
            mangaID: manga.id,
            url: "",
            name: "",
            number: 0,
            dateUpload: Date()
        ), in: manga).first ?? hoster
    }

    /// One combined update: the extension answers its details and chapter list from one call
    /// when it can, and the halves are asked separately if the combined call fails.
    /// The two halves run in parallel on their own machines, so opening a title waits for the
    /// slower of the two sites' answers instead of both one after the other.
    func titleUpdate(for manga: Manga) async throws -> TitleUpdateResult {
        if kind == .anime {
            return try await animeTitleUpdate(for: manga)
        }
        async let detailsHalf = titleUpdateDetails(for: manga)
        async let chaptersHalf = titleUpdateChapters(for: manga)
        let (detailsResult, chaptersResult) = await (detailsHalf, chaptersHalf)
        if detailsResult.value != nil, let list = chaptersResult.value, !list.isEmpty {
            var result = TitleUpdateResult()
            result.details = detailsResult.value
            result.items = list
            return result
        }

        // A source whose chapter list needs its details in the same call, or one half that
        // failed, still gets the combined call; whatever the split calls found is kept.
        var result = try await combinedTitleUpdate(for: manga)
        if result.details == nil {
            if let details = detailsResult.value {
                result.details = details
                result.detailsError = nil
            } else if result.detailsError == nil {
                result.detailsError = detailsResult.error
            }
        }
        if result.items == nil {
            if let items = chaptersResult.value {
                result.items = items
                result.itemsError = nil
            } else if result.itemsError == nil {
                result.itemsError = chaptersResult.error
            }
        }
        return result
    }

    /// The details half of a title update, on a machine of its own.
    private func titleUpdateDetails(for manga: Manga) async -> (value: Manga?, error: String?) {
        do {
            return try await perform { vm, source in
                let outcome = try vm.call(
                    method: "getMangaUpdate",
                    descriptor: "(Leu/kanade/tachiyomi/source/model/SManga;Ljava/util/List;ZZLkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                    on: source,
                    arguments: [
                        .object(Self.handle(for: manga, vm: vm)),
                        .object(vm.listHandle([])),
                        .int(1),
                        .int(0),
                        .object(0),
                    ]
                )
                guard case .object(let updateHandle) = outcome.value,
                      let parts = try vm.resolveMangaUpdate(updateHandle),
                      let fresh = Self.manga(from: parts.manga, vm: vm, sourceID: self.id)
                else { return (nil, nil) }
                return (manga.merging(fresh), nil)
            }
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    /// The chapter list half of a title update, on a machine of its own.
    private func titleUpdateChapters(for manga: Manga) async -> (value: [Chapter]?, error: String?) {
        do {
            return try await perform { vm, source in
                let outcome = try vm.call(
                    method: "getMangaUpdate",
                    descriptor: "(Leu/kanade/tachiyomi/source/model/SManga;Ljava/util/List;ZZLkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                    on: source,
                    arguments: [
                        .object(Self.handle(for: manga, vm: vm)),
                        .object(vm.listHandle([])),
                        .int(0),
                        .int(1),
                        .object(0),
                    ]
                )
                guard case .object(let updateHandle) = outcome.value,
                      let parts = try vm.resolveMangaUpdate(updateHandle)
                else { return (nil, nil) }
                let list = Self.chapters(
                    from: parts.chapters,
                    vm: vm,
                    mangaID: manga.id,
                    title: manga.title
                )
                return (list, nil)
            }
        } catch {
            return (nil, error.localizedDescription)
        }
    }

    private func combinedTitleUpdate(for manga: Manga) async throws -> TitleUpdateResult {
        return try await perform { vm, source in
            let mangaHandle = Self.handle(for: manga, vm: vm)
            var result = TitleUpdateResult()
            do {
                let outcome = try vm.call(
                    method: "getMangaUpdate",
                    descriptor: "(Leu/kanade/tachiyomi/source/model/SManga;Ljava/util/List;ZZLkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                    on: source,
                    arguments: [
                        .object(mangaHandle),
                        .object(vm.listHandle([])),
                        .int(1),
                        .int(1),
                        .object(0),
                    ]
                )
                guard case .object(let updateHandle) = outcome.value,
                      let parts = try vm.resolveMangaUpdate(updateHandle)
                else {
                    result.detailsError = "The extension returned no title update."
                    result.itemsError = result.detailsError
                    return result
                }
                if let fresh = Self.manga(from: parts.manga, vm: vm, sourceID: self.id) {
                    result.details = manga.merging(fresh)
                }
                result.items = Self.chapters(
                    from: parts.chapters,
                    vm: vm,
                    mangaID: manga.id,
                    title: manga.title
                )
                return result
            } catch {
                let combinedError = error
                do {
                    let outcome = try vm.call(
                        method: "getMangaUpdate",
                        descriptor: "(Leu/kanade/tachiyomi/source/model/SManga;Ljava/util/List;ZZLkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                        on: source,
                        arguments: [
                            .object(Self.handle(for: manga, vm: vm)),
                            .object(vm.listHandle([])),
                            .int(1),
                            .int(0),
                            .object(0),
                        ]
                    )
                    if case .object(let updateHandle) = outcome.value,
                       let parts = try vm.resolveMangaUpdate(updateHandle),
                       let fresh = Self.manga(from: parts.manga, vm: vm, sourceID: self.id) {
                        result.details = manga.merging(fresh)
                    }
                } catch {
                    result.detailsError = error.localizedDescription
                }
                do {
                    let outcome = try vm.call(
                        method: "getMangaUpdate",
                        descriptor: "(Leu/kanade/tachiyomi/source/model/SManga;Ljava/util/List;ZZLkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                        on: source,
                        arguments: [
                            .object(Self.handle(for: manga, vm: vm)),
                            .object(vm.listHandle([])),
                            .int(0),
                            .int(1),
                            .object(0),
                        ]
                    )
                    if case .object(let updateHandle) = outcome.value,
                       let parts = try vm.resolveMangaUpdate(updateHandle) {
                        result.items = Self.chapters(
                            from: parts.chapters,
                            vm: vm,
                            mangaID: manga.id,
                            title: manga.title
                        )
                    }
                } catch {
                    result.itemsError = error.localizedDescription
                }
                if result.details == nil && result.detailsError == nil {
                    result.detailsError = combinedError.localizedDescription
                }
                if result.items == nil && result.itemsError == nil {
                    result.itemsError = combinedError.localizedDescription
                }
                return result
            }
        }
    }

    private func animeTitleUpdate(for manga: Manga) async throws -> TitleUpdateResult {
        try await perform { vm, source in
            let input = Self.animeHandle(for: manga, vm: vm)
            var result = TitleUpdateResult()
            let seasons = manga.hasSeasons == true
            let method = seasons ? "getAnimeSeasonUpdate" : "getAnimeEpisodeUpdate"
            do {
                let outcome = try vm.call(
                    method: method,
                    descriptor: "(Leu/kanade/tachiyomi/animesource/model/SAnime;Ljava/util/List;ZZLkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                    on: source,
                    arguments: [.object(input), .object(vm.listHandle([])), .int(1), .int(1), .object(0)]
                )
                guard case .object(let updateHandle) = outcome.value,
                      let parts = try vm.resolveMangaUpdate(updateHandle) else { return result }
                if let fresh = Self.anime(from: parts.manga, vm: vm, sourceID: self.id) {
                    result.details = manga.merging(fresh)
                }
                if seasons {
                    result.seasons = Self.animes(from: parts.chapters, vm: vm, sourceID: self.id)
                } else {
                    result.items = Self.episodes(
                        from: parts.chapters,
                        vm: vm,
                        mangaID: manga.id,
                        title: manga.title
                    )
                }
                return result
            } catch {
                do {
                    let outcome = try vm.call(
                        method: "getAnimeDetails",
                        descriptor: "(Leu/kanade/tachiyomi/animesource/model/SAnime;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                        on: source,
                        arguments: [.object(input), .object(0)]
                    )
                    if case .object(let handle) = outcome.value,
                       let fresh = Self.anime(from: handle, vm: vm, sourceID: self.id) {
                        result.details = manga.merging(fresh)
                    }
                } catch {
                    result.detailsError = error.localizedDescription
                }
                do {
                    let listMethod = seasons ? "getSeasonList" : "getEpisodeList"
                    let outcome = try vm.call(
                        method: listMethod,
                        descriptor: "(Leu/kanade/tachiyomi/animesource/model/SAnime;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                        on: source,
                        arguments: [.object(input), .object(0)]
                    )
                    if case .object(let handle) = outcome.value {
                        if seasons {
                            result.seasons = Self.animes(from: handle, vm: vm, sourceID: self.id)
                        } else {
                            result.items = Self.episodes(from: handle, vm: vm, mangaID: manga.id, title: manga.title)
                        }
                    }
                } catch {
                    if seasons { result.seasonsError = error.localizedDescription }
                    else { result.itemsError = error.localizedDescription }
                }
                return result
            }
        }
    }

    func webURL(for manga: Manga) -> URL? {
        // The extension's own page builder, when it has one. The protocol calls this only for
        // the host source's own pages when a combined source does not answer first.
        nil
    }

    func preferences() async throws -> [SourcePreference] {
        try await perform { vm, source in
            vm.readSourcePreferences(source)
        }
    }

    func setPreference(_ key: String, value: String) async throws -> [SourcePreference] {
        let url = packageURL
        let rows = try await perform { vm, source in
            try vm.writeSourcePreference(source, key: key, value: value)
        }
        Self.invalidateSessions(packageURL: url)
        return rows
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
                if chapter.number.isFinite, chapter.number >= 0 {
                    let text = chapter.number == chapter.number.rounded()
                        ? String(Int(chapter.number))
                        : String(chapter.number)
                    payload.number = vm.stringHandle(text)
                }
                payload.dateUpload = Int64(chapter.dateUpload.timeIntervalSince1970 * 1000)
                if let scanlator = chapter.scanlator, !scanlator.isEmpty {
                    payload.scanlator = vm.stringHandle(scanlator)
                    payload.scanlators = vm.listHandle([vm.stringHandle(scanlator)])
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
            return Self.pages(
                from: outcome,
                vm: vm,
                chapterID: chapter.id,
                packageName: self.packageName,
                packageURL: self.packageURL,
                sourceClass: self.sourceClass,
                sourceIndex: self.sourceIndex
            )
        }
    }

    /// Fetches a page image through the extension's own client on the interpreter: its
    /// interceptors, headers, cookies, Cloudflare clearance and any lazy image address.
    static func fetchImageData(
        packageURL: URL,
        sourceClass: String,
        sourceIndex: Int,
        index: Int,
        pageURL: String,
        imageURL: String?
    ) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let loaded = try loadedPackage(at: packageURL)
            let key = packageURL.path + "#" + sourceClass + "#\(sourceIndex)"
            let session = try acquire(
                key: key,
                url: packageURL,
                className: sourceClass,
                sourceIndex: sourceIndex,
                package: loaded.package,
                size: loaded.size,
                modified: loaded.modified
            )
            defer { session.lock.unlock() }
            let vm = session.vm
            let source = session.source
            vm.startCall()

            let page = vm.allocateForeign(
                "eu.kanade.tachiyomi.source.model.Page",
                NativePage(
                    index: Int32(index),
                    url: vm.stringHandle(pageURL),
                    imageUrl: imageURL.flatMap { $0.isEmpty ? nil : vm.stringHandle($0) } ?? 0
                )
            )
            guard let pagePayload = vm.payload(at: page, as: NativePage.self) else {
                throw InterpreterError.malformed("The page could not be made.")
            }
            var address = vm.string(at: pagePayload.imageUrl) ?? ""
            if address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let getImageUrl = "(Leu/kanade/tachiyomi/source/model/Page;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;"
                if vm.responds(to: "getImageUrl", descriptor: getImageUrl, on: source),
                   let outcome = try? vm.call(
                       method: "getImageUrl",
                       descriptor: getImageUrl,
                       on: source,
                       arguments: [.object(page), .object(0)]
                   ),
                   case .object(let resolved) = outcome.value,
                   let text = vm.string(at: resolved),
                   !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    pagePayload.imageUrl = resolved
                    address = text
                }
            }

            var request: UInt32 = 0
            let imageRequest = "(Leu/kanade/tachiyomi/source/model/Page;)Lokhttp3/Request;"
            if vm.responds(to: "imageRequest", descriptor: imageRequest, on: source),
               let outcome = try? vm.call(
                   method: "imageRequest",
                   descriptor: imageRequest,
                   on: source,
                   arguments: [.object(page)]
               ),
               case .object(let handle) = outcome.value, handle != 0 {
                request = handle
            }
            if request == 0 {
                let target = address.isEmpty ? pageURL : address
                request = vm.makeExtensionRequest(source: source, url: vm.sourceURL(source, path: target))
            }

            let response = try vm.executeSourceRequest(source, request: request)
            defer { vm.closeResponse(response) }
            guard let payload = vm.payload(at: response, as: NativeResponse.self) else {
                throw InterpreterError.malformed("The extension's client returned no response.")
            }
            guard (200..<300).contains(payload.code), !payload.body.isEmpty else {
                throw InterpreterError.javaException("HttpException: HTTP \(payload.code)")
            }
            return payload.body
        }.value
    }

    /// Fetches a cover through the extension's own client, as a browser would: the source's
    /// headers, cookies and interceptors apply to it too.
    func fetchCoverData(url: URL) async throws -> Data {
        try await perform { vm, source in
            let request = vm.makeExtensionRequest(source: source, url: url.absoluteString)
            let response = try vm.executeSourceRequest(source, request: request)
            defer { vm.closeResponse(response) }
            guard let payload = vm.payload(at: response, as: NativeResponse.self),
                  (200..<300).contains(payload.code), !payload.body.isEmpty
            else {
                let code = vm.payload(at: response, as: NativeResponse.self)?.code ?? 0
                throw InterpreterError.javaException("HttpException: HTTP \(code)")
            }
            return payload.body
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
        let index = sourceIndex
        let key = url.path + "#" + className + "#\(index)"

        return try await Task.detached(priority: .userInitiated) {
            let loaded = try Self.loadedPackage(at: url)
            let session = try Self.acquire(
                key: key,
                url: url,
                className: className,
                sourceIndex: index,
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
        let index = sourceIndex
        let key = url.path + "#" + className + "#\(index)"
        Task.detached(priority: .utility) {
            guard let loaded = try? Self.loadedPackage(at: url) else { return }
            if let session = try? Self.acquire(
                key: key,
                url: url,
                className: className,
                sourceIndex: index,
                package: loaded.package,
                size: loaded.size,
                modified: loaded.modified
            ) {
                session.lock.unlock()
            }
        }
    }

    /// Asks a package's manifest classes which sources they build, so a factory that hands out
    /// several sources (Jellyfin's extra libraries, a multi-language package) lists them all.
    static func discoverSources(item: InstalledExtension, packageURL: URL) -> [RuntimeSourceDescriptor] {
        guard let loaded = try? loadedPackage(at: packageURL) else { return [] }
        var found: [RuntimeSourceDescriptor] = []
        for className in item.sourceClasses where !className.isEmpty {
            let vm = makeMachine(url: packageURL, package: loaded.package)
            do {
                let receiver = try vm.instantiate(className: className)
                if vm.responds(to: "getName", descriptor: "()Ljava/lang/String;", on: receiver) {
                    let name = vm.extensionString(receiver, "getName", "()Ljava/lang/String;")
                    let language = vm.extensionString(receiver, "getLang", "()Ljava/lang/String;")
                    found.append(RuntimeSourceDescriptor(
                        sourceClass: className,
                        index: 0,
                        name: name,
                        language: language
                    ))
                } else if vm.responds(to: "createSources", descriptor: "()Ljava/util/List;", on: receiver) {
                    let outcome = try vm.call(
                        method: "createSources",
                        descriptor: "()Ljava/util/List;",
                        on: receiver
                    )
                    guard case .object(let list) = outcome.value,
                          let built = vm.elements(of: list), !built.isEmpty else {
                        found.append(RuntimeSourceDescriptor(
                            sourceClass: className,
                            index: 0,
                            name: nil,
                            language: nil
                        ))
                        continue
                    }
                    for (index, source) in built.enumerated() {
                        let name = vm.extensionString(source, "getName", "()Ljava/lang/String;")
                        let language = vm.extensionString(source, "getLang", "()Ljava/lang/String;")
                        found.append(RuntimeSourceDescriptor(
                            sourceClass: className,
                            index: index,
                            name: name,
                            language: language
                        ))
                    }
                } else {
                    found.append(RuntimeSourceDescriptor(
                        sourceClass: className,
                        index: 0,
                        name: nil,
                        language: nil
                    ))
                }
            } catch {
                found.append(RuntimeSourceDescriptor(
                    sourceClass: className,
                    index: 0,
                    name: nil,
                    language: nil
                ))
            }
        }
        return found
    }

    /// A machine and source for a package, ready for one call. The first call
    /// builds it and its setup runs once; the calls that follow take a machine
    /// kept from before. A machine is not thread-safe, so a call at the same
    /// time as another on the same source gets a machine of its own.
    private static func acquire(
        key: String,
        url: URL,
        className: String,
        sourceIndex: Int,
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
        let session = try make(url: url, className: className, sourceIndex: sourceIndex, package: package)
        session.lock.lock()
        sessionLock.lock()
        let existing = sessions[key]
        let kept: [Session]
        if let existing, existing.size == size, existing.modified == modified {
            kept = existing.sessions
        } else {
            kept = []
        }
        if kept.count < sessionLimit {
            sessions[key] = SessionEntry(size: size, modified: modified, sessions: kept + [session])
        }
        sessionLock.unlock()
        return session
    }

    /// Drops the kept machines for a package, so its extension reads its settings again.
    private static func invalidateSessions(packageURL url: URL) {
        let prefix = url.path + "#"
        sessionLock.lock()
        for key in sessions.keys where key.hasPrefix(prefix) {
            sessions.removeValue(forKey: key)
        }
        sessionLock.unlock()
    }

    /// A machine with the extension's resources, user agent, challenges and preferences.
    private static func makeMachine(url: URL, package: Package) -> VirtualMachine {
        let vm = VirtualMachine(dex: package.dex)
        vm.preferencesNamespace = url.deletingPathExtension().lastPathComponent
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
        return vm
    }

    /// Builds a machine and its source: the extension's setup runs here, once.
    private static func make(url: URL, className: String, sourceIndex: Int, package: Package) throws -> Session {
        let vm = makeMachine(url: url, package: package)
        var source = try vm.instantiate(className: className)
        // Newer packages hand their sources out from a factory: the class the
        // package names makes them, and the entry at this source's index is the one asked for.
        if !vm.responds(to: "getName", descriptor: "()Ljava/lang/String;", on: source),
           vm.responds(to: "createSources", descriptor: "()Ljava/util/List;", on: source) {
            let outcome = try vm.call(
                method: "createSources",
                descriptor: "()Ljava/util/List;",
                on: source
            )
            if case .object(let list) = outcome.value, let built = vm.elements(of: list) {
                if built.indices.contains(sourceIndex) {
                    source = built[sourceIndex]
                } else if let first = built.first, first != 0 {
                    source = first
                }
            }
        }
        return Session(vm: vm, source: source)
    }

    // MARK: - Turning the extension's objects into the app's

    /// The source's own filters, as it builds them with their defaults. Search expects a real
    /// FilterList (many extensions call `filters.isEmpty()`), and one built by the source also
    /// carries the filter objects its search casts them to. A source whose filter list can't be
    /// built gets an empty one rather than a null.
    private static func filtersHandle(vm: VirtualMachine, source: UInt32, kind: SourceKind) -> UInt32 {
        if kind == .anime {
            if let outcome = try? vm.call(
                method: "getFilterList",
                descriptor: "()Leu/kanade/tachiyomi/animesource/model/AnimeFilterList;",
                on: source
            ), case .object(let handle) = outcome.value, handle != 0 {
                return handle
            }
            return vm.allocateForeign(
                "eu.kanade.tachiyomi.animesource.model.AnimeFilterList",
                NativeList([])
            )
        }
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

    private static func animeHandle(for manga: Manga, vm: VirtualMachine) -> UInt32 {
        let handle = vm.allocateForeign(
            "eu.kanade.tachiyomi.animesource.model.SAnime",
            NativeAnime()
        )
        guard let payload = vm.payload(at: handle, as: NativeAnime.self) else { return handle }
        payload.url = vm.stringHandle(manga.url)
        payload.title = vm.stringHandle(manga.title)
        payload.author = vm.stringHandle(manga.author)
        payload.artist = vm.stringHandle(manga.artist)
        payload.description = vm.stringHandle(manga.summary)
        payload.genre = vm.stringHandle(manga.genres.joined(separator: ", "))
        payload.thumbnailURL = manga.thumbnailURL.flatMap { vm.stringHandle($0.absoluteString) } ?? 0
        switch manga.status {
        case .ongoing: payload.status = 1
        case .completed: payload.status = 2
        case .hiatus: payload.status = 6
        case .unknown: payload.status = 0
        }
        payload.initialized = true
        payload.fetchType = vm.enumConstant(
            owner: "eu.kanade.tachiyomi.animesource.model.FetchType",
            names: ["Seasons", "Episodes"],
            wanted: manga.hasSeasons == true ? "Seasons" : "Episodes"
        )
        if let season = manga.seasonNumber { payload.seasonNumber = season }
        payload.updateStrategy = vm.enumConstant(
            owner: "eu.kanade.tachiyomi.animesource.model.AnimeUpdateStrategy",
            names: ["ALWAYS_UPDATE", "ONLY_FETCH_ONCE"],
            wanted: "ALWAYS_UPDATE"
        )
        if let memo = manga.memo, !memo.isEmpty {
            payload.memo = (try? vm.jsonHandle(fromText: memo)) ?? 0
        }
        return handle
    }

    private static func episodeHandle(for chapter: Chapter, vm: VirtualMachine) -> UInt32 {
        let handle = vm.allocateForeign(
            "eu.kanade.tachiyomi.animesource.model.SEpisode",
            NativeEpisode()
        )
        guard let payload = vm.payload(at: handle, as: NativeEpisode.self) else { return handle }
        payload.url = vm.stringHandle(chapter.url)
        payload.name = vm.stringHandle(chapter.name)
        payload.episodeNumber = Float(chapter.number)
        payload.dateUpload = Int64(chapter.dateUpload.timeIntervalSince1970 * 1000)
        payload.fillermark = chapter.filler == true
        if let scanlator = chapter.scanlator, !scanlator.isEmpty {
            payload.scanlator = vm.stringHandle(scanlator)
        }
        if let summary = chapter.summary, !summary.isEmpty {
            payload.summary = vm.stringHandle(summary)
        }
        if let preview = chapter.previewURL?.absoluteString, !preview.isEmpty {
            payload.previewURL = vm.stringHandle(preview)
        }
        if let memo = chapter.memo, !memo.isEmpty {
            payload.memo = (try? vm.jsonHandle(fromText: memo)) ?? 0
        }
        return handle
    }

    private static func listing(
        from outcome: VirtualMachine.Outcome,
        vm: VirtualMachine,
        sourceID: String
    ) -> SourceListing {
        guard case .object(let handle) = outcome.value,
              let page = vm.payload(at: handle, as: NativeMangasPage.self),
              let items = vm.elements(of: page.mangas)
        else { return SourceListing(mangas: [], hasNextPage: false) }

        let mangas = items.compactMap { item in
            manga(from: item, vm: vm, sourceID: sourceID)
                ?? anime(from: item, vm: vm, sourceID: sourceID)
        }
        return SourceListing(mangas: mangas, hasNextPage: page.hasNextPage && !mangas.isEmpty)
    }

    private static func animes(from handle: UInt32, vm: VirtualMachine, sourceID: String) -> [Manga] {
        guard let items = vm.elements(of: handle) else { return [] }
        return items.compactMap { anime(from: $0, vm: vm, sourceID: sourceID) }
    }

    private static func anime(from handle: UInt32, vm: VirtualMachine, sourceID: String) -> Manga? {
        guard let value = vm.payload(at: handle, as: NativeAnime.self) else { return nil }
        let url = vm.string(at: value.url) ?? ""
        guard !url.isEmpty else { return nil }
        let status: Manga.Status
        switch value.status {
        case 1: status = .ongoing
        case 2: status = .completed
        case 6: status = .hiatus
        default: status = .unknown
        }
        let genreText = vm.string(at: value.genre) ?? ""
        var manga = Manga(
            sourceID: sourceID,
            url: url,
            title: vm.string(at: value.title) ?? url,
            author: Manga.plainNames(vm.string(at: value.author) ?? ""),
            artist: Manga.plainNames(vm.string(at: value.artist) ?? ""),
            summary: vm.string(at: value.description) ?? "",
            genres: Manga.tags([genreText]),
            status: status,
            coverSeed: abs(url.hashValue % 1000)
        )
        if let thumbnail = vm.string(at: value.thumbnailURL), let link = URL(string: thumbnail) {
            manga.thumbnailURL = link
        }
        if value.seasonNumber >= 0 { manga.seasonNumber = value.seasonNumber }
        if vm.enumName(value.fetchType) == "Seasons" { manga.hasSeasons = true }
        if let json = vm.jsonElement(at: value.memo), json.kind == .object || json.kind == .array {
            let text = vm.jsonText(from: value.memo)
            if !text.isEmpty { manga.memo = text }
        }
        return manga
    }

    private static func episodes(
        from listHandle: UInt32,
        vm: VirtualMachine,
        mangaID: String,
        title: String
    ) -> [Chapter] {
        guard let items = vm.elements(of: listHandle) else { return [] }
        return items.compactMap { item in
            guard let value = vm.payload(at: item, as: NativeEpisode.self) else { return nil }
            let url = vm.string(at: value.url) ?? ""
            guard !url.isEmpty else { return nil }
            let name = vm.string(at: value.name) ?? "Episode"
            let number = ChapterNumberParser.parse(
                title: title,
                name: name,
                number: Double(value.episodeNumber)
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
                scanlator: vm.string(at: value.scanlator),
                memo: {
                    guard let json = vm.jsonElement(at: value.memo), json.kind == .object || json.kind == .array else {
                        return nil
                    }
                    let text = vm.jsonText(from: value.memo)
                    return text.isEmpty ? nil : text
                }(),
                summary: vm.string(at: value.summary),
                previewURL: vm.string(at: value.previewURL).flatMap { URL(string: $0) },
                filler: value.fillermark ? true : nil
            )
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
        guard case .object(let handle) = outcome.value else { return [] }
        return chapters(from: handle, vm: vm, mangaID: mangaID, title: title)
    }

    private static func chapters(
        from listHandle: UInt32,
        vm: VirtualMachine,
        mangaID: String,
        title: String
    ) -> [Chapter] {
        guard let items = vm.elements(of: listHandle) else { return [] }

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
                    if let text = vm.string(at: value.scanlator), !text.isEmpty { return text }
                    if let scanlators = vm.elements(of: value.scanlators) {
                        return scanlators.compactMap { vm.string(at: $0) }.first
                    }
                    return nil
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
        packageName: String,
        packageURL: URL,
        sourceClass: String,
        sourceIndex: Int
    ) -> [PageRef] {
        guard case .object(let handle) = outcome.value,
              let items = vm.elements(of: handle)
        else { return [] }

        return items.enumerated().compactMap { index, item in
            guard let value = vm.payload(at: item, as: NativePage.self) else { return nil }
            let pageURL = vm.string(at: value.url) ?? ""
            let rawImage = vm.string(at: value.imageUrl)
            let imageURL = rawImage?.trimmingCharacters(in: .whitespacesAndNewlines)
            return PageRef(
                id: "\(chapterID)|\(index)",
                index: Int(value.index),
                kind: .interpreted(
                    packageName: packageName,
                    packageURL: packageURL,
                    sourceClass: sourceClass,
                    sourceIndex: sourceIndex,
                    index: Int(value.index),
                    url: pageURL,
                    imageUrl: imageURL?.isEmpty == true ? nil : imageURL
                )
            )
        }
    }
}
