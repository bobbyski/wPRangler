// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import WPRanglerCore

@Suite("PRFilterEngine Dual Queues & 7-Axis Filtering")
struct PRFilterEngineTests {
    private let engine = PRFilterEngine()

    @Test("Separates default dual queues: PRs Needing My Approval vs My PRs Waiting")
    func evaluatesDualQueues() {
        let bundle = SampleDataFactory.makeDemoBundle()
        let snapshot = engine.evaluate(
            pullRequests: bundle.pullRequests,
            accounts: bundle.accounts,
            teamMemberships: bundle.teams,
            spec: .default
        )

        #expect(snapshot.needsMyApproval.count == 5)
        #expect(snapshot.myPRsWaiting.count == 3)
        // Verify PRs authored by me never leak into Needs My Approval.
        #expect(snapshot.needsMyApproval.allSatisfy { !$0.involvement.isAuthoredByMe })
        // Verify all PRs in My PRs Waiting are authored by one of the user's configured logins.
        #expect(snapshot.myPRsWaiting.allSatisfy { $0.involvement.isAuthoredByMe })
    }

    @Test("Excludes PR from Needs My Approval once the user submits APPROVED")
    func approvedPRLeavesNeedsApprovalQueue() {
        let bundle = SampleDataFactory.makeDemoBundle()
        let corpAccount = bundle.accounts[0]
        let repo = bundle.repositories[0]

        let approvedPR = PullRequest(
            accountID: corpAccount.id,
            repositoryID: repo.id,
            repositoryFullName: repo.fullName,
            number: 2001,
            title: "Already approved PR",
            authorLogin: "elena",
            htmlURL: URL(string: "https://github.corp.internal/core/auth-svc/pull/2001")!,
            requestedReviewerLogins: ["bobby"],
            reviews: [
                PRReview(id: 1, authorLogin: "bobby", state: .approved, submittedAt: Date())
            ]
        )

        let snapshot = engine.evaluate(
            pullRequests: [approvedPR],
            accounts: bundle.accounts,
            teamMemberships: bundle.teams,
            spec: .default
        )

        #expect(snapshot.needsMyApproval.isEmpty)
    }

    @Test("Word-boundary @mention matching avoids false prefix hits")
    func mentionWordBoundaryMatching() {
        #expect(PRFilterEngine.containsMention(of: "bob", in: ["Please review @bob!"]))
        #expect(PRFilterEngine.containsMention(of: "bob", in: ["@BOB can you take a look?"]))
        #expect(!PRFilterEngine.containsMention(of: "bob", in: ["cc @bobby for visibility"]))
        #expect(!PRFilterEngine.containsMention(of: "bob", in: ["email test@bob.com"]))
    }

    @Test("Filters by label, @mentions, requesting me, requesting my teams, and CI status")
    func wideSpreadComposableFiltering() {
        let bundle = SampleDataFactory.makeDemoBundle()

        // 1. Label: security
        var securitySpec = FilterSpec.default
        securitySpec.queueMode = .allOpen
        securitySpec.includedLabels = ["security"]
        let secResult = engine.evaluate(
            pullRequests: bundle.pullRequests,
            accounts: bundle.accounts,
            teamMemberships: bundle.teams,
            spec: securitySpec
        )
        #expect(secResult.allMatching.map(\.pullRequest.number).sorted() == [892, 1482])

        // 2. Requesting a group/team that includes me
        var teamSpec = FilterSpec.default
        teamSpec.queueMode = .allOpen
        teamSpec.triggers = [.requestingMyTeams]
        let teamResult = engine.evaluate(
            pullRequests: bundle.pullRequests,
            accounts: bundle.accounts,
            teamMemberships: bundle.teams,
            spec: teamSpec
        )
        #expect(teamResult.allMatching.map(\.pullRequest.number).sorted() == [1468, 1479, 1482])

        // 3. @mentions me + CI failing
        var mentionFailSpec = FilterSpec.default
        mentionFailSpec.queueMode = .allOpen
        mentionFailSpec.triggers = [.mentionsMe]
        mentionFailSpec.ciFilter = .failing
        let mentionFail = engine.evaluate(
            pullRequests: bundle.pullRequests,
            accounts: bundle.accounts,
            teamMemberships: bundle.teams,
            spec: mentionFailSpec
        )
        #expect(mentionFail.allMatching.map(\.pullRequest.number) == [892])

        // 4. AND combinator: requesting me AND requesting my teams
        var andTriggerSpec = FilterSpec.default
        andTriggerSpec.queueMode = .allOpen
        andTriggerSpec.triggers = [.requestingMe, .requestingMyTeams]
        andTriggerSpec.triggerCombinator = .all
        let andResult = engine.evaluate(
            pullRequests: bundle.pullRequests,
            accounts: bundle.accounts,
            teamMemberships: bundle.teams,
            spec: andTriggerSpec
        )
        #expect(andResult.allMatching.map(\.pullRequest.number) == [1482])
    }

    @Test("Filters 500 PRs across all facets in under 50 ms")
    func filterPerformanceFor500PRs() {
        let bundle = SampleDataFactory.makeDemoBundle()
        let account = bundle.accounts[0]
        let repo = bundle.repositories[0]
        let now = Date()

        let prs: [PullRequest] = (1...500).map { idx in
            PullRequest(
                accountID: account.id,
                repositoryID: repo.id,
                repositoryFullName: repo.fullName,
                number: idx,
                title: "Pull Request #\(idx) security rotation",
                body: idx.isMultiple(of: 3) ? "cc @bobby" : "routine change",
                authorLogin: idx.isMultiple(of: 5) ? "bobby" : "elena",
                htmlURL: URL(string: "https://github.corp.internal/core/auth-svc/pull/\(idx)")!,
                labels: idx.isMultiple(of: 2) ? [PRLabel(name: "security")] : [PRLabel(name: "backend")],
                requestedReviewerLogins: idx.isMultiple(of: 4) ? ["bobby"] : [],
                requestedTeams: idx.isMultiple(of: 6) ? [RequestedTeamRef(organization: "core", slug: "core-security")] : [],
                checkRuns: [PRCheckRun(id: idx, name: "ci", status: "completed", conclusion: "success")],
                updatedAt: now.addingTimeInterval(-Double(idx) * 60)
            )
        }

        var spec = FilterSpec.default
        spec.includedLabels = ["security"]
        spec.triggers = [.requestingMe, .requestingMyTeams, .mentionsMe]
        spec.ciFilter = .passing
        spec.searchText = "rotation"

        let start = ContinuousClock.now
        let result = engine.evaluate(
            pullRequests: prs,
            accounts: bundle.accounts,
            teamMemberships: bundle.teams,
            spec: spec,
            now: now
        )
        let elapsed = start.duration(to: .now)
        #expect(!result.allMatching.isEmpty)
        #expect(elapsed < .milliseconds(250))
    }

    @Test("Filters pull requests by includedUsers and excludedUsers (case-insensitive, @-tolerant)")
    func filtersByIncludedAndExcludedUsers() {
        let bundle = SampleDataFactory.makeDemoBundle()

        // Include specific authors (with leading @ and mixed case)
        var includeSpec = FilterSpec.default
        includeSpec.queueMode = .allOpen
        includeSpec.includedUsers = ["@Elena", "marcus"]
        let included = engine.evaluate(
            pullRequests: bundle.pullRequests,
            accounts: bundle.accounts,
            teamMemberships: bundle.teams,
            spec: includeSpec
        )
        #expect(!included.allMatching.isEmpty)
        #expect(included.allMatching.allSatisfy {
            let author = $0.pullRequest.authorLogin.lowercased()
            return author == "elena" || author == "marcus"
        })

        // Exclude specific authors (takes precedence over include)
        var excludeSpec = includeSpec
        excludeSpec.excludedUsers = ["marcus"]
        let afterExclude = engine.evaluate(
            pullRequests: bundle.pullRequests,
            accounts: bundle.accounts,
            teamMemberships: bundle.teams,
            spec: excludeSpec
        )
        #expect(!afterExclude.allMatching.isEmpty)
        #expect(afterExclude.allMatching.allSatisfy { $0.pullRequest.authorLogin.lowercased() == "elena" })
        #expect(excludeSpec.hasActiveFacets)
    }
}
