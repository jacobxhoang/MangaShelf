//
//  RepositoryView.swift
//  Yomu
//
//  Everything one extension repository offers, with the ones already imported
//  marked and a tap to download the rest.
//

import SwiftUI
import UIKit

struct RepositoryView: View {
    let repository: ExtensionRepositories.Repository

    @Environment(AppStore.self) private var store

    @State private var installingPackage: String?
    @State private var installProgress: Double = 0
    @State private var errorMessage: String?
    @State private var query = ""
    @State private var languageFilter: ExtensionLanguage.Filter = .preferred

    private var entries: [RepositoryExtension] {
        store.extensionRepositories.extensions(for: repository)
    }

    private var preferredCode: String {
        ExtensionLanguage.defaultCode()
    }

    /// The catalogue, narrowed to the chosen languages.
    private var languageFilteredEntries: [RepositoryExtension] {
        switch languageFilter {
        case .all:
            return entries
        case .preferred:
            let code = preferredCode
            return entries.filter { ExtensionLanguage.matches($0.language, code: code) }
        case .language(let code):
            return entries.filter { ExtensionLanguage.matches($0.language, code: code) }
        }
    }

    /// The catalogue, narrowed by the language filter and the search field.
    private var visibleEntries: [RepositoryExtension] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return languageFilteredEntries }

        return languageFilteredEntries.filter { entry in
            entry.name.localizedCaseInsensitiveContains(trimmed)
                || entry.language.localizedCaseInsensitiveContains(trimmed)
                || entry.packageName.localizedCaseInsensitiveContains(trimmed)
        }
    }

    /// The single languages this repository offers, so the menu can stop at
    /// those instead of listing every language in the world.
    private var availableLanguages: [String] {
        var seen = Set<String>()
        var codes: [String] = []
        for entry in entries {
            for code in ExtensionLanguage.specificCodes(entry.language) where seen.insert(code).inserted {
                codes.append(code)
            }
        }
        return codes.sorted {
            ExtensionLanguage.name($0).localizedCaseInsensitiveCompare(ExtensionLanguage.name($1)) == .orderedAscending
        }
    }

    private var preferredFilterTitle: String {
        "\(ExtensionLanguage.name(preferredCode)) and multiple languages"
    }

    private var languageFilterTitle: String {
        switch languageFilter {
        case .preferred:
            return preferredFilterTitle
        case .all:
            return "All languages"
        case .language(let code):
            return "\(ExtensionLanguage.name(code)) and multiple languages"
        }
    }

    private var isLoading: Bool {
        store.extensionRepositories.isRefreshing(repository) && entries.isEmpty
    }

    var body: some View {
        Group {
            if entries.isEmpty {
                placeholder
            } else {
                list
            }
        }
        .navigationTitle(repository.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                languageMenu
            }
        }
        .task {
            if repository.isBuiltIn {
                await store.extensionRepositories.loadBuiltIn()
            }
            // Read the index again when it is old, so the versions and the packages each
            // row offers are the ones the repository publishes now.
            await store.extensionRepositories.refreshIfStale(repository)
        }
        .refreshable {
            await store.extensionRepositories.refresh(repository)
        }
        .alert(
            "Could not download",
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

    private var list: some View {
        List {
            if let message = store.extensionRepositories.error(for: repository) {
                Section {
                    Label {
                        Text(message)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(Palette.warning)
                    }
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
                    .paperRow()
                }
            }

            if languageFilteredEntries.isEmpty {
                Section {
                    EmptyStateView(
                        icon: "globe",
                        title: "No matching languages",
                        message: "None of this repository’s \(entries.count) extensions match \(languageFilterTitle).",
                        actionTitle: "Show all languages",
                        action: { languageFilter = .all }
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            } else if visibleEntries.isEmpty {
                Section {
                    EmptyStateView(
                        icon: "magnifyingglass",
                        title: "No extensions match",
                        message: "Nothing in this repository matches “\(query)”."
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            } else {
                if languageFilter != .all {
                    HStack(spacing: 8) {
                        Label("Showing \(languageFilteredEntries.count) of \(entries.count)", systemImage: "globe")
                            .font(.caption)
                            .foregroundStyle(Palette.muted)
                        Spacer(minLength: 8)
                        Button("Show all languages") {
                            languageFilter = .all
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.plain)
                        .foregroundStyle(Palette.accent)
                    }
                    .paperRow()
                }

                ForEach(visibleEntries) { entry in
                    row(for: entry)
                        .paperRow()
                }
            }
        }
        .listStyle(.insetGrouped)
        .paperListBackground()
        .searchable(text: $query, prompt: "Search \(languageFilteredEntries.count) extensions")
        .overlay(alignment: .top) {
            if store.extensionRepositories.isRefreshing(repository) {
                ProgressView()
                    .progressViewStyle(.linear)
                    .tint(Palette.accent)
            }
        }
    }

    private var languageMenu: some View {
        Menu {
            Picker("Languages", selection: $languageFilter) {
                Text(preferredFilterTitle)
                    .tag(ExtensionLanguage.Filter.preferred)
                Text("All languages")
                    .tag(ExtensionLanguage.Filter.all)
                ForEach(availableLanguages, id: \.self) { code in
                    Text(ExtensionLanguage.name(code))
                        .tag(ExtensionLanguage.Filter.language(code))
                }
            }
        } label: {
            Image(systemName: "globe")
                .foregroundStyle(Palette.accent)
        }
        .accessibilityLabel("Language filter")
    }

    @ViewBuilder
    private var placeholder: some View {
        if isLoading {
            VStack(spacing: 14) {
                ProgressView()
                    .tint(Palette.accent)
                Text("Loading the index…")
                    .font(.footnote)
                    .foregroundStyle(Palette.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let message = store.extensionRepositories.error(for: repository) {
            ScrollView {
                EmptyStateView(
                    icon: "exclamationmark.triangle",
                    title: "The index could not be read",
                    message: message,
                    actionTitle: "Try again",
                    action: { Task { await store.extensionRepositories.refresh(repository) } }
                )
                .padding(.top, 50)
            }
        } else {
            ScrollView {
                EmptyStateView(
                    icon: "tray",
                    title: "Nothing here yet",
                    message: "This repository’s index lists no extensions."
                )
                .padding(.top, 50)
            }
        }
    }

    private func subtitle(for entry: RepositoryExtension) -> String {
        var pieces: [String] = []
        if entry.isAnime { pieces.append("Anime") }
        if !entry.language.isEmpty { pieces.append(entry.language.uppercased()) }
        pieces.append(entry.version)
        if entry.sourceCount > 0 {
            pieces.append(entry.sourceCount == 1 ? "1 source" : "\(entry.sourceCount) sources")
        }
        return pieces.joined(separator: " · ")
    }

    private func isInstalled(_ entry: RepositoryExtension) -> Bool {
        store.hostInstalled.contains { $0.packageName == entry.packageName }
            || store.extensionStore.extensions.contains { $0.packageName == entry.packageName }
    }

    private func row(for entry: RepositoryExtension) -> some View {
        let isInstalled = isInstalled(entry)

        return HStack(spacing: 12) {
            icon(for: entry, isInstalled: isInstalled)

            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name)
                    .font(.system(size: 15, weight: .semibold, design: .serif))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(2)

                Text(subtitle(for: entry))
                    .font(.caption2)
                    .foregroundStyle(Palette.muted)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if isInstalled {
                Label("Installed", systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(Palette.positive)
            } else if installingPackage == entry.packageName {
                if ExtensionRuntime.shared.isBundled {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Palette.accent)
                        .frame(width: 22)
                } else {
                    ProgressView(value: installProgress)
                        .progressViewStyle(.circular)
                        .tint(Palette.accent)
                        .frame(width: 22)
                }
            } else {
                Button("Get") {
                    install(entry)
                }
                .buttonStyle(PillButtonStyle(filled: true))
                // The button stays small; the whole 44-point height takes the tap.
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityLabel("Install \(entry.name)")
            }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder
    private func icon(for entry: RepositoryExtension, isInstalled: Bool) -> some View {
        if isInstalled,
           let installed = store.extensionStore.extensions.first(where: { $0.packageName == entry.packageName }),
           let image = store.extensionStore.iconImage(for: installed) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 40, height: 40)
                .background(Palette.surfaceRaised)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 0.7)
                }
        } else {
            // The icon the repository publishes, for an entry that isn't installed here yet.
            ExtensionIcon(url: entry.iconURL, size: 40)
        }
    }

    private func install(_ entry: RepositoryExtension, canRefresh: Bool = true) {
        installingPackage = entry.packageName
        installProgress = 0

        // With the extension runtime in the build, the Yomu host installs it: it downloads the
        // package, checks the repository's signature and converts it for the JVM, as Mihon does.
        if ExtensionRuntime.shared.isBundled {
            Task {
                do {
                    let _: YomuInstalled = try await ExtensionRuntime.shared.call(
                        "install",
                        store.hostInstallParams(for: entry, in: repository)
                    )
                } catch {
                    let message = error.localizedDescription
                    // An index entry can name a package the repository has since moved: read the
                    // catalogue again and try the address it gives now, once.
                    if canRefresh, ExtensionRuntime.isMissingDownload(error) {
                        await store.extensionRepositories.refresh(repository)
                        if let fresh = store.extensionRepositories.extensions(for: repository)
                            .first(where: { $0.packageName == entry.packageName }),
                           let freshURL = fresh.apkURL, freshURL != entry.apkURL {
                            install(fresh, canRefresh: false)
                            return
                        }
                    }
                    errorMessage = message
                }
                await store.refreshHost()
                installingPackage = nil
            }
            return
        }

        guard let url = entry.apkURL else {
            errorMessage = "This index entry has no package to download."
            installingPackage = nil
            return
        }

        Downloader.shared.download(url, progress: { value in
            installProgress = value
        }, completion: { result in
            switch result {
            case .success(let data):
                // The package is parsed and written off the main thread: the spinner
                // stays live while a large extension is installed.
                Task {
                    do {
                        _ = try await store.extensionStore.install(data: data, fileExtension: url.pathExtension)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                    installingPackage = nil
                }
            case .failure(let error):
                let message = error.localizedDescription
                // An index entry can name a package the repository has since moved: read the
                // catalogue again and try the address it gives now, once.
                if canRefresh, let failure = error as? RepositoryError,
                   case .badResponse(404) = failure {
                    Task { @MainActor in
                        await store.extensionRepositories.refresh(repository)
                        if let fresh = store.extensionRepositories.extensions(for: repository)
                            .first(where: { $0.packageName == entry.packageName }),
                           let freshURL = fresh.apkURL, freshURL != url {
                            install(fresh, canRefresh: false)
                        } else {
                            installingPackage = nil
                            errorMessage = message
                        }
                    }
                } else {
                    installingPackage = nil
                    errorMessage = message
                }
            }
        })
    }
}
