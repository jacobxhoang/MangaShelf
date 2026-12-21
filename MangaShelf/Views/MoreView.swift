//
//  MoreView.swift
//  MangaShelf
//

import SwiftUI

struct MoreView: View {
    @Environment(AppStore.self) private var store

    @State private var showResetDialog = false
    @State private var isTesting = false
    @State private var serverResult: String?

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
                    Text("Import a Mihon/Tachiyomi extension .apk or .jar. The app reads its manifest, icon and declared sources, and the Android runtime inside the app reads and runs its bytecode. The libraries an extension calls have no stand-in yet, so reading with one still goes through Suwayomi.")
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

                Section("Reader") {
                    Picker("Default mode", selection: $store.settings.readingMode) {
                        ForEach(ReadingMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.symbol).tag(mode)
                        }
                    }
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

                Section("Library") {
                    LabeledContent("Titles", value: "\(store.library.count)")
                    LabeledContent("Local imports", value: "\(store.localSource.collectionCount)")
                    Button("Clear reading progress", role: .destructive) {
                        showResetDialog = true
                    }
                }

                Section("About") {
                    LabeledContent("App", value: "MangaShelf")
                    LabeledContent("Version", value: "1.2")
                    Text("Everything except the optional server runs on this device: sample pages are drawn with Core Graphics, your imports are read from the container, and JavaScript sources run in JavaScriptCore.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("More")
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
