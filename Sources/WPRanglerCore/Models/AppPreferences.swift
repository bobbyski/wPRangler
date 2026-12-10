// SPDX-License-Identifier: MIT

import Foundation

/// Standard Apple appearance choice (no custom theming).
public enum AppearancePreference: String, Codable, Sendable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }
}

/// Workspace display format toggled from the toolbar selector.
public enum PRDisplayFormat: String, Codable, Sendable, CaseIterable, Identifiable {
    case list
    case grid

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .list: return "List"
        case .grid: return "Grid"
        }
    }
}

/// Preferred action when double-clicking or opening a PR web view.
public enum PRWebOpenPreference: String, Codable, Sendable, CaseIterable, Identifiable {
    case embeddedWebView
    case defaultBrowser

    public var id: String { rawValue }

    public var displayTitle: String {
        switch self {
        case .embeddedWebView: return "Embedded Web View"
        case .defaultBrowser: return "Default Browser"
        }
    }
}

/// Configurable rules controlling when wPRangler delivers local alerts for newly discovered PRs.
public struct NotificationPreferences: Codable, Sendable, Equatable {
    /// Master switch for local new-PR notifications.
    public var isEnabled: Bool
    /// Alert when a newly opened PR directly requests the user as a reviewer.
    public var alertOnDirectReviewRequest: Bool
    /// Alert when a newly opened PR requests a GitHub team that includes the user.
    public var alertOnTeamReviewRequest: Bool
    /// Alert when a newly opened PR `@mentions` the user in its title, body, or comments.
    public var alertOnMention: Bool
    /// Optional opt-in toggle to alert on *all* newly opened non-self PRs in watched repositories.
    public var alertOnAllNewPRs: Bool
    /// Optional temporary mute/snooze expiration timestamp (`nil` when unmuted).
    public var snoozedUntil: Date?

    /// Default notification policy: alerts on *Needs My Approval* triggers, not all watched PRs.
    public static let `default` = NotificationPreferences(
        isEnabled: true,
        alertOnDirectReviewRequest: true,
        alertOnTeamReviewRequest: true,
        alertOnMention: true,
        alertOnAllNewPRs: false,
        snoozedUntil: nil
    )

    public init(
        isEnabled: Bool = true,
        alertOnDirectReviewRequest: Bool = true,
        alertOnTeamReviewRequest: Bool = true,
        alertOnMention: Bool = true,
        alertOnAllNewPRs: Bool = false,
        snoozedUntil: Date? = nil
    ) {
        self.isEnabled = isEnabled
        self.alertOnDirectReviewRequest = alertOnDirectReviewRequest
        self.alertOnTeamReviewRequest = alertOnTeamReviewRequest
        self.alertOnMention = alertOnMention
        self.alertOnAllNewPRs = alertOnAllNewPRs
        self.snoozedUntil = snoozedUntil
    }

    /// Returns `true` if notifications are disabled or actively snoozed at `now`.
    public func isMuted(at now: Date = Date()) -> Bool {
        if !isEnabled { return true }
        if let snoozedUntil, snoozedUntil > now { return true }
        return false
    }

    /// Returns `true` if a temporary snooze window is active at `now`.
    public func isSnoozed(at now: Date = Date()) -> Bool {
        guard let snoozedUntil else { return false }
        return snoozedUntil > now
    }
}

/// Non-secret user preferences persisted locally.
///
/// Notice `discoverHomeDirectoryTokens` defaults strictly to `false` (off by default).
public struct AppPreferences: Codable, Sendable, Equatable {
    /// Standard Apple Light / Dark / System preference. Defaults to `.system`.
    public var appearance: AppearancePreference
    /// Workspace list vs. multi-column grid display mode. Defaults to `.list`.
    public var displayFormat: PRDisplayFormat
    /// Opt-in macOS setting to read tokens from `~/.config/gh/hosts.yml`, `~/.git-credentials`,
    /// and `~/.netrc`. Strictly OFF by default.
    public var discoverHomeDirectoryTokens: Bool
    /// Preferred web view open action.
    public var webOpenPreference: PRWebOpenPreference
    /// Automatic background refresh interval in seconds (`0` disables auto-poll).
    public var autoRefreshIntervalSeconds: Int
    /// Whether to display the optional macOS menu bar icon and count badge.
    public var showMenuBarBadge: Bool
    /// Preferences governing new-PR alert triggers and temporary snooze/mute.
    public var notifications: NotificationPreferences

    /// Safe enterprise defaults.
    public static let `default` = AppPreferences(
        appearance: .system,
        displayFormat: .list,
        discoverHomeDirectoryTokens: false,
        webOpenPreference: .embeddedWebView,
        autoRefreshIntervalSeconds: 300,
        showMenuBarBadge: true,
        notifications: .default
    )

    public init(
        appearance: AppearancePreference = .system,
        displayFormat: PRDisplayFormat = .list,
        discoverHomeDirectoryTokens: Bool = false,
        webOpenPreference: PRWebOpenPreference = .embeddedWebView,
        autoRefreshIntervalSeconds: Int = 300,
        showMenuBarBadge: Bool = true,
        notifications: NotificationPreferences = .default
    ) {
        self.appearance = appearance
        self.displayFormat = displayFormat
        self.discoverHomeDirectoryTokens = discoverHomeDirectoryTokens
        self.webOpenPreference = webOpenPreference
        self.autoRefreshIntervalSeconds = autoRefreshIntervalSeconds
        self.showMenuBarBadge = showMenuBarBadge
        self.notifications = notifications
    }

    private enum CodingKeys: String, CodingKey {
        case appearance
        case displayFormat
        case discoverHomeDirectoryTokens
        case webOpenPreference
        case autoRefreshIntervalSeconds
        case showMenuBarBadge
        case notifications
    }

    /// Resilient decoder preserving compatibility with older `state.json` files lacking newer keys.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.appearance = try container.decodeIfPresent(AppearancePreference.self, forKey: .appearance) ?? .system
        self.displayFormat = try container.decodeIfPresent(PRDisplayFormat.self, forKey: .displayFormat) ?? .list
        self.discoverHomeDirectoryTokens = try container.decodeIfPresent(Bool.self, forKey: .discoverHomeDirectoryTokens) ?? false
        self.webOpenPreference = try container.decodeIfPresent(PRWebOpenPreference.self, forKey: .webOpenPreference) ?? .embeddedWebView
        self.autoRefreshIntervalSeconds = try container.decodeIfPresent(Int.self, forKey: .autoRefreshIntervalSeconds) ?? 300
        self.showMenuBarBadge = try container.decodeIfPresent(Bool.self, forKey: .showMenuBarBadge) ?? true
        self.notifications = try container.decodeIfPresent(NotificationPreferences.self, forKey: .notifications) ?? .default
    }
}
