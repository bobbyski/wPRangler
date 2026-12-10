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

    /// Shared store whose `filterSpec`, available labels, and team memberships back the controls.
    @Bindable public var store: PRStore
    /// Callback invoked when the user clicks **Save Filter…** to bookmark the current filter spec.
    public var onSaveFilter: () -> Void
    /// Optional callback rendered as a **Done** button to dismiss the popover or sheet.
    public var onDismiss: (() -> Void)?

    @State private var userFilterInput: String = ""

    /// Creates a multi-axis filter popover view.
    ///
    /// - Parameters:
    ///   - store: Central pull request store providing live counts and filter state.
    ///   - onSaveFilter: Action triggered when saving the current filter specification.
    ///   - onDismiss: Optional dismissal handler shown as a footer **Done** button.
    public init(
        store: PRStore,
        onSaveFilter: @escaping () -> Void,
        onDismiss: (() -> Void)? = nil
    ) {
        self.store = store
        self.onSaveFilter = onSaveFilter
        self.onDismiss = onDismiss
    }

    /// Opaque popover layout containing triggers, labels, teams, state, CI status, and staleness controls.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        VStack(alignment: .leading, spacing: 12) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Filter Pull Requests")
                        .font(WPRMetrics.headingFont)
                        .foregroundStyle(palette.text)
                    Text(verbatim: "Matching \(store.evaluatedQueues.allMatching.count) pull request(s) across \(store.allAccounts.filter(\.isEnabled).count) account(s)")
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

                    // 2. Labels (Include / Exclude)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            WPRSectionLabel("Labels (Click: Include → Exclude)")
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
                                    let isExcluded = store.filterSpec.excludedLabels.contains(lowered)
                                    Button {
                                        if isIncluded {
                                            store.filterSpec.includedLabels.remove(lowered)
                                            store.filterSpec.excludedLabels.insert(lowered)
                                        } else if isExcluded {
                                            store.filterSpec.excludedLabels.remove(lowered)
                                        } else {
                                            store.filterSpec.includedLabels.insert(lowered)
                                        }
                                    } label: {
                                        WPRChip(
                                            isIncluded ? "✓ \(label)" : (isExcluded ? "− \(label)" : label),
                                            tone: isIncluded ? .ember : (isExcluded ? .bad : .neutral)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    Divider().overlay(palette.line)

                    // 2b. Users / Authors (Include / Exclude)
                    VStack(alignment: .leading, spacing: 8) {
                        WPRSectionLabel("Users / Authors (Click: Include → Exclude)")

                        HStack(spacing: 6) {
                            TextField("Add @username or bot…", text: $userFilterInput)
                                .textFieldStyle(.plain)
                                .font(WPRMetrics.monoSmallFont)
                                .foregroundStyle(palette.text)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                                        .fill(palette.field)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                                        .strokeBorder(palette.lineStrong, lineWidth: 1)
                                        .allowsHitTesting(false)
                                )

                            Button("+ Include") {
                                addManualUser(exclude: false)
                            }
                            .buttonStyle(WPRGlassButtonStyle(compact: true))
                            .disabled(normalizedInputUser.isEmpty)

                            Button("− Exclude") {
                                addManualUser(exclude: true)
                            }
                            .buttonStyle(WPRGlassButtonStyle(isDestructive: true, compact: true))
                            .disabled(normalizedInputUser.isEmpty)
                        }

                        let allCandidateUsers = mergedCandidateUsers()
                        if allCandidateUsers.isEmpty {
                            Text("Sync repositories or enter a username above to include/exclude PR authors.")
                                .font(WPRMetrics.captionFont)
                                .foregroundStyle(palette.textDim)
                        } else {
                            FlowChipLayout(spacing: 6) {
                                ForEach(allCandidateUsers, id: \.self) { user in
                                    let lowered = user.lowercased()
                                    let isIncluded = store.filterSpec.includedUsers.contains(lowered)
                                    let isExcluded = store.filterSpec.excludedUsers.contains(lowered)
                                    Button {
                                        if isIncluded {
                                            store.filterSpec.includedUsers.remove(lowered)
                                            store.filterSpec.excludedUsers.insert(lowered)
                                        } else if isExcluded {
                                            store.filterSpec.excludedUsers.remove(lowered)
                                        } else {
                                            store.filterSpec.includedUsers.insert(lowered)
                                        }
                                    } label: {
                                        WPRChip(
                                            isIncluded ? "✓ @\(user)" : (isExcluded ? "− @\(user)" : "@\(user)"),
                                            tone: isIncluded ? .info : (isExcluded ? .bad : .neutral),
                                            monospaced: true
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
        .frame(minWidth: 440, maxWidth: 540, minHeight: 420, maxHeight: 580)
        .background(palette.surfaceOpaque)
    }

    /// Lowercased username stripped of whitespace and any leading `@` from the manual input field.
    private var normalizedInputUser: String {
        var trimmed = userFilterInput.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix("@") {
            trimmed.removeFirst()
        }
        return trimmed.lowercased()
    }

    /// Combines observed PR authors with any manually entered included/excluded usernames.
    private func mergedCandidateUsers() -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for author in store.availableAuthors {
            if seen.insert(author.lowercased()).inserted {
                result.append(author)
            }
        }
        for user in store.filterSpec.includedUsers.union(store.filterSpec.excludedUsers).sorted() {
            if seen.insert(user.lowercased()).inserted {
                result.append(user)
            }
        }
        return result
    }

    /// Adds the typed username to `includedUsers` or `excludedUsers` and clears the input field.
    private func addManualUser(exclude: Bool) {
        let user = normalizedInputUser
        guard !user.isEmpty else { return }
        if exclude {
            store.filterSpec.includedUsers.remove(user)
            store.filterSpec.excludedUsers.insert(user)
        } else {
            store.filterSpec.excludedUsers.remove(user)
            store.filterSpec.includedUsers.insert(user)
        }
        userFilterInput = ""
    }
}

/// Pure SwiftUI wrapping flow layout for label and team filter chips (Apple `Layout` protocol, zero dependencies).
public struct FlowChipLayout: Layout {
    /// Horizontal and vertical spacing in points between adjacent chips and wrapped lines.
    public var spacing: CGFloat

    /// Creates a wrapping flow layout with uniform inter-item and inter-line spacing.
    ///
    /// - Parameter spacing: Spacing in points between chips and rows; defaults to `6`.
    public init(spacing: CGFloat = 6) {
        self.spacing = spacing
    }

    /// Calculates the bounding size required to lay out `subviews` across wrapped rows.
    ///
    /// - Parameters:
    ///   - proposal: Proposed container size from the parent view.
    ///   - subviews: Collection of chip subviews to measure.
    ///   - cache: Unused layout cache storage.
    /// - Returns: Total width and wrapped height needed to fit all subviews.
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

    /// Positions each subview left-to-right within `bounds`, wrapping to a new row when exceeding width.
    ///
    /// - Parameters:
    ///   - bounds: Destination rectangle in which to place the subviews.
    ///   - proposal: Proposed container size from the parent view.
    ///   - subviews: Collection of chip subviews to position.
    ///   - cache: Unused layout cache storage.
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
