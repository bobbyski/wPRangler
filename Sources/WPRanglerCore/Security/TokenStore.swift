// SPDX-License-Identifier: MIT

import Foundation
import Security

/// Errors raised when reading, writing, or removing tokens in Apple Keychain.
public enum TokenStoreError: Error, LocalizedError, Equatable, Sendable {
    /// Caller attempted to persist an empty or whitespace-only token.
    case emptyToken
    /// Stored Keychain bytes could not be encoded or decoded as UTF-8.
    case unexpectedEncoding
    /// Underlying `Security.framework` call returned a non-success `OSStatus`.
    case keychainFailure(status: Int32)

    /// Human-readable error message surfaced in account configuration flows.
    public var errorDescription: String? {
        switch self {
        case .emptyToken:
            return "GitHub Personal Access Token cannot be empty."
        case .unexpectedEncoding:
            return "Could not decode token data from Keychain."
        case .keychainFailure(let status):
            return "Keychain operation failed with OSStatus \(status)."
        }
    }
}

/// Focused protocol abstracting secret token persistence so production uses
/// Apple Keychain (`Security.framework`) while unit tests use `InMemoryTokenStore`.
public protocol TokenStoreProtocol: Sendable {
    /// Saves or updates a token for `accountID`.
    ///
    /// - Parameters:
    ///   - token: Raw GitHub Personal Access Token (trimmed before persistence).
    ///   - accountID: Unique identifier of the owning ``GitHubAccount``.
    ///   - synchronizable: Pass `true` to opt into iCloud Keychain synchronization; `false` keeps the token local to this device.
    /// - Throws: ``TokenStoreError`` if the token is empty or Keychain persistence fails.
    func saveToken(_ token: String, for accountID: UUID, synchronizable: Bool) throws
    /// Reads the stored token for `accountID`, or `nil` if not present.
    ///
    /// - Parameter accountID: Unique identifier of the owning ``GitHubAccount``.
    /// - Returns: The stored token string, or `nil` when no item exists.
    /// - Throws: ``TokenStoreError`` if Keychain access or UTF-8 decoding fails.
    func readToken(for accountID: UUID) throws -> String?
    /// Deletes any stored token for `accountID`.
    ///
    /// - Parameter accountID: Unique identifier of the account whose token should be removed.
    /// - Throws: ``TokenStoreError`` if Keychain deletion fails with an unexpected status.
    func deleteToken(for accountID: UUID) throws
}

/// Apple `Security.framework` Keychain adapter storing GitHub Personal Access Tokens.
///
/// ```text
///   AccountCoordinator
///         |
///         v
///   KeychainTokenStore (kSecClassGenericPassword)
///     service: "com.wprangler.github"
///     account: "<accountID.uuidString>"
///     access : kSecAttrAccessibleWhenUnlockedThisDeviceOnly (default)
///              or kSecAttrAccessibleAfterFirstUnlock + synchronizable (opt-in)
/// ```
public final class KeychainTokenStore: TokenStoreProtocol, Sendable {
    /// Keychain service identifier scoping all wPRangler tokens.
    public let service: String

    /// Creates a Keychain store scoped under `service`.
    ///
    /// - Parameter service: `kSecAttrService` namespace scoping stored generic-password items.
    public init(service: String = "com.wprangler.github") {
        self.service = service
    }

    /// Saves or replaces a token in Apple Keychain under `service` and `accountID`.
    ///
    /// Deletes any prior entry across both local and synchronizable partitions first so toggling
    /// `synchronizable` never leaves duplicate Keychain items behind.
    ///
    /// - Parameters:
    ///   - token: Raw Personal Access Token (leading/trailing whitespace is trimmed).
    ///   - accountID: Account UUID used as `kSecAttrAccount`.
    ///   - synchronizable: When `true`, enables iCloud Keychain sync (`kSecAttrSynchronizable`); defaults to device-only.
    /// - Throws: ``TokenStoreError/emptyToken``, ``TokenStoreError/unexpectedEncoding``, or ``TokenStoreError/keychainFailure(status:)``.
    public func saveToken(_ token: String, for accountID: UUID, synchronizable: Bool = false) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TokenStoreError.emptyToken
        }
        guard let data = trimmed.data(using: .utf8) else {
            throw TokenStoreError.unexpectedEncoding
        }

        // Remove any prior item (including mismatched synchronizable flag) before inserting cleanly.
        try deleteToken(for: accountID)

        let accessibility: CFString = synchronizable
            ? kSecAttrAccessibleWhenUnlocked
            : kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.uuidString,
            kSecValueData as String: data,
            kSecAttrAccessible as String: accessibility
        ]
        if synchronizable {
            query[kSecAttrSynchronizable as String] = kCFBooleanTrue
        }

        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw TokenStoreError.keychainFailure(status: status)
        }
    }

    /// Reads a stored token from Apple Keychain matching either local or iCloud-synchronized items.
    ///
    /// - Parameter accountID: Account UUID used as `kSecAttrAccount`.
    /// - Returns: The UTF-8 decoded token, or `nil` if `errSecItemNotFound`.
    /// - Throws: ``TokenStoreError/keychainFailure(status:)`` or ``TokenStoreError/unexpectedEncoding``.
    public func readToken(for accountID: UUID) throws -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.uuidString,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            kSecReturnData as String: kCFBooleanTrue as Any,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)

        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw TokenStoreError.keychainFailure(status: status)
        }
        guard let data = result as? Data, let token = String(data: data, encoding: .utf8) else {
            throw TokenStoreError.unexpectedEncoding
        }
        return token
    }

    /// Deletes all local and iCloud-synchronized Keychain items matching `accountID`.
    ///
    /// Succeeds idempotently when no matching item exists (`errSecItemNotFound`).
    ///
    /// - Parameter accountID: Account UUID whose Keychain entry should be removed.
    /// - Throws: ``TokenStoreError/keychainFailure(status:)`` on unexpected Keychain errors.
    public func deleteToken(for accountID: UUID) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.uuidString,
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny
        ]

        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw TokenStoreError.keychainFailure(status: status)
        }
    }
}

/// Thread-safe in-memory token store for deterministic unit testing and SwiftUI previews.
public final class InMemoryTokenStore: TokenStoreProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [UUID: (token: String, synchronizable: Bool)] = [:]

    /// Creates an in-memory token store pre-populated with optional non-synchronizable tokens.
    ///
    /// - Parameter initialTokens: Mapping of account IDs to raw token strings.
    public init(initialTokens: [UUID: String] = [:]) {
        for (id, token) in initialTokens {
            storage[id] = (token, false)
        }
    }

    /// Trims and stores `token` in memory for `accountID`.
    ///
    /// - Parameters:
    ///   - token: Raw Personal Access Token.
    ///   - accountID: Owning account UUID.
    ///   - synchronizable: Recorded synchronization flag inspected via ``isSynchronizable(for:)``.
    /// - Throws: ``TokenStoreError/emptyToken`` if `token` is empty after trimming.
    public func saveToken(_ token: String, for accountID: UUID, synchronizable: Bool = false) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TokenStoreError.emptyToken
        }
        lock.lock()
        defer { lock.unlock() }
        storage[accountID] = (trimmed, synchronizable)
    }

    /// Returns the in-memory token stored for `accountID`, or `nil` if absent.
    ///
    /// - Parameter accountID: Owning account UUID.
    /// - Returns: Stored token string, if present.
    public func readToken(for accountID: UUID) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[accountID]?.token
    }

    /// Removes any in-memory token stored for `accountID`.
    ///
    /// - Parameter accountID: Owning account UUID.
    public func deleteToken(for accountID: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: accountID)
    }

    /// Returns whether the stored item opted into iCloud Keychain synchronization (for tests).
    ///
    /// - Parameter accountID: Owning account UUID.
    /// - Returns: `true` if saved with `synchronizable: true`; otherwise `false`.
    public func isSynchronizable(for accountID: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return storage[accountID]?.synchronizable ?? false
    }
}
