// SPDX-License-Identifier: MIT

import Foundation
import OSLog

/// Result produced by a multi-account, multi-repository sync pass.
public struct PRSyncOutcome: Sendable {
    /// Per-account status, resolved login, and rate-limit metadata produced during a sync pass.
    public struct AccountUpdate: Sendable {
        /// Identifier of the updated `GitHubAccount`.
        public let accountID: UUID
        /// Authenticated GitHub login newly resolved via `GET /user`, if the account lacked one.
        public var resolvedLogin: String?
        /// Resulting connection health status after syncing.
        public var status: AccountConnectionStatus
        /// Most recent GitHub API rate-limit header values observed for this account.
        public var rateLimit: GitHubRateLimitInfo?
    }

    /// Per-repository sync outcome capturing conditional `ETag` 304 responses or freshly fetched PRs.
    public struct RepoUpdate: Sendable {
        /// Identifier of the synced `WatchedRepository`.
        public let repositoryID: UUID
        /// Updated HTTP `ETag` header to send on subsequent conditional polls.
        public let etag: String?
        /// Timestamp when the repository poll completed.
        public let syncedAt: Date
        /// Freshly fetched pull requests when modified, or `nil` on HTTP `304 Not Modified`.
        public let pullRequests: [PullRequest]?
        /// `true` when GitHub returned HTTP `304 Not Modified` and cached PRs should be retained.
        public let wasNotModified: Bool
    }

    /// Account status and rate-limit updates collected across all enabled accounts.
    public let accountUpdates: [AccountUpdate]
    /// Repository sync results collected across all watched repositories.
    public let repoUpdates: [RepoUpdate]
    /// Merged team memberships resolved across enabled accounts (falling back to cached teams on failure).
    public let teamMemberships: [TeamMembership]
    /// Human-readable error descriptions for any repositories that failed to sync.
    public let errorMessages: [String]
}

/// Focused synchronization coordinator handling conditional ETag polling and
/// team membership resolution across multiple GitHub / GHE accounts.
///
/// ```text
///   PRStore ---> PRSyncService ---> AccountCoordinator (token lookup)
///                      |
///                      `----------> GitHubAPIClient (ETag 304 + teams + PRs)
/// ```
public struct PRSyncService: Sendable {
    private let accountCoordinator: AccountCoordinator
    private let apiClient: GitHubAPIClientProtocol
    private let logger = Logger(subsystem: "com.wprangler.app", category: "PRSyncService")

    /// Creates a synchronization service with injected credential and API adapters.
    ///
    /// - Parameters:
    ///   - accountCoordinator: Coordinator supplying Personal Access Tokens per account.
    ///   - apiClient: GitHub REST v3 API client performing user, team, and PR requests.
    public init(
        accountCoordinator: AccountCoordinator,
        apiClient: GitHubAPIClientProtocol
    ) {
        self.accountCoordinator = accountCoordinator
        self.apiClient = apiClient
    }

    /// Synchronizes all enabled accounts, team memberships, and watched repositories.
    ///
    /// - Parameters:
    ///   - accounts: All configured GitHub accounts (disabled accounts are skipped).
    ///   - watchedRepositories: Watched repositories to poll conditionally using stored `ETag` values.
    ///   - existingTeams: Previously cached team memberships retained per account if `GET /user/teams` fails.
    /// - Returns: A ``PRSyncOutcome`` containing account updates, repository updates, resolved teams, and any errors.
    public func syncAll(
        accounts: [GitHubAccount],
        watchedRepositories: [WatchedRepository],
        existingTeams: [TeamMembership]
    ) async -> PRSyncOutcome {
        var accountUpdates: [PRSyncOutcome.AccountUpdate] = []
        var repoUpdates: [PRSyncOutcome.RepoUpdate] = []
        var resolvedTeams: [TeamMembership] = []
        var errors: [String] = []

        for account in accounts where account.isEnabled {
            guard let token = try? accountCoordinator.token(for: account), !token.isEmpty else {
                accountUpdates.append(PRSyncOutcome.AccountUpdate(
                    accountID: account.id,
                    resolvedLogin: nil,
                    status: .authFailed,
                    rateLimit: nil
                ))
                continue
            }

            var workingAccount = account
            var latestRateLimit: GitHubRateLimitInfo?
            var resolvedLogin: String?

            if workingAccount.login.isEmpty {
                if let userResult = try? await apiClient.fetchAuthenticatedUser(
                    apiBaseURL: workingAccount.apiBaseURL,
                    token: token
                ) {
                    workingAccount.login = userResult.user.login
                    resolvedLogin = userResult.user.login
                    latestRateLimit = userResult.rateLimit
                }
            }

            if let teams = try? await apiClient.fetchUserTeams(account: workingAccount, token: token) {
                resolvedTeams.append(contentsOf: teams)
            } else {
                resolvedTeams.append(contentsOf: existingTeams.filter { $0.accountID == workingAccount.id })
            }

            let repos = watchedRepositories.filter { $0.accountID == workingAccount.id }
            for repo in repos {
                do {
                    let result = try await apiClient.fetchPullRequests(
                        for: repo,
                        account: workingAccount,
                        token: token
                    )
                    switch result {
                    case .notModified(let rateLimit):
                        latestRateLimit = rateLimit ?? latestRateLimit
                        repoUpdates.append(PRSyncOutcome.RepoUpdate(
                            repositoryID: repo.id,
                            etag: repo.lastETag,
                            syncedAt: Date(),
                            pullRequests: nil,
                            wasNotModified: true
                        ))
                    case .modified(let prs, let etag, let rateLimit):
                        latestRateLimit = rateLimit ?? latestRateLimit
                        repoUpdates.append(PRSyncOutcome.RepoUpdate(
                            repositoryID: repo.id,
                            etag: etag,
                            syncedAt: Date(),
                            pullRequests: prs,
                            wasNotModified: false
                        ))
                    }
                } catch {
                    logger.error("Sync failed for \(repo.fullName, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    errors.append("\(repo.fullName): \(error.localizedDescription)")
                }
            }

            accountUpdates.append(PRSyncOutcome.AccountUpdate(
                accountID: account.id,
                resolvedLogin: resolvedLogin,
                status: .connected,
                rateLimit: latestRateLimit
            ))
        }

        return PRSyncOutcome(
            accountUpdates: accountUpdates,
            repoUpdates: repoUpdates,
            teamMemberships: resolvedTeams,
            errorMessages: errors
        )
    }
}
