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
        List {
            Section("Reading") {
                LabeledContent("Today", value: ReadingTime.formatted(time.today))
                LabeledContent("This week", value: ReadingTime.formatted(time.thisWeek))
                LabeledContent("All time", value: ReadingTime.formatted(time.allTime))
                LabeledContent("Days read", value: "\(time.daysRead)")
            }

            Section("Library") {
                LabeledContent("Titles in library", value: "\(store.library.count)")
                LabeledContent("Titles read", value: "\(titlesRead)")
                LabeledContent("Chapters read", value: "\(store.readChapters.count)")
            }

            if !mostRead.isEmpty {
                Section("Most read") {
                    ForEach(mostRead.prefix(10), id: \.manga.id) { item in
                        NavigationLink {
                            MangaDetailView(manga: item.manga)
                        } label: {
                            LabeledContent {
                                Text("\(item.chapters)")
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.manga.title)
                                        .lineLimit(1)
                                    Text(variableCount(item.chapters))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }

            if store.library.isEmpty && store.readChapters.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label("Nothing read yet", systemImage: "chart.bar")
                    } description: {
                        Text("Add a title to the library and read a chapter, and what was read adds up here.")
                    }
                    .listRowBackground(Color.clear)
                }
            }
        }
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
