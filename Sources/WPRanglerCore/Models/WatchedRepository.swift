// SPDX-License-Identifier: MIT

import Foundation

/// A GitHub repository added by the user to watch for pull requests.
public struct WatchedRepository: Identifiable, Codable, Sendable, Equatable, Hashable {
    /// Stable local identifier for this watched repository entry.
    public let id: UUID
    /// Owning `GitHubAccount.id` whose token is used to poll this repository.
    public var accountID: UUID
    /// Repository owner or organization (e.g., `"core"` or `"bobby"`).
    public var owner: String
    /// Repository name (e.g., `"auth-svc"` or `"wPRangler"`).
    public var name: String
    /// Last HTTP `ETag` returned by `GET /repos/{owner}/{repo}/pulls` for 0-cost 304 polling.
    public var lastETag: String?
    /// Timestamp of the last successful sync.
    public var lastSyncedAt: Date?

    /// Full `owner/name` slug displayed across sidebars, tables, and cards.
    public var fullName: String {
        "\(owner)/\(name)"
    }

    /// Creates a watched repository reference.
    ///
    /// - Parameters:
    ///   - id: Stable local identifier (defaults to a newly generated `UUID`).
    ///   - accountID: Owning `GitHubAccount.id` whose token polls this repository.
    ///   - owner: Repository owner or organization login.
    ///   - name: Repository name.
    ///   - lastETag: Last HTTP `ETag` received for conditional 304 polling.
    ///   - lastSyncedAt: Timestamp of the most recent successful sync.
    public init(
        id: UUID = UUID(),
        accountID: UUID,
        owner: String,
        name: String,
        lastETag: String? = nil,
        lastSyncedAt: Date? = nil
    ) {
        self.id = id
        self.accountID = accountID
        self.owner = owner.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.lastETag = lastETag
        self.lastSyncedAt = lastSyncedAt
    }

    /// Parses `"owner/repo"` or a GitHub web URL into `(owner, name)`.
    ///
    /// Trailing `.git` suffixes and leading/trailing slashes are stripped automatically.
    ///
    /// - Parameter input: Raw repository slug or GitHub repository URL.
    /// - Returns: A tuple of `(owner, name)`, or `nil` if the input does not contain both segments.
    public static func parseOwnerAndName(from input: String) -> (owner: String, name: String)? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let cleaned: String
        if let url = URL(string: trimmed), let host = url.host, !host.isEmpty {
            cleaned = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        } else {
            cleaned = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }

        let parts = cleaned.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        let owner = parts[0]
        var repo = parts[1]
        if repo.hasSuffix(".git") {
            repo = String(repo.dropLast(4))
        }
        guard !owner.isEmpty, !repo.isEmpty else { return nil }
        return (owner, repo)
    }
}

/// A GitHub organization team that an authenticated account belongs to.
///
/// Used by `TeamMembershipResolver` and `PRFilterEngine` to match pull requests
/// requesting review from a group/team that includes the current user.
public struct TeamMembership: Identifiable, Codable, Sendable, Equatable, Hashable {
    /// Stable identifier scoped by account, organization, and team slug.
    public var id: String {
        "\(accountID.uuidString)::\(normalizedKey)"
    }
    /// Owning `GitHubAccount.id`.
    public let accountID: UUID
    /// Organization login (e.g., `"core"`).
    public let organization: String
    /// Team URL slug (e.g., `"core-security"`).
    public let slug: String
    /// Display name (e.g., `"Core Security"`).
    public let name: String

    /// Normalized `org/slug` key used for fast case-insensitive matching.
    public var normalizedKey: String {
        "\(organization.lowercased())/\(slug.lowercased())"
    }

    /// Display handle shown in team filter chips (e.g., `"@core-security"`).
    public var displayHandle: String {
        "@\(slug)"
    }

    /// Creates a team membership entry.
    ///
    /// - Parameters:
    ///   - accountID: Owning `GitHubAccount.id`.
    ///   - organization: Organization login.
    ///   - slug: Team URL slug.
    ///   - name: Human-readable team display name.
    public init(accountID: UUID, organization: String, slug: String, name: String) {
        self.accountID = accountID
        self.organization = organization
        self.slug = slug
        self.name = name
    }
}

/// Lightweight repository summary returned by `GET /user/repos` for the Add Repository picker.
public struct RemoteRepositorySummary: Identifiable, Codable, Sendable, Equatable, Hashable {
    /// GitHub numeric repository identifier.
    public let id: Int
    /// Repository owner or organization login.
    public let owner: String
    /// Repository name.
    public let name: String
    /// Whether the repository is private.
    public let isPrivate: Bool
    /// Optional repository description from GitHub.
    public let description: String?
    /// Last updated timestamp reported by GitHub.
    public let updatedAt: Date?

    /// Full `owner/name` repository slug.
    public var fullName: String { "\(owner)/\(name)" }

    /// Creates a remote repository summary.
    ///
    /// - Parameters:
    ///   - id: GitHub numeric repository identifier.
    ///   - owner: Repository owner or organization login.
    ///   - name: Repository name.
    ///   - isPrivate: Whether the repository is private.
    ///   - description: Optional repository summary text.
    ///   - updatedAt: Optional last-updated timestamp.
    public init(
        id: Int,
        owner: String,
        name: String,
        isPrivate: Bool,
        description: String? = nil,
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.owner = owner
        self.name = name
        self.isPrivate = isPrivate
        self.description = description
        self.updatedAt = updatedAt
    }
}
