// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Dense flat-opaque pull request table rows rendered edge-to-edge (List Mode).
///
/// Follows Freebird Section 12: flat `--surface-opaque` background, violet monospaced PR keys,
/// alternating subtle tint, and ember wash + 2.5pt leading spine on the selected row.
public struct WPRPRListView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Evaluated pull requests rendered as sequential table rows.
    public let items: [EvaluatedPullRequest]
    /// Binding to the currently selected pull request identifier.
    @Binding public var selectedPRID: String?
    /// When `true`, displays review tally chips in the third column instead of review triggers.
    public var showApprovalProgress: Bool
    /// Action invoked when the user double-clicks a pull request row.
    public var onDoubleClick: (PullRequest) -> Void

    /// Creates a flat-opaque pull request table view.
    ///
    /// - Parameters:
    ///   - items: The evaluated pull requests to display.
    ///   - selectedPRID: A binding to the currently selected pull request ID.
    ///   - showApprovalProgress: Whether to show approval counts rather than reviewer triggers; defaults to `false`.
    ///   - onDoubleClick: Callback triggered when a row is double-clicked.
    public init(
        items: [EvaluatedPullRequest],
        selectedPRID: Binding<String?>,
        showApprovalProgress: Bool = false,
        onDoubleClick: @escaping (PullRequest) -> Void
    ) {
        self.items = items
        self._selectedPRID = selectedPRID
        self.showApprovalProgress = showApprovalProgress
        self.onDoubleClick = onDoubleClick
    }

    /// Renders the column header bar followed by pull request rows or an empty-state message.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        VStack(spacing: 0) {
            // Table column header
            HStack(spacing: 10) {
                Text("PR").frame(width: 56, alignment: .leading)
                Text("TITLE & REPOSITORY").frame(maxWidth: .infinity, alignment: .leading)
                Text(showApprovalProgress ? "REVIEWS" : "TRIGGER").frame(width: 155, alignment: .leading)
                Text("LABELS").frame(width: 110, alignment: .leading)
                Text("CHECKS").frame(width: 86, alignment: .leading)
                Text("UPDATED").frame(width: 68, alignment: .trailing)
            }
            .font(.system(size: 10, weight: .bold))
            .tracking(0.7)
            .foregroundStyle(palette.textDim)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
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
                    PRListRow(
                        item: item,
                        isSelected: selectedPRID == item.id,
                        isAlternate: index.isMultiple(of: 2) == false,
                        showApprovalProgress: showApprovalProgress,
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
    }
}

/// Single horizontal table row rendered inside ``WPRPRListView``.
private struct PRListRow: View {
    let item: EvaluatedPullRequest
    let isSelected: Bool
    let isAlternate: Bool
    let showApprovalProgress: Bool
    let palette: WPRPalette

    var body: some View {
        let pr = item.pullRequest
        HStack(spacing: 10) {
            // Violet monospaced PR key
            Text("#\(pr.number)")
                .font(WPRMetrics.monoFont)
                .foregroundStyle(palette.secondary)
                .frame(width: 56, alignment: .leading)

            // Title + repo/author subtitle
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(pr.title)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    if pr.isDraft {
                        WPRChip("Draft", tone: .neutral)
                    }
                }
                Text("\(pr.repositoryFullName) · @\(pr.authorLogin) · \(pr.headBranch)")
                    .font(WPRMetrics.monoSmallFont)
                    .foregroundStyle(palette.textDim)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Trigger or review tally column
            HStack(spacing: 4) {
                if showApprovalProgress {
                    if pr.hasChangesRequested {
                        WPRChip("Changes req.", tone: .warn)
                    } else if pr.approvalCount > 0 {
                        WPRChip("\(pr.approvalCount) approved", tone: .ok)
                    } else {
                        WPRChip("Awaiting review", tone: .info)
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
            .frame(width: 155, alignment: .leading)

            // Labels column
            HStack(spacing: 4) {
                ForEach(pr.labels.prefix(2)) { label in
                    WPRChip(label.name, tone: PRFormattingHelpers.labelTone(for: label.name))
                }
            }
            .frame(width: 110, alignment: .leading)

            // CI checks column
            PRFormattingHelpers.ciChip(for: pr)
                .frame(width: 86, alignment: .leading)

            // Relative updated age
            Text(PRFormattingHelpers.shortRelativeAge(from: pr.updatedAt))
                .font(WPRMetrics.monoSmallFont)
                .foregroundStyle(palette.textDim)
                .frame(width: 68, alignment: .trailing)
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
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.line).frame(height: 1)
        }
        .contentShape(Rectangle())
    }
}

/// Shared chip and timestamp formatting helpers for List, Grid, and Detail views.
public enum PRFormattingHelpers {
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
