// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Shared card rendering an inline code review thread or general PR conversation comment.
///
/// Resolved review threads start **collapsed by default** in both the Comments tab and the
/// inline Files diff viewer so unresolved issues immediately stand out, and expand on click.
struct WPRCommentThreadCard: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    @Bindable var store: PRStore
    let pullRequest: PullRequest
    let thread: PRCommentThread
    var showFileLocation: Bool = true
    let onJumpToComment: ((URL) -> Void)?
    let onOpenInBrowser: (URL) -> Void

    @State private var isExpanded: Bool
    @State private var isReplying: Bool = false
    @State private var replyText: String = ""
    @State private var isSubmittingReply: Bool = false
    @State private var isTogglingResolved: Bool = false
    @State private var editingCommentID: String?
    @State private var editingCommentDraft: String = ""
    @State private var isSavingCommentEdit: Bool = false
    @State private var actionError: String?

    init(
        store: PRStore,
        pullRequest: PullRequest,
        thread: PRCommentThread,
        showFileLocation: Bool = true,
        onJumpToComment: ((URL) -> Void)?,
        onOpenInBrowser: @escaping (URL) -> Void
    ) {
        self.store = store
        self.pullRequest = pullRequest
        self.thread = thread
        self.showFileLocation = showFileLocation
        self.onJumpToComment = onJumpToComment
        self.onOpenInBrowser = onOpenInBrowser
        self._isExpanded = State(initialValue: !thread.isResolved)
    }

    var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        WPRCard(opaque: true) {
            VStack(alignment: .leading, spacing: 9) {
                if thread.isResolved && !isExpanded {
                    collapsedResolvedBar(palette: palette)
                } else {
                    headerRow(palette: palette)

                    ForEach(Array(thread.comments.enumerated()), id: \.element.id) { index, comment in
                        commentRow(comment: comment, isReply: index > 0, palette: palette)
                    }

                    if let actionError {
                        Text(actionError)
                            .font(WPRMetrics.captionFont)
                            .foregroundStyle(palette.bad)
                    }

                    if thread.kind == .reviewThread {
                        replyArea(palette: palette)
                    }
                }
            }
        }
        .opacity(thread.isResolved && !isExpanded ? 0.86 : 1.0)
        .onChange(of: thread.isResolved) { _, nowResolved in
            withAnimation(.easeInOut(duration: 0.16)) {
                isExpanded = !nowResolved
            }
        }
    }

    /// Compact single-line disclosure bar shown by default for resolved review threads.
    private func collapsedResolvedBar(palette: WPRPalette) -> some View {
        let preview = collapsedPreviewText
        let countLabel = thread.comments.count == 1 ? "1 comment" : "\(thread.comments.count) comments"

        return HStack(spacing: 7) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isExpanded = true
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.textDim)
                        .frame(width: 11)

                    WPRChip("Resolved", tone: .ok, showDot: true)

                    if showFileLocation, let location = thread.locationLabel {
                        Text(location)
                            .font(WPRMetrics.monoSmallFont)
                            .foregroundStyle(palette.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else if let line = thread.line {
                        Text(verbatim: "L\(line)")
                            .font(WPRMetrics.monoSmallFont)
                            .foregroundStyle(palette.textDim)
                    }

                    if let root = thread.rootComment {
                        Text("@\(root.authorLogin)")
                            .font(WPRMetrics.monoSmallFont)
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                    }

                    if !preview.isEmpty {
                        Text(preview)
                            .font(WPRMetrics.captionFont)
                            .foregroundStyle(palette.textDim)
                            .lineLimit(1)
                            .truncationMode(.tail)
                    }

                    Spacer(minLength: 4)

                    Text(countLabel)
                        .font(WPRMetrics.captionFont)
                        .foregroundStyle(palette.textDim)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Click to expand resolved conversation")

            if thread.supportsResolutionToggle {
                Button {
                    toggleResolved()
                } label: {
                    HStack(spacing: 4) {
                        if isTogglingResolved {
                            ProgressView().controlSize(.small)
                        }
                        Text("Unresolve")
                    }
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))
                .disabled(isTogglingResolved)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
            }
        }
    }

    /// Plain single-line summary of the root comment for the collapsed resolved banner.
    private var collapsedPreviewText: String {
        guard let body = thread.rootComment?.body else { return "" }
        let stripped = MarkdownHTMLPreprocessor.stripAllHTMLTags(
            MarkdownBlockParser.stripHTMLComments(body)
        )
        return MarkdownHTMLPreprocessor.decodeHTMLEntities(stripped)
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Thread header with collapse chevron (when resolved), file/line path, status chip, and Resolve/Unresolve action.
    private func headerRow(palette: WPRPalette) -> some View {
        HStack(spacing: 6) {
            if thread.isResolved {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isExpanded = false
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.textDim)
                        .frame(width: 14, height: 14)
                }
                .buttonStyle(.plain)
                .help("Collapse resolved conversation")
            }

            if thread.kind == .reviewThread {
                if showFileLocation, let location = thread.locationLabel {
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
                } else if let line = thread.line {
                    let sideLabel = thread.diffSide == .left ? "Base L\(line)" : "Line \(line)"
                    WPRChip(sideLabel, tone: .violet, monospaced: true)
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

    /// Inline reply button or Source/Preview reply composer for review threads.
    @ViewBuilder
    private func replyArea(palette: WPRPalette) -> some View {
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

    /// Single comment row inside a thread card, rendered as Markdown/HTML with in-place Source-mode editing.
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
