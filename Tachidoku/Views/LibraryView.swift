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

    private var entries: [LibraryEntry] {
        // Before the first sort has run (the first frame), the library is shown as it stands.
        let base = sorted.isEmpty ? store.library : sorted

        // One pass over the downloads, not one per title, when the offline filter is on.
        let offline = store.settings.libraryFilter == .offline
            ? Set(store.downloads.entries.map(\.mangaID))
            : []

        let filtered = base.filter { entry in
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
        } else {
            MangaGrid(columns: gridColumns) {
                ForEach(entries) { entry in
                    libraryGridCell(entry)
                }
            }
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
                LibraryCell(entry: entry, isSelected: selection.contains(entry.manga.id))
            }
            .buttonStyle(PressedButtonStyle())
        } else if store.settings.aidoku.opensReaderView,
                  let last = store.history.first(where: { $0.manga.id == entry.manga.id }) {
            Button {
                reading = ReadingRequest(manga: entry.manga, chapter: last.chapter)
            } label: {
                LibraryCell(entry: entry, isSelected: false)
            }
            .buttonStyle(PressedButtonStyle())
            .contextMenu {
                libraryActions(entry)
            }
        } else {
            NavigationLink(value: entry.manga) {
                LibraryCell(entry: entry, isSelected: false)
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
                LibraryListCell(entry: entry, isSelected: selection.contains(entry.manga.id))
            }
            .buttonStyle(PressedButtonStyle())
        } else if store.settings.aidoku.opensReaderView,
                  let last = store.history.first(where: { $0.manga.id == entry.manga.id }) {
            Button {
                reading = ReadingRequest(manga: entry.manga, chapter: last.chapter)
            } label: {
                LibraryListCell(entry: entry, isSelected: false)
            }
            .buttonStyle(PressedButtonStyle())
            .contextMenu {
                libraryActions(entry)
            }
        } else {
            NavigationLink(value: entry.manga) {
                LibraryListCell(entry: entry, isSelected: false)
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
                Text("No title is filed under “\(category.name)” with this filter. Pick titles and file them from the Categories action.")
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

    @Environment(AppStore.self) private var store

    var body: some View {
        MangaGridCell(
            manga: entry.manga,
            source: store.source(id: entry.manga.sourceID),
            subtitle: subtitle,
            progress: readingFraction
        )
        .overlay(alignment: .topLeading) {
            if entry.pinned == true {
                Image(systemName: "pin.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(5)
                    .background(.black.opacity(0.55), in: Circle())
                    .padding(6)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accentColor)
                    .padding(6)
                    .accessibilityLabel("Selected")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel([entry.pinned == true ? "Pinned" : nil, entry.manga.title, subtitle].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var readingFraction: Double? {
        guard let progress = store.readingProgress(for: entry.manga), progress.totalPages > 0 else {
            return nil
        }
        return Double(progress.pageIndex + 1) / Double(progress.totalPages)
    }

    private var subtitle: String? {
        let newChapters = store.settings.aidoku.unreadChapterBadges
            ? store.newChapters(for: entry.manga).count
            : 0
        if let progress = store.readingProgress(for: entry.manga), progress.totalPages > 0 {
            let page = "Page \(progress.pageIndex + 1) of \(progress.totalPages)"
            return newChapters > 0 ? "\(newChapters) new · \(page)" : page
        }
        if newChapters > 0 {
            return newChapters == 1 ? "1 new chapter" : "\(newChapters) new chapters"
        }
        return entry.manga.statusSubtitle
    }
}

/// A title in the library's compact list: its cover, name, how many chapters it has and
/// how many of them are still unread.
private struct LibraryListCell: View {
    let entry: LibraryEntry
    var isSelected: Bool = false

    @Environment(AppStore.self) private var store
    @State private var cachedChapters: [Chapter] = []

    var body: some View {
        HStack(spacing: Space.snug) {
            MangaCover(manga: entry.manga, source: store.source(id: entry.manga.sourceID))
                .frame(width: 40)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.manga.title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(countsLine)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
            }

            Spacer(minLength: Space.tight)

            if entry.pinned == true {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            }

            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accentColor)
                    .accessibilityLabel("Selected")
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        .task(id: "\(entry.manga.id)|\(entry.chapterCount ?? -1)|\(entry.unreadCount ?? -1)") {
            if let cached = await store.chaptersCache.entry(for: entry.manga.id), !cached.chapters.isEmpty {
                cachedChapters = cached.chapters
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel([entry.pinned == true ? "Pinned" : nil, entry.manga.title, countsLine].compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    private var chapterCount: Int? {
        if let stored = entry.chapterCount { return stored }
        return cachedChapters.isEmpty ? nil : cachedChapters.count
    }

    private var unreadCount: Int? {
        if !cachedChapters.isEmpty {
            return cachedChapters.reduce(0) { $0 + (store.isRead($1) ? 0 : 1) }
        }
        return entry.unreadCount
    }

    private var countsLine: String {
        let unreadText: String? = store.settings.aidoku.unreadChapterBadges
            ? unreadCount.map { unread in
                if unread == 0 { return "All read" }
                return unread == 1 ? "1 unread" : "\(unread) unread"
            }
            : nil

        if let count = chapterCount {
            let chapters = count == 1 ? "1 chapter" : "\(count) chapters"
            if let unreadText { return "\(chapters) · \(unreadText)" }
            return chapters
        }
        return unreadText ?? "Chapters not loaded"
    }
}
