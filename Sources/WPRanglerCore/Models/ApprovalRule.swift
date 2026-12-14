// SPDX-License-Identifier: MIT

import Foundation

/// A single reviewer-group approval quota inside an ``ApprovalRule`` (for example,
/// `"Company"` requiring `2` approvals or `"Consulting"` requiring `1` approval).
public struct ApprovalGroupRequirement: Identifiable, Codable, Sendable, Equatable, Hashable {
    /// Stable identifier for this reviewer group requirement.
    public let id: UUID
    /// Short human-readable label (e.g., `"Company"`, `"Consulting"`, `"Security"`).
    public var name: String
    /// Minimum number of unique approving reviewers required from this group (at least `1`).
    public var requiredCount: Int
    /// Explicit GitHub logins belonging to this group (matched case-insensitively, `@`-tolerant).
    public var memberLogins: [String]
    /// Wildcard glob patterns matched against reviewer logins (e.g., `"*-secu"`, `"JB*"`, `"*corp*"`).
    public var loginPatterns: [String]
    /// When `true`, matches any approving reviewer not matched by an explicit login or wildcard pattern
    /// in another group of the same rule (useful as a catch-all `"Consulting"` or `"External"` bucket).
    public var matchesAnyUnmatched: Bool

    /// Creates a reviewer-group approval requirement.
    ///
    /// - Parameters:
    ///   - id: Stable identifier (defaults to a newly generated `UUID`).
    ///   - name: Human-readable group name.
    ///   - requiredCount: Number of required unique approvals (clamped to at least `1`).
    ///   - memberLogins: Explicit GitHub usernames belonging to this group.
    ///   - loginPatterns: Case-insensitive wildcard patterns (`*`) matched against reviewer logins.
    ///   - matchesAnyUnmatched: Whether this group acts as a catch-all for approvers not matched by other groups.
    public init(
        id: UUID = UUID(),
        name: String,
        requiredCount: Int = 1,
        memberLogins: [String] = [],
        loginPatterns: [String] = [],
        matchesAnyUnmatched: Bool = false
    ) {
        self.id = id
        self.name = name
        self.requiredCount = max(1, requiredCount)
        self.memberLogins = memberLogins
        self.loginPatterns = loginPatterns
        self.matchesAnyUnmatched = matchesAnyUnmatched
    }

    /// Returns `true` when `login` matches this group's explicit `memberLogins` or wildcard `loginPatterns`.
    ///
    /// Does not evaluate ``matchesAnyUnmatched``; fallback matching is resolved at the rule level
    /// by ``ApprovalRuleEvaluator`` after explicit/pattern groups are evaluated.
    ///
    /// - Parameter login: Approving reviewer's GitHub username.
    /// - Returns: `true` if `login` explicitly or by pattern belongs to this group.
    public func matchesExplicitly(login: String) -> Bool {
        let normalized = Self.normalizeLogin(login)
        guard !normalized.isEmpty else { return false }

        for member in memberLogins {
            if Self.normalizeLogin(member) == normalized {
                return true
            }
        }
        for rawPattern in loginPatterns {
            let pattern = Self.normalizePattern(rawPattern)
            guard !pattern.isEmpty else { continue }
            if ApprovalRuleEvaluator.matchesWildcard(normalized, pattern: pattern) {
                return true
            }
        }
        return false
    }

    /// Normalizes a GitHub login by trimming whitespace, stripping leading `@`, and lowercasing.
    public static func normalizeLogin(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("@") { trimmed.removeFirst() }
        return trimmed.lowercased()
    }

    /// Normalizes a wildcard login pattern by trimming whitespace, stripping leading `@`, and lowercasing.
    public static func normalizePattern(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("@") { trimmed.removeFirst() }
        return trimmed.lowercased()
    }
}

/// Configurable pull request approval policy supporting both flat minimum approval counts
/// and multi-group quotas (for example, `2` from Company + `1` from Consulting).
public struct ApprovalRule: Identifiable, Codable, Sendable, Equatable, Hashable {
    /// Stable identifier for this approval rule.
    public let id: UUID
    /// Display name shown in Settings and PR detail tooltips (e.g., `"Work Enterprise"`).
    public var name: String
    /// Optional account scope (`nil` applies to all connected GitHub accounts).
    public var accountID: UUID?
    /// Optional repository filter (`"owner/repo"` or wildcard like `"acme/*"`; empty/`nil` applies to all repos).
    public var repositoryPattern: String?
    /// Minimum overall approving reviews required (`0` derives total strictly from `groups`).
    public var minimumTotalApprovals: Int
    /// Optional per-group approval requirements (e.g., Company 2 + Consulting 1).
    public var groups: [ApprovalGroupRequirement]
    /// Whether this rule is active.
    public var isEnabled: Bool

    /// Effective total required approvals (never less than the sum of group requirements).
    public var effectiveRequiredTotal: Int {
        let groupSum = groups.reduce(0) { $0 + max(0, $1.requiredCount) }
        return max(max(0, minimumTotalApprovals), groupSum)
    }

    /// Relative matching specificity so repo-specific rules win over account-scoped and global rules.
    public var specificity: Int {
        let repo = (repositoryPattern ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var score = 0
        if accountID != nil { score += 10 }
        if !repo.isEmpty {
            score += repo.contains("*") ? 100 : 200
        }
        return score
    }

    /// Creates an approval rule.
    ///
    /// - Parameters:
    ///   - id: Stable identifier (defaults to a newly generated `UUID`).
    ///   - name: User-facing display name.
    ///   - accountID: Optional GitHub account scope (`nil` for all accounts).
    ///   - repositoryPattern: Optional `owner/repo` or wildcard scope (`nil` for all repositories).
    ///   - minimumTotalApprovals: Minimum total approvals required.
    ///   - groups: Per-group approval requirements.
    ///   - isEnabled: Whether the rule participates in evaluation; defaults to `true`.
    public init(
        id: UUID = UUID(),
        name: String,
        accountID: UUID? = nil,
        repositoryPattern: String? = nil,
        minimumTotalApprovals: Int = 1,
        groups: [ApprovalGroupRequirement] = [],
        isEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.accountID = accountID
        self.repositoryPattern = repositoryPattern
        self.minimumTotalApprovals = max(0, minimumTotalApprovals)
        self.groups = groups
        self.isEnabled = isEnabled
    }

    /// Returns `true` when this enabled rule applies to `pullRequest`.
    ///
    /// - Parameter pullRequest: Candidate pull request to check against account and repository scope.
    /// - Returns: `true` if `isEnabled` and both account and repository filters match.
    public func matches(pullRequest: PullRequest) -> Bool {
        guard isEnabled else { return false }
        if let accountID, pullRequest.accountID != accountID {
            return false
        }
        let pattern = (repositoryPattern ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !pattern.isEmpty {
            let repoSlug = pullRequest.repositoryFullName.lowercased()
            return ApprovalRuleEvaluator.matchesWildcard(repoSlug, pattern: pattern)
        }
        return true
    }

    /// Convenience template matching the common enterprise split: 2 Company + 1 Consulting approvals.
    ///
    /// - Parameter accountID: Optional account ID to scope the template to.
    /// - Returns: A ready-to-customize ``ApprovalRule`` requiring 2 Company + 1 Consulting approvals.
    public static func companyAndConsultingTemplate(accountID: UUID? = nil) -> ApprovalRule {
        ApprovalRule(
            name: "Company (2) + Consulting (1)",
            accountID: accountID,
            repositoryPattern: nil,
            minimumTotalApprovals: 3,
            groups: [
                ApprovalGroupRequirement(
                    name: "Company",
                    requiredCount: 2,
                    memberLogins: [],
                    loginPatterns: ["*-company"],
                    matchesAnyUnmatched: false
                ),
                ApprovalGroupRequirement(
                    name: "Consulting",
                    requiredCount: 1,
                    memberLogins: [],
                    loginPatterns: [],
                    matchesAnyUnmatched: true
                ),
            ],
            isEnabled: true
        )
    }
}

/// Live evaluation of a single ``ApprovalGroupRequirement`` against a pull request's approvers.
public struct ApprovalGroupProgress: Identifiable, Sendable, Equatable, Hashable {
    /// Identifier matching the source ``ApprovalGroupRequirement/id``.
    public let id: UUID
    /// Group display name (e.g., `"Company"`, `"Consulting"`).
    public let name: String
    /// Number of unique approving reviewers matched in this group.
    public let approvedCount: Int
    /// Number of approvals required for this group.
    public let requiredCount: Int
    /// Sorted list of approving reviewer logins matched to this group.
    public let matchedReviewers: [String]

    /// `true` when `approvedCount >= requiredCount`.
    public var isSatisfied: Bool { approvedCount >= requiredCount }

    /// Concise badge string (e.g., `"Company 2/2"`).
    public var shortBadgeText: String {
        "\(name) \(String(approvedCount))/\(String(requiredCount))"
    }

    /// Creates a group progress result.
    public init(
        id: UUID,
        name: String,
        approvedCount: Int,
        requiredCount: Int,
        matchedReviewers: [String]
    ) {
        self.id = id
        self.name = name
        self.approvedCount = approvedCount
        self.requiredCount = requiredCount
        self.matchedReviewers = matchedReviewers
    }
}

/// Complete approval progress snapshot for one pull request, combining live GitHub reviews
/// with any matching ``ApprovalRule`` or repository branch-protection requirement.
public struct PRApprovalProgress: Sendable, Equatable, Hashable {
    /// Number of unique reviewers whose latest decisive review is `APPROVED`.
    public let approvedCount: Int
    /// Sorted logins of unique reviewers whose latest decisive review is `APPROVED`.
    public let approvedReviewers: [String]
    /// Number of unique reviewers whose latest decisive review is `CHANGES_REQUESTED`.
    public let changesRequestedCount: Int
    /// Effective required approval count from a matching rule or GitHub branch protection, if any.
    public let requiredTotal: Int?
    /// Display name of the custom ``ApprovalRule`` applied, if any.
    public let appliedRuleName: String?
    /// Per-group approval progress entries when a multi-group ``ApprovalRule`` applies.
    public let groups: [ApprovalGroupProgress]

    /// Whether any reviewer currently has an unresolved `CHANGES_REQUESTED` decision.
    public var hasChangesRequested: Bool { changesRequestedCount > 0 }

    /// Whether a required approval count or group policy applies to this PR.
    public var hasRule: Bool { requiredTotal != nil || !groups.isEmpty }

    /// `true` when there are no requested changes, total approvals meet the requirement,
    /// and every group quota is satisfied.
    public var isSatisfied: Bool {
        guard !hasChangesRequested else { return false }
        let groupsOK = groups.allSatisfy(\.isSatisfied)
        if let requiredTotal, requiredTotal > 0 {
            return approvedCount >= requiredTotal && groupsOK
        }
        if !groups.isEmpty {
            return groupsOK
        }
        return approvedCount > 0
    }

    /// Compact comma-free tally text for list/grid pills (e.g., `"2/3"`, `"3/3"`, `"1"`, `"0"`).
    public var shortCountText: String {
        if let requiredTotal, requiredTotal > 0 {
            return "\(String(approvedCount))/\(String(requiredTotal))"
        }
        return String(approvedCount)
    }

    /// Compact inline group summary (e.g., `"Company 2/2 · Consulting 0/1"`), empty when no groups exist.
    public var compactGroupsText: String {
        groups.map(\.shortBadgeText).joined(separator: " · ")
    }

    /// Multi-part human-readable breakdown for tooltips and accessibility labels.
    public var detailedBreakdownText: String {
        var parts: [String] = []
        if let requiredTotal, requiredTotal > 0 {
            parts.append("\(String(approvedCount))/\(String(requiredTotal)) approved")
        } else {
            parts.append(approvedCount == 1 ? "1 approved" : "\(String(approvedCount)) approved")
        }
        if hasChangesRequested {
            parts.append("\(String(changesRequestedCount)) changes requested")
        }
        if !groups.isEmpty {
            let groupSummary = groups.map { group in
                let check = group.isSatisfied ? " ✓" : ""
                if group.matchedReviewers.isEmpty {
                    return "\(group.name) \(String(group.approvedCount))/\(String(group.requiredCount))\(check)"
                }
                let who = group.matchedReviewers.map { "@\($0)" }.joined(separator: ", ")
                return "\(group.name) \(String(group.approvedCount))/\(String(group.requiredCount))\(check) (\(who))"
            }.joined(separator: " · ")
            parts.append(groupSummary)
        } else if !approvedReviewers.isEmpty {
            let who = approvedReviewers.map { "@\($0)" }.joined(separator: ", ")
            parts.append("by \(who)")
        }
        if let appliedRuleName, !appliedRuleName.isEmpty {
            parts.append("Rule: \(appliedRuleName)")
        }
        return parts.joined(separator: " — ")
    }

    /// Creates a pull request approval progress snapshot.
    public init(
        approvedCount: Int,
        approvedReviewers: [String],
        changesRequestedCount: Int,
        requiredTotal: Int?,
        appliedRuleName: String?,
        groups: [ApprovalGroupProgress]
    ) {
        self.approvedCount = approvedCount
        self.approvedReviewers = approvedReviewers
        self.changesRequestedCount = changesRequestedCount
        self.requiredTotal = requiredTotal
        self.appliedRuleName = appliedRuleName
        self.groups = groups
    }
}

/// Pure deterministic evaluator computing ``PRApprovalProgress`` from a pull request's reviews
/// and configured ``ApprovalRule`` list.
public enum ApprovalRuleEvaluator {
    /// Selects the most specific enabled ``ApprovalRule`` matching `pullRequest`, if any.
    ///
    /// Precedence: exact `owner/repo` > wildcard repo pattern > account-scoped > global.
    ///
    /// - Parameters:
    ///   - pullRequest: Pull request to match.
    ///   - rules: Configured approval rules.
    /// - Returns: The winning ``ApprovalRule``, or `nil` when none matches.
    public static func matchingRule(
        for pullRequest: PullRequest,
        rules: [ApprovalRule]
    ) -> ApprovalRule? {
        rules
            .filter { $0.matches(pullRequest: pullRequest) }
            .max { lhs, rhs in lhs.specificity < rhs.specificity }
    }

    /// Evaluates `pullRequest`'s live review decisions against `rules` (falling back to
    /// `pullRequest.requiredApprovalCount` when no custom rule matches).
    ///
    /// - Parameters:
    ///   - pullRequest: Pull request whose reviews are evaluated.
    ///   - rules: User-configured approval rules.
    /// - Returns: Computed ``PRApprovalProgress``.
    public static func evaluate(
        pullRequest: PullRequest,
        rules: [ApprovalRule]
    ) -> PRApprovalProgress {
        let latestByAuthor = pullRequest.latestDecisiveReviewByAuthor
        let approvers = latestByAuthor.values
            .filter { $0.state == .approved }
            .map(\.authorLogin)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let changesRequestedCount = latestByAuthor.values
            .filter { $0.state == .changesRequested }
            .count

        guard let rule = matchingRule(for: pullRequest, rules: rules) else {
            let fallbackRequired = (pullRequest.requiredApprovalCount ?? 0) > 0
                ? pullRequest.requiredApprovalCount
                : nil
            return PRApprovalProgress(
                approvedCount: approvers.count,
                approvedReviewers: approvers,
                changesRequestedCount: changesRequestedCount,
                requiredTotal: fallbackRequired,
                appliedRuleName: nil,
                groups: []
            )
        }

        // Pass 1: evaluate all explicit-login and wildcard-pattern groups so fallback
        // (`matchesAnyUnmatched`) groups only catch reviewers not already claimed.
        var explicitMatchesByGroupID: [UUID: [String]] = [:]
        var claimedNormalizedLogins: Set<String> = []
        for group in rule.groups where !group.matchesAnyUnmatched {
            let matched = approvers.filter { group.matchesExplicitly(login: $0) }
            explicitMatchesByGroupID[group.id] = matched
            for login in matched {
                claimedNormalizedLogins.insert(ApprovalGroupRequirement.normalizeLogin(login))
            }
        }

        // Pass 2: assemble group progress in configured display order.
        let groupProgress: [ApprovalGroupProgress] = rule.groups.map { group in
            let matched: [String]
            if group.matchesAnyUnmatched {
                let explicit = approvers.filter { group.matchesExplicitly(login: $0) }
                let unmatched = approvers.filter {
                    !claimedNormalizedLogins.contains(ApprovalGroupRequirement.normalizeLogin($0))
                }
                var seen = Set<String>()
                matched = (explicit + unmatched).filter {
                    seen.insert(ApprovalGroupRequirement.normalizeLogin($0)).inserted
                }
            } else {
                matched = explicitMatchesByGroupID[group.id] ?? []
            }
            return ApprovalGroupProgress(
                id: group.id,
                name: group.name,
                approvedCount: matched.count,
                requiredCount: group.requiredCount,
                matchedReviewers: matched
            )
        }

        let effectiveTotal = rule.effectiveRequiredTotal
        let resolvedTotal: Int? = effectiveTotal > 0 ? effectiveTotal : pullRequest.requiredApprovalCount

        return PRApprovalProgress(
            approvedCount: approvers.count,
            approvedReviewers: approvers,
            changesRequestedCount: changesRequestedCount,
            requiredTotal: resolvedTotal,
            appliedRuleName: rule.name,
            groups: groupProgress
        )
    }

    /// Case-insensitive wildcard matcher supporting `*` (any zero or more characters).
    ///
    /// - Parameters:
    ///   - value: Lowercased input string.
    ///   - pattern: Lowercased wildcard pattern (`*` matches any substring).
    /// - Returns: `true` if `value` matches `pattern`.
    public static func matchesWildcard(_ value: String, pattern: String) -> Bool {
        if pattern == "*" { return true }
        if !pattern.contains("*") { return value == pattern }

        let vChars = Array(value)
        let pChars = Array(pattern)
        var vi = 0
        var pi = 0
        var starIdx: Int?
        var matchIdx = 0

        while vi < vChars.count {
            if pi < pChars.count && pChars[pi] == vChars[vi] {
                vi += 1
                pi += 1
            } else if pi < pChars.count && pChars[pi] == "*" {
                starIdx = pi
                matchIdx = vi
                pi += 1
            } else if let star = starIdx {
                pi = star + 1
                matchIdx += 1
                vi = matchIdx
            } else {
                return false
            }
        }
        while pi < pChars.count && pChars[pi] == "*" {
            pi += 1
        }
        return pi == pChars.count
    }
}
