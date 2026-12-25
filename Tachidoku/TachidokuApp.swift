//
//  TachidokuApp.swift
//  Tachidoku
//

import SwiftUI
import UIKit

/// Keeps the app in the orientation the reader setting asks for while a chapter is open.
final class TachidokuAppDelegate: NSObject, UIApplicationDelegate {
    static var orientationLock: UIInterfaceOrientationMask = .all

    func application(
        _ application: UIApplication,
        supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        Self.orientationLock
    }
}

@main
struct TachidokuApp: App {
    @UIApplicationDelegateAdaptor(TachidokuAppDelegate.self) private var appDelegate
    @State private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(store)
        }
    }
}
