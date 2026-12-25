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
                } header: {
                    Text("Reading")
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
                        Label("Extension Runtime", systemImage: "cpu")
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
                    Text("Sources")
                } footer: {
                    if store.scriptErrors.isEmpty {
                        Text("Install extensions from a repository, import a Mihon/Tachiyomi or Aniyomi package, or add a JavaScript source from Files. Added sources appear in Browse.")
                    } else {
                        Text(store.scriptErrors.joined(separator: "\n"))
                    }
                }

                Section {
                    NavigationLink {
                        BackupView()
                    } label: {
                        LabeledContent {
                            Text(store.lastBackup.map {
                                $0.formatted(date: .abbreviated, time: .shortened)
                            } ?? "Never")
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
                    NavigationLink {
                        AdvancedSettingsView()
                    } label: {
                        Label("Advanced", systemImage: "gearshape.2")
                    }
                } header: {
                    Text("Data")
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
                        Label("Statistics", systemImage: "chart.bar.xaxis")
                    }
                } header: {
                    Text("App")
                }
            }
            .navigationTitle("Settings")
            .onChange(of: store.settings) { store.save() }
        }
    }
}
