//
//  ReaderView.swift
//  Yomu
//

import SwiftUI
import UIKit

/// One screenful of a chapter: a page on its own, or two side by side.
private struct ReaderSpread: Identifiable {
    let id: String
    let pages: [PageRef]
}

/// One chapter in the webtoon scroll: the chapter and its pages, so the chapter after it
/// can sit below its last page under a divider naming it.
private struct WebtoonSection: Identifiable {
    var chapter: Chapter
    var pages: [PageRef]

    var id: String { chapter.id }
}

struct ReaderView: View {
    let manga: Manga

    /// The chapter being read: it changes when the reader moves on to the next one.
    @State private var chapter: Chapter

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    @State private var pages: [PageRef] = []
    @State private var currentPageID: String?
    @State private var mode: ReadingMode = .pagedLTR
    @State private var automaticMode = false
    /// Webtoon mode was turned on for this title by Auto Webtoon Mode, not chosen as a default.
    @State private var autoWebtoonOverride = false
    @State private var doublePage = false
    /// In webtoon mode, carry on into the next chapter's pages below this one.
    @State private var webtoonNextChapter = true
    /// Where taps in the paged reader go: edges for pages, reversed, or edges only.
    @State private var tapLayout: ReaderTapLayout = .edgesAndCenter
    /// The chapters shown in the webtoon scroll: the one being read first, then any next
    /// chapter's pages added below it.
    @State private var webtoonFeed: [WebtoonSection] = []
    /// Bumped whenever the feed starts over, so a next chapter still loading does not land
    /// in a newer chapter's feed.
    @State private var webtoonFeedGeneration = 0
    @State private var loadingNextChapterID: String?
    @State private var failedNextChapterID: String?
    @State private var showChrome = true
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var preload: Task<Void, Never>?
    /// Works out the page widths just ahead of the reader, a window at a time.
    @State private var aspectsTask: Task<Void, Never>?
    /// In webtoon mode, pages advance on their own while this is on.
    @State private var autoScroll = false
    @State private var autoScrollTask: Task<Void, Never>?
    /// The page being looked up in the imported dictionaries.
    @State private var lookupPage: PageRef?

    /// The title's chapters, for the way on from the last page. Empty when it could not be read.
    @State private var chapters: [Chapter] = []
    /// The same chapters in reading order, sorted once when the list arrives instead of on
    /// every next-chapter check.
    @State private var orderedChapters: [Chapter] = []
    @State private var didLoadOnce = false

    /// Width over height of a page's image, once it has loaded.
    @State private var aspect: [String: CGFloat] = [:]
    @State private var autoBackgroundIsLight = false
    @State private var isZoomed = false
    @State private var viewSize: CGSize = .zero
    /// The title's chapter list, opened to move to another chapter without leaving the page.
    @State private var showsChapters = false
    /// Whether the brightness slider is open beneath the reader's top bar.
    @State private var showsBrightness = false

    /// When the chapter came on screen. The time until it leaves, or the app goes behind another,
    /// is added to the reading statistics.
    @State private var readingSince = Date()

    init(manga: Manga, chapter: Chapter) {
        self.manga = manga
        _chapter = State(initialValue: chapter)
    }


    private var orderedPages: [PageRef] {
        mode == .pagedRTL ? Array(pages.reversed()) : pages
    }

    /// The pages as they are shown: two side by side in double-page mode, with
    /// a wide page kept on its own.
    private var spreads: [ReaderSpread] {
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

    private func isWide(_ page: PageRef) -> Bool {
        guard let ratio = aspect[page.id] else { return false }
        return ratio > 1.05
    }

    private var currentSpreadIndex: Int {
        guard let currentPageID,
              let index = spreads.firstIndex(where: { $0.pages.contains { $0.id == currentPageID } })
        else { return 0 }
        return index
    }

    private var currentSpread: ReaderSpread? {
        guard !spreads.isEmpty else { return nil }
        return spreads.indices.contains(currentSpreadIndex) ? spreads[currentSpreadIndex] : spreads.first
    }

    private var currentIndex: Int {
        guard let currentPageID,
              let index = pages.firstIndex(where: { $0.id == currentPageID })
        else { return 0 }
        return index
    }

    private func setChapters(_ list: [Chapter]) {
        chapters = list
        orderedChapters = list.sorted { left, right in
            guard abs(left.number - right.number) > 0.0001 else {
                return left.dateUpload < right.dateUpload
            }
            return left.number < right.number
        }
    }

    /// The chapter after the one given, in reading order. A source that numbers every chapter
    /// the same (-1) has no order by number: those fall back to when they came out.
    private func nextChapter(after current: Chapter) -> Chapter? {
        let ordered = orderedChapters.isEmpty ? chapters : orderedChapters
        guard let index = ordered.firstIndex(where: { $0.id == current.id }),
              ordered.indices.contains(index + 1)
        else { return nil }
        return ordered[index + 1]
    }

    /// The chapter after the one being read.
    private var nextChapter: Chapter? { nextChapter(after: chapter) }

    /// The colour behind the page, as the reader settings ask for it.
    private var readerBackground: Color {
        switch store.settings.readerBackground {
        case .system: return colorScheme == .dark ? .black : .white
        case .black: return .black
        case .dim: return Color(white: 0.16)
        case .white: return .white
        case .auto: return autoBackgroundIsLight ? .white : .black
        }
    }

    /// What sits on the page rather than on a bar: it has to contrast with the background.
    private var ink: Color {
        let lightBackground = store.settings.readerBackground == .white
            || (store.settings.readerBackground == .system && colorScheme == .light)
            || (store.settings.readerBackground == .auto && autoBackgroundIsLight)
        return lightBackground ? .black : .white
    }

    private var autoBackgroundKey: String {
        "\(currentPageID ?? "")|\(store.settings.readerBackground.rawValue)"
    }

    /// The last spread of the chapter is on screen.
    private var isAtEnd: Bool {
        guard !pages.isEmpty else { return false }
        return currentSpreadIndex == spreads.count - 1
    }

    var body: some View {
        ZStack {
            readerBackground.ignoresSafeArea()

            content
                .ignoresSafeArea()

            if store.settings.readerBrightness > 0 {
                Color.black
                    .opacity(min(max(store.settings.readerBrightness, 0), 1) * 0.85)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            if isLoading {
                ProgressView()
                    .controlSize(.large)
                    .frame(width: 64, height: 64)
                    .glassEffect(.regular, in: .circle)
            }

            if let errorMessage {
                VStack(spacing: 14) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)

                    Text("Could not load the chapter")
                        .font(.headline)
                        .multilineTextAlignment(.center)

                    Text(errorMessage)
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)

                    HStack(spacing: Space.snug) {
                        Button("Try again") {
                            Task { await retry() }
                        }
                        .buttonStyle(.glass)

                        Button("Close") { close() }
                            .buttonStyle(.glassProminent)
                    }
                }
                .padding(24)
                .frame(maxWidth: 340)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                .padding(Space.edge)
            }

            if showChrome && !isLoading {
                chrome
            }

            if showChrome && !isLoading && !pages.isEmpty && store.settings.aidoku.dictionaryEnabled {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            openLookup()
                        } label: {
                            Image(systemName: "text.viewfinder")
                                .font(.title3.weight(.medium))
                                .foregroundStyle(.primary)
                                .frame(width: 44, height: 44)
                                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityLabel("Look up text on this page")
                        .padding(.trailing, 16)
                        .padding(.bottom, 92)
                    }
                }
                .transition(.opacity)
            }

            if incognito && !(showChrome && !isLoading) {
                VStack {
                    HStack {
                        Spacer(minLength: 0)
                        Label("Incognito", systemImage: "theatermasks.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .glassEffect(.regular, in: .capsule)
                            .padding(.top, Space.tight)
                            .padding(.trailing, Space.edge)
                            .accessibilityLabel("Incognito reading")
                    }
                    Spacer(minLength: 0)
                }
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .statusBarHidden(!showChrome)
        .background(
            GeometryReader { geometry in
                Color.clear
                    .onAppear { viewSize = geometry.size }
                    .onChange(of: geometry.size) { _, size in
                        viewSize = size
                    }
            }
        )
        .task(id: chapter.id) {
            // The chapter being left is added to the reading statistics before the next one loads.
            recordReadingTime()
            await load()
        }
        .task(id: autoBackgroundKey) {
            guard store.settings.readerBackground == .auto else { return }
            let list = mode.isWebtoonLike ? webtoonSections.flatMap(\.pages) : pages
            guard let page = list.first(where: { $0.id == currentPageID }) ?? list.first else { return }
            let image = await ImageStore.shared.pageImage(for: page, manga: manga, chapter: chapter)
            guard !Task.isCancelled else { return }
            autoBackgroundIsLight = ImageStore.isLight(image)
        }
        .onAppear {
            // Reading should not let the screen go dark mid-page.
            UIApplication.shared.isIdleTimerDisabled = store.settings.keepScreenOn
            readingSince = Date()
            switch store.settings.aidoku.readerOrientation {
            case .portrait: TachidokuAppDelegate.orientationLock = .portrait
            case .landscape: TachidokuAppDelegate.orientationLock = .landscape
            case .device: TachidokuAppDelegate.orientationLock = .all
            }
        }
        .onChange(of: currentPageID) { _, _ in
            handlePageChange()
        }
        .onChange(of: mode) { _, newMode in
            if !newMode.isWebtoonLike { stopAutoScroll() }
            normalizePosition()
            if newMode.isWebtoonLike { aspectsTask?.cancel() }
            resetWebtoonFeed()
            preloadUpcoming()
            ensureAspects()
            saveProgress()
            if newMode.isWebtoonLike {
                requestNextWebtoonIfNearEnd()
            }
        }
        .onChange(of: webtoonNextChapter) { _, isOn in
            if isOn {
                requestNextWebtoonIfNearEnd()
            } else {
                resetWebtoonFeed()
            }
        }
        .onChange(of: tapLayout) { _, _ in
            // Choosing a tap layout makes it the reader's default straight away.
            rememberMode()
        }
        .onChange(of: doublePage) { _, isOn in
            normalizePosition()
            preloadUpcoming()
            if isOn {
                ensureAspects()
            } else {
                aspectsTask?.cancel()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active {
                recordReadingTime()
                saveProgress()
                store.flush()
            } else {
                readingSince = Date()
            }
        }
        .onDisappear {
            recordReadingTime()
            UIApplication.shared.isIdleTimerDisabled = false
            TachidokuAppDelegate.orientationLock = .all
            preload?.cancel()
            aspectsTask?.cancel()
            autoScrollTask?.cancel()
            saveProgress()
            rememberMode()
            store.flush()
        }
        .sheet(isPresented: $showsChapters) {
            ReaderChaptersSheet(manga: manga, chapters: chapters, current: chapter) { next in
                showsChapters = false
                // Picking the chapter already open only closes the list.
                guard next.id != chapter.id else { return }
                open(next, finished: false)
            }
        }
        .sheet(item: $lookupPage) { page in
            PageLookupSheet(page: page, manga: manga, chapter: chapter, dictionary: store.dictionary)
        }
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch mode {
        case .webtoon, .continuous:
            ScrollView(.vertical) {
                // Pages meet with no gap in webtoon mode, the way a strip reads; continuous
                // keeps the same scroll with a gap between the pages. Only the chapter divider
                // and the end card bring their own space.
                LazyVStack(spacing: mode == .continuous ? 15 : 0) {
                    ForEach(Array(webtoonSections.enumerated()), id: \.element.id) { position, section in
                        if position > 0 {
                            webtoonDivider(for: section.chapter)
                        }
                        ForEach(section.pages) { page in
                            WebtoonPageView(
                                manga: manga,
                                chapter: section.chapter,
                                page: page,
                                ink: ink
                            ) {
                                toggleChrome()
                            }
                            .id(page.id)
                            // Scrolling brings a page near: the ones after it start loading now.
                            .onAppear {
                                webtoonPageAppeared(page, in: section)
                            }
                        }
                    }

                    chapterEnd
                        .padding(.vertical, Space.section)
                }
                .scrollTargetLayout()
            }
            .scrollPosition(id: $currentPageID, anchor: .top)
            .scrollIndicators(.hidden)
            // The pages on screen say where the scroll is, even before it settles, so
            // what comes next is asked for while the finger is still moving.
            .onScrollTargetVisibilityChange(idType: String.self, threshold: 0.05) { ids in
                Task { @MainActor in
                    webtoonVisiblePagesChanged(ids)
                }
            }

        case .vertical:
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(spacing: 0) {
                        ForEach(spreads) { spread in
                            PagedSpreadView(
                                manga: manga,
                                chapter: chapter,
                                pages: spread.pages,
                                reversed: false,
                                background: readerBackground,
                                ink: ink,
                                onTap: { fraction in handleTap(fraction) },
                                onZoom: { zoomed in isZoomed = zoomed },
                                onAspect: { id, ratio in
                                    // The widths ahead are already known: only a new page writes.
                                    if aspect[id] == nil { aspect[id] = ratio }
                                }
                            )
                            .containerRelativeFrame([.horizontal, .vertical])
                            .id(spread.id)
                            // The next spread coming into view keeps the pages after it loading.
                            .onAppear {
                                if let index = spreads.firstIndex(where: { $0.id == spread.id }) {
                                    preloadUpcoming(after: index)
                                }
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: spreadBinding)
                .scrollIndicators(.hidden)
                .scrollDisabled(isZoomed)
                .onChange(of: viewSize) { _, _ in
                    // After a rotation, back to the page being read.
                    if let spread = currentSpread {
                        proxy.scrollTo(spread.id, anchor: .center)
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if isAtEnd && !isLoading {
                    chapterEnd
                        .padding(.bottom, showChrome ? 124 : Space.section)
                        .transition(.opacity)
                }
            }

        case .pagedLTR, .pagedRTL, .automatic:
            ScrollViewReader { proxy in
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 0) {
                        ForEach(spreads) { spread in
                            PagedSpreadView(
                                manga: manga,
                                chapter: chapter,
                                pages: spread.pages,
                                reversed: mode == .pagedRTL,
                                background: readerBackground,
                                ink: ink,
                                onTap: { fraction in handleTap(fraction) },
                                onZoom: { zoomed in isZoomed = zoomed },
                                onAspect: { id, ratio in
                                    // The widths ahead are already known: only a new page writes.
                                    if aspect[id] == nil { aspect[id] = ratio }
                                }
                            )
                            .containerRelativeFrame([.horizontal, .vertical])
                            .id(spread.id)
                            // The next spread coming into view keeps the pages after it loading.
                            .onAppear {
                                if let index = spreads.firstIndex(where: { $0.id == spread.id }) {
                                    preloadUpcoming(after: index)
                                }
                            }
                        }
                    }
                    .scrollTargetLayout()
                }
                .scrollTargetBehavior(.paging)
                .scrollPosition(id: spreadBinding)
                .scrollIndicators(.hidden)
                .scrollDisabled(isZoomed)
                .onChange(of: viewSize) { _, _ in
                    // After a rotation, back to the page being read.
                    if let spread = currentSpread {
                        proxy.scrollTo(spread.id, anchor: .center)
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if isAtEnd && !isLoading {
                    chapterEnd
                        .padding(.bottom, showChrome ? 124 : Space.section)
                        .transition(.opacity)
                }
            }
        }
    }

    /// The way on from the last page: the next chapter, or word that this was the last one.
    /// Floating glass pills over the page, the prominent one the way on.
    @ViewBuilder
    private var chapterEnd: some View {
        let next = nextChapter
        GlassEffectContainer(spacing: 10) {
            VStack(spacing: 10) {
                Text(statusText(next: next))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .glassEffect(.regular, in: .capsule)

                if let next {
                    Button {
                        open(next)
                    } label: {
                        Label("Read chapter \(next.numberText)", systemImage: "arrow.right")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                }

                if !chapters.isEmpty {
                    Button("All chapters") {
                        showsChapters = true
                    }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.glass)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, Space.edge)
    }

    private func statusText(next: Chapter?) -> String {
        if next != nil {
            return "Chapter \(chapter.numberText) is done"
        }
        return chapters.isEmpty ? "End of chapter" : "This was the last chapter"
    }

    // MARK: - Chrome

    /// The reader's controls float in Liquid Glass over the page: a pill with the title
    /// between the close, chapter list and options buttons at the top, and the page slider
    /// in a capsule at the bottom.
    private var chrome: some View {
        VStack(spacing: 0) {
            topBar
            if showsBrightness {
                brightnessControl
                    .padding(.top, Space.snug)
                    .transition(.opacity)
            }
            Spacer(minLength: 0)
            bottomBar
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .transition(.opacity)
    }

    private var topBar: some View {
        ZStack {
            Text(chapter.name.isEmpty ? "Chapter \(chapter.numberText)" : chapter.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .lineLimit(1)
                .padding(.horizontal, 104)

            HStack(spacing: 10) {
                glassIconButton("xmark", label: "Close the reader") {
                    close()
                }

                glassIconButton("list.bullet", label: "Chapters") {
                    showsChapters = true
                }

                Spacer(minLength: 0)

                HStack(spacing: 0) {
                    Menu {
                        Picker("Reading mode", selection: modeSelection) {
                            ForEach(ReadingMode.allCases) { option in
                                Label(option.title, systemImage: option.symbol).tag(option)
                            }
                        }
                        Picker("Tap zones", selection: $tapLayout) {
                            ForEach(ReaderTapLayout.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        Divider()
                        Toggle(isOn: incognitoBinding) {
                            Label("Incognito", systemImage: "theatermasks")
                        }
                        if mode.isPaged {
                            Toggle("Double page", isOn: $doublePage)
                        }
                        if mode.isWebtoonLike {
                            Toggle("Continue to next chapter", isOn: $webtoonNextChapter)
                        }
                        Divider()
                        downloadAction
                        Divider()
                        Button("Use as default", systemImage: "pin") {
                            autoWebtoonOverride = false
                            rememberMode()
                        }
                    } label: {
                        Image(systemName: "textformat.size")
                            .font(.title3.weight(.medium))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .contentShape(.circle)
                    }
                    .accessibilityLabel("Reading settings")

                    Button {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                            showsBrightness.toggle()
                        }
                    } label: {
                        Image(systemName: showsBrightness ? "sun.max.fill" : "sun.min")
                            .font(.title3.weight(.medium))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showsBrightness ? "Hide brightness" : "Brightness")
                }
                .glassEffect(.regular.interactive(), in: .capsule)
            }
        }
        .frame(maxWidth: 640)
    }

    private var brightnessControl: some View {
        HStack(spacing: Space.snug) {
            Image(systemName: "sun.min")
                .accessibilityHidden(true)
            Slider(value: brightnessBinding, in: 0...1)
                .accessibilityLabel("Brightness")
                .accessibilityValue("\(Int((store.settings.readerBrightness * 100).rounded())) percent")
            Image(systemName: "sun.max.fill")
                .accessibilityHidden(true)
        }
        .font(.caption)
        .foregroundStyle(.primary)
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .frame(maxWidth: 520)
        .glassEffect(.regular, in: .capsule)
    }

    private func glassIconButton(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.title3.weight(.medium))
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel(label)
    }

    /// Keeps the chapter on the device, or takes it off, from the reading screen itself.
    @ViewBuilder
    private var downloadAction: some View {
        if store.downloads.state(of: chapter) == .downloaded {
            Button("Remove download", systemImage: "trash", role: .destructive) {
                store.downloads.remove(key: chapter.id)
            }
        } else if store.downloads.canDownload(chapter) {
            Button("Download chapter", systemImage: "arrow.down.circle") {
                store.downloads.enqueue(chapter, manga: manga)
            }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Slider(value: pageBinding, in: 1...Double(max(pages.count, 2)), step: 1)
                    .accessibilityLabel("Page \(currentIndex + 1) of \(pages.count)")

                if mode.isWebtoonLike, store.settings.aidoku.autoScroll {
                    Button {
                        toggleAutoScroll()
                    } label: {
                        Image(systemName: autoScroll ? "pause.fill" : "play.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 26, height: 26)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(autoScroll ? "Pause auto-scroll" : "Start auto-scroll")
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    if incognito {
                        Image(systemName: "theatermasks.fill")
                    }
                    Image(systemName: mode.symbol)
                    Text(mode.title)
                }
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)

                Spacer(minLength: 4)

                if store.settings.showPageNumber {
                    Text("\(pages.isEmpty ? 0 : currentIndex + 1) of \(pages.count)")
                        .font(.system(size: 10))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }

                Spacer(minLength: 4)

                Text(pagesLeftLabel)
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 10)
        }
        .frame(maxWidth: 600)
        .glassEffect(.regular, in: .capsule)
        .padding(.horizontal, 8)
    }

    private var pagesLeftLabel: String {
        let left = max(pages.count - (currentIndex + 1), 0)
        guard left > 0 else { return "" }
        return left == 1 ? "1 page left" : "\(left) pages left"
    }

    private var pageBinding: Binding<Double> {
        Binding(
            get: { Double(min(max(currentIndex + 1, 1), max(pages.count, 1))) },
            set: { value in
                guard !pages.isEmpty else { return }
                let index = min(max(Int(value.rounded()) - 1, 0), pages.count - 1)
                guard pages.indices.contains(index) else { return }
                currentPageID = pages[index].id
            }
        )
    }

    /// The reading mode picker: Automatic stays selected while the reader uses the direction it
    /// resolves to for the title's source language.
    private var modeSelection: Binding<ReadingMode> {
        Binding(
            get: { automaticMode ? .automatic : mode },
            set: { newValue in
                automaticMode = newValue == .automatic
                autoWebtoonOverride = false
                let resolved = ReadingMode.resolved(
                    newValue,
                    language: store.source(id: manga.sourceID)?.language
                )
                if store.settings.autoWebtoonMode, manga.isWebtoonTagged, newValue == .automatic {
                    autoWebtoonOverride = true
                    if mode != .webtoon { mode = .webtoon }
                } else if resolved != mode {
                    mode = resolved
                }
            }
        )
    }

    /// Looks up the text on the page on screen in the imported dictionaries.
    private func openLookup() {
        let list = mode.isWebtoonLike ? webtoonSections.flatMap(\.pages) : pages
        guard !list.isEmpty else { return }
        lookupPage = list.first { $0.id == currentPageID } ?? list.first
    }

    /// Advances the webtoon a page at a time without touching the screen.
    private func toggleAutoScroll() {
        autoScroll.toggle()
        autoScrollTask?.cancel()
        autoScrollTask = nil
        guard autoScroll else { return }
        autoScrollTask = Task { @MainActor in
            while !Task.isCancelled, autoScroll {
                try? await Task.sleep(for: .seconds(autoScrollInterval))
                guard !Task.isCancelled, autoScroll else { return }
                advanceAutoScroll()
            }
        }
    }

    private var autoScrollInterval: Double {
        let speed = min(max(store.settings.aidoku.autoScrollSpeed, 1), 10)
        return max(0.5, 6.5 - Double(speed) * 0.5)
    }

    private func advanceAutoScroll() {
        let list = webtoonSections.flatMap(\.pages)
        guard let first = list.first else {
            autoScroll = false
            return
        }
        guard let current = currentPageID,
              let index = list.firstIndex(where: { $0.id == current })
        else {
            withAnimation(.easeInOut(duration: 1.2)) {
                currentPageID = first.id
            }
            return
        }
        guard index + 1 < list.count else {
            autoScroll = false
            return
        }
        withAnimation(.easeInOut(duration: 1.2)) {
            currentPageID = list[index + 1].id
        }
    }

    private func stopAutoScroll() {
        autoScroll = false
        autoScrollTask?.cancel()
        autoScrollTask = nil
    }

    /// The pager's position, kept by page and mapped onto the spread it is in.
    private var spreadBinding: Binding<String?> {
        Binding(
            get: { currentSpread?.id },
            set: { newValue in
                guard let newValue,
                      let spread = spreads.first(where: { $0.id == newValue }),
                      let first = spread.pages.first
                else { return }
                currentPageID = first.id
            }
        )
    }

    // MARK: - Actions

    private func toggleChrome() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            showChrome.toggle()
            if !showChrome { showsBrightness = false }
        }
    }

    /// Whether reading should leave history, progress, read marks and statistics untouched.
    private var incognito: Bool { store.settings.incognito }

    private var incognitoBinding: Binding<Bool> {
        Binding(
            get: { store.settings.incognito },
            set: { value in
                // Time read belongs to the setting it was read under.
                recordReadingTime()
                store.settings.incognito = value
                store.save()
                readingSince = Date()
            }
        )
    }

    private var brightnessBinding: Binding<Double> {
        Binding(
            get: { min(max(store.settings.readerBrightness, 0), 1) },
            set: { value in
                store.settings.readerBrightness = min(max(value, 0), 1)
                store.save()
            }
        )
    }

    /// Marks a chapter read for the reader, unless incognito reading is on.
    private func markRead(_ target: Chapter) {
        guard !incognito else { return }
        store.markRead(target, manga: manga)
    }

    private var tapHint: String {
        if mode.isWebtoonLike { return "Tap the page for controls" }
        switch tapLayout {
        case .edgesAndCenter, .edgesOnly:
            return "Tap the edges to turn pages"
        case .reversed:
            return "Middle turns pages · edges menu"
        }
    }

    private func handleTap(_ fraction: CGFloat) {
        let fraction = store.settings.aidoku.invertTapZones ? 1 - fraction : fraction
        // In a paged chapter the left edge goes back and the right forward, or the other way
        // for right-to-left manga; the chosen layout decides which zones do that and which
        // open the menu.
        let leftDelta = mode == .pagedRTL ? 1 : -1
        switch tapLayout {
        case .edgesAndCenter:
            if fraction < 0.32 {
                turnSpread(by: leftDelta)
            } else if fraction > 0.68 {
                turnSpread(by: -leftDelta)
            } else {
                toggleChrome()
            }
        case .reversed:
            if fraction < 0.32 || fraction > 0.68 {
                toggleChrome()
            } else if fraction < 0.5 {
                turnSpread(by: leftDelta)
            } else {
                turnSpread(by: -leftDelta)
            }
        case .edgesOnly:
            if fraction < 0.32 {
                turnSpread(by: leftDelta)
            } else if fraction > 0.68 {
                turnSpread(by: -leftDelta)
            }
        }
    }

    private func turnSpread(by delta: Int) {
        guard !spreads.isEmpty else { return }
        let target = currentSpreadIndex + delta
        guard spreads.indices.contains(target),
              let first = spreads[target].pages.first
        else { return }

        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            currentPageID = first.id
        }
    }

    private func normalizePosition() {
        guard let first = currentSpread?.pages.first else { return }
        if currentPageID != nil {
            currentPageID = first.id
        }
    }

    private func handlePageChange() {
        guard !pages.isEmpty else { return }
        advanceWebtoonChapterIfNeeded()
        guard !pages.isEmpty else { return }
        if !incognito {
            store.updateProgress(
                manga: manga,
                chapter: chapter,
                page: currentIndex,
                total: pages.count
            )
            store.recordHistory(manga: manga, chapter: chapter, page: currentIndex, total: pages.count)
        }
        preloadUpcoming()
        ensureAspects()
        requestNextWebtoonIfNearEnd()
    }

    // MARK: - Webtoon: on into the next chapter

    /// What the webtoon scroll shows: the chapter being read first, then any next chapter's
    /// pages added below it.
    private var webtoonSections: [WebtoonSection] {
        if !webtoonFeed.isEmpty { return webtoonFeed }
        guard !pages.isEmpty else { return [] }
        return [WebtoonSection(chapter: chapter, pages: pages)]
    }

    /// Starts the webtoon scroll over for the chapter open now: its pages alone, with the
    /// next chapter to be added below when the switch allows it.
    private func resetWebtoonFeed() {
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
    private func webtoonDivider(for next: Chapter) -> some View {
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

    private func webtoonPageAppeared(_ page: PageRef, in section: WebtoonSection) {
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
    private func webtoonVisiblePagesChanged(_ ids: [String]) {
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
    private func loadNextWebtoonSectionIfNeeded(after target: Chapter? = nil) {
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

    private func requestNextWebtoonIfNearEnd() {
        guard mode.isWebtoonLike, webtoonNextChapter, !pages.isEmpty else { return }
        if currentIndex >= max(pages.count - 3, 0) {
            loadNextWebtoonSectionIfNeeded()
        }
    }

    /// When the scroll has moved into the next chapter's pages, that chapter becomes the one
    /// being read and the chapter left behind is marked read. The feed itself is left as it
    /// is, so the pages on screen do not move.
    private func advanceWebtoonChapterIfNeeded() {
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
    private var pagesAhead: Int {
        min(max(store.settings.aidoku.pagesToPreload, 1), 10)
    }
    private var spreadsAhead: Int {
        max(1, pagesAhead / 2)
    }

    /// Loads the pages the reader will show next — the pages or spreads after the one
    /// on screen — so scrolling or turning to them finds them already in hand. The
    /// pages asked for before are dropped from the queue; any still downloading carry on.
    private func preloadUpcoming(after spreadIndex: Int? = nil) {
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
    private func recordReadingTime() {
        let now = Date()
        if !incognito {
            store.readingTime.record(now.timeIntervalSince(readingSince))
        }
        readingSince = now
    }

    private func saveProgress() {
        guard !incognito, !pages.isEmpty else { return }
        store.updateProgress(
            manga: manga,
            chapter: chapter,
            page: currentIndex,
            total: pages.count
        )
    }

    private func rememberMode() {
        if !autoWebtoonOverride {
            store.settings.readingMode = automaticMode ? .automatic : mode
        }
        store.settings.doublePage = doublePage
        store.settings.webtoonNextChapter = webtoonNextChapter
        store.settings.readerTapLayout = tapLayout
        store.save()
    }

    private func close() {
        stopAutoScroll()
        saveProgress()
        rememberMode()
        store.flush()
        dismiss()
    }

    /// Moves on to another chapter without leaving the reader. A chapter that was read to its
    /// last page is marked read; one left early, or stepped away from through the chapter list,
    /// keeps whatever marks it had.
    private func open(_ next: Chapter, finished: Bool = true) {
        stopAutoScroll()
        if finished {
            markRead(chapter)
            store.flush()
        }

        pages = []
        currentPageID = nil
        aspect = [:]
        aspectsTask?.cancel()
        aspectsTask = nil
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
    private func retry() async {
        errorMessage = nil
        isLoading = true
        await load()
    }

    private func load() async {
        guard pages.isEmpty else { return }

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
                pages = list
                store.storePages(list, for: chapter)
            } catch {
                errorMessage = error.localizedDescription
            }
        } else {
            errorMessage = DownloadError.noSource.localizedDescription
        }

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
    private func loadChapters() async {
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
                Task {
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
    private static let aspectsAhead = 8
    private static let aspectChunk = ExtensionRuntime.workerCount

    /// Works out how wide each upcoming page is, so a wide page can stand on its own. Only the
    /// window ahead of the current page is asked for; the pages behind already carry their width.
    private func ensureAspects() {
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

// MARK: - Page views

/// One spread: a page, or two side by side, with pinch to zoom, panning while
/// zoomed and a double tap between fit and 2×.
private struct PagedSpreadView: View {
    let manga: Manga
    let chapter: Chapter
    let pages: [PageRef]
    let reversed: Bool
    let background: Color
    /// What sits on the page: the spinner has to contrast with the background.
    let ink: Color
    let onTap: (CGFloat) -> Void
    let onZoom: (Bool) -> Void
    let onAspect: (String, CGFloat) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var images: [UIImage] = []
    @State private var zoom: CGFloat = 1
    @State private var baseZoom: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero
    @State private var pendingTap: Task<Void, Never>?
    @State private var lastTapDate = Date.distantPast

    init(
        manga: Manga,
        chapter: Chapter,
        pages: [PageRef],
        reversed: Bool,
        background: Color,
        ink: Color,
        onTap: @escaping (CGFloat) -> Void,
        onZoom: @escaping (Bool) -> Void,
        onAspect: @escaping (String, CGFloat) -> Void
    ) {
        self.manga = manga
        self.chapter = chapter
        self.pages = pages
        self.reversed = reversed
        self.background = background
        self.ink = ink
        self.onTap = onTap
        self.onZoom = onZoom
        self.onAspect = onAspect

        // A spread both pages of which are prefetched is drawn on the first frame.
        let cached = pages.map { ImageStore.shared.cachedPageImage(for: $0, manga: manga, chapter: chapter) }
        _images = State(initialValue: cached.allSatisfy { $0 != nil } ? cached.compactMap { $0 } : [])
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                background

                if images.isEmpty {
                    ProgressView()
                        .tint(ink)
                } else {
                    pannable(size: geometry.size)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .contentShape(Rectangle())
            .simultaneousGesture(
                SpatialTapGesture()
                    .onEnded { value in
                        handleTap(at: value.location, in: geometry.size)
                    }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        zoom = min(max(baseZoom * value.magnification, 1), 4)
                    }
                    .onEnded { _ in
                        baseZoom = zoom
                        if zoom <= 1.01 {
                            zoom = 1
                            offset = .zero
                            baseOffset = .zero
                        } else {
                            let clamped = clamp(offset, in: geometry.size, scale: zoom)
                            offset = clamped
                            baseOffset = clamped
                        }
                        onZoom(zoom > 1.01)
                    }
            )
        }
        .task(id: pages.map(\.id).joined(separator: "|")) {
            zoom = 1
            baseZoom = 1
            offset = .zero
            baseOffset = .zero
            onZoom(false)

            // Both pages of a spread load at once, so the spread shows when the slower one is in.
            var loaded: [UIImage?] = pages.map {
                ImageStore.shared.cachedPageImage(for: $0, manga: manga, chapter: chapter)
            }
            if loaded.contains(where: { $0 == nil }) {
                await withTaskGroup(of: (Int, UIImage).self) { group in
                    for (position, page) in pages.enumerated() where loaded[position] == nil {
                        group.addTask {
                            (position, await ImageStore.shared.pageImage(for: page, manga: manga, chapter: chapter))
                        }
                    }
                    for await (position, image) in group {
                        loaded[position] = image
                    }
                }
            }
            let images = loaded.compactMap { $0 }
            self.images = images

            for (page, image) in zip(pages, images) {
                let size = image.size
                onAspect(page.id, size.height > 0 ? size.width / size.height : 1)
            }
        }
    }

    @ViewBuilder
    private func pannable(size: CGSize) -> some View {
        let content = spread
            .frame(width: size.width, height: size.height)
            .scaleEffect(zoom)
            .offset(offset)
            .contentShape(Rectangle())

        if zoom > 1 {
            content.gesture(dragGesture(in: size))
        } else {
            content
        }
    }

    @ViewBuilder
    private var spread: some View {
        if pages.count == 2, images.count == 2 {
            HStack(spacing: 0) {
                if reversed {
                    pageImage(images[1])
                    pageImage(images[0])
                } else {
                    pageImage(images[0])
                    pageImage(images[1])
                }
            }
        } else if let image = images.first {
            pageImage(image)
        }
    }

    private func pageImage(_ image: UIImage) -> some View {
        Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func dragGesture(in size: CGSize) -> some Gesture {
        DragGesture()
            .onChanged { value in
                offset = CGSize(
                    width: baseOffset.width + value.translation.width,
                    height: baseOffset.height + value.translation.height
                )
            }
            .onEnded { _ in
                let clamped = clamp(offset, in: size, scale: zoom)
                offset = clamped
                baseOffset = clamped
            }
    }

    private func clamp(_ offset: CGSize, in size: CGSize, scale: CGFloat) -> CGSize {
        let maxX = max((scale - 1) * size.width / 2, 0)
        let maxY = max((scale - 1) * size.height / 2, 0)
        return CGSize(
            width: min(max(offset.width, -maxX), maxX),
            height: min(max(offset.height, -maxY), maxY)
        )
    }

    private func handleTap(at location: CGPoint, in size: CGSize) {
        let now = Date()
        if now.timeIntervalSince(lastTapDate) < 0.3 {
            lastTapDate = .distantPast
            pendingTap?.cancel()
            pendingTap = nil
            toggleZoom()
            return
        }

        lastTapDate = now
        pendingTap?.cancel()
        pendingTap = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            let fraction = min(max(location.x / max(size.width, 1), 0), 1)
            onTap(fraction)
        }
    }

    private func toggleZoom() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            zoom = zoom > 1 ? 1 : 2
            offset = .zero
            baseOffset = .zero
        }
        baseZoom = zoom
        onZoom(zoom > 1)
    }
}

private struct WebtoonPageView: View {
    let manga: Manga
    let chapter: Chapter
    let page: PageRef
    let ink: Color
    let onTap: () -> Void

    @State private var image: UIImage?

    init(manga: Manga, chapter: Chapter, page: PageRef, ink: Color, onTap: @escaping () -> Void) {
        self.manga = manga
        self.chapter = chapter
        self.page = page
        self.ink = ink
        self.onTap = onTap
        // A page prefetched is drawn on the first frame, with no placeholder before it.
        _image = State(initialValue: ImageStore.shared.cachedPageImage(for: page, manga: manga, chapter: chapter))
    }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
            } else {
                Rectangle()
                    .fill(ink.opacity(0.10))
                    .frame(height: 420)
                    .overlay {
                        ProgressView()
                            .tint(ink.opacity(0.6))
                    }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(page.index + 1)")
        .task(id: page.id) {
            if let cached = ImageStore.shared.cachedPageImage(for: page, manga: manga, chapter: chapter) {
                image = cached
                return
            }
            image = await ImageStore.shared.pageImage(for: page, manga: manga, chapter: chapter)
        }
    }
}
