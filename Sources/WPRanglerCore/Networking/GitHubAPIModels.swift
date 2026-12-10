// SPDX-License-Identifier: MIT

import Foundation

/// Authenticated user profile returned by `GET /user`.
public struct GitHubAuthenticatedUser: Codable, Sendable, Equatable {
    public let login: String
    public let name: String?

    public init(login: String, name: String? = nil) {
        self.login = login
        self.name = name
    }
}

/// Rate limit metadata parsed from GitHub response headers.
public struct GitHubRateLimitInfo: Sendable, Equatable {
    public let remaining: Int
    public let limit: Int
    public let resetDate: Date?

    public init(remaining: Int, limit: Int, resetDate: Date? = nil) {
        self.remaining = remaining
        self.limit = limit
        self.resetDate = resetDate
    }
}

/// Result of a conditional `ETag` pull request fetch.
public enum ConditionalFetchResult<Value: Sendable>: Sendable {
    /// Server returned `304 Not Modified` (0 GitHub rate-limit points consumed).
    case notModified(rateLimit: GitHubRateLimitInfo?)
    /// Server returned fresh data along with the latest `ETag` and rate-limit headers.
    case modified(value: Value, etag: String?, rateLimit: GitHubRateLimitInfo?)
}

/// Errors raised by `GitHubAPIClient`.
public enum GitHubAPIError: Error, LocalizedError, Equatable, Sendable {
    case missingToken(accountLabel: String)
    case invalidURL(String)
    case unauthorized(host: String)
    case rateLimited(resetDate: Date?)
    case httpStatus(code: Int, message: String)
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingToken(let label):
            return "No Personal Access Token found for account \(label)."
        case .invalidURL(let raw):
            return "Invalid GitHub API URL: \(raw)."
        case .unauthorized(let host):
            return "Authentication failed for \(host). Check your token scopes in Settings › Accounts."
        case .rateLimited(let resetDate):
            if let resetDate {
                return "GitHub API rate limit exceeded. Resets at \(resetDate.formatted(date: .omitted, time: .shortened))."
            }
            return "GitHub API rate limit exceeded."
        case .httpStatus(let code, let message):
            return "GitHub API error (HTTP \(code)): \(message)"
        case .decodingFailed(let detail):
            return "Failed to parse GitHub response: \(detail)"
        }
    }
}

// MARK: - Internal Wire DTOs

struct GitHubUserDTO: Decodable {
    let login: String
    let name: String?
}

struct GitHubTeamDTO: Decodable {
    struct OrgDTO: Decodable {
        let login: String
    }
    let slug: String
    let name: String
    let organization: OrgDTO?
}

struct GitHubRepoDTO: Decodable {
    struct OwnerDTO: Decodable {
        let login: String
    }
    let id: Int
    let name: String
    let owner: OwnerDTO
    let isPrivate: Bool
    let description: String?
    let updatedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, name, owner, description
        case isPrivate = "private"
        case updatedAt = "updated_at"
    }
}

struct GitHubPullDTO: Decodable {
    struct BranchDTO: Decodable {
        let ref: String
        let sha: String
    }
    struct LabelDTO: Decodable {
        let name: String
        let color: String?
    }
    struct RequestedTeamDTO: Decodable {
        let slug: String
        let name: String?
    }
    let number: Int
    let title: String
    let body: String?
    let state: String
    let draft: Bool?
    let htmlURL: URL
    let user: GitHubUserDTO
    let head: BranchDTO
    let base: BranchDTO
    let labels: [LabelDTO]?
    let requestedReviewers: [GitHubUserDTO]?
    let requestedTeams: [RequestedTeamDTO]?
    let additions: Int?
    let deletions: Int?
    let changedFiles: Int?
    let createdAt: Date
    let updatedAt: Date
    let mergedAt: Date?

    enum CodingKeys: String, CodingKey {
        case number, title, body, state, draft, user, head, base, labels, additions, deletions
        case htmlURL = "html_url"
        case requestedReviewers = "requested_reviewers"
        case requestedTeams = "requested_teams"
        case changedFiles = "changed_files"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case mergedAt = "merged_at"
    }
}

struct GitHubReviewDTO: Decodable {
    let id: Int
    let user: GitHubUserDTO?
    let state: String
    let body: String?
    let submittedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id, user, state, body
        case submittedAt = "submitted_at"
    }
}

struct GitHubCommentDTO: Decodable {
    let body: String?
}

struct GitHubCheckRunsResponseDTO: Decodable {
    struct CheckRunDTO: Decodable {
        let id: Int
        let name: String
        let status: String
        let conclusion: String?
        let detailsURL: URL?

        enum CodingKeys: String, CodingKey {
            case id, name, status, conclusion
            case detailsURL = "details_url"
        }
    }
    let checkRuns: [CheckRunDTO]

    enum CodingKeys: String, CodingKey {
        case checkRuns = "check_runs"
    }
}

struct GitHubChangedFileDTO: Decodable {
    let filename: String
    let status: String
    let additions: Int
    let deletions: Int
}

struct GitHubErrorPayloadDTO: Decodable {
    let message: String?
}

struct SubmitReviewPayloadDTO: Encodable {
    let event: String
    let body: String
}
