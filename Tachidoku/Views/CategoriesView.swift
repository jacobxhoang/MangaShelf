//
//  CategoriesView.swift
//  Yomu
//
//  The library's shelves: tabs across the top of the library, a screen to make
//  and rename them, and a picker on a title page to file that title.
//

import SwiftUI

/// The row of shelves above the library grid, with the way to manage them.
struct CategoryBar: View {
    @Binding var selection: String?
    var onManage: () -> Void

    @Environment(AppStore.self) private var store

    var body: some View {
        // Counted once for the whole bar: one pass over the library, not one per category.
        let counts = categoryCounts

        ScrollView(.horizontal) {
            HStack(spacing: Space.tight) {
                chip(title: "All", count: store.library.count, isSelected: selection == nil) {
                    selection = nil
                }

                ForEach(store.categories) { category in
                    chip(
                        title: category.name,
                        count: counts[category.id] ?? 0,
                        isSelected: selection == category.id
                    ) {
                        selection = category.id
                    }
                }

                Button {
                    onManage()
                } label: {
                    Image(systemName: "plus")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Palette.accent)
                        .frame(width: 34, height: 34)
                        .background(Palette.surface, in: Circle())
                        .overlay {
                            Circle().strokeBorder(Palette.hairline, lineWidth: 0.8)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressedButtonStyle())
                .accessibilityLabel("Manage categories")
            }
            .padding(.horizontal, Space.edge)
        }
        .scrollIndicators(.hidden)
        .padding(.top, Space.tight)
    }

    private func chip(title: String, count: Int, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                Text("\(count)")
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? Palette.onAmber.opacity(0.65) : Palette.muted)
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background {
                if isSelected {
                    Capsule().fill(Palette.amber)
                } else {
                    Capsule().fill(Palette.surface)
                }
            }
            .overlay {
                if !isSelected {
                    Capsule().strokeBorder(Palette.hairline, lineWidth: 0.8)
                }
            }
            .foregroundStyle(isSelected ? Palette.onAmber : Palette.ink)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressedButtonStyle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(count) titles")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    /// How many titles are on each shelf, counted once for the whole bar.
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
                        .foregroundStyle(Palette.muted)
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
                                    .foregroundStyle(Palette.muted)
                                Image(systemName: "pencil")
                                    .font(.caption)
                                    .foregroundStyle(Palette.subtle)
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
        .paperListBackground()
        .tint(Palette.accent)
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
                            .foregroundStyle(Palette.muted)
                    }
                }

                if store.categories.isEmpty {
                    Text("No categories yet. Make one below.")
                        .font(.footnote)
                        .foregroundStyle(Palette.muted)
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
                                }
                            }
                        }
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
            .paperListBackground()
            .tint(Palette.accent)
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
