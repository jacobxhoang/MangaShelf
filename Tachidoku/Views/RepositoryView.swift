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

    private var entries: [RepositoryExtension] {
        store.extensionRepositories.extensions(for: repository)
    }

    /// The catalogue, narrowed by the search field.
    private var visibleEntries: [RepositoryExtension] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return entries }

        return entries.filter { entry in
            entry.name.localizedCaseInsensitiveContains(trimmed)
                || entry.language.localizedCaseInsensitiveContains(trimmed)
                || entry.packageName.localizedCaseInsensitiveContains(trimmed)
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
                            .foregroundStyle(.orange)
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }
            }

            if visibleEntries.isEmpty {
                ContentUnavailableView {
                    Label("No extensions match", systemImage: "magnifyingglass")
                } description: {
                    Text("Nothing in this repository matches “\(query)”.")
                }
                .listRowSeparator(.hidden)
            } else {
                ForEach(visibleEntries) { entry in
                    row(for: entry)
                }
            }
        }
        .listStyle(.plain)
        .searchable(text: $query, prompt: "Search \(entries.count) extensions")
        .overlay(alignment: .top) {
            if store.extensionRepositories.isRefreshing(repository) {
                ProgressView()
                    .progressViewStyle(.linear)
            }
        }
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
                    .foregroundStyle(.green)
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
           let installed = store.extensionStore.extensions.first(where: { $0.packageName == entry.packageName }),
           let image = store.extensionStore.iconImage(for: installed) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 34, height: 34)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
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
