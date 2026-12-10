// SPDX-License-Identifier: MIT

import Foundation

/// A pull request paired with its computed user-involvement metadata for rendering chips and queues.
public struct EvaluatedPullRequest: Identifiable, Sendable, Equatable, Hashable {
    /// Stable identifier matching `pullRequest.id`.
    public var id: String { pullRequest.id }
    /// Underlying pull request model.
    public let pullRequest: PullRequest
    /// Computed involvement details explaining how this PR relates to the current user.
    public let involvement: PRInvolvement

    /// Creates an evaluated pull request pairing a PR with its computed involvement.
    ///
    /// - Parameters:
    ///   - pullRequest: The pull request model.
    ///   - involvement: Involvement metadata computed for the PR's owning account.
    public init(pullRequest: PullRequest, involvement: PRInvolvement) {
        self.pullRequest = pullRequest
        self.involvement = involvement
    }
}

/// Partitioned result produced by `PRFilterEngine` for rendering both default approval queues
/// and filtered slices without mutating source state.
public struct FilteredQueueSnapshot: Sendable, Equatable {
    /// Default Set 1: PRs authored by others that need the current user's approval.
    public let needsMyApproval: [EvaluatedPullRequest]
    /// Default Set 2: Open PRs authored by any of the user's configured GitHub identities.
    public let myPRsWaiting: [EvaluatedPullRequest]
    /// Flat list of all PRs matching the active `FilterSpec` (used by `.allOpen` or custom slices).
    public let allMatching: [EvaluatedPullRequest]

    /// Creates a partitioned queue snapshot.
    ///
    /// - Parameters:
    ///   - needsMyApproval: Open non-draft PRs needing the user's approval.
    ///   - myPRsWaiting: Open PRs authored by the user waiting on reviewers.
    ///   - allMatching: Flat list of PRs visible for the active queue mode.
    public init(
        needsMyApproval: [EvaluatedPullRequest],
        myPRsWaiting: [EvaluatedPullRequest],
        allMatching: [EvaluatedPullRequest]
    ) {
        self.needsMyApproval = needsMyApproval
        self.myPRsWaiting = myPRsWaiting
        self.allMatching = allMatching
    }
}

/// Pure, deterministic 7-axis pull request filter and dual-queue classifier.
///
/// ```text
///   [PullRequest] + [GitHubAccount] + [TeamMembership] + FilterSpec
///                                 |
///                                 v
///                           PRFilterEngine
///                    (in-memory, zero network I/O)
///                                 |
///          +----------------------+----------------------+
///          v                      v                      v
///    Needs My Approval      My PRs Waiting          All Matching
///    (Default Set 1)        (Default Set 2)         (Custom Slice)
/// ```
public struct PRFilterEngine: Sendable {
    private let teamResolver: TeamMembershipResolver

    /// Creates a pull request filter engine.
    ///
    /// - Parameter teamResolver: Resolver used to match PR `requested_teams` against user memberships.
    public init(teamResolver: TeamMembershipResolver = TeamMembershipResolver()) {
        self.teamResolver = teamResolver
    }

    /// Evaluates `pullRequests` against `spec`, accounts, and resolved team memberships.
    ///
    /// - Parameters:
    ///   - pullRequests: Full list of cached pull requests to evaluate.
    ///   - accounts: Configured GitHub accounts (disabled accounts are excluded).
    ///   - teamMemberships: Resolved team memberships across configured accounts.
    ///   - spec: Active filter specification defining queue mode and facet restrictions.
    ///   - now: Reference timestamp used to evaluate `spec.staleAfterDays`.
    /// - Returns: A ``FilteredQueueSnapshot`` partitioned into Default Set 1, Default Set 2, and `allMatching`, sorted most-recently-updated first.
    public func evaluate(
        pullRequests: [PullRequest],
        accounts: [GitHubAccount],
        teamMemberships: [TeamMembership],
        spec: FilterSpec,
        now: Date = Date()
    ) -> FilteredQueueSnapshot {
        let enabledAccountsByID = Dictionary(
            uniqueKeysWithValues: accounts.filter(\.isEnabled).map { ($0.id, $0) }
        )

        var evaluated: [EvaluatedPullRequest] = []
        evaluated.reserveCapacity(pullRequests.count)

        for pr in pullRequests {
            guard let account = enabledAccountsByID[pr.accountID] else { continue }
            guard matchesScopeAndMetadata(pr: pr, spec: spec, now: now) else { continue }

            let involvement = computeInvolvement(
                pr: pr,
                account: account,
                teamMemberships: teamMemberships
            )

            guard matchesTriggerAndTeamFacets(
                involvement: involvement,
                spec: spec
            ) else { continue }

            evaluated.append(EvaluatedPullRequest(pullRequest: pr, involvement: involvement))
        }

        // Most recently updated first.
        evaluated.sort { lhs, rhs in
            if lhs.pullRequest.updatedAt != rhs.pullRequest.updatedAt {
                return lhs.pullRequest.updatedAt > rhs.pullRequest.updatedAt
            }
            return lhs.pullRequest.number > rhs.pullRequest.number
        }

        let needsApproval = evaluated.filter { item in
            item.pullRequest.state == .open
                && !item.pullRequest.isDraft
                && item.involvement.needsMyApproval
        }

        let myWaiting = evaluated.filter { item in
            item.pullRequest.state == .open
                && item.involvement.isAuthoredByMe
        }

        let allMatching: [EvaluatedPullRequest]
        switch spec.queueMode {
        case .dualQueues:
            var seen = Set<String>()
            var combined: [EvaluatedPullRequest] = []
            for item in needsApproval + myWaiting {
                if seen.insert(item.id).inserted {
                    combined.append(item)
                }
            }
            allMatching = combined
        case .needsMyApproval:
            allMatching = needsApproval
        case .myPRsWaiting:
            allMatching = myWaiting
        case .allOpen:
            allMatching = evaluated
        }

        return FilteredQueueSnapshot(
            needsMyApproval: needsApproval,
            myPRsWaiting: myWaiting,
            allMatching: allMatching
        )
    }

    /// Computes exact user involvement for one pull request under its owning account identity.
    ///
    /// - Parameters:
    ///   - pr: Pull request to analyze.
    ///   - account: Owning GitHub account providing the authenticated login handle.
    ///   - teamMemberships: Resolved team memberships for matching requested teams.
    /// - Returns: A ``PRInvolvement`` summary describing authorship, review requests, team matches, `@mentions`, and latest review decision.
    public func computeInvolvement(
        pr: PullRequest,
        account: GitHubAccount,
        teamMemberships: [TeamMembership]
    ) -> PRInvolvement {
        let login = account.login.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowerLogin = login.lowercased()

        let isAuthoredByMe = !lowerLogin.isEmpty && pr.authorLogin.lowercased() == lowerLogin
        let isDirectlyRequested = !lowerLogin.isEmpty && pr.requestedReviewerLogins.contains {
            $0.lowercased() == lowerLogin
        }
        let matchedTeams = teamResolver.matchingTeams(for: pr, memberships: teamMemberships)
        let mentionsMe = !lowerLogin.isEmpty && Self.containsMention(
            of: login,
            in: [pr.title, pr.body] + pr.commentBodies
        )
        let latestReview = lowerLogin.isEmpty ? nil : pr.latestReview(by: login)?.state

        return PRInvolvement(
            isAuthoredByMe: isAuthoredByMe,
            isDirectlyRequested: isDirectlyRequested,
            matchedTeams: matchedTeams,
            mentionsMe: mentionsMe,
            myLatestReview: latestReview
        )
    }

    /// Performs a word-boundary case-insensitive check for `@<login>` so `@bob` does not falsely match `@bobby`.
    ///
    /// - Parameters:
    ///   - login: GitHub username (without a leading `@`) to search for.
    ///   - texts: Collection of strings (such as PR title, body, and comments) to scan.
    /// - Returns: `true` if `@<login>` appears bounded by non-handle characters in any text.
    public static func containsMention(of login: String, in texts: [String]) -> Bool {
        let needle = login.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return false }
        let target = "@\(needle)"

        for text in texts where !text.isEmpty {
            let lowered = text.lowercased()
            var searchStart = lowered.startIndex
            while let range = lowered.range(of: target, range: searchStart..<lowered.endIndex) {
                let validBefore: Bool
                if range.lowerBound == lowered.startIndex {
                    validBefore = true
                } else {
                    let prev = lowered[lowered.index(before: range.lowerBound)]
                    validBefore = !isGitHubHandleChar(prev)
                }

                let validAfter: Bool
                if range.upperBound == lowered.endIndex {
                    validAfter = true
                } else {
                    let next = lowered[range.upperBound]
                    validAfter = !isGitHubHandleChar(next)
                }

                if validBefore && validAfter {
                    return true
                }
                searchStart = range.upperBound
            }
        }
        return false
    }

    // MARK: - Private Facet Predicates

    /// Evaluates account/repository scope, lifecycle state, labels, CI status, staleness, and search text.
    private func matchesScopeAndMetadata(pr: PullRequest, spec: FilterSpec, now: Date) -> Bool {
        // 1. Account & Repository scope
        if !spec.accountIDs.isEmpty && !spec.accountIDs.contains(pr.accountID) {
            return false
        }
        if !spec.repositoryIDs.isEmpty && !spec.repositoryIDs.contains(pr.repositoryID) {
            return false
        }

        // 2. State & Draft filter
        switch spec.stateFilter {
        case .openOnly:
            guard pr.state == .open && !pr.isDraft else { return false }
        case .includeDrafts:
            guard pr.state == .open else { return false }
        case .draftsOnly:
            guard pr.state == .open && pr.isDraft else { return false }
        case .closedOnly:
            guard pr.state == .closed || pr.state == .merged else { return false }
        case .all:
            break
        }

        // 3. Labels (include + exclude)
        let prLabels = Set(pr.labels.map { $0.name.lowercased() })
        if !spec.excludedLabels.isEmpty {
            for excluded in spec.excludedLabels where prLabels.contains(excluded.lowercased()) {
                return false
            }
        }
        if !spec.includedLabels.isEmpty {
            let wanted = spec.includedLabels.map { $0.lowercased() }
            switch spec.labelCombinator {
            case .any:
                guard wanted.contains(where: { prLabels.contains($0) }) else { return false }
            case .all:
                guard wanted.allSatisfy({ prLabels.contains($0) }) else { return false }
            }
        }

        // 3b. Authors / Users (include + exclude)
        let normalizedAuthor = pr.authorLogin.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !spec.excludedUsers.isEmpty {
            let excludedSet = Set(spec.excludedUsers.map { Self.normalizeUsername($0) })
            if excludedSet.contains(normalizedAuthor) {
                return false
            }
        }
        if !spec.includedUsers.isEmpty {
            let includedSet = Set(spec.includedUsers.map { Self.normalizeUsername($0) })
            guard includedSet.contains(normalizedAuthor) else { return false }
        }

        // 4. CI status
        switch spec.ciFilter {
        case .any:
            break
        case .passing:
            guard pr.ciStatus == .passing else { return false }
        case .failing:
            guard pr.ciStatus == .failing else { return false }
        case .pending:
            guard pr.ciStatus == .pending else { return false }
        }

        // 5. Stale threshold
        if let staleDays = spec.staleAfterDays, staleDays > 0 {
            let cutoff = now.addingTimeInterval(-Double(staleDays) * 86_400)
            guard pr.updatedAt <= cutoff else { return false }
        }

        // 6. Instant free-text search
        let query = spec.searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            let numberToken = "#\(pr.number)"
            let matches = numberToken.contains(query)
                || String(pr.number) == query
                || pr.title.lowercased().contains(query)
                || pr.repositoryFullName.lowercased().contains(query)
                || pr.authorLogin.lowercased().contains(query)
                || pr.headBranch.lowercased().contains(query)
                || pr.body.lowercased().contains(query)
                || pr.labels.contains { $0.name.lowercased().contains(query) }
            guard matches else { return false }
        }

        return true
    }

    /// Evaluates optional team-key narrowing and multi-select involvement triggers (`OR` / `AND`).
    private func matchesTriggerAndTeamFacets(
        involvement: PRInvolvement,
        spec: FilterSpec
    ) -> Bool {
        // Optional specific team narrowing
        if !spec.selectedTeamKeys.isEmpty {
            let loweredSelected = Set(spec.selectedTeamKeys.map { $0.lowercased() })
            let prMatchedKeys = Set(involvement.matchedTeams.map(\.normalizedKey))
            let prMatchedSlugs = Set(involvement.matchedTeams.map { $0.slug.lowercased() })
            let hasOverlap = !loweredSelected.isDisjoint(with: prMatchedKeys)
                || !loweredSelected.isDisjoint(with: prMatchedSlugs)
            guard hasOverlap else { return false }
        }

        guard !spec.triggers.isEmpty else { return true }

        func matchesSingle(_ trigger: PRTriggerFilter) -> Bool {
            switch trigger {
            case .requestingMe:
                return involvement.isDirectlyRequested
            case .requestingMyTeams:
                return involvement.isTeamRequested
            case .mentionsMe:
                return involvement.mentionsMe
            case .authoredByMe:
                return involvement.isAuthoredByMe
            }
        }

        switch spec.triggerCombinator {
        case .any:
            return spec.triggers.contains(where: matchesSingle)
        case .all:
            return spec.triggers.allSatisfy(matchesSingle)
        }
    }

    /// Returns `true` for characters valid within a GitHub username (`[A-Za-z0-9_-]`).
    private static func isGitHubHandleChar(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "-" || character == "_"
    }

    /// Normalizes a user filter token by trimming whitespace, stripping leading `@`, and lowercasing.
    private static func normalizeUsername(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while trimmed.hasPrefix("@") {
            trimmed.removeFirst()
        }
        return trimmed.lowercased()
    }
}
