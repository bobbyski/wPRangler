// SPDX-License-Identifier: MIT

#if os(macOS)
import AppKit
#endif
import SwiftUI
import WPRanglerCore

/// Universal adaptive root view for macOS, iPadOS, and iOS.
///
/// Adapts purely by horizontal size class:
/// - **Regular width** (macOS, iPad): Unified Freebird toolbar (Apple `sidebar.left` icon,
///   `List | Grid` format selector, search, Filters popover, single ember `Quick Review` action),
///   collapsible resizable sidebar, dual-queue workspace with open-by-default disclosure triangles,
///   and a freely resizable PR detail inspector / embedded `WKWebView` pane.
/// - **Compact width** (iPhone, narrow iPad Split View): `WPRCompactRootView` single-column stack
///   with opaque bottom sheets.
public struct WPRRootView: View {
    private static let defaultSidebarWidth: CGFloat = 224
    private static let defaultDetailWidth: CGFloat = 460
    private static let minSidebarWidth: CGFloat = 180
    private static let maxSidebarWidth: CGFloat = 340
    private static let minWorkspaceWidth: CGFloat = 240
    private static let minDetailWidth: CGFloat = 340

    #if !os(macOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Shared pull request store driving navigation, queues, filters, and selection.
    @Bindable public var store: PRStore

    @AppStorage("wpr.sidebarWidth") private var storedSidebarWidth: Double = Double(defaultSidebarWidth)
    @AppStorage("wpr.detailWidth") private var storedDetailWidth: Double = Double(defaultDetailWidth)

    @State private var splitAreaWidth: CGFloat = 1260
    @State private var sidebarDragStartWidth: CGFloat?
    @State private var detailDragStartWidth: CGFloat?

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

    /// Clamped sidebar width honoring window bounds so panes never overflow.
    private var clampedSidebarWidth: CGFloat {
        let maxAllowed = min(Self.maxSidebarWidth, max(Self.minSidebarWidth, splitAreaWidth * 0.35))
        return min(max(CGFloat(storedSidebarWidth), Self.minSidebarWidth), maxAllowed)
    }

    /// Clamped detail inspector width allowing generous expansion for embedded code diffs.
    private var clampedDetailWidth: CGFloat {
        let sidebarReservation: CGFloat = isSidebarVisible ? (clampedSidebarWidth + 1) : 0
        let maxAllowed = max(Self.minDetailWidth, splitAreaWidth - sidebarReservation - Self.minWorkspaceWidth - 1)
        return min(max(CGFloat(storedDetailWidth), Self.minDetailWidth), maxAllowed)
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

    /// Builds the regular-width desktop shell with toolbar, resizable sidebar, workspace, resizable inspector, and modal sheets.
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

                // Master-Detail Shell with draggable dividers
                HStack(spacing: 0) {
                    if isSidebarVisible {
                        WPRSidebarView(
                            store: store,
                            onAddRepo: { isAddRepoPresented = true },
                            onOpenSettings: { isSettingsPresented = true }
                        )
                        .frame(width: clampedSidebarWidth)

                        WPRSplitDivider(
                            palette: palette,
                            lineColor: palette.line,
                            coordinateSpaceName: "wprSplitArea",
                            onDragChanged: { deltaX in
                                let start = sidebarDragStartWidth ?? clampedSidebarWidth
                                if sidebarDragStartWidth == nil {
                                    sidebarDragStartWidth = start
                                }
                                let maxAllowed = min(Self.maxSidebarWidth, max(Self.minSidebarWidth, splitAreaWidth * 0.35))
                                storedSidebarWidth = Double(min(max(start + deltaX, Self.minSidebarWidth), maxAllowed))
                            },
                            onDragEnded: {
                                sidebarDragStartWidth = nil
                            },
                            onReset: {
                                storedSidebarWidth = Double(Self.defaultSidebarWidth)
                            }
                        )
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
                            WPRPlatformBridge.openInDefaultBrowser(
                                pr.htmlURL,
                                browser: store.preferredBrowser(for: pr.accountID)
                            )
                        },
                        onAddAccount: { isAddAccountPresented = true },
                        onAddRepo: { isAddRepoPresented = true }
                    )
                    .frame(minWidth: Self.minWorkspaceWidth, maxWidth: .infinity)

                    // Right PR Detail / Quick Review / Embedded WebView Inspector
                    if isDetailVisible, let selected = store.selectedPR {
                        WPRSplitDivider(
                            palette: palette,
                            lineColor: palette.lineStrong,
                            coordinateSpaceName: "wprSplitArea",
                            onDragChanged: { deltaX in
                                let start = detailDragStartWidth ?? clampedDetailWidth
                                if detailDragStartWidth == nil {
                                    detailDragStartWidth = start
                                }
                                let sidebarReservation: CGFloat = isSidebarVisible ? (clampedSidebarWidth + 1) : 0
                                let maxAllowed = max(Self.minDetailWidth, splitAreaWidth - sidebarReservation - Self.minWorkspaceWidth - 1)
                                // Dragging left (negative deltaX) widens the right inspector pane.
                                storedDetailWidth = Double(min(max(start - deltaX, Self.minDetailWidth), maxAllowed))
                            },
                            onDragEnded: {
                                detailDragStartWidth = nil
                            },
                            onReset: {
                                storedDetailWidth = Double(Self.defaultDetailWidth)
                            }
                        )

                        WPRPRDetailView(
                            store: store,
                            evaluated: selected,
                            activeTab: $activeDetailTab,
                            onOpenInBrowser: { url in
                                WPRPlatformBridge.openInDefaultBrowser(
                                    url,
                                    browser: store.preferredBrowser(for: selected.pullRequest.accountID)
                                )
                            }
                        )
                        .frame(width: clampedDetailWidth)
                    }
                }
                .coordinateSpace(name: "wprSplitArea")
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.width
                } action: { newWidth in
                    if abs(splitAreaWidth - newWidth) > 1 {
                        splitAreaWidth = newWidth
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

/// Interactive vertical split-pane divider with an expanded drag target, ember hover feedback,
/// macOS left-right resize cursor, and double-click width reset.
private struct WPRSplitDivider: View {
    let palette: WPRPalette
    let lineColor: Color
    let coordinateSpaceName: String
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void
    let onReset: () -> Void

    @State private var isHovering: Bool = false
    @State private var isDragging: Bool = false

    private var isActive: Bool { isHovering || isDragging }

    var body: some View {
        ZStack {
            // Crisp hairline (highlights in ember while hovered or actively dragged)
            Rectangle()
                .fill(isActive ? palette.accent : lineColor)
                .frame(width: isActive ? 2 : 1)

            // Subtle centered grip pill visible while hovering or dragging
            if isActive {
                Capsule()
                    .fill(palette.accent)
                    .frame(width: 4, height: 28)
            }
        }
        .frame(width: 9)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .padding(.horizontal, -4)
        .zIndex(10)
        #if os(macOS)
        .onHover { hovering in
            if hovering && !isHovering {
                NSCursor.resizeLeftRight.push()
            } else if !hovering && isHovering {
                NSCursor.pop()
            }
            isHovering = hovering
        }
        .onDisappear {
            if isHovering {
                NSCursor.pop()
                isHovering = false
            }
        }
        #endif
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named(coordinateSpaceName))
                .onChanged { value in
                    isDragging = true
                    onDragChanged(value.translation.width)
                }
                .onEnded { _ in
                    isDragging = false
                    onDragEnded()
                }
        )
        .onTapGesture(count: 2) {
            onReset()
        }
        .accessibilityLabel("Resize pane divider")
        .accessibilityHint("Drag horizontally to resize panes, or double-click to reset width.")
    }
}
