// SPDX-License-Identifier: MIT

import Foundation

/// GitHub GraphQL v4 + REST v3 comment thread, reply, and resolution extensions for ``URLSessionGitHubAPIClient``.
///
/// Uses GitHub's GraphQL endpoint (`/graphql` on `api.github.com` or `/api/graphql` on GitHub Enterprise Server)
/// so inline code review threads include exact `isResolved` and `isOutdated` states, with automatic REST v3
/// fallback when GraphQL is unavailable.
extension URLSessionGitHubAPIClient {
    /// Loads pull request conversation comments and inline review threads (with resolved state).
    ///
    /// - Parameters:
    ///   - pullRequest: Pull request whose comment threads should be fetched.
    ///   - account: Account owning `pullRequest`.
    ///   - token: Personal Access Token for `account`.
    /// - Returns: Ordered ``PRCommentThread`` items combining review threads and conversation comments.
    /// - Throws: ``GitHubAPIError`` or a transport/decoding error when both GraphQL and REST fallback fail.
    public func fetchCommentThreads(
        for pullRequest: PullRequest,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRCommentThread] {
        guard let parts = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName) else {
            throw GitHubAPIError.invalidURL(pullRequest.repositoryFullName)
        }

        if let graphQLThreads = try? await fetchCommentThreadsViaGraphQL(
            owner: parts.owner,
            repo: parts.name,
            number: pullRequest.number,
            account: account,
            token: token
        ) {
            return graphQLThreads
        }

        // Graceful fallback to REST v3 for older GitHub Enterprise Server deployments without GraphQL.
        return try await fetchCommentThreadsViaREST(
            owner: parts.owner,
            repo: parts.name,
            number: pullRequest.number,
            account: account,
            token: token
        )
    }

    /// Posts a new top-level conversation comment via `POST /repos/{owner}/{repo}/issues/{number}/comments`.
    ///
    /// - Parameters:
    ///   - pullRequest: Target pull request.
    ///   - body: Markdown comment text.
    ///   - account: Account authoring the comment.
    ///   - token: Personal Access Token for `account`.
    /// - Returns: A new conversation ``PRCommentThread`` representing the posted comment.
    /// - Throws: ``GitHubAPIError`` or an encoding/transport error on failure.
    public func postIssueComment(
        for pullRequest: PullRequest,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> PRCommentThread {
        guard let parts = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName) else {
            throw GitHubAPIError.invalidURL(pullRequest.repositoryFullName)
        }
        var request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: "/repos/\(parts.owner)/\(parts.name)/issues/\(pullRequest.number)/comments",
            method: "POST",
            token: token
        )
        request.httpBody = try JSONEncoder().encode(CommentBodyPayloadDTO(body: body))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (data, _) = try await perform(request: request, host: account.host)
        let dto = try decode(RESTIssueCommentDTO.self, from: data)
        let item = PRCommentItem(
            id: dto.nodeID ?? "issue-comment-\(dto.id)",
            databaseID: dto.id,
            authorLogin: dto.user?.login ?? account.login,
            body: dto.body ?? body,
            createdAt: dto.createdAt ?? Date(),
            updatedAt: dto.updatedAt ?? dto.createdAt ?? Date(),
            htmlURL: dto.htmlURL
        )
        return PRCommentThread(
            id: "conversation-\(item.id)",
            kind: .conversation,
            comments: [item]
        )
    }

    /// Posts a reply to an existing inline review thread via REST replies or GraphQL fallback.
    ///
    /// - Parameters:
    ///   - pullRequest: Target pull request.
    ///   - thread: Inline review thread receiving the reply.
    ///   - body: Markdown reply text.
    ///   - account: Account authoring the reply.
    ///   - token: Personal Access Token for `account`.
    /// - Returns: The newly posted ``PRCommentItem``.
    /// - Throws: ``GitHubAPIError`` or an encoding/transport error on failure.
    public func replyToReviewThread(
        for pullRequest: PullRequest,
        thread: PRCommentThread,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> PRCommentItem {
        guard let parts = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName) else {
            throw GitHubAPIError.invalidURL(pullRequest.repositoryFullName)
        }

        if let rootDatabaseID = thread.rootComment?.databaseID {
            var request = try makeRequest(
                baseURL: account.apiBaseURL,
                path: "/repos/\(parts.owner)/\(parts.name)/pulls/\(pullRequest.number)/comments/\(rootDatabaseID)/replies",
                method: "POST",
                token: token
            )
            request.httpBody = try JSONEncoder().encode(CommentBodyPayloadDTO(body: body))
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")

            let (data, _) = try await perform(request: request, host: account.host)
            let dto = try decode(RESTPullReviewCommentDTO.self, from: data)
            return PRCommentItem(
                id: dto.nodeID ?? "review-comment-\(dto.id)",
                databaseID: dto.id,
                authorLogin: dto.user?.login ?? account.login,
                body: dto.body ?? body,
                createdAt: dto.createdAt ?? Date(),
                updatedAt: dto.updatedAt ?? dto.createdAt ?? Date(),
                htmlURL: dto.htmlURL
            )
        }

        // GraphQL fallback when no REST database ID is attached.
        let mutation = """
        mutation($threadId: ID!, $body: String!) {
          addPullRequestReviewThreadReply(input: { pullRequestReviewThreadId: $threadId, body: $body }) {
            comment {
              id
              databaseId
              body
              createdAt
              updatedAt
              url
              author { login }
            }
          }
        }
        """
        let data = try await performGraphQL(
            query: mutation,
            variables: ["threadId": thread.id, "body": body],
            account: account,
            token: token
        )
        let response = try decode(GraphQLReplyResponseDTO.self, from: data)
        if let firstError = response.errors?.first?.message {
            throw GitHubAPIError.httpStatus(code: 422, message: firstError)
        }
        guard let comment = response.data?.addPullRequestReviewThreadReply?.comment else {
            throw GitHubAPIError.decodingFailed("Missing comment in GraphQL reply response.")
        }
        return comment.toDomain()
    }

    /// Toggles resolved state on a GraphQL review thread (`resolveReviewThread` / `unresolveReviewThread`).
    ///
    /// - Parameters:
    ///   - threadID: GraphQL node identifier of the review thread.
    ///   - resolved: `true` to mark resolved; `false` to unresolve.
    ///   - account: Account performing the mutation.
    ///   - token: Personal Access Token for `account`.
    /// - Returns: Confirmed `isResolved` state returned by GitHub.
    /// - Throws: ``GitHubAPIError`` or a transport/decoding error on failure.
    public func setReviewThreadResolved(
        threadID: String,
        resolved: Bool,
        account: GitHubAccount,
        token: String
    ) async throws -> Bool {
        let mutationName = resolved ? "resolveReviewThread" : "unresolveReviewThread"
        let mutation = """
        mutation($threadId: ID!) {
          \(mutationName)(input: { threadId: $threadId }) {
            thread {
              id
              isResolved
            }
          }
        }
        """
        let data = try await performGraphQL(
            query: mutation,
            variables: ["threadId": threadID],
            account: account,
            token: token
        )
        let response = try decode(GraphQLResolveResponseDTO.self, from: data)
        if let firstError = response.errors?.first?.message {
            throw GitHubAPIError.httpStatus(code: 422, message: firstError)
        }
        let thread = resolved
            ? response.data?.resolveReviewThread?.thread
            : response.data?.unresolveReviewThread?.thread
        return thread?.isResolved ?? resolved
    }

    /// Updates a pull request's Markdown description via `PATCH /repos/{owner}/{repo}/pulls/{number}`.
    ///
    /// - Parameters:
    ///   - pullRequest: Target pull request.
    ///   - body: Replacement Markdown description text.
    ///   - account: Account performing the edit.
    ///   - token: Personal Access Token for `account`.
    /// - Returns: Confirmed Markdown body returned by GitHub.
    /// - Throws: ``GitHubAPIError`` or an encoding/transport error on failure.
    public func updatePullRequestBody(
        for pullRequest: PullRequest,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> String {
        guard let parts = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName) else {
            throw GitHubAPIError.invalidURL(pullRequest.repositoryFullName)
        }
        var request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: "/repos/\(parts.owner)/\(parts.name)/pulls/\(pullRequest.number)",
            method: "PATCH",
            token: token
        )
        request.httpBody = try JSONEncoder().encode(CommentBodyPayloadDTO(body: body))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (data, _) = try await perform(request: request, host: account.host)
        let dto = try decode(RESTUpdatedBodyDTO.self, from: data)
        return dto.body ?? body
    }

    /// Updates an existing conversation comment (`PATCH .../issues/comments/{id}`) or inline review
    /// comment (`PATCH .../pulls/comments/{id}`).
    ///
    /// - Parameters:
    ///   - pullRequest: Owning pull request.
    ///   - threadKind: `.conversation` or `.reviewThread`.
    ///   - comment: Existing comment item containing a valid `databaseID`.
    ///   - body: Replacement Markdown text.
    ///   - account: Account performing the edit.
    ///   - token: Personal Access Token for `account`.
    /// - Returns: Updated ``PRCommentItem`` returned by GitHub.
    /// - Throws: ``GitHubAPIError`` if `databaseID` is missing or GitHub rejects the update.
    public func updateComment(
        for pullRequest: PullRequest,
        threadKind: PRCommentThreadKind,
        comment: PRCommentItem,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> PRCommentItem {
        guard let parts = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName) else {
            throw GitHubAPIError.invalidURL(pullRequest.repositoryFullName)
        }
        guard let databaseID = comment.databaseID else {
            throw GitHubAPIError.httpStatus(code: 422, message: "Cannot edit this comment because its numeric GitHub ID is unavailable.")
        }

        let endpointSegment = threadKind == .reviewThread ? "pulls/comments" : "issues/comments"
        var request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: "/repos/\(parts.owner)/\(parts.name)/\(endpointSegment)/\(databaseID)",
            method: "PATCH",
            token: token
        )
        request.httpBody = try JSONEncoder().encode(CommentBodyPayloadDTO(body: body))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (data, _) = try await perform(request: request, host: account.host)
        let dto = try decode(RESTIssueCommentDTO.self, from: data)
        return PRCommentItem(
            id: comment.id,
            databaseID: dto.id,
            authorLogin: dto.user?.login ?? comment.authorLogin,
            body: dto.body ?? body,
            createdAt: dto.createdAt ?? comment.createdAt,
            updatedAt: dto.updatedAt ?? Date(),
            htmlURL: dto.htmlURL ?? comment.htmlURL
        )
    }

    /// Posts a new inline diff review comment via `POST /repos/{owner}/{repo}/pulls/{number}/comments`.
    ///
    /// - Parameters:
    ///   - pullRequest: Target pull request providing `headSHA`.
    ///   - path: Repository-relative path of the commented file.
    ///   - line: 1-based line number in the diff.
    ///   - side: Diff side (`LEFT` for base/deletions, `RIGHT` for head/additions/context).
    ///   - body: Markdown comment text.
    ///   - account: Account authoring the comment.
    ///   - token: Personal Access Token for `account`.
    /// - Returns: A newly created inline ``PRCommentThread``.
    /// - Throws: ``GitHubAPIError`` or an encoding/transport error on failure.
    public func postInlineReviewComment(
        for pullRequest: PullRequest,
        path: String,
        line: Int,
        side: PRDiffSide,
        body: String,
        account: GitHubAccount,
        token: String
    ) async throws -> PRCommentThread {
        guard let parts = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName) else {
            throw GitHubAPIError.invalidURL(pullRequest.repositoryFullName)
        }
        guard !pullRequest.headSHA.isEmpty else {
            throw GitHubAPIError.httpStatus(code: 422, message: "Cannot post an inline diff comment because the head commit SHA is missing.")
        }

        var request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: "/repos/\(parts.owner)/\(parts.name)/pulls/\(pullRequest.number)/comments",
            method: "POST",
            token: token
        )
        let payload = InlineReviewCommentPayloadDTO(
            body: body,
            commitID: pullRequest.headSHA,
            path: path,
            line: line,
            side: side.rawValue
        )
        request.httpBody = try JSONEncoder().encode(payload)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let (data, _) = try await perform(request: request, host: account.host)
        let dto = try decode(RESTPullReviewCommentDTO.self, from: data)
        let item = PRCommentItem(
            id: dto.nodeID ?? "review-comment-\(dto.id)",
            databaseID: dto.id,
            authorLogin: dto.user?.login ?? account.login,
            body: dto.body ?? body,
            createdAt: dto.createdAt ?? Date(),
            updatedAt: dto.updatedAt ?? dto.createdAt ?? Date(),
            htmlURL: dto.htmlURL
        )
        let resolvedSide = dto.side.flatMap { PRDiffSide(rawValue: $0.uppercased()) } ?? side
        return PRCommentThread(
            id: "rest-thread-\(dto.id)",
            kind: .reviewThread,
            path: dto.path ?? path,
            line: dto.line ?? dto.originalLine ?? line,
            diffSide: resolvedSide,
            isResolved: false,
            isOutdated: false,
            supportsResolutionToggle: false,
            comments: [item]
        )
    }

    /// Fetches raw UTF-8 file contents at `ref` via `GET /repos/{owner}/{repo}/contents/{path}?ref={ref}`
    /// using GitHub's `application/vnd.github.raw+json` media type.
    ///
    /// - Parameters:
    ///   - pullRequest: Pull request identifying the target repository.
    ///   - path: Repository-relative file path.
    ///   - ref: Commit SHA or branch name.
    ///   - account: Account owning the repository request.
    ///   - token: Personal Access Token for `account`.
    /// - Returns: Raw UTF-8 text of the file.
    /// - Throws: ``GitHubAPIError`` if the path is invalid, binary, or cannot be fetched.
    public func fetchRawFileContent(
        for pullRequest: PullRequest,
        path: String,
        ref: String,
        account: GitHubAccount,
        token: String
    ) async throws -> String {
        guard let parts = WatchedRepository.parseOwnerAndName(from: pullRequest.repositoryFullName) else {
            throw GitHubAPIError.invalidURL(pullRequest.repositoryFullName)
        }
        let encodedPath = path
            .split(separator: "/")
            .map { segment in
                String(segment).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(segment)
            }
            .joined(separator: "/")
        var request = try makeRequest(
            baseURL: account.apiBaseURL,
            path: "/repos/\(parts.owner)/\(parts.name)/contents/\(encodedPath)",
            queryItems: [URLQueryItem(name: "ref", value: ref)],
            token: token
        )
        request.setValue("application/vnd.github.raw+json", forHTTPHeaderField: "Accept")

        let (data, _) = try await perform(request: request, host: account.host)
        guard let content = String(data: data, encoding: .utf8) else {
            throw GitHubAPIError.decodingFailed("File \(path) is not valid UTF-8 text.")
        }
        return content
    }

    // MARK: - Private GraphQL & REST Helpers

    /// Computes the GraphQL endpoint URL for `github.com` or GitHub Enterprise Server.
    internal static func graphQLEndpointURL(for apiBaseURL: URL) -> URL? {
        var raw = apiBaseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if raw.hasSuffix("/api/v3") {
            raw = String(raw.dropLast("/api/v3".count)) + "/api/graphql"
        } else {
            raw += "/graphql"
        }
        return URL(string: raw)
    }

    /// Executes an authenticated GraphQL POST request against `account`'s GraphQL endpoint.
    private func performGraphQL(
        query: String,
        variables: [String: Any],
        account: GitHubAccount,
        token: String
    ) async throws -> Data {
        guard let url = Self.graphQLEndpointURL(for: account.apiBaseURL) else {
            throw GitHubAPIError.invalidURL(account.apiBaseURL.absoluteString)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 25
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("wPRangler/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")

        let payload: [String: Any] = ["query": query, "variables": variables]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let (data, _) = try await perform(request: request, host: account.host)
        return data
    }

    /// Fetches review threads (with `isResolved`) and conversation comments in one GraphQL round-trip.
    private func fetchCommentThreadsViaGraphQL(
        owner: String,
        repo: String,
        number: Int,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRCommentThread] {
        let query = """
        query($owner: String!, $repo: String!, $number: Int!) {
          repository(owner: $owner, name: $repo) {
            pullRequest(number: $number) {
              comments(first: 50) {
                nodes {
                  id
                  databaseId
                  body
                  createdAt
                  updatedAt
                  url
                  author { login }
                }
              }
              reviewThreads(first: 50) {
                nodes {
                  id
                  isResolved
                  isOutdated
                  path
                  line
                  originalLine
                  diffSide
                  comments(first: 30) {
                    nodes {
                      id
                      databaseId
                      body
                      createdAt
                      updatedAt
                      url
                      author { login }
                    }
                  }
                }
              }
            }
          }
        }
        """
        let data = try await performGraphQL(
            query: query,
            variables: ["owner": owner, "repo": repo, "number": number],
            account: account,
            token: token
        )
        let response = try decode(GraphQLPRCommentsResponseDTO.self, from: data)
        if let firstError = response.errors?.first?.message {
            throw GitHubAPIError.httpStatus(code: 422, message: firstError)
        }
        guard let pr = response.data?.repository?.pullRequest else {
            throw GitHubAPIError.decodingFailed("Missing pullRequest node in GraphQL response.")
        }

        var threads: [PRCommentThread] = []

        for threadNode in pr.reviewThreads.nodes {
            let items = threadNode.comments.nodes.map { $0.toDomain() }
            guard !items.isEmpty else { continue }
            threads.append(
                PRCommentThread(
                    id: threadNode.id,
                    kind: .reviewThread,
                    path: threadNode.path,
                    line: threadNode.line ?? threadNode.originalLine,
                    diffSide: threadNode.diffSide.flatMap { PRDiffSide(rawValue: $0.uppercased()) },
                    isResolved: threadNode.isResolved,
                    isOutdated: threadNode.isOutdated,
                    supportsResolutionToggle: true,
                    comments: items
                )
            )
        }

        for commentNode in pr.comments.nodes {
            let item = commentNode.toDomain()
            threads.append(
                PRCommentThread(
                    id: "conversation-\(item.id)",
                    kind: .conversation,
                    isResolved: false,
                    isOutdated: false,
                    supportsResolutionToggle: false,
                    comments: [item]
                )
            )
        }

        return PRCommentThread.filtered(threads, hideResolved: false)
    }

    /// Fallback loader grouping REST pull-review comments by `in_reply_to_id` alongside REST issue comments.
    private func fetchCommentThreadsViaREST(
        owner: String,
        repo: String,
        number: Int,
        account: GitHubAccount,
        token: String
    ) async throws -> [PRCommentThread] {
        let issueReq = try makeRequest(
            baseURL: account.apiBaseURL,
            path: "/repos/\(owner)/\(repo)/issues/\(number)/comments",
            queryItems: [URLQueryItem(name: "per_page", value: "50")],
            token: token
        )
        let reviewReq = try makeRequest(
            baseURL: account.apiBaseURL,
            path: "/repos/\(owner)/\(repo)/pulls/\(number)/comments",
            queryItems: [URLQueryItem(name: "per_page", value: "100")],
            token: token
        )

        let (issueData, _) = try await perform(request: issueReq, host: account.host)
        let issueDTOs = try decode([RESTIssueCommentDTO].self, from: issueData)

        let reviewDTOs: [RESTPullReviewCommentDTO]
        if let (reviewData, _) = try? await perform(request: reviewReq, host: account.host) {
            reviewDTOs = (try? decode([RESTPullReviewCommentDTO].self, from: reviewData)) ?? []
        } else {
            reviewDTOs = []
        }

        var threads: [PRCommentThread] = []

        // Group inline REST pull review comments into root + reply threads.
        var repliesByRoot: [Int: [RESTPullReviewCommentDTO]] = [:]
        var roots: [RESTPullReviewCommentDTO] = []
        for dto in reviewDTOs {
            if let parentID = dto.inReplyToID {
                repliesByRoot[parentID, default: []].append(dto)
            } else {
                roots.append(dto)
            }
        }

        for root in roots {
            let orderedDTOs = [root] + (repliesByRoot[root.id] ?? []).sorted {
                ($0.createdAt ?? .distantPast) < ($1.createdAt ?? .distantPast)
            }
            let items = orderedDTOs.map { dto in
                PRCommentItem(
                    id: dto.nodeID ?? "review-comment-\(dto.id)",
                    databaseID: dto.id,
                    authorLogin: dto.user?.login ?? "unknown",
                    body: dto.body ?? "",
                    createdAt: dto.createdAt ?? Date(),
                    updatedAt: dto.updatedAt ?? dto.createdAt ?? Date(),
                    htmlURL: dto.htmlURL
                )
            }
            threads.append(
                PRCommentThread(
                    id: "rest-thread-\(root.id)",
                    kind: .reviewThread,
                    path: root.path,
                    line: root.line ?? root.originalLine,
                    diffSide: root.side.flatMap { PRDiffSide(rawValue: $0.uppercased()) },
                    isResolved: false,
                    isOutdated: root.position == nil && root.line == nil,
                    supportsResolutionToggle: false,
                    comments: items
                )
            )
        }

        for dto in issueDTOs {
            let item = PRCommentItem(
                id: dto.nodeID ?? "issue-comment-\(dto.id)",
                databaseID: dto.id,
                authorLogin: dto.user?.login ?? "unknown",
                body: dto.body ?? "",
                createdAt: dto.createdAt ?? Date(),
                updatedAt: dto.updatedAt ?? dto.createdAt ?? Date(),
                htmlURL: dto.htmlURL
            )
            threads.append(
                PRCommentThread(
                    id: "conversation-\(item.id)",
                    kind: .conversation,
                    comments: [item]
                )
            )
        }

        return PRCommentThread.filtered(threads, hideResolved: false)
    }
}

// MARK: - Private Comment Wire DTOs

private struct CommentBodyPayloadDTO: Encodable {
    let body: String
}

private struct InlineReviewCommentPayloadDTO: Encodable {
    let body: String
    let commitID: String
    let path: String
    let line: Int
    let side: String

    enum CodingKeys: String, CodingKey {
        case body, path, line, side
        case commitID = "commit_id"
    }
}

private struct RESTUpdatedBodyDTO: Decodable {
    let body: String?
}

private struct RESTIssueCommentDTO: Decodable {
    let id: Int
    let nodeID: String?
    let body: String?
    let user: GitHubUserDTO?
    let createdAt: Date?
    let updatedAt: Date?
    let htmlURL: URL?

    enum CodingKeys: String, CodingKey {
        case id, body, user
        case nodeID = "node_id"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlURL = "html_url"
    }
}

private struct RESTPullReviewCommentDTO: Decodable {
    let id: Int
    let nodeID: String?
    let inReplyToID: Int?
    let path: String?
    let line: Int?
    let originalLine: Int?
    let side: String?
    let position: Int?
    let body: String?
    let user: GitHubUserDTO?
    let createdAt: Date?
    let updatedAt: Date?
    let htmlURL: URL?

    enum CodingKeys: String, CodingKey {
        case id, path, line, side, position, body, user
        case nodeID = "node_id"
        case inReplyToID = "in_reply_to_id"
        case originalLine = "original_line"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case htmlURL = "html_url"
    }
}

private struct GraphQLErrorItemDTO: Decodable {
    let message: String
}

private struct GraphQLCommentNodeDTO: Decodable {
    struct AuthorDTO: Decodable { let login: String }
    let id: String
    let databaseId: Int?
    let body: String
    let createdAt: Date
    let updatedAt: Date?
    let url: URL?
    let author: AuthorDTO?

    func toDomain() -> PRCommentItem {
        PRCommentItem(
            id: id,
            databaseID: databaseId,
            authorLogin: author?.login ?? "ghost",
            body: body,
            createdAt: createdAt,
            updatedAt: updatedAt ?? createdAt,
            htmlURL: url
        )
    }
}

private struct GraphQLPRCommentsResponseDTO: Decodable {
    struct DataDTO: Decodable {
        struct RepoDTO: Decodable {
            struct PRDTO: Decodable {
                struct CommentConnectionDTO: Decodable {
                    let nodes: [GraphQLCommentNodeDTO]
                }
                struct ThreadConnectionDTO: Decodable {
                    struct ThreadNodeDTO: Decodable {
                        let id: String
                        let isResolved: Bool
                        let isOutdated: Bool
                        let path: String?
                        let line: Int?
                        let originalLine: Int?
                        let diffSide: String?
                        let comments: CommentConnectionDTO
                    }
                    let nodes: [ThreadNodeDTO]
                }
                let comments: CommentConnectionDTO
                let reviewThreads: ThreadConnectionDTO
            }
            let pullRequest: PRDTO?
        }
        let repository: RepoDTO?
    }
    let data: DataDTO?
    let errors: [GraphQLErrorItemDTO]?
}

private struct GraphQLReplyResponseDTO: Decodable {
    struct DataDTO: Decodable {
        struct PayloadDTO: Decodable {
            let comment: GraphQLCommentNodeDTO?
        }
        let addPullRequestReviewThreadReply: PayloadDTO?
    }
    let data: DataDTO?
    let errors: [GraphQLErrorItemDTO]?
}

private struct GraphQLResolveResponseDTO: Decodable {
    struct DataDTO: Decodable {
        struct PayloadDTO: Decodable {
            struct ThreadDTO: Decodable {
                let id: String
                let isResolved: Bool
            }
            let thread: ThreadDTO?
        }
        let resolveReviewThread: PayloadDTO?
        let unresolveReviewThread: PayloadDTO?
    }
    let data: DataDTO?
    let errors: [GraphQLErrorItemDTO]?
}
