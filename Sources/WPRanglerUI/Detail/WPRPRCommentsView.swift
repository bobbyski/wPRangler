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
                            PRCommentThreadCard(
                                store: store,
                                pullRequest: pullRequest,
                                thread: thread,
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
                composerConfirmation = "Comment posted to #\(pullRequest.number)."
            } catch {
                composerError = error.localizedDescription
            }
        }
    }
}

/// Card rendering a single inline review thread (with file location, resolved badge, reply composer,
/// and resolve/unresolve toggle) or a general PR conversation comment.
private struct PRCommentThreadCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    @Bindable var store: PRStore
    let pullRequest: PullRequest
    let thread: PRCommentThread
    let onJumpToComment: ((URL) -> Void)?
    let onOpenInBrowser: (URL) -> Void

    @State private var isReplying: Bool = false
    @State private var replyText: String = ""
    @State private var isSubmittingReply: Bool = false
    @State private var isTogglingResolved: Bool = false
    @State private var editingCommentID: String?
    @State private var editingCommentDraft: String = ""
    @State private var isSavingCommentEdit: Bool = false
    @State private var actionError: String?

    var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        WPRCard(opaque: true) {
            VStack(alignment: .leading, spacing: 9) {
                headerRow(palette: palette)

                // Root comment + nested replies
                ForEach(Array(thread.comments.enumerated()), id: \.element.id) { index, comment in
                    commentRow(comment: comment, isReply: index > 0, palette: palette)
                }

                if let actionError {
                    Text(actionError)
                        .font(WPRMetrics.captionFont)
                        .foregroundStyle(palette.bad)
                }

                // Inline reply composer for code review threads
                if thread.kind == .reviewThread {
                    if isReplying {
                        VStack(alignment: .leading, spacing: 6) {
                            WPRMarkdownEditor(
                                text: $replyText,
                                placeholder: "Write a Markdown reply to preview.",
                                minHeight: 52,
                                maxHeight: 110,
                                onOpenURL: onOpenInBrowser
                            )
                            HStack {
                                Spacer()
                                Button("Cancel") {
                                    isReplying = false
                                    replyText = ""
                                    actionError = nil
                                }
                                .buttonStyle(WPRGlassButtonStyle(compact: true))
                                .disabled(isSubmittingReply)

                                Button {
                                    submitReply()
                                } label: {
                                    HStack(spacing: 4) {
                                        if isSubmittingReply {
                                            ProgressView().controlSize(.small)
                                        }
                                        Text("Send Reply")
                                    }
                                }
                                .buttonStyle(WPRPrimaryButtonStyle())
                                .disabled(isSubmittingReply || replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                        .padding(.top, 2)
                    } else {
                        HStack {
                            Button("Reply") {
                                isReplying = true
                                actionError = nil
                            }
                            .buttonStyle(WPRGlassButtonStyle(compact: true))
                            Spacer()
                        }
                    }
                }
            }
        }
        .opacity(thread.isResolved ? 0.78 : 1.0)
    }

    /// Thread header with file/line path, resolved/unresolved status chip, and Resolve/Unresolve action.
    private func headerRow(palette: WPRPalette) -> some View {
        HStack(spacing: 6) {
            if thread.kind == .reviewThread {
                if let location = thread.locationLabel {
                    if let rootURL = thread.rootComment?.htmlURL, let onJumpToComment {
                        Button {
                            onJumpToComment(rootURL)
                        } label: {
                            Text(location)
                                .font(WPRMetrics.monoSmallFont)
                                .foregroundStyle(palette.secondary)
                                .underline()
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .buttonStyle(.plain)
                        .help("Jump directly to \(location) in Embedded Web View")
                    } else {
                        Text(location)
                            .font(WPRMetrics.monoSmallFont)
                            .foregroundStyle(palette.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                } else {
                    WPRChip("Review Thread", tone: .violet)
                }

                WPRChip(
                    thread.isResolved ? "Resolved" : "Unresolved",
                    tone: thread.isResolved ? .ok : .warn,
                    showDot: true
                )

                if thread.isOutdated {
                    WPRChip("Outdated", tone: .neutral)
                }

                Spacer(minLength: 4)

                if thread.supportsResolutionToggle {
                    Button {
                        toggleResolved()
                    } label: {
                        HStack(spacing: 4) {
                            if isTogglingResolved {
                                ProgressView().controlSize(.small)
                            }
                            Text(thread.isResolved ? "Unresolve" : "Resolve")
                        }
                    }
                    .buttonStyle(WPRGlassButtonStyle(compact: true))
                    .disabled(isTogglingResolved)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                }
            } else {
                WPRChip("Conversation", tone: .info)
                Spacer()
            }
        }
    }

    /// Single comment row inside a thread card, rendered as Markdown with in-place Source-mode editing.
    private func commentRow(comment: PRCommentItem, isReply: Bool, palette: WPRPalette) -> some View {
        let isEditingThis = (editingCommentID == comment.id)
        let canEdit = store.isDemoMode || comment.databaseID != nil

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text("@\(comment.authorLogin)")
                    .font(WPRMetrics.monoSmallFont)
                    .foregroundStyle(palette.text)
                Text("· \(PRFormattingHelpers.shortRelativeAge(from: comment.createdAt))")
                    .font(WPRMetrics.captionFont)
                    .foregroundStyle(palette.textDim)
                Spacer()
                if canEdit && !isEditingThis {
                    Button("Edit") {
                        editingCommentDraft = comment.body
                        editingCommentID = comment.id
                        actionError = nil
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(palette.textSecondary)
                    .help("Switch to Markdown source mode to edit this comment")
                }
                if let url = comment.htmlURL {
                    if let onJumpToComment {
                        Button("Jump to Comment") {
                            onJumpToComment(url)
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(palette.secondary)
                        .help("Jump directly to this comment in Embedded Web View")
                    }
                    Button {
                        onOpenInBrowser(url)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.textDim)
                    }
                    .buttonStyle(.plain)
                    .help("Open comment in external browser")
                }
            }

            if isEditingThis {
                VStack(alignment: .leading, spacing: 6) {
                    WPRMarkdownEditor(
                        text: $editingCommentDraft,
                        placeholder: "Write Markdown source to preview.",
                        minHeight: 64,
                        maxHeight: 160,
                        onOpenURL: onOpenInBrowser
                    )
                    HStack {
                        Spacer()
                        Button("Cancel") {
                            editingCommentID = nil
                            actionError = nil
                        }
                        .buttonStyle(WPRGlassButtonStyle(compact: true))
                        .disabled(isSavingCommentEdit)

                        Button {
                            saveCommentEdit(comment)
                        } label: {
                            HStack(spacing: 4) {
                                if isSavingCommentEdit {
                                    ProgressView().controlSize(.small)
                                }
                                Text("Save")
                            }
                        }
                        .buttonStyle(WPRPrimaryButtonStyle())
                        .disabled(isSavingCommentEdit || editingCommentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            } else {
                WPRMarkdownView(comment.body, onOpenURL: onOpenInBrowser)
            }
        }
        .padding(.leading, isReply ? 10 : 0)
        .overlay(alignment: .leading) {
            if isReply {
                Rectangle()
                    .fill(palette.lineStrong)
                    .frame(width: 2)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Saves an edited comment's Markdown source back to GitHub and returns to rendered mode.
    private func saveCommentEdit(_ comment: PRCommentItem) {
        let trimmed = editingCommentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        actionError = nil
        isSavingCommentEdit = true

        Task {
            defer { isSavingCommentEdit = false }
            do {
                try await store.updateComment(
                    for: pullRequest,
                    thread: thread,
                    comment: comment,
                    body: trimmed
                )
                editingCommentID = nil
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    /// Submits an inline reply to this review thread.
    private func submitReply() {
        let trimmed = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        actionError = nil
        isSubmittingReply = true

        Task {
            defer { isSubmittingReply = false }
            do {
                try await store.replyToCommentThread(for: pullRequest, thread: thread, body: trimmed)
                replyText = ""
                isReplying = false
            } catch {
                actionError = error.localizedDescription
            }
        }
    }

    /// Toggles the thread's resolved status on GitHub.
    private func toggleResolved() {
        actionError = nil
        isTogglingResolved = true

        Task {
            defer { isTogglingResolved = false }
            do {
                try await store.setCommentThreadResolved(
                    for: pullRequest,
                    thread: thread,
                    resolved: !thread.isResolved
                )
            } catch {
                actionError = error.localizedDescription
            }
        }
    }
}
