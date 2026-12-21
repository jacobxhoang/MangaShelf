//
//  ExtensionsView.swift
//  MangaShelf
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

    var body: some View {
        List {
            Section {
                ForEach(store.extensionRepositories.repositories) { repository in
                    if repository.isBuiltIn {
                        repositoryRow(repository)
                    } else {
                        repositoryRow(repository)
                            .contextMenu {
                                Button("Remove repository", systemImage: "trash", role: .destructive) {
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
                Text("The Keiyoushi repository is built in, so its catalogue is there on first launch. Add another Mihon extension repository by the address of its index.")
            }

            if ExtensionRuntime.shared.isBundled {
                Section {
                    if store.hostInstalled.isEmpty {
                        Text(store.hostError ?? "Nothing installed yet. Get an extension from a repository above.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(store.hostInstalled) { item in
                            HostExtensionRow(item: item)
                                .contextMenu {
                                    Button("Remove", systemImage: "trash", role: .destructive) {
                                        Task { await store.removeHostExtension(item) }
                                    }
                                }
                        }
                    }
                } header: {
                    Text("Nobu extensions")
                } footer: {
                    Text("Each extension’s own Kotlin code runs on the Java runtime embedded in the app, with the Android libraries it expects — the way Mihon runs it on Android. Getting an extension from a repository downloads it, checks its signature and converts it for the runtime.")
                }
            }

            Section {
                ForEach(store.extensionStore.extensions) { item in
                    Button {
                        selected = item
                    } label: {
                        ExtensionRow(
                            item: item,
                            icon: store.extensionStore.iconData(for: item),
                            size: store.extensionStore.sizeDescription(for: item)
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button("Remove", systemImage: "trash", role: .destructive) {
                            store.extensionStore.remove(item)
                        }
                    }
                }
            } header: {
                Text("Imported packages")
            } footer: {
                Text("The app reads a package’s manifest, icon and declared sources. The Android runtime on this device decodes its bytecode and runs the instructions; the libraries an extension calls are not stood in for yet.")
            }

            if !ExtensionRuntime.shared.isBundled {
                Section {
                    LabeledContent("Runtime", value: "On device")
                    Text("The interpreter runs an extension’s own code: it builds requests with OkHttp’s classes, makes them with URLSession, and reads the HTML with jsoup’s selectors. A source’s popular list is fetched this way today; chapters still stop where the code awaits a coroutine scope, so Suwayomi remains the way to read them.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("What is missing")
                }
            }
        }
        .task {
            await store.refreshHost()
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
            Text("Paste the address of a repository’s index.min.json.")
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

    private func handleImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            var failures: [String] = []

            for url in urls {
                do {
                    _ = try store.extensionStore.install(fileURL: url)
                } catch {
                    failures.append("\(url.lastPathComponent): \(error.localizedDescription)")
                }
            }

            if !failures.isEmpty {
                errorMessage = failures.joined(separator: "\n")
            }

        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }
}

private struct ExtensionRow: View {
    let item: InstalledExtension
    let icon: Data?
    let size: String

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let icon, let image = UIImage(data: icon) {
                    Image(uiImage: image)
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

            Text("Runs on device")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.green)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

/// An extension the Nobu host installed: its own code runs on the embedded JVM.
private struct HostExtensionRow: View {
    let item: NobuInstalled

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "shippingbox")
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 38, height: 38)
                .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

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

            Text("Runs on device")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.green)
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
                        .foregroundStyle(.green)
                    NavigationLink {
                        RuntimeView(item: item)
                    } label: {
                        Label("What the runtime sees", systemImage: "gearshape.2")
                    }
                    Text("The app’s Android runtime reads this package’s DEX and executes its bytecode. The libraries an extension calls — RxJava, OkHttp, jsoup, Android — have no stand-in yet, so a source cannot fetch a chapter on its own; Suwayomi, under More, runs them today.")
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
