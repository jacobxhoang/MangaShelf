//
//  RootView.swift
//  Yomu
//

import SwiftUI
import LocalAuthentication

struct RootView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var unlockedTabs: Set<AppTab> = []
    @State private var lockedTab: AppTab?
    @State private var isAuthenticating = false
    @State private var authMessage: String?
    @AccessibilityFocusState private var unlockFocused: Bool

    private var isShowingLock: Bool {
        guard let lockedTab else { return false }
        return lockedTab == store.selectedTab && needsLock(lockedTab)
    }

    var body: some View {
        @Bindable var store = store

        ZStack {
            TabView(selection: $store.selectedTab) {
                ForEach(tabs) { tab in
                    Tab(value: tab) {
                        tabContent(for: tab)
                    } label: {
                        tabLabel(for: tab)
                    }
                    .badge(badge(for: tab))
                }
            }
            .allowsHitTesting(!store.isStartingHostRuntime)
            .accessibilityHidden(store.isStartingHostRuntime || isShowingLock)

            if store.isStartingHostRuntime {
                HostSelfTestLoadingView()
                    .transition(.opacity)
                    .zIndex(1)
            }

            if let lockedTab, lockedTab == store.selectedTab, needsLock(lockedTab) {
                lockedScreen(for: lockedTab)
                    .zIndex(2)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: store.isStartingHostRuntime)
        .onChange(of: store.settings) {
            store.save()
        }
        .onChange(of: store.selectedTab) { _, tab in
            checkLock(tab)
            // Remembered for the Default tab setting's "Last opened tab".
            if store.isLoaded {
                store.save()
            }
        }
        .onChange(of: store.settings.tabs) { _, newTabs in
            let normalized = AppTab.normalized(newTabs)
            if normalized != newTabs {
                store.settings.tabs = normalized
            }
            if !normalized.contains(store.selectedTab), let first = normalized.first {
                store.selectedTab = first
            }
        }
        .onChange(of: store.settings.aidoku.lockLibrary) { _, _ in
            checkLock(store.selectedTab)
        }
        .onChange(of: store.settings.aidoku.lockHistoryTab) { _, _ in
            checkLock(store.selectedTab)
        }
        .onChange(of: isAuthenticating) { _, authenticating in
            if !authenticating, isShowingLock {
                unlockFocused = true
            }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                // The app cannot run in the background, so a scheduled backup is written
                // when it comes back to the front.
                Task { await store.runScheduledBackupIfNeeded() }
                checkLock(store.selectedTab)
            case .background:
                // A locked tab asks again after the app has been put away.
                unlockedTabs.removeAll()
                if needsLock(store.selectedTab) {
                    lockedTab = store.selectedTab
                }
                store.flush()
            default:
                // A change made just before the app is put away is written out too.
                store.flush()
            }
        }
        .task {
            if !tabs.contains(store.selectedTab), let first = tabs.first {
                store.selectedTab = first
            }
            checkLock(store.selectedTab)
        }
        .preferredColorScheme(forcedColorScheme)
    }

    /// The tabs to show, in the order chosen in Customize Tabs.
    private var tabs: [AppTab] {
        AppTab.normalized(store.settings.tabs)
    }

    @ViewBuilder
    private func tabContent(for tab: AppTab) -> some View {
        switch tab {
        case .library:
            LibraryView(showsSectionPicker: !tabs.contains(.updates))
        case .updates:
            UpdatesView()
        case .browse:
            BrowseView()
        case .history:
            NavigationStack {
                HistoryView(showsLargeTitle: true)
            }
        case .downloads:
            NavigationStack {
                DownloadsView()
            }
        case .more:
            MoreView()
        }
    }

    @ViewBuilder
    private func tabLabel(for tab: AppTab) -> some View {
        if store.settings.showsTabLabels {
            Label(tab.title, systemImage: tab.systemImage)
        } else {
            Image(systemName: tab.systemImage)
                .accessibilityLabel(tab.title)
        }
    }

    /// New chapters found by the update check show on the Updates tab, or on Library while
    /// Updates is not a tab of its own.
    private func badge(for tab: AppTab) -> Int {
        guard store.newChapterCount > 0 else { return 0 }
        if tab == .updates { return store.newChapterCount }
        if tab == .library, !tabs.contains(.updates) { return store.newChapterCount }
        return 0
    }

    /// Whether a tab asks for Face ID or the device passcode before it shows.
    private func needsLock(_ tab: AppTab) -> Bool {
        switch tab {
        case .library: return store.settings.aidoku.lockLibrary
        case .history: return store.settings.aidoku.lockHistoryTab
        case .updates, .browse, .downloads, .more: return false
        }
    }

    private func checkLock(_ tab: AppTab) {
        guard needsLock(tab), !unlockedTabs.contains(tab) else {
            if lockedTab == tab { lockedTab = nil }
            return
        }
        lockedTab = tab
        authenticate(tab)
    }

    private func authenticate(_ tab: AppTab) {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            unlockedTabs.insert(tab)
            lockedTab = nil
            return
        }
        isAuthenticating = true
        authMessage = nil
        Task { @MainActor in
            do {
                let reason = tab == .library ? "Unlock your library" : "Unlock your history"
                if try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) {
                    unlockedTabs.insert(tab)
                    lockedTab = nil
                } else {
                    authMessage = "Couldn't verify it's you. Tap Unlock to try again."
                }
            } catch {
                authMessage = lockMessage(for: error)
            }
            isAuthenticating = false
        }
    }

    /// Plain words for the reasons LocalAuthentication can fail, instead of its system text.
    private func lockMessage(for error: Error) -> String {
        if let laError = error as? LAError {
            switch laError.code {
            case .userCancel, .appCancel, .systemCancel:
                return "Face ID was cancelled. Tap Unlock to try again."
            case .authenticationFailed:
                return "Couldn't verify it's you. Tap Unlock to try again."
            case .biometryLockout:
                return "Face ID is locked. Enter your passcode to unlock."
            case .biometryNotAvailable, .biometryNotEnrolled, .passcodeNotSet:
                return "Use your passcode to unlock."
            default:
                break
            }
        }
        return UserFacingError.message(for: error, fallback: "Couldn't verify it's you. Tap Unlock to try again.")
    }

    /// A tab the reader can switch to without unlocking, so a locked tab is never a dead end.
    private func unlockedTab(excluding tab: AppTab) -> AppTab? {
        tabs.first { $0 != tab && !needsLock($0) }
    }

    private func leaveLockedTab(_ tab: AppTab, to destination: AppTab) {
        lockedTab = nil
        authMessage = nil
        isAuthenticating = false
        store.selectedTab = destination
    }

    private func lockedScreen(for tab: AppTab) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(tab == .library ? "Library Locked" : "History Locked")
                .font(.headline)
            if let authMessage {
                Text(authMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if isAuthenticating {
                ProgressView()
                    .accessibilityLabel("Waiting for Face ID")
            } else {
                VStack(spacing: Space.snug) {
                    Button("Unlock") {
                        authenticate(tab)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .frame(minWidth: 140, minHeight: 44)
                    .accessibilityFocused($unlockFocused)
                    .accessibilityHint(tab == .library ? "Unlocks your library" : "Unlocks your history")

                    if let other = unlockedTab(excluding: tab) {
                        Button("Go to \(other.title)") {
                            leaveLockedTab(tab, to: other)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .frame(minHeight: 44)
                    }
                }
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
        .ignoresSafeArea()
        .accessibilityAddTraits(.isModal)
        .onAppear {
            if !isAuthenticating { unlockFocused = true }
        }
    }

    /// The appearance chosen in settings, or the system's when Use System Appearance is on.
    private var forcedColorScheme: ColorScheme? {
        guard !store.settings.aidoku.useSystemAppearance else { return nil }
        return store.settings.aidoku.appAppearance == .dark ? .dark : .light
    }
}

#Preview {
    RootView()
        .environment(AppStore())
}
