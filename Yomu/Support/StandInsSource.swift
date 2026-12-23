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
    var dateUpload: Int64 = 0
    var scanlator: UInt32 = 0
    var scanlators: UInt32 = 0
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

    init(manga: UInt32, chapters: UInt32) {
        self.manga = manga
        self.chapters = chapters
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
        register("eu.kanade.tachiyomi.source.model.SMangaUpdate.getManga()Leu/kanade/tachiyomi/source/model/SManga;") { vm, args in
            guard let update = vm.payload(at: vm.handle(args, 0), as: NativeMangaUpdate.self) else { return .object(0) }
            return .object(update.manga)
        }
        register("eu.kanade.tachiyomi.source.model.SMangaUpdate.getChapters()Ljava/util/List;") { vm, args in
            guard let update = vm.payload(at: vm.handle(args, 0), as: NativeMangaUpdate.self) else { return .object(0) }
            return .object(update.chapters)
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
            filter.state = (flags & 2) != 0 ? 0 : vm.handle(args, 3)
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
                        "eu.kanade.tachiyomi.source.model.Filter$Sort$Selection",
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
        case "scanlator": chapter.scanlator = value
        case "scanlators": chapter.scanlators = value
        case "thumbnail": chapter.thumbnail = value
        case "memo": chapter.memo = value
        default: break
        }
    }

    private func get(_ key: String, in chapter: NativeChapter) -> UInt32 {
        switch key {
        case "url": return chapter.url
        case "name": return chapter.name
        case "scanlator": return chapter.scanlator
        case "scanlators": return chapter.scanlators
        case "thumbnail": return chapter.thumbnail
        case "memo": return chapter.memo
        default: return 0
        }
    }
}
