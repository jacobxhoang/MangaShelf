//
//  TachidokuTests.swift
//  TachidokuTests
//
//  The rules that decide what a title page shows and what counts as an update: the parts worth
//  pinning down, since they are what was wrong when authors and tags did not load.
//

import Foundation
import Testing
@testable import Tachidoku

struct MangaModelTests {
    private func manga(
        author: String = "",
        artist: String = "",
        genres: [String] = [],
        summary: String = "",
        status: Manga.Status = .unknown
    ) -> Manga {
        Manga(
            sourceID: "yomu:1",
            url: "/manga/one",
            title: "One",
            author: author,
            artist: artist,
            summary: summary,
            genres: genres,
            status: status,
            coverSeed: 1
        )
    }

    @Test func bylineNamesBothWhenTheyDiffer() {
        #expect(manga(author: "Aiko", artist: "Ben").byline == "Aiko · Ben")
    }

    @Test func bylineNamesOneOnce() {
        #expect(manga(author: "Aiko", artist: "Aiko").byline == "Aiko")
        #expect(manga(author: "Aiko").byline == "Aiko")
    }

    @Test func bylineSaysUnknownWhenNobodyIsNamed() {
        #expect(manga().byline == "Unknown author")
    }

    @Test func authorLinksBecomeNames() {
        let html = "<a href=\"https://weebcentral.com/search?author=KANESHIRO+Muneyuki\" class=\"link\">KANESHIRO Muneyuki</a>, <a href=\"https://weebcentral.com/search?author=NOMURA+Yuusuke\" class=\"link\">NOMURA Yuusuke</a>"
        let cleaned = Manga.plainNames(html)
        #expect(cleaned == "KANESHIRO Muneyuki, NOMURA Yuusuke")
        #expect(manga(author: cleaned).byline == "KANESHIRO Muneyuki, NOMURA Yuusuke")
    }

    @Test func plainNamesLeavePlainNamesAlone() {
        #expect(Manga.plainNames("Eiichiro Oda") == "Eiichiro Oda")
        #expect(Manga.plainNames("<b>One</b> ,  <i>Two</i>") == "One, Two")
    }

    @Test func plainNamesPutEntitiesBack() {
        #expect(Manga.plainNames("A &amp; B") == "A & B")
    }

    @Test func unknownStatusHasNoSubtitle() {
        #expect(manga().statusSubtitle == nil)
        #expect(manga(status: .ongoing).statusSubtitle == "Ongoing")
    }

    @Test func mergingKeepsWhatTheDetailsCallLeftOut() {
        let known = manga(author: "Aiko", genres: ["Romance"], summary: "Known", status: .ongoing)
        // A source that answers a details call with only a title and a thumbnail.
        var fresh = manga()
        fresh.title = "One, remastered"
        fresh.thumbnailURL = URL(string: "https://example.com/one.jpg")

        let merged = known.merging(fresh)

        #expect(merged.title == "One, remastered")
        #expect(merged.author == "Aiko")
        #expect(merged.genres == ["Romance"])
        #expect(merged.summary == "Known")
        #expect(merged.status == .ongoing)
        #expect(merged.thumbnailURL?.absoluteString == "https://example.com/one.jpg")
    }

    @Test func mergingTakesWhatTheDetailsCallDidSend() {
        let known = manga(author: "Aiko")
        let merged = known.merging(manga(author: "Ben", artist: "Cleo", genres: ["Comedy"], status: .completed))

        #expect(merged.author == "Ben")
        #expect(merged.artist == "Cleo")
        #expect(merged.genres == ["Comedy"])
        #expect(merged.status == .completed)
    }
}

struct UpdateRuleTests {
    private func chapter(_ number: Double, daysAgo: Double = 0) -> Chapter {
        Chapter(
            mangaID: "yomu:1|/manga/one",
            url: "/chapter/\(number)",
            name: "Chapter \(Int(number))",
            number: number,
            dateUpload: Date(timeIntervalSince1970: 1_700_000_000 - daysAgo * 86_400)
        )
    }

    @Test func onlyChaptersPastTheNewestSeenAreNew() {
        let list = [chapter(1), chapter(2), chapter(3)]
        let fresh = AppStore.fresh(list, lastNumber: 2, lastDate: chapter(2).dateUpload)

        #expect(fresh.map(\.number) == [3])
    }

    @Test func nothingIsNewWhenTheListHasNotGrown() {
        let list = [chapter(1), chapter(2)]
        #expect(AppStore.fresh(list, lastNumber: 2, lastDate: chapter(2).dateUpload).isEmpty)
    }

    @Test func aFirstCheckReportsNothing() {
        // No number seen yet: the whole list is not "new", it is what the library starts with.
        #expect(AppStore.fresh([chapter(1), chapter(2)], lastNumber: nil, lastDate: nil).isEmpty)
    }

    @Test func sourcesWithoutNumbersFallBackToDates() {
        // Some sources hand every chapter the same number (-1): dates decide.
        let old = chapter(-1, daysAgo: 10)
        let new = chapter(-1, daysAgo: 1)
        let fresh = AppStore.fresh([old, new], lastNumber: -1, lastDate: old.dateUpload)

        #expect(fresh.count == 1)
        #expect(fresh.first?.url == new.url)
    }
}

struct SettingsDecodingTests {
    @Test func anOlderSettingsFileStillLoads() throws {
        // What a build before the chapter and library settings wrote.
        let json = """
        {"readingMode":"webtoon","showPageNumber":false,"doublePage":true,"serverURL":"http://box:4567"}
        """.data(using: .utf8)!

        let settings = try JSONDecoder().decode(Settings.self, from: json)

        #expect(settings.readingMode == .webtoon)
        #expect(settings.showPageNumber == false)
        #expect(settings.doublePage == true)
        #expect(settings.chapterOrder == .newest)
        #expect(settings.chapterFilter == .all)
        #expect(settings.keepScreenOn == true)
        #expect(settings.librarySort == .title)
        #expect(settings.libraryFilter == .all)
        #expect(settings.libraryDisplay == .covers)
        #expect(settings.readerBackground == .black)
        #expect(settings.webtoonNextChapter == true)
        #expect(settings.readerTapLayout == .edgesAndCenter)
        #expect(settings.backupSchedule == .off)
        #expect(settings.incognito == false)
        #expect(settings.readerBrightness == 0)
    }

    @Test func settingsSurviveARoundTrip() throws {
        var settings = Settings()
        settings.chapterOrder = .oldest
        settings.chapterFilter = .downloaded
        settings.librarySort = .recentlyRead
        settings.libraryFilter = .unread
        settings.libraryDisplay = .list
        settings.readerBackground = .dim
        settings.readerTapLayout = .reversed
        settings.backupSchedule = .daily
        settings.incognito = true
        settings.readerBrightness = 0.6

        let data = try JSONEncoder().encode(settings)
        let restored = try JSONDecoder().decode(Settings.self, from: data)

        #expect(restored == settings)
    }

    @Test func aBackupIsDueOnlyAfterItsSchedulePasses() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let day: TimeInterval = 24 * 60 * 60

        #expect(!BackupSchedule.off.isDue(last: nil, now: now))
        #expect(!BackupSchedule.off.isDue(last: now.addingTimeInterval(-day * 30), now: now))

        #expect(BackupSchedule.daily.isDue(last: nil, now: now))
        #expect(!BackupSchedule.daily.isDue(last: now.addingTimeInterval(-day + 60), now: now))
        #expect(BackupSchedule.daily.isDue(last: now.addingTimeInterval(-day), now: now))

        #expect(BackupSchedule.weekly.isDue(last: nil, now: now))
        #expect(!BackupSchedule.weekly.isDue(last: now.addingTimeInterval(-day * 6), now: now))
        #expect(BackupSchedule.weekly.isDue(last: now.addingTimeInterval(-day * 7), now: now))
    }

    @Test func aLibraryEntryFromAnOlderFileLoads() throws {
        let json = """
        {"manga":{"sourceID":"yomu:1","url":"/manga/one","title":"One","author":"Aiko",
        "artist":"","summary":"","genres":["Romance"],"status":"ongoing","coverSeed":7},
        "dateAdded":0}
        """.data(using: .utf8)!

        let entry = try JSONDecoder().decode(LibraryEntry.self, from: json)

        #expect(entry.manga.author == "Aiko")
        #expect(entry.categoryIDs.isEmpty)
        #expect(entry.unreadCount == nil)
        #expect(entry.autoDownload == nil)
        #expect(entry.pinned == nil)
    }
}

struct SourceFilterTests {
    @Test func aFilterListReadsWhatTheSourceLeftOut() throws {
        // A source sends only what it changed: Mihon's Filter list leaves defaults out.
        let json = """
        [{"type":"header","name":"Popular"},
         {"type":"select","name":"Order","values":["A","B"],"index":1},
         {"type":"checkbox","name":"Completed"},
         {"type":"group","name":"More","children":[{"type":"text","name":"Author"}]}]
        """.data(using: .utf8)!

        let filters = try JSONDecoder().decode([SourceFilter].self, from: json)

        #expect(filters.count == 4)
        #expect(filters[1].index == 1)
        #expect(filters[2].checked == nil)
        #expect(filters[3].children.first?.name == "Author")
        #expect(filters[3].children.first?.text == nil)
        #expect(filters.hasEditableFilters)
    }

    @Test func aListOfOnlyHeadingsHasNothingToEdit() throws {
        let json = #"[{"type":"header","name":"Popular"},{"type":"separator","name":""}]"#
            .data(using: .utf8)!

        let filters = try JSONDecoder().decode([SourceFilter].self, from: json)
        #expect(!filters.hasEditableFilters)
    }

    @Test func filtersRoundTripThroughTheInterpreter() throws {
        let vm = VirtualMachine(dex: try DexFile(data: InterpreterSelfTest.makeDEX()))
        let owner = "eu.kanade.tachiyomi.source.model.Filter"
        let selection = "L" + owner.replacingOccurrences(of: ".", with: "/") + "$Sort$Selection;"

        let header = vm.allocateForeign("\(owner)$Header", NSNull())
        _ = try vm.call(
            method: "<init>",
            descriptor: "(Ljava/lang/String;)V",
            on: header,
            arguments: [.object(vm.stringHandle("Filters"))]
        )

        let values = vm.allocate(.array(HeapArray(
            typeDescriptor: "[Ljava/lang/Object;",
            words: [vm.stringHandle("A"), vm.stringHandle("B")]
        )))
        let select = vm.allocateForeign("\(owner)$Select", NSNull())
        _ = try vm.call(
            method: "<init>",
            descriptor: "(Ljava/lang/String;[Ljava/lang/Object;I)V",
            on: select,
            arguments: [.object(vm.stringHandle("Order")), .object(values), .int(1)]
        )

        let checkbox = vm.allocateForeign("\(owner)$CheckBox", NSNull())
        _ = try vm.call(
            method: "<init>",
            descriptor: "(Ljava/lang/String;Z)V",
            on: checkbox,
            arguments: [.object(vm.stringHandle("Completed")), .int(0)]
        )

        let triState = vm.allocateForeign("\(owner)$TriState", NSNull())
        _ = try vm.call(
            method: "<init>",
            descriptor: "(Ljava/lang/String;I)V",
            on: triState,
            arguments: [.object(vm.stringHandle("Genre")), .int(0)]
        )

        let text = vm.allocateForeign("\(owner)$Text", NSNull())
        _ = try vm.call(
            method: "<init>",
            descriptor: "(Ljava/lang/String;Ljava/lang/String;)V",
            on: text,
            arguments: [.object(vm.stringHandle("Author")), .object(vm.stringHandle(""))]
        )
        let group = vm.allocateForeign("\(owner)$Group", NSNull())
        _ = try vm.call(
            method: "<init>",
            descriptor: "(Ljava/lang/String;Ljava/util/List;)V",
            on: group,
            arguments: [.object(vm.stringHandle("More")), .object(vm.listHandle([text]))]
        )

        let sortSelection = vm.allocateForeign("\(owner)$Sort$Selection", NSNull())
        _ = try vm.call(
            method: "<init>",
            descriptor: "(IZ)V",
            on: sortSelection,
            arguments: [.int(1), .int(1)]
        )
        let sortValues = vm.allocate(.array(HeapArray(
            typeDescriptor: "[Ljava/lang/String;",
            words: [vm.stringHandle("Newest"), vm.stringHandle("Oldest")]
        )))
        let sort = vm.allocateForeign("\(owner)$Sort", NSNull())
        _ = try vm.call(
            method: "<init>",
            descriptor: "(Ljava/lang/String;[Ljava/lang/String;\(selection))V",
            on: sort,
            arguments: [
                .object(vm.stringHandle("Sort")),
                .object(sortValues),
                .object(sortSelection),
            ]
        )

        let filterArray = vm.allocate(.array(HeapArray(
            typeDescriptor: "[Leu/kanade/tachiyomi/source/model/Filter;",
            words: [header, select, checkbox, triState, group, sort]
        )))
        let list = vm.allocateForeign("eu.kanade.tachiyomi.source.model.FilterList", NSNull())
        _ = try vm.call(
            method: "<init>",
            descriptor: "([Leu/kanade/tachiyomi/source/model/Filter;)V",
            on: list,
            arguments: [.object(filterArray)]
        )

        let rows = vm.filterRows(from: list)
        #expect(rows.count == 6)
        #expect(rows[1].values == ["A", "B"])
        #expect(rows[1].index == 1)
        #expect(rows[2].checked == false)
        #expect(rows[3].index == 0)
        #expect(rows[4].children.first?.name == "Author")
        #expect(rows[5].index == 1)
        #expect(rows[5].checked == true)

        var chosen = rows
        chosen[1].index = 0
        chosen[2].checked = true
        chosen[3].index = 2
        chosen[4].children[0].text = "Someone"
        chosen[5].index = 0
        chosen[5].checked = false
        vm.applySourceFilters(chosen, to: list)

        let updated = vm.filterRows(from: list)
        #expect(updated[1].index == 0)
        #expect(updated[2].checked == true)
        #expect(updated[3].index == 2)
        #expect(updated[4].children.first?.text == "Someone")
        #expect(updated[5].index == 0)
        #expect(updated[5].checked == false)
    }
}

struct ChapterNumberTests {
    @Test func aNameWithTheWordGivesTheNumberAfterIt() {
        #expect(ChapterNumberParser.parse(title: "Black Clover", name: "Page 392.5", number: -1) == 392.5)
        #expect(ChapterNumberParser.parse(title: "Black Clover", name: "Chapter 12", number: -1) == 12)
        #expect(ChapterNumberParser.parse(title: "One Piece", name: "Ch. 1090", number: -1) == 1090)
        #expect(ChapterNumberParser.parse(title: "One Piece", name: "#1090", number: -1) == 1090)
    }

    @Test func theNumberTheSourceGaveWins() {
        #expect(ChapterNumberParser.parse(title: "Black Clover", name: "Chapter 12", number: 7) == 7)
    }

    @Test func aTitlesOwnNumbersAreNotTheChapters() {
        #expect(ChapterNumberParser.parse(
            title: "Mob Psycho 100",
            name: "Mob Psycho 100 - Chapter 12",
            number: -1
        ) == 12)
    }

    @Test func datesAreNotChapterNumbers() {
        #expect(ChapterNumberParser.parse(title: "One Piece", name: "2024-12-21", number: -1) == -1)
        #expect(ChapterNumberParser.parse(title: "One Piece", name: "Chapter 12 (2024-12-21)", number: -1) == 12)
    }

    @Test func volumesDoNotStandInForChapters() {
        #expect(ChapterNumberParser.parse(title: "One Piece", name: "Vol. 3", number: -1) == -1)
        #expect(ChapterNumberParser.parse(title: "One Piece", name: "Vol. 3 Chapter 12", number: -1) == 12)
    }

    @Test func aNameWithoutANumberStaysUnnumbered() {
        #expect(ChapterNumberParser.parse(title: "One Piece", name: "Oneshot", number: -1) == -1)
    }

    @Test func theNumberTextShowsFractionsAndDashes() {
        var chapter = Chapter(
            mangaID: "yomu:1|/manga/one",
            url: "/chapter/1",
            name: "Page 392.5",
            number: 392.5,
            dateUpload: Date()
        )
        #expect(chapter.numberText == "392.5")

        chapter.number = 392
        #expect(chapter.numberText == "392")

        chapter.number = -1
        #expect(chapter.numberText == "–")
    }
}

struct SourceTextTests {
    @Test func aSourcesTagsSplitWhereMihonSplitsThem() {
        // Mihon keeps a source's tags as one comma-joined string and splits them on the way in.
        #expect(Manga.tags(["Action, Adventure, Comedy"]) == ["Action", "Adventure", "Comedy"])
        #expect(Manga.tags(["Action", "Comedy"]) == ["Action", "Comedy"])
        #expect(Manga.tags(["  One ,, Two  "]) == ["One", "Two"])
        #expect(Manga.tags(["", "  "]).isEmpty)
    }

    @Test func stringFormatFillsItsConversionsIn() {
        // String.format is how a source writes a tag ("Content rating: %s") or an address.
        let ratings = JavaFormat.format("Content rating: %s", count: 1) { _ in
            JavaFormat.Argument(text: "Suggestive")
        }
        #expect(ratings == "Content rating: Suggestive")

        let mixed = JavaFormat.format("%d of %d (%.1f%%)", count: 3) { index in
            JavaFormat.Argument(number: index == 2 ? 5 : Int64((index + 1) * 10), real: 7.5)
        }
        #expect(mixed == "10 of 20 (7.5%)")

        #expect(JavaFormat.format("%05d", count: 1) { _ in JavaFormat.Argument(number: 42) } == "00042")
        #expect(JavaFormat.format("%-4s|", count: 1) { _ in JavaFormat.Argument(text: "ab") } == "ab  |")
        #expect(JavaFormat.format("100%%", count: 0) { _ in JavaFormat.Argument() } == "100%")
    }
}

struct ReaderChapterListTests {
    private func chapter(_ number: Double, name: String? = nil, daysAgo: Double = 0) -> Chapter {
        Chapter(
            mangaID: "yomu:1|/manga/one",
            url: "/chapter/\(number)-\(daysAgo)",
            name: name ?? "Chapter \(number)",
            number: number,
            dateUpload: Date(timeIntervalSince1970: 1_700_000_000 - daysAgo * 86_400)
        )
    }

    @Test func theListOpensAtTheOrderTheReaderIsSetTo() {
        let list = [chapter(2), chapter(10), chapter(1)]

        #expect(ReaderChaptersSheet.arranged(list, order: .newest, query: "").map(\.number) == [10, 2, 1])
        #expect(ReaderChaptersSheet.arranged(list, order: .oldest, query: "").map(\.number) == [1, 2, 10])
    }

    @Test func aSearchNarrowsTheListToTheChaptersItNames() {
        let list = [chapter(1), chapter(2), chapter(12)]

        #expect(ReaderChaptersSheet.arranged(list, order: .newest, query: "12").map(\.number) == [12])
        #expect(ReaderChaptersSheet.arranged(list, order: .newest, query: "  ").count == 3)
        #expect(ReaderChaptersSheet.arranged(list, order: .newest, query: "Bonus").isEmpty)
    }

    @Test func chaptersTheSourceLeftUnnumberedFallBackToTheirDates() {
        // Some sources hand every chapter -1: the newest one uploaded comes first.
        let old = chapter(-1, name: "Oneshot", daysAgo: 30)
        let new = chapter(-1, name: "Oneshot, again", daysAgo: 1)

        let arranged = ReaderChaptersSheet.arranged([old, new], order: .newest, query: "")
        #expect(arranged.map(\.url) == [new.url, old.url])
    }
}

struct BackupShapeTests {
    @Test func aBackupKeepsEverythingItSaysItDoes() throws {
        let manga = Manga(
            sourceID: "yomu:1",
            url: "/manga/one",
            title: "One",
            author: "Aiko",
            artist: "",
            summary: "A story.",
            genres: ["Romance"],
            status: .ongoing,
            coverSeed: 3
        )
        let chapter = Chapter(
            mangaID: manga.id,
            url: "/chapter/1",
            name: "Chapter 1",
            number: 1,
            dateUpload: Date(timeIntervalSince1970: 1_700_000_000)
        )

        var entry = LibraryEntry(manga: manga, dateAdded: Date(timeIntervalSince1970: 1_600_000_000))
        entry.categoryIDs = ["c1"]
        entry.pinned = true

        let backup = AppStore.Backup(
            exported: Date(timeIntervalSince1970: 1_700_000_000),
            library: [entry],
            progress: [manga.id: ReadingProgress(
                chapterURL: chapter.url,
                pageIndex: 4,
                totalPages: 20,
                updated: Date(timeIntervalSince1970: 1_700_000_000)
            )],
            readChapters: [chapter.id],
            settings: Settings(),
            history: [HistoryEntry(manga: manga, chapter: chapter, page: 4, total: 20, date: Date(timeIntervalSince1970: 1_700_000_000))],
            categories: [LibraryCategory(id: "c1", name: "Romance")],
            trackerLinks: [manga.id: TrackerLink(
                service: .myAnimeList,
                entryID: 42,
                entryTitle: "One",
                score: 8,
                progress: 3,
                total: 12,
                status: "reading",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
            )]
        )

        // The view writes with ISO dates and reads them back the same way.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let restored = try decoder.decode(AppStore.Backup.self, from: encoder.encode(backup))

        #expect(restored.library.first?.manga.title == "One")
        #expect(restored.library.first?.categoryIDs == ["c1"])
        #expect(restored.library.first?.pinned == true)
        #expect(restored.progress[manga.id]?.pageIndex == 4)
        #expect(restored.readChapters.contains(chapter.id))
        #expect(restored.history.first?.total == 20)
        #expect(restored.categories.first?.name == "Romance")
        #expect(restored.trackerLinks?[manga.id]?.entryID == 42)
        #expect(restored.trackerLinks?[manga.id]?.progress == 3)
    }
}

struct TrackerTests {
    @Test func aChapterNumberBecomesProgress() {
        #expect(TrackerLink.chapterProgress(12.7) == 12)
        #expect(TrackerLink.chapterProgress(1) == 1)
        #expect(TrackerLink.chapterProgress(0) == 0)
        #expect(TrackerLink.chapterProgress(-1) == nil)
        #expect(TrackerLink.chapterProgress(.infinity) == nil)
    }

    @Test func aLinkedEntryReadsAsProgressAndScore() {
        let mal = TrackerLink(
            service: .myAnimeList,
            entryID: 1,
            entryTitle: "One",
            score: 8,
            progress: 12,
            total: 250,
            status: "reading",
            updatedAt: nil
        )
        #expect(mal.progressText == "12 / 250 chapters")
        #expect(mal.scoreText == "Score 8 / 10")
        #expect(mal.statusText == "Reading")
        #expect(mal.summary == "12 / 250 chapters · Score 8 / 10")

        let aniList = TrackerLink(
            service: .aniList,
            entryID: 2,
            entryTitle: "Two",
            score: 85,
            progress: 0,
            total: nil,
            status: "CURRENT",
            updatedAt: nil
        )
        #expect(aniList.progressText == "Not started")
        #expect(aniList.scoreText == "Score 85 / 100")
        #expect(aniList.statusText == "Reading")
    }

    @Test func myAnimeListSearchAndEntryAreRead() throws {
        let search = Data("""
        {"data":[{"node":{"id":7,"title":"One Piece","num_chapters":1100,"start_date":"1997-07-22"}}]}
        """.utf8)
        let found = try TrackerStore.parseMALSearch(search)
        #expect(found.count == 1)
        #expect(found.first?.id == 7)
        #expect(found.first?.title == "One Piece")
        #expect(found.first?.subtitle == "1997 · 1100 chapters")

        let entry = Data("""
        {"id":7,"title":"One Piece","num_chapters":1100,
         "my_list_status":{"status":"reading","score":9,"num_chapters_read":42}}
        """.utf8)
        let link = try TrackerStore.parseMALMangaDetail(entry)
        #expect(link.service == .myAnimeList)
        #expect(link.entryID == 7)
        #expect(link.progress == 42)
        #expect(link.total == 1100)
        #expect(link.score == 9)
        #expect(link.status == "reading")
    }

    @Test func aniListSearchAndEntryAreRead() throws {
        let search = Data("""
        {"data":{"Page":{"media":[
          {"id":30013,"title":{"userPreferred":"One Piece"},"chapters":1100,"startDate":{"year":1997}}
        ]}}}
        """.utf8)
        let found = try TrackerStore.parseAniListSearch(search)
        #expect(found.first?.id == 30013)
        #expect(found.first?.title == "One Piece")
        #expect(found.first?.subtitle == "1997 · 1100 chapters")

        let entry = Data("""
        {"data":{"Media":{"id":30013,"title":{"userPreferred":"One Piece"},"chapters":1100,
          "mediaListEntry":{"status":"CURRENT","score":75,"progress":12}}}}
        """.utf8)
        let link = try TrackerStore.parseAniListMedia(entry)
        #expect(link.service == .aniList)
        #expect(link.progress == 12)
        #expect(link.total == 1100)
        #expect(link.score == 75)
        #expect(link.statusText == "Reading")

        let updated = Data("""
        {"data":{"SaveMediaListEntry":{"status":"CURRENT","score":75,"progress":13}}}
        """.utf8)
        let saved = try TrackerStore.parseAniListEntry(updated, updating: link)
        #expect(saved.progress == 13)
    }

    @Test func animeEntriesAreReadAsEpisodes() throws {
        let search = Data("""
        {"data":[{"node":{"id":21,"title":"One Piece","num_episodes":1100,"start_date":"1999-10-20"}}]}
        """.utf8)
        let found = try TrackerStore.parseMALSearch(search, media: .anime)
        #expect(found.first?.subtitle == "1999 · 1100 episodes")

        let entry = Data("""
        {"id":21,"title":"One Piece","num_episodes":1100,
         "my_list_status":{"status":"watching","score":8,"num_episodes_watched":42}}
        """.utf8)
        let link = try TrackerStore.parseMALMangaDetail(entry, media: .anime)
        #expect(link.resolvedMedia == .anime)
        #expect(link.progress == 42)
        #expect(link.total == 1100)
        #expect(link.progressText == "42 / 1100 episodes")
        #expect(link.statusText == "Watching")

        let status = Data("""
        {"status":"watching","score":8,"num_episodes_watched":43}
        """.utf8)
        let updated = try TrackerStore.parseMALStatus(status, updating: link)
        #expect(updated.progress == 43)
        #expect(updated.resolvedMedia == .anime)

        let aniListSearch = Data("""
        {"data":{"Page":{"media":[
          {"id":21,"title":{"userPreferred":"One Piece"},"episodes":1100,"startDate":{"year":1999}}
        ]}}}
        """.utf8)
        let aniListFound = try TrackerStore.parseAniListSearch(aniListSearch, media: .anime)
        #expect(aniListFound.first?.subtitle == "1999 · 1100 episodes")

        let aniListEntry = Data("""
        {"data":{"Media":{"id":21,"title":{"userPreferred":"One Piece"},"episodes":1100,
          "mediaListEntry":{"status":"CURRENT","score":80,"progress":5}}}}
        """.utf8)
        let aniListLink = try TrackerStore.parseAniListMedia(aniListEntry, media: .anime)
        #expect(aniListLink.resolvedMedia == .anime)
        #expect(aniListLink.total == 1100)
        #expect(aniListLink.progressText == "5 / 1100 episodes")
        #expect(aniListLink.statusText == "Watching")
    }

    @Test func subtitleFilesBecomeCues() {
        let vtt = """
        WEBVTT

        00:00:01.000 --> 00:00:03.500 align:center
        <i>Hello</i>

        2
        00:01:02,250 --> 00:01:04,000
        Line one
        Line two
        """
        let cues = Subtitles.cues(in: vtt)
        #expect(cues.count == 2)
        #expect(cues.first?.start == 1 && cues.first?.end == 3.5)
        #expect(cues.first?.text == "Hello")
        #expect(cues.last?.start == 62.25)
        #expect(cues.last?.text == "Line one\nLine two")

        let ass = """
        [Events]
        Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
        Dialogue: 0,0:00:01.50,0:00:04.00,Default,,0,0,0,,{\\an8}Shown\\NNext
        """
        let assCues = Subtitles.cues(in: ass)
        #expect(assCues.count == 1)
        #expect(assCues.first?.start == 1.5)
        #expect(assCues.first?.text == "Shown\nNext")
        #expect(Subtitles.time("00:02:03.500") == 123.5)
        #expect(Subtitles.time("bogus") == nil)
    }

    @Test func sourceSettingsDecodeLikeTheHostSendsThem() throws {
        let json = """
        [{"key":"server","type":"list","title":"Server","summary":"Where to watch","enabled":true,
          "entries":["Auto","Main"],"entryValues":["auto","main"],"value":"auto"},
         {"key":"quality","type":"switch","title":"HD","enabled":true,"checked":true}]
        """
        let list = try JSONDecoder().decode([SourcePreference].self, from: Data(json.utf8))
        #expect(list.count == 2)
        #expect(list.first?.options.map { $0.label } == ["Auto", "Main"])
        #expect(list.first?.selectedValue == "auto")
        #expect(list.last?.checked == true)
    }
}

struct PageCacheTests {
    @Test func aPageInHandIsFoundWithoutWaiting() async {
        let manga = Manga(
            sourceID: "yomu:1",
            url: "/manga/one",
            title: "One",
            author: "",
            artist: "",
            summary: "",
            genres: [],
            status: .ongoing,
            coverSeed: 1
        )
        let chapter = Chapter(
            mangaID: manga.id,
            url: "/chapter/1",
            name: "Chapter 1",
            number: 1,
            dateUpload: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let page = PageRef(id: "\(chapter.id)#0", index: 0, kind: .generated(seed: 41))

        // Prefetched pages answer straight from memory, so the reader draws them at once.
        #expect(ImageStore.shared.cachedPageImage(for: page, manga: manga, chapter: chapter) == nil)
        _ = await ImageStore.shared.pageImage(for: page, manga: manga, chapter: chapter)
        #expect(ImageStore.shared.cachedPageImage(for: page, manga: manga, chapter: chapter) != nil)
    }
}

/// Aniyomi anime extensions and the streams their episodes play.
struct AnimeExtensionTests {
    @Test func readsAnAniyomiIndexWithItsPrefixedNameAndAnimePackage() throws {
        let json = """
        [{"name":"Aniyomi: AnimePahe","pkg":"eu.kanade.tachiyomi.animeextension.en.animepahe","apk":"apk/aniyomi-en.animepahe-v16.61.apk","lang":"en","code":61,"version":"16.61","sources":[{"name":"AnimePahe","lang":"en"}]}]
        """

        let entries = try ExtensionRepositories.jsonIndex(
            data: Data(json.utf8),
            baseURL: URL(string: "https://example.com/repo/index.min.json")!
        )

        let entry = try #require(entries.first)
        #expect(entry.name == "AnimePahe")
        #expect(entry.isAnime)
        #expect(entry.language == "en")
        #expect(entry.apkURL?.absoluteString == "https://example.com/repo/apk/aniyomi-en.animepahe-v16.61.apk")
        #expect(ExtensionRepositories.aniyomiSuggestions.count == 5)
        #expect(ExtensionRepositories.aniyomiSuggestions.contains { $0.urlString.contains("yuzono") })
        #expect(ExtensionRepositories.suggestedMangaRepositories.contains { $0.urlString.contains("cursed-manga-repo") })
        #expect(ExtensionRepositories.suggestedRepositories.count == ExtensionRepositories.suggestedMangaRepositories.count + ExtensionRepositories.aniyomiSuggestions.count)
    }

    @Test func readsHostersAndStreamsFromTheHost() throws {
        let json = """
        [
          {"name":"Server 1","url":"https://a","videos":[
            {"url":"https://cdn.example/video.m3u8","quality":"1080p","headers":{"Referer":"https://a"},"preferred":true,"subtitles":[{"url":"https://a/en.vtt","lang":"en"}]}
          ]},
          {"name":"Lazy","url":"https://b","videos":[],"lazyKey":"{\\"hosterName\\":\\"Lazy\\"}"}
        ]
        """

        let list = try JSONDecoder().decode(YomuList<VideoHoster>.self, from: Data(json.utf8))
        #expect(list.items.count == 2)

        let server = try #require(list.items.first)
        #expect(server.name == "Server 1")
        #expect(server.error == nil)
        let video = try #require(server.videos.first)
        #expect(video.url == "https://cdn.example/video.m3u8")
        #expect(video.qualityLabel == "1080p")
        #expect(video.headers["Referer"] == "https://a")
        #expect(video.preferred)
        #expect(video.subtitles.first?.lang == "en")
        #expect(video.audio.isEmpty)

        let lazy = try #require(list.items.last)
        #expect(lazy.videos.isEmpty)
        #expect(lazy.lazyKey != nil)
    }

    @Test func entriesAndChaptersWithoutAnimeFieldsStillDecode() throws {
        let entryJSON = """
        {"url":"/anime/one","title":"One","genres":[],"status":0,"initialized":false}
        """
        let entry = try JSONDecoder().decode(YomuEntry.self, from: Data(entryJSON.utf8))
        #expect(entry.hasSeasons == nil)
        #expect(entry.seasonNumber == nil)

        let chapterJSON = """
        {"mangaID":"yomu:1|/one","url":"/chapter/1","name":"Chapter 1","number":1,"dateUpload":700000000}
        """
        let chapter = try JSONDecoder().decode(Chapter.self, from: Data(chapterJSON.utf8))
        #expect(chapter.summary == nil)
        #expect(chapter.previewURL == nil)
        #expect(chapter.filler == nil)
    }
}

/// An index is what a repository is added by: either shape must read into the same listing.
struct ExtensionIndexTests {
    @Test func readsTheArrayShapeRepositoriesUsedToPublish() throws {
        let json = """
        [{"name":"Weeb Central","pkg":"eu.kanade.tachiyomi.extension.en.weebcentral","apk":"apk/weeb.apk","lang":"en","code":106028,"version":"1.6.28","nsfw":0,"sources":[{"name":"Weeb Central","lang":"en"}]}]
        """

        let entries = try ExtensionRepositories.jsonIndex(
            data: Data(json.utf8),
            baseURL: URL(string: "https://example.com/repo/index.min.json")!
        )

        #expect(entries.count == 1)
        let entry = try #require(entries.first)
        #expect(entry.packageName == "eu.kanade.tachiyomi.extension.en.weebcentral")
        #expect(entry.name == "Weeb Central")
        #expect(entry.language == "en")
        #expect(entry.version == "1.6.28")
        #expect(entry.versionCode == 106028)
        #expect(entry.sourceCount == 1)
        #expect(entry.apkURL?.absoluteString == "https://example.com/repo/apk/weeb.apk")
        #expect(entry.iconURL?.absoluteString == "https://example.com/repo/icon/eu.kanade.tachiyomi.extension.en.weebcentral.png")
    }

    @Test func readsTheWrappedShapeKeiyoushiPublishesNow() throws {
        let json = """
        {"name":"Keiyoushi","badgeLabel":"KEI","extensionList":{"extensions":[
          {"name":"Weeb Central","packageName":"eu.kanade.tachiyomi.extension.en.weebcentral","resources":{"apkUrl":"https://github.com/keiyoushi/extensions/releases/download/0/weeb.apk","jarUrl":"https://github.com/keiyoushi/extensions/releases/download/0/weeb.jar","iconUrl":"https://cdn.jsdelivr.net/gh/keiyoushi/extensions-source@main/src/en/weebcentral/ic_launcher.png"},"extensionLib":"1.6","versionCode":"106028","versionName":"1.6.28","contentWarning":"CONTENT_WARNING_MIXED","sources":[{"id":"1","name":"Weeb Central","language":"en","homeUrl":"https://weebcentral.com"}]},
          {"name":"AchyManga","packageName":"eu.kanade.tachiyomi.extension.all.achymanga","resources":{"apkUrl":"https://example.com/achy.apk"},"extensionLib":"1.6","versionCode":"106001","versionName":"1.6.1","sources":[{"language":"es"},{"language":"en"}]}
        ]}}
        """

        let entries = try ExtensionRepositories.jsonIndex(
            data: Data(json.utf8),
            baseURL: URL(string: "https://example.com/repo/index.json")!
        )

        #expect(entries.count == 2)

        let achy = try #require(entries.first)
        #expect(achy.name == "AchyManga")
        #expect(achy.language == "all")
        #expect(achy.versionCode == 106001)
        #expect(achy.apkURL?.absoluteString == "https://example.com/achy.apk")
        #expect(achy.iconURL?.absoluteString == "https://example.com/repo/icon/eu.kanade.tachiyomi.extension.all.achymanga.png")

        let weeb = try #require(entries.last)
        #expect(weeb.name == "Weeb Central")
        #expect(weeb.language == "en")
        #expect(weeb.version == "1.6.28")
        #expect(weeb.versionCode == 106028)
        #expect(weeb.sourceCount == 1)
        #expect(weeb.apkURL?.absoluteString == "https://github.com/keiyoushi/extensions/releases/download/0/weeb.apk")
        #expect(weeb.jarURL?.absoluteString == "https://github.com/keiyoushi/extensions/releases/download/0/weeb.jar")
        #expect(weeb.iconURL?.absoluteString == "https://cdn.jsdelivr.net/gh/keiyoushi/extensions-source@main/src/en/weebcentral/ic_launcher.png")
    }

    @Test func languageFallsBackToItsSources() throws {
        let json = """
        [{"name":"Odd","pkg":"com.example.odd","apk":"odd.apk","version":"1.0","sources":[{"name":"Odd","lang":"ja"}]}]
        """

        let entries = try ExtensionRepositories.jsonIndex(
            data: Data(json.utf8),
            baseURL: URL(string: "https://example.com/index.json")!
        )

        #expect(entries.first?.language == "ja")
    }

    @Test func aBarePackageNameIsReadFromTheApkFolder() throws {
        let json = """
        [{"name":"Aniyomi: AnimeSama","pkg":"eu.kanade.tachiyomi.animeextension.fr.animesama","apk":"aniyomi-fr.animesama-v16.39.apk","lang":"fr","code":39,"version":"16.39","sources":[{"name":"AnimeSama","lang":"fr"}]}]
        """

        let entries = try ExtensionRepositories.jsonIndex(
            data: Data(json.utf8),
            baseURL: URL(string: "https://raw.githubusercontent.com/yuzono/anime-repo/repo/index.min.json")!
        )

        let entry = try #require(entries.first)
        #expect(entry.apkURL?.absoluteString == "https://raw.githubusercontent.com/yuzono/anime-repo/repo/apk/aniyomi-fr.animesama-v16.39.apk")
    }

    @Test func aMissingDownloadIsAnHTTP404FromTheHost() {
        let missing = ExtensionRuntime.RuntimeError.host(
            message: "Download failed (HTTP 404): https://example.com/a.apk",
            type: "ExtensionInstallException"
        )
        let other = ExtensionRuntime.RuntimeError.host(
            message: "Download failed (HTTP 503): https://example.com/a.apk",
            type: "ExtensionInstallException"
        )

        #expect(ExtensionRuntime.isMissingDownload(missing))
        #expect(!ExtensionRuntime.isMissingDownload(other))
        #expect(!ExtensionRuntime.isMissingDownload(RepositoryError.badResponse(404)))
    }

    @Test func anIndexOfAnotherShapeIsUnreadable() {
        #expect(throws: RepositoryError.self) {
            _ = try ExtensionRepositories.jsonIndex(
                data: Data("{\"extensions\":[]}".utf8),
                baseURL: URL(string: "https://example.com/index.json")!
            )
        }
    }

    @Test func readsTheProtobufCatalogue() throws {
        let host = text(1, "https://github.com/keiyoushi/extensions/releases/download/0/weeb.apk")
            + text(2, "https://cdn.example.com/weeb.png")
            + text(501, "https://github.com/keiyoushi/extensions/releases/download/0/weeb.jar")
        let entry = text(1, "Weeb Central")
            + text(2, "eu.kanade.tachiyomi.extension.en.weebcentral")
            + field(3, bytes: host)
            + text(4, "1.6")
            + number(5, 106028)
            + text(6, "1.6.28")
            + field(8, bytes: text(3, "en"))
        let catalogue = field(101, bytes: field(1, bytes: entry))

        let entries = try ExtensionRepositories.protobufIndex(
            data: Data(catalogue),
            baseURL: URL(string: "https://example.com/repo/")!
        )

        #expect(entries.count == 1)
        let weeb = try #require(entries.first)
        #expect(weeb.name == "Weeb Central")
        #expect(weeb.language == "en")
        #expect(weeb.version == "1.6.28")
        #expect(weeb.versionCode == 106028)
        #expect(weeb.sourceCount == 1)
        #expect(weeb.apkURL?.absoluteString == "https://github.com/keiyoushi/extensions/releases/download/0/weeb.apk")
        #expect(weeb.jarURL?.absoluteString == "https://github.com/keiyoushi/extensions/releases/download/0/weeb.jar")
        #expect(weeb.iconURL?.absoluteString == "https://cdn.example.com/weeb.png")
    }

    // MARK: - Building the protobuf fields

    private func varint(_ value: UInt64) -> [UInt8] {
        var remaining = value
        var bytes: [UInt8] = []
        repeat {
            var byte = UInt8(remaining & 0x7F)
            remaining >>= 7
            if remaining != 0 { byte |= 0x80 }
            bytes.append(byte)
        } while remaining != 0
        return bytes
    }

    private func field(_ number: Int, bytes: [UInt8]) -> [UInt8] {
        var out = varint(UInt64((number << 3) | 2))
        out += varint(UInt64(bytes.count))
        out += bytes
        return out
    }

    private func text(_ number: Int, _ value: String) -> [UInt8] {
        field(number, bytes: Array(value.utf8))
    }

    private func number(_ number: Int, _ value: UInt64) -> [UInt8] {
        var out = varint(UInt64(number) << 3)
        out += varint(value)
        return out
    }
}

/// The selectors extensions write against manga sites: a class name with a dot in
/// it is written with a backslash, or the selector would split it into two classes.
struct JsoupSelectorTests {
    @Test func classNamesWithEscapedDotsMatch() throws {
        let document = HtmlParser.parse(
            "<article><span class=\"top-1.5 right-1.5\">12</span></article>"
        )
        let article = try #require(CssSelector.first(document, "article"))

        #expect(CssSelector.first(article, "span.top-1\\.5.right-1\\.5") != nil)
        #expect(CssSelector.first(article, "span.top-1\\.5") != nil)
        #expect(CssSelector.first(article, "span.top-2\\.5") == nil)
        #expect(CssSelector.first(article, "span.right-1\\.5") != nil)
    }

    @Test func escapedClassNamesStillCombineWithOtherSelectors() throws {
        let document = HtmlParser.parse(
            "<div class=\"row\"><span class=\"top-1.5 right-1.5\">12</span></div>"
        )

        #expect(CssSelector.first(document, "div.row span.top-1\\.5") != nil)
        #expect(CssSelector.first(document, "div.row span.top-2\\.5") == nil)
    }
}

/// The interpreter's own program: arithmetic, strings, arrays and objects, run in
/// the Dalvik bytecode it decodes itself.
struct InterpreterTests {
    @Test func theSelfTestProgramPasses() {
        let checks = InterpreterSelfTest.run()
        #expect(!checks.isEmpty)
        let failed = checks.filter { !$0.passed }
        #expect(failed.isEmpty)
    }
}

/// The numbers Mihon's Statistics adds up: the time read, and the chapters read per title.
struct StatisticsTests {
    @Test func aDayKeyStandsForThatDay() throws {
        let date = try #require(ReadingTime.date(from: "2026-03-09"))
        #expect(ReadingTime.dayKey(date) == "2026-03-09")
        #expect(ReadingTime.date(from: "not-a-day") == nil)
    }

    @Test func aLengthOfTimeReadsAsMihonWritesIt() {
        #expect(ReadingTime.formatted(0) == "0 s")
        #expect(ReadingTime.formatted(59) == "59 s")
        #expect(ReadingTime.formatted(60) == "1 min")
        #expect(ReadingTime.formatted(3599) == "59 min")
        #expect(ReadingTime.formatted(3600) == "1 h")
        #expect(ReadingTime.formatted(3660) == "1 h 1 min")
        #expect(ReadingTime.formatted(7380) == "2 h 3 min")
    }

    @Test func aReadChapterNamesItsTitle() {
        #expect(StatisticsView.mangaID(of: "yomu:1|/chapter/one") == "yomu:1")
        #expect(StatisticsView.mangaID(of: "one") == nil)
        #expect(StatisticsView.mangaID(of: "|/chapter") == nil)
    }

    @Test func readChaptersCountPerTitle() {
        let read: Set<String> = [
            "a|/one", "a|/two", "b|/one", "no-title", "c|/one",
        ]
        let counts = StatisticsView.chaptersByTitle(read)

        #expect(counts["a"] == 2)
        #expect(counts["b"] == 1)
        #expect(counts["c"] == 1)
        #expect(counts.count == 3)
    }
}

/// The language filter on a repository's extension list: the device's own
/// language alongside extensions made for every language.
struct ExtensionLanguageTests {
    @Test func defaultLanguageIsTheFirstPreferredBaseCode() {
        #expect(ExtensionLanguage.defaultCode(preferred: ["en-US"]) == "en")
        #expect(ExtensionLanguage.defaultCode(preferred: ["zh-Hans-CN", "en-US"]) == "zh")
        #expect(ExtensionLanguage.defaultCode(preferred: ["pt_BR"]) == "pt")
        #expect(ExtensionLanguage.defaultCode(preferred: ["all", "ja-JP"]) == "ja")
        #expect(ExtensionLanguage.defaultCode(preferred: []) == "en")
    }

    @Test func tokensSplitAndNormalizeCodes() {
        #expect(ExtensionLanguage.tokens("en") == ["en"])
        #expect(ExtensionLanguage.tokens("EN, ja") == ["en", "ja"])
        #expect(ExtensionLanguage.tokens("pt-BR") == ["pt"])
        #expect(ExtensionLanguage.tokens("all") == ["all"])
        #expect(ExtensionLanguage.tokens("  ") == [])
    }

    @Test func multiLanguageMeansAllOrSeveralCodes() {
        #expect(ExtensionLanguage.isMultiLanguage("all"))
        #expect(ExtensionLanguage.isMultiLanguage("multi"))
        #expect(ExtensionLanguage.isMultiLanguage("en,ja"))
        #expect(!ExtensionLanguage.isMultiLanguage("en"))
        #expect(!ExtensionLanguage.isMultiLanguage(""))
    }

    @Test func filterKeepsPreferredAndMultiLanguageExtensions() {
        #expect(ExtensionLanguage.matches("all", code: "en"))
        #expect(ExtensionLanguage.matches("en,ja", code: "ja"))
        #expect(ExtensionLanguage.matches("en-US", code: "en"))
        #expect(ExtensionLanguage.matches("en", code: "en"))
        #expect(!ExtensionLanguage.matches("en", code: "ja"))
        #expect(!ExtensionLanguage.matches("fr", code: "en"))
        #expect(ExtensionLanguage.matches("", code: "ja"))
    }

    @Test func menuListsOnlySingleLanguages() {
        #expect(ExtensionLanguage.specificCodes("all") == [])
        #expect(ExtensionLanguage.specificCodes("en,ja") == [])
        #expect(ExtensionLanguage.specificCodes("pt-BR") == ["pt"])
        #expect(ExtensionLanguage.specificCodes("") == [])
    }
}

/// Repositories that keep their packages in Git LFS (Codeberg) serve the file from the media
/// path, while the raw path hands back a small pointer: package addresses must use media.
struct RepositoryContentURLTests {
    @Test func codebergRawAddressesBecomeMediaAddresses() {
        let raw = URL(string: "https://codeberg.org/hollow/aniyomi-extensions-fr/raw/branch/repo/apk/aniyomi-fr.animesama-v14.18.apk")!
        let content = ExtensionRepositories.contentURL(raw)
        #expect(content.absoluteString == "https://codeberg.org/hollow/aniyomi-extensions-fr/media/branch/repo/apk/aniyomi-fr.animesama-v14.18.apk")

        let github = URL(string: "https://raw.githubusercontent.com/keiyoushi/extensions/repo/apk/a.apk")!
        #expect(ExtensionRepositories.contentURL(github) == github)
    }
}
