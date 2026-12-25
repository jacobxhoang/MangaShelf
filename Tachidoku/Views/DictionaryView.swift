//
//  DictionaryView.swift
//  Tachidoku
//
//  Imported Yomitan dictionaries, word lookups, and the OCR lookup sheet of the reader.
//

import SwiftUI
import UniformTypeIdentifiers
import UIKit

struct DictionaryView: View {
    @Environment(AppStore.self) private var store
    @State private var query = ""
    @State private var results: [DictionaryStore.Entry] = []
    @State private var isImporting = false
    @State private var errorMessage: String?

    var body: some View {
        @Bindable var store = store
        Form {
            Section {
                Text("Import Yomitan-compatible term dictionaries (.zip) to look up words with the field below or from a page in the reader.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section {
                Button {
                    isImporting = true
                } label: {
                    Label("Import dictionary", systemImage: "square.and.arrow.down")
                }

                ForEach(store.dictionary.dictionaries) { info in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(info.name)
                        Text("\(info.termCount) terms")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) {
                            store.dictionary.remove(info)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button(role: .destructive) {
                            store.dictionary.remove(info)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            } header: {
                Text("Dictionaries")
            } footer: {
                if store.dictionary.dictionaries.isEmpty {
                    Text("No dictionaries yet.")
                }
            }

            Section("Look up") {
                TextField("Word or sentence", text: $query)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                lookupResults
            }

            if store.settings.aidoku.dictionaryEnabled {
                Section("Settings") {
                    Picker("Lookup Gesture", selection: $store.settings.aidoku.lookupGesture) {
                        ForEach(DictionaryLookupGesture.allCases) { gesture in
                            Text(gesture.title).tag(gesture)
                        }
                    }
                    Picker("Update Interval", selection: $store.settings.aidoku.dictionaryUpdateInterval) {
                        ForEach(DictionaryUpdateInterval.allCases) { interval in
                            Text(interval.title).tag(interval)
                        }
                    }
                }
            }
        }
        .navigationTitle("Dictionary")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: store.settings) { store.save() }
        .task(id: query) {
            await search()
        }
        .fileImporter(
            isPresented: $isImporting,
            allowedContentTypes: [.zip],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let name = url.deletingPathExtension().lastPathComponent
                Task {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let data = try await Task.detached(priority: .userInitiated) {
                            try Data(contentsOf: url)
                        }.value
                        _ = try await store.dictionary.importDictionary(data: data, name: name)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            case .failure(let error):
                errorMessage = error.localizedDescription
            }
        }
        .alert(
            "Could not import the dictionary",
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
    private var lookupResults: some View {
        if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if results.isEmpty {
                Text(store.dictionary.dictionaries.isEmpty ? "Import a dictionary first." : "No entries found.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(results, id: \.self) { entry in
                    DictionaryEntryRow(entry: entry)
                        .contextMenu {
                            Button("Save to Vocabulary", systemImage: "bookmark") {
                                store.dictionary.addToVocabulary(entry)
                            }
                        }
                }
            }
        }
    }

    private func search() async {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else {
            results = []
            return
        }
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled else { return }
        let dictionary = store.dictionary
        let found = await Task.detached(priority: .userInitiated) {
            dictionary.lookup(text)
        }.value
        guard !Task.isCancelled else { return }
        results = found
    }
}

/// One dictionary entry: the word, how it is read, and what it means.
struct DictionaryEntryRow: View {
    let entry: DictionaryStore.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(entry.term)
                    .font(.headline)
                if !entry.reading.isEmpty, entry.reading != entry.term {
                    Text(entry.reading)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Text(entry.gloss)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }
}

/// Reads the text on a reader page with the system recognizer and looks it up in the imported
/// dictionaries. The recognized lines can be copied or tapped to search for them.
struct PageLookupSheet: View {
    @Environment(\.dismiss) private var dismiss

    let page: PageRef
    let manga: Manga
    let chapter: Chapter
    let dictionary: DictionaryStore

    @State private var query = ""
    @State private var lines: [String] = []
    @State private var results: [DictionaryStore.Entry] = []
    @State private var isScanning = true

    var body: some View {
        NavigationStack {
            List {
                if isScanning {
                    Section {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Reading the page…")
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if lines.isEmpty {
                    Section {
                        Text("No text was found on this page.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Button {
                                query = line
                            } label: {
                                Text(line)
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        Button("Copy text", systemImage: "doc.on.doc") {
                            UIPasteboard.general.string = lines.joined(separator: "\n")
                        }
                    } header: {
                        Text("Page text")
                    } footer: {
                        Text("Tap a line to look it up.")
                    }
                }

                Section("Look up") {
                    TextField("Word or sentence", text: $query)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                    if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if results.isEmpty {
                            Text(dictionary.dictionaries.isEmpty ? "Import a dictionary in More > Dictionary." : "No entries found.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(results, id: \.self) { entry in
                                DictionaryEntryRow(entry: entry)
                                    .contextMenu {
                                        Button("Save to Vocabulary", systemImage: "bookmark") {
                                            dictionary.addToVocabulary(entry)
                                        }
                                    }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Look up")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                let image = await ImageStore.shared.pageImage(for: page, manga: manga, chapter: chapter)
                let recognized = await PageTextRecognizer.recognize(in: image)
                lines = recognized
                isScanning = false
                if query.isEmpty, let first = recognized.first {
                    query = first
                }
            }
            .task(id: query) {
                let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else {
                    results = []
                    return
                }
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                let found = await Task.detached(priority: .userInitiated) {
                    dictionary.lookup(text)
                }.value
                guard !Task.isCancelled else { return }
                results = found
            }
        }
        .presentationDetents([.large])
    }
}
