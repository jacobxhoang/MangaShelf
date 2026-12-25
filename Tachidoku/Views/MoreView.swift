//
//  MoreView.swift
//  Yomu
//

import SwiftUI

struct MoreView: View {
    @Environment(AppStore.self) private var store

    @State private var showResetDialog = false
    @State private var showsClearHistoryDialog = false
    @State private var showsClearCacheDialog = false
    @State private var cacheSize = "—"

    var body: some View {
        @Bindable var store = store

        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        ExtensionsView()
                    } label: {
                        Label("Extensions", systemImage: "puzzlepiece.extension")
                    }
                    NavigationLink {
                        RuntimeHomeView()
                    } label: {
                        LabeledContent {
                            Text(ExtensionRuntime.shared.isBundled ? "Embedded JVM" : "Interpreter")
                        } label: {
                            Label("Extension runtime", systemImage: "cpu")
                        }
                    }
                    NavigationLink {
                        ServersView()
                    } label: {
                        LabeledContent {
                            Text("\(store.settings.servers.count)")
                        } label: {
                            Label("Media servers", systemImage: "server.rack")
                        }
                    }
                } header: {
                    Text("Extensions")
                } footer: {
                    Text("Add extensions from a repository, or import a Mihon/Tachiyomi or Aniyomi .apk or .jar. The app reads the package’s manifest, icon and sources; its code runs on the extension runtime inside the app, and Browse lists every manga and anime source it provides.")
                }

                Section {
                    Text(
                        store.scriptErrors.isEmpty
                            ? "Sources written in JavaScript run inside the app on JavaScriptCore, with no server. Add a .js file from Files with the + button on Browse."
                            : store.scriptErrors.joined(separator: "\n")
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                } header: {
                    Text("Script sources")
                }

                Section {
                    Picker("Default mode", selection: $store.settings.readingMode) {
                        ForEach(ReadingMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.symbol).tag(mode)
                        }
                    }
                    Toggle("Show page numbers", isOn: $store.settings.showPageNumber)
                    Toggle("Keep the screen on", isOn: $store.settings.keepScreenOn)
                    Picker("Background", selection: $store.settings.readerBackground) {
                        ForEach(ReaderBackground.allCases) { background in
                            Text(background.title).tag(background)
                        }
                    }
                    Toggle("Incognito reading", isOn: $store.settings.incognito)
                } header: {
                    Text("Reader")
                } footer: {
                    Text("The reader keeps the page awake while a chapter is open, hides the page numbers if you would rather have no counter, and lights the space around a page to suit the room. Incognito reading keeps chapters out of History, progress, read marks, Statistics and tracker updates until turned off.")
                }

                Section {
                    NavigationLink {
                        DictionaryView()
                    } label: {
                        LabeledContent {
                            Text("\(store.dictionary.dictionaries.count)")
                        } label: {
                            Label("Dictionary", systemImage: "character.book.closed")
                        }
                    }
                } header: {
                    Text("Reference")
                } footer: {
                    Text("Import Yomitan-compatible dictionaries and look up words on a reader page with the system’s text recognizer.")
                }

                Section {
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        LabeledContent {
                            Text(store.downloads.summary)
                        } label: {
                            Label("Downloads", systemImage: "arrow.down.circle")
                        }
                    }
                    Toggle("Parallel downloads", isOn: $store.settings.parallelDownloads)
                } header: {
                    Text("Offline")
                } footer: {
                    Text("Chapters saved in the app’s container, readable in airplane mode. Parallel downloads fetch two chapters at once; turn it off for a server that limits simultaneous requests.")
                }

                Section {
                    LabeledContent {
                        Text(cacheSize)
                    } label: {
                        Label("Image cache", systemImage: "photo.on.rectangle")
                    }
                    Button("Clear image cache", role: .destructive) {
                        showsClearCacheDialog = true
                    }
                } header: {
                    Text("Storage")
                } footer: {
                    Text("Covers and pages kept on disk so they open quickly. Clearing them frees the space; they are downloaded again when needed. Downloads are not touched.")
                }

                Section("Library") {
                    LabeledContent("Titles", value: "\(store.library.count)")
                    NavigationLink {
                        CategoriesView()
                    } label: {
                        LabeledContent {
                            Text("\(store.categories.count)")
                        } label: {
                            Label("Categories", systemImage: "square.stack")
                        }
                    }
                    NavigationLink {
                        HistoryView()
                    } label: {
                        LabeledContent {
                            Text("\(store.history.count)")
                        } label: {
                            Label("History", systemImage: "clock.arrow.circlepath")
                        }
                    }
                    NavigationLink {
                        StatisticsView()
                    } label: {
                        Label("Statistics", systemImage: "chart.bar")
                    }
                    Button("Clear reading progress", role: .destructive) {
                        showResetDialog = true
                    }
                    Button("Clear history", role: .destructive) {
                        showsClearHistoryDialog = true
                    }
                    .disabled(store.history.isEmpty)
                }

                Section {
                    NavigationLink {
                        BackupView()
                    } label: {
                        LabeledContent {
                            Text(store.lastBackup == nil ? "Never" : "Done")
                        } label: {
                            Label("Backup", systemImage: "archivebox")
                        }
                    }
                } header: {
                    Text("Backup")
                } footer: {
                    Text("One file with the library, reading progress and settings, to keep or to move to another device.")
                }

                Section("About") {
                    LabeledContent("App", value: "Tachidoku")
                    LabeledContent("Version", value: Self.bundleValue("CFBundleShortVersionString"))
                    LabeledContent("Build", value: Self.bundleValue("CFBundleVersion"))
                    Text("Everything runs on this device: extensions installed from a repository run on the Java runtime embedded in the app, and JavaScript sources run in JavaScriptCore.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("More")
            .onAppear {
                refreshCacheSize()
            }
            .onChange(of: store.settings) { _, _ in
                store.save()
            }
            .confirmationDialog(
                "Clear the image cache?",
                isPresented: $showsClearCacheDialog,
                titleVisibility: .visible
            ) {
                Button("Clear cache", role: .destructive) {
                    Task {
                        await Task.detached(priority: .userInitiated) {
                            ImageStore.shared.clear()
                        }.value
                        refreshCacheSize()
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Covers and pages are downloaded again the next time they are shown. Your downloads stay.")
            }
            .confirmationDialog(
                "Clear all reading progress?",
                isPresented: $showResetDialog,
                titleVisibility: .visible
            ) {
                Button("Clear progress", role: .destructive) {
                    store.resetProgress()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Chapter read marks and saved page positions are removed. Your library stays.")
            }
            .confirmationDialog(
                "Clear the reading history?",
                isPresented: $showsClearHistoryDialog,
                titleVisibility: .visible
            ) {
                Button("Clear history", role: .destructive) {
                    store.clearHistory()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your library, progress and read marks stay.")
            }
        }
    }

    private static func bundleValue(_ key: String) -> String {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String).flatMap {
            $0.isEmpty ? nil : $0
        } ?? "—"
    }

    private func refreshCacheSize() {
        Task {
            // Counting the pictures on disk reads the whole folder: keep it off the screen's
            // thread so the list appears at once.
            let bytes = await Task.detached(priority: .utility) {
                ImageStore.shared.diskUsage
            }.value
            cacheSize = Self.formatted(bytes)
        }
    }

    /// What the pictures on disk take up, read once when the screen appears.
    private static func formatted(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
