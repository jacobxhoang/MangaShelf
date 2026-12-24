//
//  DownloadsView.swift
//  Yomu
//
//  What has been saved for reading offline: the chapters downloading now, the
//  ones kept in the app's container, their size, and a way to remove one.
//

import SwiftUI

struct DownloadsView: View {
    /// When set, only this title's downloads are listed, as the row on its page asks.
    var mangaID: String? = nil
    var mangaTitle: String? = nil

    @Environment(AppStore.self) private var store

    @State private var showsRemoveAllDialog = false
    @State private var reading: DownloadReading?

    private var pending: [DownloadStore.Pending] {
        store.downloads.pending.filter { mangaID == nil || $0.mangaID == mangaID }
    }

    private var downloaded: [DownloadStore.Entry] {
        store.downloads.entries
            .filter { mangaID == nil || $0.mangaID == mangaID }
            .sorted { $0.completedAt > $1.completedAt }
    }

    private var failedCount: Int {
        pending.reduce(0) { total, item in
            if case .failed = item.state { return total + 1 }
            return total
        }
    }

    private var totalSize: String {
        let bytes = downloaded.reduce(into: Int64.zero) { $0 += $1.byteCount }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    var body: some View {
        Group {
            if pending.isEmpty && downloaded.isEmpty {
                ScrollView {
                    EmptyStateView(
                        icon: "arrow.down.circle",
                        title: "No downloads yet",
                        message: mangaTitle.map { "No chapters of “\($0)” are saved yet. Download one from its chapter list to read it offline." }
                            ?? "Download a chapter from a manga’s chapter list to read it offline."
                    )
                    .padding(.top, 60)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                list
            }
        }
        .background(ScreenBackground())
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !downloaded.isEmpty || failedCount > 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if failedCount > 0 {
                            Button("Retry failed downloads", systemImage: "arrow.clockwise") {
                                retryFailed()
                            }

                            Divider()
                        }

                        if !downloaded.isEmpty {
                            Button("Remove read chapters", systemImage: "checkmark.circle") {
                                removeReadChapters()
                            }
                            .disabled(!downloaded.contains { entry in
                                store.readChapters.contains("\(entry.mangaID)|\(entry.chapterURL)")
                            })

                            Button("Remove all downloads", systemImage: "trash", role: .destructive) {
                                showsRemoveAllDialog = true
                            }
                        }
                    } label: {
                        Label("More", systemImage: "ellipsis.circle")
                    }
                }
            }
        }
        .confirmationDialog(
            mangaTitle == nil ? "Remove every downloaded chapter?" : "Remove every downloaded chapter of this title?",
            isPresented: $showsRemoveAllDialog,
            titleVisibility: .visible
        ) {
            Button("Remove all", role: .destructive) {
                for entry in downloaded {
                    store.downloads.remove(entry)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The files are deleted from this device. The titles stay in your library.")
        }
        .fullScreenCover(item: $reading) { request in
            ReaderView(manga: request.manga, chapter: request.chapter)
        }
    }

    private var list: some View {
        List {
            if !pending.isEmpty {
                Section {
                    ForEach(pending) { item in
                        pendingRow(item)
                            .listRowBackground(Palette.surface)
                            .listRowSeparatorTint(Palette.hairline)
                            .swipeActions(edge: .trailing) {
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    store.downloads.remove(key: item.key)
                                }
                            }
                            .swipeActions(edge: .leading) {
                                if case .failed = item.state {
                                    Button("Retry", systemImage: "arrow.clockwise") {
                                        store.downloads.retry(key: item.key)
                                    }
                                    .tint(Palette.accent)
                                }
                            }
                    }
                } header: {
                    Text("In progress")
                        .font(TypeScale.eyebrow)
                        .tracking(1.2)
                        .foregroundStyle(Palette.muted)
                        .textCase(nil)
                }
            }

            if !downloaded.isEmpty {
                Section {
                    ForEach(downloaded) { entry in
                        Button {
                            open(entry)
                        } label: {
                            row(entry)
                        }
                        .buttonStyle(PressedButtonStyle())
                        .listRowBackground(Palette.surface)
                        .listRowSeparatorTint(Palette.hairline)
                        .swipeActions(edge: .trailing) {
                            Button("Remove", systemImage: "trash", role: .destructive) {
                                store.downloads.remove(entry)
                            }
                        }
                        .contextMenu {
                            Button("Read", systemImage: "book") {
                                open(entry)
                            }
                            Button("Remove download", systemImage: "trash", role: .destructive) {
                                store.downloads.remove(entry)
                            }
                        }
                    }
                } header: {
                    Text("Downloaded")
                        .font(TypeScale.eyebrow)
                        .tracking(1.2)
                        .foregroundStyle(Palette.muted)
                        .textCase(nil)
                } footer: {
                    let count = downloaded.count == 1 ? "1 chapter" : "\(downloaded.count) chapters"
                    Text("\(count) · \(totalSize) on this device")
                        .foregroundStyle(Palette.subtle)
                }
            }
        }
        .listStyle(.insetGrouped)
        .paperListBackground()
    }

    /// Rebuilds the title and chapter a download belongs to, so the reader can open it from
    /// the stored pages alone.
    private func open(_ entry: DownloadStore.Entry) {
        guard let manga = manga(for: entry) else { return }
        let chapter = Chapter(
            mangaID: entry.mangaID,
            url: entry.chapterURL,
            name: entry.chapterName,
            number: entry.chapterNumber,
            dateUpload: entry.dateUpload
        )
        reading = DownloadReading(manga: manga, chapter: chapter)
    }

    private func manga(for entry: DownloadStore.Entry) -> Manga? {
        if let stored = store.library.first(where: { $0.manga.id == entry.mangaID })?.manga {
            return stored
        }
        if let recent = store.history.first(where: { $0.manga.id == entry.mangaID })?.manga {
            return recent
        }
        if let saved = entry.manga { return saved }
        let id = entry.mangaID
        guard let bar = id.firstIndex(of: "|") else { return nil }
        let sourceID = String(id[..<bar])
        let url = String(id[id.index(after: bar)...])
        guard !sourceID.isEmpty, !url.isEmpty else { return nil }
        return Manga(
            sourceID: sourceID,
            url: url,
            title: entry.mangaTitle,
            author: "",
            artist: "",
            summary: "",
            genres: [],
            status: .unknown,
            coverSeed: Manga.stableSeed(entry.mangaTitle)
        )
    }

    private func retryFailed() {
        for item in pending {
            if case .failed = item.state {
                store.downloads.retry(key: item.key)
            }
        }
    }

    /// Chapters already marked read go first: they are the ones least likely to be reread.
    private func removeReadChapters() {
        let read = downloaded.filter { entry in
            store.readChapters.contains("\(entry.mangaID)|\(entry.chapterURL)")
        }
        for entry in read {
            store.downloads.remove(entry)
        }
    }

    private func row(_ entry: DownloadStore.Entry) -> some View {
        let size = ByteCountFormatter.string(fromByteCount: entry.byteCount, countStyle: .file)
        return HStack(spacing: Space.snug) {
            IconBadge(systemName: "arrow.down.circle.fill", size: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.chapterName)
                    .font(.system(size: 15, weight: .semibold, design: .serif))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Text(entry.mangaTitle)
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }

            Spacer(minLength: Space.tight)

            Text(size)
                .font(.caption.monospacedDigit())
                .foregroundStyle(Palette.subtle)

            RowChevron()
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.chapterName), \(entry.mangaTitle), \(size)")
        .accessibilityHint("Opens in the reader")
    }

    private func pendingRow(_ item: DownloadStore.Pending) -> some View {
        HStack(spacing: Space.snug) {
            IconBadge(systemName: "arrow.down.circle", size: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.chapterName)
                    .font(.system(size: 15, weight: .semibold, design: .serif))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Text(item.mangaTitle)
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)

                // What went wrong, so a retry can be told apart from a site that is down.
                if case .failed(let reason) = item.state {
                    Text(reason)
                        .font(.caption2)
                        .foregroundStyle(Palette.warning)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: Space.tight)

            switch item.state {
            case .queued:
                Text("Queued")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)
            case .downloading:
                ProgressView()
                    .controlSize(.mini)
                    .tint(Palette.accent)
            case .failed(_):
                Button("Retry") {
                    store.downloads.retry(key: item.key)
                }
                .buttonStyle(PillButtonStyle(filled: true))
            case .downloaded:
                EmptyView()
            }
        }
    }
}

/// A chapter to open in the reader from its downloaded pages.
private struct DownloadReading: Identifiable {
    let manga: Manga
    let chapter: Chapter

    var id: String { chapter.id }
}
