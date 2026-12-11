// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Target line and diff side selected when clicking a diff line to compose an inline review comment.
struct WPRDiffCommentTarget: Equatable, Hashable {
    let line: Int
    let side: PRDiffSide
}

/// Renders an expanded file's diff hunks in **Inline** or **Side-by-Side** layout, with inline
/// review comment threads (resolved collapsed by default) and click-to-comment support on any line.
struct WPRFileDiffBodyView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    @Bindable var store: PRStore
    let pullRequest: PullRequest
    let file: PRChangedFile
    let layoutMode: PRDiffLayoutMode
    let contextLevel: PRDiffContextLevel
    let onJumpToComment: ((URL) -> Void)?
    let onOpenInBrowser: (URL) -> Void
    let onOpenEmbeddedWeb: () -> Void

    @State private var activeCommentTarget: WPRDiffCommentTarget?
    @State private var commentDraft: String = ""
    @State private var isPostingComment: Bool = false
    @State private var commentError: String?

    private var fileThreads: [PRCommentThread] {
        store.reviewThreads(for: pullRequest.id, path: file.filename)
    }

    private var fullHeadContent: String? {
        guard file.status.lowercased() != "removed" else { return nil }
        return store.fileContent(for: pullRequest, path: file.filename)
    }

    private var isLoadingFullContext: Bool {
        guard contextLevel.requiresFullFile, !pullRequest.headSHA.isEmpty else { return false }
        let key = PRStore.fileContentCacheKey(
            pullRequestID: pullRequest.id,
            ref: pullRequest.headSHA,
            path: file.filename
        )
        return store.loadingFileContentKeys.contains(key)
    }

    private var hunks: [PRDiffHunk] {
        UnifiedDiffParser.hunks(
            from: file.patch,
            fullHeadContent: fullHeadContent,
            context: contextLevel
        )
    }

    var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        let currentHunks = hunks
        let matchedIDs = matchedThreadIDs(across: currentHunks)
        let unmatchedThreads = fileThreads.filter { !matchedIDs.contains($0.id) }

        VStack(alignment: .leading, spacing: 0) {
            if !unmatchedThreads.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    WPRSectionLabel("File & Outdated Comments (\(unmatchedThreads.count))")
                    ForEach(unmatchedThreads) { thread in
                        WPRCommentThreadCard(
                            store: store,
                            pullRequest: pullRequest,
                            thread: thread,
                            showFileLocation: false,
                            onJumpToComment: onJumpToComment,
                            onOpenInBrowser: onOpenInBrowser
                        )
                    }
                }
                .padding(10)
                .background(palette.surfaceSunken.opacity(0.45))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(palette.line).frame(height: 1)
                }
            }

            if currentHunks.isEmpty {
                noPatchFallback(palette: palette)
            } else {
                ForEach(currentHunks) { hunk in
                    hunkHeaderBar(hunk: hunk, palette: palette)

                    switch layoutMode {
                    case .inline:
                        inlineHunkContent(hunk: hunk, palette: palette)
                    case .sideBySide:
                        sideBySideHunkContent(hunk: hunk, palette: palette)
                    }
                }
            }
        }
        .task(id: "\(pullRequest.id)|\(file.filename)|\(contextLevel.rawValue)") {
            if contextLevel.requiresFullFile && file.status.lowercased() != "removed" {
                await store.loadFileContentIfNeeded(for: pullRequest, path: file.filename)
            }
        }
    }

    // MARK: - Hunk Header & No-Patch Fallback

    private func hunkHeaderBar(hunk: PRDiffHunk, palette: WPRPalette) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: hunk.header)
                .font(WPRMetrics.monoSmallFont)
                .foregroundStyle(palette.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if isLoadingFullContext {
                HStack(spacing: 4) {
                    ProgressView().controlSize(.mini)
                    Text("Loading full context…")
                        .font(.system(size: 10))
                        .foregroundStyle(palette.textDim)
                }
            } else {
                Text("Click any line to comment")
                    .font(.system(size: 10))
                    .foregroundStyle(palette.textDim)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(palette.surfaceSunken)
        .overlay(alignment: .top) {
            Rectangle().fill(palette.line).frame(height: 1)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.line).frame(height: 1)
        }
    }

    private func noPatchFallback(palette: WPRPalette) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text.magnifyingglass")
                .font(.system(size: 13))
                .foregroundStyle(palette.textDim)
            Text(file.status.lowercased() == "renamed" && file.additions == 0 && file.deletions == 0
                 ? "File renamed without content changes."
                 : "Diff patch unavailable for this file (binary, generated, or truncated by GitHub).")
                .font(WPRMetrics.secondaryFont)
                .foregroundStyle(palette.textDim)
            Spacer()
            Button("View in Web Tab") {
                onOpenEmbeddedWeb()
            }
            .buttonStyle(WPRGlassButtonStyle(compact: true))
        }
        .padding(12)
        .background(palette.surfaceOpaque)
    }

    // MARK: - Inline Diff Rendering

    private func inlineHunkContent(hunk: PRDiffHunk, palette: WPRPalette) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(hunk.lines) { line in
                let target = line.commentLineNumber.map {
                    WPRDiffCommentTarget(line: $0, side: line.commentSide)
                }
                let isSelected = (target != nil && activeCommentTarget == target)
                let lineThreads = threads(matching: line)

                WPRInlineDiffLineRow(
                    line: line,
                    isSelectedForComment: isSelected,
                    palette: palette,
                    onSelectLine: {
                        if let target {
                            toggleComposer(for: target)
                        }
                    }
                )

                if !lineThreads.isEmpty {
                    inlineThreadsStack(lineThreads, palette: palette)
                }

                if isSelected, let target {
                    inlineComposerCard(for: target, palette: palette)
                }
            }
        }
    }

    // MARK: - Side-by-Side Diff Rendering

    private func sideBySideHunkContent(hunk: PRDiffHunk, palette: WPRPalette) -> some View {
        let rows = UnifiedDiffParser.sideBySideRows(for: hunk)

        return VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                let leftTarget: WPRDiffCommentTarget? = row.left?.oldLineNumber.map {
                    WPRDiffCommentTarget(line: $0, side: row.left?.kind == .deletion ? .left : .right)
                }
                let rightTarget: WPRDiffCommentTarget? = row.right?.newLineNumber.map {
                    WPRDiffCommentTarget(line: $0, side: .right)
                }
                let isLeftSelected = (leftTarget != nil && activeCommentTarget == leftTarget)
                let isRightSelected = (rightTarget != nil && activeCommentTarget == rightTarget)
                let rowThreads = threads(matching: row)

                HStack(alignment: .top, spacing: 0) {
                    WPRSplitDiffCell(
                        line: row.left,
                        lineNumber: row.left?.oldLineNumber,
                        isSelectedForComment: isLeftSelected,
                        palette: palette,
                        onSelect: {
                            if let leftTarget {
                                toggleComposer(for: leftTarget)
                            }
                        }
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Rectangle()
                        .fill(palette.lineStrong)
                        .frame(width: 1)

                    WPRSplitDiffCell(
                        line: row.right,
                        lineNumber: row.right?.newLineNumber,
                        isSelectedForComment: isRightSelected,
                        palette: palette,
                        onSelect: {
                            if let rightTarget {
                                toggleComposer(for: rightTarget)
                            }
                        }
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !rowThreads.isEmpty {
                    inlineThreadsStack(rowThreads, palette: palette)
                }

                if isLeftSelected, let leftTarget {
                    inlineComposerCard(for: leftTarget, palette: palette)
                } else if isRightSelected, let rightTarget {
                    inlineComposerCard(for: rightTarget, palette: palette)
                }
            }
        }
    }

    // MARK: - Inline Threads & Composer

    private func inlineThreadsStack(_ threads: [PRCommentThread], palette: WPRPalette) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(threads) { thread in
                WPRCommentThreadCard(
                    store: store,
                    pullRequest: pullRequest,
                    thread: thread,
                    showFileLocation: false,
                    onJumpToComment: onJumpToComment,
                    onOpenInBrowser: onOpenInBrowser
                )
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(palette.surfaceSunken.opacity(0.45))
        .overlay(alignment: .top) {
            Rectangle().fill(palette.line).frame(height: 1)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.line).frame(height: 1)
        }
    }

    private func inlineComposerCard(for target: WPRDiffCommentTarget, palette: WPRPalette) -> some View {
        let sideLabel = target.side == .left ? "Base (Left)" : "Head (Right)"

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                WPRChip("Line \(target.line)", tone: .ember, monospaced: true)
                Text(verbatim: "\(file.filename) · \(sideLabel)")
                    .font(WPRMetrics.monoSmallFont)
                    .foregroundStyle(palette.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Button {
                    closeComposer()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(palette.textDim)
                }
                .buttonStyle(.plain)
                .help("Cancel inline comment")
            }

            WPRMarkdownEditor(
                text: $commentDraft,
                placeholder: "Write a Markdown review comment on line \(target.line).",
                minHeight: 60,
                maxHeight: 140,
                onOpenURL: onOpenInBrowser
            )

            if let commentError {
                Text(commentError)
                    .font(WPRMetrics.captionFont)
                    .foregroundStyle(palette.bad)
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    closeComposer()
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))
                .disabled(isPostingComment)

                Button {
                    submitInlineComment(for: target)
                } label: {
                    HStack(spacing: 4) {
                        if isPostingComment {
                            ProgressView().controlSize(.small)
                        }
                        Text("Add Comment")
                    }
                }
                .buttonStyle(WPRPrimaryButtonStyle())
                .disabled(isPostingComment || commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(10)
        .background(palette.surfaceOpaque)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(palette.accent)
                .frame(width: 3)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .top) {
            Rectangle().fill(palette.lineStrong).frame(height: 1)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.lineStrong).frame(height: 1)
        }
    }

    // MARK: - Thread Matching & Actions

    private func threads(matching line: PRDiffLine) -> [PRCommentThread] {
        fileThreads.filter { thread in
            guard let threadLine = thread.line else { return false }
            if thread.diffSide == .left {
                return line.kind != .addition && line.oldLineNumber == threadLine
            }
            return line.kind != .deletion && line.newLineNumber == threadLine
        }
    }

    private func threads(matching row: PRSideBySideRow) -> [PRCommentThread] {
        var result: [PRCommentThread] = []
        var seen: Set<String> = []

        if let left = row.left {
            for thread in fileThreads where thread.diffSide == .left && thread.line == left.oldLineNumber {
                if seen.insert(thread.id).inserted {
                    result.append(thread)
                }
            }
        }
        if let right = row.right {
            for thread in fileThreads where thread.diffSide != .left && thread.line == right.newLineNumber {
                if seen.insert(thread.id).inserted {
                    result.append(thread)
                }
            }
        }
        return result
    }

    private func matchedThreadIDs(across hunks: [PRDiffHunk]) -> Set<String> {
        var ids: Set<String> = []
        for hunk in hunks {
            for line in hunk.lines {
                for thread in threads(matching: line) {
                    ids.insert(thread.id)
                }
            }
        }
        return ids
    }

    private func toggleComposer(for target: WPRDiffCommentTarget) {
        if activeCommentTarget == target {
            closeComposer()
        } else {
            activeCommentTarget = target
            commentError = nil
        }
    }

    private func closeComposer() {
        activeCommentTarget = nil
        commentDraft = ""
        commentError = nil
    }

    private func submitInlineComment(for target: WPRDiffCommentTarget) {
        let trimmed = commentDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        commentError = nil
        isPostingComment = true

        Task {
            defer { isPostingComment = false }
            do {
                try await store.postInlineReviewComment(
                    for: pullRequest,
                    path: file.filename,
                    line: target.line,
                    side: target.side,
                    body: trimmed
                )
                closeComposer()
            } catch {
                commentError = error.localizedDescription
            }
        }
    }
}

/// Single clickable unified diff line row in Inline mode with old/new line numbers and hover `+` indicator.
private struct WPRInlineDiffLineRow: View {
    let line: PRDiffLine
    let isSelectedForComment: Bool
    let palette: WPRPalette
    let onSelectLine: () -> Void

    @State private var isHovering: Bool = false

    var body: some View {
        Button(action: onSelectLine) {
            HStack(alignment: .firstTextBaseline, spacing: 0) {
                // Old & New line number gutters
                Text(verbatim: line.oldLineNumber.map(String.init) ?? "")
                    .font(WPRMetrics.monoSmallFont)
                    .foregroundStyle(palette.textDim)
                    .frame(width: 38, alignment: .trailing)
                    .padding(.trailing, 6)

                Text(verbatim: line.newLineNumber.map(String.init) ?? "")
                    .font(WPRMetrics.monoSmallFont)
                    .foregroundStyle(palette.textDim)
                    .frame(width: 38, alignment: .trailing)
                    .padding(.trailing, 6)

                // Hover/active add-comment affordance
                Image(systemName: isSelectedForComment ? "plus.bubble.fill" : "plus.bubble")
                    .font(.system(size: 10))
                    .foregroundStyle(isSelectedForComment ? palette.accent : palette.secondary)
                    .opacity(isSelectedForComment || isHovering ? 1.0 : 0.0)
                    .frame(width: 16)

                // Diff marker (+ / - / space)
                Text(verbatim: marker)
                    .font(WPRMetrics.monoSmallFont)
                    .foregroundStyle(markerColor)
                    .frame(width: 14, alignment: .center)

                // Code text
                Text(verbatim: line.text.isEmpty ? " " : line.text)
                    .font(WPRMetrics.monoSmallFont)
                    .foregroundStyle(palette.text)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 8)
            }
            .padding(.vertical, 2)
            .background(rowBackground)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(macOS)
        .onHover { isHovering = $0 }
        #endif
    }

    private var marker: String {
        switch line.kind {
        case .addition: return "+"
        case .deletion: return "−"
        case .context: return " "
        }
    }

    private var markerColor: Color {
        switch line.kind {
        case .addition: return palette.ok
        case .deletion: return palette.bad
        case .context: return palette.textDim
        }
    }

    private var rowBackground: Color {
        if isSelectedForComment {
            return palette.accentWash
        }
        switch line.kind {
        case .addition:
            return isHovering ? palette.ok.opacity(0.20) : palette.ok.opacity(0.12)
        case .deletion:
            return isHovering ? palette.bad.opacity(0.20) : palette.bad.opacity(0.12)
        case .context:
            return isHovering ? palette.surfaceSunken.opacity(0.65) : palette.surfaceOpaque
        }
    }
}

/// Single half-row cell (left base or right head) in Side-by-Side diff mode.
private struct WPRSplitDiffCell: View {
    let line: PRDiffLine?
    let lineNumber: Int?
    let isSelectedForComment: Bool
    let palette: WPRPalette
    let onSelect: () -> Void

    @State private var isHovering: Bool = false

    var body: some View {
        if let line {
            Button(action: onSelect) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(verbatim: lineNumber.map(String.init) ?? "")
                        .font(WPRMetrics.monoSmallFont)
                        .foregroundStyle(palette.textDim)
                        .frame(width: 34, alignment: .trailing)
                        .padding(.trailing, 5)

                    Image(systemName: isSelectedForComment ? "plus.bubble.fill" : "plus.bubble")
                        .font(.system(size: 9.5))
                        .foregroundStyle(isSelectedForComment ? palette.accent : palette.secondary)
                        .opacity(isSelectedForComment || isHovering ? 1.0 : 0.0)
                        .frame(width: 14)

                    Text(verbatim: line.kind == .addition ? "+" : (line.kind == .deletion ? "−" : " "))
                        .font(WPRMetrics.monoSmallFont)
                        .foregroundStyle(line.kind == .addition ? palette.ok : (line.kind == .deletion ? palette.bad : palette.textDim))
                        .frame(width: 12, alignment: .center)

                    Text(verbatim: line.text.isEmpty ? " " : line.text)
                        .font(WPRMetrics.monoSmallFont)
                        .foregroundStyle(palette.text)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.trailing, 6)
                }
                .padding(.vertical, 2)
                .background(cellBackground(for: line))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            #if os(macOS)
            .onHover { isHovering = $0 }
            #endif
        } else {
            // Empty counterpart filler cell when a line was only added or only deleted
            Text(verbatim: " ")
                .font(WPRMetrics.monoSmallFont)
                .padding(.vertical, 2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surfaceSunken.opacity(0.45))
        }
    }

    private func cellBackground(for line: PRDiffLine) -> Color {
        if isSelectedForComment {
            return palette.accentWash
        }
        switch line.kind {
        case .addition:
            return isHovering ? palette.ok.opacity(0.20) : palette.ok.opacity(0.12)
        case .deletion:
            return isHovering ? palette.bad.opacity(0.20) : palette.bad.opacity(0.12)
        case .context:
            return isHovering ? palette.surfaceSunken.opacity(0.65) : palette.surfaceOpaque
        }
    }
}
