// SPDX-License-Identifier: MIT

import Foundation
import Observation
import OSLog

/// Main observable application state store unifying multi-account auth, watched repositories,
/// conditional ETag syncing, deterministic 7-axis filtering, and in-app Quick Review submission.
///
/// ```text
///   SwiftUI Views (WPRanglerUI)
///         | observes
///         v
///   PRStore (@MainActor @Observable)
///     |-- AccountCoordinator   (Keychain + opt-in macOS dotfile discovery)
///     |-- GitHubAPIClient      (REST v3 + ETag 304 caching)
///     |-- LocalCacheStore      (Application Support non-secret JSON)
///     `-- PRFilterEngine       (Dual Default Queues + 7-axis filtering)
/// ```
@MainActor
@Observable
public final class PRStore {
    // MARK: - Observable State

    /// User-added accounts backed by Apple Keychain.
    public var keychainAccounts: [GitHubAccount] = []
    /// Ephemeral accounts discovered from macOS `$HOME` files (empty unless user opts in).
    public var discoveredDotfileAccounts: [GitHubAccount] = []
    /// Watched repositories across all configured accounts.
    public var watchedRepositories: [WatchedRepository] = []
    /// All synced/cached pull requests across watched repositories.
    public var pullRequests: [PullRequest] = []
    /// Resolved GitHub team memberships per account.
    public var teamMemberships: [TeamMembership] = []
    /// User-saved custom filter views pinned to the sidebar.
    public var savedFilters: [SavedFilter] = []
    /// Active composable filter specification (defaults to Dual Queues).
    public var filterSpec: FilterSpec = .default
    /// Non-secret user preferences (`discoverHomeDirectoryTokens` is OFF by default).
    public var preferences: AppPreferences = .default

    /// Currently selected pull request ID in List or Grid view.
    public var selectedPRID: String?
    /// Disclosure state for Default Queue 1 (open by default).
    public var isNeedsApprovalExpanded: Bool = true
    /// Disclosure state for Default Queue 2 (open by default).
    public var isMyPRsWaitingExpanded: Bool = true

    /// Sync status flags and user-facing banner messages.
    public var isSyncing: Bool = false
    public var lastSyncedAt: Date?
    public var statusMessage: String = "Ready"
    public var lastErrorMessage: String?
    /// True when viewing loaded sample/demo PRs before adding real accounts.
    public var isDemoMode: Bool = false

    // MARK: - Dependencies

    private let accountCoordinator: AccountCoordinator
    private let apiClient: GitHubAPIClientProtocol
    private let cacheStore: LocalCacheStoreProtocol
    private let filterEngine: PRFilterEngine
    private let logger = Logger(subsystem: "com.wprangler.app", category: "PRStore")

    /// Creates a `PRStore` with injectable adapters for production or deterministic tests.
    public init(
        accountCoordinator: AccountCoordinator = AccountCoordinator(),
        apiClient: GitHubAPIClientProtocol = URLSessionGitHubAPIClient(),
        cacheStore: LocalCacheStoreProtocol = LocalCacheStore(),
        filterEngine: PRFilterEngine = PRFilterEngine(),
        loadInitialState: Bool = true
    ) {
        self.accountCoordinator = accountCoordinator
        self.apiClient = apiClient
        self.cacheStore = cacheStore
        self.filterEngine = filterEngine

        if loadInitialState {
            loadFromDisk()
        }
    }

    // MARK: - Computed Properties

    /// Unified list of Keychain accounts plus (if enabled) dotfile-discovered accounts.
    public var allAccounts: [GitHubAccount] {
        keychainAccounts + discoveredDotfileAccounts
    }

    /// Evaluates active queues and filters deterministically in memory.
    public var evaluatedQueues: FilteredQueueSnapshot {
        filterEngine.evaluate(
            pullRequests: pullRequests,
            accounts: allAccounts,
            teamMemberships: teamMemberships,
            spec: filterSpec
        )
    }

    /// Evaluates unfiltered baseline counts for sidebar badges.
    public var baselineQueues: FilteredQueueSnapshot {
        filterEngine.evaluate(
            pullRequests: pullRequests,
            accounts: allAccounts,
            teamMemberships: teamMemberships,
            spec: .default
        )
    }

    /// Currently selected evaluated pull request, if still visible.
    public var selectedPR: EvaluatedPullRequest? {
        guard let selectedPRID else { return nil }
        return evaluatedQueues.allMatching.first(where: { $0.id == selectedPRID })
            ?? baselineQueues.allMatching.first(where: { $0.id == selectedPRID })
    }

    /// Distinct label names observed across cached pull requests for the Filter Popover.
    public var availableLabels: [String] {
        let names = Set(pullRequests.flatMap { $0.labels.map(\.name) })
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Total count of PRs currently needing the user's approval (for status bar & menu bar badge).
    public var needsMyApprovalCount: Int {
        baselineQueues.needsMyApproval.count
    }

    // MARK: - Persistence & Demo Mode

    /// Loads non-secret metadata and cached PRs from Application Support.
    public func loadFromDisk() {
        do {
            let snapshot = try cacheStore.load()
            keychainAccounts = snapshot.keychainAccounts
            watchedRepositories = snapshot.watchedRepositories
            pullRequests = snapshot.pullRequests
            teamMemberships = snapshot.teamMemberships
            savedFilters = snapshot.savedFilters
            preferences = snapshot.preferences
            refreshDotfileDiscovery()
            if selectedPRID == nil {
                selectedPRID = evaluatedQueues.allMatching.first?.id
            }
        } catch {
            logger.error("Failed loading local cache: \(error.localizedDescription, privacy: .public)")
            lastErrorMessage = "Could not load local cache: \(error.localizedDescription)"
        }
    }

    /// Saves current non-secret state to Application Support.
    public func persistState() {
        guard !isDemoMode else { return }
        let snapshot = LocalCacheSnapshot(
            keychainAccounts: keychainAccounts,
            watchedRepositories: watchedRepositories,
            pullRequests: pullRequests,
            teamMemberships: teamMemberships,
            savedFilters: savedFilters,
            preferences: preferences
        )
        do {
            try cacheStore.save(snapshot)
        } catch {
            logger.error("Failed saving local cache: \(error.localizedDescription, privacy: .public)")
            lastErrorMessage = "Could not save state: \(error.localizedDescription)"
        }
    }

    /// Loads realistic Concept Paper sample PRs in memory so the user can explore every view immediately.
    public func loadSampleDemoData() {
        let bundle = SampleDataFactory.makeDemoBundle()
        isDemoMode = true
        keychainAccounts = bundle.accounts
        discoveredDotfileAccounts = []
        watchedRepositories = bundle.repositories
        teamMemberships = bundle.teams
        pullRequests = bundle.pullRequests
        filterSpec = .default
        selectedPRID = evaluatedQueues.needsMyApproval.first?.id
        lastSyncedAt = Date()
        statusMessage = "Demo mode · 2 accounts · 4 repos"
        lastErrorMessage = nil
    }

    /// Exits Demo Mode and reloads real saved state from disk.
    public func exitDemoMode() {
        isDemoMode = false
        keychainAccounts = []
        watchedRepositories = []
        teamMemberships = []
        pullRequests = []
        selectedPRID = nil
        loadFromDisk()
        statusMessage = "Ready"
    }

    // MARK: - Account Management & Opt-In Dotfile Discovery

    /// Adds a new Keychain-backed GitHub account, verifying the token via `GET /user` when requested.
    public func addAccount(
        label: String,
        host: String,
        token: String,
        syncToiCloudKeychain: Bool = false,
        verifyConnection: Bool = true
    ) async throws -> GitHubAccount {
        if isDemoMode { exitDemoMode() }

        let normalized = GitHubHostNormalizer.normalize(host: host)
        var resolvedLogin = ""
        var rateLimit: GitHubRateLimitInfo?
        var status: AccountConnectionStatus = .untested

        if verifyConnection {
            let result = try await apiClient.fetchAuthenticatedUser(
                apiBaseURL: normalized.apiBaseURL,
                token: token
            )
            resolvedLogin = result.user.login
            rateLimit = result.rateLimit
            status = .connected
        }

        var account = try accountCoordinator.addKeychainAccount(
            label: label,
            host: normalized.host,
            login: resolvedLogin,
            token: token,
            syncToiCloudKeychain: syncToiCloudKeychain
        )
        account.connectionStatus = status
        account.rateLimitRemaining = rateLimit?.remaining
        account.rateLimitLimit = rateLimit?.limit

        keychainAccounts.append(account)
        refreshDotfileDiscovery()
        persistState()
        return account
    }

    /// Tests connectivity for an existing account and refreshes its login & rate-limit metadata.
    public func testAccountConnection(_ account: GitHubAccount) async {
        guard !isDemoMode else { return }
        do {
            guard let token = try accountCoordinator.token(for: account), !token.isEmpty else {
                updateAccountStatus(account.id, status: .authFailed)
                return
            }
            let result = try await apiClient.fetchAuthenticatedUser(
                apiBaseURL: account.apiBaseURL,
                token: token
            )
            updateAccount(account.id) { item in
                item.login = result.user.login
                item.connectionStatus = .connected
                item.rateLimitRemaining = result.rateLimit?.remaining
                item.rateLimitLimit = result.rateLimit?.limit
            }
            persistState()
        } catch let apiError as GitHubAPIError {
            if case .unauthorized = apiError {
                updateAccountStatus(account.id, status: .authFailed)
            } else {
                updateAccountStatus(account.id, status: .unreachable)
            }
            lastErrorMessage = apiError.localizedDescription
        } catch {
            updateAccountStatus(account.id, status: .unreachable)
            lastErrorMessage = error.localizedDescription
        }
    }

    /// Removes an account, its Keychain token, and any watched repositories belonging to it.
    public func removeAccount(_ account: GitHubAccount) {
        try? accountCoordinator.removeCredentials(for: account)
        keychainAccounts.removeAll { $0.id == account.id }
        discoveredDotfileAccounts.removeAll { $0.id == account.id }
        let removedRepoIDs = Set(watchedRepositories.filter { $0.accountID == account.id }.map(\.id))
        watchedRepositories.removeAll { $0.accountID == account.id }
        pullRequests.removeAll { removedRepoIDs.contains($0.repositoryID) }
        teamMemberships.removeAll { $0.accountID == account.id }
        persistState()
    }

    /// Toggles the macOS-only opt-in home-directory credential discovery setting.
    public func setHomeDirectoryDiscoveryEnabled(_ enabled: Bool) {
        preferences.discoverHomeDirectoryTokens = enabled
        refreshDotfileDiscovery()
        persistState()
    }

    /// Refreshes ephemeral dotfile-discovered accounts according to `preferences.discoverHomeDirectoryTokens`.
    public func refreshDotfileDiscovery() {
        discoveredDotfileAccounts = accountCoordinator.refreshDotfileDiscovery(
            isEnabled: preferences.discoverHomeDirectoryTokens,
            existingKeychainAccounts: keychainAccounts
        )
    }

    /// Imports a read-only dotfile-discovered account permanently into Apple Keychain.
    public func importDiscoveredAccount(_ discovered: GitHubAccount) throws {
        let promoted = try accountCoordinator.importDiscoveredAccountToKeychain(
            discovered,
            label: discovered.host
        )
        keychainAccounts.append(promoted)
        refreshDotfileDiscovery()
        persistState()
    }

    // MARK: - Watched Repositories

    /// Adds a watched repository under `accountID` (deduplicated by account + owner/name).
    @discardableResult
    public func addWatchedRepository(accountID: UUID, owner: String, name: String) -> WatchedRepository {
        if let existing = watchedRepositories.first(where: {
            $0.accountID == accountID
                && $0.owner.caseInsensitiveCompare(owner) == .orderedSame
                && $0.name.caseInsensitiveCompare(name) == .orderedSame
        }) {
            return existing
        }
        let repo = WatchedRepository(accountID: accountID, owner: owner, name: name)
        watchedRepositories.append(repo)
        persistState()
        return repo
    }

    /// Removes a watched repository and its cached pull requests.
    public func removeWatchedRepository(_ repo: WatchedRepository) {
        watchedRepositories.removeAll { $0.id == repo.id }
        pullRequests.removeAll { $0.repositoryID == repo.id }
        filterSpec.repositoryIDs.remove(repo.id)
        persistState()
    }

    /// Fetches accessible repositories for the Add Repository picker sheet.
    public func fetchAccessibleRepositories(for account: GitHubAccount) async throws -> [RemoteRepositorySummary] {
        guard let token = try accountCoordinator.token(for: account), !token.isEmpty else {
            throw GitHubAPIError.missingToken(accountLabel: account.label)
        }
        return try await apiClient.fetchAccessibleRepositories(account: account, token: token)
    }

    // MARK: - Sync & Quick Review

    /// Syncs team memberships and pull requests across all enabled accounts and watched repositories.
    public func syncAll() async {
        guard !isDemoMode else {
            lastSyncedAt = Date()
            statusMessage = "Demo mode · 2 accounts · 4 repos"
            return
        }
        guard !isSyncing else { return }

        isSyncing = true
        lastErrorMessage = nil
        statusMessage = "Syncing repositories…"
        defer { isSyncing = false }

        let enabledAccounts = allAccounts.filter(\.isEnabled)
        var updatedTeams: [TeamMembership] = []
        var updatedPRsByRepo: [UUID: [PullRequest]] = Dictionary(
            grouping: pullRequests,
            by: \.repositoryID
        )
        var notModifiedCount = 0

        for account in enabledAccounts {
            guard let token = try? accountCoordinator.token(for: account), !token.isEmpty else {
                updateAccountStatus(account.id, status: .authFailed)
                continue
            }

            // Ensure authenticated login is populated.
            var workingAccount = account
            if workingAccount.login.isEmpty {
                if let userResult = try? await apiClient.fetchAuthenticatedUser(
                    apiBaseURL: workingAccount.apiBaseURL,
                    token: token
                ) {
                    workingAccount.login = userResult.user.login
                    updateAccount(workingAccount.id) {
                        $0.login = userResult.user.login
                        $0.connectionStatus = .connected
                        $0.rateLimitRemaining = userResult.rateLimit?.remaining
                        $0.rateLimitLimit = userResult.rateLimit?.limit
                    }
                }
            }

            // Refresh team memberships for "Requesting a group that includes me".
            if let teams = try? await apiClient.fetchUserTeams(account: workingAccount, token: token) {
                updatedTeams.append(contentsOf: teams)
            } else {
                updatedTeams.append(contentsOf: teamMemberships.filter { $0.accountID == workingAccount.id })
            }

            // Poll each watched repository with ETag conditional requests.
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
                        notModifiedCount += 1
                        updateRepoSyncMetadata(repo.id, etag: repo.lastETag, syncedAt: Date())
                        updateAccountRateLimit(workingAccount.id, rateLimit: rateLimit)
                    case .modified(let prs, let etag, let rateLimit):
                        updatedPRsByRepo[repo.id] = prs
                        updateRepoSyncMetadata(repo.id, etag: etag, syncedAt: Date())
                        updateAccountRateLimit(workingAccount.id, rateLimit: rateLimit)
                    }
                } catch {
                    logger.error("Sync failed for \(repo.fullName, privacy: .public): \(error.localizedDescription, privacy: .public)")
                    lastErrorMessage = "\(repo.fullName): \(error.localizedDescription)"
                }
            }
        }

        teamMemberships = updatedTeams
        pullRequests = watchedRepositories.flatMap { updatedPRsByRepo[$0.id] ?? [] }
        lastSyncedAt = Date()
        if selectedPRID == nil || !pullRequests.contains(where: { $0.id == selectedPRID }) {
            selectedPRID = evaluatedQueues.allMatching.first?.id
        }

        let cacheNote = notModifiedCount > 0 ? " · \(notModifiedCount) cached (304)" : ""
        statusMessage = "Synced \(watchedRepositories.count) repos\(cacheNote)"
        persistState()
    }

    /// Loads changed file statistics for a selected pull request on demand.
    public func loadChangedFilesIfNeeded(for pullRequest: PullRequest) async {
        guard !isDemoMode, pullRequest.changedFiles.isEmpty else { return }
        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }),
              let token = try? accountCoordinator.token(for: account), !token.isEmpty else {
            return
        }
        do {
            let files = try await apiClient.fetchChangedFiles(for: pullRequest, account: account, token: token)
            if let idx = pullRequests.firstIndex(where: { $0.id == pullRequest.id }) {
                let existing = pullRequests[idx]
                pullRequests[idx] = PullRequest(
                    accountID: existing.accountID,
                    repositoryID: existing.repositoryID,
                    repositoryFullName: existing.repositoryFullName,
                    number: existing.number,
                    title: existing.title,
                    body: existing.body,
                    authorLogin: existing.authorLogin,
                    state: existing.state,
                    isDraft: existing.isDraft,
                    headBranch: existing.headBranch,
                    baseBranch: existing.baseBranch,
                    headSHA: existing.headSHA,
                    htmlURL: existing.htmlURL,
                    labels: existing.labels,
                    requestedReviewerLogins: existing.requestedReviewerLogins,
                    requestedTeams: existing.requestedTeams,
                    reviews: existing.reviews,
                    commentBodies: existing.commentBodies,
                    checkRuns: existing.checkRuns,
                    changedFiles: files,
                    additions: existing.additions,
                    deletions: existing.deletions,
                    changedFileCount: max(existing.changedFileCount, files.count),
                    createdAt: existing.createdAt,
                    updatedAt: existing.updatedAt
                )
            }
        } catch {
            logger.error("Failed loading changed files: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Submits an in-app Quick Review (`APPROVE`, `REQUEST_CHANGES`, or `COMMENT`) against GitHub.
    public func submitQuickReview(
        for pullRequest: PullRequest,
        event: QuickReviewEvent,
        body: String
    ) async throws {
        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }) else {
            throw GitHubAPIError.missingToken(accountLabel: "Unknown Account")
        }

        let review: PRReview
        if isDemoMode {
            let decision: ReviewDecision
            switch event {
            case .approve: decision = .approved
            case .requestChanges: decision = .changesRequested
            case .comment: decision = .commented
            }
            review = PRReview(
                id: Int.random(in: 10_000...99_999),
                authorLogin: account.login,
                state: decision,
                body: body,
                submittedAt: Date()
            )
        } else {
            guard let token = try accountCoordinator.token(for: account), !token.isEmpty else {
                throw GitHubAPIError.missingToken(accountLabel: account.label)
            }
            review = try await apiClient.submitQuickReview(
                for: pullRequest,
                event: event,
                body: body,
                account: account,
                token: token
            )
        }

        // Optimistically append the new review so queues update immediately.
        if let idx = pullRequests.firstIndex(where: { $0.id == pullRequest.id }) {
            let existing = pullRequests[idx]
            pullRequests[idx] = PullRequest(
                accountID: existing.accountID,
                repositoryID: existing.repositoryID,
                repositoryFullName: existing.repositoryFullName,
                number: existing.number,
                title: existing.title,
                body: existing.body,
                authorLogin: existing.authorLogin,
                state: existing.state,
                isDraft: existing.isDraft,
                headBranch: existing.headBranch,
                baseBranch: existing.baseBranch,
                headSHA: existing.headSHA,
                htmlURL: existing.htmlURL,
                labels: existing.labels,
                requestedReviewerLogins: existing.requestedReviewerLogins,
                requestedTeams: existing.requestedTeams,
                reviews: existing.reviews + [review],
                commentBodies: existing.commentBodies,
                checkRuns: existing.checkRuns,
                changedFiles: existing.changedFiles,
                additions: existing.additions,
                deletions: existing.deletions,
                changedFileCount: existing.changedFileCount,
                createdAt: existing.createdAt,
                updatedAt: Date()
            )
        }

        statusMessage = "\(event.displayTitle) submitted on #\(pullRequest.number)"
        persistState()
    }

    // MARK: - Saved Filters

    /// Saves the current `filterSpec` as a named filter pinned to the sidebar.
    public func saveCurrentFilter(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        savedFilters.append(SavedFilter(name: trimmed, spec: filterSpec))
        persistState()
    }

    /// Removes a saved custom filter.
    public func deleteSavedFilter(_ filter: SavedFilter) {
        savedFilters.removeAll { $0.id == filter.id }
        persistState()
    }

    /// Resets filtering back to the two default approval queues.
    public func resetFiltersToDefault() {
        filterSpec = .default
    }

    // MARK: - Private Helpers

    private func updateAccountStatus(_ id: UUID, status: AccountConnectionStatus) {
        updateAccount(id) { $0.connectionStatus = status }
    }

    private func updateAccountRateLimit(_ id: UUID, rateLimit: GitHubRateLimitInfo?) {
        guard let rateLimit else { return }
        updateAccount(id) {
            $0.connectionStatus = .connected
            $0.rateLimitRemaining = rateLimit.remaining
            $0.rateLimitLimit = rateLimit.limit
        }
    }

    private func updateAccount(_ id: UUID, mutate: (inout GitHubAccount) -> Void) {
        if let idx = keychainAccounts.firstIndex(where: { $0.id == id }) {
            mutate(&keychainAccounts[idx])
        } else if let idx = discoveredDotfileAccounts.firstIndex(where: { $0.id == id }) {
            mutate(&discoveredDotfileAccounts[idx])
        }
    }

    private func updateRepoSyncMetadata(_ repoID: UUID, etag: String?, syncedAt: Date) {
        if let idx = watchedRepositories.firstIndex(where: { $0.id == repoID }) {
            watchedRepositories[idx].lastETag = etag
            watchedRepositories[idx].lastSyncedAt = syncedAt
        }
    }
}
