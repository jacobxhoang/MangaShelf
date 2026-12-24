//
//  FilterSheet.swift
//  Yomu
//
//  A source's own search filters, as a form: Mihon's Filter list drawn the way
//  the extension describes it — a choice, a text field, a checkbox, a sort, and
//  groups of those — handed back with the search.
//

import SwiftUI

struct SourceFilterSheet: View {
    let sourceName: String
    @Binding var filters: [SourceFilter]
    /// What the source sent before anything was chosen, for Reset.
    let defaults: [SourceFilter]
    var onApply: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                FilterEditor(filters: $filters)

                Section {
                } footer: {
                    Text("The filters \(sourceName) offers. They are sent back with the search, the way Mihon sends them.")
                        .foregroundStyle(Palette.subtle)
                }
            }
            .paperListBackground()
            .tint(Palette.accent)
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        onApply()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("Reset") {
                        filters = defaults
                    }
                    .disabled(filters == defaults)
                }
            }
        }
    }
}

/// The list of filter rows; a group draws another one of these inside itself.
private struct FilterEditor: View {
    @Binding var filters: [SourceFilter]

    var body: some View {
        ForEach(filters.indices, id: \.self) { index in
            FilterRow(filter: $filters[index])
        }
    }
}

private struct FilterRow: View {
    @Binding var filter: SourceFilter

    var body: some View {
        switch filter.type {
        case "header":
            Text(filter.name)
                .font(TypeScale.eyebrow)
                .tracking(1.2)
                .foregroundStyle(Palette.muted)
                .textCase(nil)

        case "separator":
            Divider()

        case "select":
            Picker(filter.name, selection: indexBinding) {
                ForEach(filter.values.indices, id: \.self) { value in
                    Text(filter.values[value]).tag(value)
                }
            }

        case "tristate":
            Picker(filter.name, selection: indexBinding) {
                Text("Ignored").tag(0)
                Text("Included").tag(1)
                Text("Excluded").tag(2)
            }

        case "text":
            TextField(filter.name, text: textBinding)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

        case "checkbox":
            Toggle(filter.name, isOn: checkedBinding)

        case "sort":
            Picker(filter.name, selection: indexBinding) {
                ForEach(filter.values.indices, id: \.self) { value in
                    Text(filter.values[value]).tag(value)
                }
            }
            Toggle("Ascending", isOn: checkedBinding)

        case "group":
            DisclosureGroup(filter.name) {
                AnyView(FilterEditor(filters: $filter.children))
            }

        default:
            EmptyView()
        }
    }

    /// A select or a tristate always has a value: the first one when the source sent none.
    private var indexBinding: Binding<Int> {
        Binding(
            get: { filter.index ?? 0 },
            set: { filter.index = $0 }
        )
    }

    private var textBinding: Binding<String> {
        Binding(
            get: { filter.text ?? "" },
            set: { filter.text = $0 }
        )
    }

    private var checkedBinding: Binding<Bool> {
        Binding(
            get: { filter.checked ?? false },
            set: { filter.checked = $0 }
        )
    }
}
