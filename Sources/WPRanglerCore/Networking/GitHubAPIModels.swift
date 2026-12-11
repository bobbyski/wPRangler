// SPDX-License-Identifier: MIT

import Foundation

/// Authenticated user profile returned by `GET /user`.
public struct GitHubAuthenticatedUser: Codable, Sendable, Equatable {
    /// GitHub handle for the authenticated user (e.g., `"octocat"`).
    public let login: String
    /// Optional human-readable display name configured on the user's profile.
    public let name: String?

    /// Creates an authenticated user profile value.
    ///
    /// - Parameters:
    ///   - login: GitHub username handle.
    ///   - name: Optional display name.
    public init(login: String, name: String? = nil) {
        self.login = login
        self.name = name
    }
}

/// Rate limit metadata parsed from GitHub response headers.
public struct GitHubRateLimitInfo: Sendable, Equatable {
    /// Number of API requests remaining in the current rate-limit window (`X-RateLimit-Remaining`).
    public let remaining: Int
    /// Maximum API requests permitted per window (`X-RateLimit-Limit`).
    public let limit: Int
    /// Timestamp when the current rate-limit quota resets (`X-RateLimit-Reset`), if reported.
    public let resetDate: Date?

    /// Creates a rate-limit metadata snapshot.
    ///
    /// - Parameters:
    ///   - remaining: Requests remaining in the current window.
    ///   - limit: Total request quota for the window.
    ///   - resetDate: Optional timestamp when the window resets.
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
    /// No Personal Access Token was available in Keychain or dotfile discovery for the account.
    case missingToken(accountLabel: String)
    /// A request URL could not be constructed from the base URL or repository identifier.
    case invalidURL(String)
    /// GitHub rejected the bearer token with HTTP `401 Unauthorized`.
    case unauthorized(host: String)
    /// GitHub rejected the request due to primary or secondary rate limiting (`403`/`429`).
    case rateLimited(resetDate: Date?)
    /// GitHub returned an unexpected non-2xx HTTP status code and error message.
    case httpStatus(code: Int, message: String)
    /// The JSON response payload failed to decode into the expected wire DTO.
    case decodingFailed(String)

    /// Human-readable error description suitable for banners and settings diagnostics.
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

/// Wire DTO for GitHub user objects returned across REST v3 endpoints.
struct GitHubUserDTO: Decodable {
    let login: String
    let name: String?
}

/// Wire DTO for an organization team entry from `GET /user/teams`.
struct GitHubTeamDTO: Decodable {
    struct OrgDTO: Decodable {
        let login: String
    }
    let slug: String
    let name: String
    let organization: OrgDTO?
}

/// Wire DTO for a repository entry from `GET /user/repos`.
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

/// Wire DTO for a pull request entry from `GET /repos/{owner}/{repo}/pulls`.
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

/// Wire DTO for a pull request review from `GET`/`POST .../pulls/{number}/reviews`.
struct GitHubReviewDTO: Decodable {
    let id: Int
    let user: GitHubUserDTO?
    let state: String
    let body: String?
    let submittedAt: Date?
    let htmlURL: URL?

    enum CodingKeys: String, CodingKey {
        case id, user, state, body
        case submittedAt = "submitted_at"
        case htmlURL = "html_url"
    }
}

/// Wire DTO for an issue comment body from `GET .../issues/{number}/comments`.
struct GitHubCommentDTO: Decodable {
    let body: String?
}

/// Wire DTO for the check-runs envelope returned by `GET .../commits/{sha}/check-runs`.
struct GitHubCheckRunsResponseDTO: Decodable {
    struct CheckRunDTO: Decodable {
        let id: Int
        let name: String
        let status: String
        let conclusion: String?
        let htmlURL: URL?
        let detailsURL: URL?

        enum CodingKeys: String, CodingKey {
            case id, name, status, conclusion
            case htmlURL = "html_url"
            case detailsURL = "details_url"
        }
    }
    let checkRuns: [CheckRunDTO]

    enum CodingKeys: String, CodingKey {
        case checkRuns = "check_runs"
    }
}

/// Wire DTO for a changed file entry from `GET .../pulls/{number}/files`.
struct GitHubChangedFileDTO: Decodable {
    let filename: String
    let previousFilename: String?
    let status: String
    let additions: Int
    let deletions: Int
    let patch: String?

    enum CodingKeys: String, CodingKey {
        case filename, status, additions, deletions, patch
        case previousFilename = "previous_filename"
    }
}

/// Wire DTO for standard GitHub REST API error payloads, supporting both string and object `errors[]` entries.
struct GitHubErrorPayloadDTO: Decodable {
    /// Individual validation error item inside GitHub's `errors` array.
    enum ErrorDetail: Decodable {
        case text(String)
        case object(message: String?, field: String?, code: String?)

        private enum CodingKeys: String, CodingKey {
            case message, field, code
        }

        init(from decoder: Decoder) throws {
            if let single = try? decoder.singleValueContainer(),
               let string = try? single.decode(String.self) {
                self = .text(string)
                return
            }
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self = .object(
                message: try container.decodeIfPresent(String.self, forKey: .message),
                field: try container.decodeIfPresent(String.self, forKey: .field),
                code: try container.decodeIfPresent(String.self, forKey: .code)
            )
        }

        /// Human-readable representation of this error detail.
        var displayText: String? {
            switch self {
            case .text(let string):
                let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            case .object(let message, let field, let code):
                if let message, !message.isEmpty { return message }
                if let field, let code { return "\(field): \(code)" }
                return code
            }
        }
    }

    let message: String?
    let errors: [ErrorDetail]?

    /// Combined error string pairing top-level `message` with any specific `errors[]` details.
    var detailedMessage: String? {
        let details = (errors ?? []).compactMap(\.displayText)
        if !details.isEmpty {
            let joined = details.joined(separator: "; ")
            if let message, !message.isEmpty, message.caseInsensitiveCompare("Unprocessable Entity") != .orderedSame {
                return "\(message): \(joined)"
            }
            return joined
        }
        return message
    }
}

/// Request payload encoded when submitting a pull request Quick Review.
struct SubmitReviewPayloadDTO: Encodable {
    let event: String
    let body: String
}
