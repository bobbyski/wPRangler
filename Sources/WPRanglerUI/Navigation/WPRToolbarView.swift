// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Unified Freebird toolbar bar over the ambient wash featuring Apple's standard `sidebar.left`
/// icon, Refresh, Add Repo, the **List | Grid** format selector, Search, Filters popover, and
/// the single ember primary action (`Quick Review`).
public struct WPRToolbarView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Shared pull request store bound to sync state, display format, and search text.
    @Bindable public var store: PRStore
    /// Binding controlling visibility of the navigation sidebar.
    @Binding public var isSidebarVisible: Bool
    /// Binding controlling presentation of the multi-axis filter popover.
    @Binding public var isFilterPopoverPresented: Bool
    /// Action invoked when the user taps the `+ Repo` button.
    public var onAddRepo: () -> Void
    /// Action invoked when the user triggers the primary `Quick Review` button.
    public var onQuickReview: () -> Void
    /// Action invoked when the user chooses to save the active filter from the filter popover.
    public var onSaveFilter: () -> Void

    /// Creates the unified desktop toolbar view.
    ///
    /// - Parameters:
    ///   - store: The shared ``PRStore`` supplying sync, search, and preference state.
    ///   - isSidebarVisible: Binding toggling the leading sidebar column.
    ///   - isFilterPopoverPresented: Binding controlling the filter popover presentation.
    ///   - onAddRepo: Callback invoked to open the add-repository sheet.
    ///   - onQuickReview: Callback invoked to open Quick Review for the selected pull request.
    ///   - onSaveFilter: Callback invoked to save the active filter specification.
    public init(
        store: PRStore,
        isSidebarVisible: Binding<Bool>,
        isFilterPopoverPresented: Binding<Bool>,
        onAddRepo: @escaping () -> Void,
        onQuickReview: @escaping () -> Void,
        onSaveFilter: @escaping () -> Void
    ) {
        self.store = store
        self._isSidebarVisible = isSidebarVisible
        self._isFilterPopoverPresented = isFilterPopoverPresented
        self.onAddRepo = onAddRepo
        self.onQuickReview = onQuickReview
        self.onSaveFilter = onSaveFilter
    }

    /// Renders the horizontal toolbar with navigation, format, search, filter, and primary review controls.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        HStack(spacing: 8) {
            // Standard Apple sidebar.left icon button
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    isSidebarVisible.toggle()
                }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(WPRGlassButtonStyle(compact: true))
            .accessibilityLabel("Toggle Sidebar")

            // Refresh button
            Button {
                Task { await store.syncAll() }
            } label: {
                if store.isSyncing {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(WPRGlassButtonStyle(compact: true))
            .disabled(store.isSyncing)
            .keyboardShortcut("r", modifiers: .command)
            .accessibilityLabel("Refresh Pull Requests")

            Button(action: onAddRepo) {
                Label("Repo", systemImage: "plus")
            }
            .buttonStyle(WPRGlassButtonStyle(compact: true))

            // List / Grid format selector
            WPRSegmentedControl(
                options: PRDisplayFormat.allCases,
                selection: Binding(
                    get: { store.preferences.displayFormat },
                    set: { newValue in
                        guard store.preferences.displayFormat != newValue else { return }
                        store.preferences.displayFormat = newValue
                        store.persistState()
                    }
                )
            ) { format in
                HStack(spacing: 4) {
                    Image(systemName: format == .list ? "list.bullet" : "square.grid.2x2")
                        .font(.system(size: 11, weight: .semibold))
                    Text(format.displayTitle)
                }
            }
            .accessibilityLabel("Display Format")

            Spacer(minLength: 8)

            // Search field
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.textDim)
                TextField("Filter PRs, #id, label, @user…", text: $store.filterSpec.searchText)
                    .textFieldStyle(.plain)
                    .font(WPRMetrics.secondaryFont)
                    .foregroundStyle(palette.text)
                if !store.filterSpec.searchText.isEmpty {
                    Button {
                        store.filterSpec.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.textDim)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .frame(minWidth: 180, maxWidth: 280)
            .background(
                Capsule().fill(palette.field)
            )
            .overlay(
                Capsule()
                    .strokeBorder(palette.lineStrong, lineWidth: 1)
                    .allowsHitTesting(false)
            )

            // Multi-axis Filter Popover toggle
            Button {
                isFilterPopoverPresented.toggle()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "line.3.horizontal.decrease.circle")
                    Text("Filters")
                }
            }
            .buttonStyle(WPRGlassButtonStyle(compact: true))
            .popover(isPresented: $isFilterPopoverPresented, arrowEdge: .bottom) {
                WPRFilterPopoverView(
                    store: store,
                    onSaveFilter: {
                        isFilterPopoverPresented = false
                        onSaveFilter()
                    },
                    onDismiss: { isFilterPopoverPresented = false }
                )
            }

            Spacer(minLength: 8)

            // The single ember primary action button per window
            Button(action: onQuickReview) {
                Text("Quick Review")
            }
            .buttonStyle(WPRPrimaryButtonStyle())
            .disabled(store.selectedPR == nil)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(palette.bar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.line).frame(height: 1)
        }
    }
}
