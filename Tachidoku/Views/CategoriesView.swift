//
//  CategoriesView.swift
//  Yomu
//
//  The library's shelves: tabs across the top of the library, a screen to make
//  and rename them, and a picker on a title page to file that title.
//

import SwiftUI

/// The shelf picker above the library grid, opened from the current shelf's name the way
/// Aidoku puts its category menu at the top of the library.
struct CategoryBar: View {
    @Binding var selection: String?
    var onManage: () -> Void

    @Environment(AppStore.self) private var store

    private var currentTitle: String {
        guard let selection,
              let category = store.categories.first(where: { $0.id == selection })
        else { return "All" }
        return category.name
    }

    var body: some View {
        Menu {
            Button {
                selection = nil
            } label: {
                if selection == nil {
                    Label("All", systemImage: "checkmark")
                } else {
                    Text("All")
                }
            }

            if !store.categories.isEmpty {
                Section("Categories") {
                    ForEach(store.categories) { category in
                        Button {
                            selection = category.id
                        } label: {
                            if selection == category.id {
                                Label(category.name, systemImage: "checkmark")
                            } else {
                                Text(category.name)
                            }
                        }
                    }
                }
            }

            Divider()

            Button("Manage Categories", systemImage: "slider.horizontal.3") {
                onManage()
            }
        } label: {
            HStack(spacing: 5) {
                Text(currentTitle)
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .medium))
            }
            .font(.body.weight(.medium))
            .foregroundStyle(.primary)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("Category")
        .accessibilityValue(currentTitle)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.edge)
    }
}

// MARK: - Managing the shelves

struct CategoriesView: View {
    @Environment(AppStore.self) private var store

    @State private var newName = ""
    @State private var renaming: LibraryCategory?
    @State private var renameText = ""

    var body: some View {
        let counts = categoryCounts

        Form {
            Section {
                HStack {
                    TextField("New category", text: $newName)
                        .textInputAutocapitalization(.words)
                        .onSubmit { add() }

                    Button("Add") { add() }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            } footer: {
                Text("A title can sit in more than one category. Every title in the library is always in All.")
            }

            Section {
                if store.categories.isEmpty {
                    Text("No categories yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.categories) { category in
                        Button {
                            renameText = category.name
                            renaming = category
                        } label: {
                            HStack(spacing: Space.snug) {
                                Text(category.name)
                                    .foregroundStyle(.primary)
                                Spacer()
                                Text("\(counts[category.id] ?? 0)")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                Image(systemName: "pencil")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel(
                            "Rename \(category.name), \(counts[category.id] ?? 0) titles"
                        )
                        .swipeActions(edge: .trailing) {
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                store.removeCategory(category)
                            }
                        }
                    }
                }
            } header: {
                Text("Categories")
            } footer: {
                Text("Tap a category to rename it. Deleting one leaves its titles in the library.")
            }
        }
        .navigationTitle("Categories")
        .navigationBarTitleDisplayMode(.inline)
        .alert(
            "Rename category",
            isPresented: Binding(
                get: { renaming != nil },
                set: { newValue in if !newValue { renaming = nil } }
            )
        ) {
            TextField("Name", text: $renameText)
            Button("Save") {
                if let category = renaming {
                    store.renameCategory(category, to: renameText)
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    private func add() {
        guard store.addCategory(named: newName) != nil else { return }
        newName = ""
    }

    private var categoryCounts: [String: Int] {
        var counts: [String: Int] = [:]
        for entry in store.library {
            for id in entry.categoryIDs {
                counts[id, default: 0] += 1
            }
        }
        return counts
    }
}

// MARK: - Filing one title

/// The categories a title is filed under, as a sheet from its page.
struct CategoryPickerView: View {
    let mangas: [Manga]

    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var newName = ""
    @State private var selection: Set<String> = []
    /// What the picked titles had in common when the sheet opened: only these can be unticked,
    /// so a title is never taken out of a category the others do not share.
    @State private var initial: Set<String> = []

    init(manga: Manga) {
        self.init(mangas: [manga])
    }

    init(mangas: [Manga]) {
        self.mangas = mangas
    }

    /// What every title is filed under already, and what they all are once a category is added.
    private var shared: Set<String> {
        guard let first = mangas.first else { return [] }
        let ids = Set(store.categoryIDs(for: first))
        return mangas.dropFirst().reduce(ids) { $0.intersection(store.categoryIDs(for: $1)) }
    }

    private var title: String {
        mangas.count == 1 ? (mangas.first?.title ?? "Categories") : "\(mangas.count) titles"
    }

    var body: some View {
        NavigationStack {
            Form {
                if mangas.count > 1 {
                    Section {
                        Text("Titles already in a category stay in it. The ones picked here are added.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if store.categories.isEmpty {
                    Text("No categories yet. Make one below.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.categories) { category in
                        Button {
                            toggle(category)
                        } label: {
                            HStack {
                                Text(category.name)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if selection.contains(category.id) {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(.tint)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        .accessibilityLabel(category.name)
                        .accessibilityValue(selection.contains(category.id) ? "Selected" : "")
                        .accessibilityAddTraits(selection.contains(category.id) ? [.isSelected] : [])
                    }
                }

                Section {
                    HStack {
                        TextField("New category", text: $newName)
                            .textInputAutocapitalization(.words)
                            .onSubmit { add() }

                        Button("Add") { add() }
                            .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } footer: {
                    Text("A title goes in a category as soon as it is added.")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task {
                initial = shared
                selection = shared
            }
        }
    }

    private func toggle(_ category: LibraryCategory) {
        if selection.contains(category.id) {
            selection.remove(category.id)
        } else {
            selection.insert(category.id)
        }
        apply()
    }

    private func add() {
        guard let category = store.addCategory(named: newName) else { return }
        newName = ""
        selection.insert(category.id)
        apply()
    }

    /// Files every picked title under the categories chosen here: what was ticked is added,
    /// what was unticked is taken away, and what the sheet never showed stays.
    private func apply() {
        for manga in mangas {
            var ids = Set(store.categoryIDs(for: manga)).subtracting(initial)
            ids.formUnion(selection)
            ids.formIntersection(store.categories.map(\.id))
            store.setCategories(Array(ids), for: manga)
        }
    }
}
