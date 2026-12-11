// SPDX-License-Identifier: MIT

import Foundation
import OSLog

/// Extensions on ``PRStore`` for loading pull request comment threads, posting new conversation comments,
/// replying to inline review threads, and resolving/unresolving review threads in-app.
extension PRStore {
    /// Returns loaded comment threads for `pullRequestID`, or an empty array if not yet loaded.
    ///
    /// - Parameter pullRequestID: Stable pull request identifier (`"<repoID>#<number>"`).
    /// - Returns: Cached ``PRCommentThread`` entries for that PR.
    public func commentThreads(for pullRequestID: String) -> [PRCommentThread] {
        commentThreadsByPRID[pullRequestID] ?? []
    }

    /// Returns the number of unresolved inline review threads loaded for `pullRequestID`.
    ///
    /// - Parameter pullRequestID: Stable pull request identifier.
    /// - Returns: Count of `.reviewThread` items where `isResolved == false`.
    public func unresolvedReviewThreadCount(for pullRequestID: String) -> Int {
        commentThreads(for: pullRequestID).filter { $0.kind == .reviewThread && !$0.isResolved }.count
    }

    /// Returns the number of resolved inline review threads loaded for `pullRequestID`.
    ///
    /// - Parameter pullRequestID: Stable pull request identifier.
    /// - Returns: Count of `.reviewThread` items where `isResolved == true`.
    public func resolvedReviewThreadCount(for pullRequestID: String) -> Int {
        commentThreads(for: pullRequestID).filter { $0.kind == .reviewThread && $0.isResolved }.count
    }

    /// Loads comment threads for `pullRequest` if not yet cached, or forces a fresh fetch when `force == true`.
    ///
    /// - Parameters:
    ///   - pullRequest: Pull request whose review threads and conversation comments should be fetched.
    ///   - force: When `true`, refetches from GitHub even if threads are already cached in memory.
    public func loadCommentThreads(for pullRequest: PullRequest, force: Bool = false) async {
        guard !isDemoMode else { return }
        if !force, commentThreadsByPRID[pullRequest.id] != nil {
            return
        }
        guard !loadingCommentPRIDs.contains(pullRequest.id) else { return }
        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }),
              let token = try? accountCoordinator.token(for: account), !token.isEmpty else {
            return
        }

        loadingCommentPRIDs.insert(pullRequest.id)
        defer { loadingCommentPRIDs.remove(pullRequest.id) }

        do {
            let threads = try await apiClient.fetchCommentThreads(
                for: pullRequest,
                account: account,
                token: token
            )
            commentThreadsByPRID[pullRequest.id] = threads
        } catch {
            logger.error("Failed loading comment threads: \(error.localizedDescription, privacy: .public)")
            lastErrorMessage = "Could not load comments for #\(pullRequest.number): \(error.localizedDescription)"
        }
    }

    /// Posts a new top-level PR conversation comment and appends it immediately to the Comments view.
    ///
    /// - Parameters:
    ///   - pullRequest: Target pull request.
    ///   - body: Markdown comment text to publish.
    /// - Throws: ``GitHubAPIError`` if credentials are missing or GitHub rejects the comment.
    public func postComment(for pullRequest: PullRequest, body: String) async throws {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }) else {
            throw GitHubAPIError.missingToken(accountLabel: "Unknown Account")
        }

        let newThread: PRCommentThread
        if isDemoMode {
            let item = PRCommentItem(
                id: "demo-comment-\(UUID().uuidString)",
                authorLogin: account.login.isEmpty ? account.label : account.login,
                body: trimmed,
                createdAt: Date()
            )
            newThread = PRCommentThread(
                id: "conversation-\(item.id)",
                kind: .conversation,
                comments: [item]
            )
        } else {
            guard let token = try accountCoordinator.token(for: account), !token.isEmpty else {
                throw GitHubAPIError.missingToken(accountLabel: account.label)
            }
            newThread = try await apiClient.postIssueComment(
                for: pullRequest,
                body: trimmed,
                account: account,
                token: token
            )
        }

        var existing = commentThreadsByPRID[pullRequest.id] ?? []
        existing.append(newThread)
        commentThreadsByPRID[pullRequest.id] = PRCommentThread.filtered(existing, hideResolved: false)
        statusMessage = "Comment posted on #\(pullRequest.number)"
    }

    /// Posts a reply to an existing inline review thread and appends it immediately in memory.
    ///
    /// - Parameters:
    ///   - pullRequest: Target pull request.
    ///   - thread: Review thread receiving the reply.
    ///   - body: Markdown reply text.
    /// - Throws: ``GitHubAPIError`` if credentials are missing or GitHub rejects the reply.
    public func replyToCommentThread(
        for pullRequest: PullRequest,
        thread: PRCommentThread,
        body: String
    ) async throws {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }) else {
            throw GitHubAPIError.missingToken(accountLabel: "Unknown Account")
        }

        let reply: PRCommentItem
        if isDemoMode {
            reply = PRCommentItem(
                id: "demo-reply-\(UUID().uuidString)",
                authorLogin: account.login.isEmpty ? account.label : account.login,
                body: trimmed,
                createdAt: Date()
            )
        } else {
            guard let token = try accountCoordinator.token(for: account), !token.isEmpty else {
                throw GitHubAPIError.missingToken(accountLabel: account.label)
            }
            reply = try await apiClient.replyToReviewThread(
                for: pullRequest,
                thread: thread,
                body: trimmed,
                account: account,
                token: token
            )
        }

        var existing = commentThreadsByPRID[pullRequest.id] ?? []
        if let idx = existing.firstIndex(where: { $0.id == thread.id }) {
            existing[idx] = existing[idx].appendingReply(reply)
            commentThreadsByPRID[pullRequest.id] = existing
        }
        statusMessage = "Reply posted on #\(pullRequest.number)"
    }

    /// Marks an inline review thread resolved or unresolved via GitHub GraphQL (or immediately in Demo Mode).
    ///
    /// - Parameters:
    ///   - pullRequest: Target pull request.
    ///   - thread: Inline review thread to update.
    ///   - resolved: `true` to mark resolved; `false` to reopen.
    /// - Throws: ``GitHubAPIError`` if credentials are missing or the GraphQL mutation fails.
    public func setCommentThreadResolved(
        for pullRequest: PullRequest,
        thread: PRCommentThread,
        resolved: Bool
    ) async throws {
        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }) else {
            throw GitHubAPIError.missingToken(accountLabel: "Unknown Account")
        }

        let confirmedState: Bool
        if isDemoMode {
            confirmedState = resolved
        } else {
            guard let token = try accountCoordinator.token(for: account), !token.isEmpty else {
                throw GitHubAPIError.missingToken(accountLabel: account.label)
            }
            confirmedState = try await apiClient.setReviewThreadResolved(
                threadID: thread.id,
                resolved: resolved,
                account: account,
                token: token
            )
        }

        var existing = commentThreadsByPRID[pullRequest.id] ?? []
        if let idx = existing.firstIndex(where: { $0.id == thread.id }) {
            existing[idx] = existing[idx].withResolved(confirmedState)
            commentThreadsByPRID[pullRequest.id] = PRCommentThread.filtered(existing, hideResolved: false)
        }
        statusMessage = confirmedState ? "Thread marked resolved" : "Thread reopened"
    }

    /// Updates a pull request's Markdown description body on GitHub (or in memory during Demo Mode).
    ///
    /// - Parameters:
    ///   - pullRequest: Target pull request.
    ///   - body: Replacement Markdown description text.
    /// - Throws: ``GitHubAPIError`` if credentials are missing or GitHub rejects the update.
    public func updatePullRequestDescription(
        for pullRequest: PullRequest,
        body: String
    ) async throws {
        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }) else {
            throw GitHubAPIError.missingToken(accountLabel: "Unknown Account")
        }

        let confirmedBody: String
        if isDemoMode {
            confirmedBody = body
        } else {
            guard let token = try accountCoordinator.token(for: account), !token.isEmpty else {
                throw GitHubAPIError.missingToken(accountLabel: account.label)
            }
            confirmedBody = try await apiClient.updatePullRequestBody(
                for: pullRequest,
                body: body,
                account: account,
                token: token
            )
        }

        if let idx = pullRequests.firstIndex(where: { $0.id == pullRequest.id }) {
            pullRequests[idx] = pullRequests[idx].withBody(confirmedBody)
        }
        statusMessage = "Description updated on \(pullRequest.displayNumber)"
        persistState()
    }

    /// Updates an existing PR conversation comment or inline review comment on GitHub (or in Demo Mode).
    ///
    /// - Parameters:
    ///   - pullRequest: Owning pull request.
    ///   - thread: Thread containing `comment`.
    ///   - comment: Comment being edited.
    ///   - body: Replacement Markdown body text.
    /// - Throws: ``GitHubAPIError`` if credentials are missing or GitHub rejects the edit.
    public func updateComment(
        for pullRequest: PullRequest,
        thread: PRCommentThread,
        comment: PRCommentItem,
        body: String
    ) async throws {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }) else {
            throw GitHubAPIError.missingToken(accountLabel: "Unknown Account")
        }

        let updatedComment: PRCommentItem
        if isDemoMode {
            updatedComment = comment.withBody(trimmed)
        } else {
            guard let token = try accountCoordinator.token(for: account), !token.isEmpty else {
                throw GitHubAPIError.missingToken(accountLabel: account.label)
            }
            updatedComment = try await apiClient.updateComment(
                for: pullRequest,
                threadKind: thread.kind,
                comment: comment,
                body: trimmed,
                account: account,
                token: token
            )
        }

        var existing = commentThreadsByPRID[pullRequest.id] ?? []
        if let idx = existing.firstIndex(where: { $0.id == thread.id }) {
            existing[idx] = existing[idx].replacingComment(updatedComment)
            commentThreadsByPRID[pullRequest.id] = existing
        }
        statusMessage = "Comment updated on \(pullRequest.displayNumber)"
    }

    /// Returns all inline code review threads matching repository-relative `path` on `pullRequestID`.
    ///
    /// - Parameters:
    ///   - pullRequestID: Stable pull request identifier.
    ///   - path: Repository-relative file path.
    /// - Returns: Matching `.reviewThread` entries ordered by line number, then newest activity.
    public func reviewThreads(for pullRequestID: String, path: String) -> [PRCommentThread] {
        commentThreads(for: pullRequestID)
            .filter { $0.kind == .reviewThread && $0.path == path }
            .sorted { lhs, rhs in
                if (lhs.line ?? Int.max) != (rhs.line ?? Int.max) {
                    return (lhs.line ?? Int.max) < (rhs.line ?? Int.max)
                }
                return lhs.latestActivityAt < rhs.latestActivityAt
            }
    }

    /// Posts a new inline diff review comment anchored to `path`, `line`, and `side`.
    ///
    /// - Parameters:
    ///   - pullRequest: Target pull request.
    ///   - path: Repository-relative file path.
    ///   - line: 1-based line number in the diff.
    ///   - side: Diff side (`LEFT` for base/deletions, `RIGHT` for head/additions/context).
    ///   - body: Markdown comment text.
    /// - Throws: ``GitHubAPIError`` if credentials are missing or GitHub rejects the comment.
    public func postInlineReviewComment(
        for pullRequest: PullRequest,
        path: String,
        line: Int,
        side: PRDiffSide,
        body: String
    ) async throws {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }) else {
            throw GitHubAPIError.missingToken(accountLabel: "Unknown Account")
        }

        let newThread: PRCommentThread
        if isDemoMode {
            let item = PRCommentItem(
                id: "demo-inline-\(UUID().uuidString)",
                authorLogin: account.login.isEmpty ? account.label : account.login,
                body: trimmed,
                createdAt: Date()
            )
            newThread = PRCommentThread(
                id: "demo-thread-\(item.id)",
                kind: .reviewThread,
                path: path,
                line: line,
                diffSide: side,
                isResolved: false,
                isOutdated: false,
                supportsResolutionToggle: true,
                comments: [item]
            )
        } else {
            guard let token = try accountCoordinator.token(for: account), !token.isEmpty else {
                throw GitHubAPIError.missingToken(accountLabel: account.label)
            }
            newThread = try await apiClient.postInlineReviewComment(
                for: pullRequest,
                path: path,
                line: line,
                side: side,
                body: trimmed,
                account: account,
                token: token
            )
        }

        var existing = commentThreadsByPRID[pullRequest.id] ?? []
        existing.append(newThread)
        commentThreadsByPRID[pullRequest.id] = PRCommentThread.filtered(existing, hideResolved: false)
        statusMessage = "Inline comment added on \(path):\(line)"

        // Refresh GraphQL threads in the background on live accounts so GraphQL thread IDs attach for Resolve/Unresolve.
        if !isDemoMode {
            await loadCommentThreads(for: pullRequest, force: true)
        }
    }

    /// Cache key for full raw file content lookups.
    nonisolated public static func fileContentCacheKey(pullRequestID: String, ref: String, path: String) -> String {
        "\(pullRequestID)|\(ref)|\(path)"
    }

    /// Returns cached raw UTF-8 file contents for `path` at `ref`, if already loaded.
    ///
    /// - Parameters:
    ///   - pullRequest: Owning pull request.
    ///   - path: Repository-relative file path.
    ///   - ref: Commit SHA (defaults to `pullRequest.headSHA`).
    /// - Returns: Cached raw file text, or `nil`.
    public func fileContent(for pullRequest: PullRequest, path: String, ref: String? = nil) -> String? {
        let resolvedRef = ref ?? pullRequest.headSHA
        guard !resolvedRef.isEmpty else { return nil }
        let key = Self.fileContentCacheKey(pullRequestID: pullRequest.id, ref: resolvedRef, path: path)
        return fileContentsByKey[key]
    }

    /// Lazily fetches and caches raw file contents at `ref` so expanded diff context (`5`/`10`/`25`/`All`)
    /// can render authentic unchanged surrounding lines.
    ///
    /// - Parameters:
    ///   - pullRequest: Owning pull request.
    ///   - path: Repository-relative file path.
    ///   - ref: Commit SHA (defaults to `pullRequest.headSHA`).
    public func loadFileContentIfNeeded(for pullRequest: PullRequest, path: String, ref: String? = nil) async {
        let resolvedRef = ref ?? pullRequest.headSHA
        guard !resolvedRef.isEmpty else { return }
        let key = Self.fileContentCacheKey(pullRequestID: pullRequest.id, ref: resolvedRef, path: path)
        guard fileContentsByKey[key] == nil, !loadingFileContentKeys.contains(key) else { return }
        guard !isDemoMode else { return }
        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }),
              let token = try? accountCoordinator.token(for: account), !token.isEmpty else {
            return
        }

        loadingFileContentKeys.insert(key)
        defer { loadingFileContentKeys.remove(key) }

        do {
            let content = try await apiClient.fetchRawFileContent(
                for: pullRequest,
                path: path,
                ref: resolvedRef,
                account: account,
                token: token
            )
            fileContentsByKey[key] = content
        } catch {
            logger.debug("Could not load full context for \(path, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
