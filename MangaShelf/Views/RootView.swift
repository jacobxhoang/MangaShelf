//
//  RootView.swift
//  MangaShelf
//

import SwiftUI

struct RootView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        @Bindable var store = store

        TabView(selection: $store.selectedTab) {
            LibraryView()
                .tabItem { Label("Library", systemImage: "books.vertical") }
                .tag(AppTab.library)
                // New chapters found by the update check show as a count on the tab, and leave
                // as each one is opened.
                .badge(store.newChapterCount)

            BrowseView()
                .tabItem { Label("Browse", systemImage: "square.grid.2x2") }
                .tag(AppTab.browse)

            MoreView()
                .tabItem { Label("More", systemImage: "ellipsis.circle") }
                .tag(AppTab.more)
        }
        .tint(Color(red: 0.36, green: 0.32, blue: 0.80))
        .onChange(of: store.settings) {
            store.save()
        }
        .onChange(of: scenePhase) { _, phase in
            // A change made just before the app is put away is written out too.
            if phase != .active {
                store.flush()
            }
        }
    }
}

#Preview {
    RootView()
        .environment(AppStore())
}
