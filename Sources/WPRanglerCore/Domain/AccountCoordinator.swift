// SPDX-License-Identifier: MIT

import Foundation

/// Coordinates multiple GitHub accounts across Apple Keychain and (optionally on macOS)
/// read-only home-directory credential discovery.
///
/// Precedence rules:
/// ```text
///   1. Keychain accounts always win over dotfile credentials for the same (host, login).
///   2. Home-directory discovery is strictly OFF by default; disabling it clears all
///      ephemeral dotfile tokens from memory immediately without touching Keychain.
///   3. Importing a discovered dotfile account copies its token into Apple Keychain
///      and promotes the account to `.keychain` provenance.
/// ```
public final class AccountCoordinator: @unchecked Sendable {
    private let tokenStore: TokenStoreProtocol
    private let dotfileScanner: HomeDotfileScanning
    private let homeDirectoryProvider: @Sendable () -> URL
    private let lock = NSLock()

    /// Ephemeral token cache for macOS dotfile-discovered accounts (cleared when opt-in is Off).
    private var ephemeralTokens: [UUID: String] = [:]

    /// Creates an account coordinator with injectable adapters for testing.
    ///
    /// - Parameters:
    ///   - tokenStore: Persistence store for Keychain-backed Personal Access Tokens.
    ///   - dotfileScanner: Read-only scanner for macOS home-directory credential files.
    ///   - homeDirectoryProvider: Closure returning the home directory root to scan.
    public init(
        tokenStore: TokenStoreProtocol = KeychainTokenStore(),
        dotfileScanner: HomeDotfileScanning = HomeDotfileScanner(),
        homeDirectoryProvider: @escaping @Sendable () -> URL = {
            #if os(macOS)
            FileManager.default.homeDirectoryForCurrentUser
            #else
            URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            #endif
        }
    ) {
        self.tokenStore = tokenStore
        self.dotfileScanner = dotfileScanner
        self.homeDirectoryProvider = homeDirectoryProvider
    }

    /// Saves a new Keychain-backed account and stores its Personal Access Token securely.
    ///
    /// - Parameters:
    ///   - label: Display name for the account.
    ///   - host: GitHub or GitHub Enterprise hostname or URL.
    ///   - login: Authenticated GitHub username (may be empty if unverified).
    ///   - token: Personal Access Token to persist in Keychain.
    ///   - syncToiCloudKeychain: Whether to opt the Keychain item into iCloud Keychain sync.
    ///   - preferredBrowser: External browser used when opening PRs for this account.
    /// - Returns: The newly created ``GitHubAccount`` metadata record.
    /// - Throws: `TokenStoreError` if persisting the token to Keychain fails.
    public func addKeychainAccount(
        label: String,
        host: String,
        login: String,
        token: String,
        syncToiCloudKeychain: Bool = false,
        preferredBrowser: AccountBrowserPreference = .system
    ) throws -> GitHubAccount {
        let account = GitHubAccount(
            label: label,
            host: host,
            login: login,
            source: .keychain,
            sourcePath: nil,
            isEnabled: true,
            syncToiCloudKeychain: syncToiCloudKeychain,
            connectionStatus: login.isEmpty ? .untested : .connected,
            preferredBrowser: preferredBrowser
        )
        try tokenStore.saveToken(token, for: account.id, synchronizable: syncToiCloudKeychain)
        return account
    }

    /// Updates an existing Keychain-backed account's token.
    ///
    /// - Parameters:
    ///   - newToken: Replacement Personal Access Token to save.
    ///   - account: Target account whose Keychain entry should be overwritten.
    /// - Throws: `TokenStoreError` if writing to Keychain fails.
    public func updateKeychainToken(
        _ newToken: String,
        for account: GitHubAccount
    ) throws {
        try tokenStore.saveToken(
            newToken,
            for: account.id,
            synchronizable: account.syncToiCloudKeychain
        )
    }

    /// Removes a Keychain-backed account's secret token (or clears an ephemeral dotfile token).
    ///
    /// - Parameter account: Account whose credentials should be purged.
    /// - Throws: `TokenStoreError` if deleting a Keychain item fails.
    public func removeCredentials(for account: GitHubAccount) throws {
        if account.source == .keychain {
            try tokenStore.deleteToken(for: account.id)
        } else {
            lock.lock()
            ephemeralTokens.removeValue(forKey: account.id)
            lock.unlock()
        }
    }

    /// Resolves the active Personal Access Token for `account` from Keychain or ephemeral dotfile memory.
    ///
    /// - Parameter account: Account whose token is requested.
    /// - Returns: The stored token string, or `nil` if unavailable.
    /// - Throws: `TokenStoreError` if reading from Keychain fails.
    public func token(for account: GitHubAccount) throws -> String? {
        if account.source == .keychain {
            return try tokenStore.readToken(for: account.id)
        }
        lock.lock()
        defer { lock.unlock() }
        return ephemeralTokens[account.id]
    }

    /// Discovers macOS home-directory credentials when `isEnabled == true`, skipping any
    /// `(host, login)` already owned by a Keychain account.
    ///
    /// When `isEnabled == false`, immediately clears all ephemeral tokens from memory and returns `[]`.
    ///
    /// - Parameters:
    ///   - isEnabled: Whether opt-in home-directory credential discovery is currently enabled.
    ///   - existingKeychainAccounts: Keychain accounts that take precedence over discovered credentials.
    /// - Returns: Ephemeral ``GitHubAccount`` values discovered from home-directory files.
    public func refreshDotfileDiscovery(
        isEnabled: Bool,
        existingKeychainAccounts: [GitHubAccount]
    ) -> [GitHubAccount] {
        guard isEnabled else {
            clearEphemeralDotfileTokens()
            return []
        }

        let keychainIdentities = Set(existingKeychainAccounts.map(\.identityKey))
        let keychainHostsWithEmptyLogin = Set(
            existingKeychainAccounts
                .filter { $0.login.isEmpty }
                .map { $0.host.lowercased() }
        )

        let rawCredentials = dotfileScanner.scan(in: homeDirectoryProvider())
        var discoveredAccounts: [GitHubAccount] = []
        var nextEphemeral: [UUID: String] = [:]

        for cred in rawCredentials {
            let identity = cred.identityKey
            // Keychain always takes precedence.
            if keychainIdentities.contains(identity) {
                continue
            }
            if cred.login.isEmpty && keychainHostsWithEmptyLogin.contains(cred.host.lowercased()) {
                continue
            }

            let stableID = Self.deterministicUUID(for: "\(cred.source.rawValue)::\(identity)")
            let account = GitHubAccount(
                id: stableID,
                label: "\(cred.host) (Discovered)",
                host: cred.host,
                login: cred.login,
                source: cred.source,
                sourcePath: cred.sourcePath,
                isEnabled: true,
                syncToiCloudKeychain: false,
                connectionStatus: .untested
            )
            discoveredAccounts.append(account)
            nextEphemeral[stableID] = cred.token
        }

        lock.lock()
        ephemeralTokens = nextEphemeral
        lock.unlock()

        return discoveredAccounts
    }

    /// Promotes a read-only dotfile-discovered account into a permanent Apple Keychain account.
    ///
    /// - Parameters:
    ///   - discovered: Ephemeral dotfile-discovered account to promote.
    ///   - label: Optional custom display label (defaults to `discovered.host`).
    ///   - syncToiCloudKeychain: Whether the new Keychain entry should sync via iCloud Keychain.
    /// - Returns: The newly persisted Keychain-backed ``GitHubAccount``.
    /// - Throws: `TokenStoreError.emptyToken` if no ephemeral token is cached, or a Keychain write error.
    public func importDiscoveredAccountToKeychain(
        _ discovered: GitHubAccount,
        label: String? = nil,
        syncToiCloudKeychain: Bool = false
    ) throws -> GitHubAccount {
        lock.lock()
        let token = ephemeralTokens[discovered.id]
        lock.unlock()

        guard let token, !token.isEmpty else {
            throw TokenStoreError.emptyToken
        }

        let cleanLabel = label ?? discovered.host
        let promoted = try addKeychainAccount(
            label: cleanLabel,
            host: discovered.host,
            login: discovered.login,
            token: token,
            syncToiCloudKeychain: syncToiCloudKeychain
        )

        lock.lock()
        ephemeralTokens.removeValue(forKey: discovered.id)
        lock.unlock()

        return promoted
    }

    /// Immediately clears all ephemeral dotfile tokens from memory.
    public func clearEphemeralDotfileTokens() {
        lock.lock()
        ephemeralTokens.removeAll()
        lock.unlock()
    }

    /// Produces a stable UUIDv5-style identifier for a discovered dotfile credential so
    /// watched repositories or selections remain stable across scans.
    private static func deterministicUUID(for seed: String) -> UUID {
        var bytes = [UInt8](repeating: 0, count: 16)
        let utf8 = Array(seed.utf8)
        var h1: UInt64 = 14695981039346656037
        var h2: UInt64 = 1099511628211
        for (idx, b) in utf8.enumerated() {
            h1 = (h1 ^ UInt64(b)) &* 1099511628211
            h2 = (h2 ^ UInt64(b) ^ UInt64(idx)) &* 14695981039346656037
        }
        for i in 0..<8 {
            bytes[i] = UInt8((h1 >> (i * 8)) & 0xFF)
            bytes[i + 8] = UInt8((h2 >> (i * 8)) & 0xFF)
        }
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], bytes[6], bytes[7],
            bytes[8], bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        ))
    }
}
