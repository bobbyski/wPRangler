// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Compact-width (iPhone & narrow iPad Split View) SwiftUI navigation root following
/// Part Six of the Freebird Style Guide: single column, 44pt touch rows, segmented queue
/// switch, and opaque bottom sheets for filtering, Quick Review, and Embedded Web View.
public struct WPRCompactRootView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    @Bindable public var store: PRStore
    @State private var selectedTab: CompactQueueTab = .needsMe
    @State private var isFilterSheetPresented = false
    @State private var isSettingsPresented = false
    @State private var isAddAccountPresented = false
    @State private var isAddRepoPresented = false
    @State private var isSaveFilterPresented = false
    @State private var quickReviewTarget: PullRequest?
    @State private var activeDetailTab: PRDetailTab = .overview

    public enum CompactQueueTab: String, CaseIterable, Identifiable {
        case needsMe
        case myPRs

        public var id: String { rawValue }
    }

    public init(store: PRStore) {
        self.store = store
    }

    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        let snapshot = store.evaluatedQueues

        NavigationStack {
            ZStack {
                WPRWindowBackground()

                VStack(spacing: 0) {
                    // Segmented Queue Switcher
                    WPRSegmentedControl(
                        options: CompactQueueTab.allCases,
                        selection: $selectedTab
                    ) { tab in
                        Text(
                            tab == .needsMe
                                ? "Needs Me (\(snapshot.needsMyApproval.count))"
                                : "My PRs (\(snapshot.myPRsWaiting.count))"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)

                    WPRFilterBarView(
                        store: store,
                        onSaveFilter: { isSaveFilterPresented = true },
                        onOpenFilterPopover: { isFilterSheetPresented = true }
                    )

                    if store.allAccounts.isEmpty {
                        VStack(spacing: 12) {
                            Spacer()
                            WPRCard {
                                VStack(spacing: 10) {
                                    Text("Add a GitHub Account")
                                        .font(WPRMetrics.headingFont)
                                        .foregroundStyle(palette.text)
                                    Text("Store tokens securely in Apple Keychain or try Demo Mode.")
                                        .font(WPRMetrics.secondaryFont)
                                        .foregroundStyle(palette.textSecondary)
                                        .multilineTextAlignment(.center)
                                    HStack(spacing: 8) {
                                        Button("Demo PRs") { store.loadSampleDemoData() }
                                            .buttonStyle(WPRGlassButtonStyle())
                                        Button("Add Account") { isAddAccountPresented = true }
                                            .buttonStyle(WPRPrimaryButtonStyle())
                                    }
                                }
                                .padding(8)
                            }
                            .padding(16)
                            Spacer()
                        }
                    } else {
                        let visibleItems = selectedTab == .needsMe ? snapshot.needsMyApproval : snapshot.myPRsWaiting
                        List {
                            ForEach(visibleItems) { item in
                                NavigationLink {
                                    ZStack {
                                        WPRWindowBackground()
                                        WPRPRDetailView(
                                            store: store,
                                            evaluated: item,
                                            activeTab: $activeDetailTab,
                                            onOpenInBrowser: { WPRPlatformBridge.openInDefaultBrowser($0) }
                                        )
                                    }
                                } label: {
                                    compactRow(item, palette: palette)
                                }
                                .listRowBackground(palette.surfaceOpaque)
                                .swipeActions(edge: .trailing) {
                                    Button("Review") {
                                        quickReviewTarget = item.pullRequest
                                    }
                                    .tint(palette.accentFill)
                                }
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                        .background(palette.surfaceOpaque)
                        .refreshable {
                            await store.syncAll()
                        }
                    }
                }
            }
            .navigationTitle("wPRangler")
            .toolbar {
                ToolbarItemGroup(placement: .automatic) {
                    Button {
                        isFilterSheetPresented = true
                    } label: {
                        Image(systemName: "line.3.horizontal.decrease.circle")
                            .foregroundStyle(palette.accent)
                    }
                    .accessibilityLabel("Filters")

                    Button {
                        isSettingsPresented = true
                    } label: {
                        Image(systemName: "gearshape")
                            .foregroundStyle(palette.accent)
                    }
                    .accessibilityLabel("Settings")
                }
            }
        }
        .sheet(isPresented: $isFilterSheetPresented) {
            WPRFilterPopoverView(
                store: store,
                onSaveFilter: {
                    isFilterSheetPresented = false
                    isSaveFilterPresented = true
                },
                onDismiss: { isFilterSheetPresented = false }
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $isSettingsPresented) {
            WPRSettingsView(store: store, onDismiss: { isSettingsPresented = false })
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
        .sheet(item: $quickReviewTarget) { pr in
            ZStack {
                WPRWindowBackground()
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("#\(pr.number) · \(pr.title)")
                            .font(WPRMetrics.headingFont)
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                        Spacer()
                        Button("Done") { quickReviewTarget = nil }
                            .buttonStyle(WPRGlassButtonStyle(compact: true))
                    }
                    WPRQuickReviewView(store: store, pullRequest: pr) {
                        quickReviewTarget = nil
                    }
                    Spacer()
                }
                .padding(16)
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func compactRow(_ item: EvaluatedPullRequest, palette: WPRPalette) -> some View {
        let pr = item.pullRequest
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("#\(pr.number)")
                    .font(WPRMetrics.monoFont)
                    .foregroundStyle(palette.secondary)
                Spacer()
                PRFormattingHelpers.ciChip(for: pr)
            }
            Text(pr.title)
                .font(WPRMetrics.bodySemiboldFont)
                .foregroundStyle(palette.text)
                .lineLimit(2)
            HStack(spacing: 6) {
                Text("\(pr.repositoryFullName) · @\(pr.authorLogin)")
                    .font(WPRMetrics.monoSmallFont)
                    .foregroundStyle(palette.textDim)
                    .lineLimit(1)
                Spacer()
                if item.involvement.isDirectlyRequested {
                    WPRChip("Direct", tone: .ember)
                } else if let team = item.involvement.matchedTeams.first {
                    WPRChip(team.displayHandle, tone: .violet, monospaced: true)
                }
            }
        }
        .padding(.vertical, 6)
        .frame(minHeight: 44)
    }
}
