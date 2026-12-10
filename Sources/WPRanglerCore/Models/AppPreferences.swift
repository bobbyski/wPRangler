// SPDX-License-Identifier: MIT

import Foundation

/// Standard Apple appearance choice (no custom theming).
public enum AppearancePreference: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Follow the current macOS/iOS system appearance setting.
    case system
    /// Always use Apple Light Mode.
    case light
    /// Always use Apple Dark Mode.
    case dark

    /// Stable identifier matching the raw preference value.
    public var id: String { rawValue }

    /// Human-readable label shown in Settings appearance pickers.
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
    /// Single-column compact table/list layout.
    case list
    /// Multi-column responsive card grid layout.
    case grid

    /// Stable identifier matching the raw display format value.
    public var id: String { rawValue }

    /// Human-readable label shown in the toolbar format switcher.
    public var displayTitle: String {
        switch self {
        case .list: return "List"
        case .grid: return "Grid"
        }
    }
}

/// Preferred action when double-clicking or opening a PR web view.
public enum PRWebOpenPreference: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Open pull requests inside the in-app embedded `WKWebView` pane.
    case embeddedWebView
    /// Hand off pull request URLs directly to the user's default system browser.
    case defaultBrowser

    /// Stable identifier matching the raw web-open preference value.
    public var id: String { rawValue }

    /// Human-readable label shown in Settings web-open pickers.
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

    /// Creates a notification preferences value with configurable trigger rules and snooze state.
    ///
    /// - Parameters:
    ///   - isEnabled: Master toggle controlling whether local alerts can fire.
    ///   - alertOnDirectReviewRequest: Whether to alert when the user is directly requested as a reviewer.
    ///   - alertOnTeamReviewRequest: Whether to alert when one of the user's teams is requested.
    ///   - alertOnMention: Whether to alert when the user is `@mentioned` in title, body, or comments.
    ///   - alertOnAllNewPRs: Whether to alert on all newly opened non-self PRs in watched repositories.
    ///   - snoozedUntil: Optional expiration timestamp for a temporary mute window.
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

    /// Returns whether notifications are disabled or actively snoozed at a given reference time.
    ///
    /// - Parameter now: Reference timestamp used to evaluate `snoozedUntil`.
    /// - Returns: `true` if alerts should be suppressed at `now`; otherwise `false`.
    public func isMuted(at now: Date = Date()) -> Bool {
        if !isEnabled { return true }
        if let snoozedUntil, snoozedUntil > now { return true }
        return false
    }

    /// Returns whether a temporary snooze window is active at a given reference time.
    ///
    /// - Parameter now: Reference timestamp used to compare against `snoozedUntil`.
    /// - Returns: `true` if `snoozedUntil` is set and lies in the future relative to `now`.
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

    /// Creates an `AppPreferences` value with safe enterprise defaults.
    ///
    /// - Parameters:
    ///   - appearance: Apple Light, Dark, or System appearance choice.
    ///   - displayFormat: List or multi-column grid layout for the workspace.
    ///   - discoverHomeDirectoryTokens: Opt-in macOS setting for read-only `$HOME` token discovery.
    ///   - webOpenPreference: Preferred destination when opening pull requests on the web.
    ///   - autoRefreshIntervalSeconds: Background ETag polling cadence in seconds (`0` disables polling).
    ///   - showMenuBarBadge: Whether to display the optional macOS menu bar item and count badge.
    ///   - notifications: Local alert trigger and snooze rules.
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
    ///
    /// - Parameter decoder: Decoder reading serialized preferences.
    /// - Throws: `DecodingError` if an existing key is present with an incompatible type.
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
