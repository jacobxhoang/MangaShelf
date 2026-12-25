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
                        Label("Default tab", systemImage: "rectangle.stack")
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
            } footer: {
                Text("Customize Tabs chooses which tabs appear and their order. Default tab picks the tab the app opens on.")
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
            .presentationDetents([.height(CGFloat(110 + defaultOptions.count * 52))])
            .presentationDragIndicator(.hidden)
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
            Text("Default tab")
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
                                Text(option.title)
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 24)
                            .padding(.vertical, 12)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Spacer(minLength: 8)

            HStack {
                Spacer()
                Button("Cancel", action: onCancel)
                    .font(.body.weight(.semibold))
                    .padding(.trailing, 24)
                    .padding(.bottom, 16)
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

    var body: some View {
        @Bindable var store = store
        List {
            Section {
                TabBarPreview(tabs: enabledTabs, showsLabels: store.settings.showsTabLabels)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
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
                    tabRow(tab, enabled: true)
                }
                .onMove(perform: moveTabs)

                ForEach(disabledTabs) { tab in
                    tabRow(tab, enabled: false)
                        .moveDisabled(true)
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

    private func tabRow(_ tab: AppTab, enabled: Bool) -> some View {
        Button {
            toggle(tab, enabled: enabled)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(enabled ? Color.accentColor : Color.secondary)
                Text(tab.title)
                    .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func toggle(_ tab: AppTab, enabled: Bool) {
        var tabs = enabledTabs
        if enabled {
            guard tabs.count > 1 else { return }
            tabs.removeAll { $0 == tab }
        } else {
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
                        .font(.system(size: 21, weight: .regular))
                    if showsLabels {
                        Text(tab.title)
                            .font(.caption2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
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
