// SPDX-License-Identifier: MIT

import Foundation

/// Lifecycle state of a GitHub pull request.
public enum PRState: String, Codable, Sendable, Equatable, Hashable {
    case open
    case closed
    case merged
}

/// Aggregate CI check state for a pull request head commit.
public enum CIStatus: String, Codable, Sendable, Equatable, Hashable, CaseIterable {
    case passing
    case failing
    case pending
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
    case approved = "APPROVED"
    case changesRequested = "CHANGES_REQUESTED"
    case commented = "COMMENTED"
    case dismissed = "DISMISSED"
    case pending = "PENDING"
}

/// Event submitted to `POST /repos/{owner}/{repo}/pulls/{number}/reviews`.
public enum QuickReviewEvent: String, Codable, Sendable, CaseIterable, Identifiable {
    case comment = "COMMENT"
    case requestChanges = "REQUEST_CHANGES"
    case approve = "APPROVE"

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
    public var id: String { name.lowercased() }
    public let name: String
    /// Six-character hex color from GitHub (without `#`), used as an optional semantic hint.
    public let colorHex: String

    public init(name: String, colorHex: String = "6B6F78") {
        self.name = name
        self.colorHex = colorHex
    }
}

/// A single GitHub review submitted by a user on a pull request.
public struct PRReview: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: Int
    public let authorLogin: String
    public let state: ReviewDecision
    public let body: String
    public let submittedAt: Date

    public init(id: Int, authorLogin: String, state: ReviewDecision, body: String = "", submittedAt: Date) {
        self.id = id
        self.authorLogin = authorLogin
        self.state = state
        self.body = body
        self.submittedAt = submittedAt
    }
}

/// A single CI check run associated with a pull request's head commit.
public struct PRCheckRun: Codable, Sendable, Equatable, Hashable, Identifiable {
    public let id: Int
    public let name: String
    public let status: String
    public let conclusion: String?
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

    public init(id: Int, name: String, status: String, conclusion: String?, detailsURL: URL? = nil) {
        self.id = id
        self.name = name
        self.status = status
        self.conclusion = conclusion
        self.detailsURL = detailsURL
    }
}

/// Summary of a file modified in a pull request (displayed in the v1 Files tab).
public struct PRChangedFile: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { filename }
    public let filename: String
    public let status: String
    public let additions: Int
    public let deletions: Int

    /// Single-letter status code matching the Freebird Workbench Style Guide (`A`, `M`, `D`, `R`).
    public var statusLetter: String {
        switch status.lowercased() {
        case "added": return "A"
        case "removed": return "D"
        case "renamed": return "R"
        default: return "M"
        }
    }

    public init(filename: String, status: String, additions: Int, deletions: Int) {
        self.filename = filename
        self.status = status
        self.additions = additions
        self.deletions = deletions
    }
}

/// A team requested to review a pull request.
public struct RequestedTeamRef: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { normalizedKey }
    public let organization: String
    public let slug: String
    public let name: String

    /// Normalized `org/slug` (or `slug` when organization isn't supplied on older GHE payloads).
    public var normalizedKey: String {
        if organization.isEmpty {
            return slug.lowercased()
        }
        return "\(organization.lowercased())/\(slug.lowercased())"
    }

    public var displayHandle: String { "@\(slug)" }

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
    /// Head commit SHA (used for CI check runs).
    public let headSHA: String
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
    public func latestReview(by login: String) -> PRReview? {
        latestDecisiveReviewByAuthor[login.lowercased()]
    }

    /// Returns a copy of this pull request with updated reviews.
    public func withReviews(_ updatedReviews: [PRReview]) -> PullRequest {
        PullRequest(
            accountID: accountID, repositoryID: repositoryID, repositoryFullName: repositoryFullName,
            number: number, title: title, body: body, authorLogin: authorLogin, state: state,
            isDraft: isDraft, headBranch: headBranch, baseBranch: baseBranch, headSHA: headSHA,
            htmlURL: htmlURL, labels: labels, requestedReviewerLogins: requestedReviewerLogins,
            requestedTeams: requestedTeams, reviews: updatedReviews, commentBodies: commentBodies,
            checkRuns: checkRuns, changedFiles: changedFiles, additions: additions,
            deletions: deletions, changedFileCount: changedFileCount, createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    /// Returns a copy of this pull request with updated changed file metadata.
    public func withChangedFiles(_ files: [PRChangedFile]) -> PullRequest {
        PullRequest(
            accountID: accountID, repositoryID: repositoryID, repositoryFullName: repositoryFullName,
            number: number, title: title, body: body, authorLogin: authorLogin, state: state,
            isDraft: isDraft, headBranch: headBranch, baseBranch: baseBranch, headSHA: headSHA,
            htmlURL: htmlURL, labels: labels, requestedReviewerLogins: requestedReviewerLogins,
            requestedTeams: requestedTeams, reviews: reviews, commentBodies: commentBodies,
            checkRuns: checkRuns, changedFiles: files, additions: additions, deletions: deletions,
            changedFileCount: max(changedFileCount, files.count), createdAt: createdAt,
            updatedAt: updatedAt
        )
    }

    /// Creates a `PullRequest` model.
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
        htmlURL: URL,
        labels: [PRLabel] = [],
        requestedReviewerLogins: [String] = [],
        requestedTeams: [RequestedTeamRef] = [],
        reviews: [PRReview] = [],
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
        self.htmlURL = htmlURL
        self.labels = labels
        self.requestedReviewerLogins = requestedReviewerLogins
        self.requestedTeams = requestedTeams
        self.reviews = reviews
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
