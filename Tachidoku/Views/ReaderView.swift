//
//  ReaderView.swift
//  Yomu
//

import SwiftUI
import UIKit

/// One screenful of a chapter: a page on its own, or two side by side.
struct ReaderSpread: Identifiable {
    let id: String
    let pages: [PageRef]
}

/// One chapter in the webtoon scroll: the chapter and its pages, so the chapter after it
/// can sit below its last page under a divider naming it.
struct WebtoonSection: Identifiable {
    var chapter: Chapter
    var pages: [PageRef]

    var id: String { chapter.id }
}

struct ReaderView: View {
    let manga: Manga

    /// The chapter being read: it changes when the reader moves on to the next one.
    @State var chapter: Chapter

    @Environment(AppStore.self) var store
    @Environment(\.dismiss) var dismiss
    @Environment(\.scenePhase) var scenePhase
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorScheme) var colorScheme

    @State var pages: [PageRef] = []
    @State var currentPageID: String?
    @State var mode: ReadingMode = .pagedLTR
    @State var automaticMode = false
    /// Webtoon mode was turned on for this title by Auto Webtoon Mode, not chosen as a default.
    @State var autoWebtoonOverride = false
    @State var doublePage = false
    /// In webtoon mode, carry on into the next chapter's pages below this one.
    @State var webtoonNextChapter = true
    /// Where taps in the paged reader go: edges for pages, reversed, or edges only.
    @State var tapLayout: ReaderTapLayout = .edgesAndCenter
    /// The chapters shown in the webtoon scroll: the one being read first, then any next
    /// chapter's pages added below it.
    @State var webtoonFeed: [WebtoonSection] = []
    /// Bumped whenever the feed starts over, so a next chapter still loading does not land
    /// in a newer chapter's feed.
    @State var webtoonFeedGeneration = 0
    @State var loadingNextChapterID: String?
    @State var failedNextChapterID: String?
    @State var showChrome = true
    @State var isLoading = true
    @State var errorMessage: String?
    @State var preload: Task<Void, Never>?
    /// The follow-up chapters ask made after a cached list was shown, cancelled with the reader.
    @State var chapterRefreshTask: Task<Void, Never>?
    /// Works out the page widths just ahead of the reader, a window at a time.
    @State var aspectsTask: Task<Void, Never>?
    /// In webtoon mode, pages advance on their own while this is on.
    @State var autoScroll = false
    @State var autoScrollTask: Task<Void, Never>?
    /// The page being looked up in the imported dictionaries.
    @State var lookupPage: PageRef?

    /// The title's chapters, for the way on from the last page. Empty when it could not be read.
    @State var chapters: [Chapter] = []
    /// The same chapters in reading order, sorted once when the list arrives instead of on
    /// every next-chapter check.
    @State var orderedChapters: [Chapter] = []
    @State var didLoadOnce = false

    /// Width over height of a page's image, once it has loaded.
    @State var aspect: [String: CGFloat] = [:]
    @State var autoBackgroundIsLight = false
    @State var isZoomed = false
    @State var viewSize: CGSize = .zero
    /// The title's chapter list, opened to move to another chapter without leaving the page.
    @State var showsChapters = false
    /// Whether the brightness slider is open beneath the reader's top bar.
    @State var showsBrightness = false

    /// When the chapter came on screen. The time until it leaves, or the app goes behind another,
    /// is added to the reading statistics.
    @State var readingSince = Date()

    init(manga: Manga, chapter: Chapter) {
        self.manga = manga
        _chapter = State(initialValue: chapter)
    }


    /// The colour behind the page, as the reader settings ask for it.
    var readerBackground: Color {
        switch store.settings.readerBackground {
        case .system: return colorScheme == .dark ? .black : .white
        case .black: return .black
        case .dim: return Color(white: 0.16)
        case .white: return .white
        case .auto: return autoBackgroundIsLight ? .white : .black
        }
    }

    /// What sits on the page rather than on a bar: it has to contrast with the background.
    var ink: Color {
        let lightBackground = store.settings.readerBackground == .white
            || (store.settings.readerBackground == .system && colorScheme == .light)
            || (store.settings.readerBackground == .auto && autoBackgroundIsLight)
        return lightBackground ? .black : .white
    }

    var autoBackgroundKey: String {
        "\(currentPageID ?? "")|\(store.settings.readerBackground.rawValue)"
    }

    /// The last spread of the chapter is on screen.
    var isAtEnd: Bool {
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
            chapterRefreshTask?.cancel()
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
    var content: some View {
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
                                },
                                pageLabel: pageLabel(for: spread),
                                onToggleChrome: { toggleChrome() },
                                onPreviousPage: { turnSpread(by: -1) },
                                onNextPage: { turnSpread(by: 1) }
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
                                },
                                pageLabel: pageLabel(for: spread),
                                onToggleChrome: { toggleChrome() },
                                onPreviousPage: { turnSpread(by: -1) },
                                onNextPage: { turnSpread(by: 1) }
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
    var chapterEnd: some View {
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
                    .controlSize(.large)
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, Space.edge)
    }

    func statusText(next: Chapter?) -> String {
        if next != nil {
            return "Chapter \(chapter.numberText) is done"
        }
        return chapters.isEmpty ? "End of chapter" : "This was the last chapter"
    }

    // MARK: - Chrome

    /// The reader's controls float in Liquid Glass over the page: a pill with the title
    /// between the close, chapter list and options buttons at the top, and the page slider
    /// in a capsule at the bottom.
    var chrome: some View {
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

    var topBar: some View {
        HStack(spacing: 10) {
            glassIconButton("xmark", label: "Close the reader") {
                close()
            }

            glassIconButton("list.bullet", label: "Chapters") {
                showsChapters = true
            }

            Spacer(minLength: 8)

            Text(chapter.name.isEmpty ? "Chapter \(chapter.numberText)" : chapter.name)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(ink)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.9)
                .frame(maxWidth: .infinity)

            Spacer(minLength: 8)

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
        .frame(maxWidth: 640)
    }

    var brightnessControl: some View {
        HStack(spacing: Space.snug) {
            Image(systemName: "sun.min")
                .accessibilityHidden(true)
            Slider(value: brightnessBinding, in: 0...1, onEditingChanged: { editing in
                if !editing { store.save() }
            })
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

    func glassIconButton(_ systemImage: String, label: String, action: @escaping () -> Void) -> some View {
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
    var downloadAction: some View {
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

    var bottomBar: some View {
        VStack(spacing: 4) {
            HStack(spacing: 10) {
                Slider(value: pageBinding, in: 1...Double(max(pages.count, 2)), step: 1)
                    .accessibilityLabel("Page")
                    .accessibilityValue("Page \(pages.isEmpty ? 0 : currentIndex + 1) of \(pages.count)")

                if mode.isWebtoonLike, store.settings.aidoku.autoScroll {
                    Button {
                        toggleAutoScroll()
                    } label: {
                        Image(systemName: autoScroll ? "pause.fill" : "play.fill")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(autoScroll ? "Pause auto-scroll" : "Start auto-scroll")
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 6)

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    if incognito {
                        Image(systemName: "theatermasks.fill")
                    }
                    Image(systemName: mode.symbol)
                    Text(mode.title)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

                Spacer(minLength: 4)

                if store.settings.showPageNumber {
                    Text("\(pages.isEmpty ? 0 : currentIndex + 1) of \(pages.count)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }

                Spacer(minLength: 4)

                Text(pagesLeftLabel)
                    .font(.caption)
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

    var pagesLeftLabel: String {
        let left = max(pages.count - (currentIndex + 1), 0)
        guard left > 0 else { return "" }
        return left == 1 ? "1 page left" : "\(left) pages left"
    }

    var pageBinding: Binding<Double> {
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
    var modeSelection: Binding<ReadingMode> {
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
    func openLookup() {
        let list = mode.isWebtoonLike ? webtoonSections.flatMap(\.pages) : pages
        guard !list.isEmpty else { return }
        lookupPage = list.first { $0.id == currentPageID } ?? list.first
    }

    /// Advances the webtoon a page at a time without touching the screen.
    func toggleAutoScroll() {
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

    var autoScrollInterval: Double {
        let speed = min(max(store.settings.aidoku.autoScrollSpeed, 1), 10)
        return max(0.5, 6.5 - Double(speed) * 0.5)
    }

    func advanceAutoScroll() {
        let list = webtoonSections.flatMap(\.pages)
        guard let first = list.first else {
            autoScroll = false
            return
        }
        guard let pageID = currentPageID,
              let index = list.firstIndex(where: { $0.id == pageID })
        else {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 1.2)) {
                currentPageID = first.id
            }
            return
        }
        guard index + 1 < list.count else {
            autoScroll = false
            return
        }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 1.2)) {
            currentPageID = list[index + 1].id
        }
    }

    func stopAutoScroll() {
        autoScroll = false
        autoScrollTask?.cancel()
        autoScrollTask = nil
    }

    /// The pager's position, kept by page and mapped onto the spread it is in.
    var spreadBinding: Binding<String?> {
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

    func toggleChrome() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            showChrome.toggle()
            if !showChrome { showsBrightness = false }
        }
    }

    /// Whether reading should leave history, progress, read marks and statistics untouched.
    var incognito: Bool { store.settings.incognito }

    var incognitoBinding: Binding<Bool> {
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

    var brightnessBinding: Binding<Double> {
        Binding(
            get: { min(max(store.settings.readerBrightness, 0), 1) },
            set: { value in
                store.settings.readerBrightness = min(max(value, 0), 1)
            }
        )
    }

    /// Marks a chapter read for the reader, unless incognito reading is on.
    func markRead(_ target: Chapter) {
        guard !incognito else { return }
        store.markRead(target, manga: manga)
    }

    var tapHint: String {
        if mode.isWebtoonLike { return "Tap the page for controls" }
        switch tapLayout {
        case .edgesAndCenter, .edgesOnly:
            return "Tap the edges to turn pages"
        case .reversed:
            return "Middle turns pages · edges menu"
        }
    }

    func handleTap(_ fraction: CGFloat) {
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

    func turnSpread(by delta: Int) {
        guard !spreads.isEmpty else { return }
        let target = currentSpreadIndex + delta
        guard spreads.indices.contains(target),
              let first = spreads[target].pages.first
        else { return }

        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
            currentPageID = first.id
        }
    }

    func normalizePosition() {
        guard let first = currentSpread?.pages.first else { return }
        if currentPageID != nil {
            currentPageID = first.id
        }
    }

    func handlePageChange() {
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


}


