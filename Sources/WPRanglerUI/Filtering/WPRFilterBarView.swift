// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Displays active composable filter chips above the workspace with one-click removal,
/// Save Filter, and Reset to Default actions.
public struct WPRFilterBarView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    @Bindable public var store: PRStore
    public var onSaveFilter: () -> Void
    public var onOpenFilterPopover: () -> Void

    public init(
        store: PRStore,
        onSaveFilter: @escaping () -> Void,
        onOpenFilterPopover: @escaping () -> Void
    ) {
        self.store = store
        self.onSaveFilter = onSaveFilter
        self.onOpenFilterPopover = onOpenFilterPopover
    }

    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        if store.filterSpec.hasActiveFacets {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    WPRSectionLabel("Active")

                    if store.filterSpec.queueMode != .dualQueues {
                        removableChip(
                            "Queue: \(store.filterSpec.queueMode.displayTitle)",
                            tone: .ember
                        ) {
                            store.filterSpec.queueMode = .dualQueues
                        }
                    }

                    ForEach(Array(store.filterSpec.triggers).sorted(by: { $0.rawValue < $1.rawValue }), id: \.self) { trigger in
                        removableChip(trigger.shortChipLabel, tone: .violet) {
                            store.filterSpec.triggers.remove(trigger)
                        }
                    }

                    ForEach(Array(store.filterSpec.includedLabels).sorted(), id: \.self) { label in
                        removableChip("Label: \(label)", tone: .bad) {
                            store.filterSpec.includedLabels.remove(label)
                        }
                    }

                    ForEach(Array(store.filterSpec.excludedLabels).sorted(), id: \.self) { label in
                        removableChip("-Label: \(label)", tone: .neutral) {
                            store.filterSpec.excludedLabels.remove(label)
                        }
                    }

                    ForEach(Array(store.filterSpec.selectedTeamKeys).sorted(), id: \.self) { team in
                        removableChip("Team: \(team)", tone: .violet) {
                            store.filterSpec.selectedTeamKeys.remove(team)
                        }
                    }

                    if store.filterSpec.ciFilter != .any {
                        removableChip("CI: \(store.filterSpec.ciFilter.shortTitle)", tone: .ok) {
                            store.filterSpec.ciFilter = .any
                        }
                    }

                    if store.filterSpec.stateFilter != .includeDrafts {
                        removableChip("State: \(store.filterSpec.stateFilter.shortTitle)", tone: .info) {
                            store.filterSpec.stateFilter = .includeDrafts
                        }
                    }

                    if let stale = store.filterSpec.staleAfterDays {
                        removableChip("Stale > \(stale)d", tone: .warn) {
                            store.filterSpec.staleAfterDays = nil
                        }
                    }

                    if !store.filterSpec.repositoryIDs.isEmpty {
                        removableChip("\(store.filterSpec.repositoryIDs.count) repo(s)", tone: .violet) {
                            store.filterSpec.repositoryIDs.removeAll()
                        }
                    }

                    if !store.filterSpec.searchText.isEmpty {
                        removableChip("\"\(store.filterSpec.searchText)\"", tone: .neutral) {
                            store.filterSpec.searchText = ""
                        }
                    }

                    Button("+ Facet", action: onOpenFilterPopover)
                        .buttonStyle(WPRGlassButtonStyle(compact: true))

                    Button("Save Filter…", action: onSaveFilter)
                        .buttonStyle(WPRGlassButtonStyle(compact: true))

                    Button("Reset") {
                        store.resetFiltersToDefault()
                    }
                    .buttonStyle(WPRGlassButtonStyle(isDestructive: true, compact: true))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .background(palette.surfaceSunken)
            .overlay(alignment: .bottom) {
                Rectangle().fill(palette.lineStrong).frame(height: 1)
            }
        }
    }

    private func removableChip(
        _ title: String,
        tone: WPRChipTone,
        onRemove: @escaping () -> Void
    ) -> some View {
        Button(action: onRemove) {
            WPRChip("\(title) ×", tone: tone)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove filter \(title)")
    }
}
