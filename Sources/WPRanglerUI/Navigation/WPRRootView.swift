// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Universal adaptive root view for macOS, iPadOS, and iOS.
///
/// Adapts purely by horizontal size class:
/// - **Regular width** (macOS, iPad): Unified Freebird toolbar (Apple `sidebar.left` icon,
///   `List | Grid` format selector, search, Filters popover, single ember `Quick Review` action),
///   collapsible sidebar, dual-queue workspace with open-by-default disclosure triangles, and
///   an expandable PR detail inspector / embedded `WKWebView` pane.
/// - **Compact width** (iPhone, narrow iPad Split View): `WPRCompactRootView` single-column stack
///   with opaque bottom sheets.
public struct WPRRootView: View {
    #if !os(macOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Shared pull request store driving navigation, queues, filters, and selection.
    @Bindable public var store: PRStore

    @State private var isSidebarVisible: Bool = true
    @State private var isDetailVisible: Bool = true
    @State private var isFilterPopoverPresented: Bool = false
    @State private var isAddAccountPresented: Bool = false
    @State private var isAddRepoPresented: Bool = false
    @State private var isSaveFilterPresented: Bool = false
    @State private var isSettingsPresented: Bool = false
    @State private var activeDetailTab: PRDetailTab = .overview

    /// Creates the adaptive root view backed by the given pull request store.
    ///
    /// - Parameter store: The observable ``PRStore`` supplying accounts, queues, and preferences.
    public init(store: PRStore) {
        self.store = store
    }

    private var isCompactLayout: Bool {
        #if os(macOS)
        return false
        #else
        return horizontalSizeClass == .compact
        #endif
    }

    /// Renders either the compact mobile root or the regular multi-pane desktop shell.
    public var body: some View {
        Group {
            if isCompactLayout {
                WPRCompactRootView(store: store)
            } else {
                regularDesktopLayout
            }
        }
        .preferredColorScheme(store.preferences.appearance.swiftUIColorScheme)
    }

    /// Builds the regular-width desktop shell with toolbar, sidebar, workspace, inspector, and modal sheets.
    private var regularDesktopLayout: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        return ZStack {
            WPRWindowBackground()

            VStack(spacing: 0) {
                // Unified toolbar over ambient wash
                WPRToolbarView(
                    store: store,
                    isSidebarVisible: $isSidebarVisible,
                    isFilterPopoverPresented: $isFilterPopoverPresented,
                    onAddRepo: { isAddRepoPresented = true },
                    onQuickReview: {
                        activeDetailTab = .overview
                        isDetailVisible = true
                    },
                    onSaveFilter: { isSaveFilterPresented = true }
                )

                // Master-Detail Shell
                HStack(spacing: 0) {
                    if isSidebarVisible {
                        WPRSidebarView(
                            store: store,
                            onAddRepo: { isAddRepoPresented = true },
                            onOpenSettings: { isSettingsPresented = true }
                        )
                        .frame(width: 224)
                        .overlay(alignment: .trailing) {
                            Rectangle().fill(palette.line).frame(width: 1)
                        }
                    }

                    // Center Dual-Queue Workspace (List or Grid)
                    WPRWorkspaceView(
                        store: store,
                        onSaveFilter: { isSaveFilterPresented = true },
                        onOpenFilterPopover: { isFilterPopoverPresented = true },
                        onOpenQuickReview: { pr in
                            store.selectedPRID = pr.id
                            activeDetailTab = .overview
                            isDetailVisible = true
                        },
                        onOpenEmbeddedWeb: { pr in
                            store.selectedPRID = pr.id
                            activeDetailTab = .webView
                            isDetailVisible = true
                        },
                        onOpenInBrowser: { pr in
                            WPRPlatformBridge.openInDefaultBrowser(pr.htmlURL)
                        },
                        onAddAccount: { isAddAccountPresented = true },
                        onAddRepo: { isAddRepoPresented = true }
                    )
                    .frame(minWidth: 420, maxWidth: .infinity)

                    // Right PR Detail / Quick Review / Embedded WebView Inspector
                    if isDetailVisible, let selected = store.selectedPR {
                        Rectangle().fill(palette.lineStrong).frame(width: 1)
                        WPRPRDetailView(
                            store: store,
                            evaluated: selected,
                            activeTab: $activeDetailTab,
                            onOpenInBrowser: { WPRPlatformBridge.openInDefaultBrowser($0) }
                        )
                        .frame(minWidth: 380, idealWidth: 450, maxWidth: 560)
                    }
                }
            }
        }
        .sheet(isPresented: $isAddAccountPresented) {
            WPRAddAccountSheet(store: store)
        }
        .sheet(isPresented: $isAddRepoPresented) {
            WPRAddRepositorySheet(store: store)
        }
        .sheet(isPresented: $isSaveFilterPresented) {
            WPRSaveFilterSheet(store: store)
        }
        .sheet(isPresented: $isSettingsPresented) {
            WPRSettingsView(store: store, onDismiss: { isSettingsPresented = false })
        }
    }
}
