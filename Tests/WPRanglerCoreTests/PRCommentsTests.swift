// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import WPRanglerCore

/// Thread-safe URLProtocol stub dedicated to comment thread GraphQL & REST tests.
private final class CommentsStubURLProtocol: URLProtocol, @unchecked Sendable {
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

@Suite("PR Comments, Hide Resolved & GraphQL/REST Client", .serialized)
struct PRCommentsTests {
    private func makeClient() -> URLSessionGitHubAPIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CommentsStubURLProtocol.self]
        return URLSessionGitHubAPIClient(session: URLSession(configuration: config))
    }

    private func makePR(accountID: UUID) -> PullRequest {
        PullRequest(
            accountID: accountID,
            repositoryID: UUID(),
            repositoryFullName: "bobbyski/wPRangler",
            number: 1,
            title: "0.1.0",
            authorLogin: "bobbyski",
            htmlURL: URL(string: "https://github.com/bobbyski/wPRangler/pull/1")!
        )
    }

    @Test("Hide Resolved filter omits resolved review threads while keeping unresolved threads and conversation comments")
    func hideResolvedFilteringAndOrdering() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let resolvedThread = PRCommentThread(
            id: "t-resolved",
            kind: .reviewThread,
            path: "Sources/A.swift",
            line: 12,
            isResolved: true,
            supportsResolutionToggle: true,
            comments: [PRCommentItem(id: "c1", authorLogin: "alice", body: "Fixed!", createdAt: now)]
        )
        let unresolvedThread = PRCommentThread(
            id: "t-unresolved",
            kind: .reviewThread,
            path: "Sources/B.swift",
            line: 44,
            isResolved: false,
            supportsResolutionToggle: true,
            comments: [PRCommentItem(id: "c2", authorLogin: "marcus", body: "Needs guard check", createdAt: now.addingTimeInterval(-60))]
        )
        let conversation = PRCommentThread(
            id: "conv-1",
            kind: .conversation,
            comments: [PRCommentItem(id: "c3", authorLogin: "bobbyski", body: "Ready for review", createdAt: now.addingTimeInterval(-30))]
        )

        let showingAll = PRCommentThread.filtered([resolvedThread, conversation, unresolvedThread], hideResolved: false)
        #expect(showingAll.map(\.id) == ["t-unresolved", "conv-1", "t-resolved"])

        let hidingResolved = PRCommentThread.filtered([resolvedThread, conversation, unresolvedThread], hideResolved: true)
        #expect(hidingResolved.map(\.id) == ["t-unresolved", "conv-1"])
        #expect(unresolvedThread.locationLabel == "Sources/B.swift:44")
    }

    @Test("Derives GraphQL endpoints for both github.com and GitHub Enterprise Server")
    func derivesGraphQLEndpoints() {
        let publicURL = URLSessionGitHubAPIClient.graphQLEndpointURL(for: URL(string: "https://api.github.com")!)
        #expect(publicURL?.absoluteString == "https://api.github.com/graphql")

        let gheURL = URLSessionGitHubAPIClient.graphQLEndpointURL(for: URL(string: "https://github.corp.internal/api/v3")!)
        #expect(gheURL?.absoluteString == "https://github.corp.internal/api/graphql")
    }

    @Test("Fetches resolved and unresolved review threads plus conversation comments via GraphQL")
    func fetchesCommentThreadsViaGraphQL() async throws {
        CommentsStubURLProtocol.handler = { request in
            #expect(request.url?.path == "/graphql")
            let payload = """
            {
              "data": {
                "repository": {
                  "pullRequest": {
                    "comments": {
                      "nodes": [
                        {
                          "id": "IC_1",
                          "databaseId": 501,
                          "body": "General discussion note",
                          "createdAt": "2026-12-10T11:00:00Z",
                          "updatedAt": "2026-12-10T11:00:00Z",
                          "url": "https://github.com/bobbyski/wPRangler/pull/1#issuecomment-501",
                          "author": { "login": "bobbyski" }
                        }
                      ]
                    },
                    "reviewThreads": {
                      "nodes": [
                        {
                          "id": "PRRT_unresolved",
                          "isResolved": false,
                          "isOutdated": false,
                          "path": "Sources/App.swift",
                          "line": 72,
                          "originalLine": 72,
                          "comments": {
                            "nodes": [
                              {
                                "id": "PRRC_1",
                                "databaseId": 901,
                                "body": "Handle empty token edge case",
                                "createdAt": "2026-12-10T11:10:00Z",
                                "updatedAt": "2026-12-10T11:10:00Z",
                                "url": "https://github.com/bobbyski/wPRangler/pull/1#discussion_r901",
                                "author": { "login": "elena" }
                              }
                            ]
                          }
                        },
                        {
                          "id": "PRRT_resolved",
                          "isResolved": true,
                          "isOutdated": true,
                          "path": "Sources/Old.swift",
                          "line": null,
                          "originalLine": 15,
                          "comments": {
                            "nodes": [
                              {
                                "id": "PRRC_2",
                                "databaseId": 902,
                                "body": "Renamed variable",
                                "createdAt": "2026-12-10T10:00:00Z",
                                "updatedAt": "2026-12-10T10:00:00Z",
                                "url": null,
                                "author": { "login": "priya" }
                              }
                            ]
                          }
                        }
                      ]
                    }
                  }
                }
              }
            }
            """.data(using: .utf8)!
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, payload)
        }

        let client = makeClient()
        let account = GitHubAccount(label: "Personal", host: "github.com", login: "bobbyski")
        let pr = makePR(accountID: account.id)

        let threads = try await client.fetchCommentThreads(for: pr, account: account, token: "ghp_test")
        #expect(threads.count == 3)

        let unresolved = threads.first { $0.id == "PRRT_unresolved" }
        #expect(unresolved?.isResolved == false)
        #expect(unresolved?.supportsResolutionToggle == true)
        #expect(unresolved?.locationLabel == "Sources/App.swift:72")

        let resolved = threads.first { $0.id == "PRRT_resolved" }
        #expect(resolved?.isResolved == true)
        #expect(resolved?.isOutdated == true)
        #expect(resolved?.locationLabel == "Sources/Old.swift:15")

        let visibleWhenHidingResolved = PRCommentThread.filtered(threads, hideResolved: true)
        #expect(visibleWhenHidingResolved.count == 2)
        #expect(!visibleWhenHidingResolved.contains { $0.id == "PRRT_resolved" })
    }

    @Test("Falls back to REST v3 comments when GraphQL endpoint is unavailable")
    func fallsBackToRESTWhenGraphQLFails() async throws {
        CommentsStubURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/graphql") {
                let response = HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!
                return (response, Data())
            }
            if path.contains("/issues/1/comments") {
                let payload = """
                [
                  {
                    "id": 701,
                    "node_id": "IC_701",
                    "body": "REST issue comment",
                    "created_at": "2026-12-10T11:00:00Z",
                    "updated_at": "2026-12-10T11:00:00Z",
                    "user": { "login": "bobbyski" }
                  }
                ]
                """.data(using: .utf8)!
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (response, payload)
            }
            let reviewPayload = """
            [
              {
                "id": 801,
                "node_id": "PRRC_801",
                "in_reply_to_id": null,
                "path": "Sources/Foo.swift",
                "line": 10,
                "body": "Root review comment",
                "created_at": "2026-12-10T11:05:00Z",
                "updated_at": "2026-12-10T11:05:00Z",
                "user": { "login": "elena" }
              },
              {
                "id": 802,
                "node_id": "PRRC_802",
                "in_reply_to_id": 801,
                "path": "Sources/Foo.swift",
                "line": 10,
                "body": "Follow-up reply",
                "created_at": "2026-12-10T11:08:00Z",
                "updated_at": "2026-12-10T11:08:00Z",
                "user": { "login": "bobbyski" }
              }
            ]
            """.data(using: .utf8)!
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, reviewPayload)
        }

        let client = makeClient()
        let account = GitHubAccount(label: "Corp", host: "github.corp.internal", login: "bobbyski")
        let pr = makePR(accountID: account.id)

        let threads = try await client.fetchCommentThreads(for: pr, account: account, token: "ghp_test")
        #expect(threads.count == 2)
        let reviewThread = threads.first { $0.kind == .reviewThread }
        #expect(reviewThread?.comments.count == 2)
        #expect(reviewThread?.replyCount == 1)
    }

    @Test("PRStore supports posting comments, replying to threads, and toggling resolved state in Demo Mode")
    @MainActor
    func storeCommentLifecycleInDemoMode() async throws {
        let store = PRStore(loadInitialState: false)
        store.loadSampleDemoData()

        let pr = try #require(store.pullRequests.first)
        #expect(store.unresolvedReviewThreadCount(for: pr.id) == 1)
        #expect(store.resolvedReviewThreadCount(for: pr.id) == 1)

        // Post a new conversation comment
        try await store.postComment(for: pr, body: "Testing in-app comment!")
        #expect(store.commentThreads(for: pr.id).contains { $0.rootComment?.body == "Testing in-app comment!" })

        // Reply to and resolve the unresolved thread
        let unresolved = try #require(store.commentThreads(for: pr.id).first { $0.kind == .reviewThread && !$0.isResolved })
        try await store.replyToCommentThread(for: pr, thread: unresolved, body: "Verified locally!")
        let updatedThread = try #require(store.commentThreads(for: pr.id).first { $0.id == unresolved.id })
        #expect(updatedThread.comments.last?.body == "Verified locally!")

        try await store.setCommentThreadResolved(for: pr, thread: updatedThread, resolved: true)
        #expect(store.unresolvedReviewThreadCount(for: pr.id) == 0)
        #expect(store.resolvedReviewThreadCount(for: pr.id) == 2)
    }

    @Test("PRReview computes direct anchor URLs and strips HTML comments from preview snippets")
    func reviewDeepLinkAndPreviewCleanup() {
        let pr = makePR(accountID: UUID())

        let fallbackReview = PRReview(
            id: 987654,
            authorLogin: "cursor[bot]",
            state: .commented,
            body: "<!-- BUGBOT_REVIEW -->\n<!-- BUGBOT_REVIEW_STALE -->\nFound 2 potential issues.",
            submittedAt: Date()
        )
        #expect(fallbackReview.webURL(for: pr).absoluteString == "https://github.com/bobbyski/wPRangler/pull/1#pullrequestreview-987654")
        #expect(fallbackReview.cleanPreviewText == "Found 2 potential issues.")

        let explicitURL = URL(string: "https://github.com/bobbyski/wPRangler/pull/1#pullrequestreview-111")!
        let explicitReview = PRReview(
            id: 111,
            authorLogin: "elena",
            state: .approved,
            body: "Looks good!",
            submittedAt: Date(),
            htmlURL: explicitURL
        )
        #expect(explicitReview.webURL(for: pr) == explicitURL)
    }

    @Test("PRCheckRun resolves GitHub check run URLs with htmlURL, detailsURL, and check_run_id fallback")
    func checkRunDeepLinkResolution() {
        let pr = makePR(accountID: UUID())
        let htmlURL = URL(string: "https://github.com/bobbyski/wPRangler/runs/5001")!
        let detailsURL = URL(string: "https://ci.example.com/builds/5001")!

        let withBoth = PRCheckRun(
            id: 5001,
            name: "Wiz SAST Scanner",
            status: "completed",
            conclusion: "success",
            htmlURL: htmlURL,
            detailsURL: detailsURL
        )
        #expect(withBoth.webURL(for: pr) == htmlURL)
        #expect(withBoth.externalURL(for: pr) == detailsURL)

        let fallbackOnly = PRCheckRun(
            id: 5002,
            name: "prechecks / prechecks",
            status: "completed",
            conclusion: "failure"
        )
        #expect(fallbackOnly.webURL(for: pr).absoluteString == "https://github.com/bobbyski/wPRangler/pull/1/checks?check_run_id=5002")
        #expect(fallbackOnly.externalURL(for: pr).absoluteString == "https://github.com/bobbyski/wPRangler/pull/1/checks?check_run_id=5002")
    }

    @Test("MarkdownBlockParser parses headings, code blocks, tasks, lists, quotes, rules, and strips HTML comments")
    func parsesGitHubMarkdownBlocks() {
        let source = """
        <!-- BUGBOT_REVIEW
        hidden metadata -->
        ## Summary
        Updated **auth** token rotation with `Keychain`.

        - [x] Add Keychain store
        - [ ] Run soak test
        - Regular bullet
        1. First step
        > Note: Zero third-party libs.

        ---

        ```swift
        let ok = true
        ```
        """

        let blocks = MarkdownBlockParser.parse(source)
        #expect(blocks == [
            .heading(level: 2, text: "Summary"),
            .paragraph("Updated **auth** token rotation with `Keychain`."),
            .taskItem(checked: true, text: "Add Keychain store"),
            .taskItem(checked: false, text: "Run soak test"),
            .bulletItem(text: "Regular bullet"),
            .numberedItem(number: 1, text: "First step"),
            .blockquote("Note: Zero third-party libs."),
            .horizontalRule,
            .codeBlock(language: "swift", code: "let ok = true")
        ])
    }

    @Test("Edits PR description and comment bodies via GitHub REST PATCH endpoints")
    func editsDescriptionAndCommentsViaPATCH() async throws {
        var capturedRequests: [(method: String, path: String)] = []

        CommentsStubURLProtocol.handler = { request in
            capturedRequests.append((request.httpMethod ?? "", request.url?.path ?? ""))
            let path = request.url?.path ?? ""
            if path.hasSuffix("/pulls/1") {
                let data = #"{"body":"Updated **PR** body"}"#.data(using: .utf8)!
                let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                return (response, data)
            }
            let data = """
            {
              "id": 901,
              "node_id": "PRRC_1",
              "body": "Edited inline **comment**",
              "created_at": "2026-12-10T11:10:00Z",
              "updated_at": "2026-12-10T12:00:00Z",
              "user": { "login": "bobbyski" }
            }
            """.data(using: .utf8)!
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, data)
        }

        let client = makeClient()
        let account = GitHubAccount(label: "Personal", host: "github.com", login: "bobbyski")
        let pr = makePR(accountID: account.id)

        let updatedBody = try await client.updatePullRequestBody(
            for: pr,
            body: "Updated **PR** body",
            account: account,
            token: "ghp_test"
        )
        #expect(updatedBody == "Updated **PR** body")

        let existingComment = PRCommentItem(
            id: "PRRC_1",
            databaseID: 901,
            authorLogin: "bobbyski",
            body: "Original",
            createdAt: Date()
        )
        let editedReviewComment = try await client.updateComment(
            for: pr,
            threadKind: .reviewThread,
            comment: existingComment,
            body: "Edited inline **comment**",
            account: account,
            token: "ghp_test"
        )
        #expect(editedReviewComment.body == "Edited inline **comment**")

        _ = try await client.updateComment(
            for: pr,
            threadKind: .conversation,
            comment: existingComment,
            body: "Edited conversation comment",
            account: account,
            token: "ghp_test"
        )

        #expect(capturedRequests.count == 3)
        #expect(capturedRequests[0].method == "PATCH")
        #expect(capturedRequests[0].path == "/repos/bobbyski/wPRangler/pulls/1")
        #expect(capturedRequests[1].method == "PATCH")
        #expect(capturedRequests[1].path == "/repos/bobbyski/wPRangler/pulls/comments/901")
        #expect(capturedRequests[2].method == "PATCH")
        #expect(capturedRequests[2].path == "/repos/bobbyski/wPRangler/issues/comments/901")
    }

    @Test("MarkdownBlockParser parses embedded HTML details, tables, lists, pre/code, images, and inline tags")
    func parsesEmbeddedHTMLBlocksAndInlineTags() {
        let source = """
        <!-- BUGBOT_REVIEW -->
        <h2 align="center">Bot <b>Summary</b></h2>
        <p>Use <kbd>Cmd</kbd> + <code>K</code> or <a href="https://example.com/docs"><b>Read Docs</b></a>.<br/>Preserve `<span>literal</span>` &amp; &#x2705;.</p>

        <details open>
        <summary>Additional Details &amp; Trace</summary>

        ### Root Cause
        <ul>
          <li>First <em>critical</em> check</li>
          <li>Second <del>legacy</del> item</li>
        </ul>

        </details>

        <table>
          <thead>
            <tr><th>File</th><th>Status</th></tr>
          </thead>
          <tbody>
            <tr><td><code>Auth.swift</code></td><td><b>Fixed</b></td></tr>
          </tbody>
        </table>

        <pre><code>let items: Array&lt;String&gt; = ["a &amp; b"]</code></pre>

        <blockquote>Quoted <i>HTML</i> note</blockquote>
        <hr />
        <p align="center"><a href="https://example.com/pr"><img src="https://example.com/shot.png" alt="Preview Screenshot"></a></p>

        <p><a href="https://cursor.com/open"><picture>
          <source media="(prefers-color-scheme: dark)" srcset="https://cursor.com/dark.svg">
          <img alt="Fix in Cursor" src="https://cursor.com/light.svg">
        </picture></a>&nbsp;<a href="https://cursor.com/web"><picture>
          <img alt="Fix in Web" src="https://cursor.com/web.svg">
        </picture></a></p>
        """

        let blocks = MarkdownBlockParser.parse(source)
        #expect(blocks == [
            .heading(level: 2, text: "Bot **Summary**"),
            .paragraph("Use `Cmd` + `K` or [**Read Docs**](https://example.com/docs).\nPreserve `<span>literal</span>` & ✅."),
            .details(
                summary: "Additional Details & Trace",
                isOpenByDefault: true,
                children: [
                    .heading(level: 3, text: "Root Cause"),
                    .bulletItem(text: "First *critical* check"),
                    .bulletItem(text: "Second ~~legacy~~ item")
                ]
            ),
            .table(
                headers: ["File", "Status"],
                rows: [["`Auth.swift`", "**Fixed**"]]
            ),
            .codeBlock(language: nil, code: #"let items: Array<String> = ["a & b"]"#),
            .blockquote("Quoted *HTML* note"),
            .horizontalRule,
            .image(
                url: URL(string: "https://example.com/shot.png")!,
                alt: "Preview Screenshot",
                linkURL: URL(string: "https://example.com/pr")!
            ),
            .paragraph("[Fix in Cursor](https://cursor.com/open) [Fix in Web](https://cursor.com/web)")
        ])
    }

    @Test("MarkdownBlockParser parses GFM pipe tables and standalone Markdown images")
    func parsesGFMPipeTablesAndMarkdownImages() {
        let source = """
        | Check | Result |
        | :--- | ---: |
        | Unit Tests | **Pass** |
        | Lint | `0 warnings` |

        [![Build Badge](https://example.com/badge.png)](https://example.com/ci)
        """

        let blocks = MarkdownBlockParser.parse(source)
        #expect(blocks == [
            .table(
                headers: ["Check", "Result"],
                rows: [
                    ["Unit Tests", "**Pass**"],
                    ["Lint", "`0 warnings`"]
                ]
            ),
            .image(
                url: URL(string: "https://example.com/badge.png")!,
                alt: "Build Badge",
                linkURL: URL(string: "https://example.com/ci")!
            )
        ])
    }
}
