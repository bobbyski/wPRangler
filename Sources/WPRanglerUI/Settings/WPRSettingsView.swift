// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Categories displayed in the Settings window sidebar.
public enum WPRSettingsSection: String, CaseIterable, Identifiable {
    /// Pull request opening behavior, menu bar badge toggle, and default workspace display format.
    case general = "General"
    /// Apple Light, Dark, and System color scheme preference.
    case appearance = "Appearance"
    /// New-PR notification triggers, background polling interval, and snooze controls.
    case notifications = "Notifications"
    /// Keychain-backed GitHub accounts and optional macOS home directory credential discovery.
    case accounts = "Accounts"
    /// List of watched GitHub repositories with add and remove actions.
    case repositories = "Repositories"
    /// Custom PR approval count and reviewer-group quota rules.
    case approvalRules = "Approval Rules"
    /// Pinned custom filter views saved in the workspace sidebar.
    case filters = "Saved Filters"
    /// Application version, zero-dependency overview, and MIT license panel.
    case about = "About"

    /// Stable identifier backed by the section's display title raw value.
    public var id: String { rawValue }
}

/// Settings window (macOS) and modal Settings sheet (iOS/iPadOS).
///
/// Appearance exposes strictly Apple **Light / Dark / System** (default System) —
/// zero custom theme engine or CSS skinning.
public struct WPRSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Shared store whose preferences, accounts, repositories, and saved filters are edited.
    @Bindable public var store: PRStore
    @State private var selectedSection: WPRSettingsSection = .accounts
    @State private var isShowingAddAccount = false
    @State private var isShowingAddRepo = false
    @State private var renamingFilter: SavedFilter?
    @State private var renameDraft: String = ""
    /// Optional dismissal callback rendered as a **Done** button in modal sheet presentations.
    public var onDismiss: (() -> Void)?

    /// Creates the multi-section Settings view.
    ///
    /// - Parameters:
    ///   - store: Central pull request store backing all settings panes.
    ///   - initialSection: Settings category initially highlighted in the sidebar; defaults to `.accounts`.
    ///   - onDismiss: Optional dismissal handler displayed in modal sheet presentations.
    public init(store: PRStore, initialSection: WPRSettingsSection = .accounts, onDismiss: (() -> Void)? = nil) {
        self.store = store
        self._selectedSection = State(initialValue: initialSection)
        self.onDismiss = onDismiss
    }

    /// Split sidebar-and-detail Settings layout hosting all preference panes and add sheets.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        ZStack {
            WPRWindowBackground()

            HStack(spacing: 0) {
                // Settings sidebar
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(WPRSettingsSection.allCases) { section in
                        let isSelected = (selectedSection == section)
                        Button {
                            selectedSection = section
                        } label: {
                            HStack {
                                Text(section.rawValue)
                                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? palette.text : palette.textSecondary)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(isSelected ? palette.accentWash : Color.clear)
                            )
                            .overlay(alignment: .leading) {
                                if isSelected {
                                    Rectangle().fill(palette.accent).frame(width: 2.5)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    if let onDismiss {
                        Button("Done", action: onDismiss)
                            .buttonStyle(WPRGlassButtonStyle())
                    }
                }
                .padding(12)
                .frame(width: 150)
                .background(palette.surface.opacity(0.4))
                .overlay(alignment: .trailing) {
                    Rectangle().fill(palette.line).frame(width: 1)
                }

                // Active settings pane
                Group {
                    switch selectedSection {
                    case .general:
                        generalPane(palette: palette)
                    case .appearance:
                        appearancePane(palette: palette)
                    case .notifications:
                        WPRNotificationsSettingsView(store: store)
                    case .accounts:
                        WPRAccountsSettingsView(store: store) {
                            isShowingAddAccount = true
                        }
                    case .repositories:
                        repositoriesPane(palette: palette)
                    case .approvalRules:
                        WPRApprovalRulesSettingsView(store: store)
                    case .filters:
                        savedFiltersPane(palette: palette)
                    case .about:
                        ScrollView {
                            WPRAboutView()
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 640, minHeight: 430)
        .sheet(isPresented: $isShowingAddAccount) {
            WPRAddAccountSheet(store: store)
        }
        .sheet(isPresented: $isShowingAddRepo) {
            WPRAddRepositorySheet(store: store)
        }
        .alert(
            "Rename Saved Filter",
            isPresented: Binding(
                get: { renamingFilter != nil },
                set: { if !$0 { renamingFilter = nil } }
            )
        ) {
            TextField("Filter name", text: $renameDraft)
            Button("Cancel", role: .cancel) {
                renamingFilter = nil
            }
            Button("Save") {
                if let target = renamingFilter {
                    store.renameSavedFilter(target, to: renameDraft)
                }
                renamingFilter = nil
            }
        } message: {
            Text("Enter a new name for this saved filter.")
        }
    }

    /// Builds the General settings pane for PR open preference, macOS menu bar badge, and workspace format.
    private func generalPane(palette: WPRPalette) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WPRCard {
                    VStack(alignment: .leading, spacing: 12) {
                        WPRSectionLabel("Pull Request Opening & Sync")

                        HStack {
                            Text("Double-click PR action")
                                .font(WPRMetrics.bodyFont)
                                .foregroundStyle(palette.text)
                            Spacer()
                            WPRSegmentedControl(
                                options: PRWebOpenPreference.allCases,
                                selection: Binding(
                                    get: { store.preferences.webOpenPreference },
                                    set: { newValue in
                                        guard store.preferences.webOpenPreference != newValue else { return }
                                        store.preferences.webOpenPreference = newValue
                                        store.persistState()
                                    }
                                )
                            ) { option in
                                Text(option.displayTitle)
                            }
                        }

                        #if os(macOS)
                        Toggle(
                            "Show approval count badge in macOS Menu Bar",
                            isOn: Binding(
                                get: { store.preferences.showMenuBarBadge },
                                set: { newValue in
                                    guard store.preferences.showMenuBarBadge != newValue else { return }
                                    store.preferences.showMenuBarBadge = newValue
                                    store.persistState()
                                }
                            )
                        )
                        .toggleStyle(WPRToggleStyle())
                        .font(WPRMetrics.bodyFont)
                        .foregroundStyle(palette.text)
                        #endif

                        HStack {
                            Text("Default workspace format")
                                .font(WPRMetrics.bodyFont)
                                .foregroundStyle(palette.text)
                            Spacer()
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
                                Text(format.displayTitle)
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    /// Builds the Appearance settings pane exposing standard Apple Light, Dark, and System modes.
    private func appearancePane(palette: WPRPalette) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WPRCard {
                    VStack(alignment: .leading, spacing: 12) {
                        WPRSectionLabel("Appearance")

                        HStack {
                            Text("Color Scheme")
                                .font(WPRMetrics.bodyFont)
                                .foregroundStyle(palette.text)
                            Spacer()
                            WPRSegmentedControl(
                                options: AppearancePreference.allCases,
                                selection: Binding(
                                    get: { store.preferences.appearance },
                                    set: { newValue in
                                        guard store.preferences.appearance != newValue else { return }
                                        store.preferences.appearance = newValue
                                        store.persistState()
                                    }
                                )
                            ) { mode in
                                Text(mode.displayTitle)
                            }
                        }

                        Text("wPRangler uses standard Apple Light, Dark, and System appearance support only (defaults to System). Increase Contrast automatically flattens the ambient wash and strengthens hairlines.")
                            .font(WPRMetrics.captionFont)
                            .foregroundStyle(palette.textDim)
                    }
                }
            }
            .padding(16)
        }
    }

    /// Builds the Repositories settings pane listing watched repositories with add and remove controls.
    private func repositoriesPane(palette: WPRPalette) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WPRCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            WPRSectionLabel("Watched Repositories (\(store.watchedRepositories.count))")
                            Spacer()
                            Button("+ Add Repository…") {
                                isShowingAddRepo = true
                            }
                            .buttonStyle(WPRPrimaryButtonStyle())
                            .disabled(store.allAccounts.isEmpty)
                        }

                        if store.watchedRepositories.isEmpty {
                            Text("No repositories watched yet. Add a repository to populate your approval queues.")
                                .font(WPRMetrics.secondaryFont)
                                .foregroundStyle(palette.textDim)
                        } else {
                            ForEach(store.watchedRepositories) { repo in
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(repo.fullName)
                                            .font(WPRMetrics.monoFont)
                                            .foregroundStyle(palette.secondary)
                                        if let acct = store.allAccounts.first(where: { $0.id == repo.accountID }) {
                                            Text("\(acct.label) (\(acct.host))")
                                                .font(WPRMetrics.captionFont)
                                                .foregroundStyle(palette.textDim)
                                        }
                                    }
                                    Spacer()
                                    Button("Remove") {
                                        store.removeWatchedRepository(repo)
                                    }
                                    .buttonStyle(WPRGlassButtonStyle(isDestructive: true, compact: true))
                                }
                                .padding(8)
                                .background(
                                    RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                                        .fill(palette.surfaceOpaque)
                                )
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }

    /// Builds the Saved Filters settings pane listing pinned filter views with deletion controls.
    private func savedFiltersPane(palette: WPRPalette) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WPRCard {
                    VStack(alignment: .leading, spacing: 10) {
                        WPRSectionLabel("Saved Filter Views (\(store.savedFilters.count))")
                        if store.savedFilters.isEmpty {
                            Text("Configure any combination of labels, @mentions, or team filters in the Filter popover and click Save Filter… to pin it to the sidebar.")
                                .font(WPRMetrics.secondaryFont)
                                .foregroundStyle(palette.textDim)
                        } else {
                            ForEach(store.savedFilters) { saved in
                                HStack {
                                    Text(saved.name)
                                        .font(WPRMetrics.bodySemiboldFont)
                                        .foregroundStyle(palette.text)
                                    Spacer()
                                    Button("Rename") {
                                        renamingFilter = saved
                                        renameDraft = saved.name
                                    }
                                    .buttonStyle(WPRGlassButtonStyle(compact: true))
                                    Button("Delete") {
                                        store.deleteSavedFilter(saved)
                                    }
                                    .buttonStyle(WPRGlassButtonStyle(isDestructive: true, compact: true))
                                }
                                .padding(8)
                                .background(
                                    RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                                        .fill(palette.surfaceOpaque)
                                )
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
    }
}
