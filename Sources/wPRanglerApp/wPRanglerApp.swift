// SPDX-License-Identifier: MIT

#if os(macOS)
import AppKit
#endif
import SwiftUI
import WPRanglerCore
import WPRanglerUI

/// Multiplatform SwiftUI entry point for **wPRangler** (macOS 15+, iPadOS 18+, iOS 18+).
///
/// Built strictly on Apple first-party frameworks with zero external dependencies.
@main
struct wPRanglerApp: App {
    private static let mainWindowID = "main"
    private static let aboutWindowID = "about"

    @State private var store = PRStore()
    @State private var hasConfiguredLifecycle = false
    @Environment(\.openWindow) private var openWindow
    #if os(macOS)
    @Environment(\.openSettings) private var openSettings
    #endif

    var body: some Scene {
        WindowGroup(id: Self.mainWindowID) {
            WPRRootView(store: store)
                #if os(macOS)
                .frame(minWidth: 880, minHeight: 560)
                #endif
                .task {
                    configureAppLifecycle()
                }
        }
        #if os(macOS)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .appInfo) {
                Button("About wPRangler") {
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    openWindow(id: Self.aboutWindowID)
                }
            }

            CommandGroup(replacing: .newItem) {
                Button("Refresh All Repositories") {
                    Task { await store.syncAll() }
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("Reset Filters to Default Queues") {
                    store.resetFiltersToDefault()
                }
                .keyboardShortcut("0", modifiers: .command)

                Divider()

                Button("Toggle List / Grid View") {
                    store.preferences.displayFormat = store.preferences.displayFormat == .list ? .grid : .list
                    store.persistState()
                }
                .keyboardShortcut("g", modifiers: [.command, .shift])

                Button("Open Selected PR in Browser") {
                    if let url = store.selectedPR?.pullRequest.htmlURL {
                        WPRPlatformBridge.openInDefaultBrowser(url)
                    }
                }
                .keyboardShortcut("o", modifiers: .command)
                .disabled(store.selectedPR == nil)
            }
        }
        #endif

        #if os(macOS)
        Window("About wPRangler", id: Self.aboutWindowID) {
            WPRAboutView()
                .preferredColorScheme(store.preferences.appearance.swiftUIColorScheme)
        }
        .windowResizability(.contentSize)

        Settings {
            WPRSettingsView(store: store)
                .preferredColorScheme(store.preferences.appearance.swiftUIColorScheme)
        }

        MenuBarExtra(
            isInserted: Binding(
                get: { store.preferences.showMenuBarBadge },
                set: { store.preferences.showMenuBarBadge = $0; store.persistState() }
            )
        ) {
            WPRMenuBarMenuView(
                store: store,
                onOpenMainWindow: {
                    activateMainWindow()
                },
                onFocusPullRequest: { prID in
                    store.focusPullRequest(id: prID)
                    activateMainWindow()
                },
                onOpenSettings: {
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    openSettings()
                }
            )
            .task {
                configureAppLifecycle()
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: store.areAlertsMuted ? "bell.slash" : "arrow.triangle.pull")
                if store.needsMyApprovalCount > 0 {
                    Text("\(store.needsMyApprovalCount)")
                        .monospacedDigit()
                }
            }
            .accessibilityLabel("wPRangler: \(store.needsMyApprovalCount) pull requests awaiting approval")
        }
        .menuBarExtraStyle(.window)
        #endif
    }

    private func configureAppLifecycle() {
        guard !hasConfiguredLifecycle else { return }
        hasConfiguredLifecycle = true
        store.onFocusPullRequest = { _ in
            activateMainWindow()
        }
        store.startAutoRefresh()
        Task {
            await store.refreshNotificationAuthorizationStatus()
        }
    }

    private func activateMainWindow() {
        #if os(macOS)
        NSApplication.shared.activate(ignoringOtherApps: true)
        if NSApplication.shared.windows.first(where: { $0.isVisible && $0.canBecomeMain }) == nil {
            openWindow(id: Self.mainWindowID)
        }
        #endif
    }
}
