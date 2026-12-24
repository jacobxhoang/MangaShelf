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
            HStack(spacing: 12) {
                IconBadge(systemName: repository.isBuiltIn ? "shippingbox" : "tray.full", size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(repository.title)
                        .font(.system(size: 15.5, weight: .semibold, design: .serif))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Text("\(store.extensionRepositories.extensions(for: repository).count) available\(repository.isBuiltIn ? " · built in" : "")")
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
            }
            .padding(.vertical, 3)
        }
        .paperRow()
    }

    private func listHeader(_ title: String) -> some View {
        Text(title)
            .font(TypeScale.eyebrow)
            .tracking(1.2)
            .foregroundStyle(Palette.muted)
            .textCase(nil)
    }

    private var suggestedURLs: Set<String> {
        Set(ExtensionRepositories.aniyomiSuggestions.map(\.urlString))
    }

    private var otherRepositories: [ExtensionRepositories.Repository] {
        store.extensionRepositories.repositories.filter { !suggestedURLs.contains($0.urlString) }
    }

    private func existingRepository(for suggestion: SuggestedRepository) -> ExtensionRepositories.Repository? {
        store.extensionRepositories.repositories.first { $0.urlString == suggestion.urlString }
    }

    @ViewBuilder
    private func aniyomiRepositoryRow(_ suggestion: SuggestedRepository) -> some View {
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
                IconBadge(systemName: "play.rectangle", size: 36)
                VStack(alignment: .leading, spacing: 2) {
                    Text(suggestion.name)
                        .font(.system(size: 15.5, weight: .semibold, design: .serif))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Text(suggestion.note)
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                        .lineLimit(2)
                }

                Spacer(minLength: 8)

                if addingRepository == suggestion.urlString {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Palette.accent)
                        .frame(width: 22)
                } else {
                    Button("Add") {
                        addSuggested(suggestion)
                    }
                    .buttonStyle(PillButtonStyle(filled: true))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .accessibilityLabel("Add \(suggestion.name)")
                }
            }
            .padding(.vertical, 3)
            .paperRow()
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
                .foregroundStyle(Palette.accent)
                .paperRow()
            } header: {
                listHeader("Repositories")
            } footer: {
                Text("The Keiyoushi repository is built in, so its catalogue is there on first launch. Add another Mihon or Aniyomi extension repository by the address of its index.")
                    .foregroundStyle(Palette.subtle)
            }

            Section {
                ForEach(ExtensionRepositories.aniyomiSuggestions) { suggestion in
                    aniyomiRepositoryRow(suggestion)
                }
            } header: {
                listHeader("Aniyomi repositories")
            } footer: {
                Text("Extension repositories for Aniyomi anime extensions. Add one to browse and install its extensions; their sources appear under Anime sources in Browse.")
                    .foregroundStyle(Palette.subtle)
            }

            if ExtensionRuntime.shared.isBundled {
                Section {
                    if store.hostInstalled.isEmpty {
                        Text(store.hostError ?? "Nothing installed yet. Get an extension from a repository above.")
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    } else {
                        ForEach(store.hostInstalled) { item in
                            HostExtensionRow(
                                item: item,
                                iconURL: store.extensionRepositories.iconURL(for: item.packageName),
                                update: store.update(for: item),
                                isUpdating: updatingPackage == item.packageName
                            ) {
                                updatingPackage = item.packageName
                                Task {
                                    do {
                                        try await store.updateHostExtension(item)
                                    } catch {
                                        errorMessage = error.localizedDescription
                                    }
                                    updatingPackage = nil
                                }
                            }
                            .paperRow()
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
                        listHeader("Installed extensions")
                        Spacer()
                        if store.extensionUpdateCount > 0 {
                            Button("Update all") {
                                updateAll()
                            }
                            .buttonStyle(PillButtonStyle(filled: true))
                            .disabled(updatingPackage != nil)
                            .accessibilityLabel("Update all extensions")
                            .textCase(nil)
                        }
                    }
                } footer: {
                    Text("Each extension’s own Kotlin code runs on the Java runtime embedded in the app, with the Android libraries it expects — the way Mihon runs it on Android. Getting an extension from a repository downloads it, checks its signature and converts it for the runtime.")
                        .foregroundStyle(Palette.subtle)
                }
            }

            Section {
                ForEach(store.extensionStore.extensions) { item in
                    Button {
                        selected = item
                    } label: {
                        ExtensionRow(
                            item: item,
                            icon: store.extensionStore.iconImage(for: item),
                            size: store.extensionStore.sizeDescription(for: item)
                        )
                    }
                    .buttonStyle(PressedButtonStyle())
                    .paperRow()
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
                listHeader("Imported packages")
            } footer: {
                Text("The app reads a package’s manifest, icon and declared sources. Its own code runs on the extension runtime inside the app: the embedded Java runtime when this build carries it, and the app’s interpreter otherwise.")
                    .foregroundStyle(Palette.subtle)
            }

            if !ExtensionRuntime.shared.isBundled {
                Section {
                    LabeledContent("Runtime", value: "On device")
                    Text("The interpreter runs an extension’s own code on this device: it builds requests with OkHttp’s classes, makes them with URLSession, reads the HTML with jsoup’s selectors and decodes JSON with kotlinx.serialization’s shapes. A source’s popular list, search, details, chapters and pages all come from it.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                } header: {
                    listHeader("What is missing")
                }
            }
        }
        .listStyle(.insetGrouped)
        .paperListBackground()
        .task {
            // The built-in catalogue is read in the background at launch: wait for it first,
            // then refresh the repositories, which is what says whether an extension has an update.
            await store.extensionRepositories.loadBuiltIn()
            for repository in store.extensionRepositories.repositories {
                await store.extensionRepositories.refreshIfStale(repository)
            }
            // The host already starts reading what it installed at launch; only ask again
            // when that failed, so opening the list does not reload every extension's sources.
            if store.hostError != nil {
                await store.refreshHost()
            }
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
            "Something went wrong",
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
                errorMessage = error.localizedDescription
            }
        }
    }

    private func addSuggested(_ suggestion: SuggestedRepository) {
        addingRepository = suggestion.urlString
        Task {
            do {
                try await store.extensionRepositories.add(suggestion.urlString)
            } catch {
                errorMessage = error.localizedDescription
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
                    errorMessage = error.localizedDescription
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
                                return "\(url.lastPathComponent): \(error.localizedDescription)"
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
            errorMessage = error.localizedDescription
        }
    }
}

private struct ExtensionRow: View {
    let item: InstalledExtension
    let icon: UIImage?
    let size: String

    var body: some View {
        HStack(spacing: 13) {
            Group {
                if let icon {
                    Image(uiImage: icon)
                        .resizable()
                        .scaledToFill()
                } else {
                    Image(systemName: "shippingbox")
                        .font(.title3)
                        .foregroundStyle(Palette.accent)
                }
            }
            .frame(width: 40, height: 40)
            .background(Palette.surfaceRaised, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Palette.hairline, lineWidth: 0.7)
            }
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(item.displayName)
                    .font(.system(size: 15.5, weight: .semibold, design: .serif))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)

                Text("\(item.versionName.isEmpty ? "no version" : item.versionName) · \(size)")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)

                Text(item.sourceClasses.count == 1 ? "1 source" : "\(item.sourceClasses.count) sources")
                    .font(.caption2)
                    .foregroundStyle(Palette.subtle)
            }

            Spacer(minLength: 8)

            if !item.hasDex {
                Text("No code")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Palette.warning)
            }
        }
        .padding(.vertical, 4)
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
        HStack(spacing: 13) {
            ExtensionIcon(url: iconURL, size: 40)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.system(size: 15.5, weight: .semibold, design: .serif))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)

                Text("\(item.versionName.isEmpty ? "no version" : item.versionName) · \(item.kind == .anime ? "Anime" : "Manga")")
                    .font(.caption)
                    .foregroundStyle(Palette.muted)

                Text(item.sourceClassNames.count == 1 ? "1 source" : "\(item.sourceClassNames.count) sources")
                    .font(.caption2)
                    .foregroundStyle(Palette.subtle)
            }

            Spacer(minLength: 8)

            if isUpdating {
                ProgressView()
                    .controlSize(.small)
                    .tint(Palette.accent)
            } else if let update {
                Button("Update") {
                    onUpdate()
                }
                .buttonStyle(PillButtonStyle(filled: true))
                // The button stays small; the whole 44-point height takes the tap.
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityLabel("Update \(item.name) to \(update.entry.version)")
            }
        }
        .padding(.vertical, 4)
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
                            .foregroundStyle(Palette.muted)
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
                        .foregroundStyle(Palette.positive)
                    NavigationLink {
                        RuntimeView(item: item)
                    } label: {
                        Label("What the runtime sees", systemImage: "gearshape.2")
                    }
                    Text(ExtensionRuntime.shared.isBundled
                         ? "This extension’s own code runs on the Java runtime embedded in the app, with the Android libraries it expects. Its sources appear in Browse."
                         : "This build has no embedded Java runtime, so the extension’s own code runs in the app’s interpreter, with stand-ins for the OkHttp, jsoup and kotlinx.serialization calls it makes.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }
            }
            .paperListBackground()
            .tint(Palette.accent)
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
