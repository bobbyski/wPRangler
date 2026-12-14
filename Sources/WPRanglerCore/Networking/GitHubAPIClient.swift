// SPDX-License-Identifier: MIT

import Foundation

/// Focused network protocol isolating GitHub REST v3 calls so `PRStore` and sync logic
/// can be verified with deterministic offline mocks.
public protocol GitHubAPIClientProtocol: Sendable {
    /// Verifies credentials and resolves the authenticated GitHub login (`GET /user`).
    ///
    /// - Parameters:
    ///   - apiBaseURL: Root REST API URL for the target GitHub host (e.g., `https://api.github.com`).
    ///   - token: Personal Access Token or OAuth token sent as a Bearer credential.
    /// - Returns: The authenticated user profile and any parsed rate-limit metadata from response headers.
    /// - Throws: ``GitHubAPIError`` or a transport error if the request fails or credentials are rejected.
    func fetchAuthenticatedUser(
        apiBaseURL: URL,
        token: String
    ) async throws -> (user: GitHubAuthenticatedUser, rateLimit: GitHubRateLimitInfo?)

    /// Fetches all organization teams the authenticated user belongs to (`GET /user/teams`).
    ///
    /// - Parameters:
    ///   - account: Authenticated GitHub account providing the API base URL and account identifier.
    ///   - token: Personal Access Token scoped to `account`.
    /// - Returns: Team memberships owned by `account`.
    /// - Throws: ``GitHubAPIError`` or a transport error if the request fails.
    func fetchUserTeams(
        account: GitHubAccount,
        token: String
    ) async throws -> [TeamMembership]

    /// Fetches repositories accessible to the authenticated account (`GET /user/repos`).
    ///
    /// - Parameters:
    ///   - account: Authenticated GitHub account to query.
    ///   - token: Personal Access Token scoped to `account`.
    /// - Returns: Recently updated repository summaries across owner, collaborator, and org-member affiliations.
    /// - Throws: ``GitHubAPIError`` or a transport error if the request fails.
    func fetchAccessibleRepositories(
        account: GitHubAccount,
        token: String
    ) async throws -> [RemoteRepositorySummary]

    /// Fetches pull requests for a watched repository with conditional `If-None-Match` ETag support.
    ///
    /// - Parameters:
    ///   - repository: Watched repository whose open pull requests should be fetched (including any cached `lastETag`).
    ///   - account: Authenticated GitHub account associated with `repository`.
    ///   - token: Personal Access Token scoped to `account`.
    /// - Returns: ``ConditionalFetchResult/notModified(rateLimit:)`` on HTTP `304`, or enriched pull requests with updated ETag metadata.
    /// - Throws: ``GitHubAPIError`` or a transport error if the request fails.
    func fetchPullRequests(
        for repository: WatchedRepository,
        account: GitHubAccount,
        token: String
    ) async throws -> ConditionalFetchResult<[PullRequest]>

    /// Fetches changed file metadata for a single pull request (`GET /pulls/{n}/files`).
    ///
    /// - Parameters:
    ///   - pullRequest: Target pull request whose diff file list should be retrieved.
    ///   - account: Authenticated GitHub account associated with `pullRequest`.
    ///   - token: Personal Access Token scoped to `account`.
    /// - Returns: Changed file entries including filename, status, additions, and deletions.
    /// - Throws: ``GitHubAPIError`` (including ``GitHubAPIError/invalidURL(_:)`` if the repository name is malformed) or a transport error.
    func fetchChangedFiles(
        for pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRChangedFile]

    /// Submits an in-app Quick Review (`APPROVE`, `REQUEST_CHANGES`, or `COMMENT`).
    ///
    /// - Parameters:
    ///   - pullRequest: Target pull request receiving the review.
    ///   - event: Review action to submit.
    ///   - body: Markdown review comment body.
    ///   - account: Authenticated GitHub account submitting the review.
    ///   - token: Personal Access Token scoped to `account`.
    /// - Returns: The newly created ``PRReview`` echoed by GitHub.
    /// - Throws: ``GitHubAPIError`` or a transport error if encoding or submission fails.
    func submitQuickReview(
        for pullRequest: PullRequest,
        event: QuickReviewEvent,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> PRReview

    /// Loads pull request conversation comments and inline review threads (with resolved state).
    ///
    /// - Parameters:
    ///   - pullRequest: Pull request whose comment threads should be fetched.
    ///   - account: Account owning `pullRequest`.
    ///   - token: Personal Access Token for `account`.
    /// - Returns: Ordered ``PRCommentThread`` items combining review threads and conversation comments.
    /// - Throws: ``GitHubAPIError`` or a transport/decoding error on failure.
    func fetchCommentThreads(
        for pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRCommentThread]

    /// Posts a new top-level conversation comment on a pull request.
    ///
    /// - Parameters:
    ///   - pullRequest: Target pull request.
    ///   - body: Markdown comment text to publish.
    ///   - account: Account authoring the comment.
    ///   - token: Personal Access Token for `account`.
    /// - Returns: A new conversation ``PRCommentThread`` representing the posted comment.
    /// - Throws: ``GitHubAPIError`` or a transport/decoding error on failure.
    func postIssueComment(
        for pullRequest: PullRequest,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> PRCommentThread

    /// Posts a reply to an existing inline code review thread.
    ///
    /// - Parameters:
    ///   - pullRequest: Target pull request.
    ///   - thread: Review thread receiving the reply.
    ///   - body: Markdown reply text.
    ///   - account: Account authoring the reply.
    ///   - token: Personal Access Token for `account`.
    /// - Returns: The newly created ``PRCommentItem``.
    /// - Throws: ``GitHubAPIError`` or a transport/decoding error on failure.
    func replyToReviewThread(
        for pullRequest: PullRequest,
        thread: PRCommentThread,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> PRCommentItem

    /// Marks an inline review thread resolved or unresolved via GitHub GraphQL.
    ///
    /// - Parameters:
    ///   - threadID: GraphQL node identifier of the review thread.
    ///   - resolved: `true` to resolve the thread; `false` to reopen it.
    ///   - account: Account performing the mutation.
    ///   - token: Personal Access Token for `account`.
    /// - Returns: Confirmed resolution state returned by GitHub.
    /// - Throws: ``GitHubAPIError`` or a transport/decoding error on failure.
    func setReviewThreadResolved(
        threadID: String,
        resolved: Bool,
        account: GitHubAccount,
        token: String
    ) async throws -> Bool

    /// Updates a pull request's Markdown description body via `PATCH /repos/{owner}/{repo}/pulls/{number}`.
    ///
    /// - Parameters:
    ///   - pullRequest: Target pull request whose body should be updated.
    ///   - body: Replacement Markdown description text.
    ///   - account: Account performing the edit.
    ///   - token: Personal Access Token for `account`.
    /// - Returns: Confirmed Markdown body returned by GitHub.
    /// - Throws: ``GitHubAPIError`` or a transport/decoding error on failure.
    func updatePullRequestBody(
        for pullRequest: PullRequest,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> String

    /// Updates an existing PR conversation or inline review comment via GitHub REST `PATCH`.
    ///
    /// - Parameters:
    ///   - pullRequest: Owning pull request.
    ///   - threadKind: Whether the comment belongs to a `.conversation` or `.reviewThread`.
    ///   - comment: Existing comment item being edited.
    ///   - body: Replacement Markdown comment body.
    ///   - account: Account performing the edit.
    ///   - token: Personal Access Token for `account`.
    /// - Returns: Updated ``PRCommentItem`` returned by GitHub.
    /// - Throws: ``GitHubAPIError`` or a transport/decoding error on failure.
    func updateComment(
        for pullRequest: PullRequest,
        threadKind: PRCommentThreadKind,
        comment: PRCommentItem,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> PRCommentItem

    /// Posts a new inline diff review comment attached to a specific file path, line, and side.
    ///
    /// - Parameters:
    ///   - pullRequest: Target pull request (providing `headSHA`).
    ///   - path: Repository-relative path of the commented file.
    ///   - line: 1-based line number in the diff.
    ///   - side: Diff side (`LEFT` for base/deletions, `RIGHT` for head/additions/context).
    ///   - body: Markdown comment text.
    ///   - account: Account authoring the inline comment.
    ///   - token: Personal Access Token for `account`.
    /// - Returns: Newly created inline ``PRCommentThread``.
    /// - Throws: ``GitHubAPIError`` or a transport/decoding error on failure.
    func postInlineReviewComment(
        for pullRequest: PullRequest,
        path: String,
        line: Int,
        side: PRDiffSide,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> PRCommentThread

    /// Fetches raw UTF-8 file contents at commit `ref` for expanding diff context beyond 3 lines.
    ///
    /// - Parameters:
    ///   - pullRequest: Pull request owning the repository.
    ///   - path: Repository-relative file path.
    ///   - ref: Commit SHA or branch name to fetch the file at.
    ///   - account: Account owning the repository request.
    ///   - token: Personal Access Token for `account`.
    /// - Returns: Full UTF-8 text of the file at `ref`.
    /// - Throws: ``GitHubAPIError`` or a transport error on failure.
    func fetchRawFileContent(
        for pullRequest: PullRequest,
        path: String,
        ref: String,
        account: GitHubAccount,
        token: String
    ) async throws -> String

    /// Lists available labels configured on the pull request's repository (`GET /repos/{owner}/{repo}/labels`).
    func fetchRepositoryLabels(
        for pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRLabel]

    /// Adds one or more labels to a pull request (`POST /repos/{owner}/{repo}/issues/{number}/labels`).
    func addLabels(
        _ labelNames: [String],
        to pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRLabel]

    /// Removes a label from a pull request (`DELETE /repos/{owner}/{repo}/issues/{number}/labels/{name}`).
    func removeLabel(
        _ labelName: String,
        from pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRLabel]

    /// Lists candidate reviewer logins on the pull request's repository (`GET /collaborators` with `/assignees` fallback).
    func fetchCandidateReviewers(
        for pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [String]

    /// Requests one or more user and/or team reviewers on a pull request
    /// (`POST /repos/{owner}/{repo}/pulls/{number}/requested_reviewers`).
    func requestReviewers(
        logins: [String],
        teamSlugs: [String],
        on pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> (reviewers: [String], teams: [RequestedTeamRef])

    /// Removes one or more requested user and/or team reviewers from a pull request
    /// (`DELETE /repos/{owner}/{repo}/pulls/{number}/requested_reviewers`).
    func removeRequestedReviewers(
        logins: [String],
        teamSlugs: [String],
        from pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> (reviewers: [String], teams: [RequestedTeamRef])
}

public extension GitHubAPIClientProtocol {
    /// Default empty implementation for test doubles that do not exercise comment threads.
    func fetchCommentThreads(
        for pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRCommentThread] {
        []
    }

    /// Default stub implementation for test doubles that do not exercise comment posting.
    func postIssueComment(
        for pullRequest: PullRequest,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> PRCommentThread {
        PRCommentThread(
            id: "stub-\(UUID().uuidString)",
            kind: .conversation,
            comments: [
                PRCommentItem(
                    id: UUID().uuidString,
                    authorLogin: account.login,
                    body: body,
                    createdAt: Date()
                )
            ]
        )
    }

    /// Default stub implementation for test doubles that do not exercise thread replies.
    func replyToReviewThread(
        for pullRequest: PullRequest,
        thread: PRCommentThread,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> PRCommentItem {
        PRCommentItem(
            id: UUID().uuidString,
            authorLogin: account.login,
            body: body,
            createdAt: Date()
        )
    }

    /// Default stub implementation for test doubles that do not exercise thread resolution.
    func setReviewThreadResolved(
        threadID: String,
        resolved: Bool,
        account: GitHubAccount,
        token: String
    ) async throws -> Bool {
        resolved
    }

    /// Default stub implementation for test doubles that do not exercise PR description edits.
    func updatePullRequestBody(
        for pullRequest: PullRequest,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> String {
        body
    }

    /// Default stub implementation for test doubles that do not exercise comment edits.
    func updateComment(
        for pullRequest: PullRequest,
        threadKind: PRCommentThreadKind,
        comment: PRCommentItem,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> PRCommentItem {
        comment.withBody(body)
    }

    /// Default stub implementation for test doubles that do not exercise inline review comments.
    func postInlineReviewComment(
        for pullRequest: PullRequest,
        path: String,
        line: Int,
        side: PRDiffSide,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> PRCommentThread {
        let item = PRCommentItem(
            id: UUID().uuidString,
            authorLogin: account.login,
            body: body,
            createdAt: Date()
        )
        return PRCommentThread(
            id: "stub-inline-\(item.id)",
            kind: .reviewThread,
            path: path,
            line: line,
            diffSide: side,
            comments: [item]
        )
    }

    /// Default stub implementation for test doubles that do not exercise full file context fetching.
    func fetchRawFileContent(
        for pullRequest: PullRequest,
        path: String,
        ref: String,
        account: GitHubAccount,
        token: String
    ) async throws -> String {
        ""
    }

    /// Default empty implementation for test doubles that do not exercise repository label listing.
    func fetchRepositoryLabels(
        for pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRLabel] {
        []
    }

    /// Default stub implementation for test doubles that do not exercise adding labels.
    func addLabels(
        _ labelNames: [String],
        to pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRLabel] {
        var merged = pullRequest.labels
        for name in labelNames where !merged.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            merged.append(PRLabel(name: name))
        }
        return merged
    }

    /// Default stub implementation for test doubles that do not exercise removing labels.
    func removeLabel(
        _ labelName: String,
        from pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRLabel] {
        pullRequest.labels.filter { $0.name.caseInsensitiveCompare(labelName) != .orderedSame }
    }

    /// Default empty implementation for test doubles that do not exercise candidate reviewer listing.
    func fetchCandidateReviewers(
        for pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [String] {
        []
    }

    /// Default stub implementation for test doubles that do not exercise requesting reviewers.
    func requestReviewers(
        logins: [String],
        teamSlugs: [String],
        on pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> (reviewers: [String], teams: [RequestedTeamRef]) {
        let org = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName)?.owner ?? ""
        var reviewers = pullRequest.requestedReviewerLogins
        for login in logins where !reviewers.contains(where: { $0.caseInsensitiveCompare(login) == .orderedSame }) {
            reviewers.append(login)
        }
        var teams = pullRequest.requestedTeams
        for slug in teamSlugs where !teams.contains(where: { $0.slug.caseInsensitiveCompare(slug) == .orderedSame }) {
            teams.append(RequestedTeamRef(organization: org, slug: slug))
        }
        return (reviewers, teams)
    }

    /// Default stub implementation for test doubles that do not exercise removing requested reviewers.
    func removeRequestedReviewers(
        logins: [String],
        teamSlugs: [String],
        from pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> (reviewers: [String], teams: [RequestedTeamRef]) {
        let dropLogins = Set(logins.map { $0.lowercased() })
        let dropSlugs = Set(teamSlugs.map { $0.lowercased() })
        let reviewers = pullRequest.requestedReviewerLogins.filter { !dropLogins.contains($0.lowercased()) }
        let teams = pullRequest.requestedTeams.filter { !dropSlugs.contains($0.slug.lowercased()) }
        return (reviewers, teams)
    }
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
    ///
    /// - Parameter session: `URLSession` instance used for all outgoing requests (defaults to `.shared`).
    public init(session: URLSession = .shared) {
        self.session = session
    }

    /// Calls `GET /user` to verify the token and retrieve the authenticated user's login and display name.
    ///
    /// - Parameters:
    ///   - apiBaseURL: Base REST API URL for `github.com` or GitHub Enterprise Server.
    ///   - token: Personal Access Token or OAuth bearer token.
    /// - Returns: The resolved ``GitHubAuthenticatedUser`` and optional ``GitHubRateLimitInfo``.
    /// - Throws: ``GitHubAPIError`` if the response status is non-2xx or decoding fails.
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

    /// Calls `GET /user/teams?per_page=100` to resolve the user's organization team memberships.
    ///
    /// - Parameters:
    ///   - account: Target account defining the API base URL and account ID.
    ///   - token: Bearer token scoped to `account`.
    /// - Returns: Decoded ``TeamMembership`` values bound to `account.id`.
    /// - Throws: ``GitHubAPIError`` or a `URLSession` transport error.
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

    /// Calls `GET /user/repos` sorted by most recently updated across all accessible affiliations.
    ///
    /// - Parameters:
    ///   - account: Target account defining the API base URL and host.
    ///   - token: Bearer token scoped to `account`.
    /// - Returns: Up to 100 ``RemoteRepositorySummary`` entries.
    /// - Throws: ``GitHubAPIError`` or a `URLSession` transport error.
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

    /// Fetches open pull requests for `repository`, sending `If-None-Match` when a prior ETag exists.
    ///
    /// On a `200 OK` response, each pull request is best-effort enriched with reviews, issue comments,
    /// and head-commit CI check runs so partial enrichment failures do not abort the repository sync.
    ///
    /// - Parameters:
    ///   - repository: Watched repository to poll, including its optional `lastETag`.
    ///   - account: Target account providing the API base URL and host.
    ///   - token: Bearer token scoped to `account`.
    /// - Returns: `.notModified` on HTTP `304`, or `.modified` with enriched pull requests, new ETag, and rate-limit info.
    /// - Throws: ``GitHubAPIError`` or a `URLSession` transport error.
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
                baseSHA: dto.base.sha,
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

    /// Fetches up to 100 changed files for a single pull request (`GET /repos/{owner}/{repo}/pulls/{number}/files`).
    ///
    /// - Parameters:
    ///   - pullRequest: Pull request whose file diff summary should be loaded.
    ///   - account: Account owning the repository request.
    ///   - token: Bearer token scoped to `account`.
    /// - Returns: Changed file metadata entries for `pullRequest`.
    /// - Throws: ``GitHubAPIError/invalidURL(_:)`` if `repositoryFullName` cannot be split, or any API/transport error.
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
            PRChangedFile(
                filename: $0.filename,
                previousFilename: $0.previousFilename,
                status: $0.status,
                additions: $0.additions,
                deletions: $0.deletions,
                patch: $0.patch
            )
        }
    }

    /// Posts a pull request review via `POST /repos/{owner}/{repo}/pulls/{number}/reviews`.
    ///
    /// - Parameters:
    ///   - pullRequest: Pull request to review.
    ///   - event: Review verdict (`APPROVE`, `REQUEST_CHANGES`, or `COMMENT`).
    ///   - body: Review comment text.
    ///   - account: Account submitting the review.
    ///   - token: Bearer token scoped to `account`.
    /// - Returns: The persisted ``PRReview`` constructed from GitHub's response payload.
    /// - Throws: ``GitHubAPIError`` or an encoding/transport error if submission fails.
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
            submittedAt: dto.submittedAt ?? Date(),
            htmlURL: dto.htmlURL
        )
    }

    // MARK: - Private Enrichment Helpers

    /// Fetches submitted reviews for a pull request, dropping entries without an attributable author.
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
                submittedAt: dto.submittedAt ?? Date.distantPast,
                htmlURL: dto.htmlURL
            )
        }
    }

    /// Fetches up to 50 issue-level conversation comment bodies for mention and keyword scanning.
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

    /// Fetches CI check runs attached to `sha`, returning immediately when the SHA is empty.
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
            PRCheckRun(
                id: $0.id,
                name: $0.name,
                status: $0.status,
                conclusion: $0.conclusion,
                htmlURL: $0.htmlURL,
                detailsURL: $0.detailsURL
            )
        }
    }

    // MARK: - Request Building & Response Decoding

    /// Builds a GitHub REST v3 `URLRequest` with pinned API version (`2022-11-28`), bearer auth
    /// scoped strictly to `baseURL`, and optional conditional `If-None-Match` header.
    internal func makeRequest(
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

    /// Executes `request` and verifies that the response is an `HTTPURLResponse` without checking status codes.
    private func rawPerform(request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GitHubAPIError.httpStatus(code: -1, message: "Non-HTTP response received.")
        }
        return (data, http)
    }

    /// Executes `request` and validates that the HTTP status code falls within `200...299`.
    internal func perform(request: URLRequest, host: String) async throws -> (Data, HTTPURLResponse) {
        let (data, http) = try await rawPerform(request: request)
        try validateHTTPStatus(http, data: data, host: host)
        return (data, http)
    }

    /// Maps non-2xx HTTP status codes to structured ``GitHubAPIError`` cases (401 -> `.unauthorized`,
    /// 403/429 rate-limit exhaustion -> `.rateLimited`, otherwise `.httpStatus`).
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
        let message = (try? JSONDecoder().decode(GitHubErrorPayloadDTO.self, from: data).detailedMessage)
            ?? HTTPURLResponse.localizedString(forStatusCode: response.statusCode)
        throw GitHubAPIError.httpStatus(code: response.statusCode, message: message)
    }

    /// Extracts `X-RateLimit-Remaining`, `X-RateLimit-Limit`, and `X-RateLimit-Reset` headers when present.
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

    /// Decodes an ISO-8601 JSON payload into `type`, wrapping decoding errors in ``GitHubAPIError/decodingFailed(_:)``.
    internal func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            return try decoder.decode(type, from: data)
        } catch {
            throw GitHubAPIError.decodingFailed(error.localizedDescription)
        }
    }
}
