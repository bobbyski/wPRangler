// SPDX-License-Identifier: MIT

import Foundation

/// Reason why a newly discovered pull request matched the user's alert criteria.
public enum PRAlertReason: String, Codable, Sendable, Equatable, Hashable {
    case directReviewRequest
    case teamReviewRequest
    case mention
    case newWatchedPR

    /// Concise human-readable label included in alert subtitles and activity feeds.
    public var displaySummary: String {
        switch self {
        case .directReviewRequest: return "Requested your review"
        case .teamReviewRequest: return "Requested your team"
        case .mention: return "Mentioned you"
        case .newWatchedPR: return "New PR in watched repo"
        }
    }
}

/// Structured alert payload emitted when a newly opened pull request passes `NewPRAlertDetector`.
public struct NewPRAlert: Identifiable, Sendable, Equatable, Hashable {
    /// Stable identifier matching `pullRequestID` for notification deduplication.
    public var id: String { pullRequestID }
    public let pullRequestID: String
    public let repositoryFullName: String
    public let prNumber: Int
    public let title: String
    public let authorLogin: String
    public let htmlURL: URL
    public let reasons: [PRAlertReason]
    public let matchedTeamSlugs: [String]
    public let detectedAt: Date

    public init(
        pullRequestID: String,
        repositoryFullName: String,
        prNumber: Int,
        title: String,
        authorLogin: String,
        htmlURL: URL,
        reasons: [PRAlertReason],
        matchedTeamSlugs: [String] = [],
        detectedAt: Date = Date()
    ) {
        self.pullRequestID = pullRequestID
        self.repositoryFullName = repositoryFullName
        self.prNumber = prNumber
        self.title = title
        self.authorLogin = authorLogin
        self.htmlURL = htmlURL
        self.reasons = reasons
        self.matchedTeamSlugs = matchedTeamSlugs
        self.detectedAt = detectedAt
    }

    /// Short title displayed at the top of the Apple `UserNotifications` banner.
    public var notificationTitle: String {
        "\(repositoryFullName) #\(prNumber)"
    }

    /// Subtitle describing why the alert triggered and who opened the PR.
    public var notificationSubtitle: String {
        let primaryReason: String
        if let first = reasons.first {
            if first == .teamReviewRequest, let firstTeam = matchedTeamSlugs.first {
                primaryReason = "Requested @\(firstTeam)"
            } else {
                primaryReason = first.displaySummary
            }
        } else {
            primaryReason = "New Pull Request"
        }
        return "\(primaryReason) · by @\(authorLogin)"
    }

    /// Body text containing the PR title.
    public var notificationBody: String {
        title
    }
}

/// Pure, deterministic diff engine that detects newly arrived pull requests between sync snapshots.
///
/// ```text
///   Previous [PullRequest] + Current [PullRequest] + Baselined Repo IDs
///                                   |
///                                   v
///                           NewPRAlertDetector
///     1. Suppress if alerts disabled or snoozed at `now`
///     2. Skip repos not yet baselined (first-sync baseline protection)
///     3. Deduplicate by PR ID against previous snapshot
///     4. Skip closed or self-authored PRs
///     5. Match configured triggers (direct / team / @mention / all watched)
///                                   |
///                                   v
///                             [NewPRAlert]
/// ```
public struct NewPRAlertDetector: Sendable {
    private let filterEngine: PRFilterEngine

    public init(filterEngine: PRFilterEngine = PRFilterEngine()) {
        self.filterEngine = filterEngine
    }

    /// Evaluates newly added pull requests and returns formatted alerts in newest-first order.
    public func detectNewAlerts(
        previousPullRequests: [PullRequest],
        currentPullRequests: [PullRequest],
        baselinedRepositoryIDs: Set<UUID>,
        accounts: [GitHubAccount],
        teamMemberships: [TeamMembership],
        preferences: NotificationPreferences,
        now: Date = Date()
    ) -> [NewPRAlert] {
        guard !preferences.isMuted(at: now) else { return [] }

        let enabledAccountsByID = Dictionary(
            uniqueKeysWithValues: accounts.filter(\.isEnabled).map { ($0.id, $0) }
        )
        let previousIDs = Set(previousPullRequests.map(\.id))
        var emittedIDs = Set<String>()
        var alerts: [NewPRAlert] = []

        for pr in currentPullRequests {
            // Never alert on a repository's initial baseline sync.
            guard baselinedRepositoryIDs.contains(pr.repositoryID) else { continue }
            // Only alert on genuinely new, open PRs not seen before.
            guard pr.state == .open else { continue }
            guard !previousIDs.contains(pr.id) else { continue }
            guard emittedIDs.insert(pr.id).inserted else { continue }
            guard let account = enabledAccountsByID[pr.accountID] else { continue }

            let involvement = filterEngine.computeInvolvement(
                pr: pr,
                account: account,
                teamMemberships: teamMemberships
            )

            // Never notify the user about PRs they just authored themselves.
            guard !involvement.isAuthoredByMe else { continue }

            var reasons: [PRAlertReason] = []
            if preferences.alertOnDirectReviewRequest && involvement.isDirectlyRequested && !pr.isDraft {
                reasons.append(.directReviewRequest)
            }
            if preferences.alertOnTeamReviewRequest && !involvement.matchedTeams.isEmpty && !pr.isDraft {
                reasons.append(.teamReviewRequest)
            }
            if preferences.alertOnMention && involvement.mentionsMe {
                reasons.append(.mention)
            }
            if reasons.isEmpty && preferences.alertOnAllNewPRs {
                reasons.append(.newWatchedPR)
            }

            guard !reasons.isEmpty else { continue }

            alerts.append(
                NewPRAlert(
                    pullRequestID: pr.id,
                    repositoryFullName: pr.repositoryFullName,
                    prNumber: pr.number,
                    title: pr.title,
                    authorLogin: pr.authorLogin,
                    htmlURL: pr.htmlURL,
                    reasons: reasons,
                    matchedTeamSlugs: involvement.matchedTeams.map(\.normalizedKey),
                    detectedAt: now
                )
            )
        }

        return alerts.sorted { lhs, rhs in
            if lhs.prNumber != rhs.prNumber {
                return lhs.prNumber > rhs.prNumber
            }
            return lhs.repositoryFullName < rhs.repositoryFullName
        }
    }
}
