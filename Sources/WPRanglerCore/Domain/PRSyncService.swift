// SPDX-License-Identifier: MIT

import Foundation
import OSLog

/// Result produced by a multi-account, multi-repository sync pass.
public struct PRSyncOutcome: Sendable {
    public struct AccountUpdate: Sendable {
        public let accountID: UUID
        public var resolvedLogin: String?
        public var status: AccountConnectionStatus
        public var rateLimit: GitHubRateLimitInfo?
    }

    public struct RepoUpdate: Sendable {
        public let repositoryID: UUID
        public let etag: String?
        public let syncedAt: Date
        public let pullRequests: [PullRequest]?
        public let wasNotModified: Bool
    }

    public let accountUpdates: [AccountUpdate]
    public let repoUpdates: [RepoUpdate]
    public let teamMemberships: [TeamMembership]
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

    public init(
        accountCoordinator: AccountCoordinator,
        apiClient: GitHubAPIClientProtocol
    ) {
        self.accountCoordinator = accountCoordinator
        self.apiClient = apiClient
    }

    /// Synchronizes all enabled accounts, team memberships, and watched repositories.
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
