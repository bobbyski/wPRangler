// SPDX-License-Identifier: MIT

import Foundation

/// Side of a unified or split diff targeted by an inline pull request review comment.
public enum PRDiffSide: String, Codable, Sendable, Equatable, Hashable {
    /// Original (base/deleted) side of the diff.
    case left = "LEFT"
    /// Updated (head/added/context) side of the diff.
    case right = "RIGHT"
}

/// Distinguishes inline diff review threads (which support resolved/unresolved state on GitHub)
/// from general pull request conversation comments.
public enum PRCommentThreadKind: String, Codable, Sendable, Equatable, Hashable {
    /// Inline code review thread attached to a file path and line number.
    case reviewThread
    /// Top-level pull request conversation comment (issue comment or review summary).
    case conversation
}

/// A single comment entry inside a ``PRCommentThread``.
public struct PRCommentItem: Identifiable, Codable, Sendable, Equatable, Hashable {
    /// Stable comment identifier (GraphQL node ID or REST numeric string).
    public let id: String
    /// Optional numeric REST database identifier used for reply endpoints.
    public let databaseID: Int?
    /// GitHub login of the comment author.
    public let authorLogin: String
    /// Raw Markdown comment body.
    public let body: String
    /// Timestamp when the comment was created.
    public let createdAt: Date
    /// Timestamp when the comment was last edited.
    public let updatedAt: Date
    /// Optional canonical GitHub web URL jumping directly to this comment.
    public let htmlURL: URL?

    /// Creates a pull request comment item.
    ///
    /// - Parameters:
    ///   - id: Stable identifier for the comment.
    ///   - databaseID: Optional REST numeric identifier.
    ///   - authorLogin: GitHub username of the author.
    ///   - body: Comment body text.
    ///   - createdAt: Creation timestamp.
    ///   - updatedAt: Last update timestamp; defaults to `createdAt`.
    ///   - htmlURL: Optional direct web URL to the comment.
    public init(
        id: String,
        databaseID: Int? = nil,
        authorLogin: String,
        body: String,
        createdAt: Date,
        updatedAt: Date? = nil,
        htmlURL: URL? = nil
    ) {
        self.id = id
        self.databaseID = databaseID
        self.authorLogin = authorLogin
        self.body = body
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
        self.htmlURL = htmlURL
    }

    /// Returns a copy of this comment with an updated Markdown body and edit timestamp.
    ///
    /// - Parameters:
    ///   - updatedBody: Replacement Markdown body text.
    ///   - updatedAt: Timestamp of the edit; defaults to the current date.
    /// - Returns: Updated ``PRCommentItem``.
    public func withBody(_ updatedBody: String, updatedAt: Date = Date()) -> PRCommentItem {
        PRCommentItem(
            id: id,
            databaseID: databaseID,
            authorLogin: authorLogin,
            body: updatedBody,
            createdAt: createdAt,
            updatedAt: updatedAt,
            htmlURL: htmlURL
        )
    }
}

/// A pull request comment thread — either an inline resolvable code review thread or a conversation comment.
public struct PRCommentThread: Identifiable, Codable, Sendable, Equatable, Hashable {
    /// Stable thread identifier (GraphQL thread node ID when fetched via GraphQL).
    public let id: String
    /// Whether this thread is an inline review thread or a top-level conversation comment.
    public let kind: PRCommentThreadKind
    /// Repository-relative file path for inline review threads, or `nil` for conversation comments.
    public let path: String?
    /// Target line number in the diff for inline review threads, or `nil` when not line-scoped.
    public let line: Int?
    /// Diff side (`LEFT` for base/deletions, `RIGHT` for head/additions) targeted by this review thread.
    public let diffSide: PRDiffSide?
    /// Whether this review thread has been marked resolved on GitHub.
    public let isResolved: Bool
    /// Whether GitHub considers this review thread outdated due to subsequent commits.
    public let isOutdated: Bool
    /// Whether this thread carries a GraphQL node ID supporting in-app resolve/unresolve mutations.
    public let supportsResolutionToggle: Bool
    /// Ordered list of comments in this thread (root comment first, followed by replies).
    public let comments: [PRCommentItem]

    /// Creates a pull request comment thread.
    ///
    /// - Parameters:
    ///   - id: Stable identifier for the thread.
    ///   - kind: Inline review thread or top-level conversation comment.
    ///   - path: Optional file path for inline review threads.
    ///   - line: Optional line number in the file.
    ///   - isResolved: Whether the thread is resolved on GitHub; defaults to `false`.
    ///   - isOutdated: Whether the thread is outdated; defaults to `false`.
    ///   - supportsResolutionToggle: Whether resolve/unresolve mutations are supported; defaults to `false`.
    ///   - comments: Ordered comments belonging to this thread.
    public init(
        id: String,
        kind: PRCommentThreadKind,
        path: String? = nil,
        line: Int? = nil,
        diffSide: PRDiffSide? = nil,
        isResolved: Bool = false,
        isOutdated: Bool = false,
        supportsResolutionToggle: Bool = false,
        comments: [PRCommentItem]
    ) {
        self.id = id
        self.kind = kind
        self.path = path
        self.line = line
        self.diffSide = diffSide
        self.isResolved = isResolved
        self.isOutdated = isOutdated
        self.supportsResolutionToggle = supportsResolutionToggle
        self.comments = comments
    }

    /// The first (root) comment starting this thread, if any.
    public var rootComment: PRCommentItem? {
        comments.first
    }

    /// Number of reply comments following the root comment.
    public var replyCount: Int {
        max(0, comments.count - 1)
    }

    /// Most recent activity timestamp across all comments in this thread.
    public var latestActivityAt: Date {
        comments.map(\.updatedAt).max() ?? .distantPast
    }

    /// Formatted file location string (e.g. `"Sources/App.swift:42"`) for inline review threads.
    public var locationLabel: String? {
        guard let path, !path.isEmpty else { return nil }
        if let line {
            return "\(path):\(line)"
        }
        return path
    }

    /// Returns a copy of this thread with an updated `isResolved` status.
    ///
    /// - Parameter resolved: New resolution state.
    /// - Returns: Updated ``PRCommentThread``.
    public func withResolved(_ resolved: Bool) -> PRCommentThread {
        PRCommentThread(
            id: id,
            kind: kind,
            path: path,
            line: line,
            diffSide: diffSide,
            isResolved: resolved,
            isOutdated: isOutdated,
            supportsResolutionToggle: supportsResolutionToggle,
            comments: comments
        )
    }

    /// Returns a copy of this thread with `reply` appended to its comments list.
    ///
    /// - Parameter reply: Newly posted reply comment.
    /// - Returns: Updated ``PRCommentThread``.
    public func appendingReply(_ reply: PRCommentItem) -> PRCommentThread {
        PRCommentThread(
            id: id,
            kind: kind,
            path: path,
            line: line,
            diffSide: diffSide,
            isResolved: isResolved,
            isOutdated: isOutdated,
            supportsResolutionToggle: supportsResolutionToggle,
            comments: comments + [reply]
        )
    }

    /// Returns a copy of this thread replacing the comment matching `updated.id`.
    ///
    /// - Parameter updated: Replacement comment item.
    /// - Returns: Updated ``PRCommentThread``.
    public func replacingComment(_ updated: PRCommentItem) -> PRCommentThread {
        PRCommentThread(
            id: id,
            kind: kind,
            path: path,
            line: line,
            diffSide: diffSide,
            isResolved: isResolved,
            isOutdated: isOutdated,
            supportsResolutionToggle: supportsResolutionToggle,
            comments: comments.map { $0.id == updated.id ? updated : $0 }
        )
    }

    /// Filters comment threads according to the user's **Hide Resolved** preference.
    ///
    /// When `hideResolved` is `true`, resolved review threads are excluded while unresolved
    /// review threads and general conversation comments remain visible.
    ///
    /// - Parameters:
    ///   - threads: Full list of threads loaded for a pull request.
    ///   - hideResolved: When `true`, omits threads where `isResolved == true`.
    /// - Returns: Filtered threads ordered with unresolved review threads first, then newest activity.
    public static func filtered(
        _ threads: [PRCommentThread],
        hideResolved: Bool
    ) -> [PRCommentThread] {
        let matching = hideResolved ? threads.filter { !$0.isResolved } : threads
        return matching.sorted { lhs, rhs in
            if lhs.isResolved != rhs.isResolved {
                return !lhs.isResolved && rhs.isResolved
            }
            if lhs.kind != rhs.kind {
                return lhs.kind == .reviewThread
            }
            return lhs.latestActivityAt > rhs.latestActivityAt
        }
    }
}
