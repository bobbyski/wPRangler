// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Navigation sidebar unifying Default Queues, Smart Filters, Saved Filters, and
/// Watched Repositories grouped by GitHub account over the ambient Freebird wash.
public struct WPRSidebarView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Shared pull request store read for queue counts, filters, accounts, and repositories.
    @Bindable public var store: PRStore
    /// Action invoked when the user taps the footer button to add a watched repository.
    public var onAddRepo: () -> Void
    /// Action invoked when the user taps the footer settings button.
    public var onOpenSettings: () -> Void

    @State private var renamingFilter: SavedFilter?
    @State private var renameDraft: String = ""

    /// Creates the navigation sidebar view.
    ///
    /// - Parameters:
    ///   - store: The shared ``PRStore`` supplying queues, saved filters, accounts, and repositories.
    ///   - onAddRepo: Callback triggered to present the add-repository flow.
    ///   - onOpenSettings: Callback triggered to open application settings.
    public init(
        store: PRStore,
        onAddRepo: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.store = store
        self.onAddRepo = onAddRepo
        self.onOpenSettings = onOpenSettings
    }

    /// Renders the scrollable sidebar sections and quick-action footer.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        let baseline = store.baselineQueues

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Section 1: Default Queues
                VStack(alignment: .leading, spacing: 2) {
                    WPRSectionLabel("Default Queues")
                        .padding(.horizontal, 8)
                        .padding(.bottom, 3)

                    sidebarRow(
                        title: "Dual Queues",
                        count: baseline.needsMyApproval.count + baseline.myPRsWaiting.count,
                        dotColor: nil,
                        isSelected: store.filterSpec == .default,
                        palette: palette
                    ) {
                        store.filterSpec = .default
                    }

                    sidebarRow(
                        title: "Needs My Approval",
                        count: baseline.needsMyApproval.count,
                        dotColor: palette.accentFill,
                        isSelected: store.filterSpec.queueMode == .needsMyApproval && store.filterSpec.triggers.isEmpty && store.filterSpec.repositoryIDs.isEmpty,
                        palette: palette
                    ) {
                        var next = FilterSpec.default
                        next.queueMode = .needsMyApproval
                        store.filterSpec = next
                    }

                    sidebarRow(
                        title: "My PRs Waiting",
                        count: baseline.myPRsWaiting.count,
                        dotColor: palette.info,
                        isSelected: store.filterSpec.queueMode == .myPRsWaiting && store.filterSpec.repositoryIDs.isEmpty,
                        palette: palette
                    ) {
                        var next = FilterSpec.default
                        next.queueMode = .myPRsWaiting
                        store.filterSpec = next
                    }

                    sidebarRow(
                        title: "All Open PRs",
                        count: store.pullRequests.filter { $0.state == .open }.count,
                        dotColor: nil,
                        isSelected: store.filterSpec.queueMode == .allOpen && store.filterSpec.triggers.isEmpty && store.filterSpec.repositoryIDs.isEmpty,
                        palette: palette
                    ) {
                        var next = FilterSpec.default
                        next.queueMode = .allOpen
                        store.filterSpec = next
                    }
                }

                // Section 2: Smart Filters (mentions, requesting me, teams)
                VStack(alignment: .leading, spacing: 2) {
                    WPRSectionLabel("Smart Filters")
                        .padding(.horizontal, 8)
                        .padding(.bottom, 3)

                    smartTriggerRow(
                        title: "@mentions Me",
                        trigger: .mentionsMe,
                        dotColor: palette.secondary,
                        palette: palette
                    )
                    smartTriggerRow(
                        title: "Requesting Me",
                        trigger: .requestingMe,
                        dotColor: palette.accent,
                        palette: palette
                    )
                    smartTriggerRow(
                        title: "My Teams",
                        trigger: .requestingMyTeams,
                        dotColor: palette.warn,
                        palette: palette
                    )
                }

                // Section 3: Saved Filters (if any)
                if !store.savedFilters.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        WPRSectionLabel("Saved Filters")
                            .padding(.horizontal, 8)
                            .padding(.bottom, 3)

                        ForEach(store.savedFilters) { saved in
                            sidebarRow(
                                title: saved.name,
                                count: nil,
                                dotColor: palette.secondary,
                                isSelected: store.filterSpec == saved.spec,
                                palette: palette
                            ) {
                                store.filterSpec = saved.spec
                            }
                            .contextMenu {
                                Button("Rename Saved Filter…") {
                                    renamingFilter = saved
                                    renameDraft = saved.name
                                }
                                Divider()
                                Button("Delete Saved Filter", role: .destructive) {
                                    store.deleteSavedFilter(saved)
                                }
                            }
                        }
                    }
                }

                // Section 4: Repositories grouped by GitHub account
                ForEach(store.allAccounts) { account in
                    let accountRepos = store.watchedRepositories.filter { $0.accountID == account.id }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            WPRSectionLabel("\(account.label) · \(account.host)")
                                .lineLimit(1)
                            if account.source.isDotfileDiscovered {
                                WPRChip("Dotfile", tone: .violet)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 3)

                        if accountRepos.isEmpty {
                            Text("No watched repos yet")
                                .font(WPRMetrics.captionFont)
                                .foregroundStyle(palette.textDim)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                        } else {
                            ForEach(accountRepos) { repo in
                                let repoPRCount = store.pullRequests.filter {
                                    $0.repositoryID == repo.id && $0.state == .open
                                }.count
                                sidebarRow(
                                    title: repo.fullName,
                                    count: repoPRCount,
                                    dotColor: nil,
                                    isSelected: store.filterSpec.repositoryIDs == [repo.id],
                                    palette: palette
                                ) {
                                    var next = FilterSpec.default
                                    next.queueMode = .dualQueues
                                    next.repositoryIDs = [repo.id]
                                    store.filterSpec = next
                                }
                                .contextMenu {
                                    Button("Remove Repository", role: .destructive) {
                                        store.removeWatchedRepository(repo)
                                    }
                                }
                            }
                        }
                    }
                }

                // Quick footer actions
                HStack(spacing: 6) {
                    Button(action: onAddRepo) {
                        Label("Add Repo", systemImage: "plus")
                    }
                    .buttonStyle(WPRGlassButtonStyle(compact: true))

                    Button(action: onOpenSettings) {
                        Image(systemName: "gearshape")
                    }
                    .buttonStyle(WPRGlassButtonStyle(compact: true))
                    .accessibilityLabel("Settings")
                }
                .padding(.horizontal, 8)
                .padding(.top, 4)
            }
            .padding(10)
        }
        .background(palette.surface.opacity(0.45))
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

    /// Builds a smart-filter sidebar row that filters all open PRs by a single trigger.
    private func smartTriggerRow(
        title: String,
        trigger: PRTriggerFilter,
        dotColor: Color,
        palette: WPRPalette
    ) -> some View {
        let count = countForTrigger(trigger)
        let isSelected = store.filterSpec.triggers == [trigger] && store.filterSpec.queueMode == .allOpen
        return sidebarRow(
            title: title,
            count: count,
            dotColor: dotColor,
            isSelected: isSelected,
            palette: palette
        ) {
            var next = FilterSpec.default
            next.queueMode = .allOpen
            next.triggers = [trigger]
            store.filterSpec = next
        }
    }

    /// Counts open pull requests matching the specified trigger filter across all accounts.
    private func countForTrigger(_ trigger: PRTriggerFilter) -> Int {
        var spec = FilterSpec.default
        spec.queueMode = .allOpen
        spec.triggers = [trigger]
        return PRFilterEngine().evaluate(
            pullRequests: store.pullRequests,
            accounts: store.allAccounts,
            teamMemberships: store.teamMemberships,
            spec: spec
        ).allMatching.count
    }

    /// Renders an interactive sidebar row with optional color dot, badge count, and ember selection spine.
    private func sidebarRow(
        title: String,
        count: Int?,
        dotColor: Color?,
        isSelected: Bool,
        palette: WPRPalette,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let dotColor {
                    Circle()
                        .fill(dotColor)
                        .frame(width: 7, height: 7)
                }
                Text(title)
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? palette.text : palette.textSecondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let count {
                    Text(verbatim: "\(count)")
                        .font(WPRMetrics.monoSmallFont)
                        .foregroundStyle(palette.textDim)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? palette.accentWash : Color.clear)
            )
            .overlay(alignment: .leading) {
                if isSelected {
                    Rectangle()
                        .fill(palette.accent)
                        .frame(width: 2.5)
                        .clipShape(RoundedRectangle(cornerRadius: 1.5))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
