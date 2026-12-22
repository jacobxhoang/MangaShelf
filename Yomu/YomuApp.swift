//
//  YomuApp.swift
//  Yomu
//

import SwiftUI

@main
struct YomuApp: App {
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
        }
    }
}
