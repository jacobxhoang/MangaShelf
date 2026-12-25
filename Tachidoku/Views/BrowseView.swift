//
//  BrowseView.swift
//  Yomu
//

import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SourceRoute: Hashable {
    let id: String
}

/// Which list a source's catalogue shows first.
enum BrowseMode: String, Hashable {
    case popular
    case latest
}

struct SubSourceRoute: Hashable {
    let sourceID: String
    let subSourceID: String
    let name: String
    var supportsLatest: Bool = false
}

struct BrowseView: View {
    @Environment(AppStore.self) private var store

    @State private var isImportingScript = false
    @State private var isImportingLocal = false
    @State private var importError: String?
    @State private var languageFilter: ExtensionLanguage.Filter = .preferred

    private var scriptTypes: [UTType] {
        var types: [UTType] = [.plainText, .sourceCode, .text]
        if let javaScript = UTType(filenameExtension: "js") {
            types.insert(javaScript, at: 0)
        }
        return types
    }

    private var archiveTypes: [UTType] {
        var types: [UTType] = [.zip]
        if let cbz = UTType(filenameExtension: "cbz") {
            types.insert(cbz, at: 0)
        }
        return types
    }

    /// Every source that isn't one of the JavaScript files listed above.
    private var allOtherSources: [SourceSummary] {
        store.sourceSummaries.filter { !($0.id.hasPrefix("js:")) }
    }

    /// The same list narrowed to the chosen languages, starting with the device's own
    /// language alongside sources made for every language.
    private var otherSources: [SourceSummary] {
        let all = allOtherSources
        switch languageFilter {
        case .all:
            return all
        case .preferred:
            return all.filter { ExtensionLanguage.matches($0.language, code: preferredCode) }
        case .language(let code):
            return all.filter { ExtensionLanguage.matches($0.language, code: code) }
        }
    }

    private var animeSources: [SourceSummary] {
        otherSources.filter { $0.kind == .anime }
    }

    private var mangaSources: [SourceSummary] {
        otherSources.filter { $0.kind != .anime }
    }

    private var preferredCode: String {
        ExtensionLanguage.defaultCode()
    }

    private var preferredFilterTitle: String {
        "\(ExtensionLanguage.name(preferredCode)) and multiple languages"
    }

    private var languageFilterTitle: String {
        switch languageFilter {
        case .preferred:
            return preferredFilterTitle
        case .all:
            return "All languages"
        case .language(let code):
            return "\(ExtensionLanguage.name(code)) and multiple languages"
        }
    }

    private var availableLanguageCodes: [String] {
        var seen = Set<String>()
        var codes: [String] = []
        for source in allOtherSources {
            for code in ExtensionLanguage.specificCodes(source.language) where seen.insert(code).inserted {
                codes.append(code)
            }
        }
        return codes.sorted {
            ExtensionLanguage.name($0).localizedCaseInsensitiveCompare(ExtensionLanguage.name($1)) == .orderedAscending
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        GlobalSearchView()
                    } label: {
                        HStack(spacing: 14) {
                            Image(systemName: "magnifyingglass")
                                .font(.title3)
                                .foregroundStyle(.tint)
                                .frame(width: 36, height: 36)
                                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Search all sources")
                                    .font(.body.weight(.medium))
                                Text("One query for every source.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        .padding(.vertical, 3)
                    }
                } header: {
                    Text("Search")
                }

                if store.scriptedSources.isEmpty && otherSources.isEmpty && allOtherSources.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No sources yet")
                                .font(.headline)
                            Text("Install an extension from a repository, import a package, or add a JavaScript source with the + button.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        NavigationLink {
                            ExtensionsView()
                        } label: {
                            Label("Install an extension", systemImage: "puzzlepiece.extension")
                        }
                    } header: {
                        Text("Sources")
                    }
                } else if otherSources.isEmpty, !allOtherSources.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("No matching languages", systemImage: "globe")
                                .font(.headline)
                            Text("None of your \(allOtherSources.count) sources match \(languageFilterTitle).")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Button("Show all languages") {
                                languageFilter = .all
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.vertical, 4)
                    }
                }

                if !store.scriptedSources.isEmpty {
                    Section {
                        ForEach(store.scriptedSources) { script in
                            NavigationLink(value: SourceRoute(id: script.id)) {
                                SourceRow(item: SourceSummary(source: script, itemCount: 0))
                            }
                            .contextMenu {
                                Button("Remove source", systemImage: "trash", role: .destructive) {
                                    store.removeScript(script)
                                }
                            }
                        }
                    } header: {
                        Text("On-device sources")
                    } footer: {
                        Text("JavaScript sources that run entirely on this device. Add one from the Files app with the + button.")
                    }
                }

                if !animeSources.isEmpty {
                    Section {
                        ForEach(animeSources) { item in
                            NavigationLink(value: SourceRoute(id: item.id)) {
                                SourceRow(item: item)
                            }
                            .opacity(store.isSourceDisabled(item.id) ? 0.55 : 1)
                            .contextMenu {
                                sourceToggle(item.id, name: item.name)
                            }
                        }
                    } header: {
                        Text("Anime sources")
                    } footer: {
                        Text("Aniyomi extensions run on the app’s runtime; their episodes play in the app.")
                    }
                }

                if !mangaSources.isEmpty {
                    Section {
                        ForEach(mangaSources) { item in
                            NavigationLink(value: SourceRoute(id: item.id)) {
                                SourceRow(item: item)
                            }
                            .opacity(store.isSourceDisabled(item.id) ? 0.55 : 1)
                            .contextMenu {
                                sourceToggle(item.id, name: item.name)
                            }
                        }
                    } header: {
                        Text(animeSources.isEmpty ? "Sources" : "Manga sources")
                    } footer: {
                        Text("Extensions you install run on the app's own runtime.")
                    }
                }
            }
            .navigationTitle("Browse")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    languageMenu
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Add source", systemImage: "doc.badge.plus") {
                            isImportingScript = true
                        }
                        Button("Import local files", systemImage: "folder.badge.plus") {
                            isImportingLocal = true
                        }
                    } label: {
                        Label("Add source", systemImage: "plus")
                    }
                }
            }
            .task {
                // The catalogue's icons and languages come with the bundled index: read it off
                // the main thread when Browse first opens, so each source shows its own image.
                await store.waitUntilLoaded()
                await store.extensionRepositories.loadBuiltIn()
                // Repositories added by the user keep their icons on disk; when a source's
                // package has no icon remembered yet, read the repository indices for it.
                if !store.sourcePackagesMissingIcon.isEmpty {
                    await store.extensionRepositories.refreshAllIfStale()
                }
                await store.installMissingInterpreterCopies()
            }
            .fileImporter(
                isPresented: $isImportingScript,
                allowedContentTypes: scriptTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    do {
                        _ = try store.importScript(url: url)
                    } catch {
                        importError = error.localizedDescription
                    }
                case .failure(let error):
                    importError = error.localizedDescription
                }
            }
            .alert(
                "Could not add the source",
                isPresented: Binding(
                    get: { importError != nil },
                    set: { newValue in if !newValue { importError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { importError = nil }
            } message: {
                Text(importError ?? "")
            }
            .fileImporter(
                isPresented: $isImportingLocal,
                allowedContentTypes: archiveTypes,
                allowsMultipleSelection: true
            ) { result in
                switch result {
                case .success(let urls):
                    Task {
                        for url in urls {
                            do {
                                _ = try await store.importLocalFile(url: url)
                            } catch {
                                importError = error.localizedDescription
                            }
                        }
                    }
                case .failure(let error):
                    importError = error.localizedDescription
                }
            }
            .navigationDestination(for: SourceRoute.self) { route in
                SourceBrowserView(sourceID: route.id)
            }
            .navigationDestination(for: SubSourceRoute.self) { route in
                SubSourceBrowserView(
                    sourceID: route.sourceID,
                    subSourceID: route.subSourceID,
                    title: route.name,
                    supportsLatest: route.supportsLatest
                )
            }
            .navigationDestination(for: Manga.self) { manga in
                MangaDetailView(manga: manga)
            }
        }
    }

    private var languageMenu: some View {
        Menu {
            Picker("Languages", selection: $languageFilter) {
                Text(preferredFilterTitle)
                    .tag(ExtensionLanguage.Filter.preferred)
                Text("All languages")
                    .tag(ExtensionLanguage.Filter.all)
                ForEach(availableLanguageCodes, id: \.self) { code in
                    Text(ExtensionLanguage.name(code))
                        .tag(ExtensionLanguage.Filter.language(code))
                }
            }
        } label: {
            Image(systemName: "globe")
        }
        .accessibilityLabel("Language filter")
    }

    @ViewBuilder
    private func sourceToggle(_ id: String, name: String) -> some View {
        let disabled = store.isSourceDisabled(id)
        Button(disabled ? "Enable source" : "Disable source", systemImage: disabled ? "checkmark.circle" : "pause.circle") {
            store.setSource(id, enabled: disabled)
        }
    }
}

private struct SourceRow: View {
    let item: SourceSummary

    var body: some View {
        HStack(spacing: 14) {
            SourceIcon(item: item)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.body.weight(.medium))
                    .lineLimit(2)
                if !item.summary.isEmpty {
                    Text(item.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 8)

            if let languageBadge {
                Text(languageBadge)
                    .font(.caption2.weight(.semibold))
                    .monospaced()
                    .foregroundStyle(.tint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityLabel("Language \(languageBadge)")
            }

            if item.itemCount > 0 {
                Text("\(item.itemCount)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
    }

    private var languageBadge: String? {
        let trimmed = item.language.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.uppercased()
    }
}

/// A source's own icon: from the imported package when there is one, else from the repository
/// index, and its symbol when it has no picture.
private struct SourceIcon: View {
    let item: SourceSummary

    @Environment(AppStore.self) private var store

    private var installedExtension: InstalledExtension? {
        guard !item.packageName.isEmpty else { return nil }
        return store.extensionStore.extensions.first { $0.packageName == item.packageName }
    }

    private var remoteIconURL: URL? {
        guard !item.packageName.isEmpty else { return nil }
        // Reading the revision makes the row observe catalogues and remembered icons arriving.
        _ = store.extensionRepositories.revision
        return store.iconURL(for: item)
    }

    var body: some View {
        Group {
            if let installed = installedExtension,
               let image = store.extensionStore.iconImage(for: installed) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 38, height: 38)
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            } else if let url = remoteIconURL {
                ExtensionIcon(url: url, size: 38)
            } else {
                Image(systemName: item.symbol)
                    .font(.title3)
                    .foregroundStyle(.tint)
                    .frame(width: 38, height: 38)
                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
        }
        .accessibilityHidden(true)
    }
}

struct SourceBrowserView: View {
    let sourceID: String

    @Environment(AppStore.self) private var store

    @State private var mangas: [Manga] = []
    @State private var subSources: [SubSource] = []
    @State private var didLoadSubSources = false
    @State private var query = ""
    @State private var isLoading = true
    @State private var errorMessage: String?

    /// The source's own search filters, the copy the sheet edits until Apply, and the
    /// untouched list the source sent, for Reset.
    @State private var filters: [SourceFilter] = []
    @State private var sourceFilters: [SourceFilter] = []
    @State private var draftFilters: [SourceFilter] = []
    @State private var isShowingFilters = false
    @State private var showsSourceSettings = false
    @State private var didApplyFilters = false
    @State private var didLoadFilters = false
    @State private var filtersTask: Task<[SourceFilter], Never>?
    /// Which of the source's two lists is open: its popular one or its newest.
    @State private var mode: BrowseMode = .popular
    /// How many pages of the list are loaded, and whether the source has another to ask for.
    @State private var page = 1
    @State private var hasMore = false
    @State private var isLoadingMore = false
    @State private var loadMoreFailed = false
    @State private var loadGeneration = 0

    private var source: (any MangaSource)? { store.source(id: sourceID) }

    private var visibleSubSources: [SubSource] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return subSources }
        return subSources.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        Group {
            if source == nil {
                ContentUnavailableView {
                    Label("Source unavailable", systemImage: "tray")
                } description: {
                    Text("The extension that provided this source is not installed anymore.")
                }
            } else if subSources.isEmpty {
                VStack(spacing: 0) {
                    if source?.supportsLatest == true {
                        Picker("List", selection: $mode) {
                            Text("Popular").tag(BrowseMode.popular)
                            Text("Latest").tag(BrowseMode.latest)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .padding(.horizontal, Space.edge)
                        .padding(.top, Space.snug)
                    }

                    mangaGrid
                        .refreshable { await load() }
                }
                // A reload keeps the titles on screen and says it is working, instead of
                // blanking the grid.
                .overlay(alignment: .top) {
                    if isLoading && !mangas.isEmpty {
                        ProgressView()
                            .progressViewStyle(.linear)
                    }
                }
            } else {
                subSourceList
            }
        }
        .navigationTitle(source?.name ?? "Source")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: subSources.isEmpty ? "Search source" : "Search extensions")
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
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(search)")
                    }
                }
            }
        }
        .navigationDestination(for: Manga.self) { manga in
            MangaDetailView(manga: manga)
        }
        .toolbar {
            if let source, !source.packageName.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showsSourceSettings = true
                    } label: {
                        Label("Source settings", systemImage: "slider.horizontal.3")
                    }
                }
            }
            if subSources.isEmpty, filters.hasEditableFilters {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        draftFilters = filters
                        isShowingFilters = true
                    } label: {
                        Label("Filters", systemImage: didApplyFilters
                              ? "line.3.horizontal.decrease.circle.fill"
                              : "line.3.horizontal.decrease.circle")
                    }
                }
            }
        }
        .sheet(isPresented: $showsSourceSettings) {
            SourcePreferencesView(sourceID: sourceID)
        }
        .sheet(isPresented: $isShowingFilters) {
            SourceFilterSheet(
                sourceName: source?.name ?? "this source",
                filters: $draftFilters,
                defaults: sourceFilters
            ) {
                filters = draftFilters
                didApplyFilters = true
                Task { await load() }
            }
        }
        .task(id: "\(query)|\(mode.rawValue)") {
            // Typing shouldn't ask the source on every keystroke: wait for a pause first, while
            // clearing the field (back to the popular list) goes at once.
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                try? await Task.sleep(for: .milliseconds(320))
            }
            guard !Task.isCancelled else { return }
            await load()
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

    private var subSourceList: some View {
        List {
            Section {
                ForEach(visibleSubSources) { subSource in
                    NavigationLink(value: SubSourceRoute(
                        sourceID: sourceID,
                        subSourceID: subSource.id,
                        name: subSource.name,
                        supportsLatest: subSource.supportsLatest
                    )) {
                        HStack(spacing: 12) {
                            Text(subSource.language.uppercased())
                                .font(.caption2.weight(.semibold))
                                .monospaced()
                                .foregroundStyle(.tint)
                                .frame(width: 34, height: 24)
                                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))

                            Text(subSource.name)
                                .font(.body)
                                .lineLimit(1)

                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 2)
                    }
                }
            } footer: {
                Text("\(subSources.count) extensions in this source.")
            }
        }
    }

    @ViewBuilder
    private var mangaGrid: some View {
        if mangas.isEmpty {
            if isLoading {
                CoverPlaceholders()
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("Could not load", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(errorMessage)
                } actions: {
                    Button("Try again") { Task { await load() } }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                emptyState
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
        }
    }

    @ViewBuilder
    private var loadMoreFooter: some View {
        if loadMoreFailed {
            Button("Couldn't load more. Try again") {
                loadMoreFailed = false
                Task { await loadMore() }
            }
            .font(.footnote)
            .padding(.top, Space.tight)
        }
    }

    /// How close to the end of the loaded titles the next page is asked for: far enough
    /// ahead that the reader never waits at the bottom for it.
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
        let listingKey = "source|\(sourceID)|\(mode.rawValue)"
        isLoadingMore = true
        defer { if generation == loadGeneration { isLoadingMore = false } }

        do {
            let result: SourceListing
            if trimmed.isEmpty && !didApplyFilters {
                result = mode == .latest
                    ? try await source.latest(page: nextPage)
                    : try await source.popular(page: nextPage)
            } else {
                result = try await source.search(trimmed, filters: filters, page: nextPage)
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
            if trimmed.isEmpty && !didApplyFilters {
                store.storeListing(updated, for: listingKey)
            }
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            loadMoreFailed = true
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Nothing here yet", systemImage: "tray")
        } description: {
            Text(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !didApplyFilters
                 ? "This source returned no titles."
                 : "No titles match this search.")
        }
    }

    private func load() async {
        guard let source else {
            isLoading = false
            return
        }
        errorMessage = nil

        // A source that holds other sources is asked once for them.
        if !didLoadSubSources {
            didLoadSubSources = true

            do {
                subSources = try await source.subSources()
                if Task.isCancelled { return }
            } catch {
                errorMessage = error.localizedDescription
            }

            if !subSources.isEmpty {
                isLoading = false
                return
            }
        }

        guard subSources.isEmpty else { return }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { store.recordSearch(trimmed) }

        let listingKey = "source|\(sourceID)|\(mode.rawValue)"
        if trimmed.isEmpty, !didApplyFilters, mangas.isEmpty,
           let cached = store.cachedListing(for: listingKey) {
            mangas = cached
        }

        loadGeneration += 1
        let generation = loadGeneration
        hasMore = false
        isLoadingMore = false
        loadMoreFailed = false
        isLoading = true
        defer { if generation == loadGeneration { isLoading = false } }

        do {
            // Filters narrow a search, so with any applied the source is searched even for an
            // empty query instead of showing its popular list.
            let result: SourceListing
            if trimmed.isEmpty && !didApplyFilters {
                result = mode == .latest ? try await source.latest(page: 1) : try await source.popular(page: 1)
                store.storeListing(result.mangas, for: listingKey)
            } else {
                if !didLoadFilters {
                    _ = await loadFilters()
                }
                result = try await source.search(trimmed, filters: filters, page: 1)
            }

            // A newer search has taken over while this one waited: its answer is the one shown.
            guard !Task.isCancelled, generation == loadGeneration else { return }
            mangas = result.mangas
            page = 1
            hasMore = result.hasNextPage && !result.mangas.isEmpty
            ImageStore.shared.prefetchCoversInBackground(result.mangas, source: source)
        } catch {
            guard !Task.isCancelled, generation == loadGeneration else { return }
            errorMessage = error.localizedDescription
        }

        // A source's filters are asked for after its titles are on screen: one with no filters
        // doesn't hold its list up, and a slow one only adds the filter button when it arrives.
        if !didLoadFilters, query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !didApplyFilters {
            Task { _ = await loadFilters() }
        }
    }

    /// Asks the source for its filters once: the catalogue's first load and a search that comes
    /// before them both wait for the same ask.
    @discardableResult
    private func loadFilters() async -> [SourceFilter] {
        if let filtersTask { return await filtersTask.value }

        didLoadFilters = true
        let source = self.source
        let task = Task { (try? await source?.filters()) ?? [] }
        filtersTask = task

        let loaded = await task.value
        sourceFilters = loaded
        if filters.isEmpty { filters = loaded }
        return loaded
    }
}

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
        if loadMoreFailed {
            Button("Couldn't load more. Try again") {
                loadMoreFailed = false
                Task { await loadMore() }
            }
            .font(.footnote)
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
            errorMessage = error.localizedDescription
        }
    }
}
