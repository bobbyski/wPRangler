// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// In-app Quick Review composer allowing engineers to submit Approve, Request Changes,
/// or Comment reviews directly against GitHub while explicitly showing which account signs it.
public struct WPRQuickReviewView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Shared store used to look up the signing account and submit the review via GitHub API.
    @Bindable public var store: PRStore
    /// Pull request receiving the quick review.
    public let pullRequest: PullRequest
    /// Optional callback switching the parent inspector to the embedded web view for inline diffs.
    public var onOpenEmbeddedWeb: (() -> Void)?
    /// Optional callback invoked after a review is submitted successfully.
    public var onCompleted: (() -> Void)?

    @State private var event: QuickReviewEvent = .approve
    @State private var bodyText: String = ""
    @State private var isSubmitting: Bool = false
    @State private var errorMessage: String?
    @State private var confirmationMessage: String?

    /// Creates a Quick Review composer for the given pull request.
    ///
    /// - Parameters:
    ///   - store: Central pull request store used to resolve the account and post the review.
    ///   - pullRequest: Target pull request to review.
    ///   - onOpenEmbeddedWeb: Optional action to switch to the embedded web diff view.
    ///   - onCompleted: Optional callback triggered after a successful submission.
    public init(
        store: PRStore,
        pullRequest: PullRequest,
        onOpenEmbeddedWeb: (() -> Void)? = nil,
        onCompleted: (() -> Void)? = nil
    ) {
        self.store = store
        self.pullRequest = pullRequest
        self.onOpenEmbeddedWeb = onOpenEmbeddedWeb
        self.onCompleted = onCompleted
    }

    /// Account whose token will sign and submit this review.
    private var signingAccount: GitHubAccount? {
        store.allAccounts.first(where: { $0.id == pullRequest.accountID })
    }

    /// True when the signing account is the author of this pull request (GitHub only permits `COMMENT` reviews).
    private var isOwnPullRequest: Bool {
        guard let login = signingAccount?.login, !login.isEmpty else { return false }
        return login.caseInsensitiveCompare(pullRequest.authorLogin) == .orderedSame
    }

    /// True when the currently chosen review event is disallowed by GitHub on a self-authored PR.
    private var isEventDisallowedForOwnPR: Bool {
        isOwnPullRequest && event != .comment
    }

    /// Quick review card with account indicator, review event selector, note editor, and submit controls.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        WPRCard {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        WPRSectionLabel("Quick Review")
                        if let account = signingAccount {
                            Text("Posting as @\(account.login.isEmpty ? account.label : account.login) (\(account.host))")
                                .font(WPRMetrics.monoSmallFont)
                                .foregroundStyle(palette.textDim)
                                .lineLimit(1)
                        }
                    }
                    WPRSegmentedControl(
                        options: QuickReviewEvent.allCases,
                        selection: $event
                    ) { choice in
                        Text(choice.displayTitle)
                    }
                }

                // Review note editor with Freebird field styling
                TextEditor(text: $bodyText)
                    .font(WPRMetrics.bodyFont)
                    .foregroundStyle(palette.text)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 74, maxHeight: 120)
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                            .fill(palette.field)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                            .strokeBorder(palette.lineStrong, lineWidth: 1)
                            .allowsHitTesting(false)
                    )
                    .accessibilityLabel("Review comment")

                if isOwnPullRequest {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(isEventDisallowedForOwnPR ? palette.warn : palette.info)
                            .frame(width: 6, height: 6)
                        Text(
                            isEventDisallowedForOwnPR
                                ? "GitHub does not allow approving or requesting changes on your own PR — switch to Comment."
                                : "You authored this PR — GitHub permits Comment reviews (Approve & Request Changes require another reviewer)."
                        )
                        .font(WPRMetrics.captionFont)
                        .foregroundStyle(isEventDisallowedForOwnPR ? palette.warn : palette.textSecondary)
                    }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(WPRMetrics.secondaryFont)
                        .foregroundStyle(palette.bad)
                }

                if let confirmationMessage {
                    HStack(spacing: 6) {
                        Circle().fill(palette.ok).frame(width: 6, height: 6)
                        Text(confirmationMessage)
                            .font(WPRMetrics.secondaryFont)
                            .foregroundStyle(palette.ok)
                    }
                }

                HStack {
                    if let onOpenEmbeddedWeb {
                        Button("Need inline diffs? Open Web View", action: onOpenEmbeddedWeb)
                            .buttonStyle(.plain)
                            .font(WPRMetrics.captionFont)
                            .foregroundStyle(palette.secondary)
                    }
                    Spacer()
                    Button("Clear") {
                        bodyText = ""
                        errorMessage = nil
                    }
                    .buttonStyle(WPRGlassButtonStyle())
                    .disabled(isSubmitting)

                    Button {
                        submitReview()
                    } label: {
                        HStack(spacing: 5) {
                            if isSubmitting {
                                ProgressView().controlSize(.small)
                            }
                            Text(event.submitButtonTitle)
                        }
                    }
                    .buttonStyle(WPRPrimaryButtonStyle())
                    .disabled(isSubmitting || isEventDisallowedForOwnPR)
                }
            }
        }
        .onAppear {
            if isOwnPullRequest {
                event = .comment
            }
        }
        .onChange(of: pullRequest.id) { _, _ in
            errorMessage = nil
            confirmationMessage = nil
            event = isOwnPullRequest ? .comment : .approve
        }
    }

    /// Validates non-empty review comments when required and dispatches the quick review submission.
    private func submitReview() {
        let trimmed = bodyText.trimmingCharacters(in: .whitespacesAndNewlines)
        if (event == .requestChanges || event == .comment) && trimmed.isEmpty {
            errorMessage = "Please add a short review note before submitting \(event.displayTitle.lowercased())."
            return
        }

        errorMessage = nil
        confirmationMessage = nil
        isSubmitting = true

        Task {
            defer { isSubmitting = false }
            do {
                try await store.submitQuickReview(
                    for: pullRequest,
                    event: event,
                    body: trimmed
                )
                bodyText = ""
                confirmationMessage = "\(event.displayTitle) submitted on #\(pullRequest.number)."
                onCompleted?()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
