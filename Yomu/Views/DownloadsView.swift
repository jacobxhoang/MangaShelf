//
//  DownloadsView.swift
//  Yomu
//
//  What has been saved for reading offline: the chapters downloading now, the
//  ones kept in the app's container, their size, and a way to remove one.
//

import SwiftUI

struct DownloadsView: View {
    @Environment(AppStore.self) private var store

    @State private var showsRemoveAllDialog = false

    private var downloaded: [DownloadStore.Entry] {
        store.downloads.entries.sorted { $0.completedAt > $1.completedAt }
    }

    private var totalSize: String {
        ByteCountFormatter.string(fromByteCount: store.downloads.totalSize, countStyle: .file)
    }

    var body: some View {
        List {
            if !store.downloads.pending.isEmpty {
                Section("In progress") {
                    ForEach(store.downloads.pending) { item in
                        pendingRow(item)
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
                                    .tint(.accentColor)
                                }
                            }
                    }
                }
            }

            Section {
                if downloaded.isEmpty {
                    ContentUnavailableView {
                        Label("No downloads yet", systemImage: "arrow.down.circle")
                    } description: {
                        Text("Download a chapter from a manga’s chapter list to read it offline.")
                    }
                    .listRowSeparator(.hidden)
                } else {
                    ForEach(downloaded) { entry in
                        row(entry)
                            .swipeActions(edge: .trailing) {
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    store.downloads.remove(entry)
                                }
                            }
                            .contextMenu {
                                Button("Remove download", systemImage: "trash", role: .destructive) {
                                    store.downloads.remove(entry)
                                }
                            }
                    }
                }
            } header: {
                Text("Downloaded")
            } footer: {
                if !downloaded.isEmpty {
                    let count = downloaded.count == 1 ? "1 chapter" : "\(downloaded.count) chapters"
                    Text("\(count) · \(totalSize) on this device")
                }
            }
        }
        .navigationTitle("Downloads")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !downloaded.isEmpty || store.downloads.failedCount > 0 {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if store.downloads.failedCount > 0 {
                            Button("Retry failed downloads", systemImage: "arrow.clockwise") {
                                store.downloads.retryAllFailed()
                            }

                            Divider()
                        }

                        if !downloaded.isEmpty {
                            Button("Remove read chapters", systemImage: "checkmark.circle") {
                                removeReadChapters()
                            }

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
            "Remove every downloaded chapter?",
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
        HStack(spacing: Space.snug) {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.chapterName)
                    .font(.subheadline)
                    .lineLimit(1)
                Text(entry.mangaTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: Space.tight)

            Text(ByteCountFormatter.string(fromByteCount: entry.byteCount, countStyle: .file))
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    private func pendingRow(_ item: DownloadStore.Pending) -> some View {
        HStack(spacing: Space.snug) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.chapterName)
                    .font(.subheadline)
                    .lineLimit(1)
                Text(item.mangaTitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                // What went wrong, so a retry can be told apart from a site that is down.
                if case .failed(let reason) = item.state {
                    Text(reason)
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: Space.tight)

            switch item.state {
            case .queued:
                Text("Queued")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .downloading:
                ProgressView()
                    .controlSize(.mini)
            case .failed(_):
                Button("Retry") {
                    store.downloads.retry(key: item.key)
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
            case .downloaded:
                EmptyView()
            }
        }
    }
}
