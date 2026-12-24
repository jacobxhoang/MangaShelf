//
//  HistoryView.swift
//  Yomu
//
//  Every chapter that has been opened, newest first, with the page it reached.
//

import SwiftUI

struct HistoryView: View {
    /// A tab's root screen shows the large title; pushed from More it keeps the compact one.
    var showsLargeTitle = false

    @Environment(AppStore.self) private var store

    @State private var reading: HistoryReading?
    @State private var showsClearDialog = false

    var body: some View {
        Group {
            if store.history.isEmpty {
                ContentUnavailableView {
                    Label("Nothing read yet", systemImage: "clock.arrow.circlepath")
                } description: {
                    Text("Every chapter or episode you open lands here, with where you stopped.")
                }
            } else {
                list
            }
        }
        .navigationTitle("History")
        .navigationBarTitleDisplayMode(showsLargeTitle ? .large : .inline)
        .toolbar {
            if !store.history.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Clear", role: .destructive) {
                        showsClearDialog = true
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
        .fullScreenCover(item: $reading) { request in
            if store.source(id: request.manga.sourceID)?.kind == .anime {
                AnimePlayerView(manga: request.manga, episode: request.chapter)
            } else {
                ReaderView(manga: request.manga, chapter: request.chapter)
            }
        }
    }

    private var list: some View {
        List {
            ForEach(store.history) { entry in
                Button {
                    reading = HistoryReading(manga: entry.manga, chapter: entry.chapter)
                } label: {
                    row(entry)
                }
                .buttonStyle(PressedButtonStyle())
                .swipeActions(edge: .trailing) {
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        store.removeFromHistory(entry)
                    }
                }
            }
        }
        .listStyle(.plain)
    }

    private func row(_ entry: HistoryEntry) -> some View {
        let isAnime = store.source(id: entry.manga.sourceID)?.kind == .anime
        let date = entry.date.formatted(date: .abbreviated, time: .shortened)
        let detail = isAnime
            ? "Watched · \(date)"
            : "Page \(entry.page + 1) of \(entry.total) · \(date)"

        return HStack(spacing: Space.snug) {
            MangaCover(manga: entry.manga, source: store.source(id: entry.manga.sourceID))
                .frame(width: 44)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.chapter.name)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(entry.manga.title)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.chapter.name), \(entry.manga.title), \(detail)")
    }
}

/// A chapter to reopen in the reader.
private struct HistoryReading: Identifiable {
    let manga: Manga
    let chapter: Chapter

    var id: String { chapter.id }
}
