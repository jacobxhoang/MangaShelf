//
//  MangaDetailView.swift
//  Yomu
//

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
    @State private var linkingService: TrackerService?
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
            VStack(alignment: .leading, spacing: 22) {
                header
                actionRow
                tags
                detailsNotice
                if !shown.summary.isEmpty {
                    summary
                }
                if !isAnime {
                    downloadsRow
                }
                trackingSection
                if hasSeasons {
                    seasonSection
                } else {
                    chapterSection
                }
            }
            .padding(.horizontal, Space.edge)
            .padding(.top, Space.tight)
            .padding(.bottom, Space.section)
        }
        .background(ScreenBackground())
        .navigationTitle(shown.title)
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
                await showCached()
                await load()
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
        .sheet(item: $linkingService) { service in
            TrackerLinkView(manga: shown, service: service)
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
        HStack(alignment: .top, spacing: 16) {
            ZStack(alignment: .bottomTrailing) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Palette.amber.opacity(0.42))
                    .frame(width: 112, height: 168)
                    .offset(x: 5, y: 5)
                MangaCover(manga: shown, source: store.source(id: shown.sourceID))
                    .frame(width: 112)
            }
            .padding(.trailing, 4)
            .padding(.bottom, 4)

            VStack(alignment: .leading, spacing: 8) {
                Text(shown.title)
                    .font(.system(size: 23, weight: .bold, design: .serif))
                    .foregroundStyle(Palette.ink)
                    .fixedSize(horizontal: false, vertical: true)

                if !shown.author.isEmpty || !shown.artist.isEmpty {
                    Text(shown.byline)
                        .font(.subheadline)
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if shown.status != .unknown {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 6, height: 6)
                        Text(shown.status.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(statusColor)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(statusColor.opacity(0.13), in: Capsule())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var statusColor: Color {
        switch shown.status {
        case .ongoing: return Palette.positive
        case .completed: return Palette.accent
        case .hiatus: return Palette.warning
        case .unknown: return Palette.muted
        }
    }

    /// The title's tags, each one a way into a search for it in the source it came from.
    @ViewBuilder
    private var tags: some View {
        if !shown.genres.isEmpty {
            TagFlow(spacing: 6, lineSpacing: 6) {
                ForEach(shown.genres, id: \.self) { genre in
                    TagChip(title: genre) {
                        tagSearch = TagSearch(
                            sourceID: shown.sourceID,
                            subSourceID: shown.subSourceID,
                            tag: genre
                        )
                    }
                }
            }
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
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Palette.warning)
                    Spacer(minLength: 0)
                    Button("Try again") {
                        Task { await loadDetails() }
                    }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(PressedButtonStyle())
                    .foregroundStyle(Palette.accent)
                }

                Text(AppLogMessage.withoutAddresses(message))
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(4)
                    .textSelection(.enabled)
            }
            .padding(12)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Palette.hairline, lineWidth: 0.8)
            }
        }
    }

    /// Three lines of summary, with a way to open the rest so the chapter list
    /// stays within reach.
    private var summary: some View {
        Panel(padding: 15, radius: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text(shown.summary)
                    .font(.callout)
                    .foregroundStyle(Palette.ink.opacity(0.86))
                    .lineSpacing(2)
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
                    .foregroundStyle(Palette.accent)
                }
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

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button {
                if hasSeasons {
                    selectedSeason = nextSeason
                } else {
                    reading = resumeChapter
                }
            } label: {
                Label(primaryTitle, systemImage: isAnime ? "play.fill" : "book.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(hasSeasons ? seasons.isEmpty : chapters.isEmpty)

            Button {
                if store.isInLibrary(shown) {
                    store.removeFromLibrary(shown)
                } else {
                    store.addToLibrary(shown)
                    if !chapters.isEmpty { store.recordChapterList(chapters, for: shown) }
                }
            } label: {
                Image(systemName: store.isInLibrary(shown) ? "checkmark" : "plus")
                    .font(.body.weight(.semibold))
                    .frame(width: 24, height: 22)
            }
            .buttonStyle(SecondaryButtonStyle())
            .accessibilityLabel(store.isInLibrary(shown) ? "Remove from library" : "Add to library")
        }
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
        if hasSeasons { return "Choose a season" }
        if let saved = store.readingProgress(for: shown),
           chapters.contains(where: { $0.url == saved.chapterURL }) {
            return isAnime ? "Continue watching" : "Continue"
        }
        return isAnime ? "Start watching" : "Start reading"
    }

    // MARK: - Downloads

    /// What has been kept offline for this title.
    private var downloadsRow: some View {
        Panel(padding: 0) {
            NavigationLink {
                DownloadsView(mangaID: shown.id, mangaTitle: shown.title)
            } label: {
                SettingsRow(
                    icon: "arrow.down.circle",
                    title: "Downloads",
                    subtitle: downloadSummary
                ) {
                    RowChevron()
                }
                .padding(.horizontal, 14)
            }
            .buttonStyle(PressedButtonStyle())
        }
    }

    private var downloadSummary: String {
        let saved = store.downloads.entries(for: shown.id)
        let active = store.downloads.pendingCount(for: shown.id)

        var pieces: [String] = []
        if !saved.isEmpty {
            let size = ByteCountFormatter.string(
                fromByteCount: saved.reduce(0) { $0 + $1.byteCount },
                countStyle: .file
            )
            let count = saved.count == 1 ? "1 chapter" : "\(saved.count) chapters"
            pieces.append("\(count) · \(size)")
        }
        if active > 0 {
            pieces.append("\(active) in progress")
        }
        return pieces.isEmpty ? "None" : pieces.joined(separator: " · ")
    }

    // MARK: - Tracking

    private var trackingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle("Tracking")

            Panel(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(TrackerService.allCases) { service in
                        trackingRow(service)
                            .padding(.horizontal, 14)
                        if service != TrackerService.allCases.last {
                            RowDivider(inset: 58)
                        }
                    }
                }
            }
        }
    }

    private func trackingRow(_ service: TrackerService) -> some View {
        let link = store.trackerLink(for: shown, service: service)
        return HStack(spacing: 12) {
            IconBadge(systemName: service.symbol, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(service.title)
                    .font(.system(size: 15, weight: .semibold, design: .serif))
                    .foregroundStyle(Palette.ink)
                Text(trackingDetail(link, service: service))
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button(link == nil ? "Link" : "Manage") {
                linkingService = service
            }
            .buttonStyle(PillButtonStyle(filled: link == nil))
        }
        .frame(minHeight: 48)
        .padding(.vertical, 4)
    }

    private func trackingDetail(_ link: TrackerLink?, service: TrackerService) -> String {
        if let link {
            return link.summary
        }
        return store.trackers.isSignedIn(service) ? "Not linked" : "Sign in to track progress"
    }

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

            Button(isAnime ? "Mark all watched" : "Mark all read", systemImage: "checkmark.circle") {
                store.markAllRead(chapters, manga: shown)
            }
            .disabled(chapters.allSatisfy(store.isRead))
        } label: {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.body.weight(.medium))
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
        // Sorted and filtered once per redraw, not once per use: a title can have hundreds
        // of chapters.
        let visible = visibleChapters

        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Space.snug) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(isAnime ? "Episodes" : "Chapters")
                        .font(TypeScale.section)
                        .foregroundStyle(Palette.ink)
                    if !isLoading, chapters.count > 0 {
                        if isAnime {
                            Text(readCount == 0
                                 ? "\(chapters.count) episodes"
                                 : "\(readCount) of \(chapters.count) watched")
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                        } else {
                            Text(readCount == 0
                                 ? "\(chapters.count) chapters"
                                 : "\(readCount) of \(chapters.count) read")
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                        }
                    }
                }

                Spacer()

                if isLoading && !chapters.isEmpty {
                    ProgressView()
                        .tint(Palette.accent)
                }
                if !isLoading || !chapters.isEmpty {
                    chapterSettings
                        .foregroundStyle(Palette.accent)
                }
            }
            .padding(.bottom, Space.snug)

            if !isAnime, !unreadChapters.isEmpty {
                Button {
                    store.downloads.enqueue(chapters: unreadChapters, manga: shown)
                } label: {
                    Label(
                        unreadChapters.count == 1
                            ? "Download unread chapter"
                            : "Download \(unreadChapters.count) unread chapters",
                        systemImage: "arrow.down.circle"
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.accent)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .background(Palette.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressedButtonStyle())
                .frame(minHeight: 44)
                .padding(.bottom, Space.snug)
            }

            if let loadError {
                VStack(alignment: .leading, spacing: 8) {
                    Label(
                        chapters.isEmpty
                            ? (isAnime ? "Episodes could not be loaded" : "Chapters could not be loaded")
                            : "Could not refresh \(isAnime ? "episodes" : "chapters")",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Palette.warning)
                    Text(loadError)
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                    Button("Try again") {
                        Task { await reload() }
                    }
                    .buttonStyle(PillButtonStyle(filled: true))
                }
                .padding(.vertical, 10)
            }

            if !isLoading && chapters.isEmpty && loadError == nil {
                Text(isAnime ? "This source returned no episodes." : "This source returned no chapters.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                    .padding(.vertical, 10)
            } else if !isLoading && visible.isEmpty {
                Text(isAnime ? "No episode matches the filter." : "No chapter matches the filter.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                    .padding(.vertical, 10)
            }

            if isLoading && chapters.isEmpty {
                // Placeholder rows hold the chapter list's place while the source answers.
                ChapterPlaceholders(count: 6)
                    .padding(.top, Space.tight)
            } else if !visible.isEmpty {
                // Rows are built as they scroll into view: a long-running title's list stays quick.
                Panel(padding: 0) {
                    LazyVStack(spacing: 0) {
                        ForEach(visible) { chapter in
                            Button {
                                reading = chapter
                            } label: {
                                chapterRow(chapter)
                                    .padding(.horizontal, 14)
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
                                RowDivider(inset: 60)
                            }
                        }
                    }
                }
            }
        }
    }

    private func chapterRow(_ chapter: Chapter) -> some View {
        let isRead = store.isRead(chapter)
        let saved = store.readingProgress(for: shown)
        let isCurrent = !isAnime && saved?.chapterURL == chapter.url
        let badgeFill: Color = isCurrent ? Palette.amber : (isRead ? Palette.amber.opacity(0.18) : Palette.paper)
        let badgeInk: Color = isCurrent ? Palette.onAmber : (isRead ? Palette.accent : Palette.muted)

        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(badgeFill)
                if !isCurrent && !isRead {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 0.8)
                }
                Text(chapter.numberText)
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(badgeInk)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(chapter.name)
                    .font(.system(size: 14.5, weight: isRead ? .regular : .semibold, design: .serif))
                    .foregroundStyle(isRead ? Palette.muted : Palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(chapterDetail(chapter))
                    .font(.caption2)
                    .foregroundStyle(Palette.subtle)
                    .lineLimit(1)

                if isAnime, let summary = chapter.summary, !summary.isEmpty {
                    Text(summary)
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }

            Spacer(minLength: 0)

            if let saved, saved.chapterURL == chapter.url {
                Text("p. \(saved.pageIndex + 1)")
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(Palette.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Palette.accent.opacity(0.11), in: Capsule())
            }

            if !isAnime, let state = store.downloads.state(of: chapter) {
                DownloadBadge(state: state)
            }
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    /// The date, the scanlation group when the chapter names one, and whether an anime source
    /// marks the episode as filler.
    private func chapterDetail(_ chapter: Chapter) -> String {
        var pieces = [chapter.dateUpload.formatted(date: .abbreviated, time: .omitted)]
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
            HStack(alignment: .top, spacing: Space.snug) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Seasons")
                        .font(TypeScale.section)
                        .foregroundStyle(Palette.ink)
                    if !seasons.isEmpty {
                        Text(seasons.count == 1 ? "1 season" : "\(seasons.count) seasons")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    }
                }

                Spacer()

                if isLoadingSeasons && !seasons.isEmpty {
                    ProgressView()
                        .tint(Palette.accent)
                }
            }
            .padding(.bottom, Space.snug)

            if let seasonsError {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Seasons could not be loaded", systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Palette.warning)
                    Text(seasonsError)
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                    Button("Try again") {
                        guard let source else { return }
                        didLoadSeasons = false
                        Task { await loadSeasons(source) }
                    }
                    .buttonStyle(PillButtonStyle(filled: true))
                }
                .padding(.vertical, 10)
            } else if isLoadingSeasons && seasons.isEmpty {
                ChapterPlaceholders(count: 4)
                    .padding(.top, Space.tight)
            } else if !isLoading && seasons.isEmpty {
                Text("This source returned no seasons.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                    .padding(.vertical, 10)
            } else if !seasons.isEmpty {
                Panel(padding: 0) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(seasons) { season in
                            NavigationLink {
                                MangaDetailView(manga: season)
                            } label: {
                                seasonRow(season)
                                    .padding(.horizontal, 14)
                            }
                            .buttonStyle(PressedButtonStyle())

                            if season.id != seasons.last?.id {
                                RowDivider(inset: 60)
                            }
                        }
                    }
                }
            }
        }
    }

    private func seasonRow(_ season: Manga) -> some View {
        HStack(spacing: 12) {
            MangaCover(manga: season, source: source)
                .frame(width: 42)

            VStack(alignment: .leading, spacing: 2) {
                Text(season.title)
                    .font(.system(size: 15, weight: .semibold, design: .serif))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let number = season.seasonNumber,
                   !season.title.localizedCaseInsensitiveContains("season") {
                    Text(seasonText(number))
                        .font(.caption2)
                        .foregroundStyle(Palette.muted)
                }
            }

            Spacer(minLength: 0)

            RowChevron()
        }
        .padding(.vertical, 9)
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
