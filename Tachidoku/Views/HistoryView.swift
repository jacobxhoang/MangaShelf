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
                    ForEach(section.entries) { row in
                        Button {
                            reading = HistoryReading(manga: row.entry.manga, chapter: row.entry.chapter)
                        } label: {
                            rowView(row)
                        }
                        .buttonStyle(PressedButtonStyle())
                        .listRowSeparator(.hidden, edges: .top)
                        .swipeActions(edge: .trailing) {
                            Button {
                                entryToDelete = row.entry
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

    private func rowView(_ row: HistoryRow) -> some View {
        let entry = row.entry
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

                if row.additionalCount > 0 {
                    Text("+\(row.additionalCount) more")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .contentTransition(.numericText())
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabel(entry: entry, detail: detail, row: row))
    }

    private func accessibilityLabel(entry: HistoryEntry, detail: String, row: HistoryRow) -> String {
        if row.additionalCount > 0 {
            return "\(entry.manga.title), \(detail), +\(row.additionalCount) more"
        }
        return "\(entry.manga.title), \(detail)"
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
        return pieces.joined(separator: " · ")
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(date: .abbreviated, time: .omitted)
    }

    /// The history entries the search leaves, grouped by the day they were read, newest first.
    /// Like Aidoku, each title shows only its most recent chapter for the day, with a count of
    /// the other chapters read that day.
    private var sections: [HistorySection] {
        let calendar = Calendar.current
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let history = trimmed.isEmpty
            ? store.history
            : store.history.filter { entry in
                entry.manga.title.localizedCaseInsensitiveContains(trimmed)
            }

        var grouped: [Date: [HistoryEntry]] = [:]
        for entry in history {
            let day = calendar.startOfDay(for: entry.date)
            grouped[day, default: []].append(entry)
        }
        return grouped.keys
            .sorted(by: >)
            .map { day in
                HistorySection(day: day, entries: rows(for: grouped[day] ?? []))
            }
    }

    private func rows(for entries: [HistoryEntry]) -> [HistoryRow] {
        let sorted = entries.sorted { $0.date > $1.date }
        var counts: [String: Int] = [:]
        var rows: [HistoryRow] = []
        for entry in sorted {
            let mangaID = entry.manga.id
            if counts[mangaID] != nil {
                counts[mangaID, default: 0] += 1
                continue
            }
            counts[mangaID] = 0
            rows.append(HistoryRow(entry: entry, additionalCount: 0))
        }
        for index in rows.indices {
            let extra = counts[rows[index].entry.manga.id] ?? 0
            rows[index] = HistoryRow(entry: rows[index].entry, additionalCount: extra)
        }
        return rows
    }
}

private struct HistoryRow: Identifiable {
    let entry: HistoryEntry
    let additionalCount: Int

    var id: String { entry.id }
}

private struct HistorySection: Identifiable {
    let day: Date
    let entries: [HistoryRow]

    var id: Date { day }
}

/// A chapter to reopen in the reader.
private struct HistoryReading: Identifiable {
    let manga: Manga
    let chapter: Chapter

    var id: String { chapter.id }
}
