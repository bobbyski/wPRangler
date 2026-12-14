// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import WPRanglerCore

@Suite("PR Approval Counts & Multi-Group Approval Rules")
struct ApprovalRuleTests {
    private let accountA = UUID()
    private let accountB = UUID()
    private let repoID = UUID()

    private func makePR(
        accountID: UUID? = nil,
        repo: String = "enterprise/mobile-app",
        reviews: [PRReview] = [],
        requiredApprovalCount: Int? = nil
    ) -> PullRequest {
        PullRequest(
            accountID: accountID ?? accountA,
            repositoryID: repoID,
            repositoryFullName: repo,
            number: 42,
            title: "Add biometric login",
            authorLogin: "bobby-skinner",
            htmlURL: URL(string: "https://github.corp.example/\(repo)/pull/42")!,
            reviews: reviews,
            requiredApprovalCount: requiredApprovalCount
        )
    }

    @Test("Evaluates 2 Company + 1 Consulting rule with wildcard patterns and catch-all fallback")
    func evaluatesCompanyAndConsultingRule() {
        let rule = ApprovalRule(
            name: "Work Enterprise",
            accountID: accountA,
            minimumTotalApprovals: 3,
            groups: [
                ApprovalGroupRequirement(
                    name: "Company",
                    requiredCount: 2,
                    memberLogins: ["lead-dev"],
                    loginPatterns: ["*-secu", "JB*"],
                    matchesAnyUnmatched: false
                ),
                ApprovalGroupRequirement(
                    name: "Consulting",
                    requiredCount: 1,
                    memberLogins: [],
                    loginPatterns: [],
                    matchesAnyUnmatched: true
                ),
            ]
        )

        let t0 = Date(timeIntervalSince1970: 1_700_000_000)

        // 2 Company approvals only -> 2/3, NOT satisfied (Consulting 0/1)
        let twoCompany = makePR(reviews: [
            PRReview(id: 1, authorLogin: "calixta-secu", state: .approved, submittedAt: t0),
            PRReview(id: 2, authorLogin: "JB185572", state: .approved, submittedAt: t0.addingTimeInterval(60)),
        ])
        let p1 = ApprovalRuleEvaluator.evaluate(pullRequest: twoCompany, rules: [rule])
        #expect(p1.approvedCount == 2)
        #expect(p1.requiredTotal == 3)
        #expect(p1.isSatisfied == false)
        #expect(p1.shortCountText == "2/3")
        #expect(p1.groups.count == 2)
        #expect(p1.groups[0].approvedCount == 2 && p1.groups[0].isSatisfied)
        #expect(p1.groups[1].approvedCount == 0 && !p1.groups[1].isSatisfied)

        // 3 Company approvals and 0 Consulting -> 3/3 total, STILL not satisfied because Consulting 0/1!
        let threeCompany = makePR(reviews: [
            PRReview(id: 1, authorLogin: "calixta-secu", state: .approved, submittedAt: t0),
            PRReview(id: 2, authorLogin: "JB185572", state: .approved, submittedAt: t0.addingTimeInterval(60)),
            PRReview(id: 3, authorLogin: "lead-dev", state: .approved, submittedAt: t0.addingTimeInterval(120)),
        ])
        let p2 = ApprovalRuleEvaluator.evaluate(pullRequest: threeCompany, rules: [rule])
        #expect(p2.approvedCount == 3)
        #expect(p2.isSatisfied == false)
        #expect(p2.groups[0].approvedCount == 3)
        #expect(p2.groups[1].approvedCount == 0)

        // 2 Company + 1 Consulting -> 3/3 and all groups satisfied!
        let satisfied = makePR(reviews: [
            PRReview(id: 1, authorLogin: "calixta-secu", state: .approved, submittedAt: t0),
            PRReview(id: 2, authorLogin: "JB185572", state: .approved, submittedAt: t0.addingTimeInterval(60)),
            PRReview(id: 3, authorLogin: "alex-partner", state: .approved, submittedAt: t0.addingTimeInterval(120)),
        ])
        let p3 = ApprovalRuleEvaluator.evaluate(pullRequest: satisfied, rules: [rule])
        #expect(p3.approvedCount == 3)
        #expect(p3.requiredTotal == 3)
        #expect(p3.isSatisfied == true)
        #expect(p3.groups[0].approvedCount == 2 && p3.groups[0].isSatisfied)
        #expect(p3.groups[1].approvedCount == 1 && p3.groups[1].isSatisfied)
        #expect(p3.groups[1].matchedReviewers == ["alex-partner"])
    }

    @Test("Most specific enabled rule wins (exact repo > wildcard repo > account > global)")
    func ruleSpecificityPrecedence() {
        let global = ApprovalRule(name: "Global", minimumTotalApprovals: 1)
        let accountRule = ApprovalRule(name: "Work Account", accountID: accountA, minimumTotalApprovals: 2)
        let wildcardRepo = ApprovalRule(name: "Enterprise Org", accountID: accountA, repositoryPattern: "enterprise/*", minimumTotalApprovals: 3)
        let exactRepo = ApprovalRule(name: "Mobile App", accountID: accountA, repositoryPattern: "enterprise/mobile-app", minimumTotalApprovals: 4)
        let disabledExact = ApprovalRule(name: "Disabled", accountID: accountA, repositoryPattern: "enterprise/mobile-app", minimumTotalApprovals: 9, isEnabled: false)

        let pr = makePR(accountID: accountA, repo: "enterprise/mobile-app")
        let winner = ApprovalRuleEvaluator.matchingRule(
            for: pr,
            rules: [global, accountRule, wildcardRepo, exactRepo, disabledExact]
        )
        #expect(winner?.name == "Mobile App")
        #expect(winner?.effectiveRequiredTotal == 4)

        let otherAccountPR = makePR(accountID: accountB, repo: "personal/tool")
        let fallback = ApprovalRuleEvaluator.matchingRule(
            for: otherAccountPR,
            rules: [global, accountRule, wildcardRepo, exactRepo]
        )
        #expect(fallback?.name == "Global")
    }

    @Test("Counts latest decisive review per reviewer and falls back to branch-protection minimum")
    func latestDecisiveReviewAndBranchProtectionFallback() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let pr = makePR(
            reviews: [
                PRReview(id: 1, authorLogin: "alice", state: .changesRequested, submittedAt: t0),
                PRReview(id: 2, authorLogin: "alice", state: .approved, submittedAt: t0.addingTimeInterval(60)),
                PRReview(id: 3, authorLogin: "alice", state: .approved, submittedAt: t0.addingTimeInterval(120)),
                PRReview(id: 4, authorLogin: "bob", state: .commented, submittedAt: t0.addingTimeInterval(180)),
            ],
            requiredApprovalCount: 2
        )

        let progress = ApprovalRuleEvaluator.evaluate(pullRequest: pr, rules: [])
        #expect(progress.approvedCount == 1)
        #expect(progress.changesRequestedCount == 0)
        #expect(progress.requiredTotal == 2)
        #expect(progress.isSatisfied == false)
        #expect(progress.shortCountText == "1/2")
    }

    @Test("PRStore persists approval rule CRUD across LocalCacheStore reload")
    @MainActor
    func storePersistsApprovalRules() throws {
        let cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("wprangler-rules-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cacheURL) }

        let cache = LocalCacheStore(fileURL: cacheURL)
        let store = PRStore(
            accountCoordinator: AccountCoordinator(tokenStore: InMemoryTokenStore()),
            cacheStore: cache,
            loadInitialState: false
        )

        var rule = ApprovalRule.companyAndConsultingTemplate(accountID: accountA)
        store.addApprovalRule(rule)
        #expect(store.approvalRules.count == 1)

        rule.name = "Updated Work Policy"
        store.updateApprovalRule(rule)
        #expect(store.approvalRules.first?.name == "Updated Work Policy")

        let reloaded = try cache.load()
        #expect(reloaded.approvalRules.count == 1)
        #expect(reloaded.approvalRules[0].name == "Updated Work Policy")
        #expect(reloaded.approvalRules[0].groups.count == 2)

        store.deleteApprovalRule(rule)
        #expect(store.approvalRules.isEmpty)
        #expect(try cache.load().approvalRules.isEmpty)
    }
}
