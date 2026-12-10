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

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .requestingMe: return "Requesting me directly"
        case .requestingMyTeams: return "Requesting a group / team I belong to"
        case .mentionsMe: return "@mentions me (body or comments)"
        case .authoredByMe: return "Authored by me"
        }
    }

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
    case any = "OR"
    case all = "AND"

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .any: return "Any (OR)"
        case .all: return "All (AND)"
        }
    }
}

/// State filter facet for pull requests.
public enum PRStateFilter: String, Codable, Sendable, CaseIterable, Identifiable {
    case openOnly
    case includeDrafts
    case draftsOnly
    case closedOnly
    case all

    public var id: String { rawValue }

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
    case any
    case passing
    case failing
    case pending

    public var id: String { rawValue }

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

    public init(
        queueMode: PRQueueMode = .dualQueues,
        triggers: Set<PRTriggerFilter> = [],
        triggerCombinator: FilterCombinator = .any,
        includedLabels: Set<String> = [],
        excludedLabels: Set<String> = [],
        labelCombinator: FilterCombinator = .any,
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
        self.selectedTeamKeys = selectedTeamKeys
        self.accountIDs = accountIDs
        self.repositoryIDs = repositoryIDs
        self.stateFilter = stateFilter
        self.ciFilter = ciFilter
        self.staleAfterDays = staleAfterDays
        self.searchText = searchText
    }
}

/// A named filter slice pinned by the user in the sidebar.
public struct SavedFilter: Identifiable, Codable, Sendable, Equatable, Hashable {
    public let id: UUID
    public var name: String
    public var spec: FilterSpec

    public init(id: UUID = UUID(), name: String, spec: FilterSpec) {
        self.id = id
        self.name = name
        self.spec = spec
    }
}

/// Concrete evaluation reasons explaining why a PR matched the user's attention triggers.
public struct PRInvolvement: Sendable, Equatable, Hashable {
    public let isAuthoredByMe: Bool
    public let isDirectlyRequested: Bool
    public let matchedTeams: [RequestedTeamRef]
    public let mentionsMe: Bool
    public let myLatestReview: ReviewDecision?

    /// True if any team the user belongs to is requested on this PR.
    public var isTeamRequested: Bool { !matchedTeams.isEmpty }

    /// True if this PR requires the user's approval under Default Queue 1 rules.
    public var needsMyApproval: Bool {
        guard !isAuthoredByMe else { return false }
        guard myLatestReview != .approved else { return false }
        return isDirectlyRequested || isTeamRequested || mentionsMe
    }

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
