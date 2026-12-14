// SPDX-License-Identifier: MIT

import Foundation
import OSLog

/// Label management and reviewer-request actions on ``PRStore`` for the PR Overview inspector.
@MainActor
extension PRStore {
    // MARK: - Repository Labels & Label Mutations

    /// Fetches available labels configured on `pullRequest`'s repository (cached per repository).
    ///
    /// - Parameters:
    ///   - pullRequest: Pull request identifying the target repository and account.
    ///   - force: When `true`, refetches even if cached labels already exist.
    public func loadRepositoryLabelsIfNeeded(for pullRequest: PullRequest, force: Bool = false) async {
        let repoID = pullRequest.repositoryID
        if !force, availableLabelsByRepoID[repoID] != nil { return }
        guard !loadingLabelsRepoIDs.contains(repoID) else { return }

        if isDemoMode {
            availableLabelsByRepoID[repoID] = demoLabels(for: pullRequest)
            return
        }

        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }),
              let token = try? accountCoordinator.token(for: account), !token.isEmpty else {
            return
        }

        loadingLabelsRepoIDs.insert(repoID)
        defer { loadingLabelsRepoIDs.remove(repoID) }

        do {
            let fetched = try await apiClient.fetchRepositoryLabels(
                for: pullRequest,
                account: account,
                token: token
            )
            availableLabelsByRepoID[repoID] = fetched
        } catch {
            logger.error("Failed loading repository labels: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Returns deduplicated sorted labels available to attach to `pullRequest` (combining fetched
    /// repository labels with labels already observed on PRs in the same repository).
    public func availableLabels(for pullRequest: PullRequest) -> [PRLabel] {
        var byLower: [String: PRLabel] = [:]
        for label in availableLabelsByRepoID[pullRequest.repositoryID] ?? [] {
            byLower[label.name.lowercased()] = label
        }
        for pr in pullRequests where pr.repositoryID == pullRequest.repositoryID {
            for label in pr.labels where byLower[label.name.lowercased()] == nil {
                byLower[label.name.lowercased()] = label
            }
        }
        return byLower.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// Attaches `labelName` to `pullRequest` on GitHub (or locally in Demo Mode) and persists state.
    ///
    /// - Parameters:
    ///   - labelName: Label name to add (trimmed; ignored when empty).
    ///   - pullRequest: Target pull request.
    public func addLabel(_ labelName: String, to pullRequest: PullRequest) async throws {
        let trimmed = labelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }) else {
            throw GitHubAPIError.missingToken(accountLabel: "Unknown Account")
        }

        let updatedLabels: [PRLabel]
        if isDemoMode {
            var next = pullRequest.labels
            if !next.contains(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
                let existingColor = availableLabels(for: pullRequest)
                    .first { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }?.colorHex ?? "6B6F78"
                next.append(PRLabel(name: trimmed, colorHex: existingColor))
            }
            updatedLabels = next
        } else {
            guard let token = try accountCoordinator.token(for: account), !token.isEmpty else {
                throw GitHubAPIError.missingToken(accountLabel: account.label)
            }
            updatedLabels = try await apiClient.addLabels(
                [trimmed],
                to: pullRequest,
                account: account,
                token: token
            )
        }

        if let idx = pullRequests.firstIndex(where: { $0.id == pullRequest.id }) {
            pullRequests[idx] = pullRequests[idx].withLabels(updatedLabels)
        }
        // Cache any newly created label in availableLabelsByRepoID too.
        var cached = availableLabelsByRepoID[pullRequest.repositoryID] ?? []
        for label in updatedLabels where !cached.contains(where: { $0.name.caseInsensitiveCompare(label.name) == .orderedSame }) {
            cached.append(label)
        }
        availableLabelsByRepoID[pullRequest.repositoryID] = cached.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }

        statusMessage = "Added label \"\(trimmed)\" to \(pullRequest.displayNumber)"
        persistState()
    }

    /// Removes `labelName` from `pullRequest` on GitHub (or locally in Demo Mode) and persists state.
    ///
    /// - Parameters:
    ///   - labelName: Label name to remove.
    ///   - pullRequest: Target pull request.
    public func removeLabel(_ labelName: String, from pullRequest: PullRequest) async throws {
        let trimmed = labelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }) else {
            throw GitHubAPIError.missingToken(accountLabel: "Unknown Account")
        }

        let updatedLabels: [PRLabel]
        if isDemoMode {
            updatedLabels = pullRequest.labels.filter {
                $0.name.caseInsensitiveCompare(trimmed) != .orderedSame
            }
        } else {
            guard let token = try accountCoordinator.token(for: account), !token.isEmpty else {
                throw GitHubAPIError.missingToken(accountLabel: account.label)
            }
            updatedLabels = try await apiClient.removeLabel(
                trimmed,
                from: pullRequest,
                account: account,
                token: token
            )
        }

        if let idx = pullRequests.firstIndex(where: { $0.id == pullRequest.id }) {
            pullRequests[idx] = pullRequests[idx].withLabels(updatedLabels)
        }
        statusMessage = "Removed label \"\(trimmed)\" from \(pullRequest.displayNumber)"
        persistState()
    }

    // MARK: - Candidate Reviewers & Review Request Mutations

    /// Fetches candidate reviewer logins for `pullRequest`'s repository (cached per repository).
    ///
    /// - Parameters:
    ///   - pullRequest: Pull request identifying the target repository and account.
    ///   - force: When `true`, refetches even if cached candidates already exist.
    public func loadCandidateReviewersIfNeeded(for pullRequest: PullRequest, force: Bool = false) async {
        let repoID = pullRequest.repositoryID
        if !force, candidateReviewersByRepoID[repoID] != nil { return }
        guard !loadingReviewersRepoIDs.contains(repoID) else { return }

        if isDemoMode {
            candidateReviewersByRepoID[repoID] = demoCandidateReviewers(for: pullRequest)
            return
        }

        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }),
              let token = try? accountCoordinator.token(for: account), !token.isEmpty else {
            return
        }

        loadingReviewersRepoIDs.insert(repoID)
        defer { loadingReviewersRepoIDs.remove(repoID) }

        do {
            let fetched = try await apiClient.fetchCandidateReviewers(
                for: pullRequest,
                account: account,
                token: token
            )
            candidateReviewersByRepoID[repoID] = fetched
        } catch {
            logger.error("Failed loading candidate reviewers: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Returns deduplicated candidate reviewer logins for `pullRequest` (combining fetched
    /// collaborators/assignees with known participants on this account, excluding the PR author).
    public func candidateReviewers(for pullRequest: PullRequest) -> [String] {
        let authorLower = pullRequest.authorLogin.lowercased()
        var byLower: [String: String] = [:]

        func add(_ login: String) {
            let trimmed = login.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = trimmed.lowercased()
            guard !key.isEmpty, key != authorLower, !key.hasSuffix("[bot]") else { return }
            if byLower[key] == nil { byLower[key] = trimmed }
        }

        for login in candidateReviewersByRepoID[pullRequest.repositoryID] ?? [] {
            add(login)
        }
        for pr in pullRequests where pr.accountID == pullRequest.accountID {
            add(pr.authorLogin)
            for req in pr.requestedReviewerLogins { add(req) }
            for review in pr.reviews { add(review.authorLogin) }
        }
        return byLower.values.sorted {
            $0.localizedCaseInsensitiveCompare($1) == .orderedAscending
        }
    }

    /// Returns deduplicated candidate teams available to request on `pullRequest`.
    public func candidateTeams(for pullRequest: PullRequest) -> [RequestedTeamRef] {
        let repoOrg = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName)?.owner ?? ""
        var byID: [String: RequestedTeamRef] = [:]

        for team in teamMemberships where team.accountID == pullRequest.accountID {
            if repoOrg.isEmpty || team.organization.caseInsensitiveCompare(repoOrg) == .orderedSame {
                let ref = RequestedTeamRef(organization: team.organization, slug: team.slug, name: team.name)
                byID[ref.id] = ref
            }
        }
        for pr in pullRequests where pr.repositoryID == pullRequest.repositoryID {
            for team in pr.requestedTeams {
                byID[team.id] = team
            }
        }
        return byID.values.sorted {
            $0.displayHandle.localizedCaseInsensitiveCompare($1.displayHandle) == .orderedAscending
        }
    }

    /// Requests a user review on `pullRequest` via GitHub REST v3 (or locally in Demo Mode).
    ///
    /// - Parameters:
    ///   - login: GitHub username to request (`@`-tolerant).
    ///   - pullRequest: Target pull request.
    public func requestReviewer(login: String, on pullRequest: PullRequest) async throws {
        var cleaned = login.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("@") { cleaned.removeFirst() }
        guard !cleaned.isEmpty else { return }

        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }) else {
            throw GitHubAPIError.missingToken(accountLabel: "Unknown Account")
        }

        let result: (reviewers: [String], teams: [RequestedTeamRef])
        if isDemoMode {
            var nextReviewers = pullRequest.requestedReviewerLogins
            if !nextReviewers.contains(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) {
                nextReviewers.append(cleaned)
            }
            result = (nextReviewers, pullRequest.requestedTeams)
        } else {
            guard let token = try accountCoordinator.token(for: account), !token.isEmpty else {
                throw GitHubAPIError.missingToken(accountLabel: account.label)
            }
            result = try await apiClient.requestReviewers(
                logins: [cleaned],
                teamSlugs: [],
                on: pullRequest,
                account: account,
                token: token
            )
        }

        if let idx = pullRequests.firstIndex(where: { $0.id == pullRequest.id }) {
            pullRequests[idx] = pullRequests[idx].withRequestedReviewers(result.reviewers, teams: result.teams)
        }
        statusMessage = "Requested review from @\(cleaned) on \(pullRequest.displayNumber)"
        persistState()
    }

    /// Requests a team review on `pullRequest` via GitHub REST v3 (or locally in Demo Mode).
    ///
    /// - Parameters:
    ///   - teamSlug: Team slug or `@org/team` handle.
    ///   - pullRequest: Target pull request.
    public func requestTeamReview(teamSlug: String, on pullRequest: PullRequest) async throws {
        var cleaned = teamSlug.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("@") { cleaned.removeFirst() }
        if let slash = cleaned.lastIndex(of: "/") {
            cleaned = String(cleaned[cleaned.index(after: slash)...])
        }
        guard !cleaned.isEmpty else { return }

        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }) else {
            throw GitHubAPIError.missingToken(accountLabel: "Unknown Account")
        }

        let org = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName)?.owner ?? ""
        let result: (reviewers: [String], teams: [RequestedTeamRef])
        if isDemoMode {
            var nextTeams = pullRequest.requestedTeams
            if !nextTeams.contains(where: { $0.slug.caseInsensitiveCompare(cleaned) == .orderedSame }) {
                nextTeams.append(RequestedTeamRef(organization: org, slug: cleaned))
            }
            result = (pullRequest.requestedReviewerLogins, nextTeams)
        } else {
            guard let token = try accountCoordinator.token(for: account), !token.isEmpty else {
                throw GitHubAPIError.missingToken(accountLabel: account.label)
            }
            result = try await apiClient.requestReviewers(
                logins: [],
                teamSlugs: [cleaned],
                on: pullRequest,
                account: account,
                token: token
            )
        }

        if let idx = pullRequests.firstIndex(where: { $0.id == pullRequest.id }) {
            pullRequests[idx] = pullRequests[idx].withRequestedReviewers(result.reviewers, teams: result.teams)
        }
        statusMessage = "Requested team review from \(cleaned) on \(pullRequest.displayNumber)"
        persistState()
    }

    /// Removes a requested user reviewer from `pullRequest` via GitHub REST v3 (or locally in Demo Mode).
    ///
    /// - Parameters:
    ///   - login: GitHub username to remove from requested reviewers.
    ///   - pullRequest: Target pull request.
    public func removeRequestedReviewer(login: String, from pullRequest: PullRequest) async throws {
        var cleaned = login.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("@") { cleaned.removeFirst() }
        guard !cleaned.isEmpty else { return }

        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }) else {
            throw GitHubAPIError.missingToken(accountLabel: "Unknown Account")
        }

        let result: (reviewers: [String], teams: [RequestedTeamRef])
        if isDemoMode {
            let next = pullRequest.requestedReviewerLogins.filter {
                $0.caseInsensitiveCompare(cleaned) != .orderedSame
            }
            result = (next, pullRequest.requestedTeams)
        } else {
            guard let token = try accountCoordinator.token(for: account), !token.isEmpty else {
                throw GitHubAPIError.missingToken(accountLabel: account.label)
            }
            result = try await apiClient.removeRequestedReviewers(
                logins: [cleaned],
                teamSlugs: [],
                from: pullRequest,
                account: account,
                token: token
            )
        }

        if let idx = pullRequests.firstIndex(where: { $0.id == pullRequest.id }) {
            pullRequests[idx] = pullRequests[idx].withRequestedReviewers(result.reviewers, teams: result.teams)
        }
        statusMessage = "Removed @\(cleaned) from requested reviewers on \(pullRequest.displayNumber)"
        persistState()
    }

    /// Removes a requested team reviewer from `pullRequest` via GitHub REST v3 (or locally in Demo Mode).
    ///
    /// - Parameters:
    ///   - teamSlug: Team slug to remove from requested teams.
    ///   - pullRequest: Target pull request.
    public func removeRequestedTeam(teamSlug: String, from pullRequest: PullRequest) async throws {
        var cleaned = teamSlug.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.hasPrefix("@") { cleaned.removeFirst() }
        if let slash = cleaned.lastIndex(of: "/") {
            cleaned = String(cleaned[cleaned.index(after: slash)...])
        }
        guard !cleaned.isEmpty else { return }

        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }) else {
            throw GitHubAPIError.missingToken(accountLabel: "Unknown Account")
        }

        let result: (reviewers: [String], teams: [RequestedTeamRef])
        if isDemoMode {
            let nextTeams = pullRequest.requestedTeams.filter {
                $0.slug.caseInsensitiveCompare(cleaned) != .orderedSame
            }
            result = (pullRequest.requestedReviewerLogins, nextTeams)
        } else {
            guard let token = try accountCoordinator.token(for: account), !token.isEmpty else {
                throw GitHubAPIError.missingToken(accountLabel: account.label)
            }
            result = try await apiClient.removeRequestedReviewers(
                logins: [],
                teamSlugs: [cleaned],
                from: pullRequest,
                account: account,
                token: token
            )
        }

        if let idx = pullRequests.firstIndex(where: { $0.id == pullRequest.id }) {
            pullRequests[idx] = pullRequests[idx].withRequestedReviewers(result.reviewers, teams: result.teams)
        }
        statusMessage = "Removed team \(cleaned) from requested reviewers on \(pullRequest.displayNumber)"
        persistState()
    }

    // MARK: - Demo Mode Helpers

    private func demoLabels(for pullRequest: PullRequest) -> [PRLabel] {
        let base = [
            PRLabel(name: "security", colorHex: "B03B30"),
            PRLabel(name: "auth", colorHex: "7353E0"),
            PRLabel(name: "bug", colorHex: "D73A4A"),
            PRLabel(name: "enhancement", colorHex: "0B7389"),
            PRLabel(name: "merge me", colorHex: "17794B"),
            PRLabel(name: "documentation", colorHex: "0075CA"),
            PRLabel(name: "needs-tests", colorHex: "D97706"),
        ]
        var byLower = Dictionary(uniqueKeysWithValues: base.map { ($0.name.lowercased(), $0) })
        for label in pullRequest.labels {
            byLower[label.name.lowercased()] = label
        }
        return byLower.values.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private func demoCandidateReviewers(for pullRequest: PullRequest) -> [String] {
        ["elena", "marcus", "priya", "calixta-secu", "JB185572", "dev-lead"]
            .filter { $0.caseInsensitiveCompare(pullRequest.authorLogin) != .orderedSame }
    }
}
