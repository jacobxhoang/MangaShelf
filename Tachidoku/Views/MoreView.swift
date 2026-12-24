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
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    brandCard
                    statsRow

                    section("Collection") {
                        Panel(padding: 0) {
                            VStack(spacing: 0) {
                                NavigationLink {
                                    ExtensionsView()
                                } label: {
                                    SettingsRow(
                                        icon: "puzzlepiece.extension",
                                        title: "Extensions",
                                        subtitle: "Repositories and installed packages"
                                    ) {
                                        HStack(spacing: 6) {
                                            let count = store.hostInstalled.count + store.extensionStore.extensions.count
                                            if count > 0 {
                                                Text("\(count)")
                                                    .font(.caption.monospacedDigit().weight(.semibold))
                                                    .foregroundStyle(Palette.muted)
                                            }
                                            RowChevron()
                                        }
                                    }
                                }
                                .buttonStyle(PressedButtonStyle())

                                RowDivider(inset: 58)

                                NavigationLink {
                                    RuntimeHomeView()
                                } label: {
                                    SettingsRow(
                                        icon: "cpu",
                                        title: "Extension runtime",
                                        subtitle: ExtensionRuntime.shared.isBundled ? "Embedded JVM" : "Interpreter"
                                    ) {
                                        RowChevron()
                                    }
                                }
                                .buttonStyle(PressedButtonStyle())

                                RowDivider(inset: 58)

                                NavigationLink {
                                    DownloadsView()
                                } label: {
                                    SettingsRow(
                                        icon: "arrow.down.circle",
                                        title: "Downloads",
                                        subtitle: store.downloads.summary
                                    ) {
                                        RowChevron()
                                    }
                                }
                                .buttonStyle(PressedButtonStyle())

                                RowDivider(inset: 58)

                                NavigationLink {
                                    HistoryView()
                                } label: {
                                    SettingsRow(
                                        icon: "clock.arrow.circlepath",
                                        title: "History",
                                        subtitle: store.history.count == 1 ? "1 chapter opened" : "\(store.history.count) chapters opened"
                                    ) {
                                        RowChevron()
                                    }
                                }
                                .buttonStyle(PressedButtonStyle())

                                RowDivider(inset: 58)

                                NavigationLink {
                                    CategoriesView()
                                } label: {
                                    SettingsRow(
                                        icon: "square.stack",
                                        title: "Categories",
                                        subtitle: store.categories.count == 0 ? "None yet" : "\(store.categories.count) shelves"
                                    ) {
                                        RowChevron()
                                    }
                                }
                                .buttonStyle(PressedButtonStyle())

                                RowDivider(inset: 58)

                                NavigationLink {
                                    StatisticsView()
                                } label: {
                                    SettingsRow(
                                        icon: "chart.bar",
                                        title: "Statistics",
                                        subtitle: "Reading time and most-read titles"
                                    ) {
                                        RowChevron()
                                    }
                                }
                                .buttonStyle(PressedButtonStyle())
                            }
                            .padding(.horizontal, 14)
                        }
                    }

                    section("Reader") {
                        Panel(padding: 0) {
                            VStack(spacing: 0) {
                                readerMenuRow(
                                    icon: "book",
                                    title: "Default mode",
                                    value: store.settings.readingMode.title
                                ) {
                                    Picker("Default mode", selection: $store.settings.readingMode) {
                                        ForEach(ReadingMode.allCases) { mode in
                                            Label(mode.title, systemImage: mode.symbol).tag(mode)
                                        }
                                    }
                                }

                                RowDivider(inset: 58)

                                readerMenuRow(
                                    icon: "circle.lefthalf.filled",
                                    title: "Background",
                                    value: store.settings.readerBackground.title
                                ) {
                                    Picker("Background", selection: $store.settings.readerBackground) {
                                        ForEach(ReaderBackground.allCases) { background in
                                            Text(background.title).tag(background)
                                        }
                                    }
                                }

                                RowDivider(inset: 58)

                                toggleRow(
                                    icon: "number",
                                    title: "Show page numbers",
                                    isOn: $store.settings.showPageNumber
                                )

                                RowDivider(inset: 58)

                                toggleRow(
                                    icon: "bolt",
                                    title: "Keep the screen on",
                                    isOn: $store.settings.keepScreenOn
                                )

                                RowDivider(inset: 58)

                                toggleRow(
                                    icon: "theatermasks",
                                    title: "Incognito reading",
                                    isOn: $store.settings.incognito
                                )
                            }
                            .padding(.horizontal, 14)
                        }

                        Text("Incognito reading keeps chapters out of History, progress, read marks, Statistics and tracker updates until turned off.")
                            .font(.caption2)
                            .foregroundStyle(Palette.subtle)
                            .padding(.horizontal, 6)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    section("Storage & backup") {
                        Panel(padding: 0) {
                            VStack(spacing: 0) {
                                SettingsRow(icon: "internaldrive", title: "Image cache", subtitle: cacheSize)

                                RowDivider(inset: 58)

                                Button {
                                    showsClearCacheDialog = true
                                } label: {
                                    SettingsRow(
                                        icon: "trash",
                                        title: "Clear image cache",
                                        subtitle: "Downloads are not touched",
                                        tint: Palette.danger,
                                        titleColor: Palette.danger
                                    )
                                }
                                .buttonStyle(PressedButtonStyle())

                                RowDivider(inset: 58)

                                NavigationLink {
                                    BackupView()
                                } label: {
                                    SettingsRow(
                                        icon: "arrow.up.doc",
                                        title: "Backup",
                                        subtitle: "Library, progress and settings in one file"
                                    ) {
                                        HStack(spacing: 6) {
                                            Text(store.lastBackup == nil ? "Never" : "Done")
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(Palette.muted)
                                            RowChevron()
                                        }
                                    }
                                }
                                .buttonStyle(PressedButtonStyle())
                            }
                            .padding(.horizontal, 14)
                        }
                    }

                    section("Script sources") {
                        Panel(padding: 15) {
                            Text(
                                store.scriptErrors.isEmpty
                                    ? "Sources written in JavaScript run inside the app on JavaScriptCore, with no server. Add a .js file from Files with the + button on Browse."
                                    : store.scriptErrors.joined(separator: "\n")
                            )
                            .font(.footnote)
                            .foregroundStyle(store.scriptErrors.isEmpty ? Palette.muted : Palette.warning)
                            .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    section("Library") {
                        Panel(padding: 0) {
                            VStack(spacing: 0) {
                                Button {
                                    showResetDialog = true
                                } label: {
                                    SettingsRow(
                                        icon: "arrow.counterclockwise",
                                        title: "Clear reading progress",
                                        subtitle: "Read marks and page positions; the library stays",
                                        tint: Palette.danger,
                                        titleColor: Palette.danger
                                    )
                                }
                                .buttonStyle(PressedButtonStyle())

                                RowDivider(inset: 58)

                                Button {
                                    showsClearHistoryDialog = true
                                } label: {
                                    SettingsRow(
                                        icon: "clock",
                                        title: "Clear history",
                                        subtitle: "Your library, progress and read marks stay",
                                        tint: Palette.danger,
                                        titleColor: Palette.danger
                                    )
                                }
                                .buttonStyle(PressedButtonStyle())
                                .disabled(store.history.isEmpty)
                                .opacity(store.history.isEmpty ? 0.5 : 1)
                            }
                            .padding(.horizontal, 14)
                        }
                    }

                    aboutPanel
                }
                .padding(.horizontal, Space.edge)
                .padding(.top, Space.tight)
                .padding(.bottom, Space.section)
            }
            .background(ScreenBackground())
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

    // MARK: - Pieces

    private var brandCard: some View {
        Panel(padding: 18) {
            HStack(spacing: 16) {
                SealMark(size: 58)
                VStack(alignment: .leading, spacing: 4) {
                    Eyebrow("Tachidoku")
                    Text("Your reading room")
                        .font(TypeScale.section)
                        .foregroundStyle(Palette.ink)
                    Text("Manga, anime and extensions, all on this device.")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var statsRow: some View {
        HStack(spacing: 10) {
            StatTile(value: "\(store.library.count)", label: "Titles", symbol: "books.vertical")
            StatTile(value: "\(store.readChapters.count)", label: "Chapters read", symbol: "checkmark.circle")
            StatTile(value: ReadingTime.formatted(store.readingTime.allTime), label: "Time read", symbol: "hourglass")
        }
    }

    private var aboutPanel: some View {
        Panel(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    SealMark(size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tachidoku")
                            .font(TypeScale.cardTitle)
                            .foregroundStyle(Palette.ink)
                        Text("Version \(Self.bundleValue("CFBundleShortVersionString")) · Build \(Self.bundleValue("CFBundleVersion"))")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                    }
                    Spacer(minLength: 0)
                }

                RowDivider()

                Text("Everything runs on this device: extensions installed from a repository run on the Java runtime embedded in the app, and JavaScript sources run in JavaScriptCore.")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionTitle(title)
            content()
        }
    }

    @ViewBuilder
    private func readerMenuRow<Content: View>(
        icon: String,
        title: String,
        value: String,
        @ViewBuilder menu: () -> Content
    ) -> some View {
        HStack(spacing: 12) {
            IconBadge(systemName: icon, size: 34)
            Text(title)
                .font(.system(size: 15.5, weight: .semibold, design: .serif))
                .foregroundStyle(Palette.ink)
            Spacer(minLength: 8)
            Menu {
                menu()
            } label: {
                HStack(spacing: 5) {
                    Text(value)
                        .font(.caption.weight(.semibold))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.bold))
                }
                .foregroundStyle(Palette.accent)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Palette.accent.opacity(0.12), in: Capsule())
            }
            .accessibilityLabel(title)
            .accessibilityValue(value)
        }
        .padding(.vertical, 11)
    }

    private func toggleRow(icon: String, title: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            IconBadge(systemName: icon, size: 34)
            Text(title)
                .font(.system(size: 15.5, weight: .semibold, design: .serif))
                .foregroundStyle(Palette.ink)
            Spacer(minLength: 8)
            Toggle(title, isOn: isOn)
                .labelsHidden()
                .tint(Palette.amber)
        }
        .padding(.vertical, 7)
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
