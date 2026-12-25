//
//  MoreView.swift
//  Yomu
//

import SwiftUI

struct MoreView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store

        NavigationStack {
            Form {
                Section {
                    Toggle("Incognito Mode", isOn: $store.settings.incognito)
                } footer: {
                    Text("Reading in incognito writes nothing to History, progress, read marks, Statistics or tracker updates until turned off.")
                }

                Section {
                    NavigationLink {
                        GeneralSettingsView()
                    } label: {
                        Label("General", systemImage: "gearshape")
                    }
                    NavigationLink {
                        AppearanceSettingsView()
                    } label: {
                        Label("Appearance", systemImage: "textformat.size")
                    }
                    NavigationLink {
                        LibrarySettingsView()
                    } label: {
                        Label("Library", systemImage: "books.vertical")
                    }
                    NavigationLink {
                        ReaderSettingsView()
                    } label: {
                        Label("Reader", systemImage: "book")
                    }
                    NavigationLink {
                        DictionarySettingsView()
                    } label: {
                        Label("Dictionaries", systemImage: "character.book.closed")
                    }
                    NavigationLink {
                        TrackingSettingsView()
                    } label: {
                        Label("Tracking", systemImage: "clock.arrow.2.circlepath")
                    }
                    NavigationLink {
                        AdvancedSettingsView()
                    } label: {
                        Label("Advanced", systemImage: "gearshape.2")
                    }
                }

                Section {
                    NavigationLink {
                        AboutSettingsView()
                    } label: {
                        Label("About", systemImage: "info.circle")
                    }
                    NavigationLink {
                        StatisticsView()
                    } label: {
                        Label("Insights", systemImage: "chart.bar.xaxis")
                    }
                    NavigationLink {
                        SourceListsSettingsView()
                    } label: {
                        Label("Source Lists", systemImage: "globe")
                    }
                    NavigationLink {
                        BackupView()
                    } label: {
                        LabeledContent {
                            Text(store.lastBackup == nil ? "Never" : "Done")
                        } label: {
                            Label("Backups", systemImage: "archivebox")
                        }
                    }
                    NavigationLink {
                        DownloadSettingsView()
                    } label: {
                        LabeledContent {
                            Text(store.downloads.summary)
                        } label: {
                            Label("Downloads", systemImage: "arrow.down.circle")
                        }
                    }
                }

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
                            Text(ExtensionRuntime.shared.isBundled ? "Interpreter + JVM" : "Interpreter")
                        } label: {
                            Label("Extension Runtime", systemImage: "cpu")
                        }
                    }
                    NavigationLink {
                        ServersView()
                    } label: {
                        LabeledContent {
                            Text("\(store.settings.servers.count)")
                        } label: {
                            Label("Media Servers", systemImage: "server.rack")
                        }
                    }
                } header: {
                    Text("Extensions")
                } footer: {
                    if store.scriptErrors.isEmpty {
                        Text("Add extensions from a repository or import a Mihon/Tachiyomi or Aniyomi package. JavaScript script sources also run on the device; add one from Files with the + button on Browse.")
                    } else {
                        Text(store.scriptErrors.joined(separator: "\n"))
                    }
                }
            }
            .navigationTitle("Settings")
            .onChange(of: store.settings) { store.save() }
        }
    }
}
