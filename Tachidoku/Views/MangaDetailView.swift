//
//  MangaDetailView.swift
//  Yomu
//

import SafariServices
import SwiftUI

struct MangaDetailView: View {
    let manga: Manga

    @Environment(AppStore.self) private var store

    @State private var chapters: [Chapter] = []
    @State private var details: Manga?
    @State private var detailsError: String?
    @State private var isLoading = true
    @State private var reading: Chapter?
    @State private var loadError: String?
    @State private var showsFullSummary = false
    @State private var tagSearch: TagSearch?
    @State private var showsCategories = false
    @State private var showsMigrate = false
    @State private var showsTrackers = false
    @State private var showsBrowser = false
    @State private var browserURL: URL?
    @State private var seasons: [Manga] = []
    @State private var seasonsError: String?
    @State private var isLoadingSeasons = false
    @State private var didLoadSeasons = false
    @State private var selectedSeason: Manga?
    @State private var showsSourceSettings = false

    /// Heights of the summary at full length and at three lines, measured to know whether
    /// the preview cuts it off, whatever the screen width and text size.
    @State private var fullSummaryHeight: CGFloat = 0
    @State private var limitedSummaryHeight: CGFloat = 0

    /// The title as the source describes it now: what the details call answered, else the copy
    /// the library kept, else the one the list handed over (which may be a title and a cover
    /// and nothing else).
    private var shown: Manga {
        if let details { return details }
        if let stored = store.library.first(where: { $0.manga.id == manga.id }) { return stored.manga }
        return manga
    }

    private var source: (any MangaSource)? { store.source(id: shown.sourceID) }

    private var isAnime: Bool { source?.kind == .anime }

    private var hasSeasons: Bool { isAnime && shown.hasSeasons == true }

    private var nextSeason: Manga? {
        seasons.min { ($0.seasonNumber ?? 0) < ($1.seasonNumber ?? 0) }
    }

    /// The chapters the list shows: the chapter settings' order, and only the unread or the
    /// downloaded ones when a filter is on.
    private var visibleChapters: [Chapter] {
        let filtered: [Chapter]
        switch store.settings.chapterFilter {
        case .all: filtered = chapters
        case .unread: filtered = chapters.filter { !store.isRead($0) }
        case .downloaded:
            filtered = isAnime ? chapters : chapters.filter { store.downloads.state(of: $0) == .downloaded }
        }

        return filtered.sorted {
            store.settings.chapterOrder == .newest ? $0.number > $1.number : $0.number < $1.number
        }
    }

    private var readCount: Int {
        chapters.reduce(0) { $0 + (store.isRead($1) ? 1 : 0) }
    }

    private var resumeChapter: Chapter? {
        if let saved = store.readingProgress(for: shown),
           let matching = chapters.first(where: { $0.url == saved.chapterURL }) {
            return matching
        }
        return chapters.min { $0.number < $1.number }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                detailsNotice
                    .padding(.horizontal, 20)
                    .padding(.bottom, 12)
                if !shown.summary.isEmpty {
                    summary
                        .padding(.horizontal, 20)
                        .padding(.bottom, 12)
                }
                tags
                readButton
                if hasSeasons {
                    seasonSection
                } else {
                    chapterSection
                }
            }
        }
        .background(Color(uiColor: .systemBackground))
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await reload() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(isLoading)
            }

            if let link = store.source(id: shown.sourceID)?.webURL(for: shown) {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        pinButton
                        categoriesButton
                        migrateButton
                        sourceSettingsButton
                        if !isAnime { autoDownloadButton }
                        ShareLink(item: link) {
                            Label("Share", systemImage: "square.and.arrow.up")
                        }
                        Link(destination: link) {
                            Label("Open in browser", systemImage: "safari")
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        pinButton
                        categoriesButton
                        migrateButton
                        sourceSettingsButton
                        if !isAnime { autoDownloadButton }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
        .task {
            if chapters.isEmpty && seasons.isEmpty {
                // The stored copy shows at once while the source is asked, and the disk read
                // does not hold up the network call.
                async let cached: Void = showCached()
                async let fresh: Void = load()
                _ = await (cached, fresh)
            }
            await store.refreshTrackerLinks(for: shown)
        }
        .navigationDestination(item: $selectedSeason) { season in
            MangaDetailView(manga: season)
        }
        .navigationDestination(item: $tagSearch) { search in
            TagSearchView(
                sourceID: search.sourceID,
                subSourceID: search.subSourceID,
                tag: search.tag
            )
        }
        .sheet(isPresented: $showsCategories) {
            CategoryPickerView(manga: shown)
        }
        .sheet(isPresented: $showsSourceSettings) {
            SourcePreferencesView(sourceID: shown.sourceID)
        }
        .sheet(isPresented: $showsMigrate) {
            MigrateView(manga: shown)
        }
        .sheet(isPresented: $showsTrackers) {
            MangaTrackingSheet(manga: shown)
        }
        .sheet(isPresented: $showsBrowser) {
            if let browserURL {
                SafariView(url: browserURL)
                    .ignoresSafeArea()
            }
        }
        .fullScreenCover(item: $reading) { chapter in
            if isAnime {
                AnimePlayerView(manga: shown, episode: chapter)
            } else {
                ReaderView(manga: shown, chapter: chapter)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .bottom, spacing: 12) {
            MangaCover(manga: shown, source: source, cornerRadius: 5)
                .frame(width: 114)

            VStack(alignment: .leading, spacing: 0) {
                Text(shown.title)
                    .lineLimit(4)
                    .font(.system(.title2).weight(.semibold))
                    .foregroundStyle(.primary)
                    .minimumScaleFactor(0.75)
                    .multilineTextAlignment(.leading)
                    .padding(.bottom, 4)

                if !shown.author.isEmpty || !shown.artist.isEmpty {
                    Text(shown.byline)
                        .lineLimit(1)
                        .foregroundStyle(.secondary)
                        .font(.callout)
                        .padding(.bottom, 6)
                }

                labelsRow
                    .padding(.bottom, 8)

                headerButtons
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 171, alignment: .bottom)
        .padding(.top, 10)
        .padding(.horizontal, 20)
        .padding(.bottom, 14)
    }

    @ViewBuilder
    private var labelsRow: some View {
        let sourceName = source?.name ?? ""
        if shown.status != .unknown || isAnime || (store.isInLibrary(shown) && !sourceName.isEmpty) {
            HStack(spacing: 6) {
                if shown.status != .unknown {
                    DetailLabelPill(text: shown.status.title)
                }
                if isAnime {
                    DetailLabelPill(text: "Anime")
                }
                if store.isInLibrary(shown), !sourceName.isEmpty {
                    DetailLabelPill(
                        text: sourceName,
                        background: Color(red: 0.25, green: 0.55, blue: 1).opacity(0.24)
                    )
                }
            }
        }
    }

    private var hasTrackerLink: Bool {
        TrackerService.allCases.contains { store.trackerLink(for: shown, service: $0) != nil }
    }

    private var headerButtons: some View {
        HStack(spacing: 8) {
            Button {
                if store.isInLibrary(shown) {
                    store.removeFromLibrary(shown)
                } else {
                    store.addToLibrary(shown)
                    if !chapters.isEmpty { store.recordChapterList(chapters, for: shown) }
                }
            } label: {
                Image(systemName: "bookmark.fill")
            }
            .buttonStyle(DetailActionButtonStyle(selected: store.isInLibrary(shown)))
            .accessibilityLabel(store.isInLibrary(shown) ? "Remove from library" : "Add to library")

            Button {
                showsTrackers = true
            } label: {
                Image(systemName: "clock.arrow.2.circlepath")
            }
            .buttonStyle(DetailActionButtonStyle(selected: hasTrackerLink))
            .accessibilityLabel("Tracking")

            if let link = source?.webURL(for: shown) {
                Button {
                    browserURL = link
                    showsBrowser = true
                } label: {
                    Image(systemName: "safari")
                }
                .buttonStyle(DetailActionButtonStyle())
                .accessibilityLabel("Open in browser")
            }

            if !isAnime {
                NavigationLink {
                    DownloadsView(mangaID: shown.id, mangaTitle: shown.title)
                } label: {
                    Image(systemName: "arrow.down.circle")
                        .foregroundStyle(Color.accentColor)
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 40, height: 32)
                        .background(Color(uiColor: .secondarySystemFill))
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Downloads")
            }
        }
    }

    /// The title's tags, each one a way into a search for it in the source it came from.
    @ViewBuilder
    private var tags: some View {
        if !shown.genres.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(shown.genres, id: \.self) { genre in
                        Button {
                            tagSearch = TagSearch(
                                sourceID: shown.sourceID,
                                subSourceID: shown.subSourceID,
                                tag: genre
                            )
                        } label: {
                            Text(genre)
                                .lineLimit(1)
                                .foregroundStyle(.secondary)
                                .font(.footnote)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 5)
                                .background(Color(uiColor: .tertiarySystemFill))
                                .clipShape(RoundedRectangle(cornerRadius: 100, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.bottom, 16)
        }
    }

    /// A details call that failed leaves the page as the listing had it, says so once, and
    /// shows what the source answered so a failure can be told apart from a slow site.
    @ViewBuilder
    private var detailsNotice: some View {
        if let message = detailsError, shown.author.isEmpty, shown.genres.isEmpty {
            VStack(alignment: .leading, spacing: Space.inline) {
                HStack(spacing: Space.snug) {
                    Label("Author and tags did not load", systemImage: "exclamationmark.triangle")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button("Try again") {
                        Task { await loadDetails() }
                    }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(PressedButtonStyle())
                    .foregroundStyle(.tint)
                }

                Text(AppLogMessage.withoutAddresses(message))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .textSelection(.enabled)
            }
        }
    }

    /// Three lines of summary, with a way to open the rest so the chapter list
    /// stays within reach.
    private var summary: some View {
        VStack(alignment: .leading, spacing: Space.tight) {
            Text(shown.summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(showsFullSummary ? nil : 3)
                .background(alignment: .topLeading) {
                    measuredSummary(lineLimit: nil, key: FullSummaryHeightKey.self)
                }
                .background(alignment: .topLeading) {
                    measuredSummary(lineLimit: 3, key: LimitedSummaryHeightKey.self)
                }
                .onPreferenceChange(FullSummaryHeightKey.self) { fullSummaryHeight = $0 }
                .onPreferenceChange(LimitedSummaryHeightKey.self) { limitedSummaryHeight = $0 }

            if isSummaryLong {
                Button(showsFullSummary ? "Less" : "More") {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showsFullSummary.toggle()
                    }
                }
                .font(.footnote.weight(.semibold))
                .buttonStyle(PressedButtonStyle())
                .foregroundStyle(.tint)
            }
        }
    }

    private var isSummaryLong: Bool {
        fullSummaryHeight > limitedSummaryHeight + 1
    }

    /// An invisible copy of the summary at its full height or cut to three lines, so the two
    /// heights can be compared without guessing from the number of characters.
    private func measuredSummary<Key: PreferenceKey>(
        lineLimit: Int?,
        key: Key.Type
    ) -> some View where Key.Value == CGFloat {
        Text(shown.summary)
            .font(.callout)
            .lineLimit(lineLimit)
            .fixedSize(horizontal: false, vertical: true)
            .hidden()
            .background(
                GeometryReader { geometry in
                    Color.clear.preference(key: key, value: geometry.size.height)
                }
            )
    }

    private var readButton: some View {
        Button {
            if hasSeasons {
                selectedSeason = nextSeason
            } else {
                reading = resumeChapter
            }
        } label: {
            Text(primaryTitle)
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(.system(size: 14, weight: .medium))
        .padding(11)
        .foregroundStyle(.white)
        .background(Color.accentColor)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .disabled(hasSeasons ? seasons.isEmpty : chapters.isEmpty)
        .opacity((hasSeasons ? seasons.isEmpty : chapters.isEmpty) ? 0.5 : 1)
    }

    private var categoriesButton: some View {
        Button {
            showsCategories = true
        } label: {
            let count = store.categories(of: shown).count
            Label(
                count == 0 ? "Categories" : "Categories (\(count))",
                systemImage: "square.stack"
            )
        }
        .disabled(!store.isInLibrary(shown))
    }

    private var pinButton: some View {
        let pinned = store.isPinned(shown)
        return Button {
            store.setPinned(!pinned, for: shown)
        } label: {
            Label(pinned ? "Unpin from top" : "Pin to top", systemImage: pinned ? "pin.slash" : "pin")
        }
        .disabled(!store.isInLibrary(shown))
    }

    private var migrateButton: some View {
        Button {
            showsMigrate = true
        } label: {
            Label("Migrate to another source", systemImage: "arrow.left.arrow.right")
        }
        .disabled(store.sourceSummaries.count < 2)
    }

    @ViewBuilder
    private var sourceSettingsButton: some View {
        if let source, !source.packageName.isEmpty {
            Button {
                showsSourceSettings = true
            } label: {
                Label("Source settings", systemImage: "slider.horizontal.3")
            }
        }
    }

    private var autoDownloadButton: some View {
        Toggle(
            "Download new chapters",
            isOn: Binding(
                get: { store.autoDownloads(shown) },
                set: { enabled in
                    store.setAutoDownload(enabled, for: shown)
                }
            )
        )
        .disabled(!store.isInLibrary(shown))
    }

    private var primaryTitle: String {
        if hasSeasons { return seasons.isEmpty && isLoading ? "Loading…" : "Choose a Season" }
        if isLoading && chapters.isEmpty { return "Loading…" }
        if let saved = store.readingProgress(for: shown),
           let chapter = chapters.first(where: { $0.url == saved.chapterURL }) {
            return isAnime
                ? "Continue Watching Ep. \(chapter.numberText)"
                : "Continue Reading Ch. \(chapter.numberText)"
        }
        if let first = chapters.min(by: { $0.number < $1.number }) {
            return isAnime
                ? "Start Watching Ep. \(first.numberText)"
                : "Start Reading Ch. \(first.numberText)"
        }
        return isAnime ? "No Episodes Available" : "No Chapters Available"
    }

    // MARK: - Tracking

    /// Unread chapters with nothing downloaded or waiting yet.
    private var unreadChapters: [Chapter] {
        chapters.filter { !store.isRead($0) && store.downloads.canDownload($0) }
    }

    // MARK: - Chapter settings

    private var chapterOrder: Binding<ChapterOrder> {
        Binding(
            get: { store.settings.chapterOrder },
            set: { value in
                store.settings.chapterOrder = value
                store.save()
            }
        )
    }

    private var chapterFilter: Binding<ChapterFilter> {
        Binding(
            get: { store.settings.chapterFilter },
            set: { value in
                store.settings.chapterFilter = value
                store.save()
            }
        )
    }

    private var chapterSettings: some View {
        Menu {
            Picker("Order", selection: chapterOrder) {
                ForEach(ChapterOrder.allCases) { order in
                    Label(order.title, systemImage: order.symbol).tag(order)
                }
            }

            Picker("Show", selection: chapterFilter) {
                ForEach(ChapterFilter.allCases) { filter in
                    if !(isAnime && filter == .downloaded) {
                        Text(filterTitle(filter)).tag(filter)
                    }
                }
            }

            Divider()

            if !isAnime, !unreadChapters.isEmpty {
                Button(
                    unreadChapters.count == 1
                        ? "Download unread chapter"
                        : "Download \(unreadChapters.count) unread chapters",
                    systemImage: "arrow.down.circle"
                ) {
                    store.downloads.enqueue(chapters: unreadChapters, manga: shown)
                }
            }

            Button(isAnime ? "Mark all watched" : "Mark all read", systemImage: "checkmark.circle") {
                store.markAllRead(chapters, manga: shown)
            }
            .disabled(chapters.allSatisfy(store.isRead))
        } label: {
            Image(systemName: "line.3.horizontal.decrease")
                .font(.system(size: 21, weight: .regular))
                .foregroundStyle(.tint)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(isAnime ? "Episode order and filter" : "Chapter order and filter")
    }

    private func filterTitle(_ filter: ChapterFilter) -> String {
        guard isAnime else { return filter.title }
        switch filter {
        case .all: return "All episodes"
        case .unread: return "Unwatched"
        case .downloaded: return "Downloaded"
        }
    }

    private var chapterSection: some View {
        let visible = visibleChapters

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.snug) {
                Text(chapterHeaderTitle(visible))
                    .font(.headline)

                Spacer()

                if isLoading && !chapters.isEmpty {
                    ProgressView()
                }
                if !isLoading || !chapters.isEmpty {
                    chapterSettings
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 2)

            if let loadError {
                VStack(alignment: .leading, spacing: 8) {
                    Label(
                        chapters.isEmpty
                            ? (isAnime ? "Episodes could not be loaded" : "Chapters could not be loaded")
                            : "Could not refresh \(isAnime ? "episodes" : "chapters")",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.orange)
                    Text(loadError)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Try again") {
                        Task { await reload() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }

            if !isLoading && chapters.isEmpty && loadError == nil {
                Text(isAnime ? "This source returned no episodes." : "This source returned no chapters.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
            } else if !isLoading && visible.isEmpty {
                Text(isAnime ? "No episode matches the filter." : "No chapter matches the filter.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
            }

            if !visible.isEmpty {
                Divider()
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(visible) { chapter in
                        Button {
                            reading = chapter
                        } label: {
                            chapterRow(chapter)
                        }
                        .buttonStyle(PressedButtonStyle())
                        .contextMenu {
                            if store.isRead(chapter) {
                                Button(isAnime ? "Mark unwatched" : "Mark unread", systemImage: "circle") {
                                    store.markUnread(chapter)
                                }
                            } else {
                                Button(isAnime ? "Mark watched" : "Mark read", systemImage: "checkmark.circle") {
                                    store.markRead(chapter, manga: shown)
                                }
                            }

                            if !isAnime {
                                if store.downloads.state(of: chapter) == .downloaded {
                                    Button("Remove download", systemImage: "trash", role: .destructive) {
                                        store.downloads.remove(key: chapter.id)
                                    }
                                } else if store.downloads.canDownload(chapter) {
                                    Button("Download chapter", systemImage: "arrow.down.circle") {
                                        store.downloads.enqueue(chapter, manga: shown)
                                    }
                                }
                            }

                            let earlier = earlierChapters(than: chapter)
                            Button(isAnime ? "Mark previous as watched" : "Mark previous as read", systemImage: "checkmark.circle") {
                                store.markAllRead(earlier, manga: shown)
                            }
                            .disabled(earlier.isEmpty)
                        }

                        if chapter.id != visible.last?.id {
                            Divider()
                        }
                    }
                }
            } else if isLoading && chapters.isEmpty {
                ChapterPlaceholders(count: 6)
                    .padding(.horizontal, 20)
                    .padding(.top, 6)
            }
        }
    }

    private func chapterHeaderTitle(_ visible: [Chapter]) -> String {
        if isLoading && chapters.isEmpty { return "Loading…" }
        let noun = isAnime ? "episode" : "chapter"
        switch visible.count {
        case 0: return isAnime ? "No episodes" : "No chapters"
        case 1: return "1 \(noun)"
        default: return "\(visible.count) \(noun)s"
        }
    }

    private func chapterRow(_ chapter: Chapter) -> some View {
        let isRead = store.isRead(chapter)
        let title = chapter.name.isEmpty
            ? (isAnime ? "Episode \(chapter.numberText)" : "Chapter \(chapter.numberText)")
            : chapter.name

        return HStack(spacing: 12) {
            if isAnime, let preview = chapter.previewURL {
                AsyncImage(url: preview) { phase in
                    if let image = phase.image {
                        image
                            .resizable()
                            .scaledToFill()
                    } else {
                        Color.secondary.opacity(0.12)
                    }
                }
                .frame(width: 40, height: 40)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 8 / 3) {
                Text(title)
                    .foregroundStyle(isRead ? .secondary : .primary)
                    .font(.system(size: 16))
                    .lineLimit(1)

                Text(chapterSubtitle(chapter))
                    .foregroundStyle(.secondary)
                    .font(.system(size: 14))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            if !isAnime, store.settings.aidoku.downloadedChapterBadges,
               let state = store.downloads.state(of: chapter) {
                chapterDownloadMark(state)
            }
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 20)
        .padding(.vertical, 22 / 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func chapterDownloadMark(_ state: DownloadStore.State) -> some View {
        switch state {
        case .downloaded:
            Image(systemName: "arrow.down.circle.fill")
                .imageScale(.small)
                .foregroundStyle(.tertiary)
                .accessibilityLabel("Downloaded")
        case .failed(_):
            Image(systemName: "exclamationmark.circle.fill")
                .imageScale(.small)
                .foregroundStyle(.orange)
                .accessibilityLabel("Download failed")
        case .queued, .downloading:
            ProgressView()
                .controlSize(.mini)
                .accessibilityLabel("Downloading")
        }
    }

    /// The page left off on, the date, the scanlation group when the chapter names one, and
    /// whether an anime source marks the episode as filler.
    private func chapterSubtitle(_ chapter: Chapter) -> String {
        var pieces: [String] = []
        if !isAnime, let saved = store.readingProgress(for: shown), saved.chapterURL == chapter.url {
            pieces.append("Page \(saved.pageIndex + 1)")
        }
        pieces.append(chapter.dateUpload.formatted(date: .abbreviated, time: .omitted))
        if let scanlator = chapter.scanlator, !scanlator.isEmpty { pieces.append(scanlator) }
        if isAnime, chapter.filler == true { pieces.append("Filler") }
        return pieces.joined(separator: " · ")
    }

    /// The chapters before one, for "Mark previous as read".
    private func earlierChapters(than chapter: Chapter) -> [Chapter] {
        let earlier = chapters.filter { $0.number < chapter.number }
        guard earlier.isEmpty else { return earlier }

        // A source that numbers every chapter the same has no order by number: fall back to
        // the order the list shows.
        guard let index = visibleChapters.firstIndex(where: { $0.url == chapter.url }) else { return [] }
        return Array(visibleChapters.prefix(index))
    }

    // MARK: - Seasons

    private var seasonSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Space.snug) {
                Text(seasons.isEmpty ? "Seasons" : (seasons.count == 1 ? "1 season" : "\(seasons.count) seasons"))
                    .font(.headline)

                Spacer()

                if isLoadingSeasons && !seasons.isEmpty {
                    ProgressView()
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 10)

            if let seasonsError {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Seasons could not be loaded", systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.orange)
                    Text(seasonsError)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Try again") {
                        guard let source else { return }
                        didLoadSeasons = false
                        Task { await loadSeasons(source) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            } else if isLoadingSeasons && seasons.isEmpty {
                ChapterPlaceholders(count: 4)
                    .padding(.horizontal, 20)
                    .padding(.top, 4)
            } else if !isLoading && seasons.isEmpty {
                Text("This source returned no seasons.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
            } else {
                Divider()
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(seasons) { season in
                        NavigationLink {
                            MangaDetailView(manga: season)
                        } label: {
                            seasonRow(season)
                        }
                        .buttonStyle(PressedButtonStyle())

                        if season.id != seasons.last?.id {
                            Divider()
                        }
                    }
                }
            }
        }
    }

    private func seasonRow(_ season: Manga) -> some View {
        HStack(spacing: 12) {
            MangaCover(manga: season, source: source, cornerRadius: 4)
                .frame(width: 40)

            VStack(alignment: .leading, spacing: 8 / 3) {
                Text(season.title)
                    .font(.system(size: 16))
                    .lineLimit(1)
                    .multilineTextAlignment(.leading)
                if let number = season.seasonNumber,
                   !season.title.localizedCaseInsensitiveContains("season") {
                    Text(seasonText(number))
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .contentShape(Rectangle())
    }

    private func seasonText(_ number: Double) -> String {
        if abs(number.rounded() - number) < 0.001 { return "Season \(Int(number.rounded()))" }
        return "Season \(String(format: "%.1f", number))"
    }

    // MARK: - Loading

    private func reload() async {
        loadError = nil
        didLoadSeasons = false
        await load()
    }

    /// Shows what was last read for this title at once — its chapter count and list, its
    /// author and tags — while the source is asked for them again.
    private func showCached() async {
        guard let cached = await store.chaptersCache.entry(for: shown.id) else { return }
        if chapters.isEmpty, !cached.chapters.isEmpty {
            chapters = cached.chapters
            store.recordChapterList(cached.chapters, for: shown)
        }
        if details == nil, let saved = cached.details {
            details = saved
        }
        if seasons.isEmpty, let saved = cached.seasons, !saved.isEmpty {
            seasons = saved
        }
    }

    /// The chapters that have been kept offline, rebuilt from the downloads so
    /// the list can still be read with no network.
    private var downloadedChapters: [Chapter] {
        store.downloads.entries(for: shown.id).map { entry in
            Chapter(
                mangaID: shown.id,
                url: entry.chapterURL,
                name: entry.chapterName,
                number: entry.chapterNumber,
                dateUpload: entry.dateUpload
            )
        }
    }

    /// The title's record and its list, asked together the way Mihon asks for them when a title
    /// opens: the extension can often answer both from one page, and each half still applies on
    /// its own when one of them fails.
    private func load() async {
        guard let source = store.source(id: shown.sourceID) else {
            isLoading = false
            if chapters.isEmpty && seasons.isEmpty {
                loadError = DownloadError.noSource.localizedDescription
            }
            return
        }

        isLoading = true
        loadError = nil
        await loadTitle(source)
        isLoading = false
    }

    private func loadTitle(_ source: any MangaSource) async {
        do {
            let update = try await source.titleUpdate(for: shown)
            if let fresh = update.details {
                details = fresh
                detailsError = nil
                store.updateStoredManga(fresh)
                store.chaptersCache.update(mangaID: shown.id, details: fresh)
            } else if let message = update.detailsError {
                detailsError = message
            }

            let current = details ?? shown
            if isAnime, current.hasSeasons == true {
                if let list = update.seasons {
                    seasons = list
                    seasonsError = nil
                    loadError = nil
                    didLoadSeasons = true
                    store.chaptersCache.update(mangaID: shown.id, seasons: list)
                } else if let message = update.seasonsError {
                    seasonsError = message
                    didLoadSeasons = true
                } else {
                    // The listing left seasons out but the details page says the anime has them.
                    await loadSeasons(source)
                }
            } else if let list = update.items {
                chapters = list
                loadError = nil
                // A title moved from another source gets its read marks and place back now that
                // its chapter list is here.
                store.applyMigratedState(list, manga: shown)
                store.chaptersCache.update(mangaID: shown.id, chapters: list, details: details ?? shown)
                store.recordChapterList(list, for: shown)
            } else if let message = update.itemsError {
                let saved = downloadedChapters
                if chapters.isEmpty, !saved.isEmpty {
                    // Offline: the chapters that are kept here are still readable.
                    chapters = saved
                    loadError = nil
                } else {
                    // Say what went wrong; a list from before stays under the notice.
                    loadError = message
                }
            }
        } catch {
            detailsError = error.localizedDescription
            loadError = error.localizedDescription
        }
    }

    private func loadSeasons(_ source: any MangaSource) async {
        didLoadSeasons = true
        isLoadingSeasons = true
        defer { isLoadingSeasons = false }

        do {
            let list = try await source.seasons(for: shown)
            seasons = list
            seasonsError = nil
            loadError = nil
            store.chaptersCache.update(mangaID: shown.id, seasons: list)
        } catch {
            seasonsError = error.localizedDescription
        }
    }

    /// Only the title's own record, for the notice's Try again. A second failure says why too.
    private func loadDetails() async {
        guard let source = store.source(id: shown.sourceID) else { return }

        do {
            let fresh = try await source.details(for: shown)
            let merged = shown.merging(fresh)
            details = merged
            detailsError = nil
            store.updateStoredManga(merged)
            store.chaptersCache.update(mangaID: shown.id, details: merged)
        } catch {
            detailsError = error.localizedDescription
        }
    }
}

private struct FullSummaryHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

private struct LimitedSummaryHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// A small label in the details header: the status, the kind, the source.
private struct DetailLabelPill: View {
    let text: String
    var background = Color(uiColor: .tertiarySystemFill)

    var body: some View {
        Text(text)
            .lineLimit(1)
            .foregroundStyle(.secondary)
            .font(.caption2)
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// The 40 by 32 action buttons of the details header: filled with the accent when selected,
/// a soft grey otherwise.
private struct DetailActionButtonStyle: ButtonStyle {
    var selected = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(selected ? Color.white : Color.accentColor)
            .opacity(configuration.isPressed ? 0.45 : 1)
            .font(.system(size: 16, weight: .semibold))
            .frame(width: 40, height: 32)
            .background(selected ? Color.accentColor : Color(uiColor: .secondarySystemFill))
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

/// The page source in the system's browser, kept inside the app.
private struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}

/// Progress on MyAnimeList and AniList for a title, opened from the tracker button of its page.
private struct MangaTrackingSheet: View {
    let manga: Manga

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var linkingService: TrackerService?

    var body: some View {
        NavigationStack {
            List {
                ForEach(TrackerService.allCases) { service in
                    let link = store.trackerLink(for: manga, service: service)
                    HStack(spacing: 12) {
                        Image(systemName: service.symbol)
                            .foregroundStyle(.tint)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(service.title)
                            Text(link?.summary ?? (store.trackers.isSignedIn(service) ? "Not linked" : "Sign in to track progress"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        Button(link == nil ? "Link" : "Manage") {
                            linkingService = service
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .frame(minHeight: 44)
                }
            }
            .navigationTitle("Tracking")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $linkingService) { service in
                TrackerLinkView(manga: manga, service: service)
            }
        }
        .presentationDetents([.medium])
    }
}
