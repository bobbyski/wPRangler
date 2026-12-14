// SPDX-License-Identifier: MIT

#if os(macOS)
import AppKit
#endif
import SwiftUI
import WPRanglerCore

/// Dense flat-opaque pull request table rows rendered edge-to-edge (List Mode).
///
/// Follows Freebird Section 12: flat `--surface-opaque` background, violet monospaced PR keys
/// without locale commas (`#12345`), alternating subtle tint, and ember wash + 2.5pt leading
/// spine on the selected row.
///
/// Table columns are interactively resizable by dragging the column header dividers (double-click
/// any divider to reset its default width) and persist across launches via `@AppStorage`.
public struct WPRPRListView: View {
    private static let defaultPRWidth: CGFloat = 68
    private static let defaultTriggerWidth: CGFloat = 114
    private static let defaultLabelsWidth: CGFloat = 200
    private static let defaultApprovalsWidth: CGFloat = 104
    private static let defaultChecksWidth: CGFloat = 86
    private static let defaultUpdatedWidth: CGFloat = 66

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Evaluated pull requests rendered as sequential table rows.
    public let items: [EvaluatedPullRequest]
    /// Binding to the currently selected pull request identifier.
    @Binding public var selectedPRID: String?
    /// Optional lookup mapping `GitHubAccount.id` to its display label so multi-account rows show account provenance.
    public var accountLabelsByID: [UUID: String]
    /// Configured approval rules evaluated for each pull request's approval count and group quotas.
    public var approvalRules: [ApprovalRule]
    /// When `true`, displays review tally chips in the trigger/review column instead of review triggers.
    public var showApprovalProgress: Bool
    /// Action invoked when the user double-clicks a pull request row.
    public var onDoubleClick: (PullRequest) -> Void

    @AppStorage("wpr.col.prWidth") private var storedPRWidth: Double = Double(defaultPRWidth)
    @AppStorage("wpr.col.triggerWidth") private var storedTriggerWidth: Double = Double(defaultTriggerWidth)
    @AppStorage("wpr.col.labelsWidth") private var storedLabelsWidth: Double = Double(defaultLabelsWidth)
    @AppStorage("wpr.col.approvalsWidth") private var storedApprovalsWidth: Double = Double(defaultApprovalsWidth)
    @AppStorage("wpr.col.checksWidth") private var storedChecksWidth: Double = Double(defaultChecksWidth)
    @AppStorage("wpr.col.updatedWidth") private var storedUpdatedWidth: Double = Double(defaultUpdatedWidth)

    @State private var containerWidth: CGFloat = 820
    @State private var prDragStart: CGFloat?
    @State private var triggerDragStart: CGFloat?
    @State private var labelsDragStart: CGFloat?
    @State private var approvalsDragStart: CGFloat?
    @State private var checksDragStart: CGFloat?
    @State private var updatedDragStart: CGFloat?

    /// Creates a flat-opaque pull request table view.
    ///
    /// - Parameters:
    ///   - items: The evaluated pull requests to display.
    ///   - selectedPRID: A binding to the currently selected pull request ID.
    ///   - accountLabelsByID: Lookup mapping account IDs to user-facing account names; defaults to empty.
    ///   - approvalRules: Approval rules used to evaluate required totals and group quotas; defaults to empty.
    ///   - showApprovalProgress: Whether to show approval counts rather than reviewer triggers; defaults to `false`.
    ///   - onDoubleClick: Callback triggered when a row is double-clicked.
    public init(
        items: [EvaluatedPullRequest],
        selectedPRID: Binding<String?>,
        accountLabelsByID: [UUID: String] = [:],
        approvalRules: [ApprovalRule] = [],
        showApprovalProgress: Bool = false,
        onDoubleClick: @escaping (PullRequest) -> Void
    ) {
        self.items = items
        self._selectedPRID = selectedPRID
        self.accountLabelsByID = accountLabelsByID
        self.approvalRules = approvalRules
        self.showApprovalProgress = showApprovalProgress
        self.onDoubleClick = onDoubleClick
    }

    private var prWidth: CGFloat { min(max(CGFloat(storedPRWidth), 52), 110) }
    private var triggerWidth: CGFloat { min(max(CGFloat(storedTriggerWidth), 84), 220) }
    private var labelsWidth: CGFloat { min(max(CGFloat(storedLabelsWidth), 96), 380) }
    private var approvalsWidth: CGFloat { min(max(CGFloat(storedApprovalsWidth), 74), 220) }
    private var checksWidth: CGFloat { min(max(CGFloat(storedChecksWidth), 68), 150) }
    private var updatedWidth: CGFloat { min(max(CGFloat(storedUpdatedWidth), 52), 120) }

    /// Shows the dedicated labels column whenever the list has enough room to keep the title legible.
    private var showsLabelsColumn: Bool { containerWidth >= 520 }

    /// Shows the dedicated trigger/reviews column when the list has wide workspace width.
    private var showsTriggerColumn: Bool {
        let needed = prWidth + 160 + triggerWidth + (showsLabelsColumn ? labelsWidth : 0) + approvalsWidth + checksWidth + updatedWidth + 76
        return containerWidth >= min(needed, 740)
    }

    /// Effective labels column width scaled smoothly so the flexible title column always stays readable.
    private var effectiveLabelsWidth: CGFloat {
        guard showsLabelsColumn else { return 0 }
        let otherFixed = prWidth + (showsTriggerColumn ? triggerWidth : 0) + approvalsWidth + checksWidth + updatedWidth + 74
        let maxBudget = max(96, containerWidth - otherFixed - 150)
        return min(labelsWidth, maxBudget)
    }

    /// Renders the resizable column header bar followed by pull request rows or an empty-state message.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        let activeLabelsWidth = effectiveLabelsWidth

        VStack(spacing: 0) {
            // Resizable table column header
            HStack(spacing: 0) {
                Text("PR")
                    .lineLimit(1)
                    .frame(width: prWidth, alignment: .leading)

                WPRColumnResizeHandle(
                    palette: palette,
                    coordinateSpaceName: "wprListHeader",
                    onDragChanged: { deltaX in
                        let start = prDragStart ?? prWidth
                        if prDragStart == nil { prDragStart = start }
                        storedPRWidth = Double(min(max(start + deltaX, 52), 110))
                    },
                    onDragEnded: { prDragStart = nil },
                    onReset: { storedPRWidth = Double(Self.defaultPRWidth) }
                )

                Text("TITLE & REPOSITORY")
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)

                if showsTriggerColumn {
                    WPRColumnResizeHandle(
                        palette: palette,
                        coordinateSpaceName: "wprListHeader",
                        onDragChanged: { deltaX in
                            let start = triggerDragStart ?? triggerWidth
                            if triggerDragStart == nil { triggerDragStart = start }
                            storedTriggerWidth = Double(min(max(start - deltaX, 84), 220))
                        },
                        onDragEnded: { triggerDragStart = nil },
                        onReset: { storedTriggerWidth = Double(Self.defaultTriggerWidth) }
                    )

                    Text(showApprovalProgress ? "REVIEWS" : "TRIGGER")
                        .lineLimit(1)
                        .frame(width: triggerWidth, alignment: .leading)
                }

                if showsLabelsColumn {
                    WPRColumnResizeHandle(
                        palette: palette,
                        coordinateSpaceName: "wprListHeader",
                        onDragChanged: { deltaX in
                            let start = labelsDragStart ?? activeLabelsWidth
                            if labelsDragStart == nil { labelsDragStart = start }
                            storedLabelsWidth = Double(min(max(start - deltaX, 96), 380))
                        },
                        onDragEnded: { labelsDragStart = nil },
                        onReset: { storedLabelsWidth = Double(Self.defaultLabelsWidth) }
                    )

                    Text("LABELS")
                        .lineLimit(1)
                        .frame(width: activeLabelsWidth, alignment: .leading)
                }

                WPRColumnResizeHandle(
                    palette: palette,
                    coordinateSpaceName: "wprListHeader",
                    onDragChanged: { deltaX in
                        let start = approvalsDragStart ?? approvalsWidth
                        if approvalsDragStart == nil { approvalsDragStart = start }
                        storedApprovalsWidth = Double(min(max(start - deltaX, 74), 220))
                    },
                    onDragEnded: { approvalsDragStart = nil },
                    onReset: { storedApprovalsWidth = Double(Self.defaultApprovalsWidth) }
                )

                Text("APPROVALS")
                    .lineLimit(1)
                    .frame(width: approvalsWidth, alignment: .leading)

                WPRColumnResizeHandle(
                    palette: palette,
                    coordinateSpaceName: "wprListHeader",
                    onDragChanged: { deltaX in
                        let start = checksDragStart ?? checksWidth
                        if checksDragStart == nil { checksDragStart = start }
                        storedChecksWidth = Double(min(max(start - deltaX, 68), 150))
                    },
                    onDragEnded: { checksDragStart = nil },
                    onReset: { storedChecksWidth = Double(Self.defaultChecksWidth) }
                )

                Text("CHECKS")
                    .lineLimit(1)
                    .frame(width: checksWidth, alignment: .leading)

                WPRColumnResizeHandle(
                    palette: palette,
                    coordinateSpaceName: "wprListHeader",
                    onDragChanged: { deltaX in
                        let start = updatedDragStart ?? updatedWidth
                        if updatedDragStart == nil { updatedDragStart = start }
                        storedUpdatedWidth = Double(min(max(start - deltaX, 52), 120))
                    },
                    onDragEnded: { updatedDragStart = nil },
                    onReset: { storedUpdatedWidth = Double(Self.defaultUpdatedWidth) }
                )

                Text("UPDATED")
                    .lineLimit(1)
                    .frame(width: updatedWidth, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .bold))
            .tracking(0.7)
            .foregroundStyle(palette.textDim)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .coordinateSpace(name: "wprListHeader")
            .background(palette.surfaceOpaque)
            .overlay(alignment: .bottom) {
                Rectangle().fill(palette.lineStrong).frame(height: 1)
            }

            if items.isEmpty {
                HStack {
                    Text("No pull requests in this queue match your active filters.")
                        .font(WPRMetrics.secondaryFont)
                        .foregroundStyle(palette.textDim)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(palette.surfaceOpaque)
            } else {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    let approvalProgress = ApprovalRuleEvaluator.evaluate(
                        pullRequest: item.pullRequest,
                        rules: approvalRules
                    )
                    PRListRow(
                        item: item,
                        accountName: accountLabelsByID[item.pullRequest.accountID],
                        approvalProgress: approvalProgress,
                        isSelected: selectedPRID == item.id,
                        isAlternate: index.isMultiple(of: 2) == false,
                        showApprovalProgress: showApprovalProgress,
                        showsTriggerColumn: showsTriggerColumn,
                        showsLabelsColumn: showsLabelsColumn,
                        prWidth: prWidth,
                        triggerWidth: triggerWidth,
                        labelsWidth: activeLabelsWidth,
                        approvalsWidth: approvalsWidth,
                        checksWidth: checksWidth,
                        updatedWidth: updatedWidth,
                        palette: palette
                    )
                    .onTapGesture {
                        selectedPRID = item.id
                    }
                    .onTapGesture(count: 2) {
                        selectedPRID = item.id
                        onDoubleClick(item.pullRequest)
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if abs(containerWidth - newWidth) > 1 {
                containerWidth = newWidth
            }
        }
    }
}

/// Interactive horizontal column-resize handle embedded inside the table header row.
private struct WPRColumnResizeHandle: View {
    let palette: WPRPalette
    let coordinateSpaceName: String
    let onDragChanged: (CGFloat) -> Void
    let onDragEnded: () -> Void
    let onReset: () -> Void

    @State private var isHovering: Bool = false
    @State private var isDragging: Bool = false

    private var isActive: Bool { isHovering || isDragging }

    var body: some View {
        ZStack {
            Rectangle()
                .fill(isActive ? palette.accent : palette.line)
                .frame(width: isActive ? 2 : 1, height: isActive ? 16 : 12)
        }
        .frame(width: 9, height: 22)
        .contentShape(Rectangle())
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
        .help("Drag to resize column (double-click to reset)")
    }
}

/// Single horizontal table row rendered inside ``WPRPRListView``.
private struct PRListRow: View {
    let item: EvaluatedPullRequest
    let accountName: String?
    let approvalProgress: PRApprovalProgress
    let isSelected: Bool
    let isAlternate: Bool
    let showApprovalProgress: Bool
    let showsTriggerColumn: Bool
    let showsLabelsColumn: Bool
    let prWidth: CGFloat
    let triggerWidth: CGFloat
    let labelsWidth: CGFloat
    let approvalsWidth: CGFloat
    let checksWidth: CGFloat
    let updatedWidth: CGFloat
    let palette: WPRPalette

    private static let columnHandleGap: CGFloat = 9

    var body: some View {
        let pr = item.pullRequest
        HStack(spacing: 0) {
            // Violet monospaced PR key (strictly no commas: #12345)
            Text(pr.displayNumber)
                .font(WPRMetrics.monoFont)
                .foregroundStyle(palette.secondary)
                .lineLimit(1)
                .frame(width: prWidth, alignment: .leading)

            Spacer().frame(width: Self.columnHandleGap)

            // Title + repo/author subtitle (folds hidden secondary chips inline when narrow)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Text(pr.title)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if pr.isDraft {
                        WPRChip("Draft", tone: .neutral)
                    }
                }
                HStack(spacing: 5) {
                    if let accountName, !accountName.isEmpty {
                        WPRChip(accountName, tone: .violet)
                    }
                    Text("\(pr.repositoryFullName) · @\(pr.authorLogin)")
                        .font(WPRMetrics.monoSmallFont)
                        .foregroundStyle(palette.textDim)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if !showsTriggerColumn {
                        triggerBadges(for: pr)
                    }
                    if !showsLabelsColumn, let firstLabel = pr.labels.first {
                        WPRChip(firstLabel.name, tone: PRFormattingHelpers.labelTone(for: firstLabel.name))
                    }
                }
            }
            .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)

            // Trigger or review tally column (wide widths)
            if showsTriggerColumn {
                Spacer().frame(width: Self.columnHandleGap)
                HStack(spacing: 4) {
                    triggerBadges(for: pr)
                }
                .frame(width: triggerWidth, alignment: .leading)
                .clipped()
            }

            // Labels column (wider default + user-resizable)
            if showsLabelsColumn {
                Spacer().frame(width: Self.columnHandleGap)
                HStack(spacing: 4) {
                    ForEach(pr.labels.prefix(4)) { label in
                        WPRChip(label.name, tone: PRFormattingHelpers.labelTone(for: label.name))
                    }
                    if pr.labels.count > 4 {
                        WPRChip("+\(pr.labels.count - 4)", tone: .neutral)
                    }
                }
                .frame(width: labelsWidth, alignment: .leading)
                .clipped()
            }

            // Approvals column (approved count + optional rule/group requirements)
            Spacer().frame(width: Self.columnHandleGap)
            VStack(alignment: .leading, spacing: 2) {
                PRFormattingHelpers.approvalChip(for: approvalProgress)
                if !approvalProgress.groups.isEmpty {
                    Text(approvalProgress.compactGroupsText)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(palette.textDim)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            .frame(width: approvalsWidth, alignment: .leading)
            .clipped()
            .help(approvalProgress.detailedBreakdownText)

            // CI checks column
            Spacer().frame(width: Self.columnHandleGap)
            PRFormattingHelpers.ciChip(for: pr)
                .frame(width: checksWidth, alignment: .leading)
                .clipped()

            // Relative updated age
            Spacer().frame(width: Self.columnHandleGap)
            Text(PRFormattingHelpers.shortRelativeAge(from: pr.updatedAt))
                .font(WPRMetrics.monoSmallFont)
                .foregroundStyle(palette.textDim)
                .lineLimit(1)
                .frame(width: updatedWidth, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            isSelected
                ? palette.accentWash
                : (isAlternate ? palette.surfaceSunken.opacity(0.42) : palette.surfaceOpaque)
        )
        .overlay(alignment: .leading) {
            if isSelected {
                Rectangle()
                    .fill(palette.accent)
                    .frame(width: 2.5)
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(palette.line)
                .frame(height: 1)
                .allowsHitTesting(false)
        }
        .contentShape(Rectangle())
    }

    /// Builds concise review-progress or trigger chips for the current pull request.
    @ViewBuilder
    private func triggerBadges(for pr: PullRequest) -> some View {
        if showApprovalProgress {
            if approvalProgress.hasChangesRequested {
                WPRChip("Changes req.", tone: .warn)
            } else if approvalProgress.hasRule && approvalProgress.isSatisfied {
                WPRChip("Ready", tone: .ok, showDot: true)
            } else if approvalProgress.approvedCount > 0 {
                WPRChip("\(approvalProgress.shortCountText) approved", tone: approvalProgress.hasRule ? .warn : .ok)
            } else {
                WPRChip("Awaiting", tone: .info)
            }
        } else {
            if item.involvement.isDirectlyRequested {
                WPRChip("Direct", tone: .ember)
            }
            if let firstTeam = item.involvement.matchedTeams.first {
                WPRChip(firstTeam.displayHandle, tone: .violet, monospaced: true)
            } else if item.involvement.mentionsMe {
                WPRChip("@mention", tone: .info)
            }
        }
    }
}

/// Shared chip and timestamp formatting helpers for List, Grid, and Detail views.
public enum PRFormattingHelpers {
    /// Builds a compact chip summarizing live approval count and rule satisfaction for a pull request.
    ///
    /// - Parameter progress: Evaluated ``PRApprovalProgress`` for the pull request.
    /// - Returns: A ``WPRChip`` displaying e.g. `"✓ 3/3"`, `"2/3"`, `"1 ✓"`, or `"Changes"`.
    @MainActor
    public static func approvalChip(for progress: PRApprovalProgress) -> WPRChip {
        if progress.hasChangesRequested {
            let text = progress.hasRule || progress.approvedCount > 0
                ? "\(progress.shortCountText) chg"
                : "Changes"
            return WPRChip(text, tone: .bad, showDot: true, monospaced: progress.hasRule)
        }
        if progress.hasRule {
            if progress.isSatisfied {
                return WPRChip("✓ \(progress.shortCountText)", tone: .ok, monospaced: true)
            }
            if progress.approvedCount > 0 {
                return WPRChip(progress.shortCountText, tone: .warn, showDot: true, monospaced: true)
            }
            return WPRChip(progress.shortCountText, tone: .neutral, monospaced: true)
        }
        if progress.approvedCount > 0 {
            return WPRChip("\(String(progress.approvedCount)) ✓", tone: .ok, monospaced: true)
        }
        return WPRChip("0 ✓", tone: .neutral, monospaced: true)
    }

    /// Builds a status chip summarizing the aggregate CI check state for a pull request.
    ///
    /// - Parameter pr: The pull request whose check runs and aggregate CI status are formatted.
    /// - Returns: A ``WPRChip`` indicating passing counts, failing counts, pending state, or absence of CI.
    @MainActor
    public static func ciChip(for pr: PullRequest) -> WPRChip {
        switch pr.ciStatus {
        case .passing:
            return WPRChip("\(pr.passingCheckCount)/\(pr.checkRuns.count) ok", tone: .ok, showDot: true)
        case .failing:
            let failCount = pr.checkRuns.filter { $0.normalizedStatus == .failing }.count
            return WPRChip("\(failCount) failed", tone: .bad, showDot: true)
        case .pending:
            return WPRChip("Pending", tone: .warn, showDot: true)
        case .none:
            return WPRChip("No CI", tone: .neutral, showDot: false)
        }
    }

    /// Infers a semantic chip tone from common GitHub label naming conventions.
    ///
    /// - Parameter name: The raw GitHub label name.
    /// - Returns: A ``WPRChipTone`` matching security/bug, auth/UI, perf/backend, or neutral categories.
    public static func labelTone(for name: String) -> WPRChipTone {
        let lowered = name.lowercased()
        if lowered.contains("sec") || lowered.contains("bug") || lowered.contains("urgent") || lowered.contains("critical") {
            return .bad
        }
        if lowered.contains("auth") || lowered.contains("ui") {
            return .violet
        }
        if lowered.contains("perf") || lowered.contains("backend") {
            return .info
        }
        return .neutral
    }

    /// Formats a compact relative age string (for example `"now"`, `"12m ago"`, `"3h ago"`, or `"2d ago"`).
    ///
    /// - Parameters:
    ///   - date: The past timestamp to compare against `now`.
    ///   - now: The reference timestamp; defaults to the current date.
    /// - Returns: A concise human-readable relative age string.
    public static func shortRelativeAge(from date: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return "now" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        if seconds < 86_400 { return "\(seconds / 3600)h ago" }
        return "\(seconds / 86_400)d ago"
    }
}
