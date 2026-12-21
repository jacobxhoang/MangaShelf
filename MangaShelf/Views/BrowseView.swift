//
//  BrowseView.swift
//  MangaShelf
//

import SwiftUI
import UniformTypeIdentifiers

struct SourceRoute: Hashable {
    let id: String
}

struct SubSourceRoute: Hashable {
    let sourceID: String
    let subSourceID: String
    let name: String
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

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(store.scriptedSources) { script in
                        NavigationLink(value: SourceRoute(id: script.id)) {
                            SourceRow(item: SourceSummary(source: script, itemCount: 0))
                        }
                        .contextMenu {
                            if !script.isBuiltIn {
                                Button("Remove source", systemImage: "trash", role: .destructive) {
                                    store.removeScript(script)
                                }
                            }
                        }
                    }
                } header: {
                    Text("On-device sources")
                } footer: {
                    Text("JavaScript sources that run entirely on this device. Add one from the Files app with the + button.")
                }

                Section {
                    ForEach(store.sourceSummaries.filter { !($0.id.hasPrefix("js:")) }) { item in
                        NavigationLink(value: SourceRoute(id: item.id)) {
                            SourceRow(item: item)
                        }
                    }
                } header: {
                    Text("Sources")
                } footer: {
                    Text("Mihon extensions run on your Suwayomi server; add its address under More. Sample pages are drawn on device, and Local files reads folders and .cbz archives you import.")
                }
            }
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
                    title: route.name
                )
            }
            .navigationDestination(for: Manga.self) { manga in
                MangaDetailView(manga: manga)
            }
        }
    }
}

private struct SourceRow: View {
    let item: SourceSummary

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: item.symbol)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 36, height: 36)
                .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.body.weight(.medium))
                Text(item.summary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            if item.itemCount > 0 {
                Text("\(item.itemCount)")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 3)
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
    @State private var isImporting = false
    @State private var errorMessage: String?

    private var source: (any MangaSource)? { store.source(id: sourceID) }

    /// What the importer takes for local files: a folder, images, or a .cbz archive.
    private var localTypes: [UTType] {
        var types: [UTType] = [.folder, .image, .zip]
        if let cbz = UTType(filenameExtension: "cbz") {
            types.insert(cbz, at: 0)
        }
        return types
    }

    private var visibleSubSources: [SubSource] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return subSources }
        return subSources.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        Group {
            if subSources.isEmpty {
                mangaGrid
            } else {
                subSourceList
            }
        }
        .navigationTitle(source?.name ?? "Source")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: subSources.isEmpty ? "Search source" : "Search extensions")
        .navigationDestination(for: Manga.self) { manga in
            MangaDetailView(manga: manga)
        }
        .toolbar {
            if sourceID == store.localSource.id {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        isImporting = true
                    } label: {
                        Label("Import", systemImage: "plus")
                    }
                }
            }
        }
        .task(id: query) {
            await load()
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: localTypes,
            allowsMultipleSelection: true
        ) { result in
            handleImport(result)
        }
        .alert(
            "Could not load",
            isPresented: Binding(
                get: { errorMessage != nil },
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
                        name: subSource.name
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
                Text("\(subSources.count) extensions installed on the server.")
            }
        }
    }

    @ViewBuilder
    private var mangaGrid: some View {
        if mangas.isEmpty {
            emptyState
        } else {
            MangaGrid {
                ForEach(mangas) { manga in
                    NavigationLink(value: manga) {
                        MangaGridCell(manga: manga, source: source, subtitle: manga.status.title)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            if isLoading {
                ProgressView()
            } else {
                ContentUnavailableView {
                    Label("Nothing here yet", systemImage: "tray")
                } description: {
                    Text(sourceID == store.localSource.id
                         ? "Import a folder of images or a .cbz archive from the Files app."
                         : "No titles match this search.")
                } actions: {
                    if sourceID == store.localSource.id {
                        Button("Import files") { isImporting = true }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 320)
    }

    private func load() async {
        guard let source else { return }

        // A source that holds other sources (Suwayomi) is asked once for them.
        if !didLoadSubSources {
            didLoadSubSources = true

            do {
                subSources = try await source.subSources()
            } catch {
                errorMessage = error.localizedDescription
            }

            if !subSources.isEmpty {
                isLoading = false
                return
            }
        }

        guard subSources.isEmpty else { return }

        if mangas.isEmpty {
            isLoading = true
        }
        defer { isLoading = false }

        do {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            mangas = trimmed.isEmpty ? try await source.popular() : try await source.search(trimmed)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            do {
                _ = try store.importLocal(urls: urls)
                Task { await load() }
            } catch {
                errorMessage = error.localizedDescription
            }
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }
}

/// Browsing one Mihon extension's catalogue through the server.
struct SubSourceBrowserView: View {
    let sourceID: String
    let subSourceID: String
    let title: String

    @Environment(AppStore.self) private var store

    @State private var mangas: [Manga] = []
    @State private var query = ""
    @State private var isLoading = true
    @State private var errorMessage: String?

    private var source: (any MangaSource)? { store.source(id: sourceID) }

    var body: some View {
        Group {
            if mangas.isEmpty {
                VStack {
                    if isLoading {
                        ProgressView()
                    } else {
                        ContentUnavailableView {
                            Label("Nothing found", systemImage: "magnifyingglass")
                        } description: {
                            Text("This source returned no titles for that search.")
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                MangaGrid {
                    ForEach(mangas) { manga in
                        NavigationLink(value: manga) {
                            MangaGridCell(manga: manga, source: source, subtitle: manga.status.title)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $query, prompt: "Search \(title)")
        .task(id: query) {
            await reload()
        }
        .alert(
            "Could not load",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { newValue in if !newValue { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func reload() async {
        guard let source else { return }

        if mangas.isEmpty {
            isLoading = true
        }
        defer { isLoading = false }

        do {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            mangas = trimmed.isEmpty
                ? try await source.popular(in: subSourceID)
                : try await source.search(trimmed, in: subSourceID)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
