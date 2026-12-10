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
    /// Scene identifier for the primary workspace `WindowGroup`.
    fileprivate static let mainWindowID = "main"
    /// Scene identifier for the standalone macOS About `Window`.
    fileprivate static let aboutWindowID = "about"

    @State private var store = PRStore()

    /// Declares the primary workspace window, plus macOS About, Settings, and MenuBarExtra scenes.
    var body: some Scene {
        WindowGroup(id: Self.mainWindowID) {
            WPRMainSceneContainer(store: store)
                #if os(macOS)
                .frame(minWidth: 880, minHeight: 560)
                #endif
        }
        #if os(macOS)
        .defaultSize(width: 1260, height: 780)
        .windowStyle(.hiddenTitleBar)
        .commands {
            WPRAppCommands(store: store)
        }
        #endif

        #if os(macOS)
        Window("About wPRangler", id: Self.aboutWindowID) {
            WPRAboutSceneContainer(store: store)
        }
        .windowResizability(.contentSize)

        Settings {
            WPRSettingsSceneContainer(store: store)
        }

        MenuBarExtra(
            isInserted: Binding(
                get: { store.preferences.showMenuBarBadge },
                set: { newValue in
                    guard store.preferences.showMenuBarBadge != newValue else { return }
                    store.preferences.showMenuBarBadge = newValue
                    store.persistState()
                }
            )
        ) {
            WPRMenuBarSceneContainer(store: store)
        } label: {
            WPRMenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)
        #endif
    }
}

// MARK: - Scene Container Views

/// Root view container that wires app lifecycle hooks inside a `View` environment
/// (where `@Environment(\.openWindow)` and `.task` are guaranteed valid).
private struct WPRMainSceneContainer: View {
    let store: PRStore
    @Environment(\.openWindow) private var openWindow

    /// Hosts `WPRRootView` and starts auto-refresh, notification status checks, and window focus routing.
    var body: some View {
        WPRRootView(store: store)
            .task {
                store.onFocusPullRequest = { _ in
                    Self.activateMainWindow(openWindow: openWindow)
                }
                store.startAutoRefresh()
                await store.refreshNotificationAuthorizationStatus()
            }
    }

    /// Brings the application to the foreground on macOS and opens the main window if none is visible.
    ///
    /// - Parameter openWindow: SwiftUI `OpenWindowAction` used to reopen the main workspace window.
    static func activateMainWindow(openWindow: OpenWindowAction) {
        #if os(macOS)
        NSApplication.shared.activate(ignoringOtherApps: true)
        if NSApplication.shared.windows.first(where: { $0.isVisible && $0.canBecomeMain }) == nil {
            openWindow(id: wPRanglerApp.mainWindowID)
        }
        #endif
    }
}

#if os(macOS)
/// Dedicated `Commands` conformance isolated from `App.body` `@State` tracking.
private struct WPRAppCommands: Commands {
    let store: PRStore
    @Environment(\.openWindow) private var openWindow

    /// Registers custom About, refresh, filter reset, layout toggle, and open-in-browser menu shortcuts.
    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About wPRangler") {
                NSApplication.shared.activate(ignoringOtherApps: true)
                openWindow(id: wPRanglerApp.aboutWindowID)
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
            .disabled(store.selectedPRID == nil)
        }
    }
}

/// Scene container wrapping `WPRAboutView` with the user's preferred Apple color scheme.
private struct WPRAboutSceneContainer: View {
    let store: PRStore

    /// Renders `WPRAboutView` respecting `store.preferences.appearance`.
    var body: some View {
        WPRAboutView()
            .preferredColorScheme(store.preferences.appearance.swiftUIColorScheme)
    }
}

/// Scene container wrapping `WPRSettingsView` with the user's preferred Apple color scheme.
private struct WPRSettingsSceneContainer: View {
    let store: PRStore

    /// Renders `WPRSettingsView` respecting `store.preferences.appearance`.
    var body: some View {
        WPRSettingsView(store: store)
            .preferredColorScheme(store.preferences.appearance.swiftUIColorScheme)
    }
}

/// Scene container hosting `WPRMenuBarMenuView` and wiring main-window activation and background sync.
private struct WPRMenuBarSceneContainer: View {
    let store: PRStore
    @Environment(\.openWindow) private var openWindow

    /// Renders the menu bar popover and ensures auto-refresh and notification state stay active even when headless.
    var body: some View {
        WPRMenuBarMenuView(
            store: store,
            onOpenMainWindow: {
                WPRMainSceneContainer.activateMainWindow(openWindow: openWindow)
            },
            onFocusPullRequest: { prID in
                store.focusPullRequest(id: prID)
                WPRMainSceneContainer.activateMainWindow(openWindow: openWindow)
            }
        )
        .task {
            store.onFocusPullRequest = { _ in
                WPRMainSceneContainer.activateMainWindow(openWindow: openWindow)
            }
            store.startAutoRefresh()
            await store.refreshNotificationAuthorizationStatus()
        }
    }
}

/// Compact macOS menu bar item label showing the app or muted-alerts icon and pending approval count badge.
private struct WPRMenuBarLabel: View {
    let store: PRStore

    /// Renders the menu bar icon with an optional monospaced count of pull requests awaiting approval.
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: store.areAlertsMuted ? "bell.slash" : "arrow.triangle.pull")
            if store.needsMyApprovalCount > 0 {
                Text("\(store.needsMyApprovalCount)")
                    .monospacedDigit()
            }
        }
        .accessibilityLabel("wPRangler: \(store.needsMyApprovalCount) pull requests awaiting approval")
    }
}
#endif
