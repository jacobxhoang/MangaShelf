//
//  MigrateView.swift
//  Yomu
//
//  Mihon's migrate: a title found in one source, moved to another. The new
//  source's entry takes the old one's place in the library, with its reading
//  progress and read marks, so a broken extension does not lose a shelf.
//

import SwiftUI

struct MigrateView: View {
    let manga: Manga

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var query: String
    @State private var targetSourceID: String?
    @State private var results: [Manga] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var migrated: Manga?
    @State private var pendingMigration: Manga?

    init(manga: Manga) {
        self.manga = manga
        _query = State(initialValue: manga.title)
    }

    /// Every source of the same kind but the one the title is on now.
    private var targets: [SourceSummary] {
        let kind = store.source(id: manga.sourceID)?.kind ?? .manga
        return store.sourceSummaries.filter { $0.id != manga.sourceID && $0.kind == kind }
    }

    private var selectedSource: (any MangaSource)? {
        guard let targetSourceID else { return nil }
        return store.source(id: targetSourceID)
    }

    var body: some View {
        NavigationStack {
            Form {
                if targets.isEmpty {
                    Section("Migrate") {
                        Text("There is no other source to move this title to yet. Install an extension first.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        Picker("Source", selection: Binding(
                            get: { targetSourceID ?? targets.first?.id ?? "" },
                            set: { targetSourceID = $0 }
                        )) {
                            ForEach(targets) { summary in
                                Text(summary.name).tag(summary.id)
                            }
                        }

                        TextField("Search for a title", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onSubmit { Task { await search() } }

                        Button {
                            Task { await search() }
                        } label: {
                            HStack {
                                Text("Search")
                                Spacer()
                                if isLoading { ProgressView() }
                            }
                        }
                        .disabled(isLoading || selectedSource == nil)
                    } header: {
                        Text("Find \(manga.title) in")
                    } footer: {
                        Text("The title's place in the library and its categories move with it. What was read comes back as marked read by number as soon as the new source's list loads.")
                    }

                    if let errorMessage {
                        Section {
                            Text(errorMessage)
                                .font(.footnote)
                                .foregroundStyle(.primary)
                        }
                    }

                    if !results.isEmpty {
                        Section("Matches") {
                            ForEach(results) { candidate in
                                Button {
                                    pendingMigration = candidate
                                } label: {
                                    HStack(spacing: Space.snug) {
                                        MangaCover(manga: candidate, source: selectedSource)
                                            .frame(width: 36)

                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(candidate.title)
                                                .font(.subheadline.weight(.medium))
                                                .foregroundStyle(.primary)
                                                .lineLimit(2)
                                            if !candidate.author.isEmpty {
                                                Text(candidate.author)
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                        }

                                        Spacer(minLength: 0)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Migrate")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                if targetSourceID == nil { targetSourceID = targets.first?.id }
                await search()
            }
            .onChange(of: targetSourceID) { old, new in
                // Matches from the last source no longer apply: the next search asks the new one.
                guard old != nil, old != new else { return }
                results = []
                errorMessage = nil
            }
            .alert(
                "Migrated",
                isPresented: Binding(
                    get: { migrated != nil },
                    set: { newValue in if !newValue { migrated = nil } }
                )
            ) {
                Button("Done") { dismiss() }
            } message: {
                Text("“\(migrated?.title ?? "")” is now in \(selectedSource?.name ?? "the new source"). Its read chapters come back as soon as its chapter list loads.")
            }
            .confirmationDialog(
                pendingMigration.map { "Move “\($0.title)” here?" } ?? "Move this title?",
                isPresented: Binding(
                    get: { pendingMigration != nil },
                    set: { newValue in if !newValue { pendingMigration = nil } }
                ),
                titleVisibility: .visible,
                presenting: pendingMigration
            ) { candidate in
                Button("Move to \(selectedSource?.name ?? "this source")") {
                    migrate(to: candidate)
                }
                Button("Cancel", role: .cancel) { pendingMigration = nil }
            } message: { _ in
                Text("Its place in the library, categories and read marks move with it. Read chapters come back as marked read when the new source's list loads.")
            }
        }
    }

    private func search() async {
        guard let source = selectedSource else { return }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            errorMessage = nil
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            results = try await source.search(trimmed)
            errorMessage = results.isEmpty ? "No title matched on that source." : nil
        } catch {
            results = []
            errorMessage = UserFacingError.message(
                for: error,
                fallback: "Couldn't search the other sources. Check your connection and try again."
            )
        }
    }

    private func migrate(to candidate: Manga) {
        pendingMigration = nil
        store.migrate(manga, to: candidate)
        migrated = candidate
    }
}
