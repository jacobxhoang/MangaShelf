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

    /// A source's targets: the source itself, or each of its extensions when it holds several
    /// (a Suwayomi server's installed extensions).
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

    var body: some View {
        Group {
            if !didSearch {
                ContentUnavailableView {
                    Label("Search every source", systemImage: "magnifyingglass")
                } description: {
                    Text("Type a title and press Search: the query goes to every extension and server at once.")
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
            Task { await run() }
        }
        .navigationDestination(for: Manga.self) { manga in
            MangaDetailView(manga: manga)
        }
        .task {
            if targets.isEmpty { targets = await allTargets() }
        }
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

    private func allTargets() async -> [SearchTarget] {
        var items: [SearchTarget] = []
        for summary in store.sourceSummaries {
            guard let source = store.source(id: summary.id) else { continue }
            items.append(contentsOf: await SourceSearch.targets(for: source))
        }
        return items
    }

    /// One source per runtime worker at a time, results shown as each one answers, in source order.
    private func run() async {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSearching else { return }

        if targets.isEmpty { targets = await allTargets() }
        let all = targets
        guard !all.isEmpty else { return }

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
            if let errorMessage {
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
                        Text("No title in this source carries the tag “\(tag)”.")
                    }
                }
            } else {
                List {
                    Section {
                        ForEach(mangas) { manga in
                            NavigationLink(value: manga) {
                                SearchResultRow(manga: manga, sourceName: source?.name ?? "")
                            }
                        }
                    } footer: {
                        Text("\(mangas.count) titles tagged “\(tag)”.")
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
        guard let source else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { mangas = []; return }

        isLoading = true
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
