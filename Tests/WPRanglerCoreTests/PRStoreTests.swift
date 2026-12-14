// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import WPRanglerCore

@Suite("PRStore End-to-End Orchestration")
@MainActor
struct PRStoreTests {
    private final class MockAPIClient: GitHubAPIClientProtocol, @unchecked Sendable {
        var userLogin = "bobby"
        var teams: [TeamMembership] = []
        var pullRequests: [PullRequest] = []
        var submittedEvents: [QuickReviewEvent] = []

        func fetchAuthenticatedUser(apiBaseURL: URL, token: String) async throws -> (user: GitHubAuthenticatedUser, rateLimit: GitHubRateLimitInfo?) {
            (GitHubAuthenticatedUser(login: userLogin), GitHubRateLimitInfo(remaining: 4990, limit: 5000))
        }

        func fetchUserTeams(account: GitHubAccount, token: String) async throws -> [TeamMembership] {
            teams
        }

        func fetchAccessibleRepositories(account: GitHubAccount, token: String) async throws -> [RemoteRepositorySummary] {
            [RemoteRepositorySummary(id: 1, owner: "core", name: "auth-svc", isPrivate: true)]
        }

        func fetchPullRequests(for repository: WatchedRepository, account: GitHubAccount, token: String) async throws -> ConditionalFetchResult<[PullRequest]> {
            .modified(value: pullRequests, etag: "W/\"fresh\"", rateLimit: GitHubRateLimitInfo(remaining: 4985, limit: 5000))
        }

        func fetchChangedFiles(for pullRequest: PullRequest, account: GitHubAccount, token: String) async throws -> [PRChangedFile] {
            [PRChangedFile(filename: "Sources/App.swift", status: "modified", additions: 10, deletions: 2)]
        }

        func submitQuickReview(for pullRequest: PullRequest, event: QuickReviewEvent, body: String, account: GitHubAccount, token: String) async throws -> PRReview {
            submittedEvents.append(event)
            return PRReview(
                id: 777,
                authorLogin: account.login,
                state: event == .approve ? .approved : .commented,
                body: body,
                submittedAt: Date()
            )
        }
    }

    @Test("Adds account, syncs PRs, and Quick Review approval updates Needs My Approval queue immediately")
    func fullStoreSyncAndQuickReview() async throws {
        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("wprangler-store-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cacheURL) }

        let tokenStore = InMemoryTokenStore()
        let coordinator = AccountCoordinator(tokenStore: tokenStore)
        let api = MockAPIClient()
        let cache = LocalCacheStore(fileURL: cacheURL)

        let store = PRStore(
            accountCoordinator: coordinator,
            apiClient: api,
            cacheStore: cache,
            loadInitialState: false
        )

        let account = try await store.addAccount(
            label: "Enterprise",
            host: "github.corp.internal",
            token: "ghp_live_mock"
        )
        #expect(account.login == "bobby")

        let repo = store.addWatchedRepository(accountID: account.id, owner: "core", name: "auth-svc")
        api.teams = [TeamMembership(accountID: account.id, organization: "core", slug: "core-sec", name: "Core Sec")]
        api.pullRequests = [
            PullRequest(
                accountID: account.id,
                repositoryID: repo.id,
                repositoryFullName: repo.fullName,
                number: 101,
                title: "Rotate keys",
                authorLogin: "elena",
                htmlURL: URL(string: "https://github.corp.internal/core/auth-svc/pull/101")!,
                requestedTeams: [RequestedTeamRef(organization: "core", slug: "core-sec")]
            )
        ]

        await store.syncAll()
        #expect(store.evaluatedQueues.needsMyApproval.count == 1)
        #expect(store.watchedRepositories[0].lastETag == "W/\"fresh\"")

        // Approve in-app via Quick Review -> immediately clears from Needs My Approval!
        try await store.submitQuickReview(for: api.pullRequests[0], event: .approve, body: "Looks solid.")
        #expect(api.submittedEvents == [.approve])
        #expect(store.evaluatedQueues.needsMyApproval.isEmpty)
    }

    @Test("Renames saved filter in place, persists change, and ignores blank names")
    func renameSavedFilterPersistsAndIgnoresBlank() throws {
        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("wprangler-rename-filter-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cacheURL) }

        let coordinator = AccountCoordinator(tokenStore: InMemoryTokenStore())
        let cache = LocalCacheStore(fileURL: cacheURL)
        let store = PRStore(
            accountCoordinator: coordinator,
            apiClient: MockAPIClient(),
            cacheStore: cache,
            loadInitialState: false
        )

        store.filterSpec = FilterSpec(queueMode: .allOpen, includedLabels: ["security"])
        store.saveCurrentFilter(named: "Securty PRs")
        #expect(store.savedFilters.count == 1)
        let original = store.savedFilters[0]

        // Blank / whitespace-only rename is ignored
        store.renameSavedFilter(original, to: "   ")
        #expect(store.savedFilters[0].name == "Securty PRs")

        // Valid rename trims whitespace, keeps ID and spec, and persists to cache
        store.renameSavedFilter(original, to: "  Security PRs  ")
        #expect(store.savedFilters.count == 1)
        #expect(store.savedFilters[0].id == original.id)
        #expect(store.savedFilters[0].spec == original.spec)
        #expect(store.savedFilters[0].name == "Security PRs")

        let reloaded = try cache.load()
        #expect(reloaded.savedFilters.first?.name == "Security PRs")
        #expect(reloaded.savedFilters.first?.id == original.id)
    }
}
