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

    var body: some View {
        @Bindable var store = store

        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Panel(padding: 16) {
                    HStack(alignment: .top, spacing: 12) {
                        IconBadge(systemName: "archivebox", size: 36)
                        Text("A backup holds your library, reading progress and read marks, and settings.")
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Button {
                    export()
                } label: {
                    Label("Export backup", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryButtonStyle())

                Panel(padding: 0) {
                    Button {
                        isImporting = true
                    } label: {
                        SettingsRow(
                            icon: "square.and.arrow.down",
                            title: "Restore from a backup",
                            subtitle: caption
                        ) {
                            RowChevron()
                        }
                        .padding(.horizontal, 14)
                    }
                    .buttonStyle(PressedButtonStyle())
                    .foregroundStyle(Palette.ink)
                }

                if let note {
                    Panel(padding: 14) {
                        HStack(spacing: 10) {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Palette.positive)
                            Text(note)
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(Palette.ink)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    SectionTitle("Automatic backups")

                    Panel(padding: 0) {
                        VStack(spacing: 0) {
                            HStack(spacing: 12) {
                                IconBadge(systemName: "calendar", size: 34)
                                Text("Schedule")
                                    .font(.system(size: 15.5, weight: .semibold, design: .serif))
                                    .foregroundStyle(Palette.ink)
                                Spacer(minLength: 8)
                                Menu {
                                    Picker("Schedule", selection: $store.settings.backupSchedule) {
                                        ForEach(BackupSchedule.allCases) { schedule in
                                            Text(schedule.title).tag(schedule)
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Text(store.settings.backupSchedule.title)
                                            .font(.caption.weight(.semibold))
                                        Image(systemName: "chevron.up.chevron.down")
                                            .font(.caption2.weight(.bold))
                                    }
                                    .foregroundStyle(Palette.accent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Palette.accent.opacity(0.12), in: Capsule())
                                }
                                .accessibilityLabel("Schedule")
                                .accessibilityValue(store.settings.backupSchedule.title)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .onChange(of: store.settings.backupSchedule) {
                                Task { await store.runScheduledBackupIfNeeded() }
                            }

                            if store.automaticBackups.isEmpty {
                                RowDivider(inset: 58)
                                Text("No automatic backups yet.")
                                    .font(.footnote)
                                    .foregroundStyle(Palette.muted)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 14)
                            } else {
                                ForEach(store.automaticBackups) { backup in
                                    RowDivider(inset: 58)
                                    automaticBackupRow(backup)
                                }
                            }
                        }
                    }

                    Text("Saved when Tachidoku opens or comes back to the front. The last 5 are kept.")
                        .font(.caption2)
                        .foregroundStyle(Palette.subtle)
                        .padding(.horizontal, 6)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, Space.edge)
            .padding(.top, Space.tight)
            .padding(.bottom, Space.section)
        }
        .background(ScreenBackground())
        .task {
            await store.refreshAutomaticBackups()
        }
        .navigationTitle("Backup")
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
                errorMessage = error.localizedDescription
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
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }

                if let data = try? Data(contentsOf: url) {
                    pendingRestore = data
                } else {
                    errorMessage = "That file could not be read."
                }
            case .failure(let error):
                errorMessage = error.localizedDescription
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
            HStack(spacing: 12) {
                IconBadge(systemName: "clock.arrow.circlepath", size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(backup.date.formatted(date: .abbreviated, time: .shortened))
                        .font(.system(size: 14.5, weight: .semibold, design: .serif))
                        .foregroundStyle(Palette.ink)
                    Text(ByteCountFormatter.string(fromByteCount: backup.size, countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(Palette.muted)
                }
                Spacer()
                RowChevron()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .foregroundStyle(Palette.ink)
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
        "Tachidoku " + Self.filenameDate.string(from: Date())
    }

    private func export() {
        do {
            document = BackupDocument(data: try store.backupData())
            isExporting = true
        } catch {
            errorMessage = "The backup could not be written: \(error.localizedDescription)"
        }
    }

    private func restore() {
        guard let data = pendingRestore else { return }
        pendingRestore = nil

        do {
            try store.restore(from: data)
            note = "Backup restored."
            errorMessage = nil
        } catch {
            note = nil
            errorMessage = error.localizedDescription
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
