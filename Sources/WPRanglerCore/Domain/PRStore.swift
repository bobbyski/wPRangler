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
    /// User-configured pull request approval rules (flat counts and multi-group quotas).
    public var approvalRules: [ApprovalRule] = []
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

    /// `true` while a `syncAll()` pass is currently running.
    public var isSyncing: Bool = false
    /// Timestamp of the most recent completed sync (or Demo Mode load).
    public var lastSyncedAt: Date?
    /// Concise status line displayed in the workspace footer and menu bar.
    public var statusMessage: String = "Ready"
    /// Most recent user-facing error banner message, or `nil` when healthy.
    public var lastErrorMessage: String?
    /// True when viewing loaded sample/demo PRs before adding real accounts.
    public var isDemoMode: Bool = false
    /// Repositories whose initial baseline sync has completed (suppresses first-sync alert floods).
    public var baselinedRepositoryIDs: Set<UUID> = []
    /// Current Apple `UserNotifications` authorization status.
    public var notificationAuthorizationStatus: PRNotificationAuthorizationStatus = .notDetermined
    /// Most recent new-PR alerts emitted during sync passes (newest first).
    public var recentAlerts: [NewPRAlert] = []
    /// Optional app-layer hook invoked when a notification or menu bar action focuses a PR.
    @ObservationIgnored
    public var onFocusPullRequest: (@MainActor (String) -> Void)?
    /// Loaded comment threads (review threads with resolved state + conversation comments) keyed by PR ID.
    public var commentThreadsByPRID: [String: [PRCommentThread]] = [:]
    /// Pull request IDs currently fetching comment threads from GitHub.
    public var loadingCommentPRIDs: Set<String> = []
    /// Pull request IDs currently fetching changed files and diff patches from GitHub.
    public var loadingFilesPRIDs: Set<String> = []
    /// Cached full raw file contents keyed by `"<prID>|<ref>|<path>"` for expanded diff context (`5`/`10`/`25`/`All`).
    public var fileContentsByKey: [String: String] = [:]
    /// File content cache keys currently being fetched from GitHub.
    public var loadingFileContentKeys: Set<String> = []
    /// Cached repository labels keyed by `WatchedRepository.id` for the Overview label picker.
    public var availableLabelsByRepoID: [UUID: [PRLabel]] = [:]
    /// Repository IDs currently fetching available labels from GitHub.
    public var loadingLabelsRepoIDs: Set<UUID> = []
    /// Cached candidate reviewer logins keyed by `WatchedRepository.id` for the Overview reviewer picker.
    public var candidateReviewersByRepoID: [UUID: [String]] = [:]
    /// Repository IDs currently fetching candidate reviewers from GitHub.
    public var loadingReviewersRepoIDs: Set<UUID> = []

    // MARK: - Dependencies

    internal let accountCoordinator: AccountCoordinator
    internal let apiClient: GitHubAPIClientProtocol
    private let syncService: PRSyncService
    private let cacheStore: LocalCacheStoreProtocol
    private let filterEngine: PRFilterEngine
    internal let alertDetector: NewPRAlertDetector
    internal let notificationService: PRNotificationServiceProtocol
    internal let autoRefreshScheduler: PRAutoRefreshScheduler
    internal let logger = Logger(subsystem: "com.wprangler.app", category: "PRStore")

    /// Creates a `PRStore` with injectable adapters for production or deterministic tests.
    ///
    /// - Parameters:
    ///   - accountCoordinator: Coordinator managing Keychain and opt-in dotfile credentials.
    ///   - apiClient: GitHub REST v3 API client implementation.
    ///   - cacheStore: Non-secret local JSON cache store in Application Support.
    ///   - filterEngine: Pure 7-axis pull request filter and queue classifier.
    ///   - alertDetector: Diff engine detecting newly opened pull requests between syncs.
    ///   - notificationService: Local notification delivery adapter.
    ///   - autoRefreshScheduler: Background ETag polling scheduler.
    ///   - loadInitialState: When `true`, immediately calls ``loadFromDisk()`` during initialization.
    public init(
        accountCoordinator: AccountCoordinator = AccountCoordinator(),
        apiClient: GitHubAPIClientProtocol = URLSessionGitHubAPIClient(),
        cacheStore: LocalCacheStoreProtocol = LocalCacheStore(),
        filterEngine: PRFilterEngine = PRFilterEngine(),
        alertDetector: NewPRAlertDetector = NewPRAlertDetector(),
        notificationService: PRNotificationServiceProtocol = UserNotificationCenterService(),
        autoRefreshScheduler: PRAutoRefreshScheduler = PRAutoRefreshScheduler(),
        loadInitialState: Bool = true
    ) {
        self.accountCoordinator = accountCoordinator
        self.apiClient = apiClient
        self.syncService = PRSyncService(accountCoordinator: accountCoordinator, apiClient: apiClient)
        self.cacheStore = cacheStore
        self.filterEngine = filterEngine
        self.alertDetector = alertDetector
        self.notificationService = notificationService
        self.autoRefreshScheduler = autoRefreshScheduler

        self.notificationService.installNotificationClickHandler { [weak self] pullRequestID in
            Task { @MainActor [weak self] in
                self?.focusPullRequest(id: pullRequestID)
            }
        }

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

    /// Distinct PR author logins observed across cached pull requests for the Filter Popover.
    public var availableAuthors: [String] {
        let logins = Set(pullRequests.map(\.authorLogin).filter { !$0.isEmpty })
        return logins.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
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
            approvalRules = snapshot.approvalRules
            preferences = snapshot.preferences
            baselinedRepositoryIDs = snapshot.baselinedRepositoryIDs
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
            approvalRules: approvalRules,
            preferences: preferences,
            baselinedRepositoryIDs: baselinedRepositoryIDs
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
        commentThreadsByPRID = bundle.commentThreadsByPRID
        fileContentsByKey = bundle.fileContentsByKey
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
        commentThreadsByPRID = [:]
        fileContentsByKey = [:]
        selectedPRID = nil
        loadFromDisk()
        statusMessage = "Ready"
    }

    // MARK: - Account Management & Opt-In Dotfile Discovery

    /// Adds a new Keychain-backed GitHub account, verifying the token via `GET /user` when requested.
    ///
    /// - Parameters:
    ///   - label: Display label for the account.
    ///   - host: GitHub or GitHub Enterprise hostname or URL.
    ///   - token: Personal Access Token to persist in Apple Keychain.
    ///   - syncToiCloudKeychain: Whether to opt the Keychain item into iCloud Keychain sync.
    ///   - preferredBrowser: External browser used when opening pull requests for this account; defaults to `.system`.
    ///   - verifyConnection: When `true`, calls `GET /user` first to resolve login and rate limits.
    /// - Returns: The newly added ``GitHubAccount``.
    /// - Throws: `GitHubAPIError` if verification fails, or `TokenStoreError` if Keychain persistence fails.
    public func addAccount(
        label: String,
        host: String,
        token: String,
        syncToiCloudKeychain: Bool = false,
        preferredBrowser: AccountBrowserPreference = .system,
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
            syncToiCloudKeychain: syncToiCloudKeychain,
            preferredBrowser: preferredBrowser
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
    ///
    /// - Parameter account: Account to verify via `GET /user`.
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

    /// Resolves the configured external browser preference for `accountID` (defaults to `.system`).
    ///
    /// - Parameter accountID: Identifier of the GitHub account owning a pull request.
    /// - Returns: The account's ``AccountBrowserPreference``.
    public func preferredBrowser(for accountID: UUID) -> AccountBrowserPreference {
        allAccounts.first(where: { $0.id == accountID })?.preferredBrowser ?? .system
    }

    /// Updates the preferred external browser for an account and persists Keychain account changes.
    ///
    /// - Parameters:
    ///   - accountID: Identifier of the account to update.
    ///   - browser: Target ``AccountBrowserPreference``.
    public func updateAccountBrowser(_ accountID: UUID, browser: AccountBrowserPreference) {
        guard preferredBrowser(for: accountID) != browser else { return }
        updateAccount(accountID) { $0.preferredBrowser = browser }
        persistState()
    }

    /// Removes an account, its Keychain token, and any watched repositories belonging to it.
    ///
    /// - Parameter account: Account to remove along with its associated repos, PRs, and team memberships.
    public func removeAccount(_ account: GitHubAccount) {
        try? accountCoordinator.removeCredentials(for: account)
        keychainAccounts.removeAll { $0.id == account.id }
        discoveredDotfileAccounts.removeAll { $0.id == account.id }
        let removedRepoIDs = Set(watchedRepositories.filter { $0.accountID == account.id }.map(\.id))
        watchedRepositories.removeAll { $0.accountID == account.id }
        pullRequests.removeAll { removedRepoIDs.contains($0.repositoryID) }
        baselinedRepositoryIDs.subtract(removedRepoIDs)
        teamMemberships.removeAll { $0.accountID == account.id }
        persistState()
    }

    /// Toggles the macOS-only opt-in home-directory credential discovery setting.
    ///
    /// - Parameter enabled: `true` to scan supported home-directory credential files; `false` to clear ephemeral tokens.
    public func setHomeDirectoryDiscoveryEnabled(_ enabled: Bool) {
        guard preferences.discoverHomeDirectoryTokens != enabled else { return }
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
    ///
    /// - Parameter discovered: Ephemeral dotfile account to promote into Keychain.
    /// - Throws: `TokenStoreError` if no ephemeral token is cached or Keychain persistence fails.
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
    ///
    /// - Parameters:
    ///   - accountID: Owning `GitHubAccount.id`.
    ///   - owner: Repository owner or organization login.
    ///   - name: Repository name.
    /// - Returns: The existing or newly created ``WatchedRepository``.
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
    ///
    /// - Parameter repo: Watched repository to remove.
    public func removeWatchedRepository(_ repo: WatchedRepository) {
        watchedRepositories.removeAll { $0.id == repo.id }
        pullRequests.removeAll { $0.repositoryID == repo.id }
        baselinedRepositoryIDs.remove(repo.id)
        filterSpec.repositoryIDs.remove(repo.id)
        persistState()
    }

    /// Fetches accessible repositories for the Add Repository picker sheet.
    ///
    /// - Parameter account: Account whose token is used to query `GET /user/repos`.
    /// - Returns: List of accessible ``RemoteRepositorySummary`` entries.
    /// - Throws: `GitHubAPIError.missingToken` if no token is available, or an API/transport error.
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

        let outcome = await syncService.syncAll(
            accounts: allAccounts,
            watchedRepositories: watchedRepositories,
            existingTeams: teamMemberships
        )

        for acctUpdate in outcome.accountUpdates {
            updateAccount(acctUpdate.accountID) { acct in
                if let login = acctUpdate.resolvedLogin {
                    acct.login = login
                }
                acct.connectionStatus = acctUpdate.status
                if let rl = acctUpdate.rateLimit {
                    acct.rateLimitRemaining = rl.remaining
                    acct.rateLimitLimit = rl.limit
                }
            }
        }

        let previousPullRequests = pullRequests
        let priorBaselinedRepoIDs = baselinedRepositoryIDs

        var updatedPRsByRepo = Dictionary(grouping: pullRequests, by: \.repositoryID)
        var notModifiedCount = 0

        for repoUpdate in outcome.repoUpdates {
            updateRepoSyncMetadata(repoUpdate.repositoryID, etag: repoUpdate.etag, syncedAt: repoUpdate.syncedAt)
            baselinedRepositoryIDs.insert(repoUpdate.repositoryID)
            if repoUpdate.wasNotModified {
                notModifiedCount += 1
            } else if let freshPRs = repoUpdate.pullRequests {
                updatedPRsByRepo[repoUpdate.repositoryID] = freshPRs
            }
        }

        teamMemberships = outcome.teamMemberships
        pullRequests = watchedRepositories.flatMap { updatedPRsByRepo[$0.id] ?? [] }
        lastSyncedAt = Date()
        if let firstError = outcome.errorMessages.first {
            lastErrorMessage = firstError
        }
        if selectedPRID == nil || !pullRequests.contains(where: { $0.id == selectedPRID }) {
            selectedPRID = evaluatedQueues.allMatching.first?.id
        }

        let cacheNote = notModifiedCount > 0 ? " · \(notModifiedCount) cached (304)" : ""
        statusMessage = "Synced \(watchedRepositories.count) repos\(cacheNote)"
        persistState()

        await evaluateAndDeliverNewPRAlerts(
            previousPullRequests: previousPullRequests,
            priorBaselinedRepoIDs: priorBaselinedRepoIDs
        )
    }

    /// Loads changed file statistics and unified diff patches for a selected pull request on demand.
    ///
    /// - Parameters:
    ///   - pullRequest: Pull request whose changed files should be fetched if missing or lacking diff patches.
    ///   - force: When `true`, reloads changed files even if already cached.
    public func loadChangedFilesIfNeeded(for pullRequest: PullRequest, force: Bool = false) async {
        guard !isDemoMode else { return }
        let needsFetch = pullRequest.changedFiles.isEmpty
            || pullRequest.changedFiles.allSatisfy { $0.patch == nil }
        guard force || needsFetch else { return }
        guard !loadingFilesPRIDs.contains(pullRequest.id) else { return }
        guard let account = allAccounts.first(where: { $0.id == pullRequest.accountID }),
              let token = try? accountCoordinator.token(for: account), !token.isEmpty else {
            return
        }
        loadingFilesPRIDs.insert(pullRequest.id)
        defer { loadingFilesPRIDs.remove(pullRequest.id) }
        do {
            let files = try await apiClient.fetchChangedFiles(for: pullRequest, account: account, token: token)
            if let idx = pullRequests.firstIndex(where: { $0.id == pullRequest.id }) {
                pullRequests[idx] = pullRequests[idx].withChangedFiles(files)
            }
        } catch {
            logger.error("Failed loading changed files: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Submits an in-app Quick Review (`APPROVE`, `REQUEST_CHANGES`, or `COMMENT`) against GitHub.
    ///
    /// In Demo Mode, synthesizes and appends a local review without making network requests.
    ///
    /// - Parameters:
    ///   - pullRequest: Target pull request being reviewed.
    ///   - event: Review action to submit (`approve`, `requestChanges`, or `comment`).
    ///   - body: Optional review comment markdown body.
    /// - Throws: `GitHubAPIError.missingToken` if credentials are unavailable, or a GitHub API error.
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
            pullRequests[idx] = pullRequests[idx].withReviews(pullRequests[idx].reviews + [review])
        }

        statusMessage = "\(event.displayTitle) submitted on #\(pullRequest.number)"
        persistState()
    }

    // MARK: - Saved Filters

    /// Saves the current `filterSpec` as a named filter pinned to the sidebar.
    ///
    /// - Parameter name: User-provided display name (ignored when blank after trimming).
    public func saveCurrentFilter(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        savedFilters.append(SavedFilter(name: trimmed, spec: filterSpec))
        persistState()
    }

    /// Renames an existing saved custom filter in place while preserving its ID and filter specification.
    ///
    /// - Parameters:
    ///   - filter: Saved filter entry to rename.
    ///   - newName: Replacement display name (ignored when blank after trimming).
    public func renameSavedFilter(_ filter: SavedFilter, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let index = savedFilters.firstIndex(where: { $0.id == filter.id })
        else { return }
        savedFilters[index].name = trimmed
        persistState()
    }

    /// Removes a saved custom filter.
    ///
    /// - Parameter filter: Saved filter entry to delete.
    public func deleteSavedFilter(_ filter: SavedFilter) {
        savedFilters.removeAll { $0.id == filter.id }
        persistState()
    }

    // MARK: - Approval Rules

    /// Computes live approval progress for `pullRequest` against configured ``approvalRules``
    /// and any repository branch-protection requirement.
    ///
    /// - Parameter pullRequest: Pull request to evaluate.
    /// - Returns: Evaluated ``PRApprovalProgress`` with total and per-group tallies.
    public func approvalProgress(for pullRequest: PullRequest) -> PRApprovalProgress {
        ApprovalRuleEvaluator.evaluate(pullRequest: pullRequest, rules: approvalRules)
    }

    /// Adds a new approval rule and persists state immediately.
    ///
    /// - Parameter rule: Rule to append (ignored when its trimmed name is empty).
    public func addApprovalRule(_ rule: ApprovalRule) {
        var copy = rule
        copy.name = rule.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !copy.name.isEmpty else { return }
        approvalRules.append(copy)
        persistState()
    }

    /// Updates an existing approval rule in place and persists state immediately.
    ///
    /// - Parameter rule: Updated rule matched by `id`.
    public func updateApprovalRule(_ rule: ApprovalRule) {
        var copy = rule
        copy.name = rule.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !copy.name.isEmpty,
              let index = approvalRules.firstIndex(where: { $0.id == rule.id })
        else { return }
        approvalRules[index] = copy
        persistState()
    }

    /// Deletes an approval rule and persists state immediately.
    ///
    /// - Parameter rule: Rule to remove.
    public func deleteApprovalRule(_ rule: ApprovalRule) {
        approvalRules.removeAll { $0.id == rule.id }
        persistState()
    }

    /// Resets filtering back to the two default approval queues.
    public func resetFiltersToDefault() {
        filterSpec = .default
    }

    // MARK: - Private Helpers

    /// Updates only the connection status of an account across Keychain and dotfile collections.
    private func updateAccountStatus(_ id: UUID, status: AccountConnectionStatus) {
        updateAccount(id) { $0.connectionStatus = status }
    }

    /// Applies an in-place mutation to the matching Keychain or dotfile-discovered account.
    private func updateAccount(_ id: UUID, mutate: (inout GitHubAccount) -> Void) {
        if let idx = keychainAccounts.firstIndex(where: { $0.id == id }) {
            mutate(&keychainAccounts[idx])
        } else if let idx = discoveredDotfileAccounts.firstIndex(where: { $0.id == id }) {
            mutate(&discoveredDotfileAccounts[idx])
        }
    }

    /// Records the latest `ETag` and sync timestamp on the matching watched repository.
    private func updateRepoSyncMetadata(_ repoID: UUID, etag: String?, syncedAt: Date) {
        if let idx = watchedRepositories.firstIndex(where: { $0.id == repoID }) {
            watchedRepositories[idx].lastETag = etag
            watchedRepositories[idx].lastSyncedAt = syncedAt
        }
    }
}
