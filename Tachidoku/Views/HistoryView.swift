//
//  HistoryView.swift
//  Yomu
//
//  Every chapter that has been opened, newest first, grouped by day, with the page it reached.
//

import SwiftUI

struct HistoryView: View {
    /// A tab's root screen shows the large title; pushed from More it keeps the compact one.
    var showsLargeTitle = false

    @Environment(AppStore.self) private var store

    @State private var query = ""
    @State private var reading: HistoryReading?
    @State private var showsClearDialog = false
    @State private var entryToDelete: HistoryEntry?
    @State private var showsDeleteDialog = false

    var body: some View {
        Group {
            if store.history.isEmpty {
                emptyState
            } else if sections.isEmpty {
                noMatchState
            } else {
                list
            }
        }
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(showsLargeTitle ? .large : .inline)
        .searchable(text: $query, prompt: "Search history")
        .toolbar {
            if !store.history.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showsClearDialog = true
                    } label: {
                        Label("Clear history", systemImage: "trash")
                    }
                }
            }
        }
        .confirmationDialog(
            "Clear the reading history?",
            isPresented: $showsClearDialog,
            titleVisibility: .visible
        ) {
            Button("Clear history", role: .destructive) {
                store.clearHistory()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your library, progress and read marks stay.")
        }
        .confirmationDialog(
            "Remove from history?",
            isPresented: $showsDeleteDialog,
            titleVisibility: .visible,
            presenting: entryToDelete
        ) { entry in
            Button("Remove entry", role: .destructive) {
                store.removeFromHistory(entry)
            }
            Button("Remove all chapters", role: .destructive) {
                store.removeMangaFromHistory(entry.manga)
            }
            Button("Cancel", role: .cancel) {}
        } message: { entry in
            Text("Remove only this chapter, or every chapter of \(entry.manga.title) from your history?")
        }
        .fullScreenCover(item: $reading) { request in
            if store.source(id: request.manga.sourceID)?.kind == .anime {
                AnimePlayerView(manga: request.manga, episode: request.chapter)
            } else {
                ReaderView(manga: request.manga, chapter: request.chapter)
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Nothing read yet", systemImage: "book.fill")
        } description: {
            Text("Every chapter or episode you open lands here, with where you stopped.")
        }
    }

    private var noMatchState: some View {
        ContentUnavailableView {
            Label("Nothing matches", systemImage: "magnifyingglass")
        } description: {
            Text("No history entry matches that search.")
        } actions: {
            Button("Clear search") { query = "" }
                .buttonStyle(.borderedProminent)
        }
    }

    private var list: some View {
        List {
            ForEach(sections) { section in
                Section {
                    ForEach(section.entries) { entry in
                        Button {
                            reading = HistoryReading(manga: entry.manga, chapter: entry.chapter)
                        } label: {
                            row(entry)
                        }
                        .buttonStyle(PressedButtonStyle())
                        .listRowSeparator(.hidden, edges: .top)
                        .swipeActions(edge: .trailing) {
                            Button {
                                entryToDelete = entry
                                showsDeleteDialog = true
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                            .tint(.red)
                        }
                    }
                } header: {
                    Text(dayTitle(section.day))
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .textCase(nil)
                }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.defaultMinListRowHeight, 1)
    }

    private func row(_ entry: HistoryEntry) -> some View {
        let isAnime = store.source(id: entry.manga.sourceID)?.kind == .anime
        let detail = subtitle(entry, isAnime: isAnime)

        return HStack(spacing: Space.snug) {
            MangaCover(
                manga: entry.manga,
                source: store.source(id: entry.manga.sourceID),
                cornerRadius: 5
            )
            .frame(width: 56)

            VStack(alignment: .leading, spacing: 4) {
                Text(entry.manga.title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.manga.title), \(detail)")
    }

    private func subtitle(_ entry: HistoryEntry, isAnime: Bool) -> String {
        var pieces: [String] = []
        let chapterName = entry.chapter.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !chapterName.isEmpty {
            pieces.append(chapterName)
        } else {
            pieces.append(
                isAnime
                    ? "Episode \(entry.chapter.numberText)"
                    : "Chapter \(entry.chapter.numberText)"
            )
        }
        if !isAnime, entry.total > 0 {
            pieces.append("Page \(entry.page + 1) of \(entry.total)")
        }
        pieces.append(entry.date.formatted(date: .omitted, time: .shortened))
        return pieces.joined(separator: " - ")
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(date: .abbreviated, time: .omitted)
    }

    /// The history entries the search leaves, grouped by the day they were read, newest first.
    private var sections: [HistorySection] {
        let calendar = Calendar.current
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let history = trimmed.isEmpty
            ? store.history
            : store.history.filter { entry in
                entry.manga.title.localizedCaseInsensitiveContains(trimmed)
                    || entry.chapter.name.localizedCaseInsensitiveContains(trimmed)
            }

        var grouped: [Date: [HistoryEntry]] = [:]
        for entry in history {
            let day = calendar.startOfDay(for: entry.date)
            grouped[day, default: []].append(entry)
        }
        return grouped.keys
            .sorted(by: >)
            .map { HistorySection(day: $0, entries: grouped[$0] ?? []) }
    }
}

private struct HistorySection: Identifiable {
    let day: Date
    let entries: [HistoryEntry]

    var id: Date { day }
}

/// A chapter to reopen in the reader.
private struct HistoryReading: Identifiable {
    let manga: Manga
    let chapter: Chapter

    var id: String { chapter.id }
}
