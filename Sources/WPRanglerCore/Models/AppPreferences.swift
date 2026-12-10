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
    /// Whether to display the optional macOS menu bar count badge.
    public var showMenuBarBadge: Bool

    /// Safe enterprise defaults.
    public static let `default` = AppPreferences(
        appearance: .system,
        displayFormat: .list,
        discoverHomeDirectoryTokens: false,
        webOpenPreference: .embeddedWebView,
        autoRefreshIntervalSeconds: 300,
        showMenuBarBadge: true
    )

    public init(
        appearance: AppearancePreference = .system,
        displayFormat: PRDisplayFormat = .list,
        discoverHomeDirectoryTokens: Bool = false,
        webOpenPreference: PRWebOpenPreference = .embeddedWebView,
        autoRefreshIntervalSeconds: Int = 300,
        showMenuBarBadge: Bool = true
    ) {
        self.appearance = appearance
        self.displayFormat = displayFormat
        self.discoverHomeDirectoryTokens = discoverHomeDirectoryTokens
        self.webOpenPreference = webOpenPreference
        self.autoRefreshIntervalSeconds = autoRefreshIntervalSeconds
        self.showMenuBarBadge = showMenuBarBadge
    }
}
