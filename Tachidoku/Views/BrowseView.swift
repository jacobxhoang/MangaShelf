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
    @State private var importError: String?

    private var scriptTypes: [UTType] {
        var types: [UTType] = [.plainText, .sourceCode, .text]
        if let javaScript = UTType(filenameExtension: "js") {
            types.insert(javaScript, at: 0)
        }
        return types
    }

    /// Every source that isn't one of the JavaScript files listed above.
    private var otherSources: [SourceSummary] {
        store.sourceSummaries.filter { !($0.id.hasPrefix("js:")) }
    }

    private var animeSources: [SourceSummary] {
        otherSources.filter { $0.kind == .anime }
    }

    private var mangaSources: [SourceSummary] {
        otherSources.filter { $0.kind != .anime }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    NavigationLink {
                        GlobalSearchView()
                    } label: {
                        HStack(spacing: 14) {
                            IconBadge(systemName: "magnifyingglass", size: 44)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Search all sources")
                                    .font(TypeScale.cardTitle)
                                    .foregroundStyle(Palette.ink)
                                Text("One query for every source.")
                                    .font(.caption)
                                    .foregroundStyle(Palette.muted)
                                    .lineLimit(2)
                            }

                            Spacer(minLength: 8)
                            RowChevron()
                        }
                        .panelCard(padding: 13, radius: 18)
                    }
                    .buttonStyle(PressedButtonStyle())
                    .padding(.bottom, 12)

                    if store.scriptedSources.isEmpty && otherSources.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionTitle("Sources")

                            Panel(padding: 18) {
                                VStack(alignment: .leading, spacing: 10) {
                                    IconBadge(systemName: "puzzlepiece.extension", size: 42)
                                    Text("No sources yet")
                                        .font(TypeScale.cardTitle)
                                        .foregroundStyle(Palette.ink)
                                    Text("Install an extension from a repository, import a package, or add a JavaScript source with the + button.")
                                        .font(.footnote)
                                        .foregroundStyle(Palette.muted)
                                        .fixedSize(horizontal: false, vertical: true)
                                    NavigationLink {
                                        ExtensionsView()
                                    } label: {
                                        Label("Install an extension", systemImage: "puzzlepiece.extension")
                                    }
                                    .buttonStyle(PrimaryButtonStyle())
                                    .padding(.top, 2)
                                }
                            }
                        }
                    }

                    if !store.scriptedSources.isEmpty {
                        BrowseSection(
                            title: "On-device sources",
                            footer: "JavaScript sources that run entirely on this device. Add one from the Files app with the + button."
                        ) {
                            ForEach(store.scriptedSources) { script in
                                NavigationLink(value: SourceRoute(id: script.id)) {
                                    SourceRow(item: SourceSummary(source: script, itemCount: 0), showsChevron: true)
                                }
                                .buttonStyle(PressedButtonStyle())
                                .contextMenu {
                                    Button("Remove source", systemImage: "trash", role: .destructive) {
                                        store.removeScript(script)
                                    }
                                }
                            }
                        }
                    }

                    if !animeSources.isEmpty {
                        BrowseSection(
                            title: "Anime sources",
                            detail: "\(animeSources.count)",
                            footer: "Aniyomi extensions run on the app’s runtime; their episodes play in the app."
                        ) {
                            ForEach(animeSources) { item in
                                NavigationLink(value: SourceRoute(id: item.id)) {
                                    SourceRow(item: item, showsChevron: true)
                                }
                                .buttonStyle(PressedButtonStyle())
                            }
                        }
                    }

                    if !mangaSources.isEmpty {
                        BrowseSection(
                            title: animeSources.isEmpty ? "Sources" : "Manga sources",
                            detail: "\(mangaSources.count)",
                            footer: "Extensions you install run on the app's own runtime."
                        ) {
                            ForEach(mangaSources) { item in
                                NavigationLink(value: SourceRoute(id: item.id)) {
                                    SourceRow(item: item, showsChevron: true)
                                }
                                .buttonStyle(PressedButtonStyle())
                            }
                        }
                    }
                }
                .padding(.horizontal, Space.edge)
                .padding(.top, Space.snug)
                .padding(.bottom, Space.section)
            }
            .background(ScreenBackground())
            .navigationTitle("Browse")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isImportingScript = true
                    } label: {
                        Label("Add source", systemImage: "plus")
                    }
                }
            }
            .task {
                // The catalogue's icons and languages come with the bundled index: read it off
                // the main thread when Browse first opens, so each source shows its own image.
                await store.extensionRepositories.loadBuiltIn()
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
}

private struct BrowseSection<Content: View>: View {
    let title: String
    var detail: String? = nil
    var footer: String? = nil
    private let content: Content

    init(title: String, detail: String? = nil, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.detail = detail
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        Group {
            SectionTitle(title, detail: detail)
                .padding(.top, 14)
                .padding(.bottom, 2)
            content
            if let footer {
                Text(footer)
                    .font(.caption2)
                    .foregroundStyle(Palette.subtle)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 4)
            }
        }
    }
}

private struct SourceRow: View {
    let item: SourceSummary
    var showsChevron = false

    var body: some View {
        HStack(spacing: 13) {
            SourceIcon(item: item)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.system(size: 15.5, weight: .semibold, design: .serif))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if !item.summary.isEmpty {
                    Text(item.summary)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }

            Spacer(minLength: 8)

            if let languageBadge {
                Text(languageBadge)
                    .font(.caption2.weight(.bold))
                    .monospaced()
                    .foregroundStyle(Palette.accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Palette.accent.opacity(0.12), in: Capsule())
                    .accessibilityLabel("Language \(languageBadge)")
            }

            if item.itemCount > 0 {
                Text("\(item.itemCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Palette.muted)
            }

            if showsChevron {
                RowChevron()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Palette.hairline, lineWidth: 0.8)
        }
        .shadow(color: Color.black.opacity(0.045), radius: 7, x: 0, y: 3)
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
        return store.extensionRepositories.iconURL(for: item.packageName)
    }

    var body: some View {
        Group {
            if let installed = installedExtension,
               let image = store.extensionStore.iconImage(for: installed) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 40, height: 40)
                    .background(Palette.surfaceRaised)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(Palette.hairline, lineWidth: 0.7)
                    }
            } else if let url = remoteIconURL {
                ExtensionIcon(url: url, size: 40)
            } else {
                IconBadge(systemName: item.symbol, size: 40)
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

    private var source: (any MangaSource)? { store.source(id: sourceID) }

    private var visibleSubSources: [SubSource] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return subSources }
        return subSources.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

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
            } else if subSources.isEmpty {
                VStack(spacing: 0) {
                    if source?.supportsLatest == true {
                        EditorialSegmentedControl(
                            segments: [
                                EditorialSegment(value: BrowseMode.popular, title: "Popular", icon: "flame"),
                                EditorialSegment(value: BrowseMode.latest, title: "Latest", icon: "sparkles"),
                            ],
                            selection: $mode
                        )
                        .padding(.horizontal, Space.edge)
                        .padding(.top, Space.tight)
                        .padding(.bottom, 4)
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
                            .tint(Palette.accent)
                    }
                }
            } else {
                subSourceList
            }
        }
        .background(ScreenBackground())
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
                                .foregroundStyle(Palette.subtle)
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
                                .font(.caption2.weight(.bold))
                                .monospaced()
                                .foregroundStyle(Palette.accent)
                                .frame(width: 34, height: 24)
                                .background(Palette.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))

                            Text(subSource.name)
                                .font(.system(size: 15, weight: .medium, design: .serif))
                                .foregroundStyle(Palette.ink)
                                .lineLimit(1)

                            Spacer(minLength: 0)
                        }
                        .padding(.vertical, 3)
                    }
                    .paperRow()
                }
            } footer: {
                Text("\(subSources.count) extensions in this source.")
                    .foregroundStyle(Palette.subtle)
            }
        }
        .listStyle(.insetGrouped)
        .paperListBackground()
        .tint(Palette.accent)
    }

    @ViewBuilder
    private var mangaGrid: some View {
        if mangas.isEmpty {
            if isLoading {
                CoverPlaceholders()
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if let errorMessage {
                ScrollView {
                    EmptyStateView(
                        icon: "exclamationmark.triangle",
                        title: "Could not load",
                        message: errorMessage,
                        actionTitle: "Try again",
                        action: { Task { await load() } }
                    )
                    .padding(.top, 50)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    emptyState
                        .padding(.top, 50)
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
                }
            }
        }
    }

    private var emptyState: some View {
        EmptyStateView(
            icon: "tray",
            title: "Nothing here yet",
            message: query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !didApplyFilters
                ? "This source returned no titles."
                : "No titles match this search."
        )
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

        isLoading = true
        defer { isLoading = false }

        do {
            // Filters narrow a search, so with any applied the source is searched even for an
            // empty query instead of showing its popular list.
            let result: [Manga]
            if trimmed.isEmpty && !didApplyFilters {
                result = mode == .latest ? try await source.latest() : try await source.popular()
                store.storeListing(result, for: listingKey)
            } else {
                if !didLoadFilters {
                    _ = await loadFilters()
                }
                result = try await source.search(trimmed, filters: filters)
            }

            // A newer search has taken over while this one waited: its answer is the one shown.
            guard !Task.isCancelled else { return }
            mangas = result
        } catch {
            guard !Task.isCancelled else { return }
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
            } else {
                VStack(spacing: 0) {
                    if supportsLatest {
                        EditorialSegmentedControl(
                            segments: [
                                EditorialSegment(value: BrowseMode.popular, title: "Popular", icon: "flame"),
                                EditorialSegment(value: BrowseMode.latest, title: "Latest", icon: "sparkles"),
                            ],
                            selection: $mode
                        )
                        .padding(.horizontal, Space.edge)
                        .padding(.top, Space.tight)
                        .padding(.bottom, 4)
                    }

                    content
                }
            }
        }
        .background(ScreenBackground())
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
                                .foregroundStyle(Palette.subtle)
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
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if let errorMessage {
                ScrollView {
                    EmptyStateView(
                        icon: "exclamationmark.triangle",
                        title: "Could not load",
                        message: errorMessage,
                        actionTitle: "Try again",
                        action: { Task { await reload() } }
                    )
                    .padding(.top, 50)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    EmptyStateView(
                        icon: query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "tray" : "magnifyingglass",
                        title: query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "No titles here" : "Nothing found",
                        message: query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "This source returned no titles."
                            : "This source returned no titles for that search."
                    )
                    .padding(.top, 50)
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
                }
            }
            // A reload keeps the titles on screen and says it is working.
            .overlay(alignment: .top) {
                if isLoading {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(Palette.accent)
                }
            }
            .refreshable { await reload() }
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

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            let result: [Manga]
            if !trimmed.isEmpty {
                result = try await source.search(trimmed, in: subSourceID)
            } else if mode == .latest, supportsLatest {
                result = try await source.latest(in: subSourceID)
                store.storeListing(result, for: listingKey)
            } else {
                result = try await source.popular(in: subSourceID)
                store.storeListing(result, for: listingKey)
            }
            guard !Task.isCancelled else { return }
            mangas = result
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }
}
