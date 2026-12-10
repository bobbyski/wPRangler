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
                if let pr = store.selectedPR?.pullRequest {
                    WPRPlatformBridge.openInDefaultBrowser(
                        pr.htmlURL,
                        browser: store.preferredBrowser(for: pr.accountID)
                    )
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

/// Compact macOS menu bar item label showing the icon and color-coded `<needMe>/<mine>/<total>` counts.
///
/// Renders into a vector-backed `NSImage` so red (`needMe > 0`) and yellow (`mine > 0`) tones
/// display in true color inside macOS `NSStatusBarButton`, while the neutral state uses template
/// rendering (`isTemplate = true`) to adapt natively to light and dark menu bars.
private struct WPRMenuBarLabel: View {
    /// Shared pull request store supplying alert-mute state and queue counts.
    let store: PRStore

    /// Renders the tinted menu bar icon paired with `<needMe>/<mine>/<total>`.
    var body: some View {
        let counts = store.menuBarCounts
        let symbolName = store.areAlertsMuted ? "bell.slash" : "arrow.triangle.pull"
        Image(nsImage: Self.renderStatusImage(symbolName: symbolName, counts: counts))
            .accessibilityLabel(
                "wPRangler: \(counts.needMe) needing your approval, \(counts.mine) of yours waiting, \(counts.total) open total"
            )
    }

    /// Draws the SF Symbol and `<needMe>/<mine>/<total>` label into a crisp vector-backed `NSImage`.
    ///
    /// - Parameters:
    ///   - symbolName: SF Symbol name drawn on the leading edge.
    ///   - counts: Current ``MenuBarCounts`` providing the formatted text and urgency color tone.
    /// - Returns: A sized `NSImage` configured as non-template for red/yellow and template for normal.
    private static func renderStatusImage(symbolName: String, counts: MenuBarCounts) -> NSImage {
        let tintColor: NSColor
        let isTemplate: Bool
        switch counts.tone {
        case .red:
            tintColor = NSColor(srgbRed: 0.96, green: 0.27, blue: 0.24, alpha: 1.0)
            isTemplate = false
        case .yellow:
            tintColor = NSColor(srgbRed: 0.94, green: 0.72, blue: 0.08, alpha: 1.0)
            isTemplate = false
        case .normal:
            tintColor = .labelColor
            isTemplate = true
        }

        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: tintColor
        ]
        let text = NSAttributedString(string: counts.formattedLabel, attributes: attributes)
        let textSize = text.size()

        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [tintColor]))
        let baseSymbol = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)?
            .withSymbolConfiguration(symbolConfig)
        let symbolSize = baseSymbol?.size ?? NSSize(width: 14, height: 14)

        let gap: CGFloat = 4
        let height: CGFloat = 18
        let totalWidth = ceil(symbolSize.width + gap + textSize.width)

        let image = NSImage(size: NSSize(width: totalWidth, height: height), flipped: false) { _ in
            if let symbol = baseSymbol {
                let symbolOrigin = NSPoint(x: 0, y: floor((height - symbolSize.height) / 2))
                symbol.draw(in: NSRect(origin: symbolOrigin, size: symbolSize))
            }
            let textOrigin = NSPoint(
                x: symbolSize.width + gap,
                y: floor((height - textSize.height) / 2)
            )
            text.draw(at: textOrigin)
            return true
        }
        image.isTemplate = isTemplate
        return image
    }
}
#endif
