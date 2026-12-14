// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import WPRanglerCore

/// Thread-safe URLProtocol stub allowing deterministic offline testing of metadata REST v3 calls.
private final class MetadataStubURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

/// Reads an `URLRequest`'s HTTP body whether supplied via `httpBody` or `httpBodyStream`.
private func readRequestBody(_ request: URLRequest) -> Data {
    if let body = request.httpBody {
        return body
    }
    guard let stream = request.httpBodyStream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while stream.hasBytesAvailable {
        let count = stream.read(&buffer, maxLength: buffer.count)
        if count > 0 {
            data.append(buffer, count: count)
        } else {
            break
        }
    }
    return data
}

@Suite("PR Overview Labels & Review Requests (REST v3)", .serialized)
struct PRMetadataAPITests {
    private func makeClient() -> URLSessionGitHubAPIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MetadataStubURLProtocol.self]
        return URLSessionGitHubAPIClient(session: URLSession(configuration: config))
    }

    private func makeFixtures() -> (GitHubAccount, PullRequest) {
        let account = GitHubAccount(label: "Work", host: "github.com", login: "bobby")
        let pr = PullRequest(
            accountID: account.id,
            repositoryID: UUID(),
            repositoryFullName: "acme/payments",
            number: 412,
            title: "Tighten token validation",
            authorLogin: "elena",
            htmlURL: URL(string: "https://github.com/acme/payments/pull/412")!,
            labels: [
                PRLabel(name: "SECU Reviewed - 2", colorHex: "e99695"),
                PRLabel(name: "area: ui/ux", colorHex: "1d76db"),
            ],
            requestedReviewerLogins: ["marcus"],
            requestedTeams: [RequestedTeamRef(organization: "acme", slug: "security", name: "Security")]
        )
        return (account, pr)
    }

    @Test("Fetches and sorts repository labels via GET /repos/{owner}/{repo}/labels")
    func fetchRepositoryLabels() async throws {
        var capturedPath: String?
        var capturedQuery: String?

        MetadataStubURLProtocol.handler = { request in
            capturedPath = request.url?.path
            capturedQuery = request.url?.query
            let json = """
            [
              { "name": "security", "color": "d73a4a" },
              { "name": "Backport", "color": "0e8a16" },
              { "name": "SECU Reviewed - 2", "color": "e99695" }
            ]
            """.data(using: .utf8)!
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json)
        }

        let client = makeClient()
        let (account, pr) = makeFixtures()
        let labels = try await client.fetchRepositoryLabels(for: pr, account: account, token: "ghp_tok")

        #expect(capturedPath == "/repos/acme/payments/labels")
        #expect(capturedQuery == "per_page=100")
        #expect(labels.map(\.name) == ["Backport", "SECU Reviewed - 2", "security"])
        #expect(labels[0].colorHex == "0e8a16")
    }

    @Test("Adds labels via POST /repos/{owner}/{repo}/issues/{number}/labels")
    func addLabels() async throws {
        var capturedMethod: String?
        var capturedPath: String?
        var capturedBody: Data = Data()

        MetadataStubURLProtocol.handler = { request in
            capturedMethod = request.httpMethod
            capturedPath = request.url?.path
            capturedBody = readRequestBody(request)
            let json = """
            [
              { "name": "SECU Reviewed - 2", "color": "e99695" },
              { "name": "merge me", "color": "0e8a16" }
            ]
            """.data(using: .utf8)!
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json)
        }

        let client = makeClient()
        let (account, pr) = makeFixtures()
        let updated = try await client.addLabels([" merge me "], to: pr, account: account, token: "ghp_tok")

        #expect(capturedMethod == "POST")
        #expect(capturedPath == "/repos/acme/payments/issues/412/labels")
        let decodedBody = try JSONDecoder().decode([String: [String]].self, from: capturedBody)
        #expect(decodedBody["labels"] == ["merge me"])
        #expect(updated.map(\.name) == ["SECU Reviewed - 2", "merge me"])
    }

    @Test("Removes labels with spaces, colons, and slashes using single-pass path-segment encoding")
    func removeLabelPercentEncodesSpacesAndSlashes() async throws {
        var capturedURLs: [String] = []
        var capturedMethods: [String] = []

        MetadataStubURLProtocol.handler = { request in
            capturedMethods.append(request.httpMethod ?? "")
            capturedURLs.append(request.url?.absoluteString ?? "")
            let json = """
            [
              { "name": "remaining", "color": "6b6f78" }
            ]
            """.data(using: .utf8)!
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json)
        }

        let client = makeClient()
        let (account, pr) = makeFixtures()

        _ = try await client.removeLabel("SECU Reviewed - 2", from: pr, account: account, token: "ghp_tok")
        _ = try await client.removeLabel("area: ui/ux", from: pr, account: account, token: "ghp_tok")

        #expect(capturedMethods == ["DELETE", "DELETE"])
        #expect(capturedURLs[0] == "https://api.github.com/repos/acme/payments/issues/412/labels/SECU%20Reviewed%20-%202")
        #expect(capturedURLs[1] == "https://api.github.com/repos/acme/payments/issues/412/labels/area%3A%20ui%2Fux")
    }

    @Test("Falls back from /collaborators (HTTP 403) to /assignees when listing candidate reviewers")
    func fetchCandidateReviewersFallsBackToAssignees() async throws {
        var requestedPaths: [String] = []

        MetadataStubURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            requestedPaths.append(path)
            if path.hasSuffix("/collaborators") {
                let err = #"{"message":"Must have push access to view repository collaborators."}"#.data(using: .utf8)!
                let response = HTTPURLResponse(url: request.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!
                return (response, err)
            }
            let json = """
            [
              { "login": "zoe" },
              { "login": "alice" },
              { "login": "alice" }
            ]
            """.data(using: .utf8)!
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, json)
        }

        let client = makeClient()
        let (account, pr) = makeFixtures()
        let candidates = try await client.fetchCandidateReviewers(for: pr, account: account, token: "ghp_tok")

        #expect(requestedPaths == [
            "/repos/acme/payments/collaborators",
            "/repos/acme/payments/assignees",
        ])
        #expect(candidates == ["alice", "zoe"])
    }

    @Test("Requests and removes user & team reviewers via POST and DELETE /pulls/{number}/requested_reviewers")
    func requestAndRemoveReviewers() async throws {
        var capturedMethods: [String] = []
        var capturedBodies: [[String: [String]]] = []

        MetadataStubURLProtocol.handler = { request in
            let method = request.httpMethod ?? ""
            capturedMethods.append(method)
            let bodyData = readRequestBody(request)
            if let decoded = try? JSONDecoder().decode([String: [String]].self, from: bodyData) {
                capturedBodies.append(decoded)
            }
            if method == "POST" {
                let json = """
                {
                  "requested_reviewers": [
                    { "login": "marcus" },
                    { "login": "priya" }
                  ],
                  "requested_teams": [
                    { "slug": "security", "name": "Security" },
                    { "slug": "platform-ios", "name": "Platform iOS" }
                  ]
                }
                """.data(using: .utf8)!
                let response = HTTPURLResponse(url: request.url!, statusCode: 201, httpVersion: nil, headerFields: nil)!
                return (response, json)
            } else {
                // Simulate 204 No Content to verify local fallback removal too.
                let response = HTTPURLResponse(url: request.url!, statusCode: 204, httpVersion: nil, headerFields: nil)!
                return (response, Data())
            }
        }

        let client = makeClient()
        let (account, pr) = makeFixtures()

        let added = try await client.requestReviewers(
            logins: ["@priya"],
            teamSlugs: ["@acme/platform-ios"],
            on: pr,
            account: account,
            token: "ghp_tok"
        )
        #expect(added.reviewers == ["marcus", "priya"])
        #expect(added.teams.map(\.slug) == ["security", "platform-ios"])

        let prAfterAdd = pr.withRequestedReviewers(added.reviewers, teams: added.teams)
        let removed = try await client.removeRequestedReviewers(
            logins: ["marcus"],
            teamSlugs: ["security"],
            from: prAfterAdd,
            account: account,
            token: "ghp_tok"
        )
        #expect(removed.reviewers == ["priya"])
        #expect(removed.teams.map(\.slug) == ["platform-ios"])
        #expect(capturedMethods == ["POST", "DELETE"])
        #expect(capturedBodies[0]["reviewers"] == ["priya"])
        #expect(capturedBodies[0]["team_reviewers"] == ["platform-ios"])
        #expect(capturedBodies[1]["reviewers"] == ["marcus"])
        #expect(capturedBodies[1]["team_reviewers"] == ["security"])
    }
}

@Suite("PRStore Overview Label & Reviewer Management")
@MainActor
struct PRStoreMetadataTests {
    private final class MockMetadataAPIClient: GitHubAPIClientProtocol, @unchecked Sendable {
        var repoLabels: [PRLabel] = [
            PRLabel(name: "security", colorHex: "d73a4a"),
            PRLabel(name: "merge me", colorHex: "0e8a16"),
        ]
        var candidateLogins: [String] = ["elena", "marcus", "priya", "dependabot[bot]"]
        var addedLabelsLog: [[String]] = []
        var removedLabelsLog: [String] = []
        var requestedReviewersLog: [(logins: [String], teams: [String])] = []
        var removedReviewersLog: [(logins: [String], teams: [String])] = []

        func fetchAuthenticatedUser(apiBaseURL: URL, token: String) async throws -> (user: GitHubAuthenticatedUser, rateLimit: GitHubRateLimitInfo?) {
            (GitHubAuthenticatedUser(login: "bobby"), nil)
        }

        func fetchUserTeams(account: GitHubAccount, token: String) async throws -> [TeamMembership] {
            [TeamMembership(accountID: account.id, organization: "acme", slug: "core-ios", name: "Core iOS")]
        }

        func fetchAccessibleRepositories(account: GitHubAccount, token: String) async throws -> [RemoteRepositorySummary] { [] }

        func fetchPullRequests(for repository: WatchedRepository, account: GitHubAccount, token: String) async throws -> ConditionalFetchResult<[PullRequest]> {
            .notModified(rateLimit: nil)
        }

        func fetchChangedFiles(for pullRequest: PullRequest, account: GitHubAccount, token: String) async throws -> [PRChangedFile] { [] }

        func submitQuickReview(for pullRequest: PullRequest, event: QuickReviewEvent, body: String, account: GitHubAccount, token: String) async throws -> PRReview {
            PRReview(id: 1, authorLogin: account.login, state: .commented, body: body, submittedAt: Date())
        }

        func fetchRepositoryLabels(for pullRequest: PullRequest, account: GitHubAccount, token: String) async throws -> [PRLabel] {
            repoLabels
        }

        func addLabels(_ labelNames: [String], to pullRequest: PullRequest, account: GitHubAccount, token: String) async throws -> [PRLabel] {
            addedLabelsLog.append(labelNames)
            var next = pullRequest.labels
            for name in labelNames where !next.contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                next.append(PRLabel(name: name, colorHex: "0e8a16"))
            }
            return next
        }

        func removeLabel(_ labelName: String, from pullRequest: PullRequest, account: GitHubAccount, token: String) async throws -> [PRLabel] {
            removedLabelsLog.append(labelName)
            return pullRequest.labels.filter { $0.name.caseInsensitiveCompare(labelName) != .orderedSame }
        }

        func fetchCandidateReviewers(for pullRequest: PullRequest, account: GitHubAccount, token: String) async throws -> [String] {
            candidateLogins
        }

        func requestReviewers(logins: [String], teamSlugs: [String], on pullRequest: PullRequest, account: GitHubAccount, token: String) async throws -> (reviewers: [String], teams: [RequestedTeamRef]) {
            requestedReviewersLog.append((logins, teamSlugs))
            var nextReviewers = pullRequest.requestedReviewerLogins
            for login in logins where !nextReviewers.contains(where: { $0.caseInsensitiveCompare(login) == .orderedSame }) {
                nextReviewers.append(login)
            }
            var nextTeams = pullRequest.requestedTeams
            for slug in teamSlugs where !nextTeams.contains(where: { $0.slug.caseInsensitiveCompare(slug) == .orderedSame }) {
                nextTeams.append(RequestedTeamRef(organization: "acme", slug: slug))
            }
            return (nextReviewers, nextTeams)
        }

        func removeRequestedReviewers(logins: [String], teamSlugs: [String], from pullRequest: PullRequest, account: GitHubAccount, token: String) async throws -> (reviewers: [String], teams: [RequestedTeamRef]) {
            removedReviewersLog.append((logins, teamSlugs))
            let dropLogins = Set(logins.map { $0.lowercased() })
            let dropTeams = Set(teamSlugs.map { $0.lowercased() })
            return (
                pullRequest.requestedReviewerLogins.filter { !dropLogins.contains($0.lowercased()) },
                pullRequest.requestedTeams.filter { !dropTeams.contains($0.slug.lowercased()) }
            )
        }
    }

    @Test("Manages labels and reviewers in Demo Mode without network access")
    func demoModeLabelsAndReviewers() async throws {
        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("wprangler-demo-meta-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cacheURL) }

        let store = PRStore(
            accountCoordinator: AccountCoordinator(tokenStore: InMemoryTokenStore()),
            apiClient: MockMetadataAPIClient(),
            cacheStore: LocalCacheStore(fileURL: cacheURL),
            loadInitialState: false
        )
        store.loadSampleDemoData()
        let firstPR = try #require(store.pullRequests.first)

        await store.loadRepositoryLabelsIfNeeded(for: firstPR)
        #expect(!store.availableLabels(for: firstPR).isEmpty)

        // Add & remove custom label
        try await store.addLabel("ready-to-ship", to: firstPR)
        let afterAddLabel = try #require(store.pullRequests.first(where: { $0.id == firstPR.id }))
        #expect(afterAddLabel.labels.contains(where: { $0.name == "ready-to-ship" }))

        try await store.removeLabel("ready-to-ship", from: afterAddLabel)
        let afterRemoveLabel = try #require(store.pullRequests.first(where: { $0.id == firstPR.id }))
        #expect(!afterRemoveLabel.labels.contains(where: { $0.name == "ready-to-ship" }))

        // Candidate reviewers exclude the PR author and bots
        await store.loadCandidateReviewersIfNeeded(for: afterRemoveLabel)
        let candidates = store.candidateReviewers(for: afterRemoveLabel)
        #expect(!candidates.isEmpty)
        #expect(!candidates.contains { $0.caseInsensitiveCompare(afterRemoveLabel.authorLogin) == .orderedSame })
        #expect(!candidates.contains { $0.lowercased().hasSuffix("[bot]") })

        // Request & remove individual and team reviewers
        try await store.requestReviewer(login: "@taylor", on: afterRemoveLabel)
        let afterReqUser = try #require(store.pullRequests.first(where: { $0.id == firstPR.id }))
        #expect(afterReqUser.requestedReviewerLogins.contains("taylor"))

        try await store.requestTeamReview(teamSlug: "@acme/release-ops", on: afterReqUser)
        let afterReqTeam = try #require(store.pullRequests.first(where: { $0.id == firstPR.id }))
        #expect(afterReqTeam.requestedTeams.contains(where: { $0.slug == "release-ops" }))

        try await store.removeRequestedReviewer(login: "taylor", from: afterReqTeam)
        let afterRemUser = try #require(store.pullRequests.first(where: { $0.id == firstPR.id }))
        #expect(!afterRemUser.requestedReviewerLogins.contains("taylor"))

        try await store.removeRequestedTeam(teamSlug: "release-ops", from: afterRemUser)
        let afterRemTeam = try #require(store.pullRequests.first(where: { $0.id == firstPR.id }))
        #expect(!afterRemTeam.requestedTeams.contains(where: { $0.slug == "release-ops" }))
    }

    @Test("Delegates label & reviewer mutations to GitHubAPIClient, excludes PR author/bots, and updates queues")
    func liveStoreLabelsAndReviewersUpdateQueues() async throws {
        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("wprangler-live-meta-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cacheURL) }

        let api = MockMetadataAPIClient()
        let store = PRStore(
            accountCoordinator: AccountCoordinator(tokenStore: InMemoryTokenStore()),
            apiClient: api,
            cacheStore: LocalCacheStore(fileURL: cacheURL),
            loadInitialState: false
        )

        let account = try await store.addAccount(label: "Work", host: "github.com", token: "ghp_live")
        let repo = store.addWatchedRepository(accountID: account.id, owner: "acme", name: "payments")
        let pr = PullRequest(
            accountID: account.id,
            repositoryID: repo.id,
            repositoryFullName: repo.fullName,
            number: 88,
            title: "Add idempotency key",
            authorLogin: "elena",
            htmlURL: URL(string: "https://github.com/acme/payments/pull/88")!
        )
        store.pullRequests = [pr]
        #expect(store.evaluatedQueues.needsMyApproval.isEmpty)

        // Fetch labels + candidates
        await store.loadRepositoryLabelsIfNeeded(for: pr)
        await store.loadCandidateReviewersIfNeeded(for: pr)
        #expect(store.availableLabels(for: pr).map(\.name) == ["merge me", "security"])
        // Author ("elena") and bot ("dependabot[bot]") must be filtered out
        #expect(store.candidateReviewers(for: pr) == ["marcus", "priya"])

        // Add & remove label via API
        try await store.addLabel("merge me", to: pr)
        #expect(api.addedLabelsLog == [["merge me"]])
        #expect(store.pullRequests[0].labels.map(\.name) == ["merge me"])

        try await store.removeLabel("merge me", from: store.pullRequests[0])
        #expect(api.removedLabelsLog == ["merge me"])
        #expect(store.pullRequests[0].labels.isEmpty)

        // Requesting viewer ("bobby") immediately puts PR into Needs My Approval; removing clears it
        try await store.requestReviewer(login: "bobby", on: store.pullRequests[0])
        #expect(store.evaluatedQueues.needsMyApproval.count == 1)

        try await store.removeRequestedReviewer(login: "bobby", from: store.pullRequests[0])
        #expect(store.evaluatedQueues.needsMyApproval.isEmpty)
        #expect(api.requestedReviewersLog.count == 1)
        #expect(api.removedReviewersLog.count == 1)
    }
}
