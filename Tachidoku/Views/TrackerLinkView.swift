//
//  TrackerLinkView.swift
//  Yomu
//
//  Signing in to MyAnimeList or AniList, linking a title, and seeing what the service holds.
//

import SwiftUI

struct TrackerLinkView: View {
    let manga: Manga
    let service: TrackerService

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var query: String
    @State private var results: [TrackerSearchResult] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var isWorking = false
    @State private var errorMessage: String?
    @State private var searchTask: Task<Void, Never>?

    private var media: TrackerMedia { store.trackerMedia(for: manga) }

    init(manga: Manga, service: TrackerService) {
        self.manga = manga
        self.service = service
        _query = State(initialValue: manga.title)
    }

    var body: some View {
        NavigationStack {
            Group {
                if !store.trackers.isSignedIn(service) {
                    signInView
                } else if let link = store.trackerLink(for: manga, service: service) {
                    linkedView(link)
                } else {
                    searchView
                }
            }
            .background(ScreenBackground())
            .navigationTitle(service.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert(
                service.title,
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
        .onDisappear { searchTask?.cancel() }
    }

    // MARK: - Sign in

    private var signInView: some View {
        ScrollView {
            EmptyStateView(
                icon: service.symbol,
                title: "Link \(service.title)",
                message: "Sign in to \(service.title) to find this title there and keep its progress in step as you \(media == .anime ? "watch" : "read").",
                actionTitle: "Sign in with \(service.title)",
                action: isWorking ? nil : { Task { await signIn() } }
            )
            .padding(.top, 60)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .opacity(isWorking ? 0.65 : 1)
    }

    // MARK: - Search and link

    private var searchView: some View {
        List {
            if isSearching && results.isEmpty {
                HStack(spacing: Space.snug) {
                    ProgressView()
                        .tint(Palette.accent)
                    Text("Searching \(service.title)…")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
                }
                .paperRow()
            } else if results.isEmpty && hasSearched {
                Section {
                    EmptyStateView(
                        icon: "magnifyingglass",
                        title: "No titles found",
                        message: "Try another spelling of the title."
                    )
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
            }

            ForEach(results) { result in
                Button {
                    Task { await link(result) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.title)
                            .font(.system(size: 15, weight: .semibold, design: .serif))
                            .foregroundStyle(Palette.ink)
                            .multilineTextAlignment(.leading)
                        if let subtitle = result.subtitle {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(Palette.muted)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .disabled(isWorking)
                .paperRow()
            }

            Section {
                Button(role: .destructive) {
                    store.signOutTracker(service)
                } label: {
                    Label("Sign out of \(service.title)", systemImage: "rectangle.portrait.and.arrow.right")
                }
                .paperRow()
            }
        }
        .listStyle(.insetGrouped)
        .paperListBackground()
        .searchable(
            text: $query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Search \(service.title)"
        )
        .onSubmit(of: .search) {
            searchTask?.cancel()
            Task { await search() }
        }
        .onChange(of: query) { _, text in scheduleSearch(text) }
        .task { await search() }
        .overlay {
            if isWorking {
                ProgressView()
                    .tint(Palette.accent)
                    .padding(20)
                    .background(Palette.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Palette.hairline, lineWidth: 0.8)
                    }
            }
        }
    }

    // MARK: - Linked entry

    private func linkedView(_ link: TrackerLink) -> some View {
        Form {
            Section {
                LabeledContent("Title", value: link.entryTitle)
                LabeledContent("Progress", value: link.progressText)
                if let score = link.scoreText {
                    LabeledContent("Score", value: score)
                }
                if let status = link.statusText {
                    LabeledContent("Status", value: status)
                }
            } header: {
                Text("Linked entry")
            } footer: {
                Text(media == .anime
                     ? "Progress is sent to \(service.title) as episodes are watched or marked watched."
                     : "Progress is sent to \(service.title) as chapters are read or marked read.")
            }

            Section {
                Button {
                    Task { await refresh() }
                } label: {
                    Label("Refresh from \(service.title)", systemImage: "arrow.clockwise")
                }
                .disabled(isWorking)

                Button(role: .destructive) {
                    store.unlinkTracker(for: manga, service: service)
                } label: {
                    Label("Unlink this title", systemImage: "xmark.circle")
                }
                .disabled(isWorking)
            }

            Section {
                Button(role: .destructive) {
                    store.signOutTracker(service)
                } label: {
                    Label("Sign out of \(service.title)", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        }
        .paperListBackground()
        .tint(Palette.accent)
    }

    // MARK: - Actions

    private func scheduleSearch(_ text: String) {
        searchTask?.cancel()
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            results = []
            hasSearched = false
            isSearching = false
            return
        }
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await search()
        }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            results = []
            hasSearched = false
            isSearching = false
            return
        }
        isSearching = true
        defer {
            if text == query.trimmingCharacters(in: .whitespacesAndNewlines) {
                isSearching = false
            }
        }

        do {
            let found = try await store.trackers.search(text, on: service, media: media)
            guard !Task.isCancelled,
                  text == query.trimmingCharacters(in: .whitespacesAndNewlines)
            else { return }
            results = found
            hasSearched = true
            errorMessage = nil
        } catch {
            guard !Task.isCancelled,
                  text == query.trimmingCharacters(in: .whitespacesAndNewlines)
            else { return }
            if case TrackerError.cancelled = error { return }
            results = []
            hasSearched = true
            errorMessage = error.localizedDescription
        }
    }

    private func signIn() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await store.trackers.signIn(to: service)
            errorMessage = nil
        } catch TrackerError.cancelled {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func link(_ result: TrackerSearchResult) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await store.linkTracker(manga: manga, service: service, result: result)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func refresh() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await store.refreshTrackerLink(for: manga, service: service)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
