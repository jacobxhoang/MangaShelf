//
//  GeneralSettingsView.swift
//  Yomu
//
//  General settings: choosing which tabs sit in the tab bar, how they look, and
//  which tab the app opens on.
//

import SwiftUI

struct GeneralSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var showsDefaultTabChooser = false

    /// The default tab choices offered: the last opened tab, then every tab shown.
    private var defaultOptions: [DefaultTab] {
        var options: [DefaultTab] = [.lastOpened]
        for tab in AppTab.normalized(store.settings.tabs) {
            let option = DefaultTab(tab: tab)
            if !options.contains(option) { options.append(option) }
        }
        if !options.contains(store.settings.defaultTab), store.settings.defaultTab.tab != nil {
            options.append(store.settings.defaultTab)
        }
        return options
    }

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    CustomizeTabsView()
                } label: {
                    LabeledContent {
                        Text("\(AppTab.normalized(store.settings.tabs).count)")
                    } label: {
                        Label("Customize Tabs", systemImage: "rectangle.3.group")
                    }
                }
                Button {
                    showsDefaultTabChooser = true
                } label: {
                    LabeledContent {
                        Text(store.settings.defaultTab.title)
                    } label: {
                        Label("Default Tab", systemImage: "rectangle.stack")
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
            } footer: {
                Text("Choose which tabs appear, their order, and the tab the app opens on.")
            }
        }
        .navigationTitle("General")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: store.settings) { store.save() }
        .sheet(isPresented: $showsDefaultTabChooser) {
            DefaultTabChooser(
                options: defaultOptions,
                selection: store.settings.defaultTab,
                onSelect: { option in
                    store.settings.defaultTab = option
                    store.save()
                    showsDefaultTabChooser = false
                },
                onCancel: { showsDefaultTabChooser = false }
            )
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .presentationBackground(.regularMaterial)
        }
    }
}

/// The tab picker as a dark rounded sheet with a radio mark on the chosen tab.
private struct DefaultTabChooser: View {
    let options: [DefaultTab]
    let selection: DefaultTab
    let onSelect: (DefaultTab) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text("Default Tab")
                .font(.headline)
                .padding(.top, 22)
                .padding(.bottom, 8)

            ScrollView {
                VStack(spacing: 0) {
                    ForEach(options) { option in
                        Button {
                            onSelect(option)
                        } label: {
                            HStack(spacing: 14) {
                                Image(systemName: option == selection ? "largecircle.fill.circle" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(option == selection ? Color.accentColor : Color.secondary)
                                    .accessibilityHidden(true)
                                Text(option.title)
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 24)
                            .padding(.vertical, 12)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.title)
                        .accessibilityValue(option == selection ? "Selected" : "")
                        .accessibilityAddTraits(option == selection ? [.isSelected] : [])
                    }
                }
            }

            Spacer(minLength: 8)

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .font(.body.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .padding(.trailing, 12)
                    .padding(.bottom, 8)
            }
        }
    }
}

// MARK: - Customize Tabs

struct CustomizeTabsView: View {
    @Environment(AppStore.self) private var store

    private var enabledTabs: [AppTab] {
        AppTab.normalized(store.settings.tabs)
    }

    private var disabledTabs: [AppTab] {
        AppTab.allCases.filter { !enabledTabs.contains($0) }
    }

    private var canAddTab: Bool { enabledTabs.count < AppTab.maxTabs }
    private var canRemoveTab: Bool { enabledTabs.count > 1 }

    var body: some View {
        @Bindable var store = store
        List {
            Section {
                TabBarPreview(tabs: enabledTabs, showsLabels: store.settings.showsTabLabels)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            } footer: {
                Text("Drag to reorder. The tab bar holds up to \(AppTab.maxTabs) tabs, and at least one stays on.")
            }

            Section {
                HStack(spacing: 12) {
                    Image(systemName: "textformat")
                        .font(.headline)
                        .frame(width: 28, height: 28)
                        .background(Color.secondary.opacity(0.16), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Labels")
                        Text("Show or hide labels under icons.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Toggle("Labels", isOn: $store.settings.showsTabLabels)
                        .labelsHidden()
                }
                .padding(.vertical, 4)

                ForEach(enabledTabs) { tab in
                    tabRow(tab, enabled: true, isDisabled: !canRemoveTab)
                }
                .onMove(perform: moveTabs)

                ForEach(disabledTabs) { tab in
                    tabRow(tab, enabled: false, isDisabled: !canAddTab)
                        .moveDisabled(true)
                }
            } footer: {
                if !canAddTab {
                    Text("Turn one tab off to add another.")
                } else if !canRemoveTab {
                    Text("At least one tab stays in the bar.")
                }
            }
        }
        .environment(\.editMode, .constant(.active))
        .listStyle(.insetGrouped)
        .navigationTitle("Customize Tabs")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Reset") { reset() }
            }
        }
        .onChange(of: store.settings) { store.save() }
    }

    private func tabRow(_ tab: AppTab, enabled: Bool, isDisabled: Bool) -> some View {
        Button {
            toggle(tab, enabled: enabled)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(enabled ? Color.accentColor : Color.secondary)
                    .accessibilityHidden(true)
                Text(tab.title)
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(isDisabled ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(tab.title)
        .accessibilityValue(enabled ? "Shown" : "Hidden")
        .accessibilityAddTraits(enabled ? [.isSelected] : [])
    }

    private func toggle(_ tab: AppTab, enabled: Bool) {
        var tabs = enabledTabs
        if enabled {
            guard tabs.count > 1 else { return }
            tabs.removeAll { $0 == tab }
        } else {
            guard tabs.count < AppTab.maxTabs else { return }
            tabs.append(tab)
        }
        store.settings.tabs = AppTab.normalized(tabs)
        store.save()
    }

    private func moveTabs(from source: IndexSet, to destination: Int) {
        var tabs = enabledTabs
        tabs.move(fromOffsets: source, toOffset: destination)
        store.settings.tabs = AppTab.normalized(tabs)
        store.save()
    }

    private func reset() {
        store.settings.tabs = AppTab.defaultTabs
        store.settings.showsTabLabels = true
        store.save()
    }
}

/// The small tab bar preview at the top of Customize Tabs, following the order and labels chosen.
private struct TabBarPreview: View {
    let tabs: [AppTab]
    let showsLabels: Bool

    var body: some View {
        HStack(spacing: 2) {
            ForEach(tabs) { tab in
                VStack(spacing: 4) {
                    Image(systemName: tab.systemImage)
                        .font(.title3)
                    if showsLabels {
                        Text(tab.title)
                            .font(.caption2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.9)
                    }
                }
                .frame(maxWidth: .infinity)
                .foregroundStyle(.primary)
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 0.5)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tab bar preview")
    }
}
