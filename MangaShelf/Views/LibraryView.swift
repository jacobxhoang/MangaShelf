//
//  LibraryView.swift
//  MangaShelf
//

import SwiftUI

struct LibraryView: View {
    @Environment(AppStore.self) private var store
    @State private var query = ""

    private var entries: [LibraryEntry] {
        let sorted = store.library.sorted {
            $0.manga.title.localizedStandardCompare($1.manga.title) == .orderedAscending
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return sorted }

        return sorted.filter { $0.manga.title.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.library.isEmpty {
                    emptyState
                } else {
                    grid
                }
            }
            .navigationTitle("Library")
            .searchable(text: $query, prompt: "Search library")
            .navigationDestination(for: Manga.self) { manga in
                MangaDetailView(manga: manga)
            }
        }
    }

    private var grid: some View {
        MangaGrid {
            ForEach(entries) { entry in
                NavigationLink(value: entry.manga) {
                    LibraryCell(entry: entry)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button("Remove from library", systemImage: "trash", role: .destructive) {
                        store.removeFromLibrary(entry.manga)
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Your library is empty", systemImage: "books.vertical")
        } description: {
            Text("Add titles from Browse, or import a folder of images.")
        } actions: {
            Button("Browse sources") {
                store.selectedTab = .browse
            }
            .buttonStyle(.borderedProminent)
        }
    }
}

private struct LibraryCell: View {
    let entry: LibraryEntry

    @Environment(AppStore.self) private var store

    var body: some View {
        MangaGridCell(
            manga: entry.manga,
            source: store.source(id: entry.manga.sourceID),
            subtitle: subtitle
        )
    }

    private var subtitle: String? {
        if let progress = store.readingProgress(for: entry.manga) {
            return "Page \(progress.pageIndex + 1) of \(progress.totalPages)"
        }
        return entry.manga.status.title
    }
}
