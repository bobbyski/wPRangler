// SPDX-License-Identifier: MIT

import Foundation

/// Lifecycle state of a GitHub pull request.
public enum PRState: String, Codable, Sendable, Equatable, Hashable {
    /// Pull request is currently open for review and updates.
    case open
    /// Pull request was closed without merging.
    case closed
    /// Pull request has been merged into its base branch.
    case merged
}

/// Aggregate CI check state for a pull request head commit.
public enum CIStatus: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    /// All completed checks succeeded (or were neutral/skipped) with no pending or failing runs.
    case passing
    /// At least one check run failed, timed out, was cancelled, or requires action.
    case failing
    /// At least one check run is queued or in progress and none have failed.
    case pending
    /// No CI check runs are reported for the head commit.
    case none

    /// Human-readable label paired with a colored dot in the UI.
    public var displayLabel: String {
        switch self {
        case .passing: return "Passing"
        case .failing: return "Failing"
        case .pending: return "Pending"
        case .none: return "No checks"
        }
    }
}

/// Review state returned by GitHub or submitted via Quick Review.
public enum ReviewDecision: String, Codable, Sendable, Equatable, Hashable {
    /// Reviewer approved the pull request.
    case approved = "APPROVED"
    /// Reviewer requested changes before merging.
    case changesRequested = "CHANGES_REQUESTED"
    /// Reviewer left a non-blocking comment review.
    case commented = "COMMENTED"
    /// A previous review was dismissed.
    case dismissed = "DISMISSED"
    /// Review is currently pending submission.
    case pending = "PENDING"
}

/// Event submitted to `POST /repos/{owner}/{repo}/pulls/{number}/reviews`.
public enum QuickReviewEvent: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Submit a general comment review without approving or blocking.
    case comment = "COMMENT"
    /// Submit a review requesting changes.
    case requestChanges = "REQUEST_CHANGES"
    /// Submit an approval review.
    case approve = "APPROVE"

    /// Stable identifier matching the GitHub REST API review event string.
    public var id: String { rawValue }

    /// Short label for the segmented review picker.
    public var displayTitle: String {
        switch self {
        case .comment: return "Comment"
        case .requestChanges: return "Request Changes"
        case .approve: return "Approve"
        }
    }

    /// Primary button caption when submitting this review event.
    public var submitButtonTitle: String {
        switch self {
        case .comment: return "Post Comment"
        case .requestChanges: return "Request Changes"
        case .approve: return "Submit Approval"
        }
    }
}

/// A GitHub label attached to a pull request.
public struct PRLabel: Codable, Sendable, Equatable, Hashable, Identifiable {
    /// Case-insensitive identifier derived from the label name.
    public var id: String { name.lowercased() }
    /// Display name of the label as configured in GitHub.
    public let name: String
    /// Six-character hex color from GitHub (without `#`), used as an optional semantic hint.
    public let colorHex: String

    /// Creates a pull request label.
    ///
    /// - Parameters:
    ///   - name: GitHub label name.
    ///   - colorHex: Six-character RGB hex string without a leading `#`.
    public init(name: String, colorHex: String = "6B6F78") {
        self.name = name
        self.colorHex = colorHex
    }
}

/// A single GitHub review submitted by a user on a pull request.
public struct PRReview: Codable, Sendable, Equatable, Hashable, Identifiable {
    /// GitHub numeric review identifier.
    public let id: Int
    /// GitHub login of the reviewer.
    public let authorLogin: String
    /// Submitted review decision state.
    public let state: ReviewDecision
    /// Optional markdown body accompanying the review.
    public let body: String
    /// Timestamp when the review was submitted.
    public let submittedAt: Date
    /// Optional direct GitHub web URL anchoring to this review (`#pullrequestreview-<id>`).
    public let htmlURL: URL?

    /// Creates a pull request review record.
    ///
    /// - Parameters:
    ///   - id: GitHub numeric review identifier.
    ///   - authorLogin: GitHub login of the reviewer.
    ///   - state: Decision state for the review.
    ///   - body: Optional review comment text.
    ///   - submittedAt: Timestamp when the review was submitted.
    ///   - htmlURL: Optional direct GitHub anchor URL for this review.
    public init(
        id: Int,
        authorLogin: String,
        state: ReviewDecision,
        body: String = "",
        submittedAt: Date,
        htmlURL: URL? = nil
    ) {
        self.id = id
        self.authorLogin = authorLogin
        self.state = state
        self.body = body
        self.submittedAt = submittedAt
        self.htmlURL = htmlURL
    }

    /// Resolves the canonical GitHub web URL jumping directly to this review on `pullRequest`.
    ///
    /// - Parameter pullRequest: Owning pull request used as the fallback anchor base URL.
    /// - Returns: Direct review URL (`htmlURL` if present, otherwise `<pr.htmlURL>#pullrequestreview-<id>`).
    public func webURL(for pullRequest: PullRequest) -> URL {
        if let htmlURL { return htmlURL }
        return URL(string: "\(pullRequest.htmlURL.absoluteString)#pullrequestreview-\(id)") ?? pullRequest.htmlURL
    }

    /// Single-line preview text with leading/embedded HTML comments (`<!-- ... -->`) stripped for readability.
    public var cleanPreviewText: String {
        var result = body
        while let start = result.range(of: "<!--"),
              let end = result.range(of: "-->", range: start.upperBound..<result.endIndex) {
            result.removeSubrange(start.lowerBound..<end.upperBound)
        }
        return result
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// A single CI check run associated with a pull request's head commit.
public struct PRCheckRun: Codable, Sendable, Equatable, Hashable, Identifiable {
    /// GitHub numeric check run identifier.
    public let id: Int
    /// Display name of the CI job or workflow check.
    public let name: String
    /// Raw GitHub check run lifecycle status (e.g., `"queued"`, `"in_progress"`, `"completed"`).
    public let status: String
    /// Raw GitHub conclusion string when completed (e.g., `"success"`, `"failure"`), or `nil` while running.
    public let conclusion: String?
    /// Optional GitHub web URL for this check run (`html_url`).
    public let htmlURL: URL?
    /// Optional web URL linking to the CI provider's detailed check logs (`details_url`).
    public let detailsURL: URL?

    /// Maps raw GitHub check run status/conclusion into a semantic `CIStatus`.
    public var normalizedStatus: CIStatus {
        if status.lowercased() != "completed" {
            return .pending
        }
        switch conclusion?.lowercased() {
        case "success", "neutral", "skipped":
            return .passing
        case "failure", "timed_out", "cancelled", "action_required":
            return .failing
        default:
            return .pending
        }
    }

    /// Resolves the canonical URL to open when clicking this check run inside the app.
    ///
    /// Prefers GitHub's check run `htmlURL`, then `detailsURL`, and falls back to
    /// `<pr.htmlURL>/checks?check_run_id=<id>` so every check row is always navigable.
    ///
    /// - Parameter pullRequest: Owning pull request used as the fallback base URL.
    /// - Returns: Direct URL targeting this check run.
    public func webURL(for pullRequest: PullRequest) -> URL {
        if let htmlURL { return htmlURL }
        if let detailsURL { return detailsURL }
        return URL(string: "\(pullRequest.htmlURL.absoluteString)/checks?check_run_id=\(id)") ?? pullRequest.htmlURL
    }

    /// Resolves the preferred external URL when popping this check run out to an external browser.
    ///
    /// Prefers `detailsURL` (for external CI/scanner dashboards when present), then `htmlURL`,
    /// then the GitHub PR checks anchor fallback.
    ///
    /// - Parameter pullRequest: Owning pull request used as the fallback base URL.
    /// - Returns: Direct external URL targeting this check run.
    public func externalURL(for pullRequest: PullRequest) -> URL {
        if let detailsURL { return detailsURL }
        return webURL(for: pullRequest)
    }

    /// Creates a CI check run record.
    ///
    /// - Parameters:
    ///   - id: GitHub numeric check run identifier.
    ///   - name: Name of the check run.
    ///   - status: Raw execution status string.
    ///   - conclusion: Raw conclusion string once completed, or `nil`.
    ///   - htmlURL: Optional GitHub check run page URL.
    ///   - detailsURL: Optional link to external check details.
    public init(
        id: Int,
        name: String,
        status: String,
        conclusion: String?,
        htmlURL: URL? = nil,
        detailsURL: URL? = nil
    ) {
        self.id = id
        self.name = name
        self.status = status
        self.conclusion = conclusion
        self.htmlURL = htmlURL
        self.detailsURL = detailsURL
    }
}

/// Summary and unified diff patch of a file modified in a pull request.
public struct PRChangedFile: Codable, Sendable, Equatable, Hashable, Identifiable {
    /// Stable identifier matching the repository-relative `filename`.
    public var id: String { filename }
    /// Repository-relative path of the modified file.
    public let filename: String
    /// Previous repository-relative path when the file was renamed, or `nil`.
    public let previousFilename: String?
    /// Raw GitHub change status (e.g., `"added"`, `"modified"`, `"removed"`, `"renamed"`).
    public let status: String
    /// Number of lines added in this file.
    public let additions: Int
    /// Number of lines deleted in this file.
    public let deletions: Int
    /// Unified diff patch returned by GitHub (`GET /pulls/{n}/files`), or `nil` for binary/oversized files.
    public let patch: String?

    /// Single-letter status code matching the Freebird Workbench Style Guide (`A`, `M`, `D`, `R`).
    public var statusLetter: String {
        switch status.lowercased() {
        case "added": return "A"
        case "removed": return "D"
        case "renamed": return "R"
        default: return "M"
        }
    }

    /// Creates a changed-file entry.
    ///
    /// - Parameters:
    ///   - filename: Repository-relative file path.
    ///   - previousFilename: Optional prior path for renamed files.
    ///   - status: Raw GitHub file status string.
    ///   - additions: Lines added in the diff.
    ///   - deletions: Lines removed in the diff.
    ///   - patch: Optional unified diff patch string.
    public init(
        filename: String,
        previousFilename: String? = nil,
        status: String,
        additions: Int,
        deletions: Int,
        patch: String? = nil
    ) {
        self.filename = filename
        self.previousFilename = previousFilename
        self.status = status
        self.additions = additions
        self.deletions = deletions
        self.patch = patch
    }
}

/// A team requested to review a pull request.
public struct RequestedTeamRef: Codable, Sendable, Equatable, Hashable, Identifiable {
    /// Stable identifier matching `normalizedKey`.
    public var id: String { normalizedKey }
    /// Owning GitHub organization login (may be empty on older GHE payloads).
    public let organization: String
    /// Team URL slug (e.g., `"core-security"`).
    public let slug: String
    /// Human-readable team display name.
    public let name: String

    /// Normalized `org/slug` (or `slug` when organization isn't supplied on older GHE payloads).
    public var normalizedKey: String {
        if organization.isEmpty {
            return slug.lowercased()
        }
        return "\(organization.lowercased())/\(slug.lowercased())"
    }

    /// Compact handle prefixed with `@` for team chips and alert subtitles.
    public var displayHandle: String { "@\(slug)" }

    /// Creates a requested-team reference.
    ///
    /// - Parameters:
    ///   - organization: Organization login (may be empty when omitted by older GHE servers).
    ///   - slug: Team slug.
    ///   - name: Optional display name (defaults to `slug` when `nil`).
    public init(organization: String, slug: String, name: String? = nil) {
        self.organization = organization
        self.slug = slug
        self.name = name ?? slug
    }
}

/// Core Pull Request model aggregated across configured GitHub accounts and watched repositories.
public struct PullRequest: Identifiable, Codable, Sendable, Equatable, Hashable {
    /// Stable composite identifier: `"<repoID>#<number>"`.
    public let id: String
    /// Owning `GitHubAccount.id`.
    public let accountID: UUID
    /// Owning `WatchedRepository.id`.
    public let repositoryID: UUID
    /// Full `owner/name` repository slug.
    public let repositoryFullName: String
    /// Pull request number (displayed in monospaced violet as `#1482`).
    public let number: Int
    /// Pull request title.
    public let title: String
    /// Markdown body text of the pull request.
    public let body: String
    /// Author's GitHub login.
    public let authorLogin: String
    /// Lifecycle state (`open`, `closed`, `merged`).
    public let state: PRState
    /// Whether this PR is marked as a draft.
    public let isDraft: Bool
    /// Source branch name.
    public let headBranch: String
    /// Target branch name.
    public let baseBranch: String
    /// Head commit SHA (used for CI check runs, inline review comments, and full file context loading).
    public let headSHA: String
    /// Optional base commit SHA (used when loading full context for removed files).
    public let baseSHA: String?
    /// Canonical web URL for `WKWebView` or default browser handoff.
    public let htmlURL: URL
    /// Labels attached to this pull request.
    public let labels: [PRLabel]
    /// Logins directly listed in GitHub's `requested_reviewers`.
    public let requestedReviewerLogins: [String]
    /// Teams listed in GitHub's `requested_teams`.
    public let requestedTeams: [RequestedTeamRef]
    /// Latest submitted reviews for computing approval count and reviewer state.
    public let reviews: [PRReview]
    /// Optional required approving review count reported by repository branch protection rules.
    public let requiredApprovalCount: Int?
    /// Comment bodies extracted from conversation/review comments for `@mention` detection.
    public let commentBodies: [String]
    /// CI check runs for the head commit.
    public let checkRuns: [PRCheckRun]
    /// Changed files summary (loaded on demand or during sync).
    public let changedFiles: [PRChangedFile]
    /// Total added lines across the pull request.
    public let additions: Int
    /// Total deleted lines across the pull request.
    public let deletions: Int
    /// Total changed file count.
    public let changedFileCount: Int
    /// Creation timestamp.
    public let createdAt: Date
    /// Last updated timestamp.
    public let updatedAt: Date

    /// Pull request number formatted without locale grouping separators (e.g., `"#12345"`, never `"#12,345"`).
    public var displayNumber: String {
        "#\(String(number))"
    }

    /// Computed aggregate CI status across all check runs.
    public var ciStatus: CIStatus {
        guard !checkRuns.isEmpty else { return .none }
        let statuses = checkRuns.map(\.normalizedStatus)
        if statuses.contains(.failing) { return .failing }
        if statuses.contains(.pending) { return .pending }
        if statuses.contains(.passing) { return .passing }
        return .none
    }

    /// Number of check runs currently passing.
    public var passingCheckCount: Int {
        checkRuns.filter { $0.normalizedStatus == .passing }.count
    }

    /// Number of unique reviewers whose latest decisive review is `APPROVED`.
    public var approvalCount: Int {
        latestDecisiveReviewByAuthor.values.filter { $0.state == .approved }.count
    }

    /// Whether any reviewer's latest decisive review is `CHANGES_REQUESTED`.
    public var hasChangesRequested: Bool {
        latestDecisiveReviewByAuthor.values.contains { $0.state == .changesRequested }
    }

    /// Latest non-comment review per reviewer login.
    public var latestDecisiveReviewByAuthor: [String: PRReview] {
        var map: [String: PRReview] = [:]
        for review in reviews.sorted(by: { $0.submittedAt < $1.submittedAt }) {
            let key = review.authorLogin.lowercased()
            if review.state == .approved || review.state == .changesRequested || review.state == .dismissed {
                map[key] = review
            }
        }
        return map
    }

    /// Returns the latest decisive review submitted by `login`, if any.
    ///
    /// - Parameter login: GitHub username to look up (matched case-insensitively).
    /// - Returns: The reviewer's most recent decisive ``PRReview``, or `nil` if none exists.
    public func latestReview(by login: String) -> PRReview? {
        latestDecisiveReviewByAuthor[login.lowercased()]
    }

    /// Returns a copy of this pull request with updated reviews.
    ///
    /// - Parameter updatedReviews: Replacement list of reviews.
    /// - Returns: A new ``PullRequest`` value preserving all other fields.
    public func withReviews(_ updatedReviews: [PRReview]) -> PullRequest {
        PullRequest(
            accountID: accountID, repositoryID: repositoryID, repositoryFullName: repositoryFullName,
            number: number, title: title, body: body, authorLogin: authorLogin, state: state,
            isDraft: isDraft, headBranch: headBranch, baseBranch: baseBranch, headSHA: headSHA,
            baseSHA: baseSHA, htmlURL: htmlURL, labels: labels, requestedReviewerLogins: requestedReviewerLogins,
            requestedTeams: requestedTeams, reviews: updatedReviews, requiredApprovalCount: requiredApprovalCount, commentBodies: commentBodies,
            checkRuns: checkRuns, changedFiles: changedFiles, additions: additions,
            deletions: deletions, changedFileCount: changedFileCount, createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    /// Returns a copy of this pull request with an updated Markdown description body.
    ///
    /// - Parameters:
    ///   - updatedBody: Replacement Markdown description text.
    ///   - updatedAt: New last-updated timestamp; defaults to the current date.
    /// - Returns: A new ``PullRequest`` value preserving all other fields.
    public func withBody(_ updatedBody: String, updatedAt: Date = Date()) -> PullRequest {
        PullRequest(
            accountID: accountID, repositoryID: repositoryID, repositoryFullName: repositoryFullName,
            number: number, title: title, body: updatedBody, authorLogin: authorLogin, state: state,
            isDraft: isDraft, headBranch: headBranch, baseBranch: baseBranch, headSHA: headSHA,
            htmlURL: htmlURL, labels: labels, requestedReviewerLogins: requestedReviewerLogins,
            requestedTeams: requestedTeams, reviews: reviews, requiredApprovalCount: requiredApprovalCount, commentBodies: commentBodies,
            checkRuns: checkRuns, changedFiles: changedFiles, additions: additions,
            deletions: deletions, changedFileCount: changedFileCount, createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    /// Returns a copy of this pull request with updated labels.
    ///
    /// - Parameter updatedLabels: Replacement list of attached labels.
    /// - Returns: A new ``PullRequest`` value preserving all other fields.
    public func withLabels(_ updatedLabels: [PRLabel]) -> PullRequest {
        PullRequest(
            accountID: accountID, repositoryID: repositoryID, repositoryFullName: repositoryFullName,
            number: number, title: title, body: body, authorLogin: authorLogin, state: state,
            isDraft: isDraft, headBranch: headBranch, baseBranch: baseBranch, headSHA: headSHA,
            baseSHA: baseSHA, htmlURL: htmlURL, labels: updatedLabels,
            requestedReviewerLogins: requestedReviewerLogins, requestedTeams: requestedTeams,
            reviews: reviews, requiredApprovalCount: requiredApprovalCount,
            commentBodies: commentBodies, checkRuns: checkRuns, changedFiles: changedFiles,
            additions: additions, deletions: deletions, changedFileCount: changedFileCount,
            createdAt: createdAt, updatedAt: updatedAt
        )
    }

    /// Returns a copy of this pull request with updated requested reviewers and requested teams.
    ///
    /// - Parameters:
    ///   - reviewerLogins: Replacement list of directly requested reviewer logins.
    ///   - teams: Replacement list of requested teams.
    /// - Returns: A new ``PullRequest`` value preserving all other fields.
    public func withRequestedReviewers(
        _ reviewerLogins: [String],
        teams: [RequestedTeamRef]
    ) -> PullRequest {
        PullRequest(
            accountID: accountID, repositoryID: repositoryID, repositoryFullName: repositoryFullName,
            number: number, title: title, body: body, authorLogin: authorLogin, state: state,
            isDraft: isDraft, headBranch: headBranch, baseBranch: baseBranch, headSHA: headSHA,
            baseSHA: baseSHA, htmlURL: htmlURL, labels: labels,
            requestedReviewerLogins: reviewerLogins, requestedTeams: teams,
            reviews: reviews, requiredApprovalCount: requiredApprovalCount,
            commentBodies: commentBodies, checkRuns: checkRuns, changedFiles: changedFiles,
            additions: additions, deletions: deletions, changedFileCount: changedFileCount,
            createdAt: createdAt, updatedAt: updatedAt
        )
    }

    /// Returns a copy of this pull request with updated changed file metadata.
    ///
    /// - Parameter files: Replacement list of changed file summaries.
    /// - Returns: A new ``PullRequest`` value whose `changedFileCount` is at least `files.count`.
    public func withChangedFiles(_ files: [PRChangedFile]) -> PullRequest {
        PullRequest(
            accountID: accountID, repositoryID: repositoryID, repositoryFullName: repositoryFullName,
            number: number, title: title, body: body, authorLogin: authorLogin, state: state,
            isDraft: isDraft, headBranch: headBranch, baseBranch: baseBranch, headSHA: headSHA,
            baseSHA: baseSHA, htmlURL: htmlURL, labels: labels, requestedReviewerLogins: requestedReviewerLogins,
            requestedTeams: requestedTeams, reviews: reviews, requiredApprovalCount: requiredApprovalCount, commentBodies: commentBodies,
            checkRuns: checkRuns, changedFiles: files, additions: additions, deletions: deletions,
            changedFileCount: max(changedFileCount, files.count), createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    /// Creates a `PullRequest` model.
    ///
    /// - Parameters:
    ///   - accountID: Owning `GitHubAccount.id`.
    ///   - repositoryID: Owning `WatchedRepository.id`.
    ///   - repositoryFullName: Full `owner/name` repository slug.
    ///   - number: Repository-scoped pull request number.
    ///   - title: Pull request title.
    ///   - body: Markdown pull request description.
    ///   - authorLogin: GitHub login of the PR author.
    ///   - state: Lifecycle state (`open`, `closed`, or `merged`).
    ///   - isDraft: Whether the pull request is in draft mode.
    ///   - headBranch: Source branch name.
    ///   - baseBranch: Target branch name.
    ///   - headSHA: Commit SHA of the head branch tip.
    ///   - htmlURL: Canonical web URL for viewing the PR.
    ///   - labels: Labels attached to the PR.
    ///   - requestedReviewerLogins: User logins directly requested to review.
    ///   - requestedTeams: Teams requested to review.
    ///   - reviews: Submitted reviews for computing approvals and decisions.
    ///   - commentBodies: Conversation and review comment bodies scanned for `@mentions`.
    ///   - checkRuns: CI check runs for the head commit.
    ///   - changedFiles: Changed file diff summaries.
    ///   - additions: Total added line count.
    ///   - deletions: Total deleted line count.
    ///   - changedFileCount: Total number of changed files.
    ///   - createdAt: Pull request creation timestamp.
    ///   - updatedAt: Pull request last-updated timestamp.
    public init(
        accountID: UUID,
        repositoryID: UUID,
        repositoryFullName: String,
        number: Int,
        title: String,
        body: String = "",
        authorLogin: String,
        state: PRState = .open,
        isDraft: Bool = false,
        headBranch: String = "feature",
        baseBranch: String = "main",
        headSHA: String = "",
        baseSHA: String? = nil,
        htmlURL: URL,
        labels: [PRLabel] = [],
        requestedReviewerLogins: [String] = [],
        requestedTeams: [RequestedTeamRef] = [],
        reviews: [PRReview] = [],
        requiredApprovalCount: Int? = nil,
        commentBodies: [String] = [],
        checkRuns: [PRCheckRun] = [],
        changedFiles: [PRChangedFile] = [],
        additions: Int = 0,
        deletions: Int = 0,
        changedFileCount: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = "\(repositoryID.uuidString)#\(number)"
        self.accountID = accountID
        self.repositoryID = repositoryID
        self.repositoryFullName = repositoryFullName
        self.number = number
        self.title = title
        self.body = body
        self.authorLogin = authorLogin
        self.state = state
        self.isDraft = isDraft
        self.headBranch = headBranch
        self.baseBranch = baseBranch
        self.headSHA = headSHA
        self.baseSHA = baseSHA
        self.htmlURL = htmlURL
        self.labels = labels
        self.requestedReviewerLogins = requestedReviewerLogins
        self.requestedTeams = requestedTeams
        self.reviews = reviews
        self.requiredApprovalCount = requiredApprovalCount
        self.commentBodies = commentBodies
        self.checkRuns = checkRuns
        self.changedFiles = changedFiles
        self.additions = additions
        self.deletions = deletions
        self.changedFileCount = changedFileCount
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
