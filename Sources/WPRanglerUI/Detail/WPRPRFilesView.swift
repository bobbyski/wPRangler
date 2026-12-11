// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Full in-app Pull Request Files Changed view featuring accordion file cards (defaulting to files
/// with comments expanded), **Inline / Side-by-Side** layout toggle, configurable context lines
/// (`1`, `2`, `3`, `5`, `10`, `25`, `All`), **Open All / Close All / With Comments** controls,
/// inline review threads (resolved collapsed by default), and click-any-line commenting.
public struct WPRPRFilesView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Central pull request store managing changed files, comments, and lazy full-file fetches.
    @Bindable public var store: PRStore
    /// Pull request whose file diffs are being inspected.
    public let pullRequest: PullRequest
    /// Optional callback jumping directly to a comment anchor inside the Embedded Web View.
    public var onJumpToComment: ((URL) -> Void)?
    /// Callback invoked when opening a link in the account's preferred external browser.
    public var onOpenInBrowser: (URL) -> Void
    /// Callback switching to the Embedded Web View tab for binary or oversized diffs.
    public var onOpenEmbeddedWeb: () -> Void

    @AppStorage("wpr.diffLayoutMode") private var layoutModeRaw: String = PRDiffLayoutMode.inline.rawValue
    @AppStorage("wpr.diffContextLevel") private var contextLevelRaw: String = PRDiffContextLevel.c3.rawValue

    @State private var expandedFilePaths: Set<String> = []
    @State private var userManuallyAdjustedAccordion: Bool = false

    /// Creates a native accordion Files diff view for a pull request.
    ///
    /// - Parameters:
    ///   - store: Central pull request store.
    ///   - pullRequest: Target pull request to inspect.
    ///   - onJumpToComment: Optional handler jumping to a comment anchor in Embedded Web View.
    ///   - onOpenInBrowser: Handler opening URLs in the account's preferred external browser.
    ///   - onOpenEmbeddedWeb: Handler switching the detail inspector to Embedded Web View.
    public init(
        store: PRStore,
        pullRequest: PullRequest,
        onJumpToComment: ((URL) -> Void)? = nil,
        onOpenInBrowser: @escaping (URL) -> Void,
        onOpenEmbeddedWeb: @escaping () -> Void
    ) {
        self.store = store
        self.pullRequest = pullRequest
        self.onJumpToComment = onJumpToComment
        self.onOpenInBrowser = onOpenInBrowser
        self.onOpenEmbeddedWeb = onOpenEmbeddedWeb
    }

    private var layoutMode: PRDiffLayoutMode {
        PRDiffLayoutMode(rawValue: layoutModeRaw) ?? .inline
    }

    private var layoutModeBinding: Binding<PRDiffLayoutMode> {
        Binding(
            get: { PRDiffLayoutMode(rawValue: layoutModeRaw) ?? .inline },
            set: { layoutModeRaw = $0.rawValue }
        )
    }

    private var contextLevel: PRDiffContextLevel {
        PRDiffContextLevel(rawValue: contextLevelRaw) ?? .c3
    }

    private var filesWithCommentPaths: Set<String> {
        Set(
            pullRequest.changedFiles
                .map(\.filename)
                .filter { !store.reviewThreads(for: pullRequest.id, path: $0).isEmpty }
        )
    }

    /// Renders the diff toolbar and scrollable accordion list of changed files.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        let isLoadingFiles = store.loadingFilesPRIDs.contains(pullRequest.id)

        VStack(spacing: 0) {
            controlsBar(palette: palette, isLoadingFiles: isLoadingFiles)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if isLoadingFiles && pullRequest.changedFiles.isEmpty {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Loading changed files and diff patches…")
                                .font(WPRMetrics.secondaryFont)
                                .foregroundStyle(palette.textDim)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                    } else if pullRequest.changedFiles.isEmpty {
                        WPRCard {
                            HStack(spacing: 10) {
                                Text(verbatim: "\(pullRequest.changedFileCount) file(s) changed (+\(pullRequest.additions) −\(pullRequest.deletions)).")
                                    .font(WPRMetrics.secondaryFont)
                                    .foregroundStyle(palette.textDim)
                                Spacer()
                                Button("Open Embedded Web View") {
                                    onOpenEmbeddedWeb()
                                }
                                .buttonStyle(WPRGlassButtonStyle(compact: true))
                            }
                        }
                    } else {
                        ForEach(pullRequest.changedFiles) { file in
                            fileAccordionCard(file: file, palette: palette)
                        }
                    }
                }
                .padding(12)
            }
            .background(palette.surfaceOpaque)
        }
        .task(id: pullRequest.id) {
            userManuallyAdjustedAccordion = false
            expandedFilePaths = filesWithCommentPaths
            async let loadFiles: Void = store.loadChangedFilesIfNeeded(for: pullRequest)
            async let loadComments: Void = store.loadCommentThreads(for: pullRequest)
            _ = await (loadFiles, loadComments)
            if !userManuallyAdjustedAccordion {
                expandedFilePaths = filesWithCommentPaths
            }
        }
        .onChange(of: store.commentThreads(for: pullRequest.id).count) { _, _ in
            if !userManuallyAdjustedAccordion {
                expandedFilePaths = filesWithCommentPaths
            }
        }
        .onChange(of: pullRequest.changedFiles.count) { _, _ in
            if !userManuallyAdjustedAccordion {
                expandedFilePaths = filesWithCommentPaths
            }
        }
    }

    // MARK: - Controls Toolbar

    /// Top control strip offering Inline/Side-by-Side toggle, Context popup menu, and Open/Close/Comments Only buttons.
    private func controlsBar(palette: WPRPalette, isLoadingFiles: Bool) -> some View {
        let commentedCount = filesWithCommentPaths.count

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                WPRSegmentedControl(
                    options: PRDiffLayoutMode.allCases,
                    selection: layoutModeBinding
                ) { option in
                    Text(option.displayTitle)
                }

                Menu {
                    ForEach(PRDiffContextLevel.allCases) { option in
                        Button {
                            contextLevelRaw = option.rawValue
                        } label: {
                            HStack {
                                Text(option.menuTitle)
                                if option == contextLevel {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text("Context: \(contextLevel.shortLabel)")
                            .font(WPRMetrics.captionFont.weight(.medium))
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(palette.textDim)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                            .fill(palette.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                            .strokeBorder(palette.lineStrong, lineWidth: 1)
                            .allowsHitTesting(false)
                    )
                }
                #if os(macOS)
                .menuStyle(.borderlessButton)
                #endif
                .fixedSize(horizontal: true, vertical: false)
                .help("Number of unchanged context lines shown before and after each change")

                Rectangle()
                    .fill(palette.lineStrong)
                    .frame(width: 1, height: 16)

                Button("Open All") {
                    userManuallyAdjustedAccordion = true
                    withAnimation(.easeInOut(duration: 0.16)) {
                        expandedFilePaths = Set(pullRequest.changedFiles.map(\.filename))
                    }
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))
                .disabled(pullRequest.changedFiles.isEmpty)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

                Button("Close All") {
                    userManuallyAdjustedAccordion = true
                    withAnimation(.easeInOut(duration: 0.16)) {
                        expandedFilePaths = []
                    }
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))
                .disabled(expandedFilePaths.isEmpty)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

                Button(commentedCount > 0 ? "Comments Only (\(commentedCount))" : "Comments Only") {
                    userManuallyAdjustedAccordion = true
                    withAnimation(.easeInOut(duration: 0.16)) {
                        expandedFilePaths = filesWithCommentPaths
                    }
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))
                .disabled(pullRequest.changedFiles.isEmpty)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .help("Restore default view: expand only files with comments")

                Button {
                    Task {
                        async let f: Void = store.loadChangedFilesIfNeeded(for: pullRequest, force: true)
                        async let c: Void = store.loadCommentThreads(for: pullRequest, force: true)
                        _ = await (f, c)
                    }
                } label: {
                    if isLoadingFiles {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                    }
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))
                .disabled(isLoadingFiles)
                .help("Refresh diffs and inline comments")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(palette.bar)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.lineStrong).frame(height: 1)
        }
    }

    // MARK: - Accordion File Card

    private func fileAccordionCard(file: PRChangedFile, palette: WPRPalette) -> some View {
        let isExpanded = expandedFilePaths.contains(file.filename)
        let threads = store.reviewThreads(for: pullRequest.id, path: file.filename)
        let unresolvedCount = threads.filter { !$0.isResolved }.count
        let resolvedCount = threads.filter(\.isResolved).count

        return VStack(alignment: .leading, spacing: 0) {
            Button {
                userManuallyAdjustedAccordion = true
                withAnimation(.easeInOut(duration: 0.16)) {
                    if isExpanded {
                        expandedFilePaths.remove(file.filename)
                    } else {
                        expandedFilePaths.insert(file.filename)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.textDim)
                        .frame(width: 12)

                    Text(file.statusLetter)
                        .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(statusColor(for: file.statusLetter, palette: palette))
                        .frame(width: 16, height: 16)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(statusColor(for: file.statusLetter, palette: palette).opacity(0.14))
                        )

                    VStack(alignment: .leading, spacing: 1) {
                        Text(file.filename)
                            .font(WPRMetrics.monoSmallFont)
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let previous = file.previousFilename, previous != file.filename {
                            Text("renamed from \(previous)")
                                .font(.system(size: 10))
                                .foregroundStyle(palette.textDim)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: 6)

                    if unresolvedCount > 0 {
                        WPRChip(
                            "\(unresolvedCount) \(unresolvedCount == 1 ? "comment" : "comments")",
                            tone: .warn,
                            showDot: true
                        )
                    }
                    if resolvedCount > 0 {
                        WPRChip("\(resolvedCount) resolved", tone: .ok)
                    }

                    if file.additions > 0 {
                        Text(verbatim: "+\(file.additions)")
                            .font(WPRMetrics.monoSmallFont)
                            .foregroundStyle(palette.ok)
                    }
                    if file.deletions > 0 {
                        Text(verbatim: "−\(file.deletions)")
                            .font(WPRMetrics.monoSmallFont)
                            .foregroundStyle(palette.bad)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(palette.bar)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                WPRFileDiffBodyView(
                    store: store,
                    pullRequest: pullRequest,
                    file: file,
                    layoutMode: layoutMode,
                    contextLevel: contextLevel,
                    onJumpToComment: onJumpToComment,
                    onOpenInBrowser: onOpenInBrowser,
                    onOpenEmbeddedWeb: onOpenEmbeddedWeb
                )
            }
        }
        .background(palette.surfaceOpaque)
        .clipShape(RoundedRectangle(cornerRadius: WPRMetrics.radiusControl, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusControl, style: .continuous)
                .strokeBorder(unresolvedCount > 0 ? palette.warn.opacity(0.55) : palette.lineStrong, lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    private func statusColor(for letter: String, palette: WPRPalette) -> Color {
        switch letter {
        case "A": return palette.ok
        case "D": return palette.bad
        case "R": return palette.secondary
        default: return palette.info
        }
    }
}
