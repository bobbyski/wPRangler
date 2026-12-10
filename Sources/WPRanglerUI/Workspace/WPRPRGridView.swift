// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// High-density adaptive multi-column PR card grid (Grid Mode) letting users scan
/// significantly more pull requests on screen at once while preserving Freebird selection state.
public struct WPRPRGridView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Evaluated pull requests to display in the adaptive card grid.
    public let items: [EvaluatedPullRequest]
    /// Binding to the currently selected pull request identifier.
    @Binding public var selectedPRID: String?
    /// Optional lookup mapping `GitHubAccount.id` to its display label for card provenance.
    public var accountLabelsByID: [UUID: String]
    /// When `true`, displays approval progress chips (for authored PRs) instead of review-request triggers.
    public var showApprovalProgress: Bool
    /// Action invoked when the user double-clicks a pull request card.
    public var onDoubleClick: (PullRequest) -> Void

    private let columns = [
        GridItem(.adaptive(minimum: 205, maximum: 300), spacing: 10, alignment: .top)
    ]

    /// Creates an adaptive multi-column pull request grid view.
    ///
    /// - Parameters:
    ///   - items: The evaluated pull requests to render as cards.
    ///   - selectedPRID: A binding to the currently selected pull request ID.
    ///   - accountLabelsByID: Lookup mapping account IDs to user-facing account names; defaults to empty.
    ///   - showApprovalProgress: Whether to show approval tallies instead of reviewer triggers; defaults to `false`.
    ///   - onDoubleClick: Callback triggered when a card is double-clicked.
    public init(
        items: [EvaluatedPullRequest],
        selectedPRID: Binding<String?>,
        accountLabelsByID: [UUID: String] = [:],
        showApprovalProgress: Bool = false,
        onDoubleClick: @escaping (PullRequest) -> Void
    ) {
        self.items = items
        self._selectedPRID = selectedPRID
        self.accountLabelsByID = accountLabelsByID
        self.showApprovalProgress = showApprovalProgress
        self.onDoubleClick = onDoubleClick
    }

    /// Renders either the empty-queue message or the adaptive `LazyVGrid` of pull request cards.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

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
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(items) { item in
                    PRGridCard(
                        item: item,
                        accountName: accountLabelsByID[item.pullRequest.accountID],
                        isSelected: selectedPRID == item.id,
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
            .padding(12)
            .background(palette.surfaceOpaque)
        }
    }
}

/// Compact single pull request card displayed inside ``WPRPRGridView``.
private struct PRGridCard: View {
    let item: EvaluatedPullRequest
    let accountName: String?
    let isSelected: Bool
    let showApprovalProgress: Bool
    let palette: WPRPalette

    var body: some View {
        let pr = item.pullRequest
        VStack(alignment: .leading, spacing: 6) {
            // Top row: violet PR key + CI chip
            HStack {
                Text(pr.displayNumber)
                    .font(WPRMetrics.monoFont)
                    .foregroundStyle(palette.secondary)
                Spacer()
                PRFormattingHelpers.ciChip(for: pr)
            }

            // Title (2 lines max for dense scanning)
            Text(pr.title)
                .font(.system(size: 12.5, weight: isSelected ? .bold : .semibold))
                .foregroundStyle(palette.text)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, minHeight: 31, alignment: .topLeading)

            // Account, repo, author, relative age
            HStack(spacing: 5) {
                if let accountName, !accountName.isEmpty {
                    WPRChip(accountName, tone: .violet)
                }
                Text("\(pr.repositoryFullName) · @\(pr.authorLogin) · \(PRFormattingHelpers.shortRelativeAge(from: pr.updatedAt))")
                    .font(WPRMetrics.monoSmallFont)
                    .foregroundStyle(palette.textDim)
                    .lineLimit(1)
            }

            // Trigger / status + first label chips
            HStack(spacing: 4) {
                if showApprovalProgress {
                    if pr.hasChangesRequested {
                        WPRChip("Changes", tone: .warn)
                    } else if pr.approvalCount > 0 {
                        WPRChip("\(pr.approvalCount) ok", tone: .ok)
                    } else {
                        WPRChip("Waiting", tone: .info)
                    }
                } else {
                    if item.involvement.isDirectlyRequested {
                        WPRChip("Direct", tone: .ember)
                    } else if let team = item.involvement.matchedTeams.first {
                        WPRChip(team.displayHandle, tone: .violet, monospaced: true)
                    } else if item.involvement.mentionsMe {
                        WPRChip("@mention", tone: .info)
                    }
                }

                if let firstLabel = pr.labels.first {
                    WPRChip(firstLabel.name, tone: PRFormattingHelpers.labelTone(for: firstLabel.name))
                }
                Spacer(minLength: 0)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusControl, style: .continuous)
                .fill(isSelected ? palette.accentWash : palette.field)
        )
        .overlay(alignment: .leading) {
            if isSelected {
                RoundedRectangle(cornerRadius: 2)
                    .fill(palette.accent)
                    .frame(width: 3)
                    .padding(.vertical, 3)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusControl, style: .continuous)
                .strokeBorder(isSelected ? palette.accent : palette.lineStrong, lineWidth: isSelected ? 1.3 : 1)
        )
        .contentShape(Rectangle())
    }
}
