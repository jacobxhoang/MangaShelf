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
    @State private var pendingLinkAction: LinkAction?

    private enum LinkAction: String, Identifiable {
        case unlink, signOut

        var id: String { rawValue }

        func title(service: TrackerService) -> String {
            switch self {
            case .unlink: return "Unlink this title?"
            case .signOut: return "Sign out of \(service.title)?"
            }
        }

        func message(service: TrackerService) -> String {
            switch self {
            case .unlink:
                return "Progress for this title stops syncing to \(service.title). You can link it again later."
            case .signOut:
                return "You sign out of \(service.title) on this device. Linked titles stop syncing until you sign in again."
            }
        }
    }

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
        .confirmationDialog(
            pendingLinkAction?.title(service: service) ?? "",
            isPresented: Binding(
                get: { pendingLinkAction != nil },
                set: { newValue in if !newValue { pendingLinkAction = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingLinkAction
        ) { action in
            Button(action == .unlink ? "Unlink" : "Sign Out", role: .destructive) {
                perform(action)
            }
            Button("Cancel", role: .cancel) { pendingLinkAction = nil }
        } message: { action in
            Text(action.message(service: service))
        }
        .onDisappear { searchTask?.cancel() }
    }

    private func perform(_ action: LinkAction) {
        pendingLinkAction = nil
        switch action {
        case .unlink:
            store.unlinkTracker(for: manga, service: service)
        case .signOut:
            store.signOutTracker(service)
        }
    }

    // MARK: - Sign in

    private var signInView: some View {
        ContentUnavailableView {
            Label("Link \(service.title)", systemImage: service.symbol)
        } description: {
            Text("Sign in to \(service.title) to find this title there and keep its progress in step as you \(media == .anime ? "watch" : "read").")
        } actions: {
            Button {
                Task { await signIn() }
            } label: {
                Text("Sign in with \(service.title)")
            }
            .buttonStyle(.borderedProminent)
            .disabled(isWorking)
        }
    }

    // MARK: - Search and link

    private var searchView: some View {
        List {
            if isSearching && results.isEmpty {
                HStack(spacing: Space.snug) {
                    ProgressView()
                    Text("Searching \(service.title)…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if results.isEmpty && hasSearched {
                ContentUnavailableView {
                    Label("No titles found", systemImage: "magnifyingglass")
                } description: {
                    Text("Try another spelling of the title.")
                }
                .listRowSeparator(.hidden)
            }

            ForEach(results) { result in
                Button {
                    Task { await link(result) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(result.title)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                        if let subtitle = result.subtitle {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(isWorking)
            }

            Section {
                Button(role: .destructive) {
                    pendingLinkAction = .signOut
                } label: {
                    Label("Sign out of \(service.title)", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        }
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
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                    pendingLinkAction = .unlink
                } label: {
                    Label("Unlink this title", systemImage: "xmark.circle")
                }
                .disabled(isWorking)
            }

            Section {
                Button(role: .destructive) {
                    pendingLinkAction = .signOut
                } label: {
                    Label("Sign out of \(service.title)", systemImage: "rectangle.portrait.and.arrow.right")
                }
            }
        }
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
            errorMessage = UserFacingError.message(for: error, fallback: "Couldn't reach the tracker. Check your connection and try again.")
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
            errorMessage = UserFacingError.message(for: error, fallback: "Couldn't reach the tracker. Check your connection and try again.")
        }
    }

    private func link(_ result: TrackerSearchResult) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await store.linkTracker(manga: manga, service: service, result: result)
            errorMessage = nil
        } catch {
            errorMessage = UserFacingError.message(for: error, fallback: "Couldn't reach the tracker. Check your connection and try again.")
        }
    }

    private func refresh() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await store.refreshTrackerLink(for: manga, service: service)
            errorMessage = nil
        } catch {
            errorMessage = UserFacingError.message(for: error, fallback: "Couldn't reach the tracker. Check your connection and try again.")
        }
    }
}
