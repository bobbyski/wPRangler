// SPDX-License-Identifier: MIT

import Foundation

/// Non-secret state persisted to Application Support JSON for instant offline startup.
///
/// Security guarantee: Personal Access Tokens are NEVER included in `LocalCacheSnapshot`.
public struct LocalCacheSnapshot: Codable, Sendable, Equatable {
    /// Keychain-backed account metadata only (dotfile-discovered accounts are never cached here).
    public var keychainAccounts: [GitHubAccount]
    /// Watched repositories across configured accounts (including `lastETag`).
    public var watchedRepositories: [WatchedRepository]
    /// Cached pull requests from the most recent sync.
    public var pullRequests: [PullRequest]
    /// Cached GitHub team memberships per account.
    public var teamMemberships: [TeamMembership]
    /// User-saved custom filter views pinned to the sidebar.
    public var savedFilters: [SavedFilter]
    /// Non-secret application preferences (with `discoverHomeDirectoryTokens == false` by default).
    public var preferences: AppPreferences
    /// Repository IDs whose initial baseline sync has completed (suppresses first-sync alert floods).
    public var baselinedRepositoryIDs: Set<UUID>

    public static let empty = LocalCacheSnapshot(
        keychainAccounts: [],
        watchedRepositories: [],
        pullRequests: [],
        teamMemberships: [],
        savedFilters: [],
        preferences: .default,
        baselinedRepositoryIDs: []
    )

    public init(
        keychainAccounts: [GitHubAccount],
        watchedRepositories: [WatchedRepository],
        pullRequests: [PullRequest],
        teamMemberships: [TeamMembership],
        savedFilters: [SavedFilter],
        preferences: AppPreferences,
        baselinedRepositoryIDs: Set<UUID> = []
    ) {
        self.keychainAccounts = keychainAccounts
        self.watchedRepositories = watchedRepositories
        self.pullRequests = pullRequests
        self.teamMemberships = teamMemberships
        self.savedFilters = savedFilters
        self.preferences = preferences
        self.baselinedRepositoryIDs = baselinedRepositoryIDs
    }

    private enum CodingKeys: String, CodingKey {
        case keychainAccounts
        case watchedRepositories
        case pullRequests
        case teamMemberships
        case savedFilters
        case preferences
        case baselinedRepositoryIDs
    }

    /// Resilient decoder supporting pre-Phase-4 cache files that did not store `baselinedRepositoryIDs`.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let accounts = try container.decodeIfPresent([GitHubAccount].self, forKey: .keychainAccounts) ?? []
        let repos = try container.decodeIfPresent([WatchedRepository].self, forKey: .watchedRepositories) ?? []
        let prs = try container.decodeIfPresent([PullRequest].self, forKey: .pullRequests) ?? []
        let teams = try container.decodeIfPresent([TeamMembership].self, forKey: .teamMemberships) ?? []
        let filters = try container.decodeIfPresent([SavedFilter].self, forKey: .savedFilters) ?? []
        let prefs = try container.decodeIfPresent(AppPreferences.self, forKey: .preferences) ?? .default
        let baselined = try container.decodeIfPresent(Set<UUID>.self, forKey: .baselinedRepositoryIDs)
            ?? Set(repos.compactMap { $0.lastSyncedAt != nil ? $0.id : nil })

        self.keychainAccounts = accounts
        self.watchedRepositories = repos
        self.pullRequests = prs
        self.teamMemberships = teams
        self.savedFilters = filters
        self.preferences = prefs
        self.baselinedRepositoryIDs = baselined
    }
}

/// Persistence boundary for non-secret local state.
public protocol LocalCacheStoreProtocol: Sendable {
    func load() throws -> LocalCacheSnapshot
    func save(_ snapshot: LocalCacheSnapshot) throws
}

/// Application Support JSON store using Apple `Foundation` exclusively.
public final class LocalCacheStore: LocalCacheStoreProtocol, Sendable {
    /// Absolute URL of the JSON snapshot file on disk.
    public let fileURL: URL

    /// Creates a store writing to `fileURL` (defaults to `~/Library/Application Support/wPRangler/state.json`).
    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            self.fileURL = base
                .appendingPathComponent("wPRangler", isDirectory: true)
                .appendingPathComponent("state.json", isDirectory: false)
        }
    }

    public func load() throws -> LocalCacheSnapshot {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return .empty
        }
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(LocalCacheSnapshot.self, from: data)
    }

    public func save(_ snapshot: LocalCacheSnapshot) throws {
        // Never persist ephemeral dotfile accounts into Keychain account metadata.
        var sanitized = snapshot
        sanitized.keychainAccounts = snapshot.keychainAccounts.filter { $0.source == .keychain }

        let parentDir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(sanitized)
        try data.write(to: fileURL, options: [.atomic])
    }
}
