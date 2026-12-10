// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import WPRanglerCore

@Suite("New-PR Alerts, Baseline Protection & Auto-Refresh")
struct NewPRAlertTests {
    private let accountID = UUID()
    private let repoID = UUID()

    private func makeAccount() -> GitHubAccount {
        GitHubAccount(
            id: accountID,
            label: "Enterprise",
            host: "github.corp.internal",
            login: "bobby",
            source: .keychain
        )
    }

    private func makePR(
        number: Int,
        title: String = "Update auth flow",
        author: String = "elena",
        isDraft: Bool = false,
        state: PRState = .open,
        requestedReviewers: [String] = [],
        requestedTeams: [RequestedTeamRef] = [],
        body: String = ""
    ) -> PullRequest {
        PullRequest(
            accountID: accountID,
            repositoryID: repoID,
            repositoryFullName: "core/auth-svc",
            number: number,
            title: title,
            body: body,
            authorLogin: author,
            state: state,
            isDraft: isDraft,
            htmlURL: URL(string: "https://github.corp.internal/core/auth-svc/pull/\(number)")!,
            requestedReviewerLogins: requestedReviewers,
            requestedTeams: requestedTeams
        )
    }

    // MARK: - NewPRAlertDetector Unit Tests

    @Test("Suppresses alerts during a repository's initial baseline sync")
    func initialBaselineSyncEmitsZeroAlerts() {
        let detector = NewPRAlertDetector()
        let pr = makePR(number: 101, requestedReviewers: ["bobby"])

        let alerts = detector.detectNewAlerts(
            previousPullRequests: [],
            currentPullRequests: [pr],
            baselinedRepositoryIDs: [], // Repo NOT baselined yet
            accounts: [makeAccount()],
            teamMemberships: [],
            preferences: .default
        )

        #expect(alerts.isEmpty)
    }

    @Test("Detects direct review, team review, and @mention triggers while deduplicating seen PRs")
    func detectsConfiguredTriggersAndDeduplicates() {
        let detector = NewPRAlertDetector()
        let team = TeamMembership(accountID: accountID, organization: "core", slug: "core-sec", name: "Core Sec")

        let existingPR = makePR(number: 100, requestedReviewers: ["bobby"])
        let directPR = makePR(number: 101, title: "Rotate OAuth keys", requestedReviewers: ["bobby"])
        let teamPR = makePR(
            number: 102,
            title: "Rate limit GHE retries",
            requestedTeams: [RequestedTeamRef(organization: "core", slug: "core-sec")]
        )
        let mentionPR = makePR(number: 103, title: "Fix Keychain ACL", body: "cc @bobby for review")
        let unrelatedPR = makePR(number: 104, title: "Docs typo", requestedReviewers: ["sarah"])
        let ownPR = makePR(number: 105, title: "My own PR", author: "bobby", requestedReviewers: ["bobby"])

        let alerts = detector.detectNewAlerts(
            previousPullRequests: [existingPR],
            currentPullRequests: [existingPR, directPR, teamPR, mentionPR, unrelatedPR, ownPR],
            baselinedRepositoryIDs: [repoID],
            accounts: [makeAccount()],
            teamMemberships: [team],
            preferences: .default
        )

        #expect(alerts.map(\.prNumber) == [103, 102, 101])

        let directAlert = alerts.first { $0.prNumber == 101 }
        #expect(directAlert?.reasons == [.directReviewRequest])
        #expect(directAlert?.notificationTitle == "core/auth-svc #101")
        #expect(directAlert?.notificationSubtitle == "Requested your review · by @elena")
        #expect(directAlert?.notificationBody == "Rotate OAuth keys")

        let teamAlert = alerts.first { $0.prNumber == 102 }
        #expect(teamAlert?.reasons == [.teamReviewRequest])
        #expect(teamAlert?.notificationSubtitle == "Requested @core/core-sec · by @elena")

        let mentionAlert = alerts.first { $0.prNumber == 103 }
        #expect(mentionAlert?.reasons == [.mention])
        #expect(mentionAlert?.notificationSubtitle == "Mentioned you · by @elena")

        // Enabling alertOnAllNewPRs includes unrelatedPR (#104) but still skips self-authored (#105).
        var allPrefs = NotificationPreferences.default
        allPrefs.alertOnAllNewPRs = true
        let allAlerts = detector.detectNewAlerts(
            previousPullRequests: [existingPR],
            currentPullRequests: [existingPR, unrelatedPR, ownPR],
            baselinedRepositoryIDs: [repoID],
            accounts: [makeAccount()],
            teamMemberships: [team],
            preferences: allPrefs
        )
        #expect(allAlerts.map(\.prNumber) == [104])
        #expect(allAlerts.first?.reasons == [.newWatchedPR])
    }

    @Test("Respects master disable toggle and temporary snooze window")
    func muteAndSnoozeSuppressesAlerts() {
        let detector = NewPRAlertDetector()
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let newPR = makePR(number: 201, requestedReviewers: ["bobby"])

        var disabledPrefs = NotificationPreferences.default
        disabledPrefs.isEnabled = false
        #expect(
            detector.detectNewAlerts(
                previousPullRequests: [],
                currentPullRequests: [newPR],
                baselinedRepositoryIDs: [repoID],
                accounts: [makeAccount()],
                teamMemberships: [],
                preferences: disabledPrefs,
                now: now
            ).isEmpty
        )

        var activeSnooze = NotificationPreferences.default
        activeSnooze.snoozedUntil = now.addingTimeInterval(1800)
        #expect(activeSnooze.isMuted(at: now))
        #expect(
            detector.detectNewAlerts(
                previousPullRequests: [],
                currentPullRequests: [newPR],
                baselinedRepositoryIDs: [repoID],
                accounts: [makeAccount()],
                teamMemberships: [],
                preferences: activeSnooze,
                now: now
            ).isEmpty
        )

        // Once snooze expires, alerts resume cleanly.
        let afterExpiry = now.addingTimeInterval(3600)
        #expect(!activeSnooze.isMuted(at: afterExpiry))
        let resumed = detector.detectNewAlerts(
            previousPullRequests: [],
            currentPullRequests: [newPR],
            baselinedRepositoryIDs: [repoID],
            accounts: [makeAccount()],
            teamMemberships: [],
            preferences: activeSnooze,
            now: afterExpiry
        )
        #expect(resumed.count == 1)
    }

    // MARK: - PRStore End-to-End Alert Delivery & Click Routing

    private final class SequencedMockAPIClient: GitHubAPIClientProtocol, @unchecked Sendable {
        var responses: [[PullRequest]] = []
        private var fetchIndex = 0

        func fetchAuthenticatedUser(apiBaseURL: URL, token: String) async throws -> (user: GitHubAuthenticatedUser, rateLimit: GitHubRateLimitInfo?) {
            (GitHubAuthenticatedUser(login: "bobby"), GitHubRateLimitInfo(remaining: 4990, limit: 5000))
        }

        func fetchUserTeams(account: GitHubAccount, token: String) async throws -> [TeamMembership] {
            []
        }

        func fetchAccessibleRepositories(account: GitHubAccount, token: String) async throws -> [RemoteRepositorySummary] {
            []
        }

        func fetchPullRequests(for repository: WatchedRepository, account: GitHubAccount, token: String) async throws -> ConditionalFetchResult<[PullRequest]> {
            let idx = min(fetchIndex, max(0, responses.count - 1))
            fetchIndex += 1
            let prs = responses.isEmpty ? [] : responses[idx]
            return .modified(value: prs, etag: "W/\"v\(fetchIndex)\"", rateLimit: nil)
        }

        func fetchChangedFiles(for pullRequest: PullRequest, account: GitHubAccount, token: String) async throws -> [PRChangedFile] {
            []
        }

        func submitQuickReview(for pullRequest: PullRequest, event: QuickReviewEvent, body: String, account: GitHubAccount, token: String) async throws -> PRReview {
            PRReview(id: 1, authorLogin: account.login, state: .approved, body: body, submittedAt: Date())
        }
    }

    @Test("PRStore suppresses first-sync alerts, delivers new PR alert on second sync, and routes click to selection")
    @MainActor
    func storeSyncDeliversAlertsAndRoutesClick() async throws {
        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("wprangler-alert-store-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cacheURL) }

        let tokenStore = InMemoryTokenStore()
        let coordinator = AccountCoordinator(tokenStore: tokenStore)
        let api = SequencedMockAPIClient()
        let cache = LocalCacheStore(fileURL: cacheURL)
        let notifier = InMemoryPRNotificationService(initialStatus: .authorized)

        let store = PRStore(
            accountCoordinator: coordinator,
            apiClient: api,
            cacheStore: cache,
            notificationService: notifier,
            loadInitialState: false
        )

        let account = try await store.addAccount(label: "Work", host: "github.com", token: "ghp_mock")
        let repo = store.addWatchedRepository(accountID: account.id, owner: "acme", name: "ios-app")

        let initialPR = PullRequest(
            accountID: account.id,
            repositoryID: repo.id,
            repositoryFullName: repo.fullName,
            number: 50,
            title: "Existing PR before app installed",
            authorLogin: "alice",
            htmlURL: URL(string: "https://github.com/acme/ios-app/pull/50")!,
            requestedReviewerLogins: ["bobby"]
        )
        let newlyOpenedPR = PullRequest(
            accountID: account.id,
            repositoryID: repo.id,
            repositoryFullName: repo.fullName,
            number: 51,
            title: "Brand new security patch",
            authorLogin: "charlie",
            htmlURL: URL(string: "https://github.com/acme/ios-app/pull/51")!,
            requestedReviewerLogins: ["bobby"]
        )

        api.responses = [
            [initialPR],                 // Sync 1: baseline only
            [initialPR, newlyOpenedPR],  // Sync 2: #51 arrives -> alert!
            [initialPR, newlyOpenedPR]   // Sync 3: unchanged -> zero duplicate alerts
        ]

        // Sync 1: establishes baseline, emits 0 notifications
        await store.syncAll()
        #expect(store.baselinedRepositoryIDs.contains(repo.id))
        #expect(notifier.postedAlerts.isEmpty)

        // Sync 2: detects #51 and posts 1 notification
        await store.syncAll()
        #expect(notifier.postedAlerts.count == 1)
        #expect(notifier.postedAlerts.first?.prNumber == 51)
        #expect(store.recentAlerts.first?.pullRequestID == newlyOpenedPR.id)

        // Sync 3: does not re-notify on #51
        await store.syncAll()
        #expect(notifier.postedAlerts.count == 1)

        // Clicking notification activates hook and selects the PR even if filters had hidden it
        store.filterSpec.searchText = "something-unrelated"
        var focusedID: String?
        store.onFocusPullRequest = { focusedID = $0 }

        notifier.simulateNotificationClick(pullRequestID: newlyOpenedPR.id)
        try await Task.sleep(for: .milliseconds(25))

        #expect(store.selectedPRID == newlyOpenedPR.id)
        #expect(focusedID == newlyOpenedPR.id)
        #expect(store.filterSpec == .default)

        // Test notification helper works cleanly
        try await store.sendTestNotification()
        #expect(notifier.testNotificationCount == 1)
    }

    // MARK: - Background Auto-Refresh Scheduler

    @Test("PRAutoRefreshScheduler ticks on interval and stops cleanly when interval is 0")
    @MainActor
    func autoRefreshSchedulerLifecycle() async throws {
        var tickCount = 0
        let scheduler = PRAutoRefreshScheduler { _ in
            try await Task.sleep(for: .milliseconds(10))
        }

        scheduler.configure(intervalSeconds: 60) {
            tickCount += 1
        }
        #expect(scheduler.isRunning)
        #expect(scheduler.currentIntervalSeconds == 60)

        try await Task.sleep(for: .milliseconds(55))
        #expect(tickCount >= 2)

        scheduler.configure(intervalSeconds: 0) {
            tickCount += 100
        }
        #expect(!scheduler.isRunning)
        #expect(scheduler.currentIntervalSeconds == 0)

        let frozenCount = tickCount
        try await Task.sleep(for: .milliseconds(35))
        #expect(tickCount == frozenCount)
    }

    // MARK: - Menu Bar Counts & Color Tone

    @Test("MenuBarCounts formats needMe/mine/total and selects red, yellow, or normal tone")
    func menuBarCountsFormattingAndTone() {
        let urgent = MenuBarCounts(needMe: 2, mine: 1, total: 5)
        #expect(urgent.formattedLabel == "2/1/5")
        #expect(urgent.tone == .red)

        let mineWaiting = MenuBarCounts(needMe: 0, mine: 3, total: 4)
        #expect(mineWaiting.formattedLabel == "0/3/4")
        #expect(mineWaiting.tone == .yellow)

        let calm = MenuBarCounts(needMe: 0, mine: 0, total: 2)
        #expect(calm.formattedLabel == "0/0/2")
        #expect(calm.tone == .normal)
    }
}
