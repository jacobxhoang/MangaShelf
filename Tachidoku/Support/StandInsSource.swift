//
//  StandInsSource.swift
//  Yomu
//
//  The Mihon source model as an extension builds and reads it: SManga,
//  SChapter, Page, MangasPage and the filter classes. The objects are the
//  real Java-side models' counterparts here — the values an extension sets
//  are what the app then shows.
//

import Foundation

// MARK: - Payloads

final class NativeManga {
    var url: UInt32 = 0
    var title: UInt32 = 0
    var thumbnailURL: UInt32 = 0
    var banner: UInt32 = 0
    var artist: UInt32 = 0
    var author: UInt32 = 0
    var description: UInt32 = 0
    var genres: UInt32 = 0
    var altTitles: UInt32 = 0
    var language: UInt32 = 0
    var originalLanguage: UInt32 = 0
    var rating: UInt32 = 0
    var externalLinks: UInt32 = 0
    var extraInfo: UInt32 = 0
    var stats: UInt32 = 0
    var status: Int32 = 0
    var contentRating: UInt32 = 0
    var initialized = false
    var updateStrategy: UInt32 = 0
    var trackers: UInt32 = 0
    var readingMode: UInt32 = 0
    var memo: UInt32 = 0
}

final class NativeChapter {
    var url: UInt32 = 0
    var name: UInt32 = 0
    var chapterNumber: Float = -1
    var number: UInt32 = 0
    var dateUpload: Int64 = 0
    var scanlator: UInt32 = 0
    var scanlators: UInt32 = 0
    var volume: UInt32 = 0
    var language: UInt32 = 0
    var contentAccess: UInt32 = 0
    var note: UInt32 = 0
    var stats: UInt32 = 0
    var hasMusic = false
    var memo: UInt32 = 0
    var thumbnail: UInt32 = 0
}

final class NativeThumbnail {
    let url: UInt32
    let aspectRatio: Double

    init(url: UInt32, aspectRatio: Double) {
        self.url = url
        self.aspectRatio = aspectRatio
    }
}

final class NativeMangasPage {
    let mangas: UInt32
    let hasNextPage: Bool

    init(mangas: UInt32, hasNextPage: Bool) {
        self.mangas = mangas
        self.hasNextPage = hasNextPage
    }
}

final class NativeMangaUpdate {
    let manga: UInt32
    let chapters: UInt32
    var mangaThunk: UInt32 = 0
    var chaptersThunk: UInt32 = 0

    init(manga: UInt32, chapters: UInt32, mangaThunk: UInt32 = 0, chaptersThunk: UInt32 = 0) {
        self.manga = manga
        self.chapters = chapters
        self.mangaThunk = mangaThunk
        self.chaptersThunk = chaptersThunk
    }
}

final class NativeMangaRating {
    let score: Int32
    let votes: UInt32

    init(score: Int32, votes: UInt32) {
        self.score = score
        self.votes = votes
    }
}

final class NativeMangaExternalLink {
    let label: UInt32
    let url: UInt32
    let language: UInt32

    init(label: UInt32, url: UInt32, language: UInt32) {
        self.label = label
        self.url = url
        self.language = language
    }
}

final class NativeMangaExtraInfo {
    let label: UInt32
    let value: UInt32

    init(label: UInt32, value: UInt32) {
        self.label = label
        self.value = value
    }
}

final class NativeMangaStats {
    let views: UInt32
    let likes: UInt32
    let followers: UInt32

    init(views: UInt32, likes: UInt32, followers: UInt32) {
        self.views = views
        self.likes = likes
        self.followers = followers
    }
}

final class NativeChapterStats {
    let views: UInt32
    let likes: UInt32

    init(views: UInt32, likes: UInt32) {
        self.views = views
        self.likes = likes
    }
}

final class NativePage {
    let index: Int32
    let url: UInt32
    var imageUrl: UInt32
    var musicKey: UInt32 = 0

    init(index: Int32, url: UInt32, imageUrl: UInt32) {
        self.index = index
        self.url = url
        self.imageUrl = imageUrl
    }
}

final class NativeFilterList {
    let items: [UInt32]

    init(_ items: [UInt32]) {
        self.items = items
    }
}

final class NativeFilter {
    enum Kind: String {
        case header
        case separator
        case select
        case text
        case checkbox
        case tristate
        case sort
        case group
    }

    let name: String
    let kind: Kind
    /// The selection class a sort filter's state is made of: the manga or anime one.
    var sortSelectionClass = "eu.kanade.tachiyomi.source.model.Filter$Sort$Selection"
    /// The filter's value as a JVM handle: a String, boxed Integer/Boolean, Sort.Selection
    /// or, for a group, the list of its children.
    var state: UInt32 = 0
    /// The values a selection or sort offers, or a group's children, as the JVM handle the
    /// source handed over, so a getter hands the same array or list back.
    var items: UInt32 = 0

    init(name: String, kind: Kind) {
        self.name = name
        self.kind = kind
    }
}

/// A sort filter's choice: the index picked and which way it sorts.
final class NativeSortSelection {
    let index: Int32
    let ascending: Bool

    init(index: Int32, ascending: Bool) {
        self.index = index
        self.ascending = ascending
    }
}

// MARK: - The source model

extension VirtualMachine {
    func installSourceStandIns() {
        installSMangaStandIns()
        installSChapterStandIns()
        installPageStandIns()
        installFilterStandIns()
    }

    private func installSMangaStandIns() {
        seedEnum("eu.kanade.tachiyomi.source.model.SManga$ContentRating", ["Everyone", "Teen", "Mature", "Adults"])
        seedEnum("eu.kanade.tachiyomi.source.model.SManga$ReadingMode", ["RightToLeft", "LeftToRight", "LongStrip"])
        seedEnum(
            "eu.kanade.tachiyomi.source.model.SManga$Tracker",
            [
                "AniList", "Bangumi", "Comick", "Hikka", "Kitsu", "MangaBaka",
                "MangaUpdates", "MyAnimeList", "Shikimori", "AnimePlanet", "NovelUpdates",
            ]
        )
        seedEnum("eu.kanade.tachiyomi.source.model.UpdateStrategy", ["ALWAYS_UPDATE", "ONLY_FETCH_ONCE"])
        register("eu.kanade.tachiyomi.source.model.SManga$Companion.create()Leu/kanade/tachiyomi/source/model/SManga;") { vm, _ in
            .object(vm.allocateForeign("eu.kanade.tachiyomi.source.model.SManga", NativeManga()))
        }

        let owner = "eu.kanade.tachiyomi.source.model.SManga"
        let stringFields: [(String, String)] = [
            ("Url", "url"),
            ("Title", "title"),
            ("Thumbnail_url", "thumbnailURL"),
            ("Banner", "banner"),
            ("Artist", "artist"),
            ("Author", "author"),
            ("Description", "description"),
        ]
        for (name, key) in stringFields {
            register("\(owner).set\(name)(Ljava/lang/String;)V") { vm, args in
                let manga = try vm.manga(args, 0, "SManga.set\(name)")
                vm.set(key, in: manga, to: vm.handle(args, 1))
                return .void
            }
            register("\(owner).get\(name)()Ljava/lang/String;") { vm, args in
                let manga = try vm.manga(args, 0, "SManga.get\(name)")
                return .object(vm.get(key, in: manga))
            }
        }

        register("\(owner).setGenres(Ljava/util/List;)V") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.setGenres")
            manga.genres = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getGenres()Ljava/util/List;") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.getGenres")
            if manga.genres == 0 {
                // Mihon's titles carry a list of genres from the start, never null.
                manga.genres = vm.listHandle([])
            }
            return .object(manga.genres)
        }
        register("\(owner).setGenre(Ljava/lang/String;)V") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.setGenre")
            manga.genres = vm.listHandle([vm.handle(args, 1)])
            return .void
        }
        register("\(owner).getGenre()Ljava/lang/String;") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.getGenre")
            if let list = vm.payload(at: manga.genres, as: NativeList.self) {
                return .object(list.items.first ?? 0)
            }
            return .object(0)
        }
        register("\(owner).setStatus(I)V") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.setStatus")
            manga.status = vm.int(args, 1)
            return .void
        }
        register("\(owner).getStatus()I") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.getStatus")
            return .int(manga.status)
        }
        register("\(owner).setContentRating(Leu/kanade/tachiyomi/source/model/SManga$ContentRating;)V") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.setContentRating")
            manga.contentRating = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getContentRating()Leu/kanade/tachiyomi/source/model/SManga$ContentRating;") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.getContentRating")
            return .object(manga.contentRating)
        }
        register("\(owner).setInitialized(Z)V") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.setInitialized")
            manga.initialized = vm.int(args, 1) != 0
            return .void
        }
        register("\(owner).getInitialized()Z") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.getInitialized")
            return .int(manga.initialized ? 1 : 0)
        }
        for (name, key) in [("Update_strategy", "updateStrategy"), ("Trackers", "trackers"), ("ReadingMode", "readingMode"), ("Memo", "memo")] {
            register("\(owner).set\(name)(Ljava/lang/Object;)V") { vm, args in
                let manga = try vm.manga(args, 0, "SManga.set\(name)")
                vm.set(key, in: manga, to: vm.handle(args, 1))
                return .void
            }
            register("\(owner).get\(name)()Ljava/lang/Object;") { vm, args in
                let manga = try vm.manga(args, 0, "SManga.get\(name)")
                return .object(vm.get(key, in: manga))
            }
        }

        // The modern (tachiyomix 1.7) members the app's SManga carries alongside the old ones.
        let listMembers: [(String, String)] = [
            ("AltTitles", "altTitles"), ("ExternalLinks", "externalLinks"), ("ExtraInfo", "extraInfo"),
        ]
        for (name, key) in listMembers {
            register("\(owner).set\(name)(Ljava/util/List;)V") { vm, args in
                let manga = try vm.manga(args, 0, "SManga.set\(name)")
                vm.set(key, in: manga, to: vm.handle(args, 1))
                return .void
            }
            register("\(owner).get\(name)()Ljava/util/List;") { vm, args in
                let manga = try vm.manga(args, 0, "SManga.get\(name)")
                if vm.get(key, in: manga) == 0 {
                    vm.set(key, in: manga, to: vm.listHandle([]))
                }
                return .object(vm.get(key, in: manga))
            }
        }
        for (name, key) in [("Language", "language"), ("OriginalLanguage", "originalLanguage")] {
            register("\(owner).set\(name)(Ljava/lang/String;)V") { vm, args in
                let manga = try vm.manga(args, 0, "SManga.set\(name)")
                vm.set(key, in: manga, to: vm.handle(args, 1))
                return .void
            }
            register("\(owner).get\(name)()Ljava/lang/String;") { vm, args in
                .object(vm.get(key, in: try vm.manga(args, 0, "SManga.get\(name)")))
            }
        }
        register("\(owner).setRating(L\(owner.replacingOccurrences(of: ".", with: "/"))$Rating;)V") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.setRating")
            manga.rating = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getRating()L\(owner.replacingOccurrences(of: ".", with: "/"))$Rating;") { vm, args in
            .object(try vm.manga(args, 0, "SManga.getRating").rating)
        }
        register("\(owner).setStats(L\(owner.replacingOccurrences(of: ".", with: "/"))$Stats;)V") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.setStats")
            manga.stats = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getStats()L\(owner.replacingOccurrences(of: ".", with: "/"))$Stats;") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.getStats")
            if manga.stats == 0 {
                manga.stats = vm.allocateForeign(
                    "\(owner)$Stats",
                    NativeMangaStats(views: 0, likes: 0, followers: 0)
                )
            }
            return .object(manga.stats)
        }
        let rating = "\(owner)$Rating"
        for (name, values) in [
            ("ContentRating", ["Everyone", "Teen", "Mature", "Adults"]),
            ("ReadingMode", ["RightToLeft", "LeftToRight", "LongStrip"]),
            (
                "Tracker",
                [
                    "AniList", "Bangumi", "Comick", "Hikka", "Kitsu", "MangaBaka",
                    "MangaUpdates", "MyAnimeList", "Shikimori", "AnimePlanet", "NovelUpdates",
                ]
            ),
        ] {
            let enumOwner = "\(owner)$\(name)"
            let descriptor = "L" + enumOwner.replacingOccurrences(of: ".", with: "/") + ";"
            register("\(enumOwner).values()[\(descriptor)") { vm, _ in
                .object(vm.allocate(.array(HeapArray(
                    typeDescriptor: "[\(descriptor)",
                    words: values.map { vm.enumConstant(owner: enumOwner, names: values, wanted: $0) }
                ))))
            }
            register("\(enumOwner).valueOf(Ljava/lang/String;)\(descriptor)") { vm, args in
                let wanted = vm.text(args, 0)
                return .object(vm.enumConstant(owner: enumOwner, names: values, wanted: wanted))
            }
            register("\(enumOwner).getEntries()Lkotlin/enums/EnumEntries;") { vm, _ in
                .object(vm.listHandle(values.map { vm.enumConstant(owner: enumOwner, names: values, wanted: $0) }))
            }
        }
        register("\(rating).<init>(ILjava/lang/Integer;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Rating.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeMangaRating(score: vm.int(args, 1), votes: vm.handle(args, 2))
            return .void
        }
        register("\(rating).<init>(ILjava/lang/Integer;ILkotlin/jvm/internal/DefaultConstructorMarker;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Rating.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeMangaRating(
                score: vm.int(args, 1),
                votes: (vm.int(args, 3) & 2) != 0 ? 0 : vm.handle(args, 2)
            )
            return .void
        }
        register("\(rating).getScore()I") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeMangaRating.self)?.score ?? 0)
        }
        register("\(rating).getVotes()Ljava/lang/Integer;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeMangaRating.self)?.votes ?? 0)
        }

        let link = "\(owner)$ExternalLink"
        for constructor in [
            "<init>(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)V",
            "<init>(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;ILkotlin/jvm/internal/DefaultConstructorMarker;)V",
        ] {
            register("\(link).\(constructor)") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("ExternalLink.<init>") }
                vm.foreign[vm.handle(args, 0)] = NativeMangaExternalLink(
                    label: vm.handle(args, 1),
                    url: vm.handle(args, 2),
                    language: constructor.contains("DefaultConstructorMarker")
                        ? ((vm.int(args, 4) & 4) != 0 ? 0 : vm.handle(args, 3))
                        : vm.handle(args, 3)
                )
                return .void
            }
        }
        for (name, getter) in [("getLabel", "label"), ("getUrl", "url"), ("getLanguage", "language")] {
            register("\(link).\(name)()Ljava/lang/String;") { vm, args in
                guard let payload = vm.payload(at: vm.handle(args, 0), as: NativeMangaExternalLink.self) else {
                    return .object(0)
                }
                switch getter {
                case "label": return .object(payload.label)
                case "url": return .object(payload.url)
                default: return .object(payload.language)
                }
            }
        }

        let extra = "\(owner)$ExtraInfo"
        register("\(extra).<init>(Ljava/lang/String;Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("ExtraInfo.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeMangaExtraInfo(
                label: vm.handle(args, 1),
                value: vm.handle(args, 2)
            )
            return .void
        }
        register("\(extra).getLabel()Ljava/lang/String;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeMangaExtraInfo.self)?.label ?? 0)
        }
        register("\(extra).getValue()Ljava/lang/String;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeMangaExtraInfo.self)?.value ?? 0)
        }

        let statsType = "\(owner)$Stats"
        register("\(statsType).<init>(Ljava/lang/Long;Ljava/lang/Long;Ljava/lang/Long;ILkotlin/jvm/internal/DefaultConstructorMarker;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Stats.<init>") }
            let mask = vm.int(args, 4)
            vm.foreign[vm.handle(args, 0)] = NativeMangaStats(
                views: mask & 1 != 0 ? 0 : vm.handle(args, 1),
                likes: mask & 2 != 0 ? 0 : vm.handle(args, 2),
                followers: mask & 4 != 0 ? 0 : vm.handle(args, 3)
            )
            return .void
        }
        register("\(statsType).<init>(Ljava/lang/Long;Ljava/lang/Long;Ljava/lang/Long;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Stats.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeMangaStats(
                views: vm.handle(args, 1),
                likes: vm.handle(args, 2),
                followers: vm.handle(args, 3)
            )
            return .void
        }
        register("\(statsType).<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Stats.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeMangaStats(views: 0, likes: 0, followers: 0)
            return .void
        }
        for (name, getter) in [("getViews", "views"), ("getLikes", "likes"), ("getFollowers", "followers")] {
            register("\(statsType).\(name)()Ljava/lang/Long;") { vm, args in
                guard let payload = vm.payload(at: vm.handle(args, 0), as: NativeMangaStats.self) else {
                    return .object(0)
                }
                switch getter {
                case "views": return .object(payload.views)
                case "likes": return .object(payload.likes)
                default: return .object(payload.followers)
                }
            }
        }

        for tracker in [
            "AniList", "Bangumi", "Comick", "Hikka", "Kitsu", "MangaBaka",
            "MangaUpdates", "MyAnimeList", "Shikimori", "AnimePlanet", "NovelUpdates",
        ] {
            _ = tracker
        }
        register("\(owner)$Tracker.values()[L\(owner.replacingOccurrences(of: ".", with: "/"))$Tracker;") { vm, _ in
            let names = [
                "AniList", "Bangumi", "Comick", "Hikka", "Kitsu", "MangaBaka",
                "MangaUpdates", "MyAnimeList", "Shikimori", "AnimePlanet", "NovelUpdates",
            ]
            var handles: [UInt32] = []
            for (index, name) in names.enumerated() {
                handles.append(vm.enumConstant(owner: "\(owner)$Tracker", names: names, wanted: name))
            }
            return .object(vm.allocate(.array(HeapArray(
                typeDescriptor: "[L\(owner.replacingOccurrences(of: ".", with: "/"))$Tracker;",
                words: handles
            ))))
        }


        register("\(owner).setUpdate_strategy(Leu/kanade/tachiyomi/source/model/UpdateStrategy;)V") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.setUpdate_strategy")
            manga.updateStrategy = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getUpdate_strategy()Leu/kanade/tachiyomi/source/model/UpdateStrategy;") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.getUpdate_strategy")
            if manga.updateStrategy != 0 {
                return .object(manga.updateStrategy)
            }
            // Mihon starts every title on ALWAYS_UPDATE, and extension code reads
            // .ordinal() straight off this value.
            let handle = vm.enumConstant(
                owner: "eu.kanade.tachiyomi.source.model.UpdateStrategy",
                names: ["ALWAYS_UPDATE", "ONLY_FETCH_ONCE"],
                wanted: "ALWAYS_UPDATE"
            )
            manga.updateStrategy = handle
            return .object(handle)
        }
        register("\(owner).setTrackers(Ljava/util/Map;)V") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.setTrackers")
            manga.trackers = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getTrackers()Ljava/util/Map;") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.getTrackers")
            if manga.trackers == 0 {
                // Mihon starts every title with an empty map, and extension code
                // reads straight from it.
                manga.trackers = vm.allocateForeign("java.util.HashMap", NativeMap())
            }
            return .object(manga.trackers)
        }
        register("\(owner).setReadingMode(Leu/kanade/tachiyomi/source/model/SManga$ReadingMode;)V") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.setReadingMode")
            manga.readingMode = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getReadingMode()Leu/kanade/tachiyomi/source/model/SManga$ReadingMode;") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.getReadingMode")
            return .object(manga.readingMode)
        }
        register("\(owner).setMemo(Lkotlinx/serialization/json/JsonObject;)V") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.setMemo")
            manga.memo = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getMemo()Lkotlinx/serialization/json/JsonObject;") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.getMemo")
            if manga.memo == 0 {
                // Mihon keeps this nullable, but extension code serialises a manga
                // back out into a model whose JsonObject parameter is non-null.
                manga.memo = vm.emptyJSONObject()
            }
            return .object(manga.memo)
        }
        register("\(owner).toString()Ljava/lang/String;") { vm, args in
            let manga = try vm.manga(args, 0, "SManga.toString")
            return .object(vm.stringHandle(vm.string(at: manga.title) ?? ""))
        }
        register("\(owner).equals(Ljava/lang/Object;)Z") { vm, args in
            .int(vm.handle(args, 0) == vm.handle(args, 1) ? 1 : 0)
        }
        register("\(owner).copy()Leu/kanade/tachiyomi/source/model/SManga;") { vm, args in
            guard let source = vm.payload(at: vm.handle(args, 0), as: NativeManga.self) else {
                return .object(vm.allocateForeign("eu.kanade.tachiyomi.source.model.SManga", NativeManga()))
            }
            let copy = NativeManga()
            copy.url = source.url
            copy.title = source.title
            copy.thumbnailURL = source.thumbnailURL
            copy.banner = source.banner
            copy.artist = source.artist
            copy.author = source.author
            copy.description = source.description
            copy.genres = source.genres
            copy.altTitles = source.altTitles
            copy.language = source.language
            copy.originalLanguage = source.originalLanguage
            copy.rating = source.rating
            copy.externalLinks = source.externalLinks
            copy.extraInfo = source.extraInfo
            copy.stats = source.stats
            copy.status = source.status
            copy.contentRating = source.contentRating
            copy.initialized = source.initialized
            copy.updateStrategy = source.updateStrategy
            copy.trackers = source.trackers
            copy.readingMode = source.readingMode
            copy.memo = source.memo
            return .object(vm.allocateForeign("eu.kanade.tachiyomi.source.model.SManga", copy))
        }

        for name in ["ContentRating", "ReadingMode"] {
            register("eu.kanade.tachiyomi.source.model.SManga$\(name).valueOf(Ljava/lang/String;)Leu/kanade/tachiyomi/source/model/SManga$\(name);") { vm, args in
                .object(vm.allocateForeign(
                    "eu.kanade.tachiyomi.source.model.SManga$\(name)",
                    NativeEnum(vm.text(args, 1), 0)
                ))
            }
        }
        register("eu.kanade.tachiyomi.source.model.UpdateStrategy.values()[Leu/kanade/tachiyomi/source/model/UpdateStrategy;") { vm, _ in
            let always = vm.allocateForeign("eu.kanade.tachiyomi.source.model.UpdateStrategy", NativeEnum("ALWAYS_UPDATE", 0))
            let once = vm.allocateForeign("eu.kanade.tachiyomi.source.model.UpdateStrategy", NativeEnum("ONLY_FETCH_ONCE", 1))
            let array = HeapArray(
                typeDescriptor: "[Leu/kanade/tachiyomi/source/model/UpdateStrategy;",
                words: [always, once]
            )
            return .object(vm.allocate(.array(array)))
        }
        register("eu.kanade.tachiyomi.source.model.UpdateStrategy.valueOf(Ljava/lang/String;)Leu/kanade/tachiyomi/source/model/UpdateStrategy;") { vm, args in
            .object(vm.allocateForeign(
                "eu.kanade.tachiyomi.source.model.UpdateStrategy",
                NativeEnum(vm.text(args, 0), 0)
            ))
        }

        // The serializers an extension's own serializable classes build.
        register("kotlinx.serialization.internal.ArrayListSerializer.<init>(Lkotlinx/serialization/KSerializer;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else {
                throw InterpreterError.nullReference("ArrayListSerializer.<init>")
            }
            return .void
        }
        register("kotlinx.serialization.internal.LinkedHashSetSerializer.<init>(Lkotlinx/serialization/KSerializer;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else {
                throw InterpreterError.nullReference("LinkedHashSetSerializer.<init>")
            }
            return .void
        }
    }

    private func installSChapterStandIns() {
        register("eu.kanade.tachiyomi.source.model.SChapter$Companion.create()Leu/kanade/tachiyomi/source/model/SChapter;") { vm, _ in
            .object(vm.allocateForeign("eu.kanade.tachiyomi.source.model.SChapter", NativeChapter()))
        }
        register("eu.kanade.tachiyomi.source.model.SChapter$Thumbnail.<init>(Ljava/lang/String;D)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Thumbnail.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeThumbnail(url: vm.handle(args, 1), aspectRatio: 0)
            return .void
        }
        register("eu.kanade.tachiyomi.source.model.SChapter$Thumbnail.getUrl()Ljava/lang/String;") { vm, args in
            guard let thumbnail = vm.payload(at: vm.handle(args, 0), as: NativeThumbnail.self) else { return .object(0) }
            return .object(thumbnail.url)
        }
        register("eu.kanade.tachiyomi.source.model.SChapter$Thumbnail.getAspectRatio()D") { vm, args in
            .double(0)
        }

        let owner = "eu.kanade.tachiyomi.source.model.SChapter"
        for (name, key) in [("Url", "url"), ("Name", "name"), ("Scanlator", "scanlator"), ("Scanlators", "scanlators"), ("Thumbnail", "thumbnail"), ("Memo", "memo")] {
            register("\(owner).set\(name)(Ljava/lang/Object;)V") { vm, args in
                let chapter = try vm.chapter(args, 0, "SChapter.set\(name)")
                vm.set(key, in: chapter, to: vm.handle(args, 1))
                return .void
            }
            register("\(owner).get\(name)()Ljava/lang/Object;") { vm, args in
                let chapter = try vm.chapter(args, 0, "SChapter.get\(name)")
                return .object(vm.get(key, in: chapter))
            }
        }
        register("\(owner).setUrl(Ljava/lang/String;)V") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.setUrl")
            chapter.url = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getUrl()Ljava/lang/String;") { vm, args in
            .object(try vm.chapter(args, 0, "SChapter.getUrl").url)
        }
        register("\(owner).setName(Ljava/lang/String;)V") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.setName")
            chapter.name = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getName()Ljava/lang/String;") { vm, args in
            .object(try vm.chapter(args, 0, "SChapter.getName").name)
        }
        register("\(owner).setScanlator(Ljava/lang/String;)V") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.setScanlator")
            chapter.scanlator = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getScanlator()Ljava/lang/String;") { vm, args in
            .object(try vm.chapter(args, 0, "SChapter.getScanlator").scanlator)
        }
        register("\(owner).setScanlators(Ljava/util/List;)V") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.setScanlators")
            chapter.scanlators = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getScanlators()Ljava/util/List;") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.getScanlators")
            if chapter.scanlators == 0 {
                // An empty list, as Mihon's chapters start with.
                chapter.scanlators = vm.listHandle([])
            }
            return .object(chapter.scanlators)
        }
        register("\(owner).setThumbnail(Leu/kanade/tachiyomi/source/model/SChapter$Thumbnail;)V") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.setThumbnail")
            chapter.thumbnail = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getThumbnail()Leu/kanade/tachiyomi/source/model/SChapter$Thumbnail;") { vm, args in
            .object(try vm.chapter(args, 0, "SChapter.getThumbnail").thumbnail)
        }
        register("\(owner).setMemo(Lkotlinx/serialization/json/JsonObject;)V") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.setMemo")
            chapter.memo = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getMemo()Lkotlinx/serialization/json/JsonObject;") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.getMemo")
            if chapter.memo == 0 {
                chapter.memo = vm.emptyJSONObject()
            }
            return .object(chapter.memo)
        }
        register("\(owner).setChapter_number(F)V") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.setChapter_number")
            chapter.chapterNumber = Float(bitPattern: vm.handle(args, 1))
            return .void
        }
        register("\(owner).getChapter_number()F") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.getChapter_number")
            return .int(Int32(bitPattern: chapter.chapterNumber.bitPattern))
        }
        register("\(owner).setDate_upload(J)V") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.setDate_upload")
            chapter.dateUpload = vm.long(args, 1)
            return .void
        }
        register("\(owner).getDate_upload()J") { vm, args in
            .long(try vm.chapter(args, 0, "SChapter.getDate_upload").dateUpload)
        }
        register("\(owner).setHasMusic(Z)V") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.setHasMusic")
            chapter.hasMusic = vm.int(args, 1) != 0
            return .void
        }
        register("\(owner).getHasMusic()Z") { vm, args in
            .int(try vm.chapter(args, 0, "SChapter.getHasMusic").hasMusic ? 1 : 0)
        }
        register("\(owner).toString()Ljava/lang/String;") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.toString")
            return .object(vm.stringHandle(vm.string(at: chapter.name) ?? ""))
        }

        // tachiyomix 1.7 members
        for (name, key) in [
            ("Number", "number"), ("Volume", "volume"), ("Language", "language"),
            ("Note", "note"),
        ] {
            register("\(owner).set\(name)(Ljava/lang/String;)V") { vm, args in
                let chapter = try vm.chapter(args, 0, "SChapter.set\(name)")
                vm.set(key, in: chapter, to: vm.handle(args, 1))
                return .void
            }
            register("\(owner).get\(name)()Ljava/lang/String;") { vm, args in
                let chapter = try vm.chapter(args, 0, "SChapter.get\(name)")
                return .object(vm.get(key, in: chapter))
            }
        }
        register("\(owner).getNumber()Ljava/lang/String;") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.getNumber")
            if chapter.number != 0 { return .object(chapter.number) }
            guard chapter.chapterNumber.isFinite, chapter.chapterNumber >= 0 else { return .object(0) }
            let text = chapter.chapterNumber == chapter.chapterNumber.rounded()
                ? String(Int(chapter.chapterNumber))
                : String(chapter.chapterNumber)
            return .object(vm.stringHandle(text))
        }
        register("\(owner).setNumber(Ljava/lang/String;)V") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.setNumber")
            let value = vm.handle(args, 1)
            chapter.number = value
            if let text = vm.string(at: value),
               let number = Double(text.trimmingCharacters(in: CharacterSet.letters)) {
                chapter.chapterNumber = Float(number)
            }
            return .void
        }
        register("\(owner).setContentAccess(Leu/kanade/tachiyomi/source/model/SChapter$ContentAccess;)V") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.setContentAccess")
            chapter.contentAccess = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getContentAccess()Leu/kanade/tachiyomi/source/model/SChapter$ContentAccess;") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.getContentAccess")
            if chapter.contentAccess == 0 {
                chapter.contentAccess = vm.singleton(
                    of: "eu.kanade.tachiyomi.source.model.SChapter$ContentAccess$Open"
                )
            }
            return .object(chapter.contentAccess)
        }
        register("\(owner).setStats(Leu/kanade/tachiyomi/source/model/SChapter$Stats;)V") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.setStats")
            chapter.stats = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getStats()Leu/kanade/tachiyomi/source/model/SChapter$Stats;") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.getStats")
            if chapter.stats == 0 {
                chapter.stats = vm.allocateForeign(
                    "eu.kanade.tachiyomi.source.model.SChapter$Stats",
                    NativeChapterStats(views: 0, likes: 0)
                )
            }
            return .object(chapter.stats)
        }
        register("\(owner).setThumbnail(Leu/kanade/tachiyomi/source/model/SChapter$Thumbnail;)V") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.setThumbnail")
            chapter.thumbnail = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getThumbnail()Leu/kanade/tachiyomi/source/model/SChapter$Thumbnail;") { vm, args in
            .object(try vm.chapter(args, 0, "SChapter.getThumbnail").thumbnail)
        }
        register("\(owner).setMemo(Lkotlinx/serialization/json/JsonObject;)V") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.setMemo")
            chapter.memo = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getMemo()Lkotlinx/serialization/json/JsonObject;") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.getMemo")
            if chapter.memo == 0 { chapter.memo = vm.emptyJSONObject() }
            return .object(chapter.memo)
        }
        register("\(owner).setScanlators(Ljava/util/List;)V") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.setScanlators")
            chapter.scanlators = vm.handle(args, 1)
            return .void
        }
        register("\(owner).getScanlators()Ljava/util/List;") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.getScanlators")
            if chapter.scanlators == 0 { chapter.scanlators = vm.listHandle([]) }
            return .object(chapter.scanlators)
        }
        register("\(owner).copyFrom(Leu/kanade/tachiyomi/source/model/SChapter;)V") { vm, args in
            let target = try vm.chapter(args, 0, "SChapter.copyFrom")
            guard let source = vm.payload(at: vm.handle(args, 1), as: NativeChapter.self) else { return .void }
            target.url = source.url
            target.name = source.name
            target.chapterNumber = source.chapterNumber
            target.number = source.number
            target.dateUpload = source.dateUpload
            target.scanlator = source.scanlator
            target.scanlators = source.scanlators
            target.volume = source.volume
            target.language = source.language
            target.contentAccess = source.contentAccess
            target.note = source.note
            target.stats = source.stats
            target.hasMusic = source.hasMusic
            target.memo = source.memo
            target.thumbnail = source.thumbnail
            return .void
        }

        let thumbnail = "\(owner)$Thumbnail"
        register("\(thumbnail).<init>(Ljava/lang/String;D)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Thumbnail.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeThumbnail(url: vm.handle(args, 1), aspectRatio: vm.double(args, 2))
            return .void
        }
        register("\(thumbnail).<init>(Ljava/lang/String;DILkotlin/jvm/internal/DefaultConstructorMarker;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Thumbnail.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeThumbnail(
                url: vm.handle(args, 1),
                aspectRatio: (vm.int(args, 4) & 2) != 0 ? 1.0 : vm.double(args, 2)
            )
            return .void
        }
        register("\(thumbnail).getUrl()Ljava/lang/String;") { vm, args in
            guard let value = vm.payload(at: vm.handle(args, 0), as: NativeThumbnail.self) else { return .object(0) }
            return .object(value.url)
        }
        register("\(thumbnail).getAspectRatio()D") { vm, args in
            .double(vm.payload(at: vm.handle(args, 0), as: NativeThumbnail.self)?.aspectRatio ?? 1)
        }

        let stats = "\(owner)$Stats"
        for constructor in [
            "<init>(Ljava/lang/Long;Ljava/lang/Long;)V",
            "<init>(Ljava/lang/Long;Ljava/lang/Long;ILkotlin/jvm/internal/DefaultConstructorMarker;)V",
        ] {
            register("\(stats).\(constructor)") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Stats.<init>") }
                let masked = constructor.contains("DefaultConstructorMarker")
                vm.foreign[vm.handle(args, 0)] = NativeChapterStats(
                    views: masked ? ((vm.int(args, 3) & 1) != 0 ? 0 : vm.handle(args, 1)) : vm.handle(args, 1),
                    likes: masked ? ((vm.int(args, 3) & 2) != 0 ? 0 : vm.handle(args, 2)) : vm.handle(args, 2)
                )
                return .void
            }
        }
        register("\(stats).getViews()Ljava/lang/Long;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeChapterStats.self)?.views ?? 0)
        }
        register("\(stats).getLikes()Ljava/lang/Long;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeChapterStats.self)?.likes ?? 0)
        }

        let access = "\(owner)$ContentAccess"
        let scheduled = "\(access)$Scheduled"
        register("\(scheduled).<init>(Lkotlin/time/Instant;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Scheduled.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeBox(vm.handle(args, 1))
            return .void
        }
        register("\(scheduled).getUnlockAt()Lkotlin/time/Instant;") { vm, args in
            .object(vm.payload(at: vm.handle(args, 0), as: NativeBox.self)?.bits ?? 0)
        }
        register("\(owner).setDate_upload(J)V") { vm, args in
            let chapter = try vm.chapter(args, 0, "SChapter.setDate_upload")
            chapter.dateUpload = vm.long(args, 1)
            return .void
        }
        register("\(owner).getDate_upload()J") { vm, args in
            .long(try vm.chapter(args, 0, "SChapter.getDate_upload").dateUpload)
        }
    }

    private func installPageStandIns() {
        register("eu.kanade.tachiyomi.source.model.MangasPage.<init>(Ljava/util/List;Z)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("MangasPage.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeMangasPage(
                mangas: vm.handle(args, 1),
                hasNextPage: vm.int(args, 2) != 0
            )
            return .void
        }
        register("eu.kanade.tachiyomi.source.model.MangasPage.getMangas()Ljava/util/List;") { vm, args in
            guard let page = vm.payload(at: vm.handle(args, 0), as: NativeMangasPage.self) else { return .object(0) }
            return .object(page.mangas)
        }
        register("eu.kanade.tachiyomi.source.model.MangasPage.getHasNextPage()Z") { vm, args in
            guard let page = vm.payload(at: vm.handle(args, 0), as: NativeMangasPage.self) else { return .int(0) }
            return .int(page.hasNextPage ? 1 : 0)
        }

        register("eu.kanade.tachiyomi.source.model.SMangaUpdate.<init>(Leu/kanade/tachiyomi/source/model/SManga;Ljava/util/List;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("SMangaUpdate.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeMangaUpdate(
                manga: vm.handle(args, 1),
                chapters: vm.handle(args, 2)
            )
            return .void
        }
        register("eu.kanade.tachiyomi.source.model.SMangaUpdate.<init>(Leu/kanade/tachiyomi/source/model/SManga;Ljava/util/List;Ljava/util/List;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("SMangaUpdate.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeMangaUpdate(
                manga: vm.handle(args, 1),
                chapters: vm.handle(args, 2)
            )
            return .void
        }
        register("eu.kanade.tachiyomi.source.model.SMangaUpdate.<init>(Lkotlin/jvm/functions/Function1;Lkotlin/jvm/functions/Function1;Lkotlin/jvm/functions/Function1;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("SMangaUpdate.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeMangaUpdate(
                manga: 0,
                chapters: 0,
                mangaThunk: vm.handle(args, 1),
                chaptersThunk: vm.handle(args, 2)
            )
            return .void
        }
        register("eu.kanade.tachiyomi.source.model.SMangaUpdate.<init>(Lkotlin/jvm/functions/Function1;Lkotlin/jvm/functions/Function1;Lkotlin/jvm/functions/Function1;ILkotlin/jvm/internal/DefaultConstructorMarker;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("SMangaUpdate.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeMangaUpdate(
                manga: 0,
                chapters: 0,
                mangaThunk: vm.handle(args, 1),
                chaptersThunk: vm.handle(args, 2)
            )
            return .void
        }
        for signature in [
            "Lkotlin/jvm/functions/Function1;Lkotlin/jvm/functions/Function1;",
            "Leu/kanade/tachiyomi/source/model/SManga;Lkotlin/jvm/functions/Function1;",
        ] {
            register("eu.kanade.tachiyomi.source.model.SMangaUpdate.<init>(\(signature))V") { vm, args in
                guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("SMangaUpdate.<init>") }
                let manga = signature.hasPrefix("Lkotlin") ? 0 : vm.handle(args, 1)
                vm.foreign[vm.handle(args, 0)] = NativeMangaUpdate(
                    manga: manga,
                    chapters: 0,
                    mangaThunk: signature.hasPrefix("Lkotlin") ? vm.handle(args, 1) : 0,
                    chaptersThunk: vm.handle(args, 2)
                )
                return .void
            }
        }
        register("eu.kanade.tachiyomi.source.model.SMangaUpdate.getManga()Leu/kanade/tachiyomi/source/model/SManga;") { vm, args in
            guard let update = vm.payload(at: vm.handle(args, 0), as: NativeMangaUpdate.self) else { return .object(0) }
            return .object(update.manga)
        }
        register("eu.kanade.tachiyomi.source.model.SMangaUpdate.getChapters()Ljava/util/List;") { vm, args in
            guard let update = vm.payload(at: vm.handle(args, 0), as: NativeMangaUpdate.self) else { return .object(0) }
            return .object(update.chapters)
        }
        register("eu.kanade.tachiyomi.source.model.SMangaUpdate.getManga()Lkotlin/jvm/functions/Function1;") { vm, args in
            guard let update = vm.payload(at: vm.handle(args, 0), as: NativeMangaUpdate.self) else { return .object(0) }
            if update.mangaThunk != 0 { return .object(update.mangaThunk) }
            guard update.manga != 0 else { return .object(0) }
            // A direct constructor: hand back a callable that answers the title.
            return .object(vm.allocateForeign("kotlin.jvm.functions.Function1", DirectFunction(result: update.manga)))
        }
        register("eu.kanade.tachiyomi.source.model.SMangaUpdate.getChapters()Lkotlin/jvm/functions/Function1;") { vm, args in
            guard let update = vm.payload(at: vm.handle(args, 0), as: NativeMangaUpdate.self) else { return .object(0) }
            if update.chaptersThunk != 0 { return .object(update.chaptersThunk) }
            guard update.chapters != 0 else { return .object(0) }
            return .object(vm.allocateForeign("kotlin.jvm.functions.Function1", DirectFunction(result: update.chapters)))
        }
        register("eu.kanade.tachiyomi.source.model.SMangaUpdate.getRelated()Lkotlin/jvm/functions/Function1;") { vm, _ in
            .object(0)
        }

        register("eu.kanade.tachiyomi.source.model.Page.<init>(ILjava/lang/String;Ljava/lang/String;Landroid/net/Uri;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Page.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativePage(
                index: vm.int(args, 1),
                url: vm.handle(args, 2),
                imageUrl: vm.handle(args, 3)
            )
            return .void
        }
        register("eu.kanade.tachiyomi.source.model.Page.<init>(ILjava/lang/String;Ljava/lang/String;Landroid/net/Uri;ILkotlin/jvm/internal/DefaultConstructorMarker;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Page.<init>") }
            let mask = vm.int(args, 5)
            vm.foreign[vm.handle(args, 0)] = NativePage(
                index: vm.int(args, 1),
                url: mask & 2 != 0 ? vm.stringHandle("") : vm.handle(args, 2),
                imageUrl: mask & 4 != 0 ? 0 : vm.handle(args, 3)
            )
            return .void
        }
        register("eu.kanade.tachiyomi.source.model.Page.<init>(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Page.<init>") }
            let page = NativePage(
                index: 0,
                url: vm.handle(args, 1),
                imageUrl: vm.handle(args, 2)
            )
            page.musicKey = vm.handle(args, 3)
            vm.foreign[vm.handle(args, 0)] = page
            return .void
        }
        register("eu.kanade.tachiyomi.source.model.Page.<init>(Ljava/lang/String;Ljava/lang/String;Ljava/lang/String;ILkotlin/jvm/internal/DefaultConstructorMarker;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Page.<init>") }
            let mask = vm.int(args, 4)
            let page = NativePage(
                index: 0,
                url: vm.handle(args, 1),
                imageUrl: (mask & 2) != 0 ? 0 : vm.handle(args, 2)
            )
            page.musicKey = (mask & 4) != 0 ? 0 : vm.handle(args, 3)
            vm.foreign[vm.handle(args, 0)] = page
            return .void
        }
        register("eu.kanade.tachiyomi.source.model.Page.update(JJF)V") { _, _ in .void }
        register("eu.kanade.tachiyomi.source.model.Page.getUri()Landroid/net/Uri;") { vm, _ in
            .object(vm.runtimeInstance("android.net.Uri"))
        }
        register("eu.kanade.tachiyomi.source.model.Page.setUri(Landroid/net/Uri;)V") { _, _ in .void }
        register("eu.kanade.tachiyomi.source.model.Page.getIndex()I") { vm, args in
            guard let page = vm.payload(at: vm.handle(args, 0), as: NativePage.self) else { return .int(0) }
            return .int(page.index)
        }
        register("eu.kanade.tachiyomi.source.model.Page.getUrl()Ljava/lang/String;") { vm, args in
            guard let page = vm.payload(at: vm.handle(args, 0), as: NativePage.self) else { return .object(0) }
            return .object(page.url)
        }
        register("eu.kanade.tachiyomi.source.model.Page.getImageUrl()Ljava/lang/String;") { vm, args in
            guard let page = vm.payload(at: vm.handle(args, 0), as: NativePage.self) else { return .object(0) }
            return .object(page.imageUrl)
        }
        register("eu.kanade.tachiyomi.source.model.Page.setImageUrl(Ljava/lang/String;)V") { vm, args in
            guard let page = vm.payload(at: vm.handle(args, 0), as: NativePage.self) else { return .void }
            page.imageUrl = vm.handle(args, 1)
            return .void
        }
        register("eu.kanade.tachiyomi.source.model.Page.getMusicKey()Ljava/lang/String;") { vm, args in
            guard let page = vm.payload(at: vm.handle(args, 0), as: NativePage.self) else { return .object(0) }
            return .object(page.musicKey)
        }
        register("eu.kanade.tachiyomi.source.model.Page.setMusicKey(Ljava/lang/String;)V") { vm, args in
            guard let page = vm.payload(at: vm.handle(args, 0), as: NativePage.self) else { return .void }
            page.musicKey = vm.handle(args, 1)
            return .void
        }
    }

    private func installFilterStandIns() {
        let owner = "eu.kanade.tachiyomi.source.model.Filter"
        let listOwner = "eu.kanade.tachiyomi.source.model.FilterList"

        // Filter<T>(name, state) is the base of every filter. Extension subclasses call the
        // stand-ins for the concrete kinds below; these answer when a method reference is to
        // the base class, as Kotlin emits for an inherited `name` or `state`.
        register("\(owner).<init>(Ljava/lang/String;Ljava/lang/Object;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Filter.<init>") }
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
        register("\(owner)$CheckBox.setName(Ljava/lang/String;)V") { _, _ in .void }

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

        register("\(listOwner).<init>([Leu/kanade/tachiyomi/source/model/Filter;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("FilterList.<init>") }
            var items: [UInt32] = []
            if case .array(let array)? = vm.object(at: vm.handle(args, 1)) {
                items = array.words
            }
            vm.foreign[vm.handle(args, 0)] = NativeList(items)
            return .void
        }
        register("\(listOwner).<init>(Ljava/util/List;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("FilterList.<init>") }
            let items = vm.elements(of: vm.handle(args, 1)) ?? []
            vm.foreign[vm.handle(args, 0)] = NativeList(items)
            return .void
        }
        register("\(listOwner).isEmpty()Z") { vm, args in
            guard let list = vm.payload(at: vm.handle(args, 0), as: NativeList.self) else { return .int(1) }
            return .int(list.items.isEmpty ? 1 : 0)
        }
        register("\(listOwner).iterator()Ljava/util/Iterator;") { vm, args in
            let items = vm.payload(at: vm.handle(args, 0), as: NativeList.self)?.items ?? []
            return .object(vm.allocateForeign("java.util.Iterator", NativeIterator(items)))
        }
        register("\(listOwner).size()I") { vm, args in
            .int(Int32(vm.payload(at: vm.handle(args, 0), as: NativeList.self)?.items.count ?? 0))
        }
        register("\(listOwner).get(I)Leu/kanade/tachiyomi/source/model/Filter;") { vm, args in
            let items = vm.payload(at: vm.handle(args, 0), as: NativeList.self)?.items ?? []
            let index = Int(vm.int(args, 1))
            return .object(items.indices.contains(index) ? items[index] : 0)
        }
        register("\(listOwner).getList()Ljava/util/List;") { vm, args in
            let items = vm.payload(at: vm.handle(args, 0), as: NativeList.self)?.items ?? []
            return .object(vm.listHandle(items))
        }

        // Filter.Text
        register("\(owner)$Text.<init>(Ljava/lang/String;Ljava/lang/String;ILkotlin/jvm/internal/DefaultConstructorMarker;)V") { vm, args in
            let filter = NativeFilter(name: vm.text(args, 1), kind: .text)
            let flags = vm.int(args, 3)
            filter.state = (flags & 2) != 0 ? vm.stringHandle("") : vm.handle(args, 2)
            vm.foreign[vm.handle(args, 0)] = filter
            return .void
        }
        register("\(owner)$Text.<init>(Ljava/lang/String;Ljava/lang/String;)V") { vm, args in
            let filter = NativeFilter(name: vm.text(args, 1), kind: .text)
            filter.state = vm.handle(args, 2)
            vm.foreign[vm.handle(args, 0)] = filter
            return .void
        }
        register("\(owner)$Text.<init>(Ljava/lang/String;)V") { vm, args in
            let filter = NativeFilter(name: vm.text(args, 1), kind: .text)
            filter.state = vm.stringHandle("")
            vm.foreign[vm.handle(args, 0)] = filter
            return .void
        }

        // Filter.CheckBox
        register("\(owner)$CheckBox.<init>(Ljava/lang/String;ZILkotlin/jvm/internal/DefaultConstructorMarker;)V") { vm, args in
            let filter = NativeFilter(name: vm.text(args, 1), kind: .checkbox)
            let flags = vm.int(args, 3)
            let value = (flags & 2) != 0 ? false : vm.int(args, 2) != 0
            filter.state = vm.boxedBoolean(value)
            vm.foreign[vm.handle(args, 0)] = filter
            return .void
        }
        register("\(owner)$CheckBox.<init>(Ljava/lang/String;Z)V") { vm, args in
            let filter = NativeFilter(name: vm.text(args, 1), kind: .checkbox)
            filter.state = vm.boxedBoolean(vm.int(args, 2) != 0)
            vm.foreign[vm.handle(args, 0)] = filter
            return .void
        }

        // Filter.TriState
        register("\(owner)$TriState.<init>(Ljava/lang/String;IILkotlin/jvm/internal/DefaultConstructorMarker;)V") { vm, args in
            let filter = NativeFilter(name: vm.text(args, 1), kind: .tristate)
            let flags = vm.int(args, 3)
            let state = (flags & 2) != 0 ? Int32(0) : vm.int(args, 2)
            filter.state = vm.boxedInt(state)
            vm.foreign[vm.handle(args, 0)] = filter
            return .void
        }
        register("\(owner)$TriState.<init>(Ljava/lang/String;I)V") { vm, args in
            let filter = NativeFilter(name: vm.text(args, 1), kind: .tristate)
            filter.state = vm.boxedInt(vm.int(args, 2))
            vm.foreign[vm.handle(args, 0)] = filter
            return .void
        }
        register("\(owner)$TriState.<init>(Ljava/lang/String;)V") { vm, args in
            let filter = NativeFilter(name: vm.text(args, 1), kind: .tristate)
            filter.state = vm.boxedInt(0)
            vm.foreign[vm.handle(args, 0)] = filter
            return .void
        }
        register("\(owner)$TriState.isIncluded()Z") { vm, args in
            .int(vm.filterIntState(args, 0) == 1 ? 1 : 0)
        }
        register("\(owner)$TriState.isExcluded()Z") { vm, args in
            .int(vm.filterIntState(args, 0) == 2 ? 1 : 0)
        }
        register("\(owner)$TriState.isIgnored()Z") { vm, args in
            .int(vm.filterIntState(args, 0) == 0 ? 1 : 0)
        }

        // Filter.Select
        let selectSignatures: [(String, Int)] = [
            ("(Ljava/lang/String;[Ljava/lang/Object;I)V", 3),
            ("(Ljava/lang/String;[Ljava/lang/String;I)V", 3),
            ("(Ljava/lang/String;[Ljava/lang/Object;ILkotlin/jvm/internal/DefaultConstructorMarker;)V", 3),
            ("(Ljava/lang/String;[Ljava/lang/Object;IILkotlin/jvm/internal/DefaultConstructorMarker;)V", 3),
            ("(Ljava/lang/String;[Ljava/lang/String;IILkotlin/jvm/internal/DefaultConstructorMarker;)V", 3),
        ]
        for (signature, stateIndex) in selectSignatures {
            register("\(owner)$Select.<init>\(signature)") { vm, args in
                let filter = NativeFilter(name: vm.text(args, 1), kind: .select)
                filter.items = vm.handle(args, 2)
                filter.state = vm.boxedInt(vm.int(args, stateIndex))
                vm.foreign[vm.handle(args, 0)] = filter
                return .void
            }
        }
        register("\(owner)$Select.getValues()[Ljava/lang/Object;") { vm, args in
            let words = vm.filterItemHandles(vm.filter(args, 0)?.items ?? 0)
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/lang/Object;", words: words))))
        }
        register("\(owner)$Select.getValues()[Ljava/lang/String;") { vm, args in
            let words = vm.filterItemHandles(vm.filter(args, 0)?.items ?? 0)
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/lang/String;", words: words))))
        }
        register("\(owner)$Select.getDisplayValues()Ljava/util/List;") { vm, args in
            let values = vm.filterItemHandles(vm.filter(args, 0)?.items ?? 0)
                .map { vm.stringHandle(vm.stringValue(of: $0)) }
            return .object(vm.listHandle(values))
        }

        // Filter.Group
        register("\(owner)$Group.<init>(Ljava/lang/String;Ljava/util/List;)V") { vm, args in
            let filter = NativeFilter(name: vm.text(args, 1), kind: .group)
            filter.items = vm.handle(args, 2)
            filter.state = vm.handle(args, 2)
            vm.foreign[vm.handle(args, 0)] = filter
            return .void
        }
        register("\(owner)$Group.getItems()Ljava/util/List;") { vm, args in
            .object(vm.filter(args, 0)?.items ?? 0)
        }

        register("\(owner)$Header.<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Filter.Header.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeFilter(name: vm.text(args, 1), kind: .header)
            return .void
        }
        register("\(owner)$Separator.<init>(Ljava/lang/String;ILkotlin/jvm/internal/DefaultConstructorMarker;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Filter.Separator.<init>") }
            let name = vm.int(args, 2) & 1 != 0 ? "" : vm.text(args, 1)
            vm.foreign[vm.handle(args, 0)] = NativeFilter(name: name, kind: .separator)
            return .void
        }
        register("\(owner)$Separator.<init>(Ljava/lang/String;)V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Filter.Separator.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeFilter(name: vm.text(args, 1), kind: .separator)
            return .void
        }
        register("\(owner)$Separator.<init>()V") { vm, args in
            guard vm.handle(args, 0) != 0 else { throw InterpreterError.nullReference("Filter.Separator.<init>") }
            vm.foreign[vm.handle(args, 0)] = NativeFilter(name: "", kind: .separator)
            return .void
        }

        // Filter.Sort: its choice is a Selection of an index and a direction.
        let selection = "L" + owner.replacingOccurrences(of: ".", with: "/") + "$Sort$Selection;"
        register("\(owner)$Sort$Selection.<init>(IZ)V") { vm, args in
            guard vm.handle(args, 0) != 0 else {
                throw InterpreterError.nullReference("Filter.Sort.Selection.<init>")
            }
            vm.foreign[vm.handle(args, 0)] = NativeSortSelection(
                index: vm.int(args, 1),
                ascending: vm.int(args, 2) != 0
            )
            return .void
        }
        register("\(owner)$Sort$Selection.copy(IZ)\(selection)") { vm, args in
            .object(vm.allocateForeign(
                "eu.kanade.tachiyomi.source.model.Filter$Sort$Selection",
                NativeSortSelection(index: vm.int(args, 1), ascending: vm.int(args, 2) != 0)
            ))
        }
        register("\(owner)$Sort$Selection.getIndex()I") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeSortSelection.self)?.index ?? 0)
        }
        register("\(owner)$Sort$Selection.getAscending()Z") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeSortSelection.self)?.ascending == true ? 1 : 0)
        }
        register("\(owner)$Sort$Selection.component1()I") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeSortSelection.self)?.index ?? 0)
        }
        register("\(owner)$Sort$Selection.component2()Z") { vm, args in
            .int(vm.payload(at: vm.handle(args, 0), as: NativeSortSelection.self)?.ascending == true ? 1 : 0)
        }
        register("\(owner)$Sort$Selection.toString()Ljava/lang/String;") { vm, args in
            let selection = vm.payload(at: vm.handle(args, 0), as: NativeSortSelection.self)
            let text = "Selection(index=\(selection?.index ?? 0), ascending=\(selection?.ascending == true))"
            return .object(vm.stringHandle(text))
        }
        register("\(owner)$Sort.<init>(Ljava/lang/String;[Ljava/lang/String;\(selection))V") { vm, args in
            let filter = NativeFilter(name: vm.text(args, 1), kind: .sort)
            filter.items = vm.handle(args, 2)
            filter.state = vm.handle(args, 3)
            vm.foreign[vm.handle(args, 0)] = filter
            return .void
        }
        register("\(owner)$Sort.<init>(Ljava/lang/String;[Ljava/lang/String;\(selection)ILkotlin/jvm/internal/DefaultConstructorMarker;)V") { vm, args in
            let filter = NativeFilter(name: vm.text(args, 1), kind: .sort)
            filter.items = vm.handle(args, 2)
            let flags = vm.int(args, 4)
            filter.state = (flags & 4) != 0 ? 0 : vm.handle(args, 3)
            vm.foreign[vm.handle(args, 0)] = filter
            return .void
        }
        register("\(owner)$Sort.getValues()[Ljava/lang/String;") { vm, args in
            let words = vm.filterItemHandles(vm.filter(args, 0)?.items ?? 0)
            return .object(vm.allocate(.array(HeapArray(typeDescriptor: "[Ljava/lang/String;", words: words))))
        }
        register("\(owner)$Sort.getDisplayValues()Ljava/util/List;") { vm, args in
            let values = vm.filterItemHandles(vm.filter(args, 0)?.items ?? 0)
                .map { vm.stringHandle(vm.stringValue(of: $0)) }
            return .object(vm.listHandle(values))
        }
    }

    // MARK: - Search filters, between a source and the app

    /// A filter object behind a handle.
    func filter(_ arguments: [UInt32], _ index: Int) -> NativeFilter? {
        payload(at: handle(arguments, index), as: NativeFilter.self)
    }

    /// An integer-valued filter's state, whichever filter it is.
    func filterIntState(_ arguments: [UInt32], _ index: Int) -> Int {
        guard let filter = filter(arguments, index),
              let box = payload(at: filter.state, as: NativeBox.self)
        else { return 0 }
        return Int(Int32(bitPattern: box.bits))
    }

    /// The handles a selection or sort offers, or a group's child filters.
    func filterItemHandles(_ handle: UInt32) -> [UInt32] {
        elements(of: handle) ?? []
    }

    /// A source's FilterList as the rows the filter sheet shows, groups included.
    func filterRows(from handle: UInt32) -> [SourceFilter] {
        filterItemHandles(handle).compactMap { filterRow(at: $0) }
    }

    private func filterRow(at handle: UInt32) -> SourceFilter? {
        guard let filter = payload(at: handle, as: NativeFilter.self) else { return nil }
        let name = filter.name

        switch filter.kind {
        case .header:
            return SourceFilter(type: "header", name: name)
        case .separator:
            return SourceFilter(type: "separator", name: name)
        case .text:
            return SourceFilter(type: "text", name: name, text: string(at: filter.state) ?? "")
        case .checkbox:
            return SourceFilter(
                type: "checkbox",
                name: name,
                checked: payload(at: filter.state, as: NativeBox.self)?.bits != 0
            )
        case .tristate:
            return SourceFilter(type: "tristate", name: name, index: filterBoxedInt(filter.state))
        case .select:
            let values = filterItemHandles(filter.items).map { stringValue(of: $0) }
            return SourceFilter(
                type: "select",
                name: name,
                values: values,
                index: filterBoxedInt(filter.state) ?? 0
            )
        case .sort:
            let values = filterItemHandles(filter.items).map { stringValue(of: $0) }
            let selection = payload(at: filter.state, as: NativeSortSelection.self)
            return SourceFilter(
                type: "sort",
                name: name,
                values: values,
                index: selection.map { Int($0.index) },
                checked: selection?.ascending
            )
        case .group:
            return SourceFilter(
                type: "group",
                name: name,
                children: filterItemHandles(filter.items).compactMap { filterRow(at: $0) }
            )
        }
    }

    private func filterBoxedInt(_ handle: UInt32) -> Int? {
        guard let box = payload(at: handle, as: NativeBox.self) else { return nil }
        return Int(Int32(bitPattern: box.bits))
    }

    /// Puts the sheet's chosen values into a fresh FilterList's own filter objects, paired by
    /// position and name, the way Mihon applies a filter list back to a source.
    func applySourceFilters(_ chosen: [SourceFilter], to handle: UInt32) {
        applyFilterRows(chosen, to: filterItemHandles(handle))
    }

    private func applyFilterRows(_ chosen: [SourceFilter], to handles: [UInt32]) {
        for (row, handle) in zip(chosen, handles) {
            guard let filter = payload(at: handle, as: NativeFilter.self),
                  row.name == filter.name else { continue }

            switch filter.kind {
            case .header, .separator:
                break
            case .text:
                if let text = row.text { filter.state = stringHandle(text) }
            case .checkbox:
                if let checked = row.checked { filter.state = boxedBoolean(checked) }
            case .tristate:
                if let index = row.index, (0...2).contains(index) {
                    filter.state = boxedInt(Int32(index))
                }
            case .select:
                let count = filterItemHandles(filter.items).count
                if let index = row.index, index >= 0, index < count {
                    filter.state = boxedInt(Int32(index))
                }
            case .sort:
                let count = filterItemHandles(filter.items).count
                if let index = row.index, index >= 0, index < count {
                    filter.state = allocateForeign(
                        filter.sortSelectionClass,
                        NativeSortSelection(index: Int32(index), ascending: row.checked ?? false)
                    )
                }
            case .group:
                applyFilterRows(row.children, to: filterItemHandles(filter.items))
            }
        }
    }

    // MARK: - Helpers

    func manga(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeManga {
        guard let manga = payload(at: handle(arguments, index), as: NativeManga.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not an SManga")
        }
        return manga
    }

    func chapter(_ arguments: [UInt32], _ index: Int, _ name: String) throws -> NativeChapter {
        guard let chapter = payload(at: handle(arguments, index), as: NativeChapter.self) else {
            throw InterpreterError.malformed("\(name) on a value that is not an SChapter")
        }
        return chapter
    }

    private func set(_ key: String, in manga: NativeManga, to value: UInt32) {
        switch key {
        case "url": manga.url = value
        case "title": manga.title = value
        case "thumbnailURL": manga.thumbnailURL = value
        case "banner": manga.banner = value
        case "artist": manga.artist = value
        case "author": manga.author = value
        case "description": manga.description = value
        case "altTitles": manga.altTitles = value
        case "language": manga.language = value
        case "originalLanguage": manga.originalLanguage = value
        case "rating": manga.rating = value
        case "externalLinks": manga.externalLinks = value
        case "extraInfo": manga.extraInfo = value
        case "stats": manga.stats = value
        case "updateStrategy": manga.updateStrategy = value
        case "trackers": manga.trackers = value
        case "readingMode": manga.readingMode = value
        case "memo": manga.memo = value
        default: break
        }
    }

    private func get(_ key: String, in manga: NativeManga) -> UInt32 {
        switch key {
        case "url": return manga.url
        case "title": return manga.title
        case "thumbnailURL": return manga.thumbnailURL
        case "banner": return manga.banner
        case "artist": return manga.artist
        case "author": return manga.author
        case "description": return manga.description
        case "altTitles": return manga.altTitles
        case "language": return manga.language
        case "originalLanguage": return manga.originalLanguage
        case "rating": return manga.rating
        case "externalLinks": return manga.externalLinks
        case "extraInfo": return manga.extraInfo
        case "stats": return manga.stats
        case "updateStrategy": return manga.updateStrategy
        case "trackers": return manga.trackers
        case "readingMode": return manga.readingMode
        case "memo": return manga.memo
        default: return 0
        }
    }

    private func set(_ key: String, in chapter: NativeChapter, to value: UInt32) {
        switch key {
        case "url": chapter.url = value
        case "name": chapter.name = value
        case "number": chapter.number = value
        case "scanlator": chapter.scanlator = value
        case "scanlators": chapter.scanlators = value
        case "volume": chapter.volume = value
        case "language": chapter.language = value
        case "contentAccess": chapter.contentAccess = value
        case "note": chapter.note = value
        case "stats": chapter.stats = value
        case "thumbnail": chapter.thumbnail = value
        case "memo": chapter.memo = value
        default: break
        }
    }

    private func get(_ key: String, in chapter: NativeChapter) -> UInt32 {
        switch key {
        case "url": return chapter.url
        case "name": return chapter.name
        case "number": return chapter.number
        case "scanlator": return chapter.scanlator
        case "scanlators": return chapter.scanlators
        case "volume": return chapter.volume
        case "language": return chapter.language
        case "contentAccess": return chapter.contentAccess
        case "note": return chapter.note
        case "stats": return chapter.stats
        case "thumbnail": return chapter.thumbnail
        case "memo": return chapter.memo
        default: return 0
        }
    }
}
