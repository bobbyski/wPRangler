// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Opaque multi-axis filter popover exposing all 7 composable filtering dimensions
/// (triggers, labels, teams, repos, accounts, PR state, CI checks, and staleness).
///
/// Honors Freebird's two-layer translucency budget by sitting on `surfaceOpaque`.
public struct WPRFilterPopoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    @Bindable public var store: PRStore
    public var onSaveFilter: () -> Void
    public var onDismiss: (() -> Void)?

    public init(
        store: PRStore,
        onSaveFilter: @escaping () -> Void,
        onDismiss: (() -> Void)? = nil
    ) {
        self.store = store
        self.onSaveFilter = onSaveFilter
        self.onDismiss = onDismiss
    }

    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Filter Pull Requests")
                        .font(WPRMetrics.headingFont)
                        .foregroundStyle(palette.text)
                    Text("Matching \(store.evaluatedQueues.allMatching.count) pull request(s) across \(store.allAccounts.filter(\.isEnabled).count) account(s)")
                        .font(WPRMetrics.captionFont)
                        .foregroundStyle(palette.textDim)
                }
                Spacer()
                Button("Save Filter…", action: onSaveFilter)
                    .buttonStyle(WPRGlassButtonStyle(compact: true))
                Button("Reset to Default") {
                    store.resetFiltersToDefault()
                }
                .buttonStyle(WPRPrimaryButtonStyle())
            }

            Divider().overlay(palette.lineStrong)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // 1. Request & Mention Triggers
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            WPRSectionLabel("Request & Mention Triggers")
                            Spacer()
                            WPRSegmentedControl(
                                options: FilterCombinator.allCases,
                                selection: $store.filterSpec.triggerCombinator
                            ) { mode in
                                Text(mode.displayTitle)
                            }
                        }

                        ForEach(PRTriggerFilter.allCases) { trigger in
                            let isOn = store.filterSpec.triggers.contains(trigger)
                            Button {
                                if isOn {
                                    store.filterSpec.triggers.remove(trigger)
                                } else {
                                    store.filterSpec.triggers.insert(trigger)
                                    if store.filterSpec.queueMode == .dualQueues {
                                        store.filterSpec.queueMode = .allOpen
                                    }
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: isOn ? "checkmark.square.fill" : "square")
                                        .foregroundStyle(isOn ? palette.accentFill : palette.textDim)
                                    Text(trigger.displayTitle)
                                        .font(WPRMetrics.bodyFont)
                                        .foregroundStyle(palette.text)
                                    Spacer()
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Divider().overlay(palette.line)

                    // 2. Labels (Multi-Select)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            WPRSectionLabel("Labels (Multi-Select)")
                            Spacer()
                            WPRSegmentedControl(
                                options: FilterCombinator.allCases,
                                selection: $store.filterSpec.labelCombinator
                            ) { mode in
                                Text(mode.displayTitle)
                            }
                        }

                        if store.availableLabels.isEmpty {
                            Text("Sync repositories to populate available labels.")
                                .font(WPRMetrics.captionFont)
                                .foregroundStyle(palette.textDim)
                        } else {
                            FlowChipLayout(spacing: 6) {
                                ForEach(store.availableLabels, id: \.self) { label in
                                    let lowered = label.lowercased()
                                    let isIncluded = store.filterSpec.includedLabels.contains(lowered)
                                    Button {
                                        if isIncluded {
                                            store.filterSpec.includedLabels.remove(lowered)
                                        } else {
                                            store.filterSpec.excludedLabels.remove(lowered)
                                            store.filterSpec.includedLabels.insert(lowered)
                                        }
                                    } label: {
                                        WPRChip(
                                            isIncluded ? "✓ \(label)" : label,
                                            tone: isIncluded ? .ember : .neutral
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    // 3. Resolved Teams
                    if !store.teamMemberships.isEmpty {
                        Divider().overlay(palette.line)
                        VStack(alignment: .leading, spacing: 8) {
                            WPRSectionLabel("My Resolved Teams (\(store.teamMemberships.count))")
                            FlowChipLayout(spacing: 6) {
                                ForEach(store.teamMemberships) { team in
                                    let isSelected = store.filterSpec.selectedTeamKeys.contains(team.normalizedKey)
                                    Button {
                                        if isSelected {
                                            store.filterSpec.selectedTeamKeys.remove(team.normalizedKey)
                                        } else {
                                            store.filterSpec.selectedTeamKeys.insert(team.normalizedKey)
                                            store.filterSpec.triggers.insert(.requestingMyTeams)
                                            store.filterSpec.queueMode = .allOpen
                                        }
                                    } label: {
                                        WPRChip(
                                            isSelected ? "✓ \(team.displayHandle)" : team.displayHandle,
                                            tone: isSelected ? .violet : .neutral,
                                            monospaced: true
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    Divider().overlay(palette.line)

                    // 4. State, Checks & Staleness
                    VStack(alignment: .leading, spacing: 10) {
                        WPRSectionLabel("State, CI Checks & Age")

                        HStack {
                            Text("PR State")
                                .font(WPRMetrics.secondaryFont)
                                .foregroundStyle(palette.textSecondary)
                            Spacer()
                            WPRSegmentedControl(
                                options: [PRStateFilter.includeDrafts, .openOnly, .draftsOnly, .closedOnly],
                                selection: $store.filterSpec.stateFilter
                            ) { state in
                                Text(state.shortTitle)
                            }
                        }

                        HStack {
                            Text("CI Status")
                                .font(WPRMetrics.secondaryFont)
                                .foregroundStyle(palette.textSecondary)
                            Spacer()
                            WPRSegmentedControl(
                                options: CIFilterOption.allCases,
                                selection: $store.filterSpec.ciFilter
                            ) { option in
                                Text(option.shortTitle)
                            }
                        }

                        HStack {
                            Text("Stale Threshold")
                                .font(WPRMetrics.secondaryFont)
                                .foregroundStyle(palette.textSecondary)
                            Spacer()
                            HStack(spacing: 6) {
                                ForEach([nil, 3, 5, 14] as [Int?], id: \.self) { days in
                                    let active = store.filterSpec.staleAfterDays == days
                                    Button(days == nil ? "Any" : "> \(days!)d") {
                                        store.filterSpec.staleAfterDays = days
                                    }
                                    .buttonStyle(WPRGlassButtonStyle(compact: true))
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(active ? palette.accent : Color.clear, lineWidth: 1.5)
                                    )
                                }
                            }
                        }
                    }
                }
            }

            if let onDismiss {
                HStack {
                    Spacer()
                    Button("Done", action: onDismiss)
                        .buttonStyle(WPRGlassButtonStyle())
                }
            }
        }
        .padding(14)
        .frame(minWidth: 420, maxWidth: 520, minHeight: 380, maxHeight: 540)
        .background(palette.surfaceOpaque)
    }
}

/// Pure SwiftUI wrapping flow layout for label and team filter chips (Apple `Layout` protocol, zero dependencies).
public struct FlowChipLayout: Layout {
    public var spacing: CGFloat

    public init(spacing: CGFloat = 6) {
        self.spacing = spacing
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 400
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > maxWidth && x > 0 {
                x = 0
                y += lineHeight + spacing
                lineHeight = 0
            }
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: maxWidth, height: y + lineHeight)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX && x > bounds.minX {
                x = bounds.minX
                y += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
