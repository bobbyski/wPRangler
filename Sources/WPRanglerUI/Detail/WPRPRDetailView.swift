// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Tabs available inside the PR Detail Inspector (styled as Freebird `.words` tabs).
public enum PRDetailTab: String, CaseIterable, Identifiable, Sendable {
    /// Pull request summary, reviewers, labels, submitted reviews, and quick review composer.
    case overview
    /// Inline review threads (with Hide Resolved filter and reply/resolve controls) and conversation comments.
    case comments
    /// List of CI check runs for the head commit.
    case checks
    /// Accordion changed files diff viewer with inline/side-by-side mode, context selector, and inline comments.
    case files
    /// Embedded `WKWebView` rendering the pull request directly on GitHub.
    case webView

    /// Stable identifier backed by the tab's raw string value.
    public var id: String { rawValue }

    /// Human-readable tab label displayed in the inspector tab bar.
    public var title: String {
        switch self {
        case .overview: return "Overview"
        case .comments: return "Comments"
        case .checks: return "Checks"
        case .files: return "Files"
        case .webView: return "Embedded Web View"
        }
    }
}

/// Pull Request detail inspector displaying metadata, CI checks, changed files summary,
/// embedded `WKWebView`, and the in-app Quick Review composer over the Freebird wash.
public struct WPRPRDetailView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Shared store used for loading changed files and submitting quick reviews.
    @Bindable public var store: PRStore
    /// Evaluated pull request with computed user-involvement metadata to inspect.
    public let evaluated: EvaluatedPullRequest
    /// Binding to the currently selected inspector tab.
    @Binding public var activeTab: PRDetailTab
    /// Callback invoked when opening the pull request or a check run URL externally.
    public var onOpenInBrowser: (URL) -> Void

    @State private var requestedWebURL: URL?
    @State private var isEditingDescription: Bool = false
    @State private var descriptionDraft: String = ""
    @State private var isSavingDescription: Bool = false
    @State private var descriptionError: String?
    @State private var isShowingLabelPicker: Bool = false
    @State private var isShowingReviewerPicker: Bool = false
    @State private var metadataError: String?

    /// Creates a pull request detail inspector view.
    ///
    /// - Parameters:
    ///   - store: Central pull request store powering file loading and quick review submission.
    ///   - evaluated: The evaluated pull request to display.
    ///   - activeTab: Binding controlling which detail tab is active.
    ///   - onOpenInBrowser: Closure invoked when opening a GitHub URL in the external browser.
    public init(
        store: PRStore,
        evaluated: EvaluatedPullRequest,
        activeTab: Binding<PRDetailTab>,
        onOpenInBrowser: @escaping (URL) -> Void
    ) {
        self.store = store
        self.evaluated = evaluated
        self._activeTab = activeTab
        self.onOpenInBrowser = onOpenInBrowser
    }

    private var pr: PullRequest { evaluated.pullRequest }

    /// Inspector header, tab strip, and active tab content with automatic changed-file loading.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        VStack(spacing: 0) {
            // Header
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(pr.title)
                        .font(WPRMetrics.titleFont)
                        .foregroundStyle(palette.text)
                        .lineLimit(2)
                    Spacer()
                    Text(pr.displayNumber)
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(palette.secondary)
                }

                HStack(spacing: 8) {
                    Text("@\(pr.authorLogin)")
                        .font(WPRMetrics.monoSmallFont)
                        .foregroundStyle(palette.textSecondary)
                    Text("\(pr.headBranch) → \(pr.baseBranch)")
                        .font(WPRMetrics.monoSmallFont)
                        .foregroundStyle(palette.secondary)
                        .lineLimit(1)
                    if pr.additions > 0 || pr.deletions > 0 {
                        Text(verbatim: "+\(pr.additions)")
                            .font(WPRMetrics.monoSmallFont)
                            .foregroundStyle(palette.ok)
                        Text(verbatim: "−\(pr.deletions)")
                            .font(WPRMetrics.monoSmallFont)
                            .foregroundStyle(palette.bad)
                    }
                    Spacer()
                    let browser = store.preferredBrowser(for: pr.accountID)
                    Button(browser == .system ? "Open in Browser ↗" : "Open in \(browser.displayTitle) ↗") {
                        onOpenInBrowser(pr.htmlURL)
                    }
                    .buttonStyle(WPRGlassButtonStyle(compact: true))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 8)

            // Freebird .words tab bar (2pt ember underline on active tab)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(PRDetailTab.allCases) { tab in
                        let isSelected = (activeTab == tab)
                        Button {
                            activeTab = tab
                        } label: {
                            HStack(spacing: 5) {
                                Text(tab.title)
                                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .regular))
                                    .foregroundStyle(isSelected ? palette.text : palette.textSecondary)
                                    .lineLimit(1)
                                if tab == .comments {
                                    let unresolved = store.unresolvedReviewThreadCount(for: pr.id)
                                    let total = store.commentThreads(for: pr.id).count
                                    if unresolved > 0 {
                                        WPRChip("\(unresolved)", tone: .warn)
                                    } else if total > 0 {
                                        WPRChip("\(total)", tone: .neutral)
                                    }
                                } else if tab == .checks && !pr.checkRuns.isEmpty {
                                    WPRChip("\(pr.passingCheckCount)/\(pr.checkRuns.count)", tone: pr.ciStatus == .failing ? .bad : (pr.ciStatus == .passing ? .ok : .warn))
                                } else if tab == .files && pr.changedFileCount > 0 {
                                    WPRChip("\(pr.changedFileCount)", tone: .neutral)
                                }
                            }
                            .padding(.vertical, 7)
                            .overlay(alignment: .bottom) {
                                if isSelected {
                                    Rectangle()
                                        .fill(palette.accent)
                                        .frame(height: 2)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
            .background(palette.bar)
            .overlay(alignment: .bottom) {
                Rectangle().fill(palette.lineStrong).frame(height: 1)
            }

            // Tab body
            switch activeTab {
            case .overview:
                overviewContent(palette: palette)
            case .comments:
                WPRPRCommentsView(
                    store: store,
                    pullRequest: pr,
                    onJumpToComment: { jumpToURL($0) },
                    onOpenInBrowser: onOpenInBrowser
                )
            case .checks:
                checksContent(palette: palette)
            case .files:
                WPRPRFilesView(
                    store: store,
                    pullRequest: pr,
                    onJumpToComment: { jumpToURL($0) },
                    onOpenInBrowser: onOpenInBrowser,
                    onOpenEmbeddedWeb: { activeTab = .webView }
                )
            case .webView:
                let account = store.allAccounts.first(where: { $0.id == pr.accountID })
                WPREmbeddedWebView(
                    pullRequest: pr,
                    requestedURL: requestedWebURL,
                    accountLabel: account.map { "\($0.label) (\($0.host))" },
                    preferredBrowser: account?.preferredBrowser ?? .system,
                    onOpenInBrowser: onOpenInBrowser
                )
            }
        }
        .task(id: pr.id) {
            requestedWebURL = nil
            isEditingDescription = false
            descriptionError = nil
            isShowingLabelPicker = false
            isShowingReviewerPicker = false
            metadataError = nil
            async let files: Void = store.loadChangedFilesIfNeeded(for: pr)
            async let comments: Void = store.loadCommentThreads(for: pr)
            _ = await (files, comments)
        }
    }

    /// Jumps directly to a specific GitHub review or comment anchor URL in the Embedded Web View
    /// (or the account's preferred external browser when `webOpenPreference == .defaultBrowser`).
    private func jumpToURL(_ url: URL) {
        switch store.preferences.webOpenPreference {
        case .embeddedWebView:
            requestedWebURL = url
            activeTab = .webView
        case .defaultBrowser:
            onOpenInBrowser(url)
        }
    }

    /// Builds the Overview tab showing the PR description, reviewers, teams, labels, reviews, and quick review form.
    private func overviewContent(palette: WPRPalette) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                // Summary & Metadata Card (Rendered Markdown with Source-mode Edit)
                WPRCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            WPRSectionLabel("Summary")
                            Spacer()
                            if !isEditingDescription {
                                Button("Edit") {
                                    descriptionDraft = pr.body
                                    descriptionError = nil
                                    isEditingDescription = true
                                }
                                .buttonStyle(WPRGlassButtonStyle(compact: true))
                                .help("Switch to Markdown source mode to edit the PR description")
                            }
                        }

                        if isEditingDescription {
                            VStack(alignment: .leading, spacing: 8) {
                                WPRMarkdownEditor(
                                    text: $descriptionDraft,
                                    placeholder: "No description provided.",
                                    minHeight: 110,
                                    maxHeight: 240,
                                    onOpenURL: onOpenInBrowser
                                )

                                if let descriptionError {
                                    Text(descriptionError)
                                        .font(WPRMetrics.captionFont)
                                        .foregroundStyle(palette.bad)
                                }

                                HStack {
                                    Spacer()
                                    Button("Cancel") {
                                        isEditingDescription = false
                                        descriptionError = nil
                                    }
                                    .buttonStyle(WPRGlassButtonStyle(compact: true))
                                    .disabled(isSavingDescription)

                                    Button {
                                        saveDescription()
                                    } label: {
                                        HStack(spacing: 5) {
                                            if isSavingDescription {
                                                ProgressView().controlSize(.small)
                                            }
                                            Text("Save Description")
                                        }
                                    }
                                    .buttonStyle(WPRPrimaryButtonStyle())
                                    .disabled(isSavingDescription)
                                }
                            }
                        } else {
                            WPRMarkdownView(
                                pr.body,
                                emptyPlaceholder: "No description provided.",
                                onOpenURL: onOpenInBrowser
                            )
                        }

                        Divider().overlay(palette.line)

                        // Approval Progress & Group Requirements
                        let approvalProgress = store.approvalProgress(for: pr)
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 6) {
                                WPRSectionLabel("Approvals")
                                if let ruleName = approvalProgress.appliedRuleName {
                                    WPRChip(ruleName, tone: .violet)
                                }
                                Spacer()
                                PRFormattingHelpers.approvalChip(for: approvalProgress)
                                    .help(approvalProgress.detailedBreakdownText)
                            }

                            if !approvalProgress.groups.isEmpty {
                                FlowChipLayout(spacing: 6) {
                                    ForEach(approvalProgress.groups) { group in
                                        let label = group.isSatisfied
                                            ? "✓ \(group.shortBadgeText)"
                                            : group.shortBadgeText
                                        let tone: WPRChipTone = group.isSatisfied
                                            ? .ok
                                            : (group.approvedCount > 0 ? .warn : .neutral)
                                        let tip = group.matchedReviewers.isEmpty
                                            ? "\(group.name): \(group.approvedCount)/\(group.requiredCount) approved"
                                            : "\(group.name): \(group.approvedCount)/\(group.requiredCount) approved by \(group.matchedReviewers.map { "@\($0)" }.joined(separator: ", "))"
                                        WPRChip(label, tone: tone, monospaced: true)
                                            .help(tip)
                                    }
                                }
                            }

                            if !approvalProgress.approvedReviewers.isEmpty {
                                Text("Approved by \(approvalProgress.approvedReviewers.map { "@\($0)" }.joined(separator: ", "))")
                                    .font(WPRMetrics.captionFont)
                                    .foregroundStyle(palette.textDim)
                            } else if !approvalProgress.hasRule {
                                Text("No approvals submitted yet.")
                                    .font(WPRMetrics.captionFont)
                                    .foregroundStyle(palette.textDim)
                            }
                        }

                        Divider().overlay(palette.line)

                        // Reviewers, Teams, Labels, and CI Summary
                        let viewerLogin = store.allAccounts.first(where: { $0.id == pr.accountID })?.login ?? ""
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 6) {
                                WPRSectionLabel("Reviewers, Teams & Labels")
                                Spacer()
                                Button {
                                    metadataError = nil
                                    isShowingReviewerPicker.toggle()
                                } label: {
                                    Label("Reviewer", systemImage: "plus")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .buttonStyle(WPRGlassButtonStyle(compact: true))
                                .help("Request or remove user and team reviewers")
                                .popover(isPresented: $isShowingReviewerPicker, arrowEdge: .bottom) {
                                    WPRReviewerPickerPopover(store: store, pullRequest: pr)
                                }

                                Button {
                                    metadataError = nil
                                    isShowingLabelPicker.toggle()
                                } label: {
                                    Label("Label", systemImage: "plus")
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                .buttonStyle(WPRGlassButtonStyle(compact: true))
                                .help("Add or remove labels on this pull request")
                                .popover(isPresented: $isShowingLabelPicker, arrowEdge: .bottom) {
                                    WPRLabelPickerPopover(store: store, pullRequest: pr)
                                }
                            }

                            if let metadataError {
                                Text(metadataError)
                                    .font(WPRMetrics.captionFont)
                                    .foregroundStyle(palette.bad)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            FlowChipLayout(spacing: 6) {
                                ForEach(pr.requestedReviewerLogins, id: \.self) { login in
                                    let isViewer = !viewerLogin.isEmpty
                                        && login.caseInsensitiveCompare(viewerLogin) == .orderedSame
                                    WPRChip(
                                        isViewer ? "Requested: You" : "Requested: @\(login)",
                                        tone: isViewer ? .ember : .warn,
                                        onRemove: { removeRequestedReviewer(login) }
                                    )
                                    .help("Pending review request for @\(login). Click × to cancel request.")
                                }
                                ForEach(pr.requestedTeams) { team in
                                    WPRChip(
                                        team.displayHandle,
                                        tone: .violet,
                                        monospaced: true,
                                        onRemove: { removeRequestedTeam(team.slug) }
                                    )
                                    .help("Pending team review request for \(team.displayHandle). Click × to cancel request.")
                                }
                                if evaluated.involvement.mentionsMe {
                                    WPRChip("@mentions you", tone: .info)
                                }
                                ForEach(pr.labels) { label in
                                    WPRChip(
                                        label.name,
                                        tone: PRFormattingHelpers.labelTone(for: label.name),
                                        onRemove: { removeLabel(label.name) }
                                    )
                                    .help("Label \"\(label.name)\". Click × to remove.")
                                }
                                PRFormattingHelpers.ciChip(for: pr)
                            }
                        }

                        if !pr.reviews.isEmpty {
                            Divider().overlay(palette.line)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    WPRSectionLabel("Submitted Reviews (\(pr.reviews.count))")
                                    Spacer()
                                    Text("Click any review to jump directly to it")
                                        .font(.system(size: 10))
                                        .foregroundStyle(palette.textDim)
                                }
                                ForEach(pr.reviews) { review in
                                    let reviewURL = review.webURL(for: pr)
                                    PRSubmittedReviewRow(
                                        review: review,
                                        palette: palette,
                                        onJump: { jumpToURL(reviewURL) },
                                        onOpenExternal: { onOpenInBrowser(reviewURL) }
                                    )
                                }
                            }
                        }
                    }
                }

                // In-App Quick Review Composer
                WPRQuickReviewView(
                    store: store,
                    pullRequest: pr,
                    onOpenEmbeddedWeb: { activeTab = .webView }
                )
            }
            .padding(16)
        }
    }

    /// Persists the edited Markdown PR description back to GitHub and returns to rendered view mode.
    private func saveDescription() {
        descriptionError = nil
        isSavingDescription = true

        Task {
            defer { isSavingDescription = false }
            do {
                try await store.updatePullRequestDescription(for: pr, body: descriptionDraft)
                isEditingDescription = false
            } catch {
                descriptionError = error.localizedDescription
            }
        }
    }

    /// Removes a label directly from the PR Overview chip strip.
    private func removeLabel(_ labelName: String) {
        metadataError = nil
        Task {
            do {
                try await store.removeLabel(labelName, from: pr)
            } catch {
                metadataError = error.localizedDescription
            }
        }
    }

    /// Cancels a pending individual review request directly from the PR Overview chip strip.
    private func removeRequestedReviewer(_ login: String) {
        metadataError = nil
        Task {
            do {
                try await store.removeRequestedReviewer(login: login, from: pr)
            } catch {
                metadataError = error.localizedDescription
            }
        }
    }

    /// Cancels a pending team review request directly from the PR Overview chip strip.
    private func removeRequestedTeam(_ teamSlug: String) {
        metadataError = nil
        Task {
            do {
                try await store.removeRequestedTeam(teamSlug: teamSlug, from: pr)
            } catch {
                metadataError = error.localizedDescription
            }
        }
    }

    /// Builds the Checks tab listing CI check runs for the head commit, each clickable to jump directly to the check.
    private func checksContent(palette: WPRPalette) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                if pr.checkRuns.isEmpty {
                    Text("No CI check runs reported for commit \(pr.headSHA.prefix(7)).")
                        .font(WPRMetrics.secondaryFont)
                        .foregroundStyle(palette.textDim)
                        .padding(16)
                } else {
                    HStack {
                        WPRSectionLabel("CI Check Runs (\(pr.passingCheckCount)/\(pr.checkRuns.count) passing)")
                        Spacer()
                        Text("Click any check to view details")
                            .font(.system(size: 10))
                            .foregroundStyle(palette.textDim)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                    .background(palette.bar)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(palette.line).frame(height: 1)
                    }

                    ForEach(pr.checkRuns) { run in
                        let checkURL = run.webURL(for: pr)
                        let externalURL = run.externalURL(for: pr)
                        PRCheckRunRow(
                            run: run,
                            palette: palette,
                            onJump: { jumpToURL(checkURL) },
                            onOpenExternal: { onOpenInBrowser(externalURL) }
                        )
                    }
                }
            }
        }
        .background(palette.surfaceOpaque)
    }
}

/// Interactive review row inside Overview › Submitted Reviews that jumps directly to the review anchor on click.
private struct PRSubmittedReviewRow: View {
    let review: PRReview
    let palette: WPRPalette
    let onJump: () -> Void
    let onOpenExternal: () -> Void

    @State private var isHovering: Bool = false

    var body: some View {
        let preview = review.cleanPreviewText

        HStack(alignment: .center, spacing: 8) {
            Button(action: onJump) {
                HStack(alignment: .top, spacing: 8) {
                    WPRChip(
                        review.state == .approved ? "Approved" : (review.state == .changesRequested ? "Changes" : "Comment"),
                        tone: review.state == .approved ? .ok : (review.state == .changesRequested ? .warn : .info),
                        showDot: true
                    )
                    Text("@\(review.authorLogin)")
                        .font(WPRMetrics.monoSmallFont)
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                    if !preview.isEmpty {
                        Text(preview)
                            .font(WPRMetrics.secondaryFont)
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 4)
                    if review.submittedAt > .distantPast {
                        Text(PRFormattingHelpers.shortRelativeAge(from: review.submittedAt))
                            .font(WPRMetrics.captionFont)
                            .foregroundStyle(palette.textDim)
                            .lineLimit(1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Jump directly to @\(review.authorLogin)'s review")

            Button(action: onOpenExternal) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 11))
                    .foregroundStyle(isHovering ? palette.secondary : palette.textDim)
            }
            .buttonStyle(.plain)
            .help("Open @\(review.authorLogin)'s review in external browser")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isHovering ? palette.accentWash.opacity(0.65) : Color.clear)
        )
        #if os(macOS)
        .onHover { isHovering = $0 }
        #endif
    }
}

/// Interactive CI check run row inside the Checks tab that jumps directly to the check run on click.
private struct PRCheckRunRow: View {
    let run: PRCheckRun
    let palette: WPRPalette
    let onJump: () -> Void
    let onOpenExternal: () -> Void

    @State private var isHovering: Bool = false

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onJump) {
                HStack(spacing: 10) {
                    WPRChip(
                        run.normalizedStatus.displayLabel,
                        tone: run.normalizedStatus == .passing ? .ok : (run.normalizedStatus == .failing ? .bad : .warn),
                        showDot: true
                    )
                    Text(run.name)
                        .font(WPRMetrics.bodySemiboldFont)
                        .foregroundStyle(palette.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isHovering ? palette.secondary : palette.textDim)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open \(run.name) check details")

            Button(action: onOpenExternal) {
                Image(systemName: "arrow.up.right.square")
                    .font(.system(size: 12))
                    .foregroundStyle(isHovering ? palette.secondary : palette.textDim)
            }
            .buttonStyle(.plain)
            .help("Open \(run.name) in external browser")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(isHovering ? palette.accentWash.opacity(0.65) : palette.surfaceOpaque)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.line).frame(height: 1)
        }
        #if os(macOS)
        .onHover { isHovering = $0 }
        #endif
    }
}
