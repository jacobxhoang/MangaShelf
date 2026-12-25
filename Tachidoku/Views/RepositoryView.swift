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
    @State private var availableLanguageCodes: [String] = []

    private var entries: [RepositoryExtension] {
        store.extensionRepositories.extensions(for: repository)
    }

    private var preferredCode: String {
        ExtensionLanguage.defaultCode()
    }

    /// The catalogue, narrowed to the chosen languages.
    private func filteredEntries(_ all: [RepositoryExtension]) -> [RepositoryExtension] {
        switch languageFilter {
        case .all:
            return all
        case .preferred:
            let code = preferredCode
            return all.filter { ExtensionLanguage.matches($0.language, code: code) }
        case .language(let code):
            return all.filter { ExtensionLanguage.matches($0.language, code: code) }
        }
    }

    /// The catalogue, narrowed by the search field from the language-filtered list.
    private func searchEntries(_ filtered: [RepositoryExtension]) -> [RepositoryExtension] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return filtered }

        return filtered.filter { entry in
            entry.name.localizedCaseInsensitiveContains(trimmed)
                || entry.language.localizedCaseInsensitiveContains(trimmed)
                || entry.packageName.localizedCaseInsensitiveContains(trimmed)
        }
    }

    /// The single languages this repository offers, worked out when its index changes instead
    /// of on every keystroke in the search field.
    private func computeAvailableLanguages() -> [String] {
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
        .task(id: store.extensionRepositories.revision) {
            availableLanguageCodes = computeAvailableLanguages()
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
        let allEntries = entries
        let filtered = filteredEntries(allEntries)
        let visible = searchEntries(filtered)

        return List {
            if let message = store.extensionRepositories.error(for: repository) {
                Section {
                    Label {
                        Text(message)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            }

            if filtered.isEmpty {
                ContentUnavailableView {
                    Label("No matching languages", systemImage: "globe")
                } description: {
                    Text("None of this repository’s \(allEntries.count) extensions match \(languageFilterTitle).")
                } actions: {
                    Button("Show all languages") {
                        languageFilter = .all
                    }
                    .buttonStyle(.borderedProminent)
                }
                .listRowSeparator(.hidden)
            } else if visible.isEmpty {
                ContentUnavailableView {
                    Label("No extensions match", systemImage: "magnifyingglass")
                } description: {
                    Text("Nothing in this repository matches “\(query)”.")
                }
                .listRowSeparator(.hidden)
            } else {
                if languageFilter != .all {
                    HStack(spacing: 8) {
                        Label("Showing \(filtered.count) of \(allEntries.count)", systemImage: "globe")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("Show all languages") {
                            languageFilter = .all
                        }
                        .font(.caption.weight(.medium))
                        .buttonStyle(.borderless)
                        .frame(minHeight: 44)
                    }
                    .listRowSeparator(.hidden)
                }

                ForEach(visible) { entry in
                    row(for: entry)
                }
            }
        }
        .listStyle(.plain)
        .searchable(text: $query, prompt: "Search \(filtered.count) extensions")
        .overlay(alignment: .top) {
            if store.extensionRepositories.isRefreshing(repository) {
                ProgressView()
                    .progressViewStyle(.linear)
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
                ForEach(availableLanguageCodes, id: \.self) { code in
                    Text(ExtensionLanguage.name(code))
                        .tag(ExtensionLanguage.Filter.language(code))
                }
            }
        } label: {
            Image(systemName: "globe")
        }
        .accessibilityLabel("Language filter")
        .accessibilityValue(languageFilterTitle)
    }

    @ViewBuilder
    private var placeholder: some View {
        if isLoading {
            ProgressView("Loading the index…")
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let message = store.extensionRepositories.error(for: repository) {
            ContentUnavailableView {
                Label("The index could not be read", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Try again") {
                    Task { await store.extensionRepositories.refresh(repository) }
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            ContentUnavailableView {
                Label("Nothing here yet", systemImage: "tray")
            } description: {
                Text("This repository’s index lists no extensions.")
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
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)

                Text(subtitle(for: entry))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if isInstalled {
                Label("Installed", systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.tint)
            } else if installingPackage == entry.packageName {
                if ExtensionRuntime.shared.isBundled {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 22)
                } else {
                    ProgressView(value: installProgress)
                        .progressViewStyle(.circular)
                        .frame(width: 22)
                }
            } else {
                Button("Get") {
                    install(entry)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                // The button stays small; the whole 44-point height takes the tap.
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityLabel("Install \(entry.name)")
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func icon(for entry: RepositoryExtension, isInstalled: Bool) -> some View {
        if isInstalled,
           let installed = store.extensionStore.extensions.first(where: { $0.packageName == entry.packageName }) {
            LocalExtensionIcon(item: installed)
        } else {
            // The icon the repository publishes, for an entry that isn't installed here yet.
            ExtensionIcon(url: entry.iconURL, size: 34)
        }
    }

    private func install(_ entry: RepositoryExtension, canRefresh: Bool = true) {
        installingPackage = entry.packageName
        installProgress = 0

        // With the extension runtime in the build, the Yomu host installs it: it downloads the
        // package, checks the repository's signature and converts it for the JVM, as Mihon does.
        // The interpreter's own copy is kept alongside it, and the interpreter runs it first.
        if ExtensionRuntime.shared.isBundled {
            Task {
                do {
                    try await store.installHostPackage(entry, in: repository)
                } catch {
                    let message = UserFacingError.message(for: error, fallback: "Couldn't install this extension. Check your connection and try again.")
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
                        errorMessage = UserFacingError.message(for: error, fallback: "Couldn't install this extension. Check your connection and try again.")
                    }
                    installingPackage = nil
                }
            case .failure(let error):
                let message = UserFacingError.message(for: error, fallback: "Couldn't install this extension. Check your connection and try again.")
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


/// An installed package's own icon, read off the main thread so scrolling the catalogue
/// never decodes a PNG while the next rows are being laid out.
private struct LocalExtensionIcon: View {
    let item: InstalledExtension

    @Environment(AppStore.self) private var store
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "shippingbox")
                    .font(.title3)
                    .foregroundStyle(.tint)
            }
        }
        .frame(width: 34, height: 34)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .task(id: "\(item.packageName)|\(item.importedAt.timeIntervalSince1970)") {
            image = await store.extensionStore.iconImageAsync(for: item)
        }
        .accessibilityHidden(true)
    }
}
