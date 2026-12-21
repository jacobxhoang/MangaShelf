//
//  MangaShelfApp.swift
//  MangaShelf
//

import SwiftUI

@main
struct MangaShelfApp: App {
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
        }
    }
}
