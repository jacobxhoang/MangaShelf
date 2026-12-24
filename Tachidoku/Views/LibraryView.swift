//
//  LibraryView.swift
//  Yomu
//

import SwiftUI

struct LibraryView: View {
    @Environment(AppStore.self) private var store

    @State private var query = ""
    @State private var section: LibrarySection = .shelf
    @State private var reading: ReadingRequest?
    @State private var selectedCategory: String?
    @State private var showsCategories = false
    /// Titles picked in selection mode, by manga id.
    @State private var selection: Set<String> = []
    @State private var isSelecting = false
    @State private var filingSelection: Set<String>?

    /// Title names are compared the way Finder does, which is slow on a long shelf: the list is
    /// sorted when the library or the order changes, on a thread of its own, not on every redraw
    /// and never on the main thread.
    @State private var sorted: [LibraryEntry] = []
    @State private var sortTask: Task<Void, Never>?

    private func resort() {
        let order = store.settings.librarySort
        let library = store.library
        let progress = store.progress
        sortTask?.cancel()
        sortTask = Task {
            let sorted = await Task.detached(priority: .userInitiated) {
                library.sorted { left, right in
                    let leftPinned = left.pinned ?? false
                    let rightPinned = right.pinned ?? false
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
                EditorialSegmentedControl(
                    segments: [
                        EditorialSegment(value: LibrarySection.shelf, title: "Library", icon: "books.vertical"),
                        EditorialSegment(value: LibrarySection.updates, title: updatesLabel, icon: "bell"),
                    ],
                    selection: $section
                )
                .padding(.horizontal, Space.edge)
                .padding(.top, Space.tight)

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
            .background(ScreenBackground())
            .navigationTitle(isSelecting ? "\(selection.count) selected" : "Library")
            .searchable(text: $query, prompt: "Search library")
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
                            removeSelection()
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
                                if store.newChapterCount > 0 { section = .updates }
                            }
                        } label: {
                            if store.isCheckingUpdates {
                                ProgressView()
                                    .tint(Palette.accent)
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
        }
    }

    private var selectedMangas: [Manga] {
        store.library.map(\.manga).filter { selection.contains($0.id) }
    }

    private func selectedMangas(ids: Set<String>) -> [Manga] {
        store.library.map(\.manga).filter { ids.contains($0.id) }
    }

    private func removeSelection() {
        for manga in selectedMangas {
            store.removeFromLibrary(manga)
        }
        selection = []
        isSelecting = false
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
            set: { value in
                store.settings.librarySort = value
                store.save()
            }
        )
    }

    private var libraryFilter: Binding<LibraryFilter> {
        Binding(
            get: { store.settings.libraryFilter },
            set: { value in
                store.settings.libraryFilter = value
                store.save()
            }
        )
    }

    private var libraryDisplay: Binding<LibraryDisplayMode> {
        Binding(
            get: { store.settings.libraryDisplay },
            set: { value in
                store.settings.libraryDisplay = value
                store.save()
            }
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
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(entries) { entry in
                        libraryRow(entry)
                    }
                }
                .padding(.horizontal, Space.edge)
                .padding(.top, Space.tight)
                .padding(.bottom, Space.section)
            }
        } else {
            MangaGrid {
                ForEach(entries) { entry in
                    libraryGridCell(entry)
                }
            }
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
            store.removeFromLibrary(entry.manga)
        }
    }

    /// A filter or a search that leaves nothing: say which, and offer the way back.
    private var filteredEmptyState: some View {
        let hasSearch = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let filter = store.settings.libraryFilter
        let title: String
        let message: String
        if let selectedCategory,
           let category = store.categories.first(where: { $0.id == selectedCategory }) {
            title = "This category is empty"
            message = "No title is filed under “\(category.name)” with this filter. Pick titles and file them from the Categories action."
        } else if filter == .all {
            title = "Nothing matches"
            message = "No title matches that search."
        } else {
            title = "Nothing here"
            message = "No title matches \(filter.title.lowercased())."
        }

        var primaryTitle: String?
        var primaryAction: (() -> Void)?
        var secondaryTitle: String?
        var secondaryAction: (() -> Void)?
        if filter == .all {
            if hasSearch {
                primaryTitle = "Clear search"
                primaryAction = { query = "" }
            }
        } else {
            primaryTitle = "Show all titles"
            primaryAction = {
                store.settings.libraryFilter = .all
                store.save()
            }
            if hasSearch {
                secondaryTitle = "Clear search"
                secondaryAction = { query = "" }
            }
        }

        return ScrollView {
            EmptyStateView(
                icon: "line.3.horizontal.decrease.circle",
                title: title,
                message: message,
                actionTitle: primaryTitle,
                action: primaryAction,
                secondaryTitle: secondaryTitle,
                secondaryAction: secondaryAction
            )
            .padding(.top, 54)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var emptyState: some View {
        ScrollView {
            EmptyStateView(
                icon: "books.vertical",
                title: "Your library is empty",
                message: "Add titles from Browse and they will gather here, with your place in every one kept.",
                actionTitle: "Browse sources",
                action: { store.selectedTab = .browse }
            )
            .padding(.top, 54)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Updates

    @ViewBuilder
    private var updates: some View {
        if store.isCheckingUpdates && store.newChapterCount == 0 {
            VStack(spacing: Space.snug) {
                ProgressView()
                    .tint(Palette.accent)
                Text("Checking \(store.updateProgress) of \(store.updateTotal)")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if allUpdatedEntries.isEmpty {
            ScrollView {
                EmptyStateView(
                    icon: "checkmark.circle",
                    title: "No new chapters",
                    message: lastCheckText,
                    actionTitle: "Check now",
                    action: { Task { await store.checkForUpdates() } }
                )
                .padding(.top, 54)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if updatedEntries.isEmpty {
            ScrollView {
                EmptyStateView(
                    icon: "magnifyingglass",
                    title: "Nothing matches",
                    message: "No new chapter matches that search.",
                    actionTitle: "Clear search",
                    action: { query = "" }
                )
                .padding(.top, 54)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if store.isCheckingUpdates {
                        Panel(padding: 12) {
                            HStack(spacing: Space.snug) {
                                ProgressView()
                                    .tint(Palette.accent)
                                Text("Checking \(store.updateProgress) of \(store.updateTotal)")
                                    .font(.footnote)
                                    .foregroundStyle(Palette.muted)
                            }
                        }
                    }

                    ForEach(updatedEntries) { entry in
                        let newChapters = store.newChapters(for: entry.manga)
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 10) {
                                MangaCover(manga: entry.manga, source: store.source(id: entry.manga.sourceID))
                                    .frame(width: 30)

                                Text(entry.manga.title)
                                    .font(TypeScale.cardTitle)
                                    .foregroundStyle(Palette.ink)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)

                                Spacer(minLength: 0)

                                Text("\(newChapters.count)")
                                    .font(.caption.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(Palette.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Palette.accent.opacity(0.12), in: Capsule())
                            }

                            Panel(padding: 0, radius: 18) {
                                VStack(spacing: 0) {
                                    ForEach(Array(newChapters.enumerated()), id: \.element.id) { index, chapter in
                                        Button {
                                            open(chapter, in: entry.manga)
                                        } label: {
                                            updateRow(chapter, manga: entry.manga)
                                                .padding(.horizontal, 14)
                                        }
                                        .buttonStyle(PressedButtonStyle())

                                        if index < newChapters.count - 1 {
                                            RowDivider(inset: 14)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, Space.edge)
                .padding(.top, Space.snug)
                .padding(.bottom, Space.section)
            }
        }
    }

    private func updateRow(_ chapter: Chapter, manga: Manga) -> some View {
        HStack(spacing: Space.snug) {
            Circle()
                .fill(Palette.amber)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(chapter.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(chapter.dateUpload.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
            }

            Spacer(minLength: 0)

            if let scanlator = chapter.scanlator, !scanlator.isEmpty {
                Text(scanlator)
                    .font(.caption2)
                    .foregroundStyle(Palette.subtle)
                    .lineLimit(1)
            }

            RowChevron()
        }
        .padding(.vertical, 11)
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

private enum LibrarySection {
    case shelf
    case updates
}

/// A set of picked titles, for the sheet that files them.
private struct SelectionBox: Identifiable {
    let ids: Set<String>

    var id: String { ids.sorted().joined(separator: "|") }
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
                    .foregroundStyle(Palette.onAmber)
                    .padding(5)
                    .background(Palette.amber, in: Circle())
                    .padding(6)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topTrailing) {
            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Palette.onAmber, Palette.amber)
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
        let newChapters = store.newChapters(for: entry.manga).count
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
        HStack(spacing: 12) {
            MangaCover(manga: entry.manga, source: store.source(id: entry.manga.sourceID))
                .frame(width: 42)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.manga.title)
                    .font(.system(size: 15, weight: .semibold, design: .serif))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(countsLine)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }

            Spacer(minLength: Space.tight)

            if entry.pinned == true {
                Image(systemName: "pin.fill")
                    .font(.caption)
                    .foregroundStyle(Palette.accent)
                    .accessibilityHidden(true)
            }

            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Palette.onAmber, Palette.amber)
                    .accessibilityLabel("Selected")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(isSelected ? Palette.amber : Palette.hairline, lineWidth: isSelected ? 1.5 : 0.8)
        }
        .shadow(color: Color.black.opacity(0.05), radius: 8, x: 0, y: 3)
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
        let unreadText: String? = unreadCount.map { unread in
            if unread == 0 { return "All read" }
            return unread == 1 ? "1 unread" : "\(unread) unread"
        }

        if let count = chapterCount {
            let chapters = count == 1 ? "1 chapter" : "\(count) chapters"
            if let unreadText { return "\(chapters) · \(unreadText)" }
            return chapters
        }
        return unreadText ?? "Chapters not loaded"
    }
}
