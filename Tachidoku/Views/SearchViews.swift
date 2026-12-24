//
//  SearchViews.swift
//  Yomu
//
//  Two ways into a source's catalogue that Mihon has and a grid alone does not:
//  one query across every source at once, and a tag that opens a search for
//  itself in the source it came from.
//

import SwiftUI

// MARK: - Routes

/// A tag tapped on a title page: the same search, narrowed to the source it came from.
struct TagSearch: Hashable, Identifiable {
    let sourceID: String
    var subSourceID: String?
    let tag: String

    var id: String { "\(sourceID)|\(subSourceID ?? "-")|\(tag)" }
}

// MARK: - Searching

/// One place a search goes: a source, or one extension inside a source that holds several.
struct SearchTarget: Identifiable {
    let id: String
    let name: String
    let source: any MangaSource
    let subSourceID: String?

    func search(_ query: String) async throws -> [Manga] {
        if let subSourceID {
            return try await source.search(query, in: subSourceID)
        }
        return try await source.search(query)
    }
}

/// What one target answered, or why it couldn't.
struct SearchOutcome: Identifiable {
    var id: String { target.id }

    let target: SearchTarget
    let mangas: [Manga]
    let error: String?
}

/// Runs one target's search without touching the screen's state.
nonisolated enum SourceSearch {
    static func perform(_ target: SearchTarget, query: String) async -> SearchOutcome {
        do {
            return SearchOutcome(target: target, mangas: try await target.search(query), error: nil)
        } catch {
            return SearchOutcome(target: target, mangas: [], error: error.localizedDescription)
        }
    }

    /// A source's targets: the source itself, or each of its extensions when it holds several.
    static func targets(for source: any MangaSource) async -> [SearchTarget] {
        let subs = (try? await source.subSources()) ?? []

        guard !subs.isEmpty else {
            return [SearchTarget(id: source.id, name: source.name, source: source, subSourceID: nil)]
        }

        return subs.map { sub in
            SearchTarget(
                id: "\(source.id)|\(sub.id)",
                name: sub.name,
                source: source,
                subSourceID: sub.id
            )
        }
    }
}

// MARK: - A result row

struct SearchResultRow: View {
    let manga: Manga
    let sourceName: String

    @Environment(AppStore.self) private var store

    var body: some View {
        HStack(spacing: 12) {
            MangaCover(manga: manga, source: store.source(id: manga.sourceID))
                .frame(width: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text(manga.title)
                    .font(.system(size: 15, weight: .semibold, design: .serif))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(manga.author.isEmpty ? sourceName : "\(manga.author) · \(sourceName)")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
    }
}

// MARK: - Every source at once

struct GlobalSearchView: View {
    @Environment(AppStore.self) private var store

    @State private var query = ""
    @State private var targets: [SearchTarget] = []
    @State private var groups: [SearchOutcome] = []
    @State private var finished = 0
    @State private var isSearching = false
    @State private var didSearch = false
    @State private var searchTask: Task<Void, Never>?
    @State private var searchGeneration = 0

    var body: some View {
        Group {
            if !didSearch {
                if store.recentSearches.isEmpty {
                    ScrollView {
                        EmptyStateView(
                            icon: "magnifyingglass",
                            title: "Search every source",
                            message: "Type a title and press Search: the query goes to every source at once."
                        )
                        .padding(.top, 60)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    recentSearchesList
                }
            } else if groups.isEmpty && !isSearching {
                ScrollView {
                    EmptyStateView(
                        icon: "magnifyingglass",
                        title: "Nothing found",
                        message: "No source matched “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”."
                    )
                    .padding(.top, 60)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                results
            }
        }
        .background(ScreenBackground())
        .navigationTitle("All sources")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search every source")
        .onSubmit(of: .search) {
            startSearch()
        }
        .navigationDestination(for: Manga.self) { manga in
            MangaDetailView(manga: manga)
        }
        .onChange(of: query) { _, newValue in
            if newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                searchTask?.cancel()
                searchTask = nil
                isSearching = false
                didSearch = false
                groups = []
                finished = 0
            }
        }
        .onDisappear {
            searchTask?.cancel()
            searchTask = nil
            if isSearching { isSearching = false }
        }
        .task {
            if targets.isEmpty { targets = await allTargets() }
        }
    }

    private var recentSearchesList: some View {
        List {
            Section {
                ForEach(store.recentSearches, id: \.self) { search in
                    Button {
                        pick(search)
                    } label: {
                        HStack(spacing: 12) {
                            IconBadge(systemName: "clock.arrow.circlepath", size: 32)
                            Text(search)
                                .font(.system(size: 15, weight: .medium, design: .serif))
                                .foregroundStyle(Palette.ink)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            RowChevron()
                        }
                        .padding(.vertical, 3)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressedButtonStyle())
                    .listRowBackground(Palette.surface)
                    .listRowSeparatorTint(Palette.hairline)
                    .swipeActions(edge: .trailing) {
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            store.removeRecentSearch(search)
                        }
                    }
                    .contextMenu {
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            store.removeRecentSearch(search)
                        }
                    }
                }
            } header: {
                Text("Recent searches")
                    .font(TypeScale.eyebrow)
                    .tracking(1.2)
                    .foregroundStyle(Palette.muted)
                    .textCase(nil)
            }
        }
        .listStyle(.insetGrouped)
        .paperListBackground()
    }

    private var results: some View {
        List {
            if isSearching {
                Section {
                    HStack(spacing: Space.snug) {
                        ProgressView()
                            .tint(Palette.accent)
                        Text("Searched \(finished) of \(targets.count) sources")
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    }
                    .listRowBackground(Palette.surface)
                }
            }

            ForEach(groups) { group in
                Section {
                    if group.mangas.isEmpty {
                        Text(group.error ?? "Nothing found")
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                            .listRowBackground(Palette.surface)
                    } else {
                        ForEach(group.mangas) { manga in
                            NavigationLink(value: manga) {
                                SearchResultRow(manga: manga, sourceName: group.target.name)
                            }
                            .listRowBackground(Palette.surface)
                            .listRowSeparatorTint(Palette.hairline)
                        }
                    }
                } header: {
                    HStack {
                        Text(group.target.name)
                            .font(TypeScale.eyebrow)
                            .tracking(1.2)
                            .foregroundStyle(Palette.muted)
                            .textCase(nil)
                        Spacer()
                        if !group.mangas.isEmpty {
                            Text("\(group.mangas.count)")
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(Palette.accent)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .paperListBackground()
    }

    private func allTargets() async -> [SearchTarget] {
        var items: [SearchTarget] = []
        for summary in store.sourceSummaries {
            guard let source = store.source(id: summary.id) else { continue }
            items.append(contentsOf: await SourceSearch.targets(for: source))
        }
        return items
    }

    /// One source per runtime worker at a time, results shown as each one answers, in source order.
    /// A newer search cancels the one before it, and a cancelled answer never lands.
    private func startSearch(_ text: String? = nil) {
        let trimmed = (text ?? query).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if query != trimmed { query = trimmed }
        store.recordSearch(trimmed)
        searchTask?.cancel()
        searchGeneration += 1
        let generation = searchGeneration
        searchTask = Task {
            await run(query: trimmed, generation: generation)
        }
    }

    private func pick(_ search: String) {
        startSearch(search)
    }

    private func run(query trimmed: String, generation: Int) async {
        if targets.isEmpty { targets = await allTargets() }
        let all = targets
        guard !all.isEmpty, generation == searchGeneration else { return }

        didSearch = true
        isSearching = true
        finished = 0
        groups = []

        await withTaskGroup(of: (Int, SearchOutcome).self) { group in
            var next = 0
            let width = ExtensionRuntime.workerCount

            while next < min(width, all.count) {
                let index = next
                let target = all[index]
                next += 1
                group.addTask { (index, await SourceSearch.perform(target, query: trimmed)) }
            }

            var collected: [(Int, SearchOutcome)] = []
            for await (index, outcome) in group {
                guard !Task.isCancelled, generation == searchGeneration else { return }
                finished += 1
                collected.append((index, outcome))
                collected.sort { $0.0 < $1.0 }
                groups = collected
                    .map(\.1)
                    .filter { !$0.mangas.isEmpty || $0.error != nil }

                if next < all.count {
                    let nextIndex = next
                    let target = all[nextIndex]
                    next += 1
                    group.addTask { (nextIndex, await SourceSearch.perform(target, query: trimmed)) }
                }
            }
        }

        guard generation == searchGeneration else { return }
        isSearching = false
    }
}

// MARK: - One tag

struct TagSearchView: View {
    let sourceID: String
    var subSourceID: String?
    let tag: String

    @Environment(AppStore.self) private var store

    @State private var query: String
    @State private var mangas: [Manga] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    init(sourceID: String, subSourceID: String? = nil, tag: String) {
        self.sourceID = sourceID
        self.subSourceID = subSourceID
        self.tag = tag
        _query = State(initialValue: tag)
    }

    private var source: (any MangaSource)? { store.source(id: sourceID) }

    var body: some View {
        Group {
            if source == nil {
                ScrollView {
                    EmptyStateView(
                        icon: "tray",
                        title: "Source unavailable",
                        message: "The extension that provided this source is not installed anymore."
                    )
                    .padding(.top, 60)
                }
            } else if let errorMessage {
                ScrollView {
                    EmptyStateView(
                        icon: "exclamationmark.triangle",
                        title: "The search failed",
                        message: errorMessage,
                        actionTitle: "Try again",
                        action: { Task { await run() } }
                    )
                    .padding(.top, 60)
                }
            } else if mangas.isEmpty {
                if isLoading {
                    ProgressView()
                        .tint(Palette.accent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        EmptyStateView(
                            icon: "magnifyingglass",
                            title: "Nothing found",
                            message: query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "Search \(source?.name ?? "this source") for a title."
                                : "No title in this source carries the tag “\(tag)”."
                        )
                        .padding(.top, 60)
                    }
                }
            } else {
                List {
                    Section {
                        ForEach(mangas) { manga in
                            NavigationLink(value: manga) {
                                SearchResultRow(manga: manga, sourceName: source?.name ?? "")
                            }
                            .listRowBackground(Palette.surface)
                            .listRowSeparatorTint(Palette.hairline)
                        }
                    } footer: {
                        Text("\(mangas.count) titles tagged “\(tag)”.")
                            .foregroundStyle(Palette.subtle)
                    }
                }
                .listStyle(.insetGrouped)
                .paperListBackground()
            }
        }
        .background(ScreenBackground())
        .navigationTitle(tag)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search in \(source?.name ?? "source")")
        .navigationDestination(for: Manga.self) { manga in
            MangaDetailView(manga: manga)
        }
        .task(id: query) {
            // Typing shouldn't ask the source on every keystroke: wait for a pause first.
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try? await Task.sleep(for: .milliseconds(320))
            }
            guard !Task.isCancelled else { return }
            await run()
        }
    }

    private func run() async {
        guard let source else {
            isLoading = false
            return
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            mangas = []
            errorMessage = nil
            isLoading = false
            return
        }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let result: [Manga]
            if let subSourceID {
                result = try await source.search(trimmed, in: subSourceID)
            } else {
                result = try await source.search(trimmed)
            }
            guard !Task.isCancelled else { return }
            mangas = result
            errorMessage = nil
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }
}
