//
//  RootView.swift
//  Yomu
//

import SwiftUI

struct RootView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var store = store

        ZStack {
            TabView(selection: $store.selectedTab) {
                Tab("Library", systemImage: "books.vertical", value: AppTab.library) {
                    LibraryView()
                }
                // New chapters found by the update check show as a count on the tab, and leave
                // as each one is opened.
                .badge(store.newChapterCount)

                Tab("Browse", systemImage: "square.grid.2x2", value: AppTab.browse) {
                    BrowseView()
                }

                Tab("History", systemImage: "clock.arrow.circlepath", value: AppTab.history) {
                    NavigationStack {
                        HistoryView(showsLargeTitle: true)
                    }
                }

                Tab("More", systemImage: "ellipsis.circle", value: AppTab.more) {
                    MoreView()
                }
            }
            .allowsHitTesting(!store.isStartingHostRuntime)
            .accessibilityHidden(store.isStartingHostRuntime)

            if store.isStartingHostRuntime {
                HostSelfTestLoadingView()
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .tint(Palette.accent)
        .background(ScreenBackground())
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: store.isStartingHostRuntime)
        .onChange(of: store.settings) {
            store.save()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                // The app cannot run in the background, so a scheduled backup is written
                // when it comes back to the front.
                Task { await store.runScheduledBackupIfNeeded() }
            default:
                // A change made just before the app is put away is written out too.
                store.flush()
            }
        }
    }
}

#Preview {
    RootView()
        .environment(AppStore())
}
