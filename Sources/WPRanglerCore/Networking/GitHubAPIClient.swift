// SPDX-License-Identifier: MIT

import Foundation

/// Focused network protocol isolating GitHub REST v3 calls so `PRStore` and sync logic
/// can be verified with deterministic offline mocks.
public protocol GitHubAPIClientProtocol: Sendable {
    /// Verifies credentials and resolves the authenticated GitHub login (`GET /user`).
    func fetchAuthenticatedUser(
        apiBaseURL: URL,
        token: String
    ) async throws -> (user: GitHubAuthenticatedUser, rateLimit: GitHubRateLimitInfo?)

    /// Fetches all organization teams the authenticated user belongs to (`GET /user/teams`).
    func fetchUserTeams(
        account: GitHubAccount,
        token: String
    ) async throws -> [TeamMembership]

    /// Fetches repositories accessible to the authenticated account (`GET /user/repos`).
    func fetchAccessibleRepositories(
        account: GitHubAccount,
        token: String
    ) async throws -> [RemoteRepositorySummary]

    /// Fetches pull requests for a watched repository with conditional `If-None-Match` ETag support.
    func fetchPullRequests(
        for repository: WatchedRepository,
        account: GitHubAccount,
        token: String
    ) async throws -> ConditionalFetchResult<[PullRequest]>

    /// Fetches changed file metadata for a single pull request (`GET /pulls/{n}/files`).
    func fetchChangedFiles(
        for pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRChangedFile]

    /// Submits an in-app Quick Review (`APPROVE`, `REQUEST_CHANGES`, or `COMMENT`).
    func submitQuickReview(
        for pullRequest: PullRequest,
        event: QuickReviewEvent,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> PRReview
}

/// First-party `URLSession` GitHub REST v3 client supporting `github.com` and GitHub Enterprise Server.
///
/// ```text
///   PRStore
///      |
///      v
///   URLSessionGitHubAPIClient
///      |-- Authorization: Bearer <token> (scoped strictly to account.apiBaseURL)
///      |-- If-None-Match: <lastETag>     (304 Not Modified costs 0 rate-limit points)
///      |-- Parses X-RateLimit-Remaining / Limit / Reset
///      v
///   Apple URLSession (honors corporate root CAs, system proxies, and VPN split tunnels)
/// ```
public final class URLSessionGitHubAPIClient: GitHubAPIClientProtocol, Sendable {
    private let session: URLSession

    /// Creates a REST v3 client backed by Apple's `URLSession`.
    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func fetchAuthenticatedUser(
        apiBaseURL: URL,
        token: String
    ) async throws -> (user: GitHubAuthenticatedUser, rateLimit: GitHubRateLimitInfo?) {
        let request = try makeRequest(baseURL: apiBaseURL, path: "/user", token: token)
        let (data, response) = try await perform(request: request, host: apiBaseURL.host ?? "github.com")
        let dto = try decode(GitHubUserDTO.self, from: data)
        return (
            GitHubAuthenticatedUser(login: dto.login, name: dto.name),
            parseRateLimit(from: response)
        )
    }

    public func fetchUserTeams(
        account: GitHubAccount,
        token: String
    ) async throws -> [TeamMembership] {
        let request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: "/user/teams",
            queryItems: [URLQueryItem(name: "per_page", value: "100")],
            token: token
        )
        let (data, _) = try await perform(request: request, host: account.host)
        let dtos = try decode([GitHubTeamDTO].self, from: data)
        return dtos.map { dto in
            TeamMembership(
                accountID: account.id,
                organization: dto.organization?.login ?? "",
                slug: dto.slug,
                name: dto.name
            )
        }
    }

    public func fetchAccessibleRepositories(
        account: GitHubAccount,
        token: String
    ) async throws -> [RemoteRepositorySummary] {
        let request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: "/user/repos",
            queryItems: [
                URLQueryItem(name: "per_page", value: "100"),
                URLQueryItem(name: "sort", value: "updated"),
                URLQueryItem(name: "affiliation", value: "owner,collaborator,organization_member")
            ],
            token: token
        )
        let (data, _) = try await perform(request: request, host: account.host)
        let dtos = try decode([GitHubRepoDTO].self, from: data)
        return dtos.map { dto in
            RemoteRepositorySummary(
                id: dto.id,
                owner: dto.owner.login,
                name: dto.name,
                isPrivate: dto.isPrivate,
                description: dto.description,
                updatedAt: dto.updatedAt
            )
        }
    }

    public func fetchPullRequests(
        for repository: WatchedRepository,
        account: GitHubAccount,
        token: String
    ) async throws -> ConditionalFetchResult<[PullRequest]> {
        let path = "/repos/\(repository.owner)/\(repository.name)/pulls"
        let request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: path,
            queryItems: [
                URLQueryItem(name: "state", value: "open"),
                URLQueryItem(name: "per_page", value: "100"),
                URLQueryItem(name: "sort", value: "updated"),
                URLQueryItem(name: "direction", value: "desc")
            ],
            token: token,
            ifNoneMatch: repository.lastETag
        )

        let (data, httpResponse) = try await rawPerform(request: request)
        let rateLimit = parseRateLimit(from: httpResponse)

        if httpResponse.statusCode == 304 {
            return .notModified(rateLimit: rateLimit)
        }
        try validateHTTPStatus(httpResponse, data: data, host: account.host)

        let etag = httpResponse.value(forHTTPHeaderField: "ETag")
        let pullDTOs = try decode([GitHubPullDTO].self, from: data)

        // Enrich open PRs with reviews, CI check runs, and conversation comments concurrently.
        var enriched: [PullRequest] = []
        enriched.reserveCapacity(pullDTOs.count)

        for dto in pullDTOs {
            let reviews = (try? await fetchReviews(repo: repository, number: dto.number, account: account, token: token)) ?? []
            let comments = (try? await fetchIssueComments(repo: repository, number: dto.number, account: account, token: token)) ?? []
            let checks = (try? await fetchCheckRuns(repo: repository, sha: dto.head.sha, account: account, token: token)) ?? []

            let state: PRState
            if dto.mergedAt != nil {
                state = .merged
            } else if dto.state.lowercased() == "closed" {
                state = .closed
            } else {
                state = .open
            }

            let labels = (dto.labels ?? []).map {
                PRLabel(name: $0.name, colorHex: $0.color ?? "6B6F78")
            }
            let reviewers = (dto.requestedReviewers ?? []).map(\.login)
            let teams = (dto.requestedTeams ?? []).map {
                RequestedTeamRef(organization: repository.owner, slug: $0.slug, name: $0.name)
            }

            enriched.append(PullRequest(
                accountID: account.id,
                repositoryID: repository.id,
                repositoryFullName: repository.fullName,
                number: dto.number,
                title: dto.title,
                body: dto.body ?? "",
                authorLogin: dto.user.login,
                state: state,
                isDraft: dto.draft ?? false,
                headBranch: dto.head.ref,
                baseBranch: dto.base.ref,
                headSHA: dto.head.sha,
                htmlURL: dto.htmlURL,
                labels: labels,
                requestedReviewerLogins: reviewers,
                requestedTeams: teams,
                reviews: reviews,
                commentBodies: comments,
                checkRuns: checks,
                changedFiles: [],
                additions: dto.additions ?? 0,
                deletions: dto.deletions ?? 0,
                changedFileCount: dto.changedFiles ?? 0,
                createdAt: dto.createdAt,
                updatedAt: dto.updatedAt
            ))
        }

        return .modified(value: enriched, etag: etag, rateLimit: rateLimit)
    }

    public func fetchChangedFiles(
        for pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRChangedFile] {
        guard let parts = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName) else {
            throw GitHubAPIError.invalidURL(pullRequest.repositoryFullName)
        }
        let path = "/repos/\(parts.owner)/\(parts.name)/pulls/\(pullRequest.number)/files"
        let request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: path,
            queryItems: [URLQueryItem(name: "per_page", value: "100")],
            token: token
        )
        let (data, _) = try await perform(request: request, host: account.host)
        let dtos = try decode([GitHubChangedFileDTO].self, from: data)
        return dtos.map {
            PRChangedFile(filename: $0.filename, status: $0.status, additions: $0.additions, deletions: $0.deletions)
        }
    }

    public func submitQuickReview(
        for pullRequest: PullRequest,
        event: QuickReviewEvent,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> PRReview {
        guard let parts = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName) else {
            throw GitHubAPIError.invalidURL(pullRequest.repositoryFullName)
        }
        let path = "/repos/\(parts.owner)/\(parts.name)/pulls/\(pullRequest.number)/reviews"
        var request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: path,
            method: "POST",
            token: token
        )
        let payload = SubmitReviewPayloadDTO(event: event.rawValue, body: body)
        request.httpBody = try JSONEncoder().encode(payload)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (data, _) = try await perform(request: request, host: account.host)
        let dto = try decode(GitHubReviewDTO.self, from: data)
        return PRReview(
            id: dto.id,
            authorLogin: dto.user?.login ?? account.login,
            state: ReviewDecision(rawValue: dto.state.uppercased()) ?? .commented,
            body: dto.body ?? body,
            submittedAt: dto.submittedAt ?? Date()
        )
    }

    // MARK: - Private Enrichment Helpers

    private func fetchReviews(
        repo: WatchedRepository,
        number: Int,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRReview] {
        let request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: "/repos/\(repo.owner)/\(repo.name)/pulls/\(number)/reviews",
            queryItems: [URLQueryItem(name: "per_page", value: "100")],
            token: token
        )
        let (data, _) = try await perform(request: request, host: account.host)
        let dtos = try decode([GitHubReviewDTO].self, from: data)
        return dtos.compactMap { dto in
            guard let login = dto.user?.login else { return nil }
            let decision = ReviewDecision(rawValue: dto.state.uppercased()) ?? .commented
            return PRReview(
                id: dto.id,
                authorLogin: login,
                state: decision,
                body: dto.body ?? "",
                submittedAt: dto.submittedAt ?? Date.distantPast
            )
        }
    }

    private func fetchIssueComments(
        repo: WatchedRepository,
        number: Int,
        account: GitHubAccount,
        token: String
    ) async throws -> [String] {
        let request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: "/repos/\(repo.owner)/\(repo.name)/issues/\(number)/comments",
            queryItems: [URLQueryItem(name: "per_page", value: "50")],
            token: token
        )
        let (data, _) = try await perform(request: request, host: account.host)
        let dtos = try decode([GitHubCommentDTO].self, from: data)
        return dtos.compactMap(\.body)
    }

    private func fetchCheckRuns(
        repo: WatchedRepository,
        sha: String,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRCheckRun] {
        guard !sha.isEmpty else { return [] }
        let request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: "/repos/\(repo.owner)/\(repo.name)/commits/\(sha)/check-runs",
            queryItems: [URLQueryItem(name: "per_page", value: "100")],
            token: token
        )
        let (data, _) = try await perform(request: request, host: account.host)
        let dto = try decode(GitHubCheckRunsResponseDTO.self, from: data)
        return dto.checkRuns.map {
            PRCheckRun(id: $0.id, name: $0.name, status: $0.status, conclusion: $0.conclusion, detailsURL: $0.detailsURL)
        }
    }

    // MARK: - Request Building & Response Decoding

    private func makeRequest(
        baseURL: URL,
        path: String,
        method: String = "GET",
        queryItems: [URLQueryItem] = [],
        token: String,
        ifNoneMatch: String? = nil
    ) throws -> URLRequest {
        let baseString = baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var components = URLComponents(string: baseString + path) else {
            throw GitHubAPIError.invalidURL(baseString + path)
        }
        if !queryItems.isEmpty {
            components.queryItems = queryItems
        }
        guard let url = components.url else {
            throw GitHubAPIError.invalidURL(baseString + path)
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 25
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        request.setValue("wPRangler/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let ifNoneMatch, !ifNoneMatch.isEmpty {
            request.setValue(ifNoneMatch, forHTTPHeaderField: "If-None-Match")
        }
        return request
    }

    private func rawPerform(request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubAPIError.httpStatus(code: -1, message: "Non-HTTP response received.")
        }
        return (data, http)
    }

    private func perform(request: URLRequest, host: String) async throws -> (Data, HTTPURLResponse) {
        let (data, http) = try await rawPerform(request: request)
        try validateHTTPStatus(http, data: data, host: host)
        return (data, http)
    }

    private func validateHTTPStatus(_ response: HTTPURLResponse, data: Data, host: String) throws {
        guard !(200...299).contains(response.statusCode) else { return }

        if response.statusCode == 401 {
            throw GitHubAPIError.unauthorized(host: host)
        }
        if response.statusCode == 403 || response.statusCode == 429 {
            let rateLimit = parseRateLimit(from: response)
            if rateLimit?.remaining == 0 || response.statusCode == 429 {
                throw GitHubAPIError.rateLimited(resetDate: rateLimit?.resetDate)
            }
        }
        let message = (try? JSONDecoder().decode(GitHubErrorPayloadDTO.self, from: data).message)
            ?? HTTPURLResponse.localizedString(forStatusCode: response.statusCode)
        throw GitHubAPIError.httpStatus(code: response.statusCode, message: message)
    }

    private func parseRateLimit(from response: HTTPURLResponse) -> GitHubRateLimitInfo? {
        guard let remainingRaw = response.value(forHTTPHeaderField: "X-RateLimit-Remaining"),
              let limitRaw = response.value(forHTTPHeaderField: "X-RateLimit-Limit"),
              let remaining = Int(remainingRaw),
              let limit = Int(limitRaw) else {
            return nil
        }
        let resetDate: Date?
        if let resetRaw = response.value(forHTTPHeaderField: "X-RateLimit-Reset"),
           let epoch = TimeInterval(resetRaw) {
            resetDate = Date(timeIntervalSince1970: epoch)
        } else {
            resetDate = nil
        }
        return GitHubRateLimitInfo(remaining: remaining, limit: limit, resetDate: resetDate)
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw GitHubAPIError.decodingFailed(error.localizedDescription)
        }
    }
}
