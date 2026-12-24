//
//  SourcePreferencesView.swift
//  Tachidoku
//
//  A source's own settings — the preference screen an extension builds (servers, languages,
//  logins, quality) — edited here and saved back through the host.
//

import SwiftUI

struct SourcePreferencesView: View {
    let sourceID: String

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var preferences: [SourcePreference] = []
    @State private var isLoading = true
    @State private var loadError: String?
    @State private var saveError: String?
    @State private var savings = 0
    @State private var textDrafts: [String: String] = [:]
    @FocusState private var focusedKey: String?

    private var source: (any MangaSource)? { store.source(id: sourceID) }

    var body: some View {
        NavigationStack {
            Group {
                if isLoading && preferences.isEmpty {
                    VStack(spacing: 14) {
                        ProgressView()
                            .tint(Palette.accent)
                        Text("Loading settings…")
                            .font(.footnote)
                            .foregroundStyle(Palette.muted)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let loadError, preferences.isEmpty {
                    ScrollView {
                        EmptyStateView(
                            icon: "exclamationmark.triangle",
                            title: "Settings could not be loaded",
                            message: loadError,
                            actionTitle: "Try again",
                            action: { Task { await load() } }
                        )
                        .padding(.top, 60)
                    }
                } else if preferences.isEmpty {
                    ScrollView {
                        EmptyStateView(
                            icon: "slider.horizontal.3",
                            title: "No settings",
                            message: "This source has no settings."
                        )
                        .padding(.top, 60)
                    }
                } else {
                    form
                }
            }
            .background(ScreenBackground())
            .navigationTitle("Source settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        saveFocusedText()
                        dismiss()
                    }
                }
            }
            .alert(
                "Could not save the setting",
                isPresented: Binding(
                    get: { saveError != nil },
                    set: { newValue in if !newValue { saveError = nil } }
                )
            ) {
                Button("OK", role: .cancel) { saveError = nil }
            } message: {
                Text(saveError ?? "")
            }
        }
        .task { await load() }
        .onChange(of: focusedKey) { old, _ in
            if let old { saveFocusedText(for: old) }
        }
    }

    private var form: some View {
        Form {
            ForEach(preferences) { preference in
                Section {
                    row(for: preference)
                        .disabled(!preference.isEnabled)
                } header: {
                    Text(preference.title)
                } footer: {
                    if let summary = preference.summary, !summary.isEmpty {
                        Text(summary)
                    }
                }
            }
        }
        .paperListBackground()
        .tint(Palette.accent)
    }

    @ViewBuilder
    private func row(for preference: SourcePreference) -> some View {
        switch preference.type {
        case "list":
            Picker(
                preference.title,
                selection: Binding(
                    get: { preference.selectedValue },
                    set: { value in save(preference, value: value) }
                )
            ) {
                ForEach(Array(preference.options.enumerated()), id: \.offset) { _, option in
                    Text(option.label).tag(option.value)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)

        case "multiSelect":
            ForEach(Array(preference.options.enumerated()), id: \.offset) { _, option in
                Button {
                    var selected = Set(preference.values)
                    if selected.contains(option.value) {
                        selected.remove(option.value)
                    } else {
                        selected.insert(option.value)
                    }
                    if let data = try? JSONEncoder().encode(selected.sorted()),
                       let text = String(data: data, encoding: .utf8) {
                        save(preference, value: text)
                    }
                } label: {
                    HStack {
                        Text(option.label)
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: Space.tight)
                        if preference.values.contains(option.value) {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(minHeight: 36)
            }

        case "switch", "checkbox":
            Toggle(
                preference.title,
                isOn: Binding(
                    get: { preference.checked ?? false },
                    set: { value in save(preference, value: value ? "true" : "false") }
                )
            )

        default:
            TextField(
                preference.title,
                text: Binding(
                    get: { textDrafts[preference.key] ?? preference.value ?? "" },
                    set: { textDrafts[preference.key] = $0 }
                )
            )
            .focused($focusedKey, equals: preference.key)
            .submitLabel(.done)
            .onSubmit {
                saveFocusedText(for: preference.key)
                focusedKey = nil
            }
        }
    }

    private func saveFocusedText() {
        if let focusedKey { saveFocusedText(for: focusedKey) }
    }

    private func saveFocusedText(for key: String) {
        guard let preference = preferences.first(where: { $0.key == key }),
              preference.type != "list",
              preference.type != "multiSelect",
              preference.type != "switch",
              preference.type != "checkbox"
        else { return }
        let draft = textDrafts[key] ?? preference.value ?? ""
        guard draft != (preference.value ?? "") else { return }
        save(preference, value: draft)
    }

    private func load() async {
        guard let source else {
            loadError = "The extension that provided this source is not installed anymore."
            isLoading = false
            return
        }
        isLoading = true
        loadError = nil
        do {
            let loaded = try await source.preferences()
            preferences = loaded
            syncTextDrafts(loaded)
        } catch {
            loadError = error.localizedDescription
        }
        isLoading = false
    }

    private func syncTextDrafts(_ list: [SourcePreference]) {
        var drafts: [String: String] = [:]
        for preference in list where preference.type != "list"
            && preference.type != "multiSelect"
            && preference.type != "switch"
            && preference.type != "checkbox" {
            drafts[preference.key] = preference.value ?? ""
        }
        textDrafts = drafts
    }

    private func save(_ preference: SourcePreference, value: String) {
        guard let source else { return }
        savings += 1
        Task {
            defer { savings -= 1 }
            do {
                let updated = try await source.setPreference(preference.key, value: value)
                preferences = updated
                syncTextDrafts(updated)
                saveError = nil
                // A setting can change a source's address or what it provides: read them again.
                await store.refreshHost()
            } catch {
                saveError = error.localizedDescription
            }
        }
    }
}
