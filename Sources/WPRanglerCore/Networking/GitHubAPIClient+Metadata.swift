// SPDX-License-Identifier: MIT

import Foundation

/// GitHub REST v3 label management and pull request reviewer-request extensions for
/// ``URLSessionGitHubAPIClient``.
extension URLSessionGitHubAPIClient {
    /// Lists up to 100 labels configured on the pull request's repository
    /// (`GET /repos/{owner}/{repo}/labels?per_page=100`).
    ///
    /// - Parameters:
    ///   - pullRequest: Pull request whose repository labels should be fetched.
    ///   - account: Owning GitHub account.
    ///   - token: Personal Access Token scoped to `account`.
    /// - Returns: Sorted repository ``PRLabel`` entries.
    public func fetchRepositoryLabels(
        for pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRLabel] {
        guard let parts = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName) else {
            throw GitHubAPIError.invalidURL(pullRequest.repositoryFullName)
        }
        let request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: "/repos/\(parts.owner)/\(parts.name)/labels",
            queryItems: [URLQueryItem(name: "per_page", value: "100")],
            token: token
        )
        let (data, _) = try await perform(request: request, host: account.host)
        let raw = try decode([RawLabelDTO].self, from: data)
        return raw
            .map { PRLabel(name: $0.name, colorHex: $0.color ?? "6B6F78") }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Adds one or more labels to a pull request
    /// (`POST /repos/{owner}/{repo}/issues/{number}/labels`).
    ///
    /// - Parameters:
    ///   - labelNames: Label names to attach (GitHub creates missing labels if permitted).
    ///   - pullRequest: Target pull request.
    ///   - account: Owning GitHub account.
    ///   - token: Personal Access Token scoped to `account`.
    /// - Returns: Full updated array of ``PRLabel`` items attached to the pull request.
    public func addLabels(
        _ labelNames: [String],
        to pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRLabel] {
        guard let parts = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName) else {
            throw GitHubAPIError.invalidURL(pullRequest.repositoryFullName)
        }
        let cleaned = labelNames
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return pullRequest.labels }

        var request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: "/repos/\(parts.owner)/\(parts.name)/issues/\(pullRequest.number)/labels",
            method: "POST",
            token: token
        )
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(AddLabelsPayload(labels: cleaned))

        let (data, _) = try await perform(request: request, host: account.host)
        let raw = try decode([RawLabelDTO].self, from: data)
        return raw.map { PRLabel(name: $0.name, colorHex: $0.color ?? "6B6F78") }
    }

    /// Removes a label from a pull request
    /// (`DELETE /repos/{owner}/{repo}/issues/{number}/labels/{encodedName}`).
    ///
    /// - Parameters:
    ///   - labelName: Exact label name to detach.
    ///   - pullRequest: Target pull request.
    ///   - account: Owning GitHub account.
    ///   - token: Personal Access Token scoped to `account`.
    /// - Returns: Remaining ``PRLabel`` items on the pull request.
    public func removeLabel(
        _ labelName: String,
        from pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRLabel] {
        guard let parts = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName) else {
            throw GitHubAPIError.invalidURL(pullRequest.repositoryFullName)
        }
        let encoded = Self.encodePathSegment(labelName)
        let request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: "/repos/\(parts.owner)/\(parts.name)/issues/\(pullRequest.number)/labels/\(encoded)",
            method: "DELETE",
            token: token
        )
        let (data, _) = try await perform(request: request, host: account.host)
        if !data.isEmpty, let raw = try? decode([RawLabelDTO].self, from: data) {
            return raw.map { PRLabel(name: $0.name, colorHex: $0.color ?? "6B6F78") }
        }
        return pullRequest.labels.filter { $0.name.caseInsensitiveCompare(labelName) != .orderedSame }
    }

    /// Lists candidate reviewer logins on the pull request's repository.
    ///
    /// Attempts `GET /repos/{owner}/{repo}/collaborators?per_page=100` first and gracefully
    /// falls back to `GET /repos/{owner}/{repo}/assignees?per_page=100` when the token does not
    /// have push/collaborator-listing permissions.
    public func fetchCandidateReviewers(
        for pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [String] {
        guard let parts = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName) else {
            throw GitHubAPIError.invalidURL(pullRequest.repositoryFullName)
        }

        let endpoints = [
            "/repos/\(parts.owner)/\(parts.name)/collaborators",
            "/repos/\(parts.owner)/\(parts.name)/assignees",
        ]
        var lastError: Error?
        for path in endpoints {
            do {
                let request = try makeRequest(
                    baseURL: account.apiBaseURL,
                    path: path,
                    queryItems: [URLQueryItem(name: "per_page", value: "100")],
                    token: token
                )
                let (data, _) = try await perform(request: request, host: account.host)
                let users = try decode([RawUserLoginDTO].self, from: data)
                return Array(Set(users.map(\.login)))
                    .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
            } catch {
                lastError = error
            }
        }
        if let lastError { throw lastError }
        return []
    }

    /// Requests user and/or team reviewers on a pull request
    /// (`POST /repos/{owner}/{repo}/pulls/{number}/requested_reviewers`).
    public func requestReviewers(
        logins: [String],
        teamSlugs: [String],
        on pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> (reviewers: [String], teams: [RequestedTeamRef]) {
        try await mutateRequestedReviewers(
            method: "POST",
            logins: logins,
            teamSlugs: teamSlugs,
            pullRequest: pullRequest,
            account: account,
            token: token
        )
    }

    /// Removes requested user and/or team reviewers from a pull request
    /// (`DELETE /repos/{owner}/{repo}/pulls/{number}/requested_reviewers`).
    public func removeRequestedReviewers(
        logins: [String],
        teamSlugs: [String],
        from pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> (reviewers: [String], teams: [RequestedTeamRef]) {
        try await mutateRequestedReviewers(
            method: "DELETE",
            logins: logins,
            teamSlugs: teamSlugs,
            pullRequest: pullRequest,
            account: account,
            token: token
        )
    }

    // MARK: - Private Helpers

    private func mutateRequestedReviewers(
        method: String,
        logins: [String],
        teamSlugs: [String],
        pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> (reviewers: [String], teams: [RequestedTeamRef]) {
        guard let parts = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName) else {
            throw GitHubAPIError.invalidURL(pullRequest.repositoryFullName)
        }
        let cleanedLogins = logins
            .map { Self.stripLeadingAt($0) }
            .filter { !$0.isEmpty }
        let cleanedTeams = teamSlugs
            .map { Self.extractTeamSlug($0) }
            .filter { !$0.isEmpty }

        guard !cleanedLogins.isEmpty || !cleanedTeams.isEmpty else {
            return (pullRequest.requestedReviewerLogins, pullRequest.requestedTeams)
        }

        var request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: "/repos/\(parts.owner)/\(parts.name)/pulls/\(pullRequest.number)/requested_reviewers",
            method: method,
            token: token
        )
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload = RequestedReviewersPayload(
            reviewers: cleanedLogins.isEmpty ? nil : cleanedLogins,
            team_reviewers: cleanedTeams.isEmpty ? nil : cleanedTeams
        )
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, _) = try await perform(request: request, host: account.host)
        if !data.isEmpty, let response = try? decode(RequestedReviewersResponseDTO.self, from: data) {
            let reviewers = (response.requested_reviewers ?? []).map(\.login)
            let teams = (response.requested_teams ?? []).map {
                RequestedTeamRef(organization: parts.owner, slug: $0.slug, name: $0.name)
            }
            return (reviewers, teams)
        }

        // Local fallback if a proxy/enterprise server returns 204 No Content.
        if method == "POST" {
            var updatedReviewers = pullRequest.requestedReviewerLogins
            for login in cleanedLogins where !updatedReviewers.contains(where: { $0.caseInsensitiveCompare(login) == .orderedSame }) {
                updatedReviewers.append(login)
            }
            var updatedTeams = pullRequest.requestedTeams
            for slug in cleanedTeams where !updatedTeams.contains(where: { $0.slug.caseInsensitiveCompare(slug) == .orderedSame }) {
                updatedTeams.append(RequestedTeamRef(organization: parts.owner, slug: slug))
            }
            return (updatedReviewers, updatedTeams)
        } else {
            let dropLogins = Set(cleanedLogins.map { $0.lowercased() })
            let dropTeams = Set(cleanedTeams.map { $0.lowercased() })
            return (
                pullRequest.requestedReviewerLogins.filter { !dropLogins.contains($0.lowercased()) },
                pullRequest.requestedTeams.filter { !dropTeams.contains($0.slug.lowercased()) }
            )
        }
    }

    /// Percent-encodes a single URL path segment including `/`, `?`, `#`, spaces, and `:`.
    private static func encodePathSegment(_ raw: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/:?#[]@!$&'()*+,;=")
        return raw.addingPercentEncoding(withAllowedCharacters: allowed) ?? raw
    }

    private static func stripLeadingAt(_ raw: String) -> String {
        var trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("@") { trimmed.removeFirst() }
        return trimmed
    }

    private static func extractTeamSlug(_ raw: String) -> String {
        let stripped = stripLeadingAt(raw)
        if let slash = stripped.lastIndex(of: "/") {
            return String(stripped[stripped.index(after: slash)...])
        }
        return stripped
    }
}

private struct RawLabelDTO: Decodable {
    let name: String
    let color: String?
}

private struct RawUserLoginDTO: Decodable {
    let login: String
}

private struct AddLabelsPayload: Encodable {
    let labels: [String]
}

private struct RequestedReviewersPayload: Encodable {
    let reviewers: [String]?
    let team_reviewers: [String]?
}

private struct RequestedReviewersResponseDTO: Decodable {
    struct TeamDTO: Decodable {
        let slug: String
        let name: String?
    }
    let requested_reviewers: [RawUserLoginDTO]?
    let requested_teams: [TeamDTO]?
}
