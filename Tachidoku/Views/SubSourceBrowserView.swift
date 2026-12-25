//
//  SubSourceBrowserView.swift
//  Yomu
//
//  Browsing one extension inside a source that holds several (a multi-language
//  repository), with its own search, popular and latest lists.
//

import SwiftUI

/// Browsing one Mihon extension's catalogue.
struct SubSourceBrowserView: View {
    let sourceID: String
    let subSourceID: String
    let title: String
    var supportsLatest = false

    @Environment(AppStore.self) private var store

    @State private var mangas: [Manga] = []
    @State private var query = ""
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var mode: BrowseMode = .popular
    /// How many pages of the extension's list are loaded, and whether it has another.
    @State private var page = 1
    @State private var hasMore = false
    @State private var isLoadingMore = false
    @State private var loadMoreFailed = false
    @State private var loadGeneration = 0

    private var source: (any MangaSource)? { store.source(id: sourceID) }

    var body: some View {
        Group {
            if source == nil {
                ContentUnavailableView {
                    Label("Source unavailable", systemImage: "tray")
                } description: {
                    Text("The extension that provided this source is not installed anymore.")
                }
            } else {
                VStack(spacing: 0) {
                    if supportsLatest {
                        Picker("List", selection: $mode) {
                            Text("Popular").tag(BrowseMode.popular)
                            Text("Latest").tag(BrowseMode.latest)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .padding(.horizontal, Space.edge)
                        .padding(.top, Space.snug)
                    }

                    content
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search \(title)")
        .searchSuggestions {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                ForEach(store.recentSearches, id: \.self) { search in
                    HStack(spacing: Space.snug) {
                        Button {
                            query = search
                        } label: {
                            Label(search, systemImage: "clock.arrow.circlepath")
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            store.removeRecentSearch(search)
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(search)")
                    }
                }
            }
        }
        .task(id: "\(query)|\(mode.rawValue)") {
            // Typing shouldn't ask the server on every keystroke: wait for a pause first.
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try? await Task.sleep(for: .milliseconds(320))
            }
            guard !Task.isCancelled else { return }
            await reload()
        }
        .alert(
            "Could not load",
            isPresented: Binding(
                get: { errorMessage != nil && !mangas.isEmpty },
                set: { newValue in if !newValue { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ViewBuilder
    private var content: some View {
        if mangas.isEmpty {
            if isLoading {
                CoverPlaceholders()
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("Could not load", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Try again") { Task { await reload() } }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                ContentUnavailableView {
                    Label(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          ? "No titles here" : "Nothing found",
                          systemImage: query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                          ? "tray" : "magnifyingglass")
                } description: {
                    Text(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                         ? "This source returned no titles."
                         : "This source returned no titles for that search.")
                } actions: {
                    Button("Try again") { Task { await reload() } }
                        .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else {
            MangaGrid {
                ForEach(mangas) { manga in
                    NavigationLink(value: manga) {
                        MangaGridCell(manga: manga, source: source, subtitle: manga.statusSubtitle)
                    }
                    .buttonStyle(PressedButtonStyle())
                    .onAppear { requestMoreIfNeeded(after: manga) }
                }
            } footer: {
                loadMoreFooter
            }
            // A reload keeps the titles on screen and says it is working.
            .overlay(alignment: .top) {
                if isLoading {
                    ProgressView()
                        .progressViewStyle(.linear)
                }
            }
            .refreshable { await reload() }
        }
    }

    @ViewBuilder
    private var loadMoreFooter: some View {
        if isLoadingMore {
            HStack(spacing: Space.snug) {
                ProgressView()
                Text("Loading more…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(.top, Space.tight)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Loading more titles")
        } else if loadMoreFailed {
            Button("Couldn't load more. Try again") {
                loadMoreFailed = false
                Task { await loadMore() }
            }
            .font(.footnote)
            .frame(minHeight: 44)
            .padding(.top, Space.tight)
        }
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
        guard let source, hasMore, !isLoadingMore, !isLoading else { return }
        let generation = loadGeneration
        let nextPage = page + 1
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let listingKey = "sub|\(sourceID)|\(subSourceID)|\(mode.rawValue)"
        isLoadingMore = true
        defer { if generation == loadGeneration { isLoadingMore = false } }

        do {
            let result: SourceListing
            if !trimmed.isEmpty {
                result = try await source.search(trimmed, in: subSourceID, page: nextPage)
            } else if mode == .latest, supportsLatest {
                result = try await source.latest(in: subSourceID, page: nextPage)
            } else {
                result = try await source.popular(in: subSourceID, page: nextPage)
            }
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
            if trimmed.isEmpty {
                store.storeListing(updated, for: listingKey)
            }
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            loadMoreFailed = true
        }
    }

    private func reload() async {
        guard let source else {
            isLoading = false
            return
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { store.recordSearch(trimmed) }

        let listingKey = "sub|\(sourceID)|\(subSourceID)|\(mode.rawValue)"
        if trimmed.isEmpty, mangas.isEmpty, let cached = store.cachedListing(for: listingKey) {
            mangas = cached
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
            let result: SourceListing
            if !trimmed.isEmpty {
                result = try await source.search(trimmed, in: subSourceID, page: 1)
            } else if mode == .latest, supportsLatest {
                result = try await source.latest(in: subSourceID, page: 1)
                store.storeListing(result.mangas, for: listingKey)
            } else {
                result = try await source.popular(in: subSourceID, page: 1)
                store.storeListing(result.mangas, for: listingKey)
            }
            guard !Task.isCancelled, generation == loadGeneration else { return }
            mangas = result.mangas
            page = 1
            hasMore = result.hasNextPage && !result.mangas.isEmpty
            ImageStore.shared.prefetchCoversInBackground(result.mangas, source: source)
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            errorMessage = UserFacingError.message(
                for: error,
                fallback: "Couldn't load titles from this source. Check your connection and try again."
            )
        }
    }
}
