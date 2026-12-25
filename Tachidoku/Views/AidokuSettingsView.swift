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

    private var defaultCategoryBinding: Binding<String> {
        Binding(
            get: { store.settings.aidoku.defaultCategory },
            set: { store.settings.aidoku.defaultCategory = $0; store.save() }
        )
    }

    private var lockedCategoriesBinding: Binding<[String]> {
        Binding(
            get: { store.settings.aidoku.lockedCategories },
            set: { store.settings.aidoku.lockedCategories = $0; store.save() }
        )
    }

    private var excludedCategoriesBinding: Binding<[String]> {
        Binding(
            get: { store.settings.aidoku.excludedUpdateCategories },
            set: { store.settings.aidoku.excludedUpdateCategories = $0; store.save() }
        )
    }

    private var skipTitlesBinding: Binding<[String]> {
        Binding(
            get: { store.settings.aidoku.skipTitles },
            set: { store.settings.aidoku.skipTitles = $0; store.save() }
        )
    }

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle("Open Reader View", isOn: $store.settings.aidoku.opensReaderView)
                Toggle("Resume Last Opened Chapter", isOn: $store.settings.aidoku.resumeLastOpenedChapter)
                Toggle("Continue Reading on Reselect", isOn: $store.settings.aidoku.continueReadingOnReselect)
                Toggle("Unread Chapter Badges", isOn: $store.settings.aidoku.unreadChapterBadges)
                Toggle("Downloaded Chapter Badges", isOn: $store.settings.aidoku.downloadedChapterBadges)
                Picker("Pin Titles", selection: $store.settings.aidoku.pinTitles) {
                    ForEach(PinTitlesOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
            }

            Section {
                Toggle("Lock Library", isOn: $store.settings.aidoku.lockLibrary)
                Toggle("Lock History Tab", isOn: $store.settings.aidoku.lockHistoryTab)
            } footer: {
                Text("Library and history locks are kept in settings; Face ID opens a locked tab when the device supports it.")
            }

            Section("Categories") {
                NavigationLink {
                    CategoriesView()
                } label: {
                    Label("Categories", systemImage: "square.stack")
                }
                NavigationLink {
                    FilterGroupsView()
                } label: {
                    Label("Filter Groups", systemImage: "line.3.horizontal.decrease.circle")
                }
                Picker("Default Category", selection: defaultCategoryBinding) {
                    Text("Always Ask").tag("")
                    Text("None").tag("none")
                    ForEach(store.categories) { category in
                        Text(category.name).tag(category.id)
                    }
                }
                NavigationLink {
                    CategoryMultiSelectView(
                        title: "Locked Categories",
                        selection: lockedCategoriesBinding
                    )
                } label: {
                    LabeledContent("Locked Categories") {
                        Text("\(store.settings.aidoku.lockedCategories.count)")
                    }
                }
                .disabled(!store.settings.aidoku.lockLibrary)
                Toggle("Show Uncategorized Category", isOn: $store.settings.aidoku.showUncategorizedCategory)
            }

            Section {
                Picker("Update Interval", selection: $store.settings.aidoku.updateInterval) {
                    ForEach(LibraryUpdateInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                }
                NavigationLink {
                    SkipTitlesView(selection: skipTitlesBinding)
                } label: {
                    LabeledContent("Skip Titles") {
                        Text("\(store.settings.aidoku.skipTitles.count)")
                    }
                }
                NavigationLink {
                    CategoryMultiSelectView(
                        title: "Excluded Categories",
                        selection: excludedCategoriesBinding
                    )
                } label: {
                    LabeledContent("Excluded Categories") {
                        Text("\(store.settings.aidoku.excludedUpdateCategories.count)")
                    }
                }
                Toggle("Only Update on Wi-Fi", isOn: $store.settings.aidoku.updateOnlyOnWifi)
                Toggle("Refresh Metadata", isOn: $store.settings.aidoku.refreshMetadata)
                Toggle("New Chapter Notifications", isOn: $store.settings.aidoku.notifyNewChapters)
            } header: {
                Text("Library Updating")
            } footer: {
                Text("New chapter notifications ask for permission when the app checks the library for new chapters.")
            }

            Section {
                Toggle("Background Refresh", isOn: $store.settings.aidoku.backgroundRefresh)
            } footer: {
                Text("Background refresh updates the library when the system lets the app run in the background.")
            }
        }
        .navigationTitle("Library")
        .settingsForm()
        .onChange(of: store.settings) { store.save() }
    }
}

private struct FilterGroupsView: View {
    @Environment(AppStore.self) private var store
    @State private var showsNamePrompt = false
    @State private var groupName = ""

    var body: some View {
        List {
            if store.settings.aidoku.filterGroups.isEmpty {
                Text("No filter groups yet. Save the library's current sort and filter as a group to come back to it later.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(store.settings.aidoku.filterGroups) { group in
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.name)
                    Text("\(group.sort.title) · \(group.filter.title) · \(group.display.title)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) {
                        store.settings.aidoku.filterGroups.removeAll { $0.id == group.id }
                        store.save()
                    } label: {
                        Label("Delete", systemImage: "trash")
                    }
                }
            }
            Button("Save Current Filter as Group", systemImage: "plus") {
                groupName = "Filter group \(store.settings.aidoku.filterGroups.count + 1)"
                showsNamePrompt = true
            }
        }
        .navigationTitle("Filter Groups")
        .settingsForm()
        .alert("Name this filter group", isPresented: $showsNamePrompt) {
            TextField("Name", text: $groupName)
            Button("Save") {
                let name = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
                let group = LibraryFilterGroup(
                    name: name.isEmpty ? "Filter group" : name,
                    sort: store.settings.librarySort,
                    filter: store.settings.libraryFilter,
                    display: store.settings.libraryDisplay
                )
                store.settings.aidoku.filterGroups.append(group)
                store.save()
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

private struct CategoryMultiSelectView: View {
    @Environment(AppStore.self) private var store
    let title: String
    @Binding var selection: [String]

    var body: some View {
        List {
            if store.categories.isEmpty {
                Text("No categories yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ForEach(store.categories) { category in
                Button {
                    if selection.contains(category.id) {
                        selection.removeAll { $0 == category.id }
                    } else {
                        selection.append(category.id)
                    }
                } label: {
                    HStack {
                        Text(category.name)
                            .foregroundStyle(.primary)
                        Spacer()
                        if selection.contains(category.id) {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                }
            }
        }
        .navigationTitle(title)
        .settingsForm()
    }
}

private struct SkipTitlesView: View {
    @Binding var selection: [String]

    var body: some View {
        List {
            ForEach(SkipUpdateRule.allCases) { rule in
                Button {
                    if selection.contains(rule.rawValue) {
                        selection.removeAll { $0 == rule.rawValue }
                    } else {
                        selection.append(rule.rawValue)
                    }
                } label: {
                    HStack {
                        Text(rule.title)
                            .foregroundStyle(.primary)
                        Spacer()
                        if selection.contains(rule.rawValue) {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                }
            }
        }
        .navigationTitle("Skip Titles")
        .settingsForm()
    }
}

// MARK: - Reader

struct ReaderSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var showsAutoWebtoonInfo = false

    private var fontFamilies: [String] {
        ["System"] + UIFont.familyNames.sorted()
    }

    private var pageLayoutBinding: Binding<PagedLayoutOption> {
        Binding(
            get: { store.settings.aidoku.pagedPageLayout },
            set: { value in
                store.settings.aidoku.pagedPageLayout = value
                store.settings.doublePage = value != .single
                store.save()
            }
        )
    }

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
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("About Auto Webtoon Mode")
                }
                Toggle("Skip Duplicate Chapters", isOn: $store.settings.aidoku.skipDuplicateChapters)
                Toggle("Mark Duplicate Chapters", isOn: $store.settings.aidoku.markDuplicateChapters)
                Toggle("Downsample Images", isOn: $store.settings.aidoku.downsampleImages)
                Toggle("Crop Borders", isOn: $store.settings.aidoku.cropBorders)
                Toggle("Disable Quick Actions", isOn: $store.settings.aidoku.disableQuickActions)
                Toggle("Disable Double Tap Zoom", isOn: $store.settings.aidoku.disableDoubleTap)
                Toggle("Show Page Numbers", isOn: $store.settings.showPageNumber)
                Toggle("Keep the Screen On", isOn: $store.settings.keepScreenOn)
                Toggle("Live Text", isOn: $store.settings.aidoku.liveText)
                Toggle("Hide Bars on Swipe", isOn: $store.settings.aidoku.hideBarsOnSwipe)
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

            Section("Tap Zones") {
                Picker("Tap Zones", selection: $store.settings.aidoku.tapZone) {
                    ForEach(ReaderTapZoneOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                Toggle("Invert Tap Zones", isOn: $store.settings.aidoku.invertTapZones)
                Toggle("Animate Page Transitions", isOn: $store.settings.aidoku.animatePageTransitions)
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
                Picker("Page Layout", selection: pageLayoutBinding) {
                    ForEach(PagedLayoutOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                Toggle("Page Offset", isOn: $store.settings.aidoku.pagedPageOffset)
                Toggle("Split Wide Images", isOn: $store.settings.aidoku.splitWideImages)
                Toggle("Reverse Split Order", isOn: $store.settings.aidoku.reverseSplitOrder)
                    .disabled(!store.settings.aidoku.splitWideImages)
            }

            Section {
                Toggle("Infinite Vertical Scroll", isOn: $store.settings.aidoku.verticalInfiniteScroll)
                Toggle("Auto Scroll", isOn: $store.settings.aidoku.autoScroll)
                Stepper(
                    "Auto Scroll Speed: \(store.settings.aidoku.autoScrollSpeed)",
                    value: $store.settings.aidoku.autoScrollSpeed,
                    in: 1...10
                )
                .disabled(!store.settings.aidoku.autoScroll)
                Picker("Auto Scroll Position", selection: $store.settings.aidoku.autoScrollPosition) {
                    ForEach(AutoScrollPositionOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .disabled(!store.settings.aidoku.autoScroll)
                Toggle("Pillarbox", isOn: $store.settings.aidoku.pillarbox)
                Stepper(
                    "Pillarbox Amount: \(store.settings.aidoku.pillarboxAmount)%",
                    value: $store.settings.aidoku.pillarboxAmount,
                    in: 5...95,
                    step: 5
                )
                .disabled(!store.settings.aidoku.pillarbox)
                Picker("Pillarbox Orientation", selection: $store.settings.aidoku.pillarboxOrientation) {
                    ForEach(PillarboxOrientationOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                .disabled(!store.settings.aidoku.pillarbox)
            } header: {
                Text("Webtoon")
            } footer: {
                Text("Pillarbox adds side margins in the orientations chosen.")
            }

            Section("Text Reader (Experimental)") {
                Picker("Text Reader Style", selection: $store.settings.aidoku.textReaderStyle) {
                    ForEach(TextReaderStyleOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                Picker("Text Font Family", selection: $store.settings.aidoku.textFontFamily) {
                    ForEach(fontFamilies, id: \.self) { family in
                        Text(family).tag(family)
                    }
                }
                Stepper(
                    "Text Font Size: \(store.settings.aidoku.textFontSize)",
                    value: $store.settings.aidoku.textFontSize,
                    in: 12...32,
                    step: 2
                )
                Stepper(
                    "Text Line Spacing: \(store.settings.aidoku.textLineSpacing)",
                    value: $store.settings.aidoku.textLineSpacing,
                    in: 0...24,
                    step: 2
                )
                Stepper(
                    "Text Horizontal Padding: \(store.settings.aidoku.textHorizontalPadding)",
                    value: $store.settings.aidoku.textHorizontalPadding,
                    in: 8...48,
                    step: 4
                )
                Picker("Text Theme", selection: $store.settings.aidoku.textTheme) {
                    ForEach(ReaderTextThemeOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
                Picker("Appearance", selection: $store.settings.aidoku.textThemeAppearance) {
                    ForEach(TextThemeAppearanceOption.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
            }
        }
        .navigationTitle("Reader")
        .settingsForm()
        .onChange(of: store.settings) { store.save() }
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

    private var restrictedLanguagesBinding: Binding<[String]> {
        Binding(
            get: { store.settings.aidoku.restrictedOCRLanguages },
            set: { store.settings.aidoku.restrictedOCRLanguages = $0; store.save() }
        )
    }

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
                Picker("Lookup Gesture", selection: $store.settings.aidoku.lookupGesture) {
                    ForEach(DictionaryLookupGesture.allCases) { gesture in
                        Text(gesture.title).tag(gesture)
                    }
                }
                Picker("Update Interval", selection: $store.settings.aidoku.dictionaryUpdateInterval) {
                    ForEach(DictionaryUpdateInterval.allCases) { interval in
                        Text(interval.title).tag(interval)
                    }
                }
                .disabled(!store.settings.aidoku.dictionaryEnabled)
            }

            Section {
                Toggle("Text Overlay Mode (Experimental)", isOn: $store.settings.aidoku.textOverlayMode)
                Stepper(
                    "Overlay Padding: \(Int(store.settings.aidoku.overlayPadding))",
                    value: $store.settings.aidoku.overlayPadding,
                    in: 0...10,
                    step: 1
                )
                Stepper(
                    "Overlay Text Scale: \(String(format: "%.2f", store.settings.aidoku.overlayTextScaleMultiplier))",
                    value: $store.settings.aidoku.overlayTextScaleMultiplier,
                    in: 0.5...1.25,
                    step: 0.05
                )
            } footer: {
                Text("Text overlay mode draws the recognized text over the page.")
            }
            .disabled(!store.settings.aidoku.dictionaryEnabled)

            Section {
                Toggle("Restrict OCR Languages", isOn: $store.settings.aidoku.restrictOCRLanguages)
                NavigationLink {
                    LanguageMultiSelectView(
                        title: "OCR Languages",
                        selection: restrictedLanguagesBinding
                    )
                } label: {
                    LabeledContent("OCR Languages") {
                        Text("\(store.settings.aidoku.restrictedOCRLanguages.count)")
                    }
                }
                .disabled(!store.settings.aidoku.restrictOCRLanguages)
            } footer: {
                Text("Only the languages chosen are recognized when restricting OCR languages is on.")
            }
            .disabled(!store.settings.aidoku.dictionaryEnabled)

            Section("Dictionary Popup") {
                Picker("Display Mode", selection: $store.settings.aidoku.dictionaryDisplayMode) {
                    ForEach(DictionaryDisplayModeOption.allCases) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                Stepper(
                    "Popup Width: \(Int(store.settings.aidoku.popupWidth))",
                    value: $store.settings.aidoku.popupWidth,
                    in: 220...500,
                    step: 10
                )
                .disabled(store.settings.aidoku.dictionaryDisplayMode == .fullWidth)
                Stepper(
                    "Popup Height: \(Int(store.settings.aidoku.popupHeight))",
                    value: $store.settings.aidoku.popupHeight,
                    in: 160...350,
                    step: 10
                )
            }
            .disabled(!store.settings.aidoku.dictionaryEnabled)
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

private struct LanguageMultiSelectView: View {
    let title: String
    @Binding var selection: [String]

    private var languages: [(code: String, name: String)] {
        Locale.isoLanguageCodes.compactMap { code in
            guard let name = Locale.current.localizedString(forLanguageCode: code) else { return nil }
            return (code, name)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        List {
            ForEach(languages, id: \.code) { language in
                Button {
                    if selection.contains(language.code) {
                        selection.removeAll { $0 == language.code }
                    } else {
                        selection.append(language.code)
                    }
                } label: {
                    HStack {
                        Text(language.name)
                            .foregroundStyle(.primary)
                        Spacer()
                        if selection.contains(language.code) {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                }
            }
        }
        .navigationTitle(title)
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
                errorMessage = error.localizedDescription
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
                TextField("Log Server", text: $store.settings.aidoku.logServer)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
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

struct SourceListsSettingsView: View {
    var body: some View {
        Form {
            Section {
                NavigationLink {
                    ExtensionsView()
                } label: {
                    Label("Manage Source Lists", systemImage: "globe")
                }
            } footer: {
                Text("Source lists are extension repositories: their index URLs list the extensions that can be installed from Browse.")
            }
        }
        .navigationTitle("Source Lists")
        .settingsForm()
    }
}

struct DownloadSettingsView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Toggle("Only Download on Wi-Fi", isOn: $store.settings.aidoku.downloadOnlyOnWifi)
                Toggle("Delete Download After Reading", isOn: $store.settings.aidoku.deleteDownloadAfterReading)
                Toggle("Compress Downloads", isOn: $store.settings.aidoku.compressDownloads)
                Toggle("Parallel Downloads", isOn: $store.settings.parallelDownloads)
                Toggle("Background Downloading", isOn: $store.settings.aidoku.backgroundDownloading)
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
