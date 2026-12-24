//
//  TachidokuApp.swift
//  Tachidoku
//

import SwiftUI

@main
struct TachidokuApp: App {
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
        }
    }
}
