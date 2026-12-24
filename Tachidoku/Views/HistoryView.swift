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
                ScrollView {
                    EmptyStateView(
                        icon: "clock.arrow.circlepath",
                        title: "Nothing read yet",
                        message: "Every chapter or episode you open lands here, with where you stopped."
                    )
                    .padding(.top, 60)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list
            }
        }
        .background(ScreenBackground())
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
            ForEach(days) { day in
                Section {
                    ForEach(day.entries) { entry in
                        Button {
                            reading = HistoryReading(manga: entry.manga, chapter: entry.chapter)
                        } label: {
                            row(entry)
                        }
                        .buttonStyle(PressedButtonStyle())
                        .listRowBackground(Palette.surface)
                        .listRowSeparatorTint(Palette.hairline)
                        .swipeActions(edge: .trailing) {
                            Button("Remove", systemImage: "trash", role: .destructive) {
                                store.removeFromHistory(entry)
                            }
                        }
                    }
                } header: {
                    Text(dayTitle(day.day))
                        .font(TypeScale.eyebrow)
                        .tracking(1.2)
                        .foregroundStyle(Palette.muted)
                        .textCase(nil)
                }
            }
        }
        .listStyle(.insetGrouped)
        .paperListBackground()
    }

    private struct HistoryDay: Identifiable {
        let day: Date
        let entries: [HistoryEntry]

        var id: Date { day }
    }

    private var days: [HistoryDay] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: store.history) { calendar.startOfDay(for: $0.date) }
        return grouped.keys
            .sorted(by: >)
            .map { day in
                HistoryDay(
                    day: day,
                    entries: (grouped[day] ?? []).sorted { $0.date > $1.date }
                )
            }
    }

    private func dayTitle(_ day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
    }

    private func row(_ entry: HistoryEntry) -> some View {
        let isAnime = store.source(id: entry.manga.sourceID)?.kind == .anime
        let time = entry.date.formatted(date: .omitted, time: .shortened)
        let detail = isAnime
            ? "Watched · \(time)"
            : "Page \(entry.page + 1) of \(entry.total) · \(time)"

        return HStack(spacing: 12) {
            MangaCover(manga: entry.manga, source: store.source(id: entry.manga.sourceID))
                .frame(width: 46)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.chapter.name)
                    .font(.system(size: 15, weight: .semibold, design: .serif))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .multilineTextAlignment(.leading)

                Text(entry.manga.title)
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)

                Text(detail)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Palette.subtle)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Image(systemName: isAnime ? "play.circle.fill" : "book.circle.fill")
                .font(.title3)
                .foregroundStyle(Palette.accent.opacity(0.85))
                .accessibilityHidden(true)
        }
        .padding(.vertical, 4)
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
