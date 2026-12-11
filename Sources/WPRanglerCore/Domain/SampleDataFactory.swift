// SPDX-License-Identifier: MIT

import Foundation

/// Generates realistic multi-account sample data matching the wPRangler Concept Paper
/// for SwiftUI Previews and optional Demo Mode exploration before adding a live token.
public enum SampleDataFactory {
    /// Complete in-memory dataset used to populate SwiftUI previews and Demo Mode.
    public struct SampleBundle: Sendable {
        /// Sample GitHub Enterprise and personal `github.com` accounts.
        public let accounts: [GitHubAccount]
        /// Sample watched repositories across the demo accounts.
        public let repositories: [WatchedRepository]
        /// Sample organization team memberships backing team-request matching.
        public let teams: [TeamMembership]
        /// Sample pull requests covering both *Needs My Approval* and *My PRs Waiting* queues.
        public let pullRequests: [PullRequest]
        /// Sample inline review threads (resolved and unresolved) and conversation comments keyed by PR ID.
        public let commentThreadsByPRID: [String: [PRCommentThread]]
        /// Sample full head-revision file contents keyed by `PRStore.fileContentCacheKey` for expanded diff context.
        public let fileContentsByKey: [String: String]
    }

    /// Builds a deterministic multi-account demo dataset anchored around `now`.
    ///
    /// - Parameter now: Reference timestamp from which sample PR creation and update dates are offset.
    /// - Returns: A ``SampleBundle`` containing 2 accounts, 4 repositories, 4 teams, and 8 pull requests.
    public static func makeDemoBundle(now: Date = Date()) -> SampleBundle {
        let corpID = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
        let personalID = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!

        let corpAccount = GitHubAccount(
            id: corpID,
            label: "Enterprise Corp",
            host: "github.corp.internal",
            login: "bobby",
            source: .keychain,
            isEnabled: true,
            connectionStatus: .connected,
            rateLimitRemaining: 4812,
            rateLimitLimit: 5000
        )

        let personalAccount = GitHubAccount(
            id: personalID,
            label: "Personal GitHub",
            host: "github.com",
            login: "bobby-dev",
            source: .keychain,
            isEnabled: true,
            connectionStatus: .connected,
            rateLimitRemaining: 4960,
            rateLimitLimit: 5000
        )

        let authRepo = WatchedRepository(
            id: UUID(uuidString: "AAAA0001-0000-4000-8000-000000000001")!,
            accountID: corpID,
            owner: "core",
            name: "auth-svc",
            lastSyncedAt: now.addingTimeInterval(-60)
        )
        let apiRepo = WatchedRepository(
            id: UUID(uuidString: "AAAA0002-0000-4000-8000-000000000002")!,
            accountID: corpID,
            owner: "platform",
            name: "api-gw",
            lastSyncedAt: now.addingTimeInterval(-60)
        )
        let iosRepo = WatchedRepository(
            id: UUID(uuidString: "AAAA0003-0000-4000-8000-000000000003")!,
            accountID: corpID,
            owner: "mobile",
            name: "ios-shell",
            lastSyncedAt: now.addingTimeInterval(-60)
        )
        let wprRepo = WatchedRepository(
            id: UUID(uuidString: "AAAA0004-0000-4000-8000-000000000004")!,
            accountID: personalID,
            owner: "bobby-dev",
            name: "wPRangler",
            lastSyncedAt: now.addingTimeInterval(-60)
        )

        let teams: [TeamMembership] = [
            TeamMembership(accountID: corpID, organization: "core", slug: "core-security", name: "Core Security"),
            TeamMembership(accountID: corpID, organization: "platform", slug: "platform-eng", name: "Platform Engineering"),
            TeamMembership(accountID: corpID, organization: "mobile", slug: "apple-clients", name: "Apple Clients"),
            TeamMembership(accountID: personalID, organization: "bobby-dev", slug: "maintainers", name: "Maintainers")
        ]

        let prs: [PullRequest] = [
            // Default Queue 1: PRs Needing My Approval
            PullRequest(
                accountID: corpID,
                repositoryID: authRepo.id,
                repositoryFullName: authRepo.fullName,
                number: 1482,
                title: "Rotate OAuth signing keys without downtime",
                body: "Introduces a dual-key JWKS verification window (24h overlap) so signing keys rotate cleanly across active enterprise sessions without invalidating in-flight tokens.",
                authorLogin: "elena",
                headBranch: "feat/key-rotation",
                baseBranch: "main",
                headSHA: "a1b2c3d4",
                htmlURL: URL(string: "https://github.corp.internal/core/auth-svc/pull/1482")!,
                labels: [PRLabel(name: "security", colorHex: "B03B30"), PRLabel(name: "high-priority", colorHex: "C44A08")],
                requestedReviewerLogins: ["bobby"],
                requestedTeams: [RequestedTeamRef(organization: "core", slug: "core-security", name: "Core Security")],
                reviews: [],
                commentBodies: ["cc @bobby please double check the JWKS overlap window."],
                checkRuns: [
                    PRCheckRun(id: 1, name: "unit-tests", status: "completed", conclusion: "success"),
                    PRCheckRun(id: 2, name: "swift-lint", status: "completed", conclusion: "success"),
                    PRCheckRun(id: 3, name: "sec-scan", status: "completed", conclusion: "success"),
                    PRCheckRun(id: 4, name: "release-build", status: "completed", conclusion: "success")
                ],
                changedFiles: [
                    PRChangedFile(
                        filename: "Sources/AuthService/JWKSKeyRing.swift",
                        status: "modified",
                        additions: 9,
                        deletions: 2,
                        patch: """
                        @@ -8,9 +8,16 @@ public struct JWKSKeyRing: Sendable {
                             public let activeKeyID: String
                             public let signingSecret: Data
                             public let rotatedAt: Date
                        +    public let previousKeyID: String?
                        +    public let overlapLeewaySeconds: TimeInterval
                         
                             public init(activeKeyID: String, signingSecret: Data, rotatedAt: Date = Date()) {
                                 self.activeKeyID = activeKeyID
                                 self.signingSecret = signingSecret
                                 self.rotatedAt = rotatedAt
                        +        self.previousKeyID = nil
                        +        self.overlapLeewaySeconds = 60
                             }
                         
                             public func accepts(keyID: String, at now: Date = Date()) -> Bool {
                        -        return keyID == activeKeyID
                        +        if keyID == activeKeyID { return true }
                        +        guard let previousKeyID else { return false }
                        +        let elapsed = now.timeIntervalSince(rotatedAt)
                        +        return keyID == previousKeyID && elapsed <= overlapLeewaySeconds
                             }
                         }
                        """
                    ),
                    PRChangedFile(
                        filename: "Tests/AuthServiceTests/KeyRotationTests.swift",
                        status: "added",
                        additions: 14,
                        deletions: 0,
                        patch: """
                        @@ -0,0 +1,14 @@
                        +import Foundation
                        +import Testing
                        +@testable import AuthService
                        +
                        +@Suite("JWKS Key Rotation")
                        +struct KeyRotationTests {
                        +    @Test("Accepts previous signing key during overlap window")
                        +    func acceptsPreviousKeyWithinOverlap() {
                        +        let now = Date()
                        +        let ring = JWKSKeyRing(activeKeyID: "kid-2", signingSecret: Data(), rotatedAt: now)
                        +        #expect(ring.accepts(keyID: "kid-2", at: now))
                        +        #expect(ring.overlapLeewaySeconds == 60)
                        +    }
                        +}
                        """
                    ),
                    PRChangedFile(
                        filename: "Sources/AuthService/AuthConfig.swift",
                        status: "modified",
                        additions: 2,
                        deletions: 1,
                        patch: """
                        @@ -3,6 +3,7 @@ import Foundation
                         public struct AuthConfig: Sendable {
                             public let issuer: String
                        -    public let jwksCacheTTL: TimeInterval = 300
                        +    public let jwksCacheTTL: TimeInterval = 60
                        +    public let allowDualKeyOverlap: Bool = true
                         }
                        """
                    )
                ],
                additions: 25,
                deletions: 3,
                changedFileCount: 3,
                createdAt: now.addingTimeInterval(-14_400),
                updatedAt: now.addingTimeInterval(-7_200)
            ),
            PullRequest(
                accountID: corpID,
                repositoryID: apiRepo.id,
                repositoryFullName: apiRepo.fullName,
                number: 1479,
                title: "Backoff retry policy for GHE secondary limits",
                body: "Adds jittered exponential backoff respecting Retry-After headers on enterprise GitHub mirrors.",
                authorLogin: "marcus",
                headBranch: "fix/ghe-backoff",
                baseBranch: "main",
                headSHA: "e5f6g7h8",
                htmlURL: URL(string: "https://github.corp.internal/platform/api-gw/pull/1479")!,
                labels: [PRLabel(name: "backend", colorHex: "0B7389")],
                requestedReviewerLogins: [],
                requestedTeams: [RequestedTeamRef(organization: "platform", slug: "platform-eng", name: "Platform Engineering")],
                checkRuns: [
                    PRCheckRun(id: 5, name: "unit-tests", status: "completed", conclusion: "success"),
                    PRCheckRun(id: 6, name: "integration-ghe", status: "in_progress", conclusion: nil)
                ],
                additions: 88,
                deletions: 19,
                changedFileCount: 4,
                createdAt: now.addingTimeInterval(-28_800),
                updatedAt: now.addingTimeInterval(-18_000)
            ),
            PullRequest(
                accountID: corpID,
                repositoryID: iosRepo.id,
                repositoryFullName: iosRepo.fullName,
                number: 892,
                title: "Enforce WhenUnlockedThisDeviceOnly Keychain ACL",
                body: "Tightens token storage accessibility attributes per enterprise MDM baseline. @bobby could you verify migration behavior on iPadOS?",
                authorLogin: "priya",
                headBranch: "sec/keychain-acl",
                baseBranch: "main",
                headSHA: "99aa11bb",
                htmlURL: URL(string: "https://github.corp.internal/mobile/ios-shell/pull/892")!,
                labels: [PRLabel(name: "security", colorHex: "B03B30")],
                requestedReviewerLogins: [],
                requestedTeams: [],
                checkRuns: [
                    PRCheckRun(id: 7, name: "ios-unit-tests", status: "completed", conclusion: "failure"),
                    PRCheckRun(id: 8, name: "swift-lint", status: "completed", conclusion: "success")
                ],
                additions: 51,
                deletions: 12,
                changedFileCount: 3,
                createdAt: now.addingTimeInterval(-90_000),
                updatedAt: now.addingTimeInterval(-86_400)
            ),
            PullRequest(
                accountID: corpID,
                repositoryID: authRepo.id,
                repositoryFullName: authRepo.fullName,
                number: 1471,
                title: "Consolidate token refresh telemetry spans",
                body: "Normalizes OSLog privacy redaction across auth refresh paths.",
                authorLogin: "devon",
                headBranch: "ops/telemetry-spans",
                baseBranch: "main",
                headSHA: "12345678",
                htmlURL: URL(string: "https://github.corp.internal/core/auth-svc/pull/1471")!,
                labels: [PRLabel(name: "ops", colorHex: "4A4D55")],
                requestedReviewerLogins: ["bobby"],
                requestedTeams: [],
                checkRuns: [
                    PRCheckRun(id: 9, name: "unit-tests", status: "completed", conclusion: "success"),
                    PRCheckRun(id: 10, name: "sec-scan", status: "completed", conclusion: "success")
                ],
                additions: 64,
                deletions: 41,
                changedFileCount: 5,
                createdAt: now.addingTimeInterval(-190_000),
                updatedAt: now.addingTimeInterval(-172_800)
            ),
            PullRequest(
                accountID: corpID,
                repositoryID: apiRepo.id,
                repositoryFullName: apiRepo.fullName,
                number: 1468,
                title: "Guard empty team slug responses on GHE 3.12",
                body: "Handles nil organization blocks returned by older GitHub Enterprise endpoints.",
                authorLogin: "hana",
                headBranch: "fix/ghe-team-slugs",
                baseBranch: "main",
                headSHA: "87654321",
                htmlURL: URL(string: "https://github.corp.internal/platform/api-gw/pull/1468")!,
                labels: [PRLabel(name: "bug", colorHex: "B03B30")],
                requestedReviewerLogins: [],
                requestedTeams: [RequestedTeamRef(organization: "core", slug: "core-security", name: "Core Security")],
                checkRuns: [
                    PRCheckRun(id: 11, name: "unit-tests", status: "completed", conclusion: "success")
                ],
                additions: 39,
                deletions: 7,
                changedFileCount: 2,
                createdAt: now.addingTimeInterval(-200_000),
                updatedAt: now.addingTimeInterval(-180_000)
            ),

            // Default Queue 2: My PRs Waiting for Approval
            PullRequest(
                accountID: personalID,
                repositoryID: wprRepo.id,
                repositoryFullName: wprRepo.fullName,
                number: 1490,
                title: "Pure SwiftUI dual-queue PR table and grid view",
                body: "Adds List/Grid format toggle, Apple sidebar.left toggle, and independent open-by-default disclosure triangles.",
                authorLogin: "bobby-dev",
                headBranch: "feat/dual-queue-grid",
                baseBranch: "main",
                headSHA: "cafebabe",
                htmlURL: URL(string: "https://github.com/bobby-dev/wPRangler/pull/1490")!,
                labels: [PRLabel(name: "ui", colorHex: "5B3FC4")],
                requestedReviewerLogins: ["elena", "sam"],
                reviews: [
                    PRReview(id: 501, authorLogin: "elena", state: .approved, body: "Looks crisp!", submittedAt: now.addingTimeInterval(-3_600))
                ],
                checkRuns: [
                    PRCheckRun(id: 12, name: "macos-build", status: "completed", conclusion: "success"),
                    PRCheckRun(id: 13, name: "ios-build", status: "completed", conclusion: "success"),
                    PRCheckRun(id: 14, name: "swift-test", status: "completed", conclusion: "success")
                ],
                additions: 412,
                deletions: 68,
                changedFileCount: 11,
                createdAt: now.addingTimeInterval(-10_800),
                updatedAt: now.addingTimeInterval(-2_700)
            ),
            PullRequest(
                accountID: corpID,
                repositoryID: apiRepo.id,
                repositoryFullName: apiRepo.fullName,
                number: 887,
                title: "Add ETag conditional polling to URLSession client",
                body: "Caches ETag headers per repository so unchanged polls return HTTP 304 at zero rate-limit cost.",
                authorLogin: "bobby",
                headBranch: "fix/etag-cache",
                baseBranch: "main",
                headSHA: "deadbeef",
                htmlURL: URL(string: "https://github.corp.internal/platform/api-gw/pull/887")!,
                labels: [PRLabel(name: "perf", colorHex: "0B7389")],
                requestedReviewerLogins: ["marcus"],
                reviews: [
                    PRReview(id: 502, authorLogin: "marcus", state: .changesRequested, body: "Please add a 304 unit test.", submittedAt: now.addingTimeInterval(-43_200))
                ],
                checkRuns: [
                    PRCheckRun(id: 15, name: "unit-tests", status: "completed", conclusion: "success")
                ],
                additions: 124,
                deletions: 22,
                changedFileCount: 4,
                createdAt: now.addingTimeInterval(-110_000),
                updatedAt: now.addingTimeInterval(-86_400)
            ),
            PullRequest(
                accountID: personalID,
                repositoryID: wprRepo.id,
                repositoryFullName: wprRepo.fullName,
                number: 1465,
                title: "Parse ~/.config/gh/hosts.yml without YAML library",
                body: "Zero-dependency pure-Swift line parser for opt-in macOS home-directory credential discovery.",
                authorLogin: "bobby-dev",
                headBranch: "feat/home-scan",
                baseBranch: "main",
                headSHA: "f00dbabe",
                htmlURL: URL(string: "https://github.com/bobby-dev/wPRangler/pull/1465")!,
                labels: [PRLabel(name: "auth", colorHex: "5B3FC4")],
                requestedReviewerLogins: ["priya"],
                reviews: [],
                checkRuns: [
                    PRCheckRun(id: 16, name: "swift-test", status: "completed", conclusion: "success")
                ],
                additions: 196,
                deletions: 4,
                changedFileCount: 3,
                createdAt: now.addingTimeInterval(-270_000),
                updatedAt: now.addingTimeInterval(-259_200)
            )
        ]

        var sampleThreads: [String: [PRCommentThread]] = [:]
        var sampleFileContents: [String: String] = [:]
        if let firstPR = prs.first {
            sampleThreads[firstPR.id] = [
                PRCommentThread(
                    id: "demo-thread-unresolved-1",
                    kind: .reviewThread,
                    path: "Sources/AuthService/JWKSKeyRing.swift",
                    line: 25,
                    diffSide: .right,
                    isResolved: false,
                    isOutdated: false,
                    supportsResolutionToggle: true,
                    comments: [
                        PRCommentItem(
                            id: "demo-c-1",
                            authorLogin: "marcus",
                            body: "Should we enforce a minimum 30-second leeway before invalidating the previous signing key so in-flight requests don't flake?",
                            createdAt: now.addingTimeInterval(-3_200)
                        ),
                        PRCommentItem(
                            id: "demo-c-2",
                            authorLogin: "elena",
                            body: "Good catch — I added a 60s overlap window in the latest commit. Mind double-checking `overlapLeewaySeconds`?",
                            createdAt: now.addingTimeInterval(-1_400)
                        )
                    ]
                ),
                PRCommentThread(
                    id: "demo-thread-resolved-1",
                    kind: .reviewThread,
                    path: "Tests/AuthServiceTests/KeyRotationTests.swift",
                    line: 12,
                    diffSide: .right,
                    isResolved: true,
                    isOutdated: false,
                    supportsResolutionToggle: true,
                    comments: [
                        PRCommentItem(
                            id: "demo-c-3",
                            authorLogin: "priya",
                            body: "Nit: please assert the default `overlapLeewaySeconds` explicitly here.",
                            createdAt: now.addingTimeInterval(-5_800)
                        ),
                        PRCommentItem(
                            id: "demo-c-4",
                            authorLogin: "elena",
                            body: "Done — added `#expect(ring.overlapLeewaySeconds == 60)` in commit `a1b2c3d`.",
                            createdAt: now.addingTimeInterval(-4_900)
                        )
                    ]
                ),
                PRCommentThread(
                    id: "demo-conv-1",
                    kind: .conversation,
                    comments: [
                        PRCommentItem(
                            id: "demo-c-5",
                            authorLogin: "elena",
                            body: "Ready for final security review @bobby — staging rotation verified clean.",
                            createdAt: now.addingTimeInterval(-6_000)
                        )
                    ]
                )
            ]

            let jwksKey = PRStore.fileContentCacheKey(
                pullRequestID: firstPR.id,
                ref: firstPR.headSHA,
                path: "Sources/AuthService/JWKSKeyRing.swift"
            )
            sampleFileContents[jwksKey] = """
            // SPDX-License-Identifier: MIT

            import Foundation

            /// Manages active and recently rotated OAuth JWKS signing keys.
            /// Supports zero-downtime key rollover across distributed sessions.
            public struct JWKSKeyRing: Sendable {
                public let activeKeyID: String
                public let signingSecret: Data
                public let rotatedAt: Date
                public let previousKeyID: String?
                public let overlapLeewaySeconds: TimeInterval

                public init(activeKeyID: String, signingSecret: Data, rotatedAt: Date = Date()) {
                    self.activeKeyID = activeKeyID
                    self.signingSecret = signingSecret
                    self.rotatedAt = rotatedAt
                    self.previousKeyID = nil
                    self.overlapLeewaySeconds = 60
                }

                public func accepts(keyID: String, at now: Date = Date()) -> Bool {
                    if keyID == activeKeyID { return true }
                    guard let previousKeyID else { return false }
                    let elapsed = now.timeIntervalSince(rotatedAt)
                    return keyID == previousKeyID && elapsed <= overlapLeewaySeconds
                }
            }
            """
        }

        return SampleBundle(
            accounts: [corpAccount, personalAccount],
            repositories: [authRepo, apiRepo, iosRepo, wprRepo],
            teams: teams,
            pullRequests: prs,
            commentThreadsByPRID: sampleThreads,
            fileContentsByKey: sampleFileContents
        )
    }
}
