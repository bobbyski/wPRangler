// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Central pull request workspace rendering the two default approval queues behind
/// independent open-by-default disclosure triangles in either **List** or **Grid** format,
/// anchored with a persistent contextual bottom action bar and 22pt status bar.
public struct WPRWorkspaceView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    @Bindable public var store: PRStore
    public var onSaveFilter: () -> Void
    public var onOpenFilterPopover: () -> Void
    public var onOpenQuickReview: (PullRequest) -> Void
    public var onOpenEmbeddedWeb: (PullRequest) -> Void
    public var onOpenInBrowser: (PullRequest) -> Void
    public var onAddAccount: () -> Void
    public var onAddRepo: () -> Void

    public init(
        store: PRStore,
        onSaveFilter: @escaping () -> Void,
        onOpenFilterPopover: @escaping () -> Void,
        onOpenQuickReview: @escaping (PullRequest) -> Void,
        onOpenEmbeddedWeb: @escaping (PullRequest) -> Void,
        onOpenInBrowser: @escaping (PullRequest) -> Void,
        onAddAccount: @escaping () -> Void,
        onAddRepo: @escaping () -> Void
    ) {
        self.store = store
        self.onSaveFilter = onSaveFilter
        self.onOpenFilterPopover = onOpenFilterPopover
        self.onOpenQuickReview = onOpenQuickReview
        self.onOpenEmbeddedWeb = onOpenEmbeddedWeb
        self.onOpenInBrowser = onOpenInBrowser
        self.onAddAccount = onAddAccount
        self.onAddRepo = onAddRepo
    }

    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        let snapshot = store.evaluatedQueues

        VStack(spacing: 0) {
            // Optional active filter token strip
            WPRFilterBarView(
                store: store,
                onSaveFilter: onSaveFilter,
                onOpenFilterPopover: onOpenFilterPopover
            )

            // Error notice row (Freebird Section 24 notice style)
            if let errorMessage = store.lastErrorMessage {
                HStack(spacing: 8) {
                    Circle().fill(palette.bad).frame(width: 7, height: 7)
                    Text(errorMessage)
                        .font(WPRMetrics.secondaryFont)
                        .foregroundStyle(palette.text)
                        .lineLimit(2)
                    Spacer()
                    Button("Dismiss") {
                        store.lastErrorMessage = nil
                    }
                    .buttonStyle(WPRGlassButtonStyle(compact: true))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(palette.badWash)
                .overlay(alignment: .leading) {
                    Rectangle().fill(palette.bad).frame(width: 2.5)
                }
                .overlay(alignment: .bottom) {
                    Rectangle().fill(palette.lineStrong).frame(height: 1)
                }
            }

            // Main flat opaque workspace or empty onboarding state
            if store.allAccounts.isEmpty {
                emptyOnboardingView(
                    icon: "person.badge.key",
                    title: "Add a GitHub Account to Begin",
                    subtitle: "Connect github.com or GitHub Enterprise Server via Apple Keychain — or load sample PRs to explore the workspace.",
                    primaryLabel: "Add Account…",
                    primaryAction: onAddAccount,
                    secondaryLabel: "Load Demo PRs",
                    secondaryAction: { store.loadSampleDemoData() },
                    palette: palette
                )
            } else if store.watchedRepositories.isEmpty {
                emptyOnboardingView(
                    icon: "tray.full",
                    title: "No Watched Repositories Yet",
                    subtitle: "Add repositories from your connected GitHub accounts to populate your dual approval queues.",
                    primaryLabel: "Add Repository…",
                    primaryAction: onAddRepo,
                    secondaryLabel: "Load Demo PRs",
                    secondaryAction: { store.loadSampleDemoData() },
                    palette: palette
                )
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        switch store.filterSpec.queueMode {
                        case .dualQueues:
                            // Default Set 1: PRs Needing My Approval (open by default)
                            WPRQueueDisclosureHeader(
                                title: "PRs Needing My Approval",
                                subtitle: "\(snapshot.needsMyApproval.count) open across \(store.watchedRepositories.count) repos",
                                badgeText: "Default Set 1",
                                badgeTone: .ember,
                                isExpanded: $store.isNeedsApprovalExpanded
                            )

                            if store.isNeedsApprovalExpanded {
                                queueContent(
                                    items: snapshot.needsMyApproval,
                                    showApprovalProgress: false
                                )
                            }

                            // Default Set 2: My PRs Waiting for Approval (open by default)
                            WPRQueueDisclosureHeader(
                                title: "My PRs Waiting for Approval",
                                subtitle: "\(snapshot.myPRsWaiting.count) open authored by you",
                                badgeText: "Default Set 2",
                                badgeTone: .info,
                                isExpanded: $store.isMyPRsWaitingExpanded
                            )

                            if store.isMyPRsWaitingExpanded {
                                queueContent(
                                    items: snapshot.myPRsWaiting,
                                    showApprovalProgress: true
                                )
                            }

                        case .needsMyApproval:
                            WPRQueueDisclosureHeader(
                                title: "PRs Needing My Approval",
                                subtitle: "\(snapshot.needsMyApproval.count) matching",
                                badgeText: "Needs Review",
                                badgeTone: .ember,
                                isExpanded: $store.isNeedsApprovalExpanded
                            )
                            if store.isNeedsApprovalExpanded {
                                queueContent(
                                    items: snapshot.needsMyApproval,
                                    showApprovalProgress: false
                                )
                            }

                        case .myPRsWaiting:
                            WPRQueueDisclosureHeader(
                                title: "My PRs Waiting for Approval",
                                subtitle: "\(snapshot.myPRsWaiting.count) matching",
                                badgeText: "My PRs",
                                badgeTone: .info,
                                isExpanded: $store.isMyPRsWaitingExpanded
                            )
                            if store.isMyPRsWaitingExpanded {
                                queueContent(
                                    items: snapshot.myPRsWaiting,
                                    showApprovalProgress: true
                                )
                            }

                        case .allOpen:
                            queueContent(
                                items: snapshot.allMatching,
                                showApprovalProgress: false
                            )
                        }
                    }
                }
                .background(palette.surfaceOpaque)
            }

            // Bottom contextual action strip (Freebird Section 12 — actions visible, never context-menu only)
            if let selected = store.selectedPR?.pullRequest {
                HStack(spacing: 8) {
                    Text("#\(selected.number)")
                        .font(WPRMetrics.monoFont)
                        .foregroundStyle(palette.secondary)
                    Text(selected.title)
                        .font(WPRMetrics.bodySemiboldFont)
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    Spacer()

                    Button("Quick Review") {
                        onOpenQuickReview(selected)
                    }
                    .buttonStyle(WPRGlassButtonStyle(compact: true))

                    Button("Embedded Web") {
                        onOpenEmbeddedWeb(selected)
                    }
                    .buttonStyle(WPRGlassButtonStyle(compact: true))

                    Button("Open in Browser ↗") {
                        onOpenInBrowser(selected)
                    }
                    .buttonStyle(WPRGlassButtonStyle(compact: true))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(palette.surfaceSunken)
                .overlay(alignment: .top) {
                    Rectangle().fill(palette.lineStrong).frame(height: 1)
                }
            }

            // 22pt Freebird Status Bar
            statusBar(palette: palette)
        }
    }

    @ViewBuilder
    private func queueContent(
        items: [EvaluatedPullRequest],
        showApprovalProgress: Bool
    ) -> some View {
        switch store.preferences.displayFormat {
        case .list:
            WPRPRListView(
                items: items,
                selectedPRID: $store.selectedPRID,
                showApprovalProgress: showApprovalProgress,
                onDoubleClick: handleDoubleClick
            )
        case .grid:
            WPRPRGridView(
                items: items,
                selectedPRID: $store.selectedPRID,
                showApprovalProgress: showApprovalProgress,
                onDoubleClick: handleDoubleClick
            )
        }
    }

    private func handleDoubleClick(_ pr: PullRequest) {
        switch store.preferences.webOpenPreference {
        case .embeddedWebView:
            onOpenEmbeddedWeb(pr)
        case .defaultBrowser:
            onOpenInBrowser(pr)
        }
    }

    private func statusBar(palette: WPRPalette) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 5) {
                Circle()
                    .fill(store.isSyncing ? palette.warn : palette.ok)
                    .frame(width: 6, height: 6)
                Text(store.statusMessage)
                if let lastSyncedAt = store.lastSyncedAt {
                    Text("· \(PRFormattingHelpers.shortRelativeAge(from: lastSyncedAt))")
                }
                Text("· \(store.allAccounts.filter(\.isEnabled).count) accounts · \(store.watchedRepositories.count) repos")
            }
            .font(WPRMetrics.captionFont)
            .foregroundStyle(palette.textDim)
            .lineLimit(1)

            Spacer()

            if store.isDemoMode {
                Button("Exit Demo") {
                    store.exitDemoMode()
                }
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.secondary)
            }

            let needs = store.baselineQueues.needsMyApproval.count
            let mine = store.baselineQueues.myPRsWaiting.count
            Text("\(needs) awaiting your review · \(mine) of yours waiting")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(palette.accent)
        }
        .padding(.horizontal, 12)
        .frame(height: 24)
        .background(palette.bar)
        .overlay(alignment: .top) {
            Rectangle().fill(palette.line).frame(height: 1)
        }
    }

    private func emptyOnboardingView(
        icon: String,
        title: String,
        subtitle: String,
        primaryLabel: String,
        primaryAction: @escaping () -> Void,
        secondaryLabel: String,
        secondaryAction: @escaping () -> Void,
        palette: WPRPalette
    ) -> some View {
        VStack(spacing: 12) {
            Spacer()
            WPRCard {
                VStack(spacing: 10) {
                    Image(systemName: icon)
                        .font(.system(size: 28, weight: .regular))
                        .foregroundStyle(palette.textDim)
                    Text(title)
                        .font(WPRMetrics.headingFont)
                        .foregroundStyle(palette.text)
                    Text(subtitle)
                        .font(WPRMetrics.secondaryFont)
                        .foregroundStyle(palette.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)
                    HStack(spacing: 10) {
                        Button(secondaryLabel, action: secondaryAction)
                            .buttonStyle(WPRGlassButtonStyle())
                        Button(primaryLabel, action: primaryAction)
                            .buttonStyle(WPRPrimaryButtonStyle())
                    }
                    .padding(.top, 4)
                }
                .padding(16)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
