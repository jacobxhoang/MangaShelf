//
//  MangaDetailView.swift
//  MangaShelf
//

import SwiftUI

struct MangaDetailView: View {
    let manga: Manga

    @Environment(AppStore.self) private var store

    @State private var chapters: [Chapter] = []
    @State private var isLoading = true
    @State private var reading: Chapter?
    @State private var loadError: String?
    @State private var showsFullSummary = false

    /// A summary longer than this gets a way to open it; shorter ones are read whole.
    private let summaryPreviewLength = 180

    private var sortedChapters: [Chapter] {
        chapters.sorted { $0.number > $1.number }
    }

    private var resumeChapter: Chapter? {
        if let saved = store.readingProgress(for: manga),
           let matching = chapters.first(where: { $0.url == saved.chapterURL }) {
            return matching
        }
        return chapters.min { $0.number < $1.number }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Space.section) {
                header
                actionRow
                if !manga.genres.isEmpty {
                    Text(manga.genres.joined(separator: " · "))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                if !manga.summary.isEmpty {
                    summary
                }
                downloadsRow
                chapterSection
            }
            .padding(Space.edge)
        }
        .navigationTitle(manga.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .fullScreenCover(item: $reading) { chapter in
            ReaderView(manga: manga, chapter: chapter)
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: Space.edge) {
            MangaCover(manga: manga, source: store.source(id: manga.sourceID))
                .frame(width: 112)

            VStack(alignment: .leading, spacing: 6) {
                Text(manga.title)
                    .font(.title3.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)

                Text(manga.authorLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Text(manga.status.title)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.15), in: Capsule())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Three lines of summary, with a way to open the rest so the chapter list
    /// stays within reach.
    private var summary: some View {
        VStack(alignment: .leading, spacing: Space.tight) {
            Text(manga.summary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(showsFullSummary ? nil : 3)

            if manga.summary.count > summaryPreviewLength {
                Button(showsFullSummary ? "Less" : "More") {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showsFullSummary.toggle()
                    }
                }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button {
                reading = resumeChapter
            } label: {
                Label(primaryTitle, systemImage: "book.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(chapters.isEmpty)

            Button {
                if store.isInLibrary(manga) {
                    store.removeFromLibrary(manga)
                } else {
                    store.addToLibrary(manga)
                }
            } label: {
                Image(systemName: store.isInLibrary(manga) ? "checkmark" : "plus")
                    .frame(width: 24)
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .accessibilityLabel(store.isInLibrary(manga) ? "Remove from library" : "Add to library")
        }
    }

    private var primaryTitle: String {
        if let saved = store.readingProgress(for: manga),
           chapters.contains(where: { $0.url == saved.chapterURL }) {
            return "Continue"
        }
        return "Start reading"
    }

    // MARK: - Downloads

    /// What has been kept offline for this manga.
    private var downloadsRow: some View {
        HStack(spacing: Space.snug) {
            Image(systemName: "arrow.down.circle")
                .foregroundStyle(.tint)
            Text("Downloads")
            Spacer(minLength: Space.tight)
            Text(downloadSummary)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private var downloadSummary: String {
        let saved = store.downloads.entries(for: manga.id)
        let active = store.downloads.pendingCount(for: manga.id)

        var pieces: [String] = []
        if !saved.isEmpty {
            let size = ByteCountFormatter.string(
                fromByteCount: saved.reduce(0) { $0 + $1.byteCount },
                countStyle: .file
            )
            let count = saved.count == 1 ? "1 chapter" : "\(saved.count) chapters"
            pieces.append("\(count) · \(size)")
        }
        if active > 0 {
            pieces.append("\(active) in progress")
        }
        return pieces.isEmpty ? "None" : pieces.joined(separator: " · ")
    }

    /// Unread chapters with nothing downloaded or waiting yet.
    private var unreadChapters: [Chapter] {
        chapters.filter { !store.isRead($0) && store.downloads.canDownload($0) }
    }

    @ViewBuilder
    private func downloadBadge(_ state: DownloadStore.State) -> some View {
        switch state {
        case .queued:
            Image(systemName: "clock")
                .foregroundStyle(.secondary)
                .accessibilityLabel("Queued to download")
        case .downloading:
            ProgressView()
                .controlSize(.mini)
                .accessibilityLabel("Downloading")
        case .downloaded:
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(.tint)
                .accessibilityLabel("Downloaded")
        case .failed(_):
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .accessibilityLabel("Download failed")
        }
    }

    private var chapterSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Chapters")
                    .font(.headline)
                Spacer()
                if isLoading {
                    ProgressView()
                } else {
                    Text("\(chapters.count)")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.bottom, Space.inline)

            if !isLoading && !unreadChapters.isEmpty {
                Button {
                    store.downloads.enqueue(chapters: unreadChapters, manga: manga)
                } label: {
                    Label(
                        unreadChapters.count == 1
                            ? "Download unread chapter"
                            : "Download \(unreadChapters.count) unread chapters",
                        systemImage: "arrow.down.circle"
                    )
                    .font(.subheadline.weight(.medium))
                }
                .padding(.bottom, Space.tight)
            }

            if let loadError {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Chapters could not be loaded", systemImage: "exclamationmark.triangle")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.orange)
                    Text(loadError)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Try again") {
                        Task { await reload() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.vertical, 10)
            }

            ForEach(Array(sortedChapters.enumerated()), id: \.element.id) { index, chapter in
                Button {
                    reading = chapter
                } label: {
                    chapterRow(chapter)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if store.isRead(chapter) {
                        Button("Mark unread", systemImage: "circle") {
                            store.markUnread(chapter)
                        }
                    } else {
                        Button("Mark read", systemImage: "checkmark.circle") {
                            store.markRead(chapter, manga: manga)
                        }
                    }

                    if store.downloads.state(of: chapter) == .downloaded {
                        Button("Remove download", systemImage: "trash", role: .destructive) {
                            store.downloads.remove(key: chapter.id)
                        }
                    } else if store.downloads.canDownload(chapter) {
                        Button("Download chapter", systemImage: "arrow.down.circle") {
                            store.downloads.enqueue(chapter, manga: manga)
                        }
                    }
                }

                if index < sortedChapters.count - 1 {
                    Divider()
                }
            }
        }
    }

    private func chapterRow(_ chapter: Chapter) -> some View {
        let isRead = store.isRead(chapter)

        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(isRead ? Color.accentColor.opacity(0.15) : Color.secondary.opacity(0.10))
                Text("\(Int(chapter.number))")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(isRead ? Color.accentColor : Color.secondary)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 2) {
                Text(chapter.name)
                    .font(.subheadline)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(chapter.dateUpload.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if let saved = store.readingProgress(for: manga), saved.chapterURL == chapter.url {
                Text("p. \(saved.pageIndex + 1)")
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            if let state = store.downloads.state(of: chapter) {
                downloadBadge(state)
            }
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    private func reload() async {
        chapters = []
        loadError = nil
        await load()
    }

    /// The chapters that have been kept offline, rebuilt from the downloads so
    /// the list can still be read with no network.
    private var downloadedChapters: [Chapter] {
        store.downloads.entries(for: manga.id).map { entry in
            Chapter(
                mangaID: manga.id,
                url: entry.chapterURL,
                name: entry.chapterName,
                number: entry.chapterNumber,
                dateUpload: entry.dateUpload
            )
        }
    }

    private func load() async {
        guard chapters.isEmpty else { return }
        isLoading = true

        defer { isLoading = false }

        guard let source = store.source(id: manga.sourceID) else { return }

        do {
            chapters = try await source.chapters(for: manga)
            loadError = nil
        } catch {
            let saved = downloadedChapters
            if !saved.isEmpty {
                // Offline: the chapters that are kept here are still readable.
                chapters = saved
                loadError = nil
            } else {
                chapters = []
                // Say what went wrong instead of showing a silent empty list.
                loadError = error.localizedDescription
            }
        }
    }
}
