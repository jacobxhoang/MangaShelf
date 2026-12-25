//
//  AidokuSettingsView.swift
//  Tachidoku
//
//  The settings pages: Appearance, Library, Reader, Dictionaries, Tracking, Advanced,
//  About, Source Lists and Downloads.
//

import SwiftUI
import UIKit

private extension View {
    /// The settings pages share one saving habit: every change is written to the state file.
    func settingsForm() -> some View {
        self
            .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Appearance

struct AppearanceSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle("Use System Appearance", isOn: $store.settings.aidoku.useSystemAppearance)
                if !store.settings.aidoku.useSystemAppearance {
                    Picker("Appearance", selection: $store.settings.aidoku.appAppearance) {
                        ForEach(AppTheme.allCases) { theme in
                            Text(theme.title).tag(theme)
                        }
                    }
                    .pickerStyle(.segmented)
                }
            }

            Section {
                Picker("Layout", selection: $store.settings.aidoku.appearanceLayout) {
                    ForEach(AppearanceLayoutOption.allCases) { layout in
                        Text(layout.title).tag(layout)
                    }
                }
                .pickerStyle(.segmented)

                if store.settings.aidoku.appearanceLayout == .custom {
                    Stepper(
                        "Portrait Rows: \(store.settings.aidoku.customPortraitRows)",
                        value: $store.settings.aidoku.customPortraitRows,
                        in: 1...15
                    )
                    Stepper(
                        "Landscape Rows: \(store.settings.aidoku.customLandscapeRows)",
                        value: $store.settings.aidoku.customLandscapeRows,
                        in: 1...15
                    )
                }
            } header: {
                Text("Layout")
            } footer: {
                Text("The library grid follows the layout: standard covers, compact covers, or the rows chosen here.")
            }
        }
        .navigationTitle("Appearance")
        .settingsForm()
        .onChange(of: store.settings) { store.save() }
    }
}

// MARK: - Library

struct LibrarySettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle("Open Reader View", isOn: $store.settings.aidoku.opensReaderView)
                Toggle("Unread Chapter Badges", isOn: $store.settings.aidoku.unreadChapterBadges)
                Toggle("Downloaded Chapter Badges", isOn: $store.settings.aidoku.downloadedChapterBadges)
                Picker("Pin Titles", selection: $store.settings.aidoku.pinTitles) {
                    ForEach(PinTitlesOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
            } footer: {
                Text("Open Reader View goes straight to the last chapter read from the library.")
            }

            Section {
                Toggle("Lock Library", isOn: $store.settings.aidoku.lockLibrary)
                Toggle("Lock History Tab", isOn: $store.settings.aidoku.lockHistoryTab)
            } footer: {
                Text("Locked tabs ask for Face ID or your passcode when opened, and lock again when the app goes to the background.")
            }

            Section("Categories") {
                NavigationLink {
                    CategoriesView()
                } label: {
                    Label("Categories", systemImage: "square.stack")
                }
                Picker("Default Category", selection: $store.settings.aidoku.defaultCategory) {
                    Text("Always Ask").tag("")
                    Text("None").tag("none")
                    ForEach(store.categories) { category in
                        Text(category.name).tag(category.id)
                    }
                }
            }
        }
        .navigationTitle("Library")
        .settingsForm()
        .onChange(of: store.settings) { store.save() }
    }
}

// MARK: - Reader

struct ReaderSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var showsAutoWebtoonInfo = false

    private var backgroundOptions: [ReaderBackground] {
        [.system, .auto, .white, .black, .dim]
    }

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Picker("Reading Mode", selection: $store.settings.readingMode) {
                    ForEach(ReadingMode.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                HStack(spacing: 8) {
                    Toggle("Auto Webtoon Mode", isOn: $store.settings.autoWebtoonMode)
                    Button {
                        showsAutoWebtoonInfo = true
                    } label: {
                        Image(systemName: "info.circle")
                            .foregroundStyle(.tint)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("About Auto Webtoon Mode")
                }
                Toggle("Downsample Images", isOn: $store.settings.aidoku.downsampleImages)
                Toggle("Show Page Numbers", isOn: $store.settings.showPageNumber)
                Toggle("Keep the Screen On", isOn: $store.settings.keepScreenOn)
                Picker("Reader Background Color", selection: $store.settings.readerBackground) {
                    ForEach(backgroundOptions) { option in
                        Text(option.title).tag(option)
                    }
                }
                Picker("Orientation", selection: $store.settings.aidoku.readerOrientation) {
                    ForEach(ReaderOrientationOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
            }

            Section {
                Picker("Tap Zones", selection: $store.settings.readerTapLayout) {
                    ForEach(ReaderTapLayout.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                Toggle("Invert Tap Zones", isOn: $store.settings.aidoku.invertTapZones)
            } header: {
                Text("Tap Zones")
            } footer: {
                Text("Also available from the reading settings menu inside the reader.")
            }

            Section {
                Toggle("Upscale Images (Experimental)", isOn: $store.settings.aidoku.upscaleImages)
                NavigationLink {
                    UpscalingModelsView()
                } label: {
                    Label("Upscaling Details", systemImage: "sparkles")
                }
                Stepper(
                    "Upscale Max Image Height: \(store.settings.aidoku.upscaleMaxHeight)",
                    value: $store.settings.aidoku.upscaleMaxHeight,
                    in: 200...4000,
                    step: 100
                )
                .disabled(!store.settings.aidoku.upscaleImages)
                Picker("Upscale Quality", selection: $store.settings.aidoku.upscaleQuality) {
                    ForEach(UpscaleQualityOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .disabled(!store.settings.aidoku.upscaleImages)
            } header: {
                Text("Upscaling")
            } footer: {
                Text("Pages shorter than the max height are enlarged on device, up to 4×. Fast and Best use interpolation; Waifu2x and WaifuXL run bundled Core ML models on device, one page at a time. Downsampling still shrinks large pages.")
            }

            Section("Paged") {
                Stepper(
                    "Pages to Preload: \(store.settings.aidoku.pagesToPreload)",
                    value: $store.settings.aidoku.pagesToPreload,
                    in: 1...10
                )
                Picker("Page Layout", selection: $store.settings.aidoku.pagedPageLayout) {
                    ForEach(PagedLayoutOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
            }

            Section("Webtoon") {
                Toggle("Infinite Vertical Scroll", isOn: $store.settings.aidoku.verticalInfiniteScroll)
                Toggle("Auto Scroll", isOn: $store.settings.aidoku.autoScroll)
                Stepper(
                    "Auto Scroll Speed: \(store.settings.aidoku.autoScrollSpeed)",
                    value: $store.settings.aidoku.autoScrollSpeed,
                    in: 1...10
                )
                .disabled(!store.settings.aidoku.autoScroll)
            }
        }
        .navigationTitle("Reader")
        .settingsForm()
        .onChange(of: store.settings) { store.save() }
        .onChange(of: store.settings.aidoku.pagedPageLayout) { _, layout in
            let doublePage = layout != .single
            if store.settings.doublePage != doublePage {
                store.settings.doublePage = doublePage
            }
        }
        .alert("Auto Webtoon Mode", isPresented: $showsAutoWebtoonInfo) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Automatically enable Webtoon mode if the entry's tags contain webtoon, long strip, manhwa.\nIf you read both manga and webtoons, it's recommended to set your default reading mode to paged mode and enable this option.")
        }
    }
}

private struct UpscalingModelsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        Form {
            Section {
                Text("Pages shorter than the max height are enlarged on device. Fast uses smooth interpolation and Best uses Lanczos resampling through Core Image. Waifu2x is the 2× anime upscaler and WaifuXL is the 2× Real-ESRGAN upscaler; both run as Core ML models on device, one page at a time, and take a moment on the first page while the model loads.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Built-in upscaling")
            }

            Section("Current") {
                LabeledContent("Upscaling", value: store.settings.aidoku.upscaleImages ? "On" : "Off")
                LabeledContent("Quality", value: store.settings.aidoku.upscaleQuality.title)
                LabeledContent("Max Image Height", value: "\(store.settings.aidoku.upscaleMaxHeight) px")
                LabeledContent("Downsample Images", value: store.settings.aidoku.downsampleImages ? "On" : "Off")
            }
        }
        .navigationTitle("Upscaling")
        .settingsForm()
    }
}

// MARK: - Dictionary

struct DictionarySettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle("Dictionary Lookup", isOn: $store.settings.aidoku.dictionaryEnabled)
                NavigationLink {
                    DictionaryView()
                } label: {
                    LabeledContent("Dictionaries") {
                        Text("\(store.dictionary.dictionaries.count)")
                    }
                }
                NavigationLink {
                    VocabularyView()
                } label: {
                    LabeledContent("Vocabulary") {
                        Text("\(store.dictionary.vocabulary.count)")
                    }
                }
            } footer: {
                Text("Look up text on a page with the text-viewfinder button in the reader.")
            }
        }
        .navigationTitle("Dictionaries")
        .settingsForm()
        .onChange(of: store.settings) { store.save() }
    }
}

private struct VocabularyView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        List {
            if store.dictionary.vocabulary.isEmpty {
                ContentUnavailableView {
                    Label("No Saved Words", systemImage: "bookmark")
                } description: {
                    Text("Save a word from a lookup to see it here.")
                }
            }
            ForEach(store.dictionary.vocabulary) { entry in
                DictionaryEntryRow(entry: entry)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            store.dictionary.removeFromVocabulary(entry)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
            }
        }
        .navigationTitle("Vocabulary")
        .settingsForm()
    }
}

// MARK: - Tracking

struct TrackingSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var errorMessage: String?
    @State private var working: TrackerService?

    var body: some View {
        List {
            Section {
                ForEach(TrackerService.allCases) { service in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(service.title)
                            Text(store.trackers.isSignedIn(service) ? "Signed in" : "Not signed in")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if store.trackers.isSignedIn(service) {
                            Button("Sign Out", role: .destructive) {
                                store.trackers.signOut(of: service)
                            }
                        } else {
                            Button("Sign In") {
                                signIn(service)
                            }
                            .disabled(working != nil)
                        }
                    }
                }
            } footer: {
                Text("Sign in to a tracker here, then link a title from its detail page to sync reading progress.")
            }
        }
        .navigationTitle("Tracking")
        .settingsForm()
        .alert(
            "Could not sign in",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { newValue in if !newValue { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private func signIn(_ service: TrackerService) {
        working = service
        Task {
            do {
                try await store.trackers.signIn(to: service)
            } catch {
                errorMessage = UserFacingError.message(
                    for: error,
                    fallback: "Couldn't sign in. Check your connection and try again."
                )
            }
            working = nil
        }
    }
}

// MARK: - Advanced

struct AdvancedSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var pending: AdvancedAction?
    @State private var note: String?

    private enum AdvancedAction: Identifiable {
        case clearTracked, clearNetworkCache, clearHistory, clearExcludingLibrary, migrateHistory, resetSettings, reset

        var id: Int {
            switch self {
            case .clearTracked: return 1
            case .clearNetworkCache: return 2
            case .clearHistory: return 3
            case .clearExcludingLibrary: return 4
            case .migrateHistory: return 5
            case .resetSettings: return 6
            case .reset: return 7
            }
        }

        var title: String {
            switch self {
            case .clearTracked: return "Clear Tracked Manga"
            case .clearNetworkCache: return "Clear Network Cache"
            case .clearHistory: return "Clear Read History"
            case .clearExcludingLibrary: return "Clear History Excluding Library"
            case .migrateHistory: return "Migrate Chapter History"
            case .resetSettings: return "Reset Settings"
            case .reset: return "Reset"
            }
        }

        var message: String {
            switch self {
            case .clearTracked: return "This removes the tracker links kept for every title. Linked entries on the services stay."
            case .clearNetworkCache: return "Covers, pages and the network cache are cleared. They are downloaded again when shown."
            case .clearHistory: return "Every title leaves the History list. Reading progress and read marks stay."
            case .clearExcludingLibrary: return "History entries for titles no longer in the library are removed."
            case .migrateHistory: return "Checks the reading history for entries that need moving to the current format."
            case .resetSettings: return "Every setting returns to its default. The library and reading progress stay."
            case .reset: return "The library, reading progress, history, categories and settings are all cleared."
            }
        }
    }

    private var logsText: String {
        var lines = ["Tachidoku diagnostics",
                     "Version: \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")",
                     "Build: \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—")",
                     "Extension runtime: \(ExtensionRuntime.shared.isBundled ? "Interpreter + embedded JVM" : "Interpreter")",
                     "Library titles: \(store.library.count)",
                     "History entries: \(store.history.count)",
                     "Downloads: \(store.downloads.summary)"]
        if let hostError = store.hostError { lines.append("Host error: \(hostError)") }
        if !store.scriptErrors.isEmpty { lines.append("Script errors: \(store.scriptErrors.joined(separator: "; "))") }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        @Bindable var store = store
        Form {
            Section("Logging") {
                ShareLink(item: logsText) {
                    Label("Export Logs", systemImage: "square.and.arrow.up")
                }
                NavigationLink {
                    LogsView(text: logsText)
                } label: {
                    Label("Display Logs", systemImage: "doc.text.magnifyingglass")
                }
            }

            Section("Advanced") {
                Button("Clear Tracked Manga") { pending = .clearTracked }
                Button("Clear Network Cache") { pending = .clearNetworkCache }
                Button("Clear Read History") { pending = .clearHistory }
                Button("Clear History Excluding Library") { pending = .clearExcludingLibrary }
                Button("Migrate Chapter History") { pending = .migrateHistory }
                Button("Reset Settings", role: .destructive) { pending = .resetSettings }
                Button("Reset", role: .destructive) { pending = .reset }
            }

            if let note {
                Section {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Advanced")
        .settingsForm()
        .onChange(of: store.settings) { store.save() }
        .confirmationDialog(
            pending?.title ?? "",
            isPresented: Binding(
                get: { pending != nil },
                set: { newValue in if !newValue { pending = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let pending {
                Button(pending.title, role: pending == .clearNetworkCache || pending == .migrateHistory ? nil : .destructive) {
                    run(pending)
                    self.pending = nil
                }
                Button("Cancel", role: .cancel) { self.pending = nil }
            }
        } message: {
            if let pending {
                Text(pending.message)
            }
        }
    }

    private func run(_ action: AdvancedAction) {
        switch action {
        case .clearTracked:
            store.clearTrackedManga()
            note = "Tracker links cleared."
        case .clearNetworkCache:
            Task {
                await store.clearNetworkCache()
                note = "Network cache cleared."
            }
        case .clearHistory:
            store.clearHistory()
            note = "Reading history cleared."
        case .clearExcludingLibrary:
            store.clearHistoryExcludingLibrary()
            note = "History entries outside the library cleared."
        case .migrateHistory:
            note = "Reading history is already up to date."
        case .resetSettings:
            store.resetSettings()
            note = "Settings reset."
        case .reset:
            store.resetAll()
            note = "Library, history and settings reset."
        }
    }
}

private struct LogsView: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(.footnote, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
        }
        .navigationTitle("Logs")
        .settingsForm()
    }
}

// MARK: - About, Insights, Source Lists, Downloads

struct AboutSettingsView: View {
    var body: some View {
        Form {
            Section("About") {
                LabeledContent("App", value: "Tachidoku")
                LabeledContent("Version", value: bundleValue("CFBundleShortVersionString"))
                LabeledContent("Build", value: bundleValue("CFBundleVersion"))
            }
            Section {
                Text("Everything runs on this device: extensions installed from a repository run on the Java runtime embedded in the app, and JavaScript sources run in JavaScriptCore.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("About")
        .settingsForm()
    }

    private func bundleValue(_ key: String) -> String {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String) ?? "—"
    }
}

struct DownloadSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle("Delete Download After Reading", isOn: $store.settings.aidoku.deleteDownloadAfterReading)
                Toggle("Parallel Downloads", isOn: $store.settings.parallelDownloads)
            } header: {
                Text("Downloads")
            } footer: {
                Text("Parallel downloads fetch two chapters at once; turn it off for a server that limits simultaneous requests.")
            }

            Section {
                NavigationLink {
                    DownloadsView()
                } label: {
                    LabeledContent("Downloaded Chapters") {
                        Text(store.downloads.summary)
                    }
                }
            }
        }
        .navigationTitle("Downloads")
        .settingsForm()
        .onChange(of: store.settings) { store.save() }
    }
}
