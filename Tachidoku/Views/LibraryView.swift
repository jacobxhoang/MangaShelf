//
//  LibraryView.swift
//  Yomu
//

import SwiftUI

struct LibraryView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    @State private var query = ""
    @State private var section: LibrarySection = .shelf
    /// Whether the Library / Updates switch sits at the top: hidden when Updates is its own tab.
    let showsSectionPicker: Bool
    let initialSection: LibrarySection
    @State private var reading: ReadingRequest?
    @State private var selectedCategory: String?
    @State private var kind: LibraryKind = .manga
    @State private var showsCategories = false
    @State private var showsBrowse = false
    @State private var removalRequest: RemovalRequest?
    /// Titles picked in selection mode, by manga id.
    @State private var selection: Set<String> = []
    @State private var isSelecting = false
    @State private var filingSelection: Set<String>?

    /// Title names are compared the way Finder does, which is slow on a long shelf: the list is
    /// sorted when the library or the order changes, on a thread of its own, not on every redraw
    /// and never on the main thread.
    @State private var sorted: [LibraryEntry] = []
    @State private var sortTask: Task<Void, Never>?

    init(initialSection: LibrarySection = .shelf, showsSectionPicker: Bool = true) {
        self.initialSection = initialSection
        self.showsSectionPicker = showsSectionPicker
        _section = State(initialValue: initialSection)
    }

    private func resort() {
        let order = store.settings.librarySort
        let library = store.library
        let progress = store.progress
        let pinRule = store.settings.aidoku.pinTitles
        sortTask?.cancel()
        sortTask = Task {
            let sorted = await Task.detached(priority: .userInitiated) {
                library.sorted { left, right in
                    let leftPinned = left.pinned == true
                        || (left.pinned == nil && Self.autoPinned(left, rule: pinRule, progress: progress))
                    let rightPinned = right.pinned == true
                        || (right.pinned == nil && Self.autoPinned(right, rule: pinRule, progress: progress))
                    if leftPinned != rightPinned { return leftPinned }
                    switch order {
                    case .title:
                        return left.manga.title.localizedStandardCompare(right.manga.title) == .orderedAscending
                    case .recentlyRead:
                        let leftDate = progress[left.manga.id]?.updated ?? left.dateAdded
                        let rightDate = progress[right.manga.id]?.updated ?? right.dateAdded
                        return leftDate > rightDate
                    case .dateAdded:
                        return left.dateAdded > right.dateAdded
                    }
                }
            }.value
            guard !Task.isCancelled else { return }
            self.sorted = sorted
        }
    }

    /// Whether the chosen pin rule lifts a title to the top of the shelf on its own.
    private nonisolated static func autoPinned(
        _ entry: LibraryEntry,
        rule: PinTitlesOption,
        progress: [String: ReadingProgress]
    ) -> Bool {
        switch rule {
        case .none: return false
        case .unread: return (entry.unreadCount ?? 0) > 0
        case .started: return progress[entry.manga.id] != nil
        case .completed: return entry.manga.status == .completed
        }
    }

    /// Whether a title belongs to an anime source rather than a manga one.
    private func kind(of manga: Manga) -> LibraryKind {
        store.source(id: manga.sourceID)?.kind == .anime ? .anime : .manga
    }

    private var hasMangaTitles: Bool {
        store.library.contains { kind(of: $0.manga) == .manga }
    }

    private var hasAnimeTitles: Bool {
        store.library.contains { kind(of: $0.manga) == .anime }
    }

    /// The Manga / Anime switch shows only when the library holds both kinds; a library of
    /// one kind shows that kind without asking.
    private var showsKindPicker: Bool {
        hasMangaTitles && hasAnimeTitles
    }

    private var activeKind: LibraryKind {
        if showsKindPicker { return kind }
        return hasAnimeTitles && !hasMangaTitles ? .anime : .manga
    }

    private var entries: [LibraryEntry] {
        // Before the first sort has run (the first frame), the library is shown as it stands.
        let base = sorted.isEmpty ? store.library : sorted
        let wantedKind = activeKind

        // One pass over the downloads, not one per title, when the offline filter is on.
        let offline = store.settings.libraryFilter == .offline
            ? Set(store.downloads.entries.map(\.mangaID))
            : []

        let filtered = base.filter { entry in
            if kind(of: entry.manga) != wantedKind { return false }
            if let selectedCategory, !entry.categoryIDs.contains(selectedCategory) { return false }

            switch store.settings.libraryFilter {
            case .all:
                return true
            case .unread:
                // A title whose count has not been read yet counts as possibly unread,
                // so the filter does not hide titles added before any list was loaded.
                return entry.unreadCount.map { $0 > 0 } ?? true
            case .offline:
                return offline.contains(entry.manga.id)
            }
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return filtered }

        return filtered.filter { entry in
            let manga = entry.manga
            return manga.title.localizedCaseInsensitiveContains(trimmed)
                || manga.author.localizedCaseInsensitiveContains(trimmed)
                || manga.artist.localizedCaseInsensitiveContains(trimmed)
                || manga.genres.contains { $0.localizedCaseInsensitiveContains(trimmed) }
        }
    }

    /// The titles with something new, newest chapter first.
    private var allUpdatedEntries: [LibraryEntry] {
        store.library
            .filter { !store.newChapters(for: $0.manga).isEmpty }
            .sorted { left, right in
                let leftDate = store.newChapters(for: left.manga).first?.dateUpload ?? .distantPast
                let rightDate = store.newChapters(for: right.manga).first?.dateUpload ?? .distantPast
                return leftDate > rightDate
            }
    }

    /// The updated titles the search field leaves.
    private var updatedEntries: [LibraryEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return allUpdatedEntries }
        return allUpdatedEntries.filter { entry in
            entry.manga.title.localizedCaseInsensitiveContains(trimmed)
                || store.newChapters(for: entry.manga).contains {
                    $0.name.localizedCaseInsensitiveContains(trimmed)
                }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if showsSectionPicker {
                    Picker("Section", selection: $section) {
                        Text("Library").tag(LibrarySection.shelf)
                        Text(updatesLabel).tag(LibrarySection.updates)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .padding(.horizontal, Space.edge)
                    .padding(.top, Space.snug)
                }

                if section == .shelf {
                    if showsKindPicker {
                        Picker("Type", selection: $kind) {
                            ForEach(LibraryKind.allCases) { option in
                                Text(option.title).tag(option)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .padding(.horizontal, Space.edge)
                        .padding(.top, showsSectionPicker ? Space.tight : Space.snug)
                        .onChange(of: kind) { _, _ in
                            if isSelecting { selection = [] }
                        }
                    }

                    if !store.library.isEmpty || !store.categories.isEmpty {
                        CategoryBar(selection: $selectedCategory) {
                            showsCategories = true
                        }
                    }

                    shelf
                } else {
                    updates
                }
            }
            .sheet(isPresented: $showsBrowse) {
                BrowseView(showsCloseButton: true)
            }
            .navigationTitle(isSelecting ? "\(selection.count) selected" : (section == .updates && !showsSectionPicker ? "Updates" : "Library"))
            .searchable(text: $query, prompt: section == .updates && !showsSectionPicker ? "Search updates" : "Search library")
            .toolbar {
                if isSelecting {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Done") {
                            isSelecting = false
                            selection = []
                        }
                    }

                    ToolbarItem(placement: .topBarTrailing) {
                        Button(allVisibleSelected ? "Clear" : "Select all") {
                            if allVisibleSelected {
                                selection.subtract(entries.map(\.id))
                            } else {
                                selection.formUnion(entries.map(\.id))
                            }
                        }
                    }

                    ToolbarItemGroup(placement: .bottomBar) {
                        Button {
                            filingSelection = selection
                        } label: {
                            Label("Categories", systemImage: "square.stack")
                        }
                        .disabled(selection.isEmpty)

                        Spacer()

                        Button(role: .destructive) {
                            removalRequest = .selection(selection)
                        } label: {
                            Label("Remove", systemImage: "trash")
                        }
                        .disabled(selection.isEmpty)
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            Task {
                                await store.checkForUpdates()
                                if store.newChapterCount > 0, showsSectionPicker { section = .updates }
                            }
                        } label: {
                            if store.isCheckingUpdates {
                                ProgressView()
                            } else {
                                Label("Check for new chapters", systemImage: "arrow.triangle.2.circlepath")
                            }
                        }
                        .disabled(store.isCheckingUpdates || store.library.isEmpty)
                    }

                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            Picker("Sort", selection: librarySort) {
                                ForEach(LibrarySort.allCases) { sort in
                                    Text(sort.title).tag(sort)
                                }
                            }

                            Picker("Show", selection: libraryFilter) {
                                ForEach(LibraryFilter.allCases) { filter in
                                    Text(filter.title).tag(filter)
                                }
                            }

                            Picker("Layout", selection: libraryDisplay) {
                                ForEach(LibraryDisplayMode.allCases) { mode in
                                    Label(mode.title, systemImage: mode.symbol).tag(mode)
                                }
                            }

                            Divider()

                            Button("Select titles", systemImage: "checkmark.circle") {
                                isSelecting = true
                                selection = []
                            }
                            .disabled(section == .updates)
                        } label: {
                            Label(
                                "Sort and filter",
                                systemImage: store.settings.libraryFilter == .all
                                    ? "line.3.horizontal.decrease.circle"
                                    : "line.3.horizontal.decrease.circle.fill"
                            )
                        }
                        .disabled(section == .updates)
                    }
                }
            }
            .navigationDestination(for: Manga.self) { manga in
                MangaDetailView(manga: manga)
            }
            .task { resort() }
            .onAppear {
                if !showsSectionPicker { section = initialSection }
            }
            .onChange(of: showsSectionPicker) { _, shows in
                if !shows { section = initialSection }
            }
            .onChange(of: store.library) { resort() }
            .onChange(of: store.settings.librarySort) { resort() }
            .onChange(of: section) { _, newSection in
                // Selection belongs to the shelf: leaving it leaves the picks behind.
                if newSection != .shelf, isSelecting {
                    isSelecting = false
                    selection = []
                }
            }
            .onChange(of: store.selectedTab) { _, tab in
                // Back on the shelf: the order may follow what was read last.
                if tab == .library { resort() }
            }
            .navigationDestination(isPresented: $showsCategories) {
                CategoriesView()
            }
            .onChange(of: store.categories) { _, categories in
                // A category that has been deleted should not stay the shelf being shown.
                if let selectedCategory, !categories.contains(where: { $0.id == selectedCategory }) {
                    self.selectedCategory = nil
                }
            }
            .fullScreenCover(item: $reading, onDismiss: { resort() }) { request in
                if store.source(id: request.manga.sourceID)?.kind == .anime {
                    AnimePlayerView(manga: request.manga, episode: request.chapter)
                } else {
                    ReaderView(manga: request.manga, chapter: request.chapter)
                }
            }
            .sheet(item: Binding(
                get: { filingSelection.map(SelectionBox.init) },
                set: { newValue in filingSelection = newValue?.ids }
            )) { box in
                CategoryPickerView(mangas: selectedMangas(ids: box.ids))
            }
            .confirmationDialog(
                removalRequest?.title ?? "Remove from library?",
                isPresented: Binding(
                    get: { removalRequest != nil },
                    set: { newValue in if !newValue { removalRequest = nil } }
                ),
                titleVisibility: .visible,
                presenting: removalRequest
            ) { request in
                Button("Remove", role: .destructive) {
                    confirmRemoval(request)
                }
                Button("Cancel", role: .cancel) {
                    removalRequest = nil
                }
            } message: { request in
                Text(request.message)
            }
        }
    }

    private var selectedMangas: [Manga] {
        store.library.map(\.manga).filter { selection.contains($0.id) }
    }

    private func selectedMangas(ids: Set<String>) -> [Manga] {
        store.library.map(\.manga).filter { ids.contains($0.id) }
    }

    private func confirmRemoval(_ request: RemovalRequest) {
        switch request {
        case .single(let manga):
            store.removeFromLibrary(manga)
        case .selection(let ids):
            for manga in selectedMangas(ids: ids) {
                store.removeFromLibrary(manga)
            }
            selection = []
            isSelecting = false
        }
        removalRequest = nil
    }

    private var allVisibleSelected: Bool {
        !entries.isEmpty && entries.allSatisfy { selection.contains($0.id) }
    }

    private func toggleSelection(_ id: String) {
        if selection.contains(id) {
            selection.remove(id)
        } else {
            selection.insert(id)
        }
    }

    private var updatesLabel: String {
        let count = store.newChapterCount
        return count == 0 ? "Updates" : "Updates \(count)"
    }

    private var librarySort: Binding<LibrarySort> {
        Binding(
            get: { store.settings.librarySort },
            set: { value in store.settings.librarySort = value }
        )
    }

    private var libraryFilter: Binding<LibraryFilter> {
        Binding(
            get: { store.settings.libraryFilter },
            set: { value in store.settings.libraryFilter = value }
        )
    }

    private var libraryDisplay: Binding<LibraryDisplayMode> {
        Binding(
            get: { store.settings.libraryDisplay },
            set: { value in store.settings.libraryDisplay = value }
        )
    }

    // MARK: - Shelf

    @ViewBuilder
    private var shelf: some View {
        if !store.isLoaded {
            CoverPlaceholders()
        } else if store.library.isEmpty {
            emptyState
        } else if entries.isEmpty {
            filteredEmptyState
        } else if store.settings.libraryDisplay == .list {
            List {
                ForEach(entries) { entry in
                    libraryRow(entry)
                }
            }
            .listStyle(.plain)
            .refreshable { await store.checkForUpdates() }
        } else {
            MangaGrid(columns: gridColumns) {
                ForEach(entries) { entry in
                    libraryGridCell(entry)
                }
            }
            .refreshable { await store.checkForUpdates() }
        }
    }

    /// The cover grid's columns, following the appearance layout in settings.
    private var gridColumns: [GridItem] {
        switch store.settings.aidoku.appearanceLayout {
        case .standard:
            return Grid.columns
        case .compact:
            return [
                GridItem(
                    .adaptive(minimum: 78, maximum: 150),
                    spacing: Space.snug,
                    alignment: .top
                )
            ]
        case .custom:
            let rows = verticalSizeClass == .compact
                ? store.settings.aidoku.customLandscapeRows
                : store.settings.aidoku.customPortraitRows
            let count = max(1, min(rows, 15))
            return Array(
                repeating: GridItem(.flexible(), spacing: Space.snug, alignment: .top),
                count: count
            )
        }
    }

    @ViewBuilder
    private func libraryGridCell(_ entry: LibraryEntry) -> some View {
        if isSelecting {
            Button {
                toggleSelection(entry.manga.id)
            } label: {
                LibraryCell(
                    entry: entry,
                    isSelected: selection.contains(entry.manga.id),
                    isSelecting: true
                )
            }
            .buttonStyle(PressedButtonStyle())
        } else if store.settings.aidoku.opensReaderView,
                  let last = store.history.first(where: { $0.manga.id == entry.manga.id }) {
            Button {
                reading = ReadingRequest(manga: entry.manga, chapter: last.chapter)
            } label: {
                LibraryCell(entry: entry)
            }
            .buttonStyle(PressedButtonStyle())
            .contextMenu {
                libraryActions(entry)
            }
        } else {
            NavigationLink(value: entry.manga) {
                LibraryCell(entry: entry)
            }
            .buttonStyle(PressedButtonStyle())
            .contextMenu {
                libraryActions(entry)
            }
        }
    }

    @ViewBuilder
    private func libraryRow(_ entry: LibraryEntry) -> some View {
        if isSelecting {
            Button {
                toggleSelection(entry.manga.id)
            } label: {
                LibraryListCell(
                    entry: entry,
                    isSelected: selection.contains(entry.manga.id),
                    isSelecting: true
                )
            }
            .buttonStyle(PressedButtonStyle())
        } else if store.settings.aidoku.opensReaderView,
                  let last = store.history.first(where: { $0.manga.id == entry.manga.id }) {
            Button {
                reading = ReadingRequest(manga: entry.manga, chapter: last.chapter)
            } label: {
                LibraryListCell(entry: entry)
            }
            .buttonStyle(PressedButtonStyle())
            .contextMenu {
                libraryActions(entry)
            }
        } else {
            NavigationLink(value: entry.manga) {
                LibraryListCell(entry: entry)
            }
            .buttonStyle(PressedButtonStyle())
            .contextMenu {
                libraryActions(entry)
            }
        }
    }

    @ViewBuilder
    private func libraryActions(_ entry: LibraryEntry) -> some View {
        // Straight back to the page it was left on, without the title page
        // in between: the history holds the chapter that was open.
        if let last = store.history.first(where: { $0.manga.id == entry.manga.id }) {
            let isAnime = store.source(id: entry.manga.sourceID)?.kind == .anime
            Button(isAnime ? "Continue watching" : "Continue reading", systemImage: isAnime ? "play" : "book") {
                reading = ReadingRequest(manga: entry.manga, chapter: last.chapter)
            }
        }

        Button("Select titles", systemImage: "checkmark.circle") {
            isSelecting = true
            selection = [entry.manga.id]
        }
        let isPinned = entry.pinned == true
        Button(isPinned ? "Unpin from top" : "Pin to top", systemImage: isPinned ? "pin.slash" : "pin") {
            store.setPinned(!isPinned, for: entry.manga)
        }
        Button("Remove from library", systemImage: "trash", role: .destructive) {
            removalRequest = .single(entry.manga)
        }
    }

    /// A filter or a search that leaves nothing: say which, and offer the way back.
    private var filteredEmptyState: some View {
        ContentUnavailableView {
            Label(
                store.settings.libraryFilter == .all
                    ? (selectedCategory == nil ? "Nothing matches" : "This category is empty")
                    : "Nothing here",
                systemImage: "line.3.horizontal.decrease.circle"
            )
        } description: {
            if let selectedCategory,
               let category = store.categories.first(where: { $0.id == selectedCategory }) {
                Text("No title is filed under “\(category.name)” with this filter. Pick titles, then choose Categories to file them.")
            } else if store.settings.libraryFilter == .all {
                Text("No title matches that search.")
            } else {
                Text("No title matches \(store.settings.libraryFilter.title.lowercased()).")
            }
        } actions: {
            let hasSearch = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasCategory = selectedCategory != nil
            let hasFilter = store.settings.libraryFilter != .all

            if hasSearch {
                Button("Clear search") { query = "" }
                    .buttonStyle(.borderedProminent)
            } else if hasCategory {
                Button("Show all categories") { selectedCategory = nil }
                    .buttonStyle(.borderedProminent)
            } else if hasFilter {
                Button("Show all titles") {
                    store.settings.libraryFilter = .all
                }
                .buttonStyle(.borderedProminent)
            }

            if hasSearch && hasCategory {
                Button("Show all categories") { selectedCategory = nil }
                    .buttonStyle(.bordered)
            }
            if hasFilter && (hasSearch || hasCategory) {
                Button("Show all titles") {
                    store.settings.libraryFilter = .all
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Your library is empty", systemImage: "books.vertical")
        } description: {
            Text("Add titles from Browse.")
        } actions: {
            Button("Browse sources") {
                if AppTab.normalized(store.settings.tabs).contains(.browse) {
                    store.selectedTab = .browse
                } else {
                    showsBrowse = true
                }
            }
            .buttonStyle(.borderedProminent)
        }
    }

    // MARK: - Updates

    @ViewBuilder
    private var updates: some View {
        if store.isCheckingUpdates && store.newChapterCount == 0 {
            VStack(spacing: Space.snug) {
                ProgressView()
                Text("Checking \(store.updateProgress) of \(store.updateTotal)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if allUpdatedEntries.isEmpty {
            ContentUnavailableView {
                Label("No new chapters", systemImage: "checkmark.circle")
            } description: {
                Text(lastCheckText)
            } actions: {
                Button("Check now") {
                    Task { await store.checkForUpdates() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isCheckingUpdates)
            }
        } else if updatedEntries.isEmpty {
            ContentUnavailableView {
                Label("Nothing matches", systemImage: "magnifyingglass")
            } description: {
                Text("No new chapter matches that search.")
            } actions: {
                Button("Clear search") { query = "" }
                    .buttonStyle(.borderedProminent)
            }
        } else {
            List {
                if store.isCheckingUpdates {
                    Section {
                        HStack(spacing: Space.snug) {
                            ProgressView()
                            Text("Checking \(store.updateProgress) of \(store.updateTotal)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                ForEach(updatedEntries) { entry in
                    Section {
                        ForEach(store.newChapters(for: entry.manga)) { chapter in
                            Button {
                                open(chapter, in: entry.manga)
                            } label: {
                                updateRow(chapter, manga: entry.manga)
                            }
                            .buttonStyle(PressedButtonStyle())
                        }
                    } header: {
                        Text(entry.manga.title)
                    }
                }
            }
            .listStyle(.insetGrouped)
        }
    }

    private func updateRow(_ chapter: Chapter, manga: Manga) -> some View {
        HStack(spacing: Space.snug) {
            MangaCover(manga: manga, source: store.source(id: manga.sourceID))
                .frame(width: 36)

            VStack(alignment: .leading, spacing: 2) {
                Text(chapter.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(chapter.dateUpload.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if let scanlator = chapter.scanlator, !scanlator.isEmpty {
                Text(scanlator)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(chapter.name), \(manga.title)")
    }

    private var lastCheckText: String {
        guard let last = store.lastUpdateCheck else {
            return "Check the library for chapters added since you last looked."
        }
        return "Last checked \(last.formatted(date: .abbreviated, time: .shortened))."
    }

    private func open(_ chapter: Chapter, in manga: Manga) {
        store.clearUpdate(chapter, for: manga)
        reading = ReadingRequest(manga: manga, chapter: chapter)
    }
}

enum LibrarySection {
    case shelf
    case updates
}

/// The two kinds of title a library can hold, for the Manga / Anime switch.
private enum LibraryKind: String, CaseIterable, Identifiable {
    case manga
    case anime

    var id: String { rawValue }

    var title: String {
        switch self {
        case .manga: return "Manga"
        case .anime: return "Anime"
        }
    }
}

/// The Updates screen when Updates is a tab of its own.
struct UpdatesView: View {
    var body: some View {
        LibraryView(initialSection: .updates, showsSectionPicker: false)
    }
}

/// A set of picked titles, for the sheet that files them.
private struct SelectionBox: Identifiable {
    let ids: Set<String>

    var id: String { ids.sorted().joined(separator: "|") }
}

/// Titles waiting for confirmation before leaving the library.
private enum RemovalRequest: Identifiable {
    case single(Manga)
    case selection(Set<String>)

    var id: String {
        switch self {
        case .single(let manga): return "single|\(manga.id)"
        case .selection(let ids): return "selection|\(ids.sorted().joined(separator: "|"))"
        }
    }

    var title: String {
        switch self {
        case .single: return "Remove from library?"
        case .selection(let ids): return ids.count == 1 ? "Remove 1 title from library?" : "Remove \(ids.count) titles from library?"
        }
    }

    var message: String {
        switch self {
        case .single: return "Reading progress and new chapter alerts for this title will be cleared."
        case .selection: return "Reading progress and new chapter alerts for these titles will be cleared."
        }
    }
}

/// A chapter to open in the reader, with the title it belongs to.
private struct ReadingRequest: Identifiable {
    let manga: Manga
    let chapter: Chapter

    var id: String { chapter.id }
}

private struct LibraryCell: View {
    let entry: LibraryEntry
    var isSelected: Bool = false
    var isSelecting: Bool = false

    @Environment(AppStore.self) private var store
    @State private var cachedChapters: [Chapter] = []

    var body: some View {
        SourceCoverCell(manga: entry.manga, source: store.source(id: entry.manga.sourceID))
            .overlay {
                if isSelecting {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(Color.black.opacity(isSelected ? 0 : 0.5))
                }
            }
            .overlay(alignment: .topLeading) {
                if !isSelecting {
                    LibraryBadges(unread: unreadBadge, downloaded: downloadedBadge)
                        .padding(5)
                }
            }
            .overlay(alignment: .topTrailing) {
                if entry.pinned == true, !isSelecting {
                    Image(systemName: "bookmark.fill")
                        .font(.title3)
                        .foregroundStyle(.tint)
                        .padding(.top, 4)
                        .padding(.trailing, 8)
                        .accessibilityHidden(true)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(
                            isSelected ? Color.white : Color.white.opacity(0.85),
                            isSelected ? Color.accentColor : Color.black.opacity(0.3)
                        )
                        .padding(8)
                        .accessibilityHidden(true)
                }
            }
            .task(id: "\(entry.manga.id)|\(entry.chapterCount ?? -1)|\(entry.unreadCount ?? -1)") {
                if let cached = await store.chaptersCache.entry(for: entry.manga.id), !cached.chapters.isEmpty {
                    cachedChapters = cached.chapters
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var unread: Int? {
        if !cachedChapters.isEmpty {
            return cachedChapters.reduce(0) { $0 + (store.isRead($1) ? 0 : 1) }
        }
        return entry.unreadCount
    }

    private var unreadBadge: Int {
        store.settings.aidoku.unreadChapterBadges ? max(unread ?? 0, 0) : 0
    }

    private var downloadedBadge: Int {
        store.settings.aidoku.downloadedChapterBadges
            ? store.downloads.entries(for: entry.manga.id).count
            : 0
    }

    private var accessibilityText: String {
        var parts = [entry.manga.title]
        if entry.pinned == true { parts.append("Pinned") }
        let unread = unreadBadge
        if unread == 1 { parts.append("1 unread chapter") } else if unread > 1 { parts.append("\(unread) unread chapters") }
        let downloaded = downloadedBadge
        if downloaded == 1 { parts.append("1 downloaded chapter") } else if downloaded > 1 { parts.append("\(downloaded) downloaded chapters") }
        return parts.joined(separator: ", ")
    }
}

/// A title in the library's list: its cover, title, author and tags, with the unread and
/// downloaded counts at the right, laid out the way Aidoku lists its library.
private struct LibraryListCell: View {
    let entry: LibraryEntry
    var isSelected: Bool = false
    var isSelecting: Bool = false

    @Environment(AppStore.self) private var store
    @State private var cachedChapters: [Chapter] = []

    var body: some View {
        let manga = entry.manga
        return HStack(spacing: Space.snug) {
            if isSelecting {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(
                        isSelected ? Color.white : Color.secondary,
                        isSelected ? Color.accentColor : Color.clear
                    )
                    .accessibilityHidden(true)
            }

            MangaCover(manga: manga, source: store.source(id: manga.sourceID), cornerRadius: 5)
                .frame(width: 66)
                .opacity(isSelecting && !isSelected ? 0.5 : 1)
                .overlay(alignment: .topTrailing) {
                    if entry.pinned == true, !isSelecting {
                        Image(systemName: "bookmark.fill")
                            .font(.title3)
                            .foregroundStyle(.tint)
                            .padding(.top, 2)
                            .padding(.trailing, 6)
                            .accessibilityHidden(true)
                    }
                }

            VStack(alignment: .leading, spacing: 4) {
                Text(manga.title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if !manga.author.isEmpty {
                    Text(manga.author)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if !manga.genres.isEmpty {
                    tagRow(manga.genres)
                }
            }

            Spacer(minLength: Space.tight)

            if !isSelecting {
                LibraryBadges(unread: unreadBadge, downloaded: downloadedBadge)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .task(id: "\(entry.manga.id)|\(entry.chapterCount ?? -1)|\(entry.unreadCount ?? -1)") {
            if let cached = await store.chaptersCache.entry(for: entry.manga.id), !cached.chapters.isEmpty {
                cachedChapters = cached.chapters
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private func tagRow(_ tags: [String]) -> some View {
        let uniqueTags = tags.reduce(into: [String]()) { result, tag in
            if result.count < 12, !result.contains(tag) { result.append(tag) }
        }
        return ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(uniqueTags, id: \.self) { tag in
                    Text(tag)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Color(uiColor: .tertiarySystemFill),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var unread: Int? {
        if !cachedChapters.isEmpty {
            return cachedChapters.reduce(0) { $0 + (store.isRead($1) ? 0 : 1) }
        }
        return entry.unreadCount
    }

    private var unreadBadge: Int {
        store.settings.aidoku.unreadChapterBadges ? max(unread ?? 0, 0) : 0
    }

    private var downloadedBadge: Int {
        store.settings.aidoku.downloadedChapterBadges
            ? store.downloads.entries(for: entry.manga.id).count
            : 0
    }

    private var accessibilityText: String {
        var parts = [entry.manga.title]
        if !entry.manga.author.isEmpty { parts.append(entry.manga.author) }
        if entry.pinned == true { parts.append("Pinned") }
        let unread = unreadBadge
        if unread == 1 { parts.append("1 unread chapter") } else if unread > 1 { parts.append("\(unread) unread chapters") }
        let downloaded = downloadedBadge
        if downloaded == 1 { parts.append("1 downloaded chapter") } else if downloaded > 1 { parts.append("\(downloaded) downloaded chapters") }
        return parts.joined(separator: ", ")
    }
}

/// The unread and downloaded counts a library cover or row shows, as the small joined chips
/// Aidoku draws on its library cells.
private struct LibraryBadges: View {
    let unread: Int
    let downloaded: Int

    var body: some View {
        if unread > 0 || downloaded > 0 {
            HStack(spacing: 0) {
                if unread > 0 {
                    chip(unread, color: .accentColor)
                }
                if downloaded > 0 {
                    chip(downloaded, color: .indigo)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityHidden(true)
        }
    }

    private func chip(_ value: Int, color: Color) -> some View {
        Text("\(value)")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 5)
            .frame(height: 20)
            .background(color)
    }
}
