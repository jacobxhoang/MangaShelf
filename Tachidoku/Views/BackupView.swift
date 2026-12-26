//
//  BackupView.swift
//  Yomu
//
//  The library and everything around it as one file, and back again.
//

import SwiftUI
import UniformTypeIdentifiers

struct BackupView: View {
    @Environment(AppStore.self) private var store

    @State private var document = BackupDocument(data: Data())
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var pendingRestore: Data?
    @State private var errorMessage: String?
    @State private var note: String?
    @State private var showsNamePrompt = false
    @State private var backupName = ""

    var body: some View {
        @Bindable var store = store

        Form {
            Section {
                Button {
                    showsNamePrompt = true
                } label: {
                    Label("Export backup", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            }

            Section {
                Button {
                    isImporting = true
                } label: {
                    LabeledContent {
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    } label: {
                        Label("Restore from a backup", systemImage: "square.and.arrow.down")
                    }
                }
                .foregroundStyle(.primary)
            } footer: {
                Text(caption)
            }

            if let note {
                Section {
                    Text(note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            Section {
                Picker("Schedule", selection: $store.settings.backupSchedule) {
                    ForEach(BackupSchedule.allCases) { schedule in
                        Text(schedule.title).tag(schedule)
                    }
                }
                .onChange(of: store.settings.backupSchedule) {
                    Task { await store.runScheduledBackupIfNeeded() }
                }

                ForEach(store.automaticBackups) { backup in
                    automaticBackupRow(backup)
                }
            } header: {
                Text("Automatic backups")
            }

            Section {
                Toggle("Library Entries", isOn: $store.settings.aidoku.autoBackupLibraryEntries)
                Toggle("Chapters and Progress", isOn: $store.settings.aidoku.autoBackupChapters)
                Toggle("Tracking", isOn: $store.settings.aidoku.autoBackupTracking)
                Toggle("History", isOn: $store.settings.aidoku.autoBackupHistory)
                Toggle("Categories", isOn: $store.settings.aidoku.autoBackupCategories)
                Toggle("Reading Sessions", isOn: $store.settings.aidoku.autoBackupReadingSessions)
                Toggle("Settings", isOn: $store.settings.aidoku.autoBackupSettings)
            } header: {
                Text("Automatic backups include")
            } footer: {
                Text("Choose what each automatic backup keeps. Manual exports always include everything.")
            }
        }
        .task {
            await store.refreshAutomaticBackups()
        }
        .onChange(of: store.settings) { store.save() }
        .navigationTitle("Backups")
        .navigationBarTitleDisplayMode(.inline)
        .fileExporter(
            isPresented: $isExporting,
            document: document,
            contentType: .json,
            defaultFilename: filename
        ) { result in
            switch result {
            case .success:
                store.markBackedUp()
                note = "Backup saved."
                errorMessage = nil
            case .failure(let error):
                note = nil
                errorMessage = UserFacingError.message(for: error, fallback: "Couldn't complete the backup. Try again.")
            }
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                // Read off the main thread: a large backup should not freeze the screen that
                // picked it while the file is read.
                Task {
                    let data = await Task.detached(priority: .userInitiated) { () -> Data? in
                        let scoped = url.startAccessingSecurityScopedResource()
                        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                        return try? Data(contentsOf: url)
                    }.value
                    if let data {
                        pendingRestore = data
                    } else {
                        errorMessage = "That file could not be read."
                    }
                }
            case .failure(let error):
                errorMessage = UserFacingError.message(for: error, fallback: "Couldn't complete the backup. Try again.")
            }
        }
        .confirmationDialog(
            "Replace what is here with the backup?",
            isPresented: Binding(
                get: { pendingRestore != nil },
                set: { newValue in if !newValue { pendingRestore = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Restore backup", role: .destructive) {
                restore()
            }
            Button("Cancel", role: .cancel) { pendingRestore = nil }
        } message: {
            Text("The library, reading progress and settings in the file replace the ones here. Downloads and extensions stay.")
        }
        .alert("Name this backup", isPresented: $showsNamePrompt) {
            TextField("Backup name", text: $backupName)
            Button("Export") { export() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Leave it empty to use the date.")
        }
        .alert(
            "Backup",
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

    @ViewBuilder
    private func automaticBackupRow(_ backup: AppStore.AutomaticBackup) -> some View {
        Button {
            loadRestoreData(from: backup.url)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(backup.date.formatted(date: .abbreviated, time: .shortened))
                    Text(ByteCountFormatter.string(fromByteCount: backup.size, countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityHint("Restores this backup after you confirm")
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                store.removeAutomaticBackup(backup)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .contextMenu {
            Button(role: .destructive) {
                store.removeAutomaticBackup(backup)
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private func loadRestoreData(from url: URL) {
        Task {
            let data = await Task.detached(priority: .userInitiated) {
                try? Data(contentsOf: url)
            }.value
            if let data {
                pendingRestore = data
            } else {
                errorMessage = "That backup could not be read."
            }
        }
    }

    private var caption: String {
        guard let last = store.lastBackup else {
            return "No backup has been made yet."
        }
        return "Last backup \(last.formatted(date: .abbreviated, time: .shortened))."
    }

    private static let filenameDate: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private var filename: String {
        let trimmed = backupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return "Tachidoku " + Self.filenameDate.string(from: Date())
        }
        let safe = trimmed
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        return safe
    }

    private func export() {
        Task {
            do {
                document = BackupDocument(data: try await store.exportBackupData())
                isExporting = true
            } catch {
                errorMessage = "The backup could not be written: "
                    + UserFacingError.message(for: error, fallback: "check that this device has free space and try again.")
            }
        }
    }

    private func restore() {
        guard let data = pendingRestore else { return }
        pendingRestore = nil

        Task {
            do {
                try await store.restoreFromBackupData(data)
                note = "Backup restored."
                errorMessage = nil
            } catch {
                note = nil
                errorMessage = UserFacingError.message(for: error, fallback: "Couldn't complete the backup. Try again.")
            }
        }
    }
}

/// The backup file as the exporter sees it: plain JSON.
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
