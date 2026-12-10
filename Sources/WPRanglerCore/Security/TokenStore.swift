// SPDX-License-Identifier: MIT

import Foundation
import Security

/// Errors raised when reading, writing, or removing tokens in Apple Keychain.
public enum TokenStoreError: Error, LocalizedError, Equatable, Sendable {
    case emptyToken
    case unexpectedEncoding
    case keychainFailure(status: Int32)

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
    func saveToken(_ token: String, for accountID: UUID, synchronizable: Bool) throws
    /// Reads the stored token for `accountID`, or `nil` if not present.
    func readToken(for accountID: UUID) throws -> String?
    /// Deletes any stored token for `accountID`.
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
    public init(service: String = "com.wprangler.github") {
        self.service = service
    }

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

    public init(initialTokens: [UUID: String] = [:]) {
        for (id, token) in initialTokens {
            storage[id] = (token, false)
        }
    }

    public func saveToken(_ token: String, for accountID: UUID, synchronizable: Bool = false) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw TokenStoreError.emptyToken
        }
        lock.lock()
        defer { lock.unlock() }
        storage[accountID] = (trimmed, synchronizable)
    }

    public func readToken(for accountID: UUID) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[accountID]?.token
    }

    public func deleteToken(for accountID: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: accountID)
    }

    /// Returns whether the stored item opted into iCloud Keychain synchronization (for tests).
    public func isSynchronizable(for accountID: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return storage[accountID]?.synchronizable ?? false
    }
}
