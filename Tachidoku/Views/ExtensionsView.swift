//
//  ExtensionsView.swift
//  Yomu
//
//  Extension packages the app has loaded: what they declare, and what still
//  stands between them and running.
//

import SwiftUI
import UniformTypeIdentifiers

struct ExtensionsView: View {
    @Environment(AppStore.self) private var store

    @State private var isImporting = false
    @State private var errorMessage: String?
    @State private var selected: InstalledExtension?

    @State private var isAddingRepository = false
    @State private var repositoryAddress = ""
    @State private var updatingPackage: String?
    @State private var addingRepository: String?

    private var packageTypes: [UTType] {
        var types: [UTType] = [.zip, .archive, .data]
        for identifier in ["apk", "jar"] {
            if let type = UTType(filenameExtension: identifier) {
                types.insert(type, at: 0)
            }
        }
        return types
    }

    private func repositoryRow(_ repository: ExtensionRepositories.Repository) -> some View {
        NavigationLink {
            RepositoryView(repository: repository)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(repository.title)
                    .font(.body)
                    .lineLimit(1)
                Text("\(store.extensionRepositories.extensions(for: repository).count) available\(repository.isBuiltIn ? " · built in" : "")")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var suggestedURLs: Set<String> {
        Set(ExtensionRepositories.suggestedRepositories.map(\.urlString))
    }

    private var otherRepositories: [ExtensionRepositories.Repository] {
        store.extensionRepositories.repositories.filter { !suggestedURLs.contains($0.urlString) }
    }

    /// Packages the app imported directly: ones the host also installed are listed above, once.
    private var importedOnlyPackages: [InstalledExtension] {
        let hosted = Set(store.hostInstalled.map(\.packageName))
        return store.extensionStore.extensions.filter { !hosted.contains($0.packageName) }
    }

    private func existingRepository(for suggestion: SuggestedRepository) -> ExtensionRepositories.Repository? {
        store.extensionRepositories.repositories.first { $0.urlString == suggestion.urlString }
    }

    @ViewBuilder
    private func suggestionRow(_ suggestion: SuggestedRepository) -> some View {
        if let repository = existingRepository(for: suggestion) {
            repositoryRow(repository)
                .contextMenu {
                    Button("Remove repository", systemImage: "trash", role: .destructive) {
                        store.extensionRepositories.remove(repository)
                    }
                }
                .swipeActions(edge: .trailing) {
                    Button("Remove", systemImage: "trash", role: .destructive) {
                        store.extensionRepositories.remove(repository)
                    }
                }
        } else {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(suggestion.name)
                        .font(.body)
                        .lineLimit(1)
                    Text(suggestion.note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                if addingRepository == suggestion.urlString {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 22)
                } else {
                    Button("Add") {
                        addSuggested(suggestion)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("Add \(suggestion.name)")
                }
            }
        }
    }

    var body: some View {
        List {
            Section {
                ForEach(otherRepositories) { repository in
                    if repository.isBuiltIn {
                        repositoryRow(repository)
                    } else {
                        repositoryRow(repository)
                            .contextMenu {
                                Button("Remove repository", systemImage: "trash", role: .destructive) {
                                    store.extensionRepositories.remove(repository)
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    store.extensionRepositories.remove(repository)
                                }
                            }
                    }
                }

                Button("Add repository…") {
                    isAddingRepository = true
                }
            } header: {
                Text("Repositories")
            } footer: {
                Text("The Keiyoushi repository is built in, so its catalogue is there on first launch. Add another Mihon or Aniyomi extension repository by the address of its index.")
            }

            Section {
                ForEach(ExtensionRepositories.suggestedMangaRepositories) { suggestion in
                    suggestionRow(suggestion)
                }
            } header: {
                Text("Suggested repositories")
            } footer: {
                Text("Manga extension repositories for Komikku and Mihon forks. Add one to browse and install its extensions.")
            }

            Section {
                ForEach(ExtensionRepositories.aniyomiSuggestions) { suggestion in
                    suggestionRow(suggestion)
                }
            } header: {
                Text("Aniyomi repositories")
            } footer: {
                Text("Extension repositories for Aniyomi anime extensions. Add one to browse and install its extensions; their sources appear under Anime sources in Browse.")
            }

            if ExtensionRuntime.shared.isBundled {
                Section {
                    if store.hostInstalled.isEmpty {
                        Text(store.hostError ?? "Nothing installed yet. Get an extension from a repository above.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.hostInstalled) { item in
                            HostExtensionRow(
                                item: item,
                                iconURL: store.iconURL(forPackage: item.packageName, repoBaseURL: item.repoBaseUrl),
                                update: store.update(for: item),
                                isUpdating: updatingPackage == item.packageName
                            ) {
                                updatingPackage = item.packageName
                                Task {
                                    do {
                                        try await store.updateHostExtension(item)
                                    } catch {
                                        errorMessage = UserFacingError.message(
                                            for: error,
                                            fallback: "Couldn't update this extension. Check your connection and try again."
                                        )
                                    }
                                    updatingPackage = nil
                                }
                            }
                            .contextMenu {
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    Task { await store.removeHostExtension(item) }
                                }
                            }
                            .swipeActions(edge: .trailing) {
                                Button("Remove", systemImage: "trash", role: .destructive) {
                                    Task { await store.removeHostExtension(item) }
                                }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("Installed extensions")
                        Spacer()
                        if store.extensionUpdateCount > 0 {
                            Button("Update all") {
                                updateAll()
                            }
                            .font(.caption.weight(.semibold))
                            .frame(minHeight: 44)
                            .disabled(updatingPackage != nil)
                            .accessibilityLabel("Update all extensions")
                        }
                    }
                } footer: {
                    Text("Manga extensions run on the app’s own interpreter first, with the Java runtime embedded in the app as their fallback; anime extensions run on that runtime. Getting an extension from a repository downloads it, checks its signature and prepares it for both.")
                }
            }

            Section {
                ForEach(importedOnlyPackages) { item in
                    Button {
                        selected = item
                    } label: {
                        ExtensionRow(
                            item: item,
                            size: store.extensionStore.sizeDescription(for: item)
                        )
                    }
                    .buttonStyle(PressedButtonStyle())
                    .contextMenu {
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            store.extensionStore.remove(item)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            store.extensionStore.remove(item)
                        }
                    }
                }
            } header: {
                Text("Imported packages")
            } footer: {
                Text(ExtensionRuntime.shared.isBundled
                     ? "The app reads a package’s manifest, icon and declared sources. Its own code runs on the app’s interpreter; extensions installed from a repository also use the embedded Java runtime as a fallback."
                     : "The app reads a package’s manifest, icon and declared sources. Its own code runs on the interpreter inside the app.")
            }

            if !ExtensionRuntime.shared.isBundled {
                Section {
                    LabeledContent("Runtime", value: "On device")
                    Text("The interpreter runs an extension’s own code on this device: it builds requests with OkHttp’s classes, makes them with URLSession, reads the HTML with jsoup’s selectors and decodes JSON with kotlinx.serialization’s shapes. A source’s popular list, search, details, chapters and pages all come from it.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("What is missing")
                }
            }
        }
        .task {
            // The built-in catalogue is read in the background at launch: wait for it first,
            // then refresh the repositories, which is what says whether an extension has an update.
            await store.extensionRepositories.loadBuiltIn()
            await store.extensionRepositories.refreshAllIfStale()
            // The host already starts reading what it installed at launch; only ask again
            // when that failed, so opening the list does not reload every extension's sources.
            if store.hostError != nil {
                await store.refreshHost()
            }
            await store.installMissingInterpreterCopies()
        }
        .navigationTitle("Extensions")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    isImporting = true
                } label: {
                    Label("Import extension", systemImage: "plus")
                }
            }
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: packageTypes,
            allowsMultipleSelection: true
        ) { result in
            handleImport(result)
        }
        .sheet(item: $selected) { item in
            ExtensionDetailView(item: item)
        }
        .alert("Add repository", isPresented: $isAddingRepository) {
            TextField("https://example.com/index.min.json", text: $repositoryAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button("Add") {
                addRepository()
            }
            Button("Cancel", role: .cancel) {
                repositoryAddress = ""
            }
        } message: {
            Text("Paste the address of a repository’s index (index.min.json, index.json or index.pb).")
        }
        .alert(
            "Couldn't finish that",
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

    private func addRepository() {
        let address = repositoryAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        repositoryAddress = ""

        guard !address.isEmpty else { return }

        Task {
            do {
                try await store.extensionRepositories.add(address)
            } catch {
                errorMessage = UserFacingError.message(
                    for: error,
                    fallback: "Couldn't add that repository. Check the address and your connection."
                )
            }
        }
    }

    private func addSuggested(_ suggestion: SuggestedRepository) {
        addingRepository = suggestion.urlString
        Task {
            do {
                try await store.extensionRepositories.add(suggestion.urlString)
            } catch {
                errorMessage = UserFacingError.message(
                    for: error,
                    fallback: "Couldn't add this repository. Check your connection and try again."
                )
            }
            addingRepository = nil
        }
    }

    /// Updates every extension a repository offers a newer build of, one at a time.
    private func updateAll() {
        Task {
            for item in store.hostInstalled where store.update(for: item) != nil {
                updatingPackage = item.packageName
                do {
                    try await store.updateHostExtension(item)
                } catch {
                    errorMessage = UserFacingError.message(
                        for: error,
                        fallback: "Couldn't update this extension. Check your connection and try again."
                    )
                }
            }
            updatingPackage = nil
        }
    }

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            // Each package is read, parsed and written off the main thread, and several
            // picked together are installed side by side: the list stays live while
            // they are imported, and a failure names the file it came from.
            Task {
                var failures: [String] = []

                await withTaskGroup(of: String?.self) { group in
                    for url in urls {
                        group.addTask {
                            do {
                                _ = try await store.extensionStore.install(fileURL: url)
                                return nil
                            } catch {
                                return "\(url.lastPathComponent): "
                                    + UserFacingError.message(for: error, fallback: "Couldn't import this package.")
                            }
                        }
                    }
                    for await failure in group {
                        if let failure { failures.append(failure) }
                    }
                }

                if !failures.isEmpty {
                    errorMessage = failures.sorted().joined(separator: "\n")
                }
            }

        case .failure(let error):
            errorMessage = UserFacingError.message(
                for: error,
                fallback: "Couldn't open that package. Try again."
            )
        }
    }
}

private struct ExtensionRow: View {
    let item: InstalledExtension
    let size: String

    @Environment(AppStore.self) private var store
    @State private var icon: UIImage?

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let icon {
                    Image(uiImage: icon)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "shippingbox")
                        .font(.title3)
                        .foregroundStyle(.tint)
                }
            }
            .frame(width: 38, height: 38)
            .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .accessibilityHidden(true)
            .task(id: "\(item.packageName)|\(item.importedAt.timeIntervalSince1970)") {
                icon = await store.extensionStore.iconImageAsync(for: item)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(item.displayName)
                    .font(.body.weight(.medium))
                    .lineLimit(1)

                Text("\(item.versionName.isEmpty ? "no version" : item.versionName) · \(size)")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text(item.sourceClasses.count == 1 ? "1 source" : "\(item.sourceClasses.count) sources")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if !item.hasDex {
                Text("No code")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

/// An extension the Yomu host installed: its own code runs on the embedded JVM.
private struct HostExtensionRow: View {
    let item: YomuInstalled
    var iconURL: URL?
    var update: (repository: ExtensionRepositories.Repository, entry: RepositoryExtension)?
    var isUpdating: Bool
    var onUpdate: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            ExtensionIcon(url: iconURL)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.name)
                    .font(.body.weight(.medium))
                    .lineLimit(1)

                Text("\(item.versionName.isEmpty ? "no version" : item.versionName) · \(item.kind == .anime ? "Anime" : "Manga")")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text(item.sourceClassNames.count == 1 ? "1 source" : "\(item.sourceClassNames.count) sources")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if isUpdating {
                ProgressView()
                    .controlSize(.small)
            } else if let update {
                Button("Update") {
                    onUpdate()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                // The button stays small; the whole 44-point height takes the tap.
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityLabel("Update \(item.name) to \(update.entry.version)")
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

private struct ExtensionDetailView: View {
    let item: InstalledExtension

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section("Package") {
                    LabeledContent("Name", value: item.displayName)
                    LabeledContent("Package", value: item.packageName)
                    LabeledContent("Version", value: item.versionName.isEmpty ? "—" : item.versionName)
                    LabeledContent("Version code", value: "\(item.versionCode)")
                    LabeledContent("Extension lib", value: item.extensionLib ?? "—")
                    LabeledContent("Signed", value: item.isSigned ? "Yes" : "No")
                    LabeledContent("classes.dex", value: item.hasDex ? "Present" : "Missing")
                }

                Section("Declared sources") {
                    if item.sourceClasses.isEmpty {
                        Text("The manifest declares no source classes.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(item.sourceClasses, id: \.self) { name in
                            Text(name)
                                .font(.caption.monospaced())
                                .textSelection(.enabled)
                        }
                    }
                }

                Section("Status") {
                    Label("Bytecode runtime on device", systemImage: "cpu")
                        .foregroundStyle(.primary)
                    NavigationLink {
                        RuntimeView(item: item)
                    } label: {
                        Label("What the runtime sees", systemImage: "gearshape.2")
                    }
                    Text("This extension’s own code runs on the app’s interpreter, with stand-ins for the OkHttp, jsoup and kotlinx.serialization calls it makes.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle(item.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
