//
//  StandInsAnime.swift
//  Tachidoku
//
//  The Aniyomi anime extension model and its HttpSource/ParsedHttpSource base classes:
//  anime entries, episodes, seasons, hosters and video streams, with the same
//  request/parse helpers Mihon's manga extensions use.
//

import Foundation

// MARK: - Payloads

final class NativeAnime {
    var url: UInt32 = 0
    var title: UInt32 = 0
    var artist: UInt32 = 0
    var author: UInt32 = 0
    var description: UInt32 = 0
    var genre: UInt32 = 0
    var status: Int32 = 0
    var thumbnailURL: UInt32 = 0
    var backgroundURL: UInt32 = 0
    var updateStrategy: UInt32 = 0
    var fetchType: UInt32 = 0
    var seasonNumber: Double = -1
    var initialized = false
    var memo: UInt32 = 0
}

final class NativeEpisode {
    var url: UInt32 = 0
    var name: UInt32 = 0
    var dateUpload: Int64 = 0
    var episodeNumber: Float = -1
    var fillermark = false
    var scanlator: UInt32 = 0
    var summary: UInt32 = 0
    var previewURL: UInt32 = 0
    var memo: UInt32 = 0
}

final class NativeVideo {
    var videoUrl: UInt32 = 0
    var videoTitle: UInt32 = 0
    var resolution: UInt32 = 0
    var bitrate: UInt32 = 0
    var headers: UInt32 = 0
    var preferred = false
    var subtitleTracks: UInt32 = 0
    var audioTracks: UInt32 = 0
    var timestamps: UInt32 = 0
    var mpvArgs: UInt32 = 0
    var ffmpegStreamArgs: UInt32 = 0
    var ffmpegVideoArgs: UInt32 = 0
    var internalData: UInt32 = 0
    var initialized = false
    var memo: UInt32 = 0
    var pageURL: UInt32 = 0
    var status: UInt32 = 0
}

final class NativeHoster {
    var hosterUrl: UInt32 = 0
    var hosterName: UInt32 = 0
    var videoList: UInt32 = 0
    var internalData: UInt32 = 0
    var lazy = false
    var memo: UInt32 = 0
}

final class NativeTrack {
    let url: UInt32
    let lang: UInt32

    init(url: UInt32, lang: UInt32) {
        self.url = url
        self.lang = lang
    }
}

final class NativeTimestamp {
    let start: Double
    let end: Double
    let name: UInt32
    let type: UInt32

    init(start: Double, end: Double, name: UInt32, type: UInt32) {
        self.start = start
        self.end = end
        self.name = name
        self.type = type
    }
}

final class NativeAnimeStats {
    let views: UInt32
    let likes: UInt32
    let followers: UInt32

    init(views: UInt32, likes: UInt32, followers: UInt32) {
        self.views = views
        self.likes = likes
        self.followers = followers
    }
}

// MARK: - Descriptor shapes for Kotlin default constructors

struct JavaDescriptorShape {
    let parameters: [String]

    init?(_ descriptor: String) {
        guard let open = descriptor.firstIndex(of: "("),
              let close = descriptor.firstIndex(of: ")"),
              open < close else { return nil }
        var list: [String] = []
        var cursor = descriptor.index(after: open)
        while cursor < close {
            let start = cursor
            let character = descriptor[cursor]
            if character == "[" {
                while cursor < close, descriptor[cursor] == "[" { cursor = descriptor.index(after: cursor) }
                guard cursor < close else { break }
                if descriptor[cursor] == "L" {
                    while cursor < close, descriptor[cursor] != ";" { cursor = descriptor.index(after: cursor) }
                    if cursor < close { cursor = descriptor.index(after: cursor) }
                } else {
                    cursor = descriptor.index(after: cursor)
                }
            } else if character == "L" {
                while cursor < close, descriptor[cursor] != ";" { cursor = descriptor.index(after: cursor) }
                if cursor < close { cursor = descriptor.index(after: cursor) }
            } else {
                cursor = descriptor.index(after: cursor)
            }
            list.append(String(descriptor[start..<cursor]))
        }
        parameters = list
    }

    /// Whether the shape carries Kotlin's synthetic `int mask, DefaultConstructorMarker` tail.
    var hasDefaultMarker: Bool {
        parameters.count >= 2 && parameters.last?.contains("DefaultConstructorMarker") == true
    }

    /// The argument word offset (in the call's word list, after the receiver) for a parameter.
    func offset(of index: Int, includingReceiver: Bool = true) -> Int {
        var word = includingReceiver ? 1 : 0
        for position in 0..<min(index, parameters.count) {
            let type = parameters[position]
            switch type {
            case "J", "D": word += 2
            default: word += 1
            }
        }
        return word
    }

    var valueCount: Int {
        parameters.count - (hasDefaultMarker ? 2 : 0)
    }
}

extension VirtualMachine {
    func javaShape(_ descriptor: String) -> JavaDescriptorShape? {
        JavaDescriptorShape(descriptor)
    }

    /// Field parameters of a Kotlin data/model constructor, in the order they were declared.
    func shapeArguments(_ shape: JavaDescriptorShape, _ args: [UInt32]) -> [UInt32] {
        (0..<shape.valueCount).map { handle(args, shape.offset(of: $0)) }
    }

    func enumName(_ handle: UInt32) -> String? {
        if let value = payload(at: handle, as: NativeEnum.self) { return value.name }
        let name = stringValue(of: handle)
        return name.isEmpty ? nil : name
    }

    func listElements(_ handle: UInt32) -> [UInt32] {
        elements(of: handle) ?? []
    }
}

// MARK: - Installing the anime models

extension VirtualMachine {
    func installAnimeModels() {
        seedEnum("eu.kanade.tachiyomi.animesource.model.FetchType", ["Seasons", "Episodes"])
        seedEnum("eu.kanade.tachiyomi.animesource.model.AnimeUpdateStrategy", ["ALWAYS_UPDATE", "ONLY_FETCH_ONCE"])
        seedEnum(
            "eu.kanade.tachiyomi.animesource.model.ChapterType",
            ["Opening", "Ending", "Recap", "MixedOp", "Other"]
        )
        for (name, value) in [
            ("UNKNOWN", 0), ("ONGOING", 1), ("COMPLETED", 2), ("LICENSED", 3),
            ("PUBLISHING_FINISHED", 4), ("CANCELLED", 5), ("ON_HIATUS", 6), ("UPCOMING", 7),
        ] {
            libraryStaticFields["eu.kanade.tachiyomi.animesource.model.SAnime.\(name)"] = UInt64(bitPattern: Int64(value))
        }
        installSAnimeStandIns()
        installSEpisodeStandIns()
        installAnimeVideoStandIns()
        installAnimeFilterStandIns()
        // HttpServer: extensions that proxy a stream through a local server call these while
        // building their video list. The placeholder address is rewritten when the host serves
        // it; without the host the stream keeps its placeholder rather than failing to list.
        let server = "eu.kanade.tachiyomi.animesource.model.HttpServer"
        for descriptor in ["()V", "(I)V"] {
            register("\(server).<init>\(descriptor)") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("HttpServer.<init>") }
                vm.foreign[vm.handle(args, 0)] = NSNull()
                return .void
            }
        }
        register("\(server).getUrl()Ljava/lang/String;") { vm, _ in
            .object(vm.stringHandle("http://localhost:1"))
        }
        for method in ["start()V", "start(I)V", "start(IZ)V", "stop()V", "start(Z)V"] {
            register("\(server).\(method)") { _, _ in .void }
        }
        register("\(server).isRunning()Z") { _, _ in .int(0) }
        register("\(server).getListeningPort()I") { _, _ in .int(1) }
        register("\(server).waitToClose()V") { _, _ in .void }
        register("\(server)$Companion.getPLACEHOLDER_URL()Ljava/lang/String;") { vm, _ in
            .object(vm.stringHandle("http://localhost:1"))
        }
        register("eu.kanade.tachiyomi.animesource.model.AnimeRelation.<init>(Ljava/lang/String;Ljava/util/List;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("AnimeRelation.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativePair(vm.handle(args, 1), vm.handle(args, 2))
            return .void
        }
        register("eu.kanade.tachiyomi.animesource.model.AnimeRelation.getName()Ljava/lang/String;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativePair.self)?.first ?? 0)
        }
        register("eu.kanade.tachiyomi.animesource.model.AnimeRelation.getAnimes()Ljava/util/List;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativePair.self)?.second ?? 0)
        }
    }

    private func installSAnimeStandIns() {
        let owner = "eu.kanade.tachiyomi.animesource.model.SAnime"
        register("\(owner)$Companion.create()L\(owner.replacingOccurrences(of: ".", with: "/"));") { vm, _ in
            .object(vm.allocateForeign(owner, NativeAnime()))
        }
        let strings = [
            ("Url", "url"), ("Title", "title"), ("Artist", "artist"), ("Author", "author"),
            ("Description", "description"), ("Genre", "genre"), ("Thumbnail_url", "thumbnailURL"),
            ("Background_url", "backgroundURL"),
        ]
        for (name, key) in strings {
            register("\(owner).set\(name)(Ljava/lang/String;)V") { vm, args in
                let anime = try vm.anime(args, 0, "SAnime.set\(name)")
                vm.set(key, in: anime, to: vm.handle(args, 1))
                return .void
            }
            register("\(owner).get\(name)()Ljava/lang/String;") { vm, args in
                .object(vm.get(key, in: try vm.anime(args, 0, "SAnime.get\(name)")))
            }
        }
        register("\(owner).setStatus(I)V") { vm, args in
            try vm.anime(args, 0, "SAnime.setStatus").status = vm.int(args, 1)
            return .void
        }
        register("\(owner).getStatus()I") { vm, args in
            .int(try vm.anime(args, 0, "SAnime.getStatus").status)
        }
        register("\(owner).setInitialized(Z)V") { vm, args in
            try vm.anime(args, 0, "SAnime.setInitialized").initialized = vm.int(args, 1) != 0
            return .void
        }
        register("\(owner).getInitialized()Z") { vm, args in
            .int(try vm.anime(args, 0, "SAnime.getInitialized").initialized ? 1 : 0)
        }
        register("\(owner).setSeason_number(D)V") { vm, args in
            try vm.anime(args, 0, "SAnime.setSeason_number").seasonNumber = vm.double(args, 1)
            return .void
        }
        register("\(owner).getSeason_number()D") { vm, args in
            .double(try vm.anime(args, 0, "SAnime.getSeason_number").seasonNumber)
        }
        register("\(owner).setFetch_type(Leu/kanade/tachiyomi/animesource/model/FetchType;)V") { vm, args in
            try vm.anime(args, 0, "SAnime.setFetch_type").fetchType = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getFetch_type()Leu/kanade/tachiyomi/animesource/model/FetchType;") { vm, args in
            let anime = try vm.anime(args, 0, "SAnime.getFetch_type")
            if anime.fetchType == 0 {
                anime.fetchType = vm.enumConstant(
                    owner: "eu.kanade.tachiyomi.animesource.model.FetchType",
                    names: ["Seasons", "Episodes"],
                    wanted: "Episodes"
                )
            }
            return .object(anime.fetchType)
        }
        register("\(owner).setUpdate_strategy(Leu/kanade/tachiyomi/animesource/model/AnimeUpdateStrategy;)V") { vm, args in
            try vm.anime(args, 0, "SAnime.setUpdate_strategy").updateStrategy = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getUpdate_strategy()Leu/kanade/tachiyomi/animesource/model/AnimeUpdateStrategy;") { vm, args in
            let anime = try vm.anime(args, 0, "SAnime.getUpdate_strategy")
            if anime.updateStrategy == 0 {
                anime.updateStrategy = vm.enumConstant(
                    owner: "eu.kanade.tachiyomi.animesource.model.AnimeUpdateStrategy",
                    names: ["ALWAYS_UPDATE", "ONLY_FETCH_ONCE"],
                    wanted: "ALWAYS_UPDATE"
                )
            }
            return .object(anime.updateStrategy)
        }
        register("\(owner).setMemo(Lkotlinx/serialization/json/JsonObject;)V") { vm, args in
            try vm.anime(args, 0, "SAnime.setMemo").memo = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getMemo()Lkotlinx/serialization/json/JsonObject;") { vm, args in
            let anime = try vm.anime(args, 0, "SAnime.getMemo")
            if anime.memo == 0 { anime.memo = vm.emptyJSONObject() }
            return .object(anime.memo)
        }
        register("\(owner).copy()Leu/kanade/tachiyomi/animesource/model/SAnime;") { vm, args in
            guard let source = vm.payload(at: vm.handle(args, 0), as: NativeAnime.self) else {
                return .object(vm.allocateForeign("eu.kanade.tachiyomi.animesource.model.SAnime", NativeAnime()))
            }
            let copy = NativeAnime()
            copy.url = source.url
            copy.title = source.title
            copy.artist = source.artist
            copy.author = source.author
            copy.description = source.description
            copy.genre = source.genre
            copy.status = source.status
            copy.thumbnailURL = source.thumbnailURL
            copy.backgroundURL = source.backgroundURL
            copy.updateStrategy = source.updateStrategy
            copy.fetchType = source.fetchType
            copy.seasonNumber = source.seasonNumber
            copy.initialized = source.initialized
            copy.memo = source.memo
            return .object(vm.allocateForeign("eu.kanade.tachiyomi.animesource.model.SAnime", copy))
        }
        register("\(owner).getGenres()Ljava/util/List;") { vm, args in
            let anime = try vm.anime(args, 0, "SAnime.getGenres")
            guard let text = vm.string(at: anime.genre),
                  !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            else { return .object(vm.listHandle([])) }
            let genres = text.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            return .object(vm.listHandle(Array(Set(genres)).sorted().map { vm.stringHandle($0) }))
        }
        for (name, values) in [
            ("FetchType", ["Seasons", "Episodes"]),
            ("AnimeUpdateStrategy", ["ALWAYS_UPDATE", "ONLY_FETCH_ONCE"]),
        ] {
            let kind = "\(owner.replacingOccurrences(of: ".", with: "/"))".replacingOccurrences(of: "SAnime", with: name)
            let enumOwner = "eu.kanade.tachiyomi.animesource.model.\(name)"
            register("\(enumOwner).values()[L\(kind);") { vm, _ in
                let handles = values.map { vm.enumConstant(owner: enumOwner, names: values, wanted: $0) }
                return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[L\(kind);", words: handles))))
            }
            register("\(enumOwner).valueOf(Ljava/lang/String;)L\(kind);") { vm, args in
                let wanted = vm.text(args, 0)
                return .object(vm.enumConstant(owner: enumOwner, names: values, wanted: wanted))
            }
            register("\(enumOwner).getEntries()Lkotlin/enums/EnumEntries;") { vm, _ in
                let handles = values.map { vm.enumConstant(owner: enumOwner, names: values, wanted: $0) }
                return .object(vm.listHandle(handles))
            }
        }
    }

    private func installSEpisodeStandIns() {
        let owner = "eu.kanade.tachiyomi.animesource.model.SEpisode"
        register("\(owner)$Companion.create()L\(owner.replacingOccurrences(of: ".", with: "/"));") { vm, _ in
            .object(vm.allocateForeign(owner, NativeEpisode()))
        }
        for (name, key) in [
            ("Url", "url"), ("Name", "name"), ("Scanlator", "scanlator"),
            ("Summary", "summary"), ("Preview_url", "previewURL"),
        ] {
            register("\(owner).set\(name)(Ljava/lang/String;)V") { vm, args in
                let episode = try vm.episode(args, 0, "SEpisode.set\(name)")
                vm.setEpisode(key, in: episode, value: vm.handle(args, 1))
                return .void
            }
            register("\(owner).get\(name)()Ljava/lang/String;") { vm, args in
                let episode = try vm.episode(args, 0, "SEpisode.get\(name)")
                return .object(vm.getEpisode(key, in: episode))
            }
        }
        register("\(owner).setDate_upload(J)V") { vm, args in
            try vm.episode(args, 0, "SEpisode.setDate_upload").dateUpload = vm.long(args, 1)
            return .void
        }
        register("\(owner).getDate_upload()J") { vm, args in
            .long(try vm.episode(args, 0, "SEpisode.getDate_upload").dateUpload)
        }
        register("\(owner).setEpisode_number(F)V") { vm, args in
            let episode = try vm.episode(args, 0, "SEpisode.setEpisode_number")
            episode.episodeNumber = Float(bitPattern: vm.handle(args, 1))
            return .void
        }
        register("\(owner).getEpisode_number()F") { vm, args in
            .int(Int32(bitPattern: try vm.episode(args, 0, "SEpisode.getEpisode_number").episodeNumber.bitPattern))
        }
        register("\(owner).setFillermark(Z)V") { vm, args in
            try vm.episode(args, 0, "SEpisode.setFillermark").fillermark = vm.int(args, 1) != 0
            return .void
        }
        register("\(owner).getFillermark()Z") { vm, args in
            .int(try vm.episode(args, 0, "SEpisode.getFillermark").fillermark ? 1 : 0)
        }
        register("\(owner).setMemo(Lkotlinx/serialization/json/JsonObject;)V") { vm, args in
            try vm.episode(args, 0, "SEpisode.setMemo").memo = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getMemo()Lkotlinx/serialization/json/JsonObject;") { vm, args in
            let episode = try vm.episode(args, 0, "SEpisode.getMemo")
            if episode.memo == 0 { episode.memo = vm.emptyJSONObject() }
            return .object(episode.memo)
        }
        register("\(owner).copyFrom(Leu/kanade/tachiyomi/animesource/model/SEpisode;)V") { vm, args in
            guard let target = vm.payload(at: vm.handle(args, 0), as: NativeEpisode.self),
                  let source = vm.payload(at: vm.handle(args, 1), as: NativeEpisode.self) else { return .void }
            target.url = source.url
            target.name = source.name
            target.dateUpload = source.dateUpload
            target.episodeNumber = source.episodeNumber
            target.fillermark = source.fillermark
            target.scanlator = source.scanlator
            target.summary = source.summary
            target.previewURL = source.previewURL
            target.memo = source.memo
            return .void
        }
        register("eu.kanade.tachiyomi.animesource.model.AnimesPage.<init>(Ljava/util/List;Z)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("AnimesPage.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeMangasPage(
                mangas: vm.handle(args, 1),
                hasNextPage: vm.int(args, 2) != 0
            )
            return .void
        }
        register("eu.kanade.tachiyomi.animesource.model.AnimesPage.getAnimes()Ljava/util/List;") { vm, args in
            guard let page = vm.payload(at: vm.handle(args, 0), as: NativeMangasPage.self) else { return .object(0) }
            return .object(page.mangas)
        }
        register("eu.kanade.tachiyomi.animesource.model.AnimesPage.getHasNextPage()Z") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeMangasPage.self)?.hasNextPage == true ? 1 : 0)
        }
        let episodeUpdate = "eu.kanade.tachiyomi.animesource.model.SAnimeEpisodeUpdate"
        register("\(episodeUpdate).<init>(Leu/kanade/tachiyomi/animesource/model/SAnime;Ljava/util/List;)V") { vm, args in
            vm.foreign[vm.handle(args, 0)] = NativeMangaUpdate(manga: vm.handle(args, 1), chapters: vm.handle(args, 2))
            return .void
        }
        register("\(episodeUpdate).getAnime()Leu/kanade/tachiyomi/animesource/model/SAnime;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeMangaUpdate.self)?.manga ?? 0)
        }
        register("\(episodeUpdate).getEpisodes()Ljava/util/List;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeMangaUpdate.self)?.chapters ?? 0)
        }
        let seasonUpdate = "eu.kanade.tachiyomi.animesource.model.SAnimeSeasonUpdate"
        register("\(seasonUpdate).<init>(Leu/kanade/tachiyomi/animesource/model/SAnime;Ljava/util/List;)V") { vm, args in
            vm.foreign[vm.handle(args, 0)] = NativeMangaUpdate(manga: vm.handle(args, 1), chapters: vm.handle(args, 2))
            return .void
        }
        register("\(seasonUpdate).getAnime()Leu/kanade/tachiyomi/animesource/model/SAnime;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeMangaUpdate.self)?.manga ?? 0)
        }
        register("\(seasonUpdate).getSeasons()Ljava/util/List;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeMangaUpdate.self)?.chapters ?? 0)
        }
    }

    private func installAnimeVideoStandIns() {
        // Video: every constructor shape Kotlin's default arguments produce.
        let video = "eu.kanade.tachiyomi.animesource.model.Video"
        registerWildcard("\(video).<init>") { vm, args, descriptor in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Video.<init>") }
            let payload = NativeVideo()
            let shape = vm.javaShape(descriptor)
            let values = shape.map { vm.shapeArguments($0, args) } ?? []
            let params = shape?.parameters ?? []
            var mask: Int32 = 0
            if let shape, shape.hasDefaultMarker {
                mask = vm.int(args, shape.offset(of: shape.parameters.count - 2))
            }
            func masked(_ index: Int) -> Bool {
                mask & (1 << Int32(index)) != 0
            }
            func value(_ index: Int) -> UInt32 {
                index < values.count ? values[index] : 0
            }
            if params.count >= 3, params[0] == "Ljava/lang/String;", params[1] == "Ljava/lang/String;",
               params[2] == "Ljava/lang/String;" {
                // Legacy constructors: (url, quality, videoUrl, [uri], headers, subtitleTracks, audioTracks)
                payload.pageURL = value(0)
                payload.videoTitle = value(1)
                let rawURL = masked(2) ? 0 : value(2)
                payload.videoUrl = rawURL == 0 ? vm.stringHandle("null") : rawURL
                if let index = params.firstIndex(of: "Lokhttp3/Headers;") {
                    payload.headers = masked(index) ? 0 : value(index)
                }
                let lists = params.indices.filter { params[$0] == "Ljava/util/List;" }
                if lists.indices.contains(0) {
                    let index = lists[0]
                    payload.subtitleTracks = masked(index)
                        ? vm.listHandle([])
                        : (value(index) == 0 ? vm.listHandle([]) : value(index))
                } else {
                    payload.subtitleTracks = vm.listHandle([])
                }
                if lists.indices.contains(1) {
                    let index = lists[1]
                    payload.audioTracks = masked(index)
                        ? vm.listHandle([])
                        : (value(index) == 0 ? vm.listHandle([]) : value(index))
                } else {
                    payload.audioTracks = vm.listHandle([])
                }
                payload.timestamps = vm.listHandle([])
                payload.mpvArgs = vm.listHandle([])
                payload.ffmpegStreamArgs = vm.listHandle([])
                payload.ffmpegVideoArgs = vm.listHandle([])
                payload.internalData = vm.stringHandle("")
                payload.memo = vm.emptyJSONObject()
            } else {
                let strings: [(Int, String)] = [
                    (12, ""),
                ]
                _ = strings
                let videoUrl = masked(0) ? vm.stringHandle("") : value(0)
                payload.videoUrl = videoUrl == 0 ? vm.stringHandle("") : videoUrl
                let title = masked(1) ? vm.stringHandle("") : value(1)
                payload.videoTitle = title == 0 ? vm.stringHandle("") : title
                payload.resolution = masked(2) ? 0 : value(2)
                payload.bitrate = masked(3) ? 0 : value(3)
                payload.headers = masked(4) ? 0 : value(4)
                payload.preferred = !masked(5) && Int32(bitPattern: value(5)) != 0
                payload.subtitleTracks = masked(6) || value(6) == 0 ? vm.listHandle([]) : value(6)
                payload.audioTracks = masked(7) || value(7) == 0 ? vm.listHandle([]) : value(7)
                payload.timestamps = masked(8) || value(8) == 0 ? vm.listHandle([]) : value(8)
                payload.mpvArgs = masked(9) || value(9) == 0 ? vm.listHandle([]) : value(9)
                payload.ffmpegStreamArgs = masked(10) || value(10) == 0 ? vm.listHandle([]) : value(10)
                payload.ffmpegVideoArgs = masked(11) || value(11) == 0 ? vm.listHandle([]) : value(11)
                let internalData = masked(12) ? vm.stringHandle("") : value(12)
                payload.internalData = internalData == 0 ? vm.stringHandle("") : internalData
                payload.initialized = !masked(13) && Int32(bitPattern: value(13)) != 0
                payload.memo = masked(14) || value(14) == 0 ? vm.emptyJSONObject() : value(14)
            }
            vm.foreign[vm.handle(args, 0)] = payload
            return .void
        }
        func copyPayload(_ vm: VirtualMachine, _ source: NativeVideo, _ field: (Int) -> UInt32) -> NativeVideo {
            let payload = NativeVideo()
            payload.videoUrl = field(0)
            payload.videoTitle = field(1)
            payload.resolution = field(2)
            payload.bitrate = field(3)
            payload.headers = field(4)
            payload.preferred = Int32(bitPattern: field(5)) != 0
            payload.subtitleTracks = field(6)
            payload.audioTracks = field(7)
            payload.timestamps = field(8)
            payload.mpvArgs = field(9)
            payload.ffmpegStreamArgs = field(10)
            payload.ffmpegVideoArgs = field(11)
            payload.internalData = field(12)
            payload.initialized = Int32(bitPattern: field(13)) != 0
            payload.memo = field(14)
            _ = source
            return payload
        }
        registerWildcard("\(video).copy") { vm, args, descriptor in
            let source = vm.payload(at: vm.handle(args, 0), as: NativeVideo.self) ?? NativeVideo()
            let shape = vm.javaShape(descriptor)
            let values = shape.map { vm.shapeArguments($0, args) } ?? []
            func value(_ index: Int) -> UInt32 {
                index < values.count ? values[index] : 0
            }
            let hasMemo = (shape?.valueCount ?? values.count) > 14
            let payload = copyPayload(vm, source) { index in
                switch index {
                case 0: return value(0) == 0 ? vm.stringHandle("") : value(0)
                case 1: return value(1) == 0 ? vm.stringHandle("") : value(1)
                case 2, 3, 4: return value(index)
                case 5: return values.indices.contains(5) ? (Int32(bitPattern: value(5)) != 0 ? 1 : 0) : (source.preferred ? 1 : 0)
                case 6, 7, 8, 9, 10, 11: return value(index) == 0 ? vm.listHandle([]) : value(index)
                case 12: return value(12) == 0 ? vm.stringHandle("") : value(12)
                case 13: return values.indices.contains(13) ? (Int32(bitPattern: value(13)) != 0 ? 1 : 0) : (source.initialized ? 1 : 0)
                default: return hasMemo ? (value(14) == 0 ? vm.emptyJSONObject() : value(14)) : vm.emptyJSONObject()
                }
            }
            return .object(vm.allocateForeign(video, payload))
        }
        registerWildcard("\(video).copy$default") { vm, args, descriptor in
            let source = vm.payload(at: vm.handle(args, 0), as: NativeVideo.self) ?? NativeVideo()
            guard let shape = vm.javaShape(descriptor), shape.parameters.count >= 4 else {
                throw InterpreterError.malformed("Video.copy$default")
            }
            let fieldCount = shape.parameters.count - 3
            let mask = vm.int(args, shape.offset(of: shape.parameters.count - 2, includingReceiver: false))
            func masked(_ index: Int) -> Bool {
                mask & (1 << Int32(index)) != 0
            }
            func argument(_ index: Int) -> UInt32 {
                let offset = shape.offset(of: index + 1, includingReceiver: false)
                return vm.handle(args, offset)
            }
            func original(_ index: Int) -> UInt32 {
                switch index {
                case 0: return source.videoUrl
                case 1: return source.videoTitle
                case 2: return source.resolution
                case 3: return source.bitrate
                case 4: return source.headers
                case 5: return source.preferred ? 1 : 0
                case 6: return source.subtitleTracks
                case 7: return source.audioTracks
                case 8: return source.timestamps
                case 9: return source.mpvArgs
                case 10: return source.ffmpegStreamArgs
                case 11: return source.ffmpegVideoArgs
                case 12: return source.internalData
                case 13: return source.initialized ? 1 : 0
                default: return source.memo
                }
            }
            func field(_ index: Int) -> UInt32 {
                if index >= fieldCount || masked(index) { return original(index) }
                return argument(index)
            }
            let payload = copyPayload(vm, source, field)
            payload.memo = fieldCount > 14 ? field(14) : vm.emptyJSONObject()
            return .object(vm.allocateForeign(video, payload))
        }
        register("\(video).getVideoUrl()Ljava/lang/String;") { vm, args in
            guard let payload = vm.payload(at: vm.handle(args, 0), as: NativeVideo.self) else { return .object(0) }
            return .object(payload.videoUrl == 0 ? vm.stringHandle("") : payload.videoUrl)
        }
        register("\(video).getVideoTitle()Ljava/lang/String;") { vm, args in
            guard let payload = vm.payload(at: vm.handle(args, 0), as: NativeVideo.self) else { return .object(0) }
            return .object(payload.videoTitle == 0 ? vm.stringHandle("") : payload.videoTitle)
        }
        register("\(video).getInternalData()Ljava/lang/String;") { vm, args in
            guard let payload = vm.payload(at: vm.handle(args, 0), as: NativeVideo.self) else { return .object(0) }
            return .object(payload.internalData == 0 ? vm.stringHandle("") : payload.internalData)
        }
        register("\(video).getMemo()Lkotlinx/serialization/json/JsonObject;") { vm, args in
            guard let payload = vm.payload(at: vm.handle(args, 0), as: NativeVideo.self) else { return .object(0) }
            return .object(payload.memo == 0 ? vm.emptyJSONObject() : payload.memo)
        }
        register("\(video).getFfmpegStreamArgs()Ljava/util/List;") { vm, args in
            guard let payload = vm.payload(at: vm.handle(args, 0), as: NativeVideo.self) else { return .object(0) }
            return .object(payload.ffmpegStreamArgs == 0 ? vm.listHandle([]) : payload.ffmpegStreamArgs)
        }
        register("\(video).getFfmpegVideoArgs()Ljava/util/List;") { vm, args in
            guard let payload = vm.payload(at: vm.handle(args, 0), as: NativeVideo.self) else { return .object(0) }
            return .object(payload.ffmpegVideoArgs == 0 ? vm.listHandle([]) : payload.ffmpegVideoArgs)
        }
        register("\(video).getStatus()Leu/kanade/tachiyomi/animesource/model/Video$State;") { vm, args in
            let payload = vm.payload(at: vm.handle(args, 0), as: NativeVideo.self)
            if let state = payload?.status, state != 0 { return .object(state) }
            return .object(vm.enumConstant(
                owner: "eu.kanade.tachiyomi.animesource.model.Video$State",
                names: ["QUEUE", "LOAD_VIDEO", "READY", "ERROR"],
                wanted: "QUEUE"
            ))
        }
        register("\(video).setStatus(Leu/kanade/tachiyomi/animesource/model/Video$State;)V") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativeVideo.self)?.status = vm.handle(args, 1)
            return .void
        }
        register("\(video).setVideoUrl(Ljava/lang/String;)V") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativeVideo.self)?.videoUrl = vm.handle(args, 1)
            return .void
        }
        register("\(video).getQuality()Ljava/lang/String;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeVideo.self)?.videoTitle ?? 0)
        }
        register("\(video).getUrl()Ljava/lang/String;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeVideo.self)?.pageURL ?? 0)
        }
        register("\(video).getResolution()Ljava/lang/Integer;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeVideo.self)?.resolution ?? 0)
        }
        register("\(video).getBitrate()Ljava/lang/Integer;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeVideo.self)?.bitrate ?? 0)
        }
        register("\(video).getHeaders()Lokhttp3/Headers;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeVideo.self)?.headers ?? 0)
        }
        register("\(video).getPreferred()Z") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeVideo.self)?.preferred == true ? 1 : 0)
        }
        for (name, key) in [
            ("SubtitleTracks", "subtitleTracks"), ("AudioTracks", "audioTracks"),
            ("Timestamps", "timestamps"), ("MpvArgs", "mpvArgs"),
        ] {
            register("\(video).get\(name)()Ljava/util/List;") { vm, args in
                guard let payload = vm.payload(at: vm.handle(args, 0), as: NativeVideo.self) else { return .object(0) }
                let stored: UInt32
                switch key {
                case "subtitleTracks": stored = payload.subtitleTracks
                case "audioTracks": stored = payload.audioTracks
                case "timestamps": stored = payload.timestamps
                default: stored = payload.mpvArgs
                }
                return .object(stored == 0 ? vm.listHandle([]) : stored)
            }
        }
        register("\(video).getInitialized()Z") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeVideo.self)?.initialized == true ? 1 : 0)
        }
        register("\(video).setInitialized(Z)V") { vm, args in
            vm.payload(at: vm.handle(args, 0), as: NativeVideo.self)?.initialized = vm.int(args, 1) != 0
            return .void
        }
        register("\(video).toString()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.payload(at: vm.handle(args, 0), as: NativeVideo.self).flatMap { vm.string(at: $0.videoTitle) } ?? "Video"))
        }

        let hoster = "eu.kanade.tachiyomi.animesource.model.Hoster"
        registerWildcard("\(hoster).<init>") { vm, args, descriptor in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Hoster.<init>") }
            let payload = NativeHoster()
            let shape = vm.javaShape(descriptor)
            let values = shape.map { vm.shapeArguments($0, args) } ?? []
            let params = shape?.parameters ?? []
            var mask: Int32 = 0
            if let shape, shape.hasDefaultMarker {
                mask = vm.int(args, shape.offset(of: shape.parameters.count - 2))
            }
            func masked(_ index: Int) -> Bool { mask & (1 << Int32(index)) != 0 }
            func value(_ index: Int) -> UInt32 { index < values.count ? values[index] : 0 }
            // (hosterUrl, hosterName, videoList, internalData, lazy, memo)
            let positional = params.filter { $0 == "Ljava/lang/String;" }.count >= 2
                && params.count >= 2 && params[0] == "Ljava/lang/String;" && params[1] == "Ljava/lang/String;"
            if positional {
                payload.hosterUrl = masked(0) || value(0) == 0 ? vm.stringHandle("") : value(0)
                payload.hosterName = masked(1) || value(1) == 0 ? vm.stringHandle("") : value(1)
            } else if let first = params.firstIndex(of: "Ljava/lang/String;") {
                // An older single-string constructor named the hoster itself.
                payload.hosterName = masked(first) ? vm.stringHandle("") : value(first)
                payload.hosterUrl = vm.stringHandle("")
            }
            if let listIndex = params.firstIndex(of: "Ljava/util/List;") {
                payload.videoList = masked(listIndex) ? 0 : value(listIndex)
            }
            let stringPositions = params.indices.filter { params[$0] == "Ljava/lang/String;" }
            if stringPositions.count > 2 {
                let index = stringPositions[2]
                payload.internalData = masked(index) || value(index) == 0 ? vm.stringHandle("") : value(index)
            } else {
                payload.internalData = vm.stringHandle("")
            }
            if let lazyIndex = params.firstIndex(of: "Z") {
                payload.lazy = !masked(lazyIndex) && Int32(bitPattern: value(lazyIndex)) != 0
            }
            if let memoIndex = params.firstIndex(of: "Lkotlinx/serialization/json/JsonObject;") {
                payload.memo = masked(memoIndex) || value(memoIndex) == 0 ? vm.emptyJSONObject() : value(memoIndex)
            } else {
                payload.memo = vm.emptyJSONObject()
            }
            vm.foreign[vm.handle(args, 0)] = payload
            return .void
        }
        registerWildcard("\(hoster).copy") { vm, args, descriptor in
            let source = vm.payload(at: vm.handle(args, 0), as: NativeHoster.self) ?? NativeHoster()
            let shape = vm.javaShape(descriptor)
            let values = shape.map { vm.shapeArguments($0, args) } ?? []
            func value(_ index: Int, _ fallback: UInt32) -> UInt32 {
                index < values.count && values[index] != 0 ? values[index] : fallback
            }
            let payload = NativeHoster()
            payload.hosterUrl = value(0, source.hosterUrl)
            payload.hosterName = value(1, source.hosterName)
            payload.videoList = value(2, source.videoList)
            payload.internalData = value(3, source.internalData)
            let copiedLazy = value(4, source.lazy ? 1 : 0)
            payload.lazy = Int32(bitPattern: copiedLazy) != 0
            let hasMemo = (shape?.valueCount ?? values.count) > 5
            payload.memo = hasMemo ? value(5, source.memo) : vm.emptyJSONObject()
            return .object(vm.allocateForeign(hoster, payload))
        }
        registerWildcard("\(hoster).copy$default") { vm, args, descriptor in
            let source = vm.payload(at: vm.handle(args, 0), as: NativeHoster.self) ?? NativeHoster()
            guard let shape = vm.javaShape(descriptor), shape.parameters.count >= 4 else {
                throw InterpreterError.malformed("Hoster.copy$default")
            }
            let fieldCount = shape.parameters.count - 3
            let mask = vm.int(args, shape.offset(of: shape.parameters.count - 2, includingReceiver: false))
            func masked(_ index: Int) -> Bool { mask & (1 << Int32(index)) != 0 }
            func argument(_ index: Int) -> UInt32 {
                vm.handle(args, shape.offset(of: index + 1, includingReceiver: false))
            }
            func field(_ index: Int) -> UInt32 {
                if index >= fieldCount || masked(index) {
                    switch index {
                    case 0: return source.hosterUrl
                    case 1: return source.hosterName
                    case 2: return source.videoList
                    case 3: return source.internalData
                    case 4: return source.lazy ? 1 : 0
                    default: return source.memo
                    }
                }
                return argument(index)
            }
            let payload = NativeHoster()
            payload.hosterUrl = field(0)
            payload.hosterName = field(1)
            payload.videoList = field(2)
            payload.internalData = field(3)
            payload.lazy = Int32(bitPattern: field(4)) != 0
            payload.memo = fieldCount > 5 ? field(5) : vm.emptyJSONObject()
            return .object(vm.allocateForeign(hoster, payload))
        }
        for (name, descriptor) in [
            ("getHosterUrl", "()Ljava/lang/String;"), ("getHosterName", "()Ljava/lang/String;"),
            ("getInternalData", "()Ljava/lang/String;"),
        ] {
            register("\(hoster).\(name)\(descriptor)") { vm, args in
                guard let payload = vm.payload(at: vm.handle(args, 0), as: NativeHoster.self) else { return .object(0) }
                switch name {
                case "getHosterUrl": return .object(payload.hosterUrl)
                case "getHosterName": return .object(payload.hosterName)
                default: return .object(payload.internalData)
                }
            }
        }
        register("\(hoster).getVideoList()Ljava/util/List;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeHoster.self)?.videoList ?? 0)
        }
        register("\(hoster).getLazy()Z") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeHoster.self)?.lazy == true ? 1 : 0)
        }
        register("\(hoster).getMemo()Lkotlinx/serialization/json/JsonObject;") { vm, args in
            guard let payload = vm.payload(at: vm.handle(args, 0), as: NativeHoster.self) else { return .object(0) }
            return .object(payload.memo == 0 ? vm.emptyJSONObject() : payload.memo)
        }
        register("\(hoster)$Companion.getNO_HOSTER_LIST()Ljava/lang/String;") { vm, _ in
            .object(vm.stringHandle("no_hoster_list"))
        }
        register("\(hoster)$Companion.toHosterList(Ljava/util/List;)Ljava/util/List;") { vm, args in
            let videos = vm.handle(args, 1)
            let hosterPayload = NativeHoster()
            hosterPayload.hosterUrl = vm.stringHandle("")
            hosterPayload.hosterName = vm.stringHandle("no_hoster_list")
            hosterPayload.videoList = videos
            hosterPayload.internalData = vm.stringHandle("")
            hosterPayload.memo = vm.emptyJSONObject()
            let built = vm.allocateForeign(hoster, hosterPayload)
            return .object(vm.listHandle([built]))
        }
        register("\(hoster).getStatus()Leu/kanade/tachiyomi/animesource/model/Hoster$State;") { vm, args in
            .object(vm.enumConstant(
                owner: "eu.kanade.tachiyomi.animesource.model.Hoster$State",
                names: ["IDLE", "LOADING", "READY", "ERROR"],
                wanted: "IDLE"
            ))
        }
        register("\(hoster).setStatus(Leu/kanade/tachiyomi/animesource/model/Hoster$State;)V") { _, _ in .void }

        let track = "eu.kanade.tachiyomi.animesource.model.Track"
        register("\(track).<init>(Ljava/lang/String;Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Track.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeTrack(url: vm.handle(args, 1), lang: vm.handle(args, 2))
            return .void
        }
        register("\(track).getUrl()Ljava/lang/String;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeTrack.self)?.url ?? 0)
        }
        register("\(track).getLang()Ljava/lang/String;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeTrack.self)?.lang ?? 0)
        }
        register("\(track).component1()Ljava/lang/String;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeTrack.self)?.url ?? 0)
        }
        register("\(track).component2()Ljava/lang/String;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeTrack.self)?.lang ?? 0)
        }
        register("\(track).copy(Ljava/lang/String;Ljava/lang/String;)Leu/kanade/tachiyomi/animesource/model/Track;") { vm, args in
            .object(vm.allocateForeign(track, NativeTrack(url: vm.handle(args, 1), lang: vm.handle(args, 2))))
        }
        register("\(track).copy$default(Leu/kanade/tachiyomi/animesource/model/Track;Ljava/lang/String;Ljava/lang/String;ILjava/lang/Object;)Leu/kanade/tachiyomi/animesource/model/Track;") { vm, args in
            let source = vm.payload(at: vm.handle(args, 0), as: NativeTrack.self)
            let mask = vm.int(args, 4)
            let url = mask & 1 != 0 ? (source?.url ?? 0) : vm.handle(args, 1)
            let lang = mask & 2 != 0 ? (source?.lang ?? 0) : vm.handle(args, 2)
            return .object(vm.allocateForeign(track, NativeTrack(url: url, lang: lang)))
        }

        let stamp = "eu.kanade.tachiyomi.animesource.model.TimeStamp"
        registerWildcard("\(stamp).<init>") { vm, args, descriptor in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("TimeStamp.<init>") }
            let shape = vm.javaShape(descriptor)
            let values = shape.map { vm.shapeArguments($0, args) } ?? []
            var mask: Int32 = 0
            if let shape, shape.hasDefaultMarker {
                mask = vm.int(args, shape.offset(of: shape.parameters.count - 2))
            }
            let start = values.indices.contains(0) ? vm.double(args, 1) : 0
            let end = values.indices.contains(1) ? vm.double(args, 3) : 0
            let name = values.indices.contains(2) ? values[2] : 0
            let defaultType = vm.enumConstant(
                owner: "eu.kanade.tachiyomi.animesource.model.ChapterType",
                names: ["Opening", "Ending", "Recap", "MixedOp", "Other"],
                wanted: "Other"
            )
            let type: UInt32
            if values.indices.contains(3), mask & 8 == 0, values[3] != 0 {
                type = values[3]
            } else {
                type = defaultType
            }
            vm.foreign[vm.handle(args, 0)] = NativeTimestamp(start: start, end: end, name: name, type: type)
            return .void
        }
        register("\(stamp).copy(DDLjava/lang/String;Leu/kanade/tachiyomi/animesource/model/ChapterType;)Leu/kanade/tachiyomi/animesource/model/TimeStamp;") { vm, args in
            let payload = NativeTimestamp(
                start: vm.double(args, 1),
                end: vm.double(args, 3),
                name: vm.handle(args, 5),
                type: vm.handle(args, 6)
            )
            return .object(vm.allocateForeign(stamp, payload))
        }
        register("\(stamp).copy$default(Leu/kanade/tachiyomi/animesource/model/TimeStamp;DDLjava/lang/String;Leu/kanade/tachiyomi/animesource/model/ChapterType;ILjava/lang/Object;)Leu/kanade/tachiyomi/animesource/model/TimeStamp;") { vm, args in
            let source = vm.payload(at: vm.handle(args, 0), as: NativeTimestamp.self)
            let mask = vm.int(args, 7)
            let start = mask & 1 != 0 ? (source?.start ?? 0) : vm.double(args, 1)
            let end = mask & 2 != 0 ? (source?.end ?? 0) : vm.double(args, 3)
            let name = mask & 4 != 0 ? (source?.name ?? 0) : vm.handle(args, 5)
            let type = mask & 8 != 0
                ? (source?.type ?? vm.enumConstant(
                    owner: "eu.kanade.tachiyomi.animesource.model.ChapterType",
                    names: ["Opening", "Ending", "Recap", "MixedOp", "Other"],
                    wanted: "Other"
                ))
                : vm.handle(args, 6)
            return .object(vm.allocateForeign(stamp, NativeTimestamp(start: start, end: end, name: name, type: type)))
        }
        for (name, descriptor, key) in [
            ("getStart", "()D", "start"), ("getEnd", "()D", "end"),
            ("getName", "()Ljava/lang/String;", "name"), ("getType", "Leu/kanade/tachiyomi/animesource/model/ChapterType;", "type"),
        ] {
            register("\(stamp).\(name)\(descriptor)") { vm, args in
                guard let payload = vm.payload(at: vm.handle(args, 0), as: NativeTimestamp.self) else {
                    return key == "start" || key == "end" ? .double(0) : .object(0)
                }
                switch key {
                case "start": return .double(payload.start)
                case "end": return .double(payload.end)
                case "name": return .object(payload.name)
                default: return .object(payload.type)
                }
            }
        }
        let chapterType = "eu.kanade.tachiyomi.animesource.model.ChapterType"
        let chapterNames = ["Opening", "Ending", "Recap", "MixedOp", "Other"]
        register("\(chapterType).values()[L\(chapterType.replacingOccurrences(of: ".", with: "/"));") { vm, _ in
            let handles = chapterNames.map { vm.enumConstant(owner: chapterType, names: chapterNames, wanted: $0) }
            return .object(vm.allocate(.array(HeapArray(
                typeDescriptor: "[L\(chapterType.replacingOccurrences(of: ".", with: "/"));",
                words: handles
            ))))
        }
        register("\(chapterType).getEntries()Lkotlin/enums/EnumEntries;") { vm, _ in
            .object(vm.listHandle(chapterNames.map { vm.enumConstant(owner: chapterType, names: chapterNames, wanted: $0) }))
        }
    }

    private func installAnimeFilterStandIns() {
        let owner = "eu.kanade.tachiyomi.animesource.model.AnimeFilter"
        let listOwner = "eu.kanade.tachiyomi.animesource.model.AnimeFilterList"
        register("\(owner).<init>(Ljava/lang/String;Ljava/lang/Object;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("AnimeFilter.<init>") }
            let filter = NativeFilter(name: vm.text(args, 1), kind: .header)
            filter.state = vm.handle(args, 2)
            vm.foreign[vm.handle(args, 0)] = filter
            return .void
        }
        register("\(owner).getName()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.filter(args, 0)?.name ?? ""))
        }
        register("\(owner).getState()Ljava/lang/Object;") { vm, args in
            .object(vm.filter(args, 0)?.state ?? 0)
        }
        register("\(owner).setState(Ljava/lang/Object;)V") { vm, args in
            vm.filter(args, 0)?.state = vm.handle(args, 1)
            return .void
        }
        for kind in ["Text", "CheckBox", "TriState", "Select", "Sort", "Header", "Separator", "Group"] {
            register("\(owner)$\(kind).getName()Ljava/lang/String;") { vm, args in
                .object(vm.stringHandle(vm.filter(args, 0)?.name ?? ""))
            }
            register("\(owner)$\(kind).getState()Ljava/lang/Object;") { vm, args in
                .object(vm.filter(args, 0)?.state ?? 0)
            }
            register("\(owner)$\(kind).setState(Ljava/lang/Object;)V") { vm, args in
                vm.filter(args, 0)?.state = vm.handle(args, 1)
                return .void
            }
        }
        for (suffix, descriptor) in [
            ("<init>([Leu/kanade/tachiyomi/animesource/model/AnimeFilter;)V", "array"),
            ("<init>(Ljava/util/List;)V", "list"),
            ("<init>()V", "empty"),
        ] {
            register("\(listOwner).\(suffix)") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("AnimeFilterList.<init>") }
                var items: [UInt32] = []
                if descriptor == "array", case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                    items = array.words
                } else if descriptor == "list" {
                    items = vm.elements(of: vm.handle(args, 1)) ?? []
                }
                vm.foreign[vm.handle(args, 0)] = NativeList(items)
                return .void
            }
        }
        for (name, descriptor) in [
            ("isEmpty", "()Z"), ("iterator", "()Ljava/util/Iterator;"), ("size", "()I"),
            ("get", "(I)Leu/kanade/tachiyomi/animesource/model/AnimeFilter;"),
            ("getList", "()Ljava/util/List;"),
        ] {
            register("\(listOwner).\(name)\(descriptor)") { vm, args in
                let items = vm.payload(at: vm.handle(args, 0), as: NativeList.self)?.items ?? []
                switch name {
                case "isEmpty": return .int(items.isEmpty ? 1 : 0)
                case "iterator": return .object(vm.allocateForeign("java.util.Iterator", NativeIterator(items)))
                case "size": return .int(Int32(items.count))
                case "get":
                    let index = Int(vm.int(args, 1))
                    return .object(items.indices.contains(index) ? items[index] : 0)
                default: return .object(vm.listHandle(items))
                }
            }
        }
        for constructor in [
            "<init>(Ljava/lang/String;Ljava/lang/String;ILkotlin/jvm/internal/DefaultConstructorMarker;)V",
            "<init>(Ljava/lang/String;Ljava/lang/String;)V",
            "<init>(Ljava/lang/String;)V",
        ] {
            register("\(owner)$Text.\(constructor)") { vm, args in
                let filter = NativeFilter(name: vm.text(args, 1), kind: .text)
                filter.state = constructor.contains("DefaultConstructorMarker")
                    ? ((vm.int(args, 3) & 2) != 0 ? vm.stringHandle("") : vm.handle(args, 2))
                    : (args.count > 2 ? vm.handle(args, 2) : vm.stringHandle(""))
                vm.foreign[vm.handle(args, 0)] = filter
                return .void
            }
        }
        for constructor in [
            "<init>(Ljava/lang/String;ZILkotlin/jvm/internal/DefaultConstructorMarker;)V",
            "<init>(Ljava/lang/String;Z)V",
        ] {
            register("\(owner)$CheckBox.\(constructor)") { vm, args in
                let filter = NativeFilter(name: vm.text(args, 1), kind: .checkbox)
                let value = constructor.contains("DefaultConstructorMarker")
                    ? ((vm.int(args, 3) & 2) == 0 && vm.int(args, 2) != 0)
                    : vm.int(args, 2) != 0
                filter.state = vm.boxedBoolean(value)
                vm.foreign[vm.handle(args, 0)] = filter
                return .void
            }
        }
        for constructor in [
            "<init>(Ljava/lang/String;IILkotlin/jvm/internal/DefaultConstructorMarker;)V",
            "<init>(Ljava/lang/String;I)V",
            "<init>(Ljava/lang/String;)V",
        ] {
            register("\(owner)$TriState.\(constructor)") { vm, args in
                let filter = NativeFilter(name: vm.text(args, 1), kind: .tristate)
                filter.state = vm.boxedInt(args.count > 2 ? vm.int(args, 2) : 0)
                vm.foreign[vm.handle(args, 0)] = filter
                return .void
            }
        }
        for constructor in [
            "<init>(Ljava/lang/String;[Ljava/lang/Object;I)V",
            "<init>(Ljava/lang/String;[Ljava/lang/String;I)V",
            "<init>(Ljava/lang/String;[Ljava/lang/Object;ILkotlin/jvm/internal/DefaultConstructorMarker;)V",
            "<init>(Ljava/lang/String;[Ljava/lang/Object;IILkotlin/jvm/internal/DefaultConstructorMarker;)V",
            "<init>(Ljava/lang/String;[Ljava/lang/String;IILkotlin/jvm/internal/DefaultConstructorMarker;)V",
        ] {
            register("\(owner)$Select.\(constructor)") { vm, args in
                let filter = NativeFilter(name: vm.text(args, 1), kind: .select)
                filter.items = vm.handle(args, 2)
                let masked = constructor.contains("DefaultConstructorMarker")
                let state: Int32
                if masked {
                    let mask = vm.int(args, 4)
                    state = mask & 4 != 0 ? 0 : vm.int(args, 3)
                } else {
                    state = vm.int(args, 3)
                }
                filter.state = vm.boxedInt(state)
                vm.foreign[vm.handle(args, 0)] = filter
                return .void
            }
        }
        register("\(owner)$Select.getValues()[Ljava/lang/Object;") { vm, args in
            .object(vm.filter(args, 0)?.items ?? 0)
        }
        register("\(owner)$Select.getDisplayValues()Ljava/util/List;") { vm, args in
            let values = vm.filterItemHandles(vm.filter(args, 0)?.items ?? 0)
                .map { vm.stringHandle(vm.stringValue(of: $0)) }
            return .object(vm.listHandle(values))
        }
        for method in ["isIgnored", "isIncluded", "isExcluded"] {
            register("\(owner)$TriState.\(method)()Z") { vm, args in
                let state = vm.filterIntState(args, 0)
                switch method {
                case "isIncluded": return .int(state == 1 ? 1 : 0)
                case "isExcluded": return .int(state == 2 ? 1 : 0)
                default: return .int(state == 0 ? 1 : 0)
                }
            }
        }
        for constructor in [
            "<init>(Ljava/lang/String;Ljava/util/List;)V",
            "<init>(Ljava/lang/String;)V",
        ] {
            register("\(owner)$Group.\(constructor)") { vm, args in
                let filter = NativeFilter(name: vm.text(args, 1), kind: .group)
                let items = args.count > 2 ? vm.handle(args, 2) : vm.listHandle([])
                filter.items = items
                filter.state = items
                vm.foreign[vm.handle(args, 0)] = filter
                return .void
            }
        }
        for constructor in [
            "<init>(Ljava/lang/String;)V",
            "<init>(Ljava/lang/String;ILkotlin/jvm/internal/DefaultConstructorMarker;)V",
        ] {
            register("\(owner)$Header.\(constructor)") { vm, args in
                vm.foreign[vm.handle(args, 0)] = NativeFilter(name: vm.text(args, 1), kind: .header)
                return .void
            }
            register("\(owner)$Separator.\(constructor)") { vm, args in
                vm.foreign[vm.handle(args, 0)] = NativeFilter(name: vm.text(args, 1), kind: .separator)
                return .void
            }
        }
        register("\(owner)$Separator.<init>()V") { vm, args in
            vm.foreign[vm.handle(args, 0)] = NativeFilter(name: "", kind: .separator)
            return .void
        }
        let selection = "L" + owner.replacingOccurrences(of: ".", with: "/") + "$Sort$Selection;"
        register("\(owner)$Sort$Selection.<init>(IZ)V") { vm, args in
            vm.foreign[vm.handle(args, 0)] = NativeSortSelection(index: vm.int(args, 1), ascending: vm.int(args, 2) != 0)
            return .void
        }
        register("\(owner)$Sort$Selection.getIndex()I") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeSortSelection.self)?.index ?? 0)
        }
        register("\(owner)$Sort$Selection.getAscending()Z") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeSortSelection.self)?.ascending == true ? 1 : 0)
        }
        for constructor in [
            "<init>(Ljava/lang/String;[Ljava/lang/String;\(selection))V",
            "<init>(Ljava/lang/String;[Ljava/lang/String;\(selection)ILkotlin/jvm/internal/DefaultConstructorMarker;)V",
        ] {
            register("\(owner)$Sort.\(constructor)") { vm, args in
                let filter = NativeFilter(name: vm.text(args, 1), kind: .sort)
                filter.sortSelectionClass = "\(owner)$Sort$Selection"
                filter.items = vm.handle(args, 2)
                filter.state = args.count > 3 ? vm.handle(args, 3) : 0
                vm.foreign[vm.handle(args, 0)] = filter
                return .void
            }
        }
        register("\(owner)$Sort.getValues()[Ljava/lang/String;") { vm, args in
            .object(vm.filter(args, 0)?.items ?? 0)
        }
        register("\(owner)$Sort.getDisplayValues()Ljava/util/List;") { vm, args in
            let values = vm.filterItemHandles(vm.filter(args, 0)?.items ?? 0)
                .map { vm.stringHandle(vm.stringValue(of: $0)) }
            return .object(vm.listHandle(values))
        }
        register("\(listOwner).component1()Ljava/util/List;") { vm, args in
            let items = vm.payload(at: vm.handle(args, 0), as: NativeList.self)?.items ?? []
            return .object(vm.listHandle(items))
        }
    }

    func anime(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeAnime {
        guard let payload = payload(at: handle(arguments, index), as: NativeAnime.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not an SAnime")
        }
        return payload
    }

    func episode(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeEpisode {
        guard let payload = payload(at: handle(arguments, index), as: NativeEpisode.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not an SEpisode")
        }
        return payload
    }

    private func set(_ key: String, in anime: NativeAnime, to value: UInt32) {
        switch key {
        case "url": anime.url = value
        case "title": anime.title = value
        case "artist": anime.artist = value
        case "author": anime.author = value
        case "description": anime.description = value
        case "genre": anime.genre = value
        case "thumbnailURL": anime.thumbnailURL = value
        case "backgroundURL": anime.backgroundURL = value
        default: break
        }
    }

    private func get(_ key: String, in anime: NativeAnime) -> UInt32 {
        switch key {
        case "url": return anime.url
        case "title": return anime.title
        case "artist": return anime.artist
        case "author": return anime.author
        case "description": return anime.description
        case "genre": return anime.genre
        case "thumbnailURL": return anime.thumbnailURL
        case "backgroundURL": return anime.backgroundURL
        default: return 0
        }
    }

    private func setEpisode(_ key: String, in episode: NativeEpisode, value: UInt32) {
        switch key {
        case "url": episode.url = value
        case "name": episode.name = value
        case "scanlator": episode.scanlator = value
        case "summary": episode.summary = value
        case "previewURL": episode.previewURL = value
        default: break
        }
    }

    private func getEpisode(_ key: String, in episode: NativeEpisode) -> UInt32 {
        switch key {
        case "url": return episode.url
        case "name": return episode.name
        case "scanlator": return episode.scanlator
        case "summary": return episode.summary
        case "previewURL": return episode.previewURL
        default: return 0
        }
    }
}

// MARK: - Anime base classes
extension VirtualMachine {
    func installAnimeSourceAPIs() {
        installAnimeModels()
        let http = "eu.kanade.tachiyomi.animesource.online.AnimeHttpSource"
        let parsed = "eu.kanade.tachiyomi.animesource.online.ParsedAnimeHttpSource"
        installSourceIdentityDefaults(on: http)

        register("\(http).getNetwork()Leu/kanade/tachiyomi/network/NetworkHelper;") { vm, args in
            .object(vm.sourceNetwork(vm.handle(args, 0)))
        }
        register("\(http).getClient()Lokhttp3/OkHttpClient;") { vm, args in
            let source = vm.handle(args, 0)
            let state = vm.sourceState(source)
            if state.client != 0 { return .object(state.client) }
            let network = vm.sourceNetwork(source)
            if let outcome = try? vm.call(
                method: "getClient",
                descriptor: "()Lokhttp3/OkHttpClient;",
                on: network
            ), case .object(let client) = outcome.value, client != 0 {
                state.client = client
                return .object(client)
            }
            let client = vm.allocateForeign("okhttp3.OkHttpClient", NativeClient())
            state.client = client
            return .object(client)
        }
        register("\(http).getHeaders()Lokhttp3/Headers;") { vm, args in
            .object(vm.sourceHeaders(vm.handle(args, 0)))
        }
        register("\(http).headersBuilder()Lokhttp3/Headers$Builder;") { vm, _ in
            let headers = NativeHeaders()
            headers.entries.append(("User-Agent", browserUserAgent))
            return .object(vm.allocateForeign("okhttp3.Headers$Builder", headers))
        }
        register("\(http).getHomeUrl()Ljava/lang/String;") { vm, args in
            .object(vm.stringHandle(vm.sourceBaseUrl(vm.handle(args, 0))))
        }
        register("\(http).getAnimeUrl(Leu/kanade/tachiyomi/animesource/model/SAnime;)Ljava/lang/String;") { vm, args in
            let source = vm.handle(args, 0)
            let anime = vm.handle(args, 1)
            if let request = vm.extensionCall(
                source,
                "animeDetailsRequest",
                "(Leu/kanade/tachiyomi/animesource/model/SAnime;)Lokhttp3/Request;",
                [.object(anime)]
            ), case .object(let requestHandle) = request,
               let payload = vm.payload(at: requestHandle, as: NativeRequest.self) {
                return .object(vm.stringHandle(payload.url.string))
            }
            let url = vm.payload(at: anime, as: NativeAnime.self).flatMap { vm.string(at: $0.url) } ?? ""
            return .object(vm.stringHandle(vm.sourceURL(source, path: url)))
        }
        register("\(http).getEpisodeUrl(Leu/kanade/tachiyomi/animesource/model/SEpisode;)Ljava/lang/String;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 1), as: NativeEpisode.self)?.url ?? 0)
        }
        register("\(http).getFilterList()Leu/kanade/tachiyomi/animesource/model/AnimeFilterList;") { vm, _ in
            .object(vm.allocateForeign("eu.kanade.tachiyomi.animesource.model.AnimeFilterList", NativeList([])))
        }
        register("\(http).sortVideos(Ljava/util/List;)Ljava/util/List;") { vm, args in
            .object(vm.handle(args, 1))
        }
        register("\(http).sortHosters(Ljava/util/List;)Ljava/util/List;") { vm, args in
            .object(vm.handle(args, 1))
        }
        register("\(http).sort(Ljava/util/List;)Ljava/util/List;") { vm, args in
            .object(vm.handle(args, 1))
        }
        register("\(http).prepareNewEpisode(Leu/kanade/tachiyomi/animesource/model/SEpisode;Leu/kanade/tachiyomi/animesource/model/SAnime;)V") { _, _ in .void }
        register("\(http).setUrlWithoutDomain(Leu/kanade/tachiyomi/animesource/model/SAnime;Ljava/lang/String;)V") { vm, args in
            let anime = try vm.anime(args, 1, "AnimeHttpSource.setUrlWithoutDomain")
            anime.url = vm.stringHandle(vm.urlWithoutDomain(vm.text(args, 2)))
            return .void
        }
        register("\(http).setUrlWithoutDomain(Leu/kanade/tachiyomi/animesource/model/SEpisode;Ljava/lang/String;)V") { vm, args in
            let episode = try vm.episode(args, 1, "AnimeHttpSource.setUrlWithoutDomain")
            episode.url = vm.stringHandle(vm.urlWithoutDomain(vm.text(args, 2)))
            return .void
        }
        register("\(http).toString()Ljava/lang/String;") { vm, args in
            let source = vm.handle(args, 0)
            let name = vm.extensionString(source, "getName", "()Ljava/lang/String;") ?? ""
            let lang = vm.extensionString(source, "getLang", "()Ljava/lang/String;") ?? ""
            return .object(vm.stringHandle("\(name) (\(lang.uppercased()))"))
        }
        register("\(http).getVideoThumbnails(Leu/kanade/tachiyomi/animesource/model/Video;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { _, _ in .object(0) }
        register("\(http).getImageTile(Ljava/lang/String;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { _, _ in .object(0) }

        func request(_ vm: VirtualMachine, source: UInt32, name: String, descriptor: String, args: [RuntimeValue], fallbackPath: String?) -> UInt32 {
            if let outcome = vm.extensionCall(source, name, descriptor, args), case .object(let handle) = outcome {
                if handle != 0 { return handle }
            }
            guard let fallbackPath, !fallbackPath.isEmpty else { return 0 }
            return vm.makeExtensionRequest(source: source, url: vm.sourceURL(source, path: fallbackPath))
        }

        register("\(http).getPopularAnime(ILkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let page = vm.int(args, 1)
            let requestHandle = request(vm, source: source, name: "popularAnimeRequest", descriptor: "(I)Lokhttp3/Request;", args: [.int(page)], fallbackPath: nil)
            if requestHandle == 0 {
                return try vm.rxFetchAnimePage(
                    source,
                    method: "fetchPopularAnime",
                    arguments: [.int(page)],
                    descriptor: "(I)Lrx/Observable;"
                )
            }
            let response = try vm.executeSourceRequest(source, request: requestHandle)
            defer { vm.closeResponse(response) }
            if let parsed = try vm.extensionCall(source, "popularAnimeParse", "(Lokhttp3/Response;)Leu/kanade/tachiyomi/animesource/model/AnimesPage;", [.object(response)]) {
                return parsed
            }
            throw InterpreterError.missingMethod("popularAnimeParse(Response)")
        }
        register("\(http).getLatestUpdates(ILkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let page = vm.int(args, 1)
            let requestHandle = request(vm, source: source, name: "latestUpdatesRequest", descriptor: "(I)Lokhttp3/Request;", args: [.int(page)], fallbackPath: nil)
            if requestHandle == 0 {
                return try vm.rxFetchAnimePage(
                    source,
                    method: "fetchLatestUpdates",
                    arguments: [.int(page)],
                    descriptor: "(I)Lrx/Observable;"
                )
            }
            let response = try vm.executeSourceRequest(source, request: requestHandle)
            defer { vm.closeResponse(response) }
            if let parsed = try vm.extensionCall(source, "latestUpdatesParse", "(Lokhttp3/Response;)Leu/kanade/tachiyomi/animesource/model/AnimesPage;", [.object(response)]) {
                return parsed
            }
            throw InterpreterError.missingMethod("latestUpdatesParse(Response)")
        }
        register("\(http).getSearchAnime(ILjava/lang/String;Leu/kanade/tachiyomi/animesource/model/AnimeFilterList;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let page = vm.int(args, 1)
            let query = vm.handle(args, 2)
            let filters = vm.handle(args, 3)
            let requestHandle = request(
                vm,
                source: source,
                name: "searchAnimeRequest",
                descriptor: "(ILjava/lang/String;Leu/kanade/tachiyomi/animesource/model/AnimeFilterList;)Lokhttp3/Request;",
                args: [.int(page), .object(query), .object(filters)],
                fallbackPath: nil
            )
            if requestHandle == 0 {
                return try vm.rxFetchAnimePage(
                    source,
                    method: "fetchSearchAnime",
                    arguments: [.int(page), .object(query), .object(filters)],
                    descriptor: "(ILjava/lang/String;Leu/kanade/tachiyomi/animesource/model/AnimeFilterList;)Lrx/Observable;"
                )
            }
            let response = try vm.executeSourceRequest(source, request: requestHandle)
            defer { vm.closeResponse(response) }
            if let parsed = try vm.extensionCall(source, "searchAnimeParse", "(Lokhttp3/Response;)Leu/kanade/tachiyomi/animesource/model/AnimesPage;", [.object(response)]) {
                return parsed
            }
            throw InterpreterError.missingMethod("searchAnimeParse(Response)")
        }
        register("\(http).getAnimeDetails(Leu/kanade/tachiyomi/animesource/model/SAnime;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let anime = vm.handle(args, 1)
            let url = vm.payload(at: anime, as: NativeAnime.self).flatMap { vm.string(at: $0.url) } ?? ""
            if let fetched = try vm.rxFetchAnimeOne(source, method: "fetchAnimeDetails", arguments: [.object(anime)]) {
                return fetched
            }
            let requestHandle = request(vm, source: source, name: "animeDetailsRequest", descriptor: "(Leu/kanade/tachiyomi/animesource/model/SAnime;)Lokhttp3/Request;", args: [.object(anime)], fallbackPath: url)
            let response = try vm.executeSourceRequest(source, request: requestHandle)
            defer { vm.closeResponse(response) }
            if let parsed = try vm.extensionCall(source, "animeDetailsParse", "(Lokhttp3/Response;)Leu/kanade/tachiyomi/animesource/model/SAnime;", [.object(response)]) {
                if case .object(let handle) = parsed, let stored = vm.payload(at: handle, as: NativeAnime.self) {
                    stored.initialized = true
                }
                return parsed
            }
            return .object(anime)
        }
        register("\(http).getEpisodeList(Leu/kanade/tachiyomi/animesource/model/SAnime;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let anime = vm.handle(args, 1)
            let url = vm.payload(at: anime, as: NativeAnime.self).flatMap { vm.string(at: $0.url) } ?? ""
            if let fetched = try vm.rxFetchAnimeOne(source, method: "fetchEpisodeList", arguments: [.object(anime)]) {
                return fetched
            }
            let requestHandle = request(vm, source: source, name: "episodeListRequest", descriptor: "(Leu/kanade/tachiyomi/animesource/model/SAnime;)Lokhttp3/Request;", args: [.object(anime)], fallbackPath: url)
            let response = try vm.executeSourceRequest(source, request: requestHandle)
            defer { vm.closeResponse(response) }
            if let parsed = try vm.extensionCall(source, "episodeListParse", "(Lokhttp3/Response;)Ljava/util/List;", [.object(response)]) {
                return parsed
            }
            return .object(vm.listHandle([]))
        }
        register("\(http).getSeasonList(Leu/kanade/tachiyomi/animesource/model/SAnime;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let anime = vm.handle(args, 1)
            let url = vm.payload(at: anime, as: NativeAnime.self).flatMap { vm.string(at: $0.url) } ?? ""
            let requestHandle = request(vm, source: source, name: "seasonListRequest", descriptor: "(Leu/kanade/tachiyomi/animesource/model/SAnime;)Lokhttp3/Request;", args: [.object(anime)], fallbackPath: url)
            let response = try vm.executeSourceRequest(source, request: requestHandle)
            defer { vm.closeResponse(response) }
            if let parsed = try vm.extensionCall(source, "seasonListParse", "(Lokhttp3/Response;)Ljava/util/List;", [.object(response)]) {
                return parsed
            }
            return .object(vm.listHandle([]))
        }
        register("\(http).getHosterList(Leu/kanade/tachiyomi/animesource/model/SEpisode;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let episode = vm.handle(args, 1)
            let url = vm.payload(at: episode, as: NativeEpisode.self).flatMap { vm.string(at: $0.url) } ?? ""
            let requestHandle = request(vm, source: source, name: "hosterListRequest", descriptor: "(Leu/kanade/tachiyomi/animesource/model/SEpisode;)Lokhttp3/Request;", args: [.object(episode)], fallbackPath: url)
            let response = try vm.executeSourceRequest(source, request: requestHandle)
            defer { vm.closeResponse(response) }
            if let parsed = try vm.extensionCall(source, "hosterListParse", "(Lokhttp3/Response;)Ljava/util/List;", [.object(response)]) {
                return parsed
            }
            return .object(vm.listHandle([]))
        }
        register("\(http).getVideoList(Leu/kanade/tachiyomi/animesource/model/SEpisode;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let episode = vm.handle(args, 1)
            let url = vm.payload(at: episode, as: NativeEpisode.self).flatMap { vm.string(at: $0.url) } ?? ""
            if let fetched = try vm.rxFetchAnimeOne(source, method: "fetchVideoList", arguments: [.object(episode)]) {
                return fetched
            }
            let requestHandle = request(vm, source: source, name: "videoListRequest", descriptor: "(Leu/kanade/tachiyomi/animesource/model/SEpisode;)Lokhttp3/Request;", args: [.object(episode)], fallbackPath: url)
            let response = try vm.executeSourceRequest(source, request: requestHandle)
            defer { vm.closeResponse(response) }
            if let parsed = try vm.extensionCall(source, "videoListParse", "(Lokhttp3/Response;)Ljava/util/List;", [.object(response)]) {
                return parsed
            }
            return .object(vm.listHandle([]))
        }
        register("\(http).getVideoList(Leu/kanade/tachiyomi/animesource/model/Hoster;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let hoster = vm.handle(args, 1)
            let url = vm.payload(at: hoster, as: NativeHoster.self).flatMap { vm.string(at: $0.hosterUrl) } ?? ""
            let requestHandle = request(vm, source: source, name: "videoListRequest", descriptor: "(Leu/kanade/tachiyomi/animesource/model/Hoster;)Lokhttp3/Request;", args: [.object(hoster)], fallbackPath: url)
            let response = try vm.executeSourceRequest(source, request: requestHandle)
            defer { vm.closeResponse(response) }
            if let parsed = try vm.extensionCall(source, "videoListParse", "(Lokhttp3/Response;Leu/kanade/tachiyomi/animesource/model/Hoster;)Ljava/util/List;", [.object(response), .object(hoster)]) {
                return parsed
            }
            if let parsed = try vm.extensionCall(source, "videoListParse", "(Lokhttp3/Response;)Ljava/util/List;", [.object(response)]) {
                return parsed
            }
            return .object(vm.listHandle([]))
        }
        register("\(http).resolveVideo(Leu/kanade/tachiyomi/animesource/model/Video;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            .object(vm.handle(args, 1))
        }
        register("\(http).getVideoUrl(Leu/kanade/tachiyomi/animesource/model/Video;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let video = vm.handle(args, 1)
            if let fetched = try vm.rxFetchAnimeOne(source, method: "fetchVideoUrl", arguments: [.object(video)]) {
                return fetched
            }
            let payload = vm.payload(at: video, as: NativeVideo.self)
            let current = payload.flatMap { vm.string(at: $0.videoUrl) } ?? ""
            let pageURL = payload.flatMap { vm.string(at: $0.pageURL) } ?? ""
            let fallback = !pageURL.isEmpty ? pageURL : (current == "null" ? "" : current)
            let requestHandle = request(
                vm,
                source: source,
                name: "videoUrlRequest",
                descriptor: "(Leu/kanade/tachiyomi/animesource/model/Video;)Lokhttp3/Request;",
                args: [.object(video)],
                fallbackPath: fallback.isEmpty ? nil : fallback
            )
            guard requestHandle != 0 else { return .object(vm.stringHandle(current)) }
            let response = try vm.executeSourceRequest(source, request: requestHandle)
            defer { vm.closeResponse(response) }
            if let parsed = try vm.extensionCall(source, "videoUrlParse", "(Lokhttp3/Response;)Ljava/lang/String;", [.object(response)]) {
                return parsed
            }
            return .object(vm.stringHandle(current))
        }

        let sourceInterface = "eu.kanade.tachiyomi.animesource.AnimeSource"
        register("\(sourceInterface).getFilterList()Leu/kanade/tachiyomi/animesource/model/AnimeFilterList;") { vm, _ in
            .object(vm.allocateForeign("eu.kanade.tachiyomi.animesource.model.AnimeFilterList", NativeList([])))
        }
        register("\(sourceInterface).getHosterList(Leu/kanade/tachiyomi/animesource/model/SEpisode;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            .object(vm.listHandle([]))
        }
        register("\(sourceInterface).getAnimeDetails(Leu/kanade/tachiyomi/animesource/model/SAnime;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let anime = vm.handle(args, 1)
            if let fetched = try vm.rxFetchAnimeOne(source, method: "fetchAnimeDetails", arguments: [.object(anime)]) {
                return fetched
            }
            return .object(anime)
        }
        register("\(sourceInterface).getEpisodeList(Leu/kanade/tachiyomi/animesource/model/SAnime;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let anime = vm.handle(args, 1)
            if let fetched = try vm.rxFetchAnimeOne(source, method: "fetchEpisodeList", arguments: [.object(anime)]) {
                return fetched
            }
            return .object(vm.listHandle([]))
        }
        register("\(sourceInterface).getVideoList(Leu/kanade/tachiyomi/animesource/model/SEpisode;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;") { vm, args in
            let source = vm.handle(args, 0)
            let episode = vm.handle(args, 1)
            if let fetched = try vm.rxFetchAnimeOne(source, method: "fetchVideoList", arguments: [.object(episode)]) {
                return fetched
            }
            return .object(vm.listHandle([]))
        }
        for (kind, updateName, detailName, listName) in [
            ("Episode", "getAnimeEpisodeUpdate", "getAnimeDetails", "getEpisodeList"),
            ("Season", "getAnimeSeasonUpdate", "getAnimeDetails", "getSeasonList"),
        ] {
            let listDescriptor = kind == "Episode"
                ? "(Leu/kanade/tachiyomi/animesource/model/SAnime;Ljava/util/List;ZZLkotlin/coroutines/Continuation;)Ljava/lang/Object;"
                : "(Leu/kanade/tachiyomi/animesource/model/SAnime;Ljava/util/List;ZZLkotlin/coroutines/Continuation;)Ljava/lang/Object;"
            register("\(sourceInterface).\(updateName)\(listDescriptor)") { vm, args in
                let source = vm.handle(args, 0)
                let anime = vm.handle(args, 1)
                let fetchDetails = vm.int(args, 3) != 0
                let fetchList = vm.int(args, 4) != 0
                var details = anime
                var list: UInt32 = vm.listHandle([])
                if fetchDetails {
                    if let outcome = try? vm.call(
                        method: detailName,
                        descriptor: "(Leu/kanade/tachiyomi/animesource/model/SAnime;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                        on: source,
                        arguments: [.object(anime), .object(0)]
                    ), case .object(let handle) = outcome.value {
                        details = handle == 0 ? anime : handle
                    }
                }
                if fetchList {
                    if let outcome = try? vm.call(
                        method: listName,
                        descriptor: "(Leu/kanade/tachiyomi/animesource/model/SAnime;Lkotlin/coroutines/Continuation;)Ljava/lang/Object;",
                        on: source,
                        arguments: [.object(anime), .object(0)]
                    ), case .object(let handle) = outcome.value {
                        list = handle
                    }
                }
                let className = "eu.kanade.tachiyomi.animesource.model.SAnime\(kind)Update"
                return .object(vm.allocateForeign(className, NativeMangaUpdate(manga: details, chapters: list)))
            }
        }

        // ParsedAnimeHttpSource default parsers.
        func select(_ vm: VirtualMachine, document: UInt32, selector: String) -> [UInt32] {
            guard case .object(let elements)? = try? vm.call(
                method: "select",
                descriptor: "(Ljava/lang/String;)Lorg/jsoup/select/Elements;",
                on: document,
                arguments: [.object(vm.stringHandle(selector))]
            ).value else { return [] }
            return vm.elements(of: elements) ?? []
        }
        func hasNext(_ vm: VirtualMachine, source: UInt32, document: UInt32, selectorMethod: String) -> Bool {
            guard let selector = vm.extensionString(source, selectorMethod, "()Ljava/lang/String;"), !selector.isEmpty else { return false }
            guard case .object(let next)? = try? vm.call(
                method: "selectFirst",
                descriptor: "(Ljava/lang/String;)Lorg/jsoup/nodes/Element;",
                on: document,
                arguments: [.object(vm.stringHandle(selector))]
            ).value else { return false }
            return next != 0
        }
        func parseAnimePage(_ vm: VirtualMachine, _ source: UInt32, response: UInt32, suffix: String) throws -> RuntimeValue {
            let document = try vm.responseDocument(response)
            guard let selector = vm.extensionString(source, "\(suffix)Selector", "()Ljava/lang/String;") else {
                return .object(vm.makeMangasPage([], hasNextPage: false))
            }
            let elements = select(vm, document: document, selector: selector)
            var items: [UInt32] = []
            for element in elements {
                if let item = vm.extensionCall(source, "\(suffix)FromElement", "(Lorg/jsoup/nodes/Element;)Leu/kanade/tachiyomi/animesource/model/SAnime;", [.object(element)]),
                   case .object(let handle) = item, handle != 0 {
                    items.append(handle)
                }
            }
            return .object(vm.makeMangasPage(items, hasNextPage: hasNext(vm, source: source, document: document, selectorMethod: "\(suffix)NextPageSelector")))
        }
        register("\(parsed).popularAnimeParse(Lokhttp3/Response;)Leu/kanade/tachiyomi/animesource/model/AnimesPage;") { vm, args in
            try parseAnimePage(vm, vm.handle(args, 0), response: vm.handle(args, 1), suffix: "popularAnime")
        }
        register("\(parsed).latestUpdatesParse(Lokhttp3/Response;)Leu/kanade/tachiyomi/animesource/model/AnimesPage;") { vm, args in
            try parseAnimePage(vm, vm.handle(args, 0), response: vm.handle(args, 1), suffix: "latestUpdates")
        }
        register("\(parsed).searchAnimeParse(Lokhttp3/Response;)Leu/kanade/tachiyomi/animesource/model/AnimesPage;") { vm, args in
            try parseAnimePage(vm, vm.handle(args, 0), response: vm.handle(args, 1), suffix: "searchAnime")
        }
        func parseList(_ vm: VirtualMachine, _ source: UInt32, response: UInt32, selectorMethod: String, elementMethod: String, elementType: String) throws -> RuntimeValue {
            let document = try vm.responseDocument(response)
            guard let selector = vm.extensionString(source, selectorMethod, "()Ljava/lang/String;") else {
                return .object(vm.listHandle([]))
            }
            let elements = select(vm, document: document, selector: selector)
            var items: [UInt32] = []
            for element in elements {
                if let item = vm.extensionCall(source, elementMethod, "(Lorg/jsoup/nodes/Element;)Leu/kanade/tachiyomi/animesource/model/\(elementType);", [.object(element)]),
                   case .object(let handle) = item, handle != 0 {
                    items.append(handle)
                }
            }
            return .object(vm.listHandle(items))
        }
        register("\(parsed).animeDetailsParse(Lokhttp3/Response;)Leu/kanade/tachiyomi/animesource/model/SAnime;") { vm, args in
            let source = vm.handle(args, 0)
            let document = try vm.responseDocument(vm.handle(args, 1))
            if let parsedValue = try vm.extensionCall(source, "animeDetailsParse", "(Lorg/jsoup/nodes/Document;)Leu/kanade/tachiyomi/animesource/model/SAnime;", [.object(document)]) {
                if case .object(let handle) = parsedValue, let stored = vm.payload(at: handle, as: NativeAnime.self) {
                    stored.initialized = true
                }
                return parsedValue
            }
            throw InterpreterError.missingMethod("animeDetailsParse(Document)")
        }
        register("\(parsed).episodeListParse(Lokhttp3/Response;)Ljava/util/List;") { vm, args in
            try parseList(vm, vm.handle(args, 0), response: vm.handle(args, 1), selectorMethod: "episodeListSelector", elementMethod: "episodeFromElement", elementType: "SEpisode")
        }
        register("\(parsed).seasonListParse(Lokhttp3/Response;)Ljava/util/List;") { vm, args in
            try parseList(vm, vm.handle(args, 0), response: vm.handle(args, 1), selectorMethod: "seasonListSelector", elementMethod: "seasonFromElement", elementType: "SAnime")
        }
        register("\(parsed).hosterListParse(Lokhttp3/Response;)Ljava/util/List;") { vm, args in
            try parseList(vm, vm.handle(args, 0), response: vm.handle(args, 1), selectorMethod: "hosterListSelector", elementMethod: "hosterFromElement", elementType: "Hoster")
        }
        register("\(parsed).videoListParse(Lokhttp3/Response;)Ljava/util/List;") { vm, args in
            try parseList(vm, vm.handle(args, 0), response: vm.handle(args, 1), selectorMethod: "videoListSelector", elementMethod: "videoFromElement", elementType: "Video")
        }
        register("\(parsed).videoListParse(Lokhttp3/Response;Leu/kanade/tachiyomi/animesource/model/Hoster;)Ljava/util/List;") { vm, args in
            try parseList(vm, vm.handle(args, 0), response: vm.handle(args, 1), selectorMethod: "videoListSelector", elementMethod: "videoFromElement", elementType: "Video")
        }
        register("\(parsed).videoUrlParse(Lokhttp3/Response;)Ljava/lang/String;") { vm, args in
            let source = vm.handle(args, 0)
            let document = try vm.responseDocument(vm.handle(args, 1))
            if let parsedValue = try vm.extensionCall(source, "videoUrlParse", "(Lorg/jsoup/nodes/Document;)Ljava/lang/String;", [.object(document)]) {
                return parsedValue
            }
            throw InterpreterError.missingMethod("videoUrlParse(Document)")
        }
    }

    func rxFetchAnimeOne(_ source: UInt32, method: String, arguments: [RuntimeValue]) throws -> RuntimeValue? {
        let descriptor: String
        switch method {
        case "fetchAnimeDetails", "fetchEpisodeList":
            descriptor = "(Leu/kanade/tachiyomi/animesource/model/SAnime;)Lrx/Observable;"
        case "fetchVideoUrl":
            descriptor = "(Leu/kanade/tachiyomi/animesource/model/Video;)Lrx/Observable;"
        default:
            descriptor = "(Leu/kanade/tachiyomi/animesource/model/SEpisode;)Lrx/Observable;"
        }
        guard responds(to: method, descriptor: descriptor, on: source) else { return nil }
        let outcome = try call(method: method, descriptor: descriptor, on: source, arguments: arguments)
        guard case .object(let handle) = outcome.value else { return nil }
        let stream = try rxStream(handle)
        return try stream.producer(self).first.map { .object($0) }
    }

    func rxFetchAnimePage(
        _ source: UInt32,
        method: String,
        arguments: [RuntimeValue],
        descriptor: String
    ) throws -> RuntimeValue {
        guard responds(to: method, descriptor: descriptor, on: source) else {
            return .object(makeMangasPage([], hasNextPage: false))
        }
        let outcome = try call(method: method, descriptor: descriptor, on: source, arguments: arguments)
        guard case .object(let handle) = outcome.value else {
            return .object(makeMangasPage([], hasNextPage: false))
        }
        let stream = try rxStream(handle)
        return .object(try stream.producer(self).first ?? makeMangasPage([], hasNextPage: false))
    }
}
