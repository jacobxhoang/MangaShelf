//
//  TachidokuApp.swift
//  Tachidoku
//

import SwiftUI
import UIKit

@main
struct TachidokuApp: App {
    @State private var store = AppStore()

    init() {
        Self.configureNavigationBar()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
                .tint(Palette.accent)
        }
    }

    /// Serif headings and ink-coloured titles in the paper palette.
    private static func configureNavigationBar() {
        let ink = UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? 0xF3EDDF : 0x102B39)
        }
        let appearance = UINavigationBar.appearance()
        appearance.largeTitleTextAttributes = [
            .font: UIColor.tachidokuSerif(size: 34, weight: .bold),
            .foregroundColor: ink,
        ]
        appearance.titleTextAttributes = [
            .font: UIColor.tachidokuSerif(size: 17, weight: .semibold),
            .foregroundColor: ink,
        ]
    }
}
