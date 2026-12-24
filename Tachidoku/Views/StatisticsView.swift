//
//  StatisticsView.swift
//  Yomu
//
//  Mihon's Statistics: the time read, the chapters and titles read, the titles kept in the
//  library and the ones read most. Everything is added up from what the app already holds —
//  the library, the read marks and the reader's own time keeping.
//

import SwiftUI

struct StatisticsView: View {
    @Environment(AppStore.self) private var store

    private var time: ReadingTime { store.readingTime }

    /// Titles that have at least one chapter marked read.
    private var titlesRead: Int {
        Set(store.readChapters.compactMap { Self.mangaID(of: $0) }).count
    }

    /// The titles read most: the library's titles, by how many of their chapters are read.
    private var mostRead: [(manga: Manga, chapters: Int)] {
        let counts = Self.chaptersByTitle(store.readChapters)
        return store.library
            .compactMap { entry -> (manga: Manga, chapters: Int)? in
                guard let count = counts[entry.manga.id], count > 0 else { return nil }
                return (entry.manga, count)
            }
            .sorted { left, right in
                left.chapters == right.chapters
                    ? left.manga.title.localizedStandardCompare(right.manga.title) == .orderedAscending
                    : left.chapters > right.chapters
            }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                timeCard
                libraryCard

                if !mostRead.isEmpty {
                    mostReadCard
                }

                if store.library.isEmpty && store.readChapters.isEmpty {
                    Panel(padding: 4) {
                        EmptyStateView(
                            icon: "chart.bar",
                            title: "Nothing read yet",
                            message: "Add a title to the library and read a chapter, and what was read adds up here."
                        )
                    }
                }
            }
            .padding(.horizontal, Space.edge)
            .padding(.top, Space.tight)
            .padding(.bottom, Space.section)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(ScreenBackground())
        .navigationTitle("Statistics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink {
                    YearRecapView()
                } label: {
                    Label("Year in Reading", systemImage: "trophy")
                }
            }
        }
    }

    private var timeCard: some View {
        Panel(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow("Reading time")
                    Text(ReadingTime.formatted(time.allTime))
                        .font(.system(size: 40, weight: .bold, design: .serif))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Text("All time")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }

                HStack(spacing: 10) {
                    StatTile(value: ReadingTime.formatted(time.today), label: "Today")
                    StatTile(value: ReadingTime.formatted(time.thisWeek), label: "This week")
                    StatTile(value: "\(time.daysRead)", label: "Days read")
                }
            }
        }
    }

    private var libraryCard: some View {
        Panel(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                Eyebrow("Library")
                HStack(spacing: 10) {
                    StatTile(value: "\(store.library.count)", label: "Titles in library")
                    StatTile(value: "\(titlesRead)", label: "Titles read")
                    StatTile(value: "\(store.readChapters.count)", label: "Chapters read")
                }
            }
        }
    }

    private var mostReadCard: some View {
        Panel(padding: 0) {
            VStack(alignment: .leading, spacing: 0) {
                SectionTitle("Most read")
                    .padding(.horizontal, 16)
                    .padding(.top, 16)
                    .padding(.bottom, 4)

                ForEach(Array(mostRead.prefix(10).enumerated()), id: \.element.manga.id) { index, item in
                    NavigationLink {
                        MangaDetailView(manga: item.manga)
                    } label: {
                        HStack(spacing: 12) {
                            MangaCover(manga: item.manga, source: store.source(id: item.manga.sourceID))
                                .frame(width: 42)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.manga.title)
                                    .font(.system(size: 15, weight: .semibold, design: .serif))
                                    .foregroundStyle(Palette.ink)
                                    .lineLimit(1)
                                    .multilineTextAlignment(.leading)
                                Text(variableCount(item.chapters))
                                    .font(.caption)
                                    .foregroundStyle(Palette.muted)
                            }

                            Spacer(minLength: 8)

                            Text("\(item.chapters)")
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(Palette.accent)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Palette.accent.opacity(0.12), in: Capsule())

                            RowChevron()
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressedButtonStyle())

                    if index < min(mostRead.count, 10) - 1 {
                        RowDivider(inset: 70)
                    }
                }
                .padding(.bottom, 6)
            }
        }
    }

    private func variableCount(_ count: Int) -> String {
        count == 1 ? "1 chapter" : "\(count) chapters"
    }

    /// The title a read chapter belongs to: a chapter's id starts with its title's id and a bar.
    static func mangaID(of chapterID: String) -> String? {
        guard let bar = chapterID.firstIndex(of: "|") else { return nil }
        let id = String(chapterID[..<bar])
        return id.isEmpty ? nil : id
    }

    /// How many read chapters each title has, by the title's id.
    static func chaptersByTitle(_ readChapters: Set<String>) -> [String: Int] {
        var counts: [String: Int] = [:]
        for chapterID in readChapters {
            guard let id = mangaID(of: chapterID) else { continue }
            counts[id, default: 0] += 1
        }
        return counts
    }
}
