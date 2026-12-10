// SPDX-License-Identifier: MIT

import Foundation

/// Provenance describing where a GitHub account's token was loaded from.
public enum CredentialSource: String, Codable, Sendable, Equatable, Hashable {
    /// Explicitly added or imported by the user and persisted in Apple Keychain.
    case keychain
    /// Read-only token discovered from `~/.config/gh/hosts.yml` (macOS opt-in).
    case ghHostsYAML
    /// Read-only token discovered from `~/.git-credentials` (macOS opt-in).
    case gitCredentials
    /// Read-only token discovered from `~/.netrc` (macOS opt-in).
    case netrc

    /// Human-readable short badge label for Settings and account provenance tags.
    public var displayBadge: String {
        switch self {
        case .keychain:
            return "Keychain"
        case .ghHostsYAML:
            return "~/.config/gh/hosts.yml"
        case .gitCredentials:
            return "~/.git-credentials"
        case .netrc:
            return "~/.netrc"
        }
    }

    /// Indicates whether this credential came from an ephemeral macOS home-directory scan.
    public var isDotfileDiscovered: Bool {
        self != .keychain
    }
}

/// Connection health state of a configured GitHub account.
public enum AccountConnectionStatus: String, Codable, Sendable, Equatable {
    /// Account credentials have not yet been verified against the GitHub API.
    case untested
    /// Last API check succeeded with valid authentication.
    case connected
    /// The server rejected the stored token or no token was found.
    case authFailed
    /// The host could not be reached due to network, VPN, or server errors.
    case unreachable

    /// Human-readable status label (always paired with color + dot in UI).
    public var label: String {
        switch self {
        case .untested:
            return "Untested"
        case .connected:
            return "Connected"
        case .authFailed:
            return "Auth Failed"
        case .unreachable:
            return "Offline"
        }
    }
}

/// External web browser chosen per GitHub account so multi-account engineers can keep
/// separate browser sessions without logging out and back in.
public enum AccountBrowserPreference: String, Codable, Sendable, CaseIterable, Identifiable, Hashable {
    /// macOS/iOS system default browser.
    case system
    /// Apple Safari.
    case safari
    /// Google Chrome.
    case chrome
    /// Mozilla Firefox.
    case firefox
    /// Microsoft Edge.
    case edge

    /// Stable identifier backed by the raw string value.
    public var id: String { rawValue }

    /// Concise display name shown in account pickers and browser handoff buttons.
    public var displayTitle: String {
        switch self {
        case .system: return "System"
        case .safari: return "Safari"
        case .chrome: return "Chrome"
        case .firefox: return "Firefox"
        case .edge: return "Edge"
        }
    }

    /// macOS application bundle identifier used with `NSWorkspace`, or `nil` for the system default browser.
    public var macOSBundleIdentifier: String? {
        switch self {
        case .system: return nil
        case .safari: return "com.apple.Safari"
        case .chrome: return "com.google.Chrome"
        case .firefox: return "org.mozilla.firefox"
        case .edge: return "com.microsoft.edgemac"
        }
    }
}

/// Non-secret metadata representing a GitHub or GitHub Enterprise Server account.
///
/// The actual Personal Access Token is NEVER stored on this value; it is retrieved
/// on demand from `TokenStoreProtocol` (Apple Keychain) or ephemeral dotfile memory.
public struct GitHubAccount: Identifiable, Codable, Sendable, Equatable, Hashable {
    /// Stable identifier used as the Keychain account key and foreign key for watched repositories.
    public let id: UUID
    /// User-friendly label (e.g., "Enterprise Corp", "Personal GitHub").
    public var label: String
    /// Normalized host name (e.g., "github.com" or "github.corp.internal").
    public var host: String
    /// Normalized REST API v3 base URL (e.g., `https://api.github.com` or `https://github.corp.internal/api/v3`).
    public var apiBaseURL: URL
    /// Web host base URL for opening pull requests in `WKWebView` or default browser.
    public var webBaseURL: URL
    /// Authenticated GitHub login handle (e.g., "bobby"), resolved via `GET /user`.
    public var login: String
    /// Provenance of the token backing this account.
    public var source: CredentialSource
    /// Optional expanded home-directory path when `source.isDotfileDiscovered` is true.
    public var sourcePath: String?
    /// Whether this account participates in syncing and unified queue views.
    public var isEnabled: Bool
    /// Whether this account's Keychain entry opts in to iCloud Keychain synchronization.
    /// Defaults to `false` (`ThisDeviceOnly`) for strict enterprise compliance.
    public var syncToiCloudKeychain: Bool
    /// Latest verified connection state.
    public var connectionStatus: AccountConnectionStatus
    /// Last known API rate-limit remaining count.
    public var rateLimitRemaining: Int?
    /// Last known API rate-limit ceiling.
    public var rateLimitLimit: Int?
    /// Preferred external web browser used when opening pull requests belonging to this account.
    public var preferredBrowser: AccountBrowserPreference

    /// Creates a new GitHub account record with normalized host and API URLs.
    ///
    /// - Parameters:
    ///   - id: Stable UUID used as the Keychain key and foreign key for watched repositories.
    ///   - label: Display label shown in the sidebar and settings (defaults to normalized host if blank).
    ///   - host: Raw hostname or URL (e.g., `"github.com"` or `"https://github.corp.internal"`).
    ///   - login: Authenticated GitHub username, if already resolved.
    ///   - source: Provenance of the token backing this account.
    ///   - sourcePath: Optional expanded path for dotfile-discovered accounts.
    ///   - isEnabled: Whether this account participates in syncing and unified queues.
    ///   - syncToiCloudKeychain: Whether the Keychain item opts in to iCloud Keychain sync.
    ///   - connectionStatus: Initial connectivity status.
    ///   - rateLimitRemaining: Last known remaining API requests in the current window.
    ///   - rateLimitLimit: Last known API rate-limit ceiling.
    ///   - preferredBrowser: External browser used when opening PRs for this account; defaults to `.system`.
    public init(
        id: UUID = UUID(),
        label: String,
        host: String,
        login: String = "",
        source: CredentialSource = .keychain,
        sourcePath: String? = nil,
        isEnabled: Bool = true,
        syncToiCloudKeychain: Bool = false,
        connectionStatus: AccountConnectionStatus = .untested,
        rateLimitRemaining: Int? = nil,
        rateLimitLimit: Int? = nil,
        preferredBrowser: AccountBrowserPreference = .system
    ) {
        let normalized = GitHubHostNormalizer.normalize(host: host)
        self.id = id
        self.label = label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? normalized.host : label
        self.host = normalized.host
        self.apiBaseURL = normalized.apiBaseURL
        self.webBaseURL = normalized.webBaseURL
        self.login = login.trimmingCharacters(in: .whitespacesAndNewlines)
        self.source = source
        self.sourcePath = sourcePath
        self.isEnabled = isEnabled
        self.syncToiCloudKeychain = syncToiCloudKeychain
        self.connectionStatus = connectionStatus
        self.rateLimitRemaining = rateLimitRemaining
        self.rateLimitLimit = rateLimitLimit
        self.preferredBrowser = preferredBrowser
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, host, apiBaseURL, webBaseURL, login, source, sourcePath
        case isEnabled, syncToiCloudKeychain, connectionStatus
        case rateLimitRemaining, rateLimitLimit, preferredBrowser
    }

    /// Resilient decoder defaulting `preferredBrowser` to `.system` when loading older `state.json` files.
    ///
    /// - Parameter decoder: The decoder to read persisted account metadata from.
    /// - Throws: `DecodingError` if required account fields are missing or corrupted.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.label = try c.decode(String.self, forKey: .label)
        self.host = try c.decode(String.self, forKey: .host)
        self.apiBaseURL = try c.decode(URL.self, forKey: .apiBaseURL)
        self.webBaseURL = try c.decode(URL.self, forKey: .webBaseURL)
        self.login = try c.decode(String.self, forKey: .login)
        self.source = try c.decode(CredentialSource.self, forKey: .source)
        self.sourcePath = try c.decodeIfPresent(String.self, forKey: .sourcePath)
        self.isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        self.syncToiCloudKeychain = try c.decodeIfPresent(Bool.self, forKey: .syncToiCloudKeychain) ?? false
        self.connectionStatus = try c.decodeIfPresent(AccountConnectionStatus.self, forKey: .connectionStatus) ?? .untested
        self.rateLimitRemaining = try c.decodeIfPresent(Int.self, forKey: .rateLimitRemaining)
        self.rateLimitLimit = try c.decodeIfPresent(Int.self, forKey: .rateLimitLimit)
        self.preferredBrowser = try c.decodeIfPresent(AccountBrowserPreference.self, forKey: .preferredBrowser) ?? .system
    }

    /// Stable deduplication key combining host and lowercased login.
    public var identityKey: String {
        "\(host.lowercased())::\(login.lowercased())"
    }
}

/// Normalizes user-entered GitHub hosts (including GitHub Enterprise Server URLs)
/// into consistent host names, REST v3 API endpoints, and web base URLs.
public enum GitHubHostNormalizer {
    /// Normalized endpoints for a GitHub or GitHub Enterprise Server host.
    public struct NormalizedHost: Sendable, Equatable {
        /// Canonical lowercase hostname (e.g., `"github.com"` or `"github.corp.internal"`).
        public let host: String
        /// REST API v3 base URL (`https://api.github.com` or `https://<host>/api/v3`).
        public let apiBaseURL: URL
        /// Web UI base URL (`https://github.com` or `https://<host>`).
        public let webBaseURL: URL
    }

    /// Normalizes a raw host or URL string such as `"github.com"`, `"api.github.com"`,
    /// or `"https://github.corp.internal"`.
    ///
    /// - Parameter raw: User-entered host name or full URL string.
    /// - Returns: A ``NormalizedHost`` containing the canonical hostname, REST v3 API URL, and web URL.
    public static func normalize(host raw: String) -> NormalizedHost {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let withoutScheme: String
        if let url = URL(string: trimmed), let extractedHost = url.host, !extractedHost.isEmpty {
            withoutScheme = extractedHost
        } else {
            withoutScheme = trimmed
                .replacingOccurrences(of: "https://", with: "")
                .replacingOccurrences(of: "http://", with: "")
                .split(separator: "/")
                .first
                .map(String.init) ?? "github.com"
        }

        let cleanHost = withoutScheme.lowercased()
        if cleanHost.isEmpty || cleanHost == "github.com" || cleanHost == "api.github.com" || cleanHost == "www.github.com" {
            return NormalizedHost(
                host: "github.com",
                apiBaseURL: URL(string: "https://api.github.com")!,
                webBaseURL: URL(string: "https://github.com")!
            )
        }

        let apiURL = URL(string: "https://\(cleanHost)/api/v3") ?? URL(string: "https://api.github.com")!
        let webURL = URL(string: "https://\(cleanHost)") ?? URL(string: "https://github.com")!
        return NormalizedHost(host: cleanHost, apiBaseURL: apiURL, webBaseURL: webURL)
    }
}
