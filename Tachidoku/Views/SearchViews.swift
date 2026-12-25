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

    func search(_ query: String, page: Int) async throws -> SourceListing {
        if let subSourceID {
            return try await source.search(query, in: subSourceID, page: page)
        }
        return try await source.search(query, filters: [], page: page)
    }
}

/// What one target answered, or why it couldn't.
struct SearchOutcome: Identifiable {
    var id: String { target.id }

    let target: SearchTarget
    var mangas: [Manga]
    var hasNextPage: Bool
    var nextPage: Int
    let error: String?
}

/// Runs one target's search without touching the screen's state.
nonisolated enum SourceSearch {
    static func perform(_ target: SearchTarget, query: String, page: Int = 1) async -> SearchOutcome {
        do {
            let listing = try await target.search(query, page: page)
            return SearchOutcome(
                target: target,
                mangas: listing.mangas,
                hasNextPage: listing.hasNextPage && !listing.mangas.isEmpty,
                nextPage: page + 1,
                error: nil
            )
        } catch {
            return SearchOutcome(
                target: target,
                mangas: [],
                hasNextPage: false,
                nextPage: page + 1,
                error: UserFacingError.message(for: error, fallback: "Couldn't search this source. Try again.")
            )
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
        HStack(spacing: Space.snug) {
            MangaCover(manga: manga, source: store.source(id: manga.sourceID))
                .frame(width: 42)

            VStack(alignment: .leading, spacing: 2) {
                Text(manga.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(manga.author.isEmpty ? sourceName : "\(manga.author) · \(sourceName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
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
    @State private var loadingMore: Set<String> = []
    @State private var loadMoreErrors: [String: String] = [:]

    /// How close to the end of a source's results the next page is asked for, so the titles
    /// below are there before the reader reaches them.
    private static let prefetchDistance = 16

    var body: some View {
        Group {
            if !didSearch {
                if store.recentSearches.isEmpty {
                    ContentUnavailableView {
                        Label("Search every source", systemImage: "magnifyingglass")
                    } description: {
                        Text("Type a title and press Search: the query goes to every source at once.")
                    }
                } else {
                    recentSearchesList
                }
            } else if groups.isEmpty && !isSearching {
                ContentUnavailableView {
                    Label("Nothing found", systemImage: "magnifyingglass")
                } description: {
                    Text("No source matched “\(query.trimmingCharacters(in: .whitespacesAndNewlines))”.")
                }
            } else {
                results
            }
        }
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
                        HStack(spacing: Space.snug) {
                            Image(systemName: "clock.arrow.circlepath")
                                .foregroundStyle(.secondary)
                            Text(search)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressedButtonStyle())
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
            }
        }
        .listStyle(.insetGrouped)
    }

    private var results: some View {
        List {
            if isSearching {
                Section {
                    HStack(spacing: Space.snug) {
                        ProgressView()
                        Text("Searched \(finished) of \(targets.count) sources")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            ForEach(groups) { group in
                Section {
                    if group.mangas.isEmpty {
                        Text(group.error ?? "Nothing found")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(group.mangas) { manga in
                            NavigationLink(value: manga) {
                                SearchResultRow(manga: manga, sourceName: group.target.name)
                            }
                            .onAppear {
                                guard group.hasNextPage, !loadingMore.contains(group.id),
                                      let index = group.mangas.firstIndex(where: { $0.id == manga.id }),
                                      index >= group.mangas.count - Self.prefetchDistance
                                else { return }
                                loadMore(group)
                            }
                        }
                        if let message = loadMoreErrors[group.id] {
                            Button {
                                loadMore(group)
                            } label: {
                                Text("Couldn't load more: \(message). Try again")
                                    .font(.footnote)
                                    .multilineTextAlignment(.leading)
                            }
                        } else if group.hasNextPage, !loadingMore.contains(group.id) {
                            Button("Load more") {
                                loadMore(group)
                            }
                            .font(.footnote.weight(.medium))
                        }
                    }
                } header: {
                    HStack {
                        Text(group.target.name)
                        Spacer()
                        if !group.mangas.isEmpty {
                            Text("\(group.mangas.count)")
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private func loadMore(_ outcome: SearchOutcome) {
        let id = outcome.id
        guard !loadingMore.contains(id) else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let target = outcome.target
        let page = outcome.nextPage
        let generation = searchGeneration
        loadingMore.insert(id)
        loadMoreErrors[id] = nil
        Task {
            let result = await SourceSearch.perform(target, query: trimmed, page: page)
            loadingMore.remove(id)
            guard generation == searchGeneration,
                  let index = groups.firstIndex(where: { $0.id == id })
            else { return }
            if result.mangas.isEmpty {
                if let error = result.error {
                    loadMoreErrors[id] = error
                } else {
                    groups[index].hasNextPage = false
                }
                return
            }
            let known = Set(groups[index].mangas.map(\.id))
            let fresh = result.mangas.filter { !known.contains($0.id) }
            guard !fresh.isEmpty else {
                groups[index].hasNextPage = false
                return
            }
            groups[index].mangas.append(contentsOf: fresh)
            groups[index].nextPage = page + 1
            groups[index].hasNextPage = result.hasNextPage
            ImageStore.shared.prefetchCoversInBackground(fresh, source: outcome.target.source)
        }
    }

    private func allTargets() async -> [SearchTarget] {
        let sources = store.sourceSummaries
            .filter { !store.isSourceDisabled($0.id) }
            .compactMap { summary in
                store.source(id: summary.id).map { (summary.id, $0) }
            }
        guard !sources.isEmpty else { return [] }

        // Each source is asked for its extensions at the same time, and their answers are put
        // back in source order: one source's list does not hold up the next one.
        var collected = [[SearchTarget]](repeating: [], count: sources.count)
        await withTaskGroup(of: (Int, [SearchTarget]).self) { group in
            for (index, entry) in sources.enumerated() {
                let source = entry.1
                group.addTask {
                    (index, await SourceSearch.targets(for: source))
                }
            }
            for await (index, items) in group {
                collected[index] = items
            }
        }
        return collected.flatMap { $0 }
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
        loadingMore = []
        loadMoreErrors = [:]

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
    @State private var page = 1
    @State private var hasMore = false
    @State private var isLoadingMore = false
    @State private var loadMoreFailed = false
    @State private var loadGeneration = 0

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
                ContentUnavailableView {
                    Label("Source unavailable", systemImage: "tray")
                } description: {
                    Text("The extension that provided this source is not installed anymore.")
                }
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("The search failed", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Try again") { Task { await run() } }
                        .buttonStyle(.borderedProminent)
                }
            } else if mangas.isEmpty {
                if isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView {
                        Label("Nothing found", systemImage: "magnifyingglass")
                    } description: {
                        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("Search \(source?.name ?? "this source") for a title.")
                        } else {
                            Text("No title in this source carries the tag “\(tag)”.")
                        }
                    }
                }
            } else {
                List {
                    Section {
                        ForEach(mangas) { manga in
                            NavigationLink(value: manga) {
                                SearchResultRow(manga: manga, sourceName: source?.name ?? "")
                            }
                            .onAppear { requestMoreIfNeeded(after: manga) }
                        }
                    } footer: {
                        Text("\(mangas.count) titles tagged “\(tag)”.")
                    }

                    if isLoadingMore {
                        Section {
                            HStack(spacing: Space.snug) {
                                ProgressView()
                                Text("Loading more…")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("Loading more titles")
                        }
                    }

                    if loadMoreFailed {
                        Section {
                            Button("Couldn't load more. Try again") {
                                loadMoreFailed = false
                                Task { await loadMore() }
                            }
                            .font(.footnote)
                            .frame(minHeight: 44)
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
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
            loadGeneration += 1
            mangas = []
            errorMessage = nil
            hasMore = false
            isLoadingMore = false
            loadMoreFailed = false
            isLoading = false
            return
        }

        loadGeneration += 1
        let generation = loadGeneration
        hasMore = false
        isLoadingMore = false
        loadMoreFailed = false
        isLoading = true
        errorMessage = nil
        defer { if generation == loadGeneration { isLoading = false } }

        do {
            let result = try await searchPage(trimmed, page: 1)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            mangas = result.mangas
            page = 1
            hasMore = result.hasNextPage && !result.mangas.isEmpty
            errorMessage = nil
            ImageStore.shared.prefetchCoversInBackground(result.mangas, source: source)
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            errorMessage = UserFacingError.message(for: error, fallback: "The search failed. Check your connection and try again.")
        }
    }

    private func searchPage(_ query: String, page: Int) async throws -> SourceListing {
        guard let source else { return SourceListing(mangas: [], hasNextPage: false) }
        if let subSourceID {
            return try await source.search(query, in: subSourceID, page: page)
        }
        return try await source.search(query, filters: [], page: page)
    }

    private static let prefetchDistance = 16

    private func requestMoreIfNeeded(after manga: Manga) {
        guard hasMore, !isLoadingMore, !loadMoreFailed,
              let index = mangas.firstIndex(where: { $0.id == manga.id }),
              index >= mangas.count - Self.prefetchDistance
        else { return }
        Task { await loadMore() }
    }

    private func loadMore() async {
        guard hasMore, !isLoadingMore, !isLoading else { return }
        let generation = loadGeneration
        let nextPage = page + 1
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isLoadingMore = true
        defer { if generation == loadGeneration { isLoadingMore = false } }

        do {
            let result = try await searchPage(trimmed, page: nextPage)
            guard !Task.isCancelled, generation == loadGeneration else { return }
            let known = Set(mangas.map(\.id))
            let fresh = result.mangas.filter { !known.contains($0.id) }
            guard !fresh.isEmpty else {
                hasMore = false
                return
            }
            var updated = mangas
            updated.append(contentsOf: fresh)
            mangas = updated
            page = nextPage
            hasMore = result.hasNextPage
            ImageStore.shared.prefetchCoversInBackground(fresh, source: source)
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            loadMoreFailed = true
        }
    }
}
