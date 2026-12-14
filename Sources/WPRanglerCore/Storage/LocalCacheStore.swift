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
    /// User-configured PR approval rules (e.g., 2 Company + 1 Consulting approvals required).
    public var approvalRules: [ApprovalRule]
    /// Non-secret application preferences (with `discoverHomeDirectoryTokens == false` by default).
    public var preferences: AppPreferences
    /// Repository IDs whose initial baseline sync has completed (suppresses first-sync alert floods).
    public var baselinedRepositoryIDs: Set<UUID>

    /// Baseline empty snapshot used on first launch when no cache file exists on disk.
    public static let empty = LocalCacheSnapshot(
        keychainAccounts: [],
        watchedRepositories: [],
        pullRequests: [],
        teamMemberships: [],
        savedFilters: [],
        approvalRules: [],
        preferences: .default,
        baselinedRepositoryIDs: []
    )

    /// Creates a cache snapshot from the current non-secret application state.
    ///
    /// - Parameters:
    ///   - keychainAccounts: Keychain-backed account metadata (never secrets or dotfile accounts).
    ///   - watchedRepositories: Watched repository configurations and ETags.
    ///   - pullRequests: Cached pull requests from prior syncs.
    ///   - teamMemberships: Cached organization team memberships.
    ///   - savedFilters: User-defined sidebar filter presets.
    ///   - preferences: Non-secret application preferences.
    ///   - baselinedRepositoryIDs: Repository IDs whose initial sync has completed.
    public init(
        keychainAccounts: [GitHubAccount],
        watchedRepositories: [WatchedRepository],
        pullRequests: [PullRequest],
        teamMemberships: [TeamMembership],
        savedFilters: [SavedFilter],
        approvalRules: [ApprovalRule] = [],
        preferences: AppPreferences,
        baselinedRepositoryIDs: Set<UUID> = []
    ) {
        self.keychainAccounts = keychainAccounts
        self.watchedRepositories = watchedRepositories
        self.pullRequests = pullRequests
        self.teamMemberships = teamMemberships
        self.savedFilters = savedFilters
        self.approvalRules = approvalRules
        self.preferences = preferences
        self.baselinedRepositoryIDs = baselinedRepositoryIDs
    }

    private enum CodingKeys: String, CodingKey {
        case keychainAccounts
        case watchedRepositories
        case pullRequests
        case teamMemberships
        case savedFilters
        case approvalRules
        case preferences
        case baselinedRepositoryIDs
    }

    /// Resilient decoder supporting pre-Phase-4 cache files that did not store `baselinedRepositoryIDs`.
    ///
    /// Defaults missing collections to empty values and infers `baselinedRepositoryIDs` from repositories
    /// that already record a `lastSyncedAt` timestamp.
    ///
    /// - Parameter decoder: Decoder reading the persisted JSON snapshot.
    /// - Throws: `DecodingError` if present fields have incompatible JSON types.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let accounts = try container.decodeIfPresent([GitHubAccount].self, forKey: .keychainAccounts) ?? []
        let repos = try container.decodeIfPresent([WatchedRepository].self, forKey: .watchedRepositories) ?? []
        let prs = try container.decodeIfPresent([PullRequest].self, forKey: .pullRequests) ?? []
        let teams = try container.decodeIfPresent([TeamMembership].self, forKey: .teamMemberships) ?? []
        let filters = try container.decodeIfPresent([SavedFilter].self, forKey: .savedFilters) ?? []
        let rules = try container.decodeIfPresent([ApprovalRule].self, forKey: .approvalRules) ?? []
        let prefs = try container.decodeIfPresent(AppPreferences.self, forKey: .preferences) ?? .default
        let baselined = try container.decodeIfPresent(Set<UUID>.self, forKey: .baselinedRepositoryIDs)
            ?? Set(repos.compactMap { $0.lastSyncedAt != nil ? $0.id : nil })

        self.keychainAccounts = accounts
        self.watchedRepositories = repos
        self.pullRequests = prs
        self.teamMemberships = teams
        self.savedFilters = filters
        self.approvalRules = rules
        self.preferences = prefs
        self.baselinedRepositoryIDs = baselined
    }
}

/// Persistence boundary for non-secret local state.
public protocol LocalCacheStoreProtocol: Sendable {
    /// Loads the persisted ``LocalCacheSnapshot`` from storage, returning `.empty` when none exists yet.
    ///
    /// - Returns: Decoded ``LocalCacheSnapshot``.
    /// - Throws: File I/O or JSON decoding errors when an existing cache file cannot be read.
    func load() throws -> LocalCacheSnapshot
    /// Persists `snapshot` atomically to storage after enforcing non-secret sanitization invariants.
    ///
    /// - Parameter snapshot: Non-secret application state to write.
    /// - Throws: Directory creation, encoding, or atomic write errors.
    func save(_ snapshot: LocalCacheSnapshot) throws
}

/// Application Support JSON store using Apple `Foundation` exclusively.
public final class LocalCacheStore: LocalCacheStoreProtocol, Sendable {
    /// Absolute URL of the JSON snapshot file on disk.
    public let fileURL: URL

    /// Creates a store writing to `fileURL` (defaults to `~/Library/Application Support/wPRangler/state.json`).
    ///
    /// - Parameter fileURL: Optional custom snapshot path (primarily used by tests and previews).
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

    /// Reads and decodes the JSON snapshot at ``fileURL``, returning ``LocalCacheSnapshot/empty`` if absent.
    ///
    /// - Returns: The decoded ``LocalCacheSnapshot``.
    /// - Throws: File read or ISO-8601 JSON decoding errors.
    public func load() throws -> LocalCacheSnapshot {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return .empty
        }
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(LocalCacheSnapshot.self, from: data)
    }

    /// Strips any non-Keychain ephemeral accounts and writes `snapshot` atomically as sorted, pretty-printed JSON.
    ///
    /// - Parameter snapshot: Application state snapshot to persist.
    /// - Throws: Directory creation, JSON encoding, or atomic file write errors.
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
