//
//  ReaderView+Feed.swift
//  Yomu
//
//  The reader's paging geometry, the webtoon feed that carries on into the next
//  chapter, page preloading, progress and chapter loading.
//

import SwiftUI

extension ReaderView {
    var orderedPages: [PageRef] {
        mode == .pagedRTL ? Array(pages.reversed()) : pages
    }

    /// The pages as they are shown: two side by side in double-page mode, with
    /// a wide page kept on its own.
    var spreads: [ReaderSpread] {
        let ordered = orderedPages
        guard doublePage, mode.isPaged else {
            return ordered.map { ReaderSpread(id: $0.id, pages: [$0]) }
        }

        var result: [ReaderSpread] = []
        var index = 0
        while index < ordered.count {
            let first = ordered[index]
            guard index + 1 < ordered.count else {
                result.append(ReaderSpread(id: first.id, pages: [first]))
                break
            }
            let second = ordered[index + 1]
            if isWide(first) || isWide(second) {
                result.append(ReaderSpread(id: first.id, pages: [first]))
                index += 1
            } else {
                result.append(ReaderSpread(id: first.id, pages: [first, second]))
                index += 2
            }
        }
        return result
    }

    func isWide(_ page: PageRef) -> Bool {
        guard let ratio = aspect[page.id] else { return false }
        return ratio > 1.05
    }

    /// What VoiceOver reads for a spread: its pages and where they sit in the chapter.
    func pageLabel(for spread: ReaderSpread) -> String {
        let numbers = spread.pages.map { String($0.index + 1) }.joined(separator: " and ")
        let noun = spread.pages.count == 1 ? "Page" : "Pages"
        return "\(noun) \(numbers) of \(pages.count)"
    }

    var currentSpreadIndex: Int {
        guard let currentPageID,
              let index = spreads.firstIndex(where: { $0.pages.contains { $0.id == currentPageID } })
        else { return 0 }
        return index
    }

    var currentSpread: ReaderSpread? {
        guard !spreads.isEmpty else { return nil }
        return spreads.indices.contains(currentSpreadIndex) ? spreads[currentSpreadIndex] : spreads.first
    }

    var currentIndex: Int {
        guard let currentPageID,
              let index = pages.firstIndex(where: { $0.id == currentPageID })
        else { return 0 }
        return index
    }

    func setChapters(_ list: [Chapter]) {
        chapters = list
        orderedChapters = ChapterOrdering.sorted(list, newestFirst: false)
    }

    /// The chapter after the one given, in reading order. A source that numbers every chapter
    /// the same (-1) has no order by number: those fall back to when they came out.
    func nextChapter(after current: Chapter) -> Chapter? {
        let ordered = orderedChapters.isEmpty ? chapters : orderedChapters
        guard let index = ordered.firstIndex(where: { $0.id == current.id }),
              ordered.indices.contains(index + 1)
        else { return nil }
        return ordered[index + 1]
    }

    /// The chapter after the one being read.
    var nextChapter: Chapter? { nextChapter(after: chapter) }

    // MARK: - Webtoon: on into the next chapter

    /// What the webtoon scroll shows: the chapter being read first, then any next chapter's
    /// pages added below it.
    var webtoonSections: [WebtoonSection] {
        if !webtoonFeed.isEmpty { return webtoonFeed }
        guard !pages.isEmpty else { return [] }
        return [WebtoonSection(chapter: chapter, pages: pages)]
    }

    /// Starts the webtoon scroll over for the chapter open now: its pages alone, with the
    /// next chapter to be added below when the switch allows it.
    func resetWebtoonFeed() {
        webtoonFeedGeneration += 1
        loadingNextChapterID = nil
        failedNextChapterID = nil
        if mode.isWebtoonLike, !pages.isEmpty {
            webtoonFeed = [WebtoonSection(chapter: chapter, pages: pages)]
        } else {
            webtoonFeed = []
        }
    }

    /// Names the chapter whose pages follow the last page of the one before.
    func webtoonDivider(for next: Chapter) -> some View {
        HStack(spacing: Space.snug) {
            Rectangle()
                .fill(ink.opacity(0.22))
                .frame(height: 1)

            VStack(spacing: 2) {
                Text("Chapter \(next.numberText)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(ink)
                if !next.name.isEmpty, next.name != "Chapter \(next.numberText)" {
                    Text(next.name)
                        .font(.caption)
                        .foregroundStyle(ink.opacity(0.7))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .multilineTextAlignment(.center)

            Rectangle()
                .fill(ink.opacity(0.22))
                .frame(height: 1)
        }
        .padding(.horizontal, Space.edge)
        .padding(.vertical, Space.snug)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(next.name.isEmpty ? "Chapter \(next.numberText)" : "Chapter \(next.numberText), \(next.name)")
    }

    func webtoonPageAppeared(_ page: PageRef, in section: WebtoonSection) {
        if section.chapter.id == chapter.id {
            guard let index = pages.firstIndex(where: { $0.id == page.id }) else { return }
            preloadUpcoming(after: index)
            if index >= max(pages.count - 3, 0) {
                loadNextWebtoonSectionIfNeeded()
            }
            return
        }
        // The end of the last chapter in the feed comes into view: get the chapter after
        // it ready too, even before the scroll settles into the one being read.
        guard webtoonFeed.last?.chapter.id == section.chapter.id,
              let index = section.pages.firstIndex(where: { $0.id == page.id }),
              index >= max(section.pages.count - 3, 0)
        else { return }
        loadNextWebtoonSectionIfNeeded(after: section.chapter)
    }

    /// The pages on screen changed: preload ahead in the chapter being read, get the next
    /// chapter's pages ready near its end, and mark a chapter read once the scroll has
    /// passed its last page into the next one.
    func webtoonVisiblePagesChanged(_ ids: [String]) {
        guard mode.isWebtoonLike, !ids.isEmpty else { return }

        if let furthest = pages.lastIndex(where: { ids.contains($0.id) }) {
            preloadUpcoming(after: furthest)
            if furthest >= max(pages.count - 3, 0) {
                loadNextWebtoonSectionIfNeeded()
            }
        }
        if let lastSection = webtoonFeed.last,
           let visible = lastSection.pages.lastIndex(where: { ids.contains($0.id) }),
           visible >= max(lastSection.pages.count - 3, 0) {
            loadNextWebtoonSectionIfNeeded(after: lastSection.chapter)
        }

        guard webtoonNextChapter, !webtoonFeed.isEmpty, !pages.isEmpty, let last = pages.last,
              !ids.contains(last.id),
              let activeIndex = webtoonFeed.firstIndex(where: { $0.chapter.id == chapter.id })
        else { return }

        let later = webtoonFeed.indices.filter { index in
            index > activeIndex && webtoonFeed[index].pages.contains { ids.contains($0.id) }
        }
        guard let passed = later.max() else { return }

        if !store.isRead(chapter) {
            markRead(chapter)
        }
        for section in webtoonFeed[(activeIndex + 1)..<passed] where !store.isRead(section.chapter) {
            markRead(section.chapter)
        }
    }

    /// Adds the next chapter's pages below the one being read, once the scroll is close to
    /// its end, when the menu's switch is on and a next chapter exists.
    func loadNextWebtoonSectionIfNeeded(after target: Chapter? = nil) {
        guard mode.isWebtoonLike, webtoonNextChapter, !pages.isEmpty else { return }
        let from = target ?? chapter
        guard let next = nextChapter(after: from) else { return }
        guard !webtoonFeed.contains(where: { $0.chapter.id == next.id }) else { return }
        guard loadingNextChapterID != next.id, failedNextChapterID != next.id else { return }
        if let last = webtoonFeed.last, last.chapter.id != from.id { return }

        let generation = webtoonFeedGeneration
        let manga = self.manga
        loadingNextChapterID = next.id
        Task { @MainActor in
            let loaded: [PageRef]
            if let downloaded = store.downloads.pages(for: next) {
                loaded = downloaded
            } else if let cached = store.cachedPages(for: next) {
                loaded = cached
            } else if let source = store.source(id: manga.sourceID),
                      let list = try? await source.pages(for: next, in: manga), !list.isEmpty {
                store.storePages(list, for: next)
                loaded = list
            } else {
                loaded = []
            }

            if loadingNextChapterID == next.id { loadingNextChapterID = nil }
            guard generation == webtoonFeedGeneration,
                  mode.isWebtoonLike, webtoonNextChapter,
                  webtoonFeed.last?.chapter.id == from.id,
                  nextChapter(after: from)?.id == next.id,
                  !webtoonFeed.contains(where: { $0.chapter.id == next.id })
            else { return }
            guard !loaded.isEmpty else {
                failedNextChapterID = next.id
                return
            }

            if webtoonFeed.isEmpty {
                webtoonFeed = [WebtoonSection(chapter: chapter, pages: pages)]
            }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                webtoonFeed.append(WebtoonSection(chapter: next, pages: loaded))
            }
        }
    }

    func requestNextWebtoonIfNearEnd() {
        guard mode.isWebtoonLike, webtoonNextChapter, !pages.isEmpty else { return }
        if currentIndex >= max(pages.count - 3, 0) {
            loadNextWebtoonSectionIfNeeded()
        }
    }

    /// When the scroll has moved into the next chapter's pages, that chapter becomes the one
    /// being read and the chapter left behind is marked read. The feed itself is left as it
    /// is, so the pages on screen do not move.
    func advanceWebtoonChapterIfNeeded() {
        guard mode.isWebtoonLike, !webtoonFeed.isEmpty, let id = currentPageID else { return }
        guard let index = webtoonFeed.firstIndex(where: { section in
            section.pages.contains { $0.id == id }
        }) else { return }
        let section = webtoonFeed[index]
        guard section.chapter.id != chapter.id else { return }

        for earlier in webtoonFeed[..<index] where !store.isRead(earlier.chapter) {
            markRead(earlier.chapter)
        }
        if index > 0, !store.isRead(chapter) {
            markRead(chapter)
        }
        chapter = section.chapter
        pages = section.pages
    }

    /// Pages kept in hand ahead of the one on screen in webtoon mode: enough to keep
    /// scrolling at a steady pace while the next ones come in. Paged mode counts
    /// spreads instead (three, or six pages in double page).
    var pagesAhead: Int {
        min(max(store.settings.aidoku.pagesToPreload, 1), 10)
    }
    var spreadsAhead: Int {
        max(1, pagesAhead / 2)
    }

    /// Loads the pages the reader will show next — the pages or spreads after the one
    /// on screen — so scrolling or turning to them finds them already in hand. The
    /// pages asked for before are dropped from the queue; any still downloading carry on.
    func preloadUpcoming(after spreadIndex: Int? = nil) {
        let upcoming: [PageRef]
        if mode.isWebtoonLike {
            // A webtoon shows one page per spread: the page index is the spread index, and the
            // spreads list does not need building for every scroll step.
            let start = (spreadIndex ?? currentIndex) + 1
            guard start < pages.count else { return }
            let end = min(start + pagesAhead, pages.count)
            upcoming = Array(pages[start..<end])
        } else {
            let ordered = spreads
            let start = (spreadIndex ?? currentSpreadIndex) + 1
            guard start < ordered.count else { return }
            let end = min(start + spreadsAhead, ordered.count)
            upcoming = ordered[start..<end].flatMap(\.pages)
        }

        // Values, not self: the loop and the task below must not carry the whole view into a
        // closure (the Swift 6 optimizer's closure lifetime pass crashes on it).
        let manga = self.manga
        let chapter = self.chapter
        let images = ImageStore.shared
        var pending: [PageRef] = []
        for page in upcoming {
            if images.cachedPageImage(for: page, manga: manga, chapter: chapter) == nil {
                pending.append(page)
            }
        }
        guard !pending.isEmpty else { return }

        preload?.cancel()
        preload = Task(priority: .utility) {
            await images.prefetch(pages: pending, manga: manga, chapter: chapter)
        }
    }

    /// Adds the time the chapter has been on screen for to the reading statistics, as the reader
    /// leaves or the app goes behind another one. Time spent in another app does not count.
    func recordReadingTime() {
        let now = Date()
        if !incognito {
            store.readingTime.record(now.timeIntervalSince(readingSince))
        }
        readingSince = now
    }

    func saveProgress() {
        guard !incognito, !pages.isEmpty else { return }
        store.updateProgress(
            manga: manga,
            chapter: chapter,
            page: currentIndex,
            total: pages.count
        )
    }

    func rememberMode() {
        if !autoWebtoonOverride {
            store.settings.readingMode = automaticMode ? .automatic : mode
        }
        store.settings.doublePage = doublePage
        store.settings.webtoonNextChapter = webtoonNextChapter
        store.settings.readerTapLayout = tapLayout
        store.save()
    }

    func close() {
        stopAutoScroll()
        saveProgress()
        rememberMode()
        store.flush()
        dismiss()
    }

    /// Moves on to another chapter without leaving the reader. A chapter that was read to its
    /// last page is marked read; one left early, or stepped away from through the chapter list,
    /// keeps whatever marks it had.
    func open(_ next: Chapter, finished: Bool = true) {
        stopAutoScroll()
        if finished {
            markRead(chapter)
            store.flush()
        }

        pages = []
        currentPageID = nil
        aspect = [:]
        loadGeneration += 1
        aspectsTask?.cancel()
        aspectsTask = nil
        chapterRefreshTask?.cancel()
        chapterRefreshTask = nil
        errorMessage = nil
        showChrome = true
        isLoading = true
        // A page left zoomed must not leave the next chapter's paging disabled.
        isZoomed = false
        resetWebtoonFeed()
        chapter = next
    }

    // MARK: - Loading

    /// Asks the source for the chapter's pages again, after a failure said what went wrong.
    func retry() async {
        errorMessage = nil
        isLoading = true
        await load()
    }

    func load() async {
        guard pages.isEmpty else { return }
        loadGeneration += 1
        let generation = loadGeneration

        // The mode is the reader's own from the chapter on: a change made while reading should
        // not be undone by turning to the next chapter.
        if !didLoadOnce {
            let stored = store.settings.readingMode
            automaticMode = stored == .automatic
            autoWebtoonOverride = false
            if store.settings.autoWebtoonMode, manga.isWebtoonTagged {
                mode = .webtoon
                automaticMode = false
                autoWebtoonOverride = true
            } else {
                mode = ReadingMode.resolved(stored, language: store.source(id: manga.sourceID)?.language)
            }
            doublePage = store.settings.doublePage || store.settings.aidoku.pagedPageLayout == .double
            webtoonNextChapter = store.settings.webtoonNextChapter && store.settings.aidoku.verticalInfiniteScroll
            tapLayout = store.settings.readerTapLayout
            didLoadOnce = true
        }

        // A downloaded chapter is read from the container, with no network.
        if let downloaded = store.downloads.pages(for: chapter) {
            pages = downloaded
        } else if let cached = store.cachedPages(for: chapter) {
            pages = cached
        } else if let source = store.source(id: manga.sourceID) {
            do {
                let list = try await source.pages(for: chapter, in: manga)
                // Another chapter was opened while this one's pages were on their way.
                guard generation == loadGeneration, pages.isEmpty else { return }
                pages = list
                store.storePages(list, for: chapter)
            } catch {
                guard generation == loadGeneration else { return }
                errorMessage = UserFacingError.message(
                    for: error,
                    fallback: "Couldn't load this chapter. Check your connection and try again."
                )
            }
        } else {
            errorMessage = DownloadError.noSource.localizedDescription
        }

        guard generation == loadGeneration else { return }

        // A source that answers with nothing leaves the reader on a blank page: say so, with a
        // way to ask again, rather than showing nothing at all.
        if pages.isEmpty, errorMessage == nil {
            errorMessage = "This chapter has no pages to show."
        }

        if let saved = store.readingProgress(for: manga),
           saved.chapterURL == chapter.url,
           pages.indices.contains(saved.pageIndex) {
            currentPageID = pages[saved.pageIndex].id
        } else {
            currentPageID = pages.first?.id
        }

        resetWebtoonFeed()
        isLoading = false
        preloadUpcoming()
        ensureAspects()

        if !pages.isEmpty, !incognito {
            store.recordHistory(manga: manga, chapter: chapter, page: currentIndex, total: pages.count)
        }

        // The chapter list is only needed at the last page, so it loads alongside the pages
        // instead of holding them up.
        await loadChapters()
        requestNextWebtoonIfNearEnd()
    }

    /// The title's chapters, so the last page can offer the way on.
    func loadChapters() async {
        guard chapters.isEmpty else { return }

        // What was kept from before shows the way on at once; the source is asked after.
        var cachedAt: Date?
        if let cached = await store.chaptersCache.entry(for: manga.id), !cached.chapters.isEmpty {
            setChapters(cached.chapters)
            cachedAt = cached.updated
        }

        // Offline, the downloaded chapters are the ones that can be opened anyway.
        if chapters.isEmpty {
            let downloaded = store.downloads.entries(for: manga.id)
            if !downloaded.isEmpty {
                setChapters(downloaded.map { entry in
                    Chapter(
                        mangaID: manga.id,
                        url: entry.chapterURL,
                        name: entry.chapterName,
                        number: entry.chapterNumber,
                        dateUpload: entry.dateUpload
                    )
                })
            }
        }

        guard let source = store.source(id: manga.sourceID) else {
            if !chapters.isEmpty { store.recordChapterList(chapters, for: manga) }
            return
        }

        // A list the title page read a moment ago is already current: opening a chapter does not
        // ask the extension for the same list again while its pages are loading.
        if !chapters.isEmpty {
            store.recordChapterList(chapters, for: manga)
            requestNextWebtoonIfNearEnd()
            let fresh = cachedAt.map { Date().timeIntervalSince($0) < 300 } ?? false
            if !fresh {
                chapterRefreshTask?.cancel()
                chapterRefreshTask = Task {
                    if let list = try? await source.chapters(for: manga), !list.isEmpty {
                        setChapters(list)
                        store.chaptersCache.update(mangaID: manga.id, chapters: list)
                        store.recordChapterList(list, for: manga)
                        requestNextWebtoonIfNearEnd()
                    }
                }
            }
            return
        }

        if let list = try? await source.chapters(for: manga), !list.isEmpty {
            setChapters(list)
            store.chaptersCache.update(mangaID: manga.id, chapters: list)
        }
        if !chapters.isEmpty { store.recordChapterList(chapters, for: manga) }
        requestNextWebtoonIfNearEnd()
    }

    /// How many pages ahead of the reader their widths are worked out: enough for the spreads
    /// about to come on screen, not the whole chapter, so opening a chapter does not start
    /// downloading every one of its pages at once.
    static let aspectsAhead = 8
    static let aspectChunk = ExtensionRuntime.workerCount

    /// Works out how wide each upcoming page is, so a wide page can stand on its own. Only the
    /// window ahead of the current page is asked for; the pages behind already carry their width.
    func ensureAspects() {
        guard doublePage, mode.isPaged, !pages.isEmpty else { return }
        let start = currentIndex
        guard start < pages.count else { return }
        let window = pages[start..<min(start + Self.aspectsAhead, pages.count)]
        let known = aspect
        var pending: [PageRef] = []
        for page in window where known[page.id] == nil {
            pending.append(page)
        }
        guard !pending.isEmpty else { return }

        aspectsTask?.cancel()
        let manga = self.manga
        let chapter = self.chapter
        aspectsTask = Task(priority: .utility) {
            var index = 0
            while index < pending.count {
                if Task.isCancelled { return }
                let end = min(index + Self.aspectChunk, pending.count)
                let chunk = Array(pending[index..<end])
                index = end

                let ratios = await withTaskGroup(of: (String, CGFloat).self) { group -> [(String, CGFloat)] in
                    for page in chunk {
                        group.addTask {
                            let image = await ImageStore.shared.pageImage(for: page, manga: manga, chapter: chapter)
                            let size = image.size
                            return (page.id, size.height > 0 ? size.width / size.height : 1)
                        }
                    }
                    var ratios: [(String, CGFloat)] = []
                    for await ratio in group { ratios.append(ratio) }
                    return ratios
                }
                guard !Task.isCancelled else { return }
                // One change to `aspect` per group: each lays every spread out again.
                for (id, ratio) in ratios where aspect[id] == nil {
                    aspect[id] = ratio
                }
            }
        }
    }
}
