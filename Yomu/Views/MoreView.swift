//
//  MoreView.swift
//  Yomu
//

import SwiftUI

struct MoreView: View {
    @Environment(AppStore.self) private var store

    @State private var showResetDialog = false
    @State private var showsClearCacheDialog = false
    @State private var isTesting = false
    @State private var serverResult: String?
    @State private var cacheSize = "—"

    var body: some View {
        @Bindable var store = store

        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        ExtensionsView()
                    } label: {
                        LabeledContent("Installed packages", value: "\(store.extensionStore.extensions.count)")
                    }
                    NavigationLink {
                        RuntimeHomeView()
                    } label: {
                        LabeledContent("Android runtime", value: "On device")
                    }
                } header: {
                    Text("Extensions")
                } footer: {
                    Text("Import a Mihon/Tachiyomi extension .apk or .jar. The app reads its manifest, icon and declared sources, and the extension's own code runs on the Android runtime inside the app. Browse lists every source it provides.")
                }

                Section {
                    TextField("http://192.168.1.20:4567", text: $store.settings.serverURL)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()

                    Button {
                        testConnection()
                    } label: {
                        HStack {
                            Text("Test connection")
                            Spacer()
                            if isTesting {
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isTesting || trimmedAddress.isEmpty)

                    if let serverResult {
                        Text(serverResult)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Mihon extensions (optional server)")
                } footer: {
                    Text("Mihon extension APKs need an Android runtime. A Suwayomi server provides one: it installs the extensions and serves their pages. Run it on a computer or small server on your network, then browse every installed extension from Browse.")
                }

                Section {
                    LabeledContent("On-device sources", value: "\(store.scriptedSources.count)")
                    LabeledContent("Installed scripts", value: "\(store.scriptedSources.filter { !$0.isBuiltIn }.count)")
                    if !store.scriptErrors.isEmpty {
                        Text(store.scriptErrors.joined(separator: "\n"))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("On-device sources")
                } footer: {
                    Text("Sources written in JavaScript run inside the app on JavaScriptCore, with no server. Add a .js file from Files with the + button on Browse.")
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
                } header: {
                    Text("Reader")
                } footer: {
                    Text("The reader keeps the page awake while a chapter is open, hides the page numbers if you would rather have no counter, and lights the space around a page to suit the room.")
                }

                Section {
                    NavigationLink {
                        DownloadsView()
                    } label: {
                        LabeledContent("Downloads", value: store.downloads.summary)
                    }
                } header: {
                    Text("Offline")
                } footer: {
                    Text("Chapters saved in the app’s container, readable in airplane mode.")
                }

                Section {
                    LabeledContent("Image cache", value: cacheSize)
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
                    LabeledContent("Local imports", value: "\(store.localSource.collectionCount)")
                    NavigationLink {
                        CategoriesView()
                    } label: {
                        LabeledContent("Categories", value: "\(store.categories.count)")
                    }
                    NavigationLink {
                        HistoryView()
                    } label: {
                        LabeledContent("History", value: "\(store.history.count)")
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
                        store.clearHistory()
                    }
                    .disabled(store.history.isEmpty)
                }

                Section {
                    NavigationLink {
                        BackupView()
                    } label: {
                        LabeledContent("Backup", value: store.lastBackup == nil ? "Never" : "Done")
                    }
                } header: {
                    Text("Backup")
                } footer: {
                    Text("One file with the library, reading progress and settings, to keep or to move to another device.")
                }

                Section("About") {
                    LabeledContent("App", value: "Yomu")
                    LabeledContent("Version", value: "1.3")
                    Text("Everything runs on this device: extensions installed from a repository run on the Java runtime embedded in the app, imports are read from the container, and JavaScript sources run in JavaScriptCore.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("More")
            .task {
                // Counting the pictures on disk reads the whole folder: keep it off the screen's
                // thread so the list appears at once.
                let bytes = await Task.detached(priority: .utility) {
                    ImageStore.shared.diskUsage
                }.value
                cacheSize = Self.formatted(bytes)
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
                    ImageStore.shared.clear()
                    cacheSize = Self.formatted(ImageStore.shared.diskUsage)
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
        }
    }

    private var trimmedAddress: String {
        store.settings.serverURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What the pictures on disk take up; read once when the screen appears.
    private static func formatted(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private func testConnection() {
        isTesting = true
        serverResult = nil

        Task {
            do {
                let about = try await store.suwayomiSource.about()
                serverResult = "Connected to \(about)."
            } catch {
                serverResult = error.localizedDescription
            }
            isTesting = false
        }
    }
}
