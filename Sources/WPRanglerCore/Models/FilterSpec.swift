// SPDX-License-Identifier: MIT

import Foundation

/// High-level queue view selected in the sidebar or mobile segmented picker.
public enum PRQueueMode: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Default landing mode showing both *PRs Needing My Approval* and *My PRs Waiting for Approval*.
    case dualQueues
    /// Focused view showing only *PRs Needing My Approval*.
    case needsMyApproval
    /// Focused view showing only *My PRs Waiting for Approval*.
    case myPRsWaiting
    /// Shows all PRs matching active filters across watched repositories.
    case allOpen

    /// Stable identifier matching the raw queue mode value.
    public var id: String { rawValue }

    /// Display title for sidebar rows and active filter chips.
    public var displayTitle: String {
        switch self {
        case .dualQueues: return "Dual Queues"
        case .needsMyApproval: return "Needs My Approval"
        case .myPRsWaiting: return "My PRs Waiting"
        case .allOpen: return "All Open PRs"
        }
    }
}

/// Specific involvement triggers that determine why a pull request needs attention.
public enum PRTriggerFilter: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    /// Authenticated user is explicitly listed in `requested_reviewers`.
    case requestingMe
    /// A team/group that includes the authenticated user is listed in `requested_teams`.
    case requestingMyTeams
    /// The authenticated user's `@login` is mentioned in title, body, or comments.
    case mentionsMe
    /// The pull request was authored by one of the user's configured identities.
    case authoredByMe

    /// Stable identifier matching the raw trigger filter value.
    public var id: String { rawValue }

    /// Full descriptive title shown in the filter popover.
    public var displayTitle: String {
        switch self {
        case .requestingMe: return "Requesting me directly"
        case .requestingMyTeams: return "Requesting a group / team I belong to"
        case .mentionsMe: return "@mentions me (body or comments)"
        case .authoredByMe: return "Authored by me"
        }
    }

    /// Compact label displayed inside active filter chips.
    public var shortChipLabel: String {
        switch self {
        case .requestingMe: return "Requesting Me"
        case .requestingMyTeams: return "My Teams"
        case .mentionsMe: return "@mentions"
        case .authoredByMe: return "Authored by Me"
        }
    }
}

/// Boolean combinator for multi-select facets (triggers or labels).
public enum FilterCombinator: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Match pull requests satisfying at least one selected item (`OR`).
    case any = "OR"
    /// Match pull requests satisfying every selected item (`AND`).
    case all = "AND"

    /// Stable identifier matching the raw combinator token (`"OR"` or `"AND"`).
    public var id: String { rawValue }

    /// Human-readable label shown in combinator pickers.
    public var displayTitle: String {
        switch self {
        case .any: return "Any (OR)"
        case .all: return "All (AND)"
        }
    }
}

/// State filter facet for pull requests.
public enum PRStateFilter: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Only open, non-draft pull requests.
    case openOnly
    /// All open pull requests, including drafts.
    case includeDrafts
    /// Only open pull requests marked as drafts.
    case draftsOnly
    /// Only closed or merged pull requests.
    case closedOnly
    /// Pull requests in any lifecycle state.
    case all

    /// Stable identifier matching the raw state filter value.
    public var id: String { rawValue }

    /// Compact segmented-picker title for this state filter.
    public var shortTitle: String {
        switch self {
        case .openOnly: return "Open"
        case .includeDrafts: return "Open+Draft"
        case .draftsOnly: return "Draft"
        case .closedOnly: return "Closed"
        case .all: return "All"
        }
    }
}

/// CI check status filter facet.
public enum CIFilterOption: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Do not filter by CI check status.
    case any
    /// Only pull requests whose aggregate CI status is passing.
    case passing
    /// Only pull requests with at least one failing check run.
    case failing
    /// Only pull requests with checks currently queued or in progress.
    case pending

    /// Stable identifier matching the raw CI filter option.
    public var id: String { rawValue }

    /// Compact segmented-picker title for this CI filter.
    public var shortTitle: String {
        switch self {
        case .any: return "Any"
        case .passing: return "Pass"
        case .failing: return "Fail"
        case .pending: return "Pending"
        }
    }
}

/// Complete composable filter specification evaluated deterministically by `PRFilterEngine`.
public struct FilterSpec: Codable, Sendable, Equatable, Hashable {
    /// Active top-level queue mode. Defaults to `.dualQueues`.
    public var queueMode: PRQueueMode
    /// Optional set of involvement triggers (empty = no extra trigger restriction beyond `queueMode`).
    public var triggers: Set<PRTriggerFilter>
    /// How multiple selected `triggers` combine (`OR` by default).
    public var triggerCombinator: FilterCombinator
    /// Labels that a PR must carry (lowercased names).
    public var includedLabels: Set<String>
    /// Labels that exclude a PR (lowercased names).
    public var excludedLabels: Set<String>
    /// How multiple `includedLabels` combine (`OR` by default).
    public var labelCombinator: FilterCombinator
    /// PR author GitHub logins to include (lowercased, without leading `@`). When non-empty, only matching authors pass.
    public var includedUsers: Set<String>
    /// PR author GitHub logins to exclude (lowercased, without leading `@`).
    public var excludedUsers: Set<String>
    /// Optional subset of resolved team slugs (`org/slug`) to narrow team requests.
    public var selectedTeamKeys: Set<String>
    /// Optional subset of `GitHubAccount.id` values to restrict scope.
    public var accountIDs: Set<UUID>
    /// Optional subset of `WatchedRepository.id` values to restrict scope.
    public var repositoryIDs: Set<UUID>
    /// Pull request lifecycle/draft state facet.
    public var stateFilter: PRStateFilter
    /// CI check status facet.
    public var ciFilter: CIFilterOption
    /// Optional minimum age in days (e.g., `5` for stale PRs older than 5 days).
    public var staleAfterDays: Int?
    /// Free-text search query matching `#number`, title, author, repo, branch, or body.
    public var searchText: String

    /// Default landing filter: dual approval queues, open PRs (including drafts for "My PRs Waiting"), no extra restrictions.
    public static let `default` = FilterSpec(
        queueMode: .dualQueues,
        triggers: [],
        triggerCombinator: .any,
        includedLabels: [],
        excludedLabels: [],
        labelCombinator: .any,
        includedUsers: [],
        excludedUsers: [],
        selectedTeamKeys: [],
        accountIDs: [],
        repositoryIDs: [],
        stateFilter: .includeDrafts,
        ciFilter: .any,
        staleAfterDays: nil,
        searchText: ""
    )

    /// Returns `true` when any narrowing facet beyond `.default` is active.
    public var hasActiveFacets: Bool {
        self != .default
    }

    /// Creates a composable filter specification evaluated by `PRFilterEngine`.
    ///
    /// - Parameters:
    ///   - queueMode: Top-level queue presentation mode.
    ///   - triggers: Involvement triggers required for matching PRs (empty disables trigger filtering).
    ///   - triggerCombinator: Boolean combinator (`OR` or `AND`) applied across `triggers`.
    ///   - includedLabels: Lowercased label names that matching PRs must carry.
    ///   - excludedLabels: Lowercased label names that disqualify a PR.
    ///   - labelCombinator: Boolean combinator (`OR` or `AND`) applied across `includedLabels`.
    ///   - includedUsers: Optional set of PR author logins to include.
    ///   - excludedUsers: Optional set of PR author logins to exclude.
    ///   - selectedTeamKeys: Optional `org/slug` or slug keys restricting team-requested PRs.
    ///   - accountIDs: Optional set of `GitHubAccount.id` values to scope evaluation.
    ///   - repositoryIDs: Optional set of `WatchedRepository.id` values to scope evaluation.
    ///   - stateFilter: Lifecycle and draft state restriction.
    ///   - ciFilter: Aggregate CI status restriction.
    ///   - staleAfterDays: Optional minimum age in days since last update.
    ///   - searchText: Free-text query matched against number, title, author, repo, branch, labels, and body.
    public init(
        queueMode: PRQueueMode = .dualQueues,
        triggers: Set<PRTriggerFilter> = [],
        triggerCombinator: FilterCombinator = .any,
        includedLabels: Set<String> = [],
        excludedLabels: Set<String> = [],
        labelCombinator: FilterCombinator = .any,
        includedUsers: Set<String> = [],
        excludedUsers: Set<String> = [],
        selectedTeamKeys: Set<String> = [],
        accountIDs: Set<UUID> = [],
        repositoryIDs: Set<UUID> = [],
        stateFilter: PRStateFilter = .includeDrafts,
        ciFilter: CIFilterOption = .any,
        staleAfterDays: Int? = nil,
        searchText: String = ""
    ) {
        self.queueMode = queueMode
        self.triggers = triggers
        self.triggerCombinator = triggerCombinator
        self.includedLabels = includedLabels
        self.excludedLabels = excludedLabels
        self.labelCombinator = labelCombinator
        self.includedUsers = includedUsers
        self.excludedUsers = excludedUsers
        self.selectedTeamKeys = selectedTeamKeys
        self.accountIDs = accountIDs
        self.repositoryIDs = repositoryIDs
        self.stateFilter = stateFilter
        self.ciFilter = ciFilter
        self.staleAfterDays = staleAfterDays
        self.searchText = searchText
    }

    private enum CodingKeys: String, CodingKey {
        case queueMode, triggers, triggerCombinator
        case includedLabels, excludedLabels, labelCombinator
        case includedUsers, excludedUsers
        case selectedTeamKeys, accountIDs, repositoryIDs
        case stateFilter, ciFilter, staleAfterDays, searchText
    }

    /// Resilient decoder defaulting missing `includedUsers` / `excludedUsers` keys from older saved filters to empty sets.
    ///
    /// - Parameter decoder: Decoder reading a persisted `FilterSpec`.
    /// - Throws: `DecodingError` if persisted fields have incompatible types.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.queueMode = try c.decodeIfPresent(PRQueueMode.self, forKey: .queueMode) ?? .dualQueues
        self.triggers = try c.decodeIfPresent(Set<PRTriggerFilter>.self, forKey: .triggers) ?? []
        self.triggerCombinator = try c.decodeIfPresent(FilterCombinator.self, forKey: .triggerCombinator) ?? .any
        self.includedLabels = try c.decodeIfPresent(Set<String>.self, forKey: .includedLabels) ?? []
        self.excludedLabels = try c.decodeIfPresent(Set<String>.self, forKey: .excludedLabels) ?? []
        self.labelCombinator = try c.decodeIfPresent(FilterCombinator.self, forKey: .labelCombinator) ?? .any
        self.includedUsers = try c.decodeIfPresent(Set<String>.self, forKey: .includedUsers) ?? []
        self.excludedUsers = try c.decodeIfPresent(Set<String>.self, forKey: .excludedUsers) ?? []
        self.selectedTeamKeys = try c.decodeIfPresent(Set<String>.self, forKey: .selectedTeamKeys) ?? []
        self.accountIDs = try c.decodeIfPresent(Set<UUID>.self, forKey: .accountIDs) ?? []
        self.repositoryIDs = try c.decodeIfPresent(Set<UUID>.self, forKey: .repositoryIDs) ?? []
        self.stateFilter = try c.decodeIfPresent(PRStateFilter.self, forKey: .stateFilter) ?? .includeDrafts
        self.ciFilter = try c.decodeIfPresent(CIFilterOption.self, forKey: .ciFilter) ?? .any
        self.staleAfterDays = try c.decodeIfPresent(Int.self, forKey: .staleAfterDays)
        self.searchText = try c.decodeIfPresent(String.self, forKey: .searchText) ?? ""
    }
}

/// A named filter slice pinned by the user in the sidebar.
public struct SavedFilter: Identifiable, Codable, Sendable, Equatable, Hashable {
    /// Stable local identifier for this saved filter.
    public let id: UUID
    /// User-chosen display name shown in the sidebar.
    public var name: String
    /// Captured filter specification applied when this item is selected.
    public var spec: FilterSpec

    /// Creates a named saved filter.
    ///
    /// - Parameters:
    ///   - id: Unique identifier (defaults to a newly generated `UUID`).
    ///   - name: Display name for the sidebar entry.
    ///   - spec: Filter specification to persist.
    public init(id: UUID = UUID(), name: String, spec: FilterSpec) {
        self.id = id
        self.name = name
        self.spec = spec
    }
}

/// Concrete evaluation reasons explaining why a PR matched the user's attention triggers.
public struct PRInvolvement: Sendable, Equatable, Hashable {
    /// `true` when the pull request author matches the owning account's authenticated login.
    public let isAuthoredByMe: Bool
    /// `true` when the owning account's login appears directly in `requested_reviewers`.
    public let isDirectlyRequested: Bool
    /// Requested GitHub teams on this PR that include the authenticated user.
    public let matchedTeams: [RequestedTeamRef]
    /// `true` when the user's `@login` was detected in the title, body, or comments.
    public let mentionsMe: Bool
    /// Latest decisive review decision submitted by the authenticated user, if any.
    public let myLatestReview: ReviewDecision?

    /// True if any team the user belongs to is requested on this PR.
    public var isTeamRequested: Bool { !matchedTeams.isEmpty }

    /// True if this PR requires the user's approval under Default Queue 1 rules.
    public var needsMyApproval: Bool {
        guard !isAuthoredByMe else { return false }
        guard myLatestReview != .approved else { return false }
        return isDirectlyRequested || isTeamRequested || mentionsMe
    }

    /// Creates a computed involvement summary for a pull request.
    ///
    /// - Parameters:
    ///   - isAuthoredByMe: Whether the current user authored the PR.
    ///   - isDirectlyRequested: Whether the current user is directly requested to review.
    ///   - matchedTeams: Teams requested on the PR that include the current user.
    ///   - mentionsMe: Whether the current user is `@mentioned` in the PR text or comments.
    ///   - myLatestReview: The user's latest decisive review state, or `nil` if unreviewed.
    public init(
        isAuthoredByMe: Bool,
        isDirectlyRequested: Bool,
        matchedTeams: [RequestedTeamRef],
        mentionsMe: Bool,
        myLatestReview: ReviewDecision?
    ) {
        self.isAuthoredByMe = isAuthoredByMe
        self.isDirectlyRequested = isDirectlyRequested
        self.matchedTeams = matchedTeams
        self.mentionsMe = mentionsMe
        self.myLatestReview = myLatestReview
    }
}
