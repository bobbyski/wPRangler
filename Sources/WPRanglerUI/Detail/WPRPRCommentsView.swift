// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// In-app Pull Request Comments view displaying inline code review threads (with resolved/unresolved state)
/// and general PR conversation comments, a persistent **Hide Resolved** filter toggle, inline thread replies,
/// resolve/unresolve controls, and a bottom comment composer.
public struct WPRPRCommentsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Shared store managing comment loading, posting, replies, and thread resolution.
    @Bindable public var store: PRStore
    /// Pull request whose comments and review threads are displayed.
    public let pullRequest: PullRequest
    /// Optional callback jumping directly to a specific comment's GitHub anchor inside the Embedded Web View.
    public var onJumpToComment: ((URL) -> Void)?
    /// Callback invoked when jumping to a specific comment URL in the external browser.
    public var onOpenInBrowser: (URL) -> Void

    @AppStorage("wpr.hideResolvedComments") private var hideResolved: Bool = false
    @State private var newCommentBody: String = ""
    @State private var isPostingComment: Bool = false
    @State private var composerError: String?
    @State private var composerConfirmation: String?

    /// Creates an in-app pull request comments view.
    ///
    /// - Parameters:
    ///   - store: Central pull request store backing comment operations.
    ///   - pullRequest: Target pull request to display comments for.
    ///   - onJumpToComment: Optional action jumping directly to a comment anchor URL inside the app.
    ///   - onOpenInBrowser: Closure invoked when opening a comment link in the default browser.
    public init(
        store: PRStore,
        pullRequest: PullRequest,
        onJumpToComment: ((URL) -> Void)? = nil,
        onOpenInBrowser: @escaping (URL) -> Void
    ) {
        self.store = store
        self.pullRequest = pullRequest
        self.onJumpToComment = onJumpToComment
        self.onOpenInBrowser = onOpenInBrowser
    }

    /// Account whose token will sign newly posted comments and replies.
    private var signingAccount: GitHubAccount? {
        store.allAccounts.first(where: { $0.id == pullRequest.accountID })
    }

    /// Renders the filter bar (with Hide Resolved toggle), comment thread list, and pinned composer.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        let allThreads = store.commentThreads(for: pullRequest.id)
        let visibleThreads = PRCommentThread.filtered(allThreads, hideResolved: hideResolved)
        let unresolvedCount = store.unresolvedReviewThreadCount(for: pullRequest.id)
        let resolvedCount = store.resolvedReviewThreadCount(for: pullRequest.id)
        let isLoading = store.loadingCommentPRIDs.contains(pullRequest.id)

        VStack(spacing: 0) {
            filterHeaderBar(
                palette: palette,
                totalCount: allThreads.count,
                unresolvedCount: unresolvedCount,
                resolvedCount: resolvedCount,
                isLoading: isLoading
            )

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if isLoading && allThreads.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Loading pull request comments and review threads…")
                                .font(WPRMetrics.secondaryFont)
                                .foregroundStyle(palette.textDim)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                    } else if visibleThreads.isEmpty {
                        emptyStateView(
                            palette: palette,
                            totalCount: allThreads.count,
                            resolvedCount: resolvedCount
                        )
                    } else {
                        ForEach(visibleThreads) { thread in
                            WPRCommentThreadCard(
                                store: store,
                                pullRequest: pullRequest,
                                thread: thread,
                                showFileLocation: true,
                                onJumpToComment: onJumpToComment,
                                onOpenInBrowser: onOpenInBrowser
                            )
                        }
                    }
                }
                .padding(14)
            }

            Rectangle()
                .fill(palette.lineStrong)
                .frame(height: 1)

            composerBar(palette: palette)
        }
        .task(id: pullRequest.id) {
            await store.loadCommentThreads(for: pullRequest)
        }
        .onChange(of: pullRequest.id) { _, _ in
            composerError = nil
            composerConfirmation = nil
        }
    }

    /// Top control strip showing unresolved/resolved counts, the **Hide Resolved** toggle, and refresh button.
    private func filterHeaderBar(
        palette: WPRPalette,
        totalCount: Int,
        unresolvedCount: Int,
        resolvedCount: Int,
        isLoading: Bool
    ) -> some View {
        HStack(spacing: 10) {
            if unresolvedCount > 0 {
                WPRChip("\(unresolvedCount) unresolved", tone: .warn, showDot: true)
            } else if resolvedCount > 0 {
                WPRChip("All resolved", tone: .ok, showDot: true)
            } else {
                WPRChip("\(totalCount) \(totalCount == 1 ? "thread" : "threads")", tone: .neutral)
            }

            if unresolvedCount > 0 && resolvedCount > 0 {
                Text(verbatim: "· \(resolvedCount) resolved")
                    .font(WPRMetrics.captionFont)
                    .foregroundStyle(palette.textDim)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Toggle(isOn: $hideResolved) {
                Text(resolvedCount > 0 ? "Hide Resolved (\(resolvedCount))" : "Hide Resolved")
                    .font(WPRMetrics.secondaryFont)
                    .foregroundStyle(palette.text)
                    .lineLimit(1)
            }
            .toggleStyle(WPRToggleStyle())
            .fixedSize(horizontal: true, vertical: false)
            .accessibilityLabel("Hide resolved review threads")

            Button {
                Task { await store.loadCommentThreads(for: pullRequest, force: true) }
            } label: {
                if isLoading {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .medium))
                }
            }
            .buttonStyle(WPRGlassButtonStyle(compact: true))
            .disabled(isLoading)
            .help("Refresh comments")
            .accessibilityLabel("Refresh comments")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(palette.bar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.lineStrong).frame(height: 1)
        }
    }

    /// Empty state shown when a PR has no comments or all threads are hidden by **Hide Resolved**.
    private func emptyStateView(
        palette: WPRPalette,
        totalCount: Int,
        resolvedCount: Int
    ) -> some View {
        WPRCard {
            VStack(spacing: 8) {
                Image(systemName: hideResolved && resolvedCount > 0 ? "checkmark.circle" : "bubble.left.and.bubble.right")
                    .font(.system(size: 22))
                    .foregroundStyle(hideResolved && resolvedCount > 0 ? palette.ok : palette.textDim)

                if hideResolved && totalCount > 0 {
                    Text("No Unresolved Comments")
                        .font(WPRMetrics.bodySemiboldFont)
                        .foregroundStyle(palette.text)
                    Text(verbatim: "\(resolvedCount) resolved review \(resolvedCount == 1 ? "thread is" : "threads are") hidden.")
                        .font(WPRMetrics.captionFont)
                        .foregroundStyle(palette.textDim)
                    Button("Show Resolved") {
                        hideResolved = false
                    }
                    .buttonStyle(WPRGlassButtonStyle(compact: true))
                    .padding(.top, 2)
                } else {
                    Text("No Comments Yet")
                        .font(WPRMetrics.bodySemiboldFont)
                        .foregroundStyle(palette.text)
                    Text(verbatim: "Start a conversation or leave feedback on \(pullRequest.displayNumber) using the composer below.")
                        .font(WPRMetrics.captionFont)
                        .foregroundStyle(palette.textDim)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
        }
    }

    /// Bottom pinned composer for posting new top-level pull request conversation comments.
    private func composerBar(palette: WPRPalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                WPRSectionLabel("Add Comment")
                if let account = signingAccount {
                    Text("as @\(account.login.isEmpty ? account.label : account.login)")
                        .font(WPRMetrics.monoSmallFont)
                        .foregroundStyle(palette.textDim)
                        .lineLimit(1)
                }
                Spacer()
            }

            WPRMarkdownEditor(
                text: $newCommentBody,
                placeholder: "Write a Markdown comment to preview.",
                minHeight: 56,
                maxHeight: 120,
                onOpenURL: onOpenInBrowser
            )
            .accessibilityLabel("New pull request comment")

            if let composerError {
                Text(composerError)
                    .font(WPRMetrics.captionFont)
                    .foregroundStyle(palette.bad)
            } else if let composerConfirmation {
                HStack(spacing: 5) {
                    Circle().fill(palette.ok).frame(width: 6, height: 6)
                    Text(composerConfirmation)
                        .font(WPRMetrics.captionFont)
                        .foregroundStyle(palette.ok)
                }
            }

            HStack {
                Spacer()
                Button("Clear") {
                    newCommentBody = ""
                    composerError = nil
                    composerConfirmation = nil
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))
                .disabled(isPostingComment || newCommentBody.isEmpty)

                Button {
                    submitNewComment()
                } label: {
                    HStack(spacing: 5) {
                        if isPostingComment {
                            ProgressView().controlSize(.small)
                        }
                        Text("Post Comment")
                    }
                }
                .buttonStyle(WPRPrimaryButtonStyle())
                .disabled(isPostingComment || newCommentBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(palette.bar)
    }

    /// Posts the composer text as a new PR conversation comment.
    private func submitNewComment() {
        let trimmed = newCommentBody.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        composerError = nil
        composerConfirmation = nil
        isPostingComment = true

        Task {
            defer { isPostingComment = false }
            do {
                try await store.postComment(for: pullRequest, body: trimmed)
                newCommentBody = ""
                composerConfirmation = "Comment posted to \(pullRequest.displayNumber)."
            } catch {
                composerError = error.localizedDescription
            }
        }
    }
}
