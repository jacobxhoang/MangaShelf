//
//  RootView.swift
//  MangaShelf
//

import SwiftUI

struct RootView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        @Bindable var store = store

        TabView(selection: $store.selectedTab) {
            LibraryView()
                .tabItem { Label("Library", systemImage: "books.vertical") }
                .tag(AppTab.library)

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
    }
}

#Preview {
    RootView()
        .environment(AppStore())
}
