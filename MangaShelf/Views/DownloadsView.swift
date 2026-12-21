//
//  DownloadsView.swift
//  MangaShelf
//
//  What has been saved for reading offline: the chapters downloading now, the
//  ones kept in the app's container, their size, and a way to remove one.
//

import SwiftUI

struct DownloadsView: View {
    @Environment(AppStore.self) private var store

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
                Text("Failed")
                    .font(.caption)
                    .foregroundStyle(.orange)
            case .downloaded:
                EmptyView()
            }
        }
    }
}
