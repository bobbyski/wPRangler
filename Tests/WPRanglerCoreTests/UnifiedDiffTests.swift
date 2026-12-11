// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import WPRanglerCore

/// URLProtocol stub dedicated to inline diff comments and raw file content fetches.
private final class DiffStubURLProtocol: URLProtocol, @unchecked Sendable {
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

@Suite("Unified Diff Parser, Context Expansion & Inline Review Comments", .serialized)
struct UnifiedDiffTests {
    private func makeClient() -> URLSessionGitHubAPIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DiffStubURLProtocol.self]
        return URLSessionGitHubAPIClient(session: URLSession(configuration: config))
    }

    @Test("Parses unified diff hunks with accurate old/new line numbers and skips no-newline markers")
    func parsesUnifiedDiffPatch() {
        let patch = """
        @@ -10,5 +10,6 @@ func greet() {
         let a = 1
        -let b = 2
        +let b = 20
        +let c = 30
         return a + b
        \\ No newline at end of file
        """

        let hunks = UnifiedDiffParser.parse(patch: patch)
        #expect(hunks.count == 1)
        let lines = hunks[0].lines
        #expect(lines.count == 5)
        #expect(lines[0] == PRDiffLine(kind: .context, oldLineNumber: 10, newLineNumber: 10, text: "let a = 1"))
        #expect(lines[1] == PRDiffLine(kind: .deletion, oldLineNumber: 11, newLineNumber: nil, text: "let b = 2"))
        #expect(lines[2] == PRDiffLine(kind: .addition, oldLineNumber: nil, newLineNumber: 11, text: "let b = 20"))
        #expect(lines[3] == PRDiffLine(kind: .addition, oldLineNumber: nil, newLineNumber: 12, text: "let c = 30"))
        #expect(lines[4] == PRDiffLine(kind: .context, oldLineNumber: 12, newLineNumber: 13, text: "return a + b"))
        #expect(lines[1].commentSide == .left)
        #expect(lines[2].commentSide == .right)
    }

    @Test("Trims patch hunks to 1, 2, or 3 context lines and expands to 5, 10, 25, or All using full head content")
    func adjustsContextWindowFrom1ToAll() {
        let fullHeadLines = (1...30).map { idx -> String in
            idx == 15 ? "let changed = true" : "line \(idx)"
        }
        let fullHead = fullHeadLines.joined(separator: "\n")

        let patch = """
        @@ -12,7 +12,7 @@
         line 12
         line 13
         line 14
        -let changed = false
        +let changed = true
         line 16
         line 17
         line 18
        """

        // 1 line context around line 15 -> lines 14, -15, +15, 16 (4 rows)
        let c1 = UnifiedDiffParser.hunks(from: patch, fullHeadContent: fullHead, context: .c1)
        #expect(c1.count == 1)
        #expect(c1[0].lines.count == 4)
        #expect(c1[0].lines.first?.newLineNumber == 14)
        #expect(c1[0].lines.last?.newLineNumber == 16)

        // 2 lines context -> lines 13..17 (6 rows including deletion + addition)
        let c2 = UnifiedDiffParser.hunks(from: patch, fullHeadContent: fullHead, context: .c2)
        #expect(c2[0].lines.count == 6)

        // 5 lines context using fullHead -> lines 10..20 (12 rows: 5 before + 2 change + 5 after)
        let c5 = UnifiedDiffParser.hunks(from: patch, fullHeadContent: fullHead, context: .c5)
        #expect(c5.count == 1)
        #expect(c5[0].lines.first?.newLineNumber == 10)
        #expect(c5[0].lines.last?.newLineNumber == 20)
        #expect(c5[0].lines.count == 12)

        // 10 lines context -> lines 5..25 (22 rows)
        let c10 = UnifiedDiffParser.hunks(from: patch, fullHeadContent: fullHead, context: .c10)
        #expect(c10[0].lines.first?.newLineNumber == 5)
        #expect(c10[0].lines.last?.newLineNumber == 25)

        // All lines -> full 30 head lines + 1 deleted line = 31 rows
        let all = UnifiedDiffParser.hunks(from: patch, fullHeadContent: fullHead, context: .all)
        #expect(all.count == 1)
        #expect(all[0].lines.first?.newLineNumber == 1)
        #expect(all[0].lines.last?.newLineNumber == 30)
        #expect(all[0].lines.count == 31)
    }

    @Test("Aligns deletions and additions cleanly into Side-by-Side rows")
    func alignsSideBySideRows() {
        let patch = """
        @@ -1,4 +1,5 @@
         import Foundation
        -let old1 = 1
        -let old2 = 2
        +let new1 = 10
        +let new2 = 20
        +let new3 = 30
         let end = true
        """
        let hunk = UnifiedDiffParser.parse(patch: patch)[0]
        let rows = UnifiedDiffParser.sideBySideRows(for: hunk)

        #expect(rows.count == 5)
        #expect(rows[0].left?.text == "import Foundation" && rows[0].right?.text == "import Foundation")
        #expect(rows[1].left?.text == "let old1 = 1" && rows[1].right?.text == "let new1 = 10")
        #expect(rows[2].left?.text == "let old2 = 2" && rows[2].right?.text == "let new2 = 20")
        #expect(rows[3].left == nil && rows[3].right?.text == "let new3 = 30")
        #expect(rows[4].left?.text == "let end = true" && rows[4].right?.text == "let end = true")
    }

    @Test("Posts inline diff review comment via REST and fetches raw file contents for expanded context")
    func postsInlineCommentAndFetchesRawFile() async throws {
        var capturedAccept: String?
        var capturedPostBody: [String: Any]?

        DiffStubURLProtocol.handler = { request in
            let path = request.url?.path ?? ""
            if request.httpMethod == "POST", path.hasSuffix("/pulls/1482/comments") {
                let bodyData: Data? = request.httpBody ?? request.httpBodyStream.map { stream in
                    stream.open()
                    defer { stream.close() }
                    var collected = Data()
                    var buffer = [UInt8](repeating: 0, count: 4096)
                    while stream.hasBytesAvailable {
                        let read = stream.read(&buffer, maxLength: buffer.count)
                        if read <= 0 { break }
                        collected.append(buffer, count: read)
                    }
                    return collected
                }
                if let bodyData,
                   let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] {
                    capturedPostBody = json
                }
                let payload = """
                {
                  "id": 4401,
                  "node_id": "PRRC_4401",
                  "path": "Sources/AuthService/JWKSKeyRing.swift",
                  "line": 25,
                  "side": "RIGHT",
                  "body": "Looks solid!",
                  "created_at": "2026-12-11T15:00:00Z",
                  "updated_at": "2026-12-11T15:00:00Z",
                  "user": { "login": "bobby" }
                }
                """.data(using: .utf8)!
                return (HTTPURLResponse(url: request.url!, statusCode: 201, httpVersion: nil, headerFields: nil)!, payload)
            }
            if path.contains("/contents/Sources/AuthService/JWKSKeyRing.swift") {
                capturedAccept = request.value(forHTTPHeaderField: "Accept")
                let rawFile = "import Foundation\npublic struct JWKSKeyRing {}\n".data(using: .utf8)!
                return (HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, rawFile)
            }
            return (HTTPURLResponse(url: request.url!, statusCode: 404, httpVersion: nil, headerFields: nil)!, Data())
        }

        let client = makeClient()
        let account = GitHubAccount(label: "Corp", host: "github.corp.internal", login: "bobby")
        let pr = PullRequest(
            accountID: account.id,
            repositoryID: UUID(),
            repositoryFullName: "core/auth-svc",
            number: 1482,
            title: "Rotate keys",
            authorLogin: "elena",
            headSHA: "a1b2c3d4",
            htmlURL: URL(string: "https://github.corp.internal/core/auth-svc/pull/1482")!
        )

        let thread = try await client.postInlineReviewComment(
            for: pr,
            path: "Sources/AuthService/JWKSKeyRing.swift",
            line: 25,
            side: .right,
            body: "Looks solid!",
            account: account,
            token: "ghp_test"
        )
        #expect(thread.kind == .reviewThread)
        #expect(thread.path == "Sources/AuthService/JWKSKeyRing.swift")
        #expect(thread.line == 25)
        #expect(thread.diffSide == .right)
        #expect(capturedPostBody?["commit_id"] as? String == "a1b2c3d4")
        #expect(capturedPostBody?["side"] as? String == "RIGHT")
        #expect(capturedPostBody?["line"] as? Int == 25)

        let rawContent = try await client.fetchRawFileContent(
            for: pr,
            path: "Sources/AuthService/JWKSKeyRing.swift",
            ref: "a1b2c3d4",
            account: account,
            token: "ghp_test"
        )
        #expect(capturedAccept == "application/vnd.github.raw+json")
        #expect(rawContent.contains("public struct JWKSKeyRing"))
    }

    @Test("PRStore attaches new inline diff comments immediately in Demo Mode and exposes per-file review threads")
    @MainActor
    func storePostsInlineCommentInDemoMode() async throws {
        let store = PRStore(loadInitialState: false)
        store.loadSampleDemoData()

        let pr = try #require(store.pullRequests.first)
        let path = "Sources/AuthService/AuthConfig.swift"
        #expect(store.reviewThreads(for: pr.id, path: path).isEmpty)

        try await store.postInlineReviewComment(
            for: pr,
            path: path,
            line: 6,
            side: .right,
            body: "Verify cache TTL in staging."
        )

        let fileThreads = store.reviewThreads(for: pr.id, path: path)
        #expect(fileThreads.count == 1)
        #expect(fileThreads[0].line == 6)
        #expect(fileThreads[0].diffSide == .right)
        #expect(fileThreads[0].isResolved == false)
        #expect(fileThreads[0].rootComment?.body == "Verify cache TTL in staging.")
    }
}
