// SPDX-License-Identifier: MIT

import Foundation

/// Resolves whether any GitHub team requested on a pull request includes the authenticated user.
public struct TeamMembershipResolver: Sendable {
    /// Creates a stateless team membership resolver.
    public init() {}

    /// Returns every `RequestedTeamRef` on `pullRequest` that matches a team in `memberships`
    /// belonging to the same GitHub account.
    ///
    /// Matching supports both full `org/slug` keys and fallback slug-only comparison for older
    /// GitHub Enterprise Server payloads that omit organization names on `requested_teams`.
    ///
    /// - Parameters:
    ///   - pullRequest: Pull request whose `requestedTeams` list is inspected.
    ///   - memberships: Resolved GitHub team memberships across configured accounts.
    /// - Returns: Subset of `pullRequest.requestedTeams` that include the owning account's user.
    public func matchingTeams(
        for pullRequest: PullRequest,
        memberships: [TeamMembership]
    ) -> [RequestedTeamRef] {
        guard !pullRequest.requestedTeams.isEmpty else { return [] }

        let accountTeams = memberships.filter { $0.accountID == pullRequest.accountID }
        guard !accountTeams.isEmpty else { return [] }

        let fullKeys = Set(accountTeams.map(\.normalizedKey))
        let slugOnlyKeys = Set(accountTeams.map { $0.slug.lowercased() })

        return pullRequest.requestedTeams.filter { requested in
            if fullKeys.contains(requested.normalizedKey) {
                return true
            }
            if requested.organization.isEmpty && slugOnlyKeys.contains(requested.slug.lowercased()) {
                return true
            }
            // Fallback when repo owner matches team org case-insensitively.
            let repoOwner = pullRequest.repositoryFullName.split(separator: "/").first.map(String.init)?.lowercased() ?? ""
            if !repoOwner.isEmpty && fullKeys.contains("\(repoOwner)/\(requested.slug.lowercased())") {
                return true
            }
            return false
        }
    }
}
