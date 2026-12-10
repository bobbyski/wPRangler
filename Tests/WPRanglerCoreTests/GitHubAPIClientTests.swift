// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import WPRanglerCore

/// Thread-safe URLProtocol stub allowing deterministic offline testing of `URLSessionGitHubAPIClient`.
private final class StubURLProtocol: URLProtocol, @unchecked Sendable {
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

@Suite("GitHubAPIClient REST v3 & ETag 304", .serialized)
struct GitHubAPIClientTests {
    private func makeClient() -> URLSessionGitHubAPIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubURLProtocol.self]
        return URLSessionGitHubAPIClient(session: URLSession(configuration: config))
    }

    @Test("Handles 304 Not Modified with If-None-Match header")
    func conditionalETagReturnsNotModified() async throws {
        var capturedIfNoneMatch: String?
        var capturedAuth: String?

        StubURLProtocol.handler = { request in
            capturedIfNoneMatch = request.value(forHTTPHeaderField: "If-None-Match")
            capturedAuth = request.value(forHTTPHeaderField: "Authorization")
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 304,
                httpVersion: nil,
                headerFields: [
                    "X-RateLimit-Remaining": "4999",
                    "X-RateLimit-Limit": "5000"
                ]
            )!
            return (response, Data())
        }

        let client = makeClient()
        let account = GitHubAccount(label: "Corp", host: "github.corp.internal", login: "bobby")
        let repo = WatchedRepository(accountID: account.id, owner: "core", name: "auth-svc", lastETag: "W/\"etag-123\"")

        let result = try await client.fetchPullRequests(for: repo, account: account, token: "ghp_test_token")
        #expect(capturedIfNoneMatch == "W/\"etag-123\"")
        #expect(capturedAuth == "Bearer ghp_test_token")

        if case .notModified(let rateLimit) = result {
            #expect(rateLimit?.remaining == 4999)
            #expect(rateLimit?.limit == 5000)
        } else {
            Issue.record("Expected .notModified result for HTTP 304")
        }
    }

    @Test("Submits Quick Review via POST /pulls/{n}/reviews")
    func submitsQuickReview() async throws {
        var capturedMethod: String?
        var capturedPath: String?

        StubURLProtocol.handler = { request in
            capturedMethod = request.httpMethod
            capturedPath = request.url?.path
            let payload = """
            {
              "id": 9001,
              "state": "APPROVED",
              "body": "LGTM!",
              "submitted_at": "2026-12-10T10:00:00Z",
              "user": { "login": "bobby" }
            }
            """.data(using: .utf8)!
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (response, payload)
        }

        let client = makeClient()
        let account = GitHubAccount(label: "Personal", host: "github.com", login: "bobby")
        let pr = PullRequest(
            accountID: account.id,
            repositoryID: UUID(),
            repositoryFullName: "bobby/wPRangler",
            number: 42,
            title: "Test PR",
            authorLogin: "elena",
            htmlURL: URL(string: "https://github.com/bobby/wPRangler/pull/42")!
        )

        let review = try await client.submitQuickReview(
            for: pr,
            event: .approve,
            body: "LGTM!",
            account: account,
            token: "ghp_test"
        )

        #expect(capturedMethod == "POST")
        #expect(capturedPath == "/repos/bobby/wPRangler/pulls/42/reviews")
        #expect(review.state == .approved)
        #expect(review.authorLogin == "bobby")
    }

    @Test("Surfaces detailed GitHub 422 errors[] validation messages")
    func surfacesDetailed422ValidationErrors() async {
        StubURLProtocol.handler = { request in
            let payload = """
            {
              "message": "Unprocessable Entity",
              "errors": ["Can not approve your own pull request"]
            }
            """.data(using: .utf8)!
            let response = HTTPURLResponse(url: request.url!, statusCode: 422, httpVersion: nil, headerFields: nil)!
            return (response, payload)
        }

        let client = makeClient()
        let account = GitHubAccount(label: "Personal", host: "github.com", login: "bobby")
        let pr = PullRequest(
            accountID: account.id,
            repositoryID: UUID(),
            repositoryFullName: "bobby/wPRangler",
            number: 1,
            title: "Self PR",
            authorLogin: "bobby",
            htmlURL: URL(string: "https://github.com/bobby/wPRangler/pull/1")!
        )

        do {
            _ = try await client.submitQuickReview(
                for: pr,
                event: .approve,
                body: "Approved",
                account: account,
                token: "ghp_test"
            )
            Issue.record("Expected HTTP 422 error")
        } catch let error as GitHubAPIError {
            #expect(error.localizedDescription.contains("Can not approve your own pull request"))
        } catch {
            Issue.record("Unexpected error type: \(error)")
        }
    }
}
