// SPDX-License-Identifier: MIT

import Foundation

/// A single GitHub credential entry discovered from a macOS home-directory file.
///
/// Kept ephemeral in memory only when the user explicitly opts in via Settings › Accounts.
public struct DiscoveredHomeCredential: Sendable, Equatable, Hashable {
    /// Normalized GitHub host (e.g., `"github.com"` or `"github.corp.internal"`).
    public let host: String
    /// Login name found in the credential file (may be empty if omitted).
    public let login: String
    /// Raw Personal Access Token / OAuth token parsed from the file.
    public let token: String
    /// Which credential file format produced this entry.
    public let source: CredentialSource
    /// Expanded file path where this entry was read from (display provenance only).
    public let sourcePath: String

    /// Deduplication key combining lowercased host and login.
    public var identityKey: String {
        "\(host.lowercased())::\(login.lowercased())"
    }

    public init(
        host: String,
        login: String,
        token: String,
        source: CredentialSource,
        sourcePath: String
    ) {
        self.host = GitHubHostNormalizer.normalize(host: host).host
        self.login = login.trimmingCharacters(in: .whitespacesAndNewlines)
        self.token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        self.source = source
        self.sourcePath = sourcePath
    }
}

/// Protocol enabling deterministic unit testing of home-directory credential discovery.
public protocol HomeDotfileScanning: Sendable {
    /// Scans standard Git and GitHub CLI files inside `homeDirectoryURL` in precedence order.
    func scan(in homeDirectoryURL: URL) -> [DiscoveredHomeCredential]
}

/// Pure-Swift, zero-dependency read-only scanner for standard Git & GitHub CLI home-directory files.
///
/// Precedence order (first match wins per `host::login`):
/// ```text
///   1. ~/.config/gh/hosts.yml   (GitHub CLI hosts file — pure Swift indentation parser)
///   2. ~/.git-credentials       (Git credential store — RFC 3986 URL lines)
///   3. ~/.netrc                 (Standard netrc machine/login/password blocks)
/// ```
///
/// Security contract:
/// - **Never** runs unless `AppPreferences.discoverHomeDirectoryTokens == true` (OFF by default).
/// - Strictly read-only; never creates, touches, or writes to any file in `$HOME`.
/// - Zero external YAML or regex library dependencies.
public struct HomeDotfileScanner: HomeDotfileScanning, Sendable {
    public init() {}

    /// Scans `$HOME` (or a test fixture directory) for GitHub credentials in precedence order.
    public func scan(in homeDirectoryURL: URL) -> [DiscoveredHomeCredential] {
        var discovered: [DiscoveredHomeCredential] = []
        var seenKeys: Set<String> = []

        func appendUnique(_ items: [DiscoveredHomeCredential]) {
            for item in items where !item.token.isEmpty {
                let key = item.identityKey
                if seenKeys.insert(key).inserted {
                    discovered.append(item)
                }
            }
        }

        let ghHostsURL = homeDirectoryURL
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent("gh", isDirectory: true)
            .appendingPathComponent("hosts.yml", isDirectory: false)
        if let content = try? String(contentsOf: ghHostsURL, encoding: .utf8) {
            appendUnique(Self.parseGHHostsYAML(content, sourcePath: ghHostsURL.path))
        }

        let gitCredentialsURL = homeDirectoryURL
            .appendingPathComponent(".git-credentials", isDirectory: false)
        if let content = try? String(contentsOf: gitCredentialsURL, encoding: .utf8) {
            appendUnique(Self.parseGitCredentials(content, sourcePath: gitCredentialsURL.path))
        }

        let netrcURL = homeDirectoryURL
            .appendingPathComponent(".netrc", isDirectory: false)
        if let content = try? String(contentsOf: netrcURL, encoding: .utf8) {
            appendUnique(Self.parseNetrc(content, sourcePath: netrcURL.path))
        }

        return discovered
    }

    // MARK: - 1. ~/.config/gh/hosts.yml (Pure Swift Line Parser)

    /// Parses GitHub CLI's `hosts.yml` format without external YAML libraries.
    ///
    /// Supports both classic `oauth_token:` at host indentation and `users:` nested blocks.
    public static func parseGHHostsYAML(_ content: String, sourcePath: String) -> [DiscoveredHomeCredential] {
        var results: [DiscoveredHomeCredential] = []
        var currentHost: String?
        var hostUser: String = ""
        var hostToken: String = ""
        var inUsersBlock = false
        var nestedUser: String?

        func flushCurrentHost() {
            if let host = currentHost, !hostToken.isEmpty {
                results.append(DiscoveredHomeCredential(
                    host: host,
                    login: hostUser,
                    token: hostToken,
                    source: .ghHostsYAML,
                    sourcePath: sourcePath
                ))
            }
            hostUser = ""
            hostToken = ""
            inUsersBlock = false
            nestedUser = nil
        }

        for rawLine in content.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }

            let indent = rawLine.prefix(while: { $0 == " " || $0 == "\t" }).count

            // Top-level host block: e.g., "github.com:" or "github.corp.internal:"
            if indent == 0, trimmed.hasSuffix(":") {
                flushCurrentHost()
                let hostCandidate = String(trimmed.dropLast())
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                currentHost = hostCandidate.isEmpty ? nil : hostCandidate
                continue
            }

            guard let host = currentHost else { continue }

            guard let colonIndex = trimmed.firstIndex(of: ":") else { continue }
            let key = String(trimmed[..<colonIndex]).trimmingCharacters(in: .whitespaces)
            let rawValue = String(trimmed[trimmed.index(after: colonIndex)...])
                .trimmingCharacters(in: .whitespaces)
            let value = stripYAMLQuotesAndComment(rawValue)

            if indent <= 2 {
                if key == "users" && value.isEmpty {
                    inUsersBlock = true
                    nestedUser = nil
                } else {
                    inUsersBlock = false
                    nestedUser = nil
                    if key == "user" {
                        hostUser = value
                    } else if key == "oauth_token" {
                        hostToken = value
                    }
                }
            } else if inUsersBlock {
                if value.isEmpty {
                    nestedUser = key.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
                } else if key == "oauth_token", let user = nestedUser, !value.isEmpty {
                    results.append(DiscoveredHomeCredential(
                        host: host,
                        login: user,
                        token: value,
                        source: .ghHostsYAML,
                        sourcePath: sourcePath
                    ))
                }
            }
        }

        flushCurrentHost()
        return results
    }

    // MARK: - 2. ~/.git-credentials (RFC 3986 URL Lines)

    /// Parses `~/.git-credentials` lines of the form `https://user:token@host`.
    public static func parseGitCredentials(_ content: String, sourcePath: String) -> [DiscoveredHomeCredential] {
        var results: [DiscoveredHomeCredential] = []

        for rawLine in content.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("#") else { continue }
            guard let components = URLComponents(string: trimmed),
                  let host = components.host, !host.isEmpty,
                  let password = components.password, !password.isEmpty else {
                continue
            }

            let login = components.user ?? ""
            results.append(DiscoveredHomeCredential(
                host: host,
                login: login,
                token: password,
                source: .gitCredentials,
                sourcePath: sourcePath
            ))
        }

        return results
    }

    // MARK: - 3. ~/.netrc (Standard machine/login/password Tokens)

    /// Parses `~/.netrc` files supporting both single-line and multi-line `machine` entries.
    public static func parseNetrc(_ content: String, sourcePath: String) -> [DiscoveredHomeCredential] {
        let tokens = tokenizeNetrc(content)
        var results: [DiscoveredHomeCredential] = []

        var currentMachine: String?
        var currentLogin: String = ""
        var currentPassword: String = ""

        func flushMachine() {
            if let machine = currentMachine, !currentPassword.isEmpty {
                results.append(DiscoveredHomeCredential(
                    host: machine,
                    login: currentLogin,
                    token: currentPassword,
                    source: .netrc,
                    sourcePath: sourcePath
                ))
            }
            currentMachine = nil
            currentLogin = ""
            currentPassword = ""
        }

        var index = 0
        while index < tokens.count {
            let word = tokens[index]
            switch word {
            case "machine":
                flushMachine()
                if index + 1 < tokens.count {
                    currentMachine = tokens[index + 1]
                    index += 2
                    continue
                }
            case "default":
                flushMachine()
            case "login":
                if index + 1 < tokens.count {
                    currentLogin = tokens[index + 1]
                    index += 2
                    continue
                }
            case "password":
                if index + 1 < tokens.count {
                    currentPassword = tokens[index + 1]
                    index += 2
                    continue
                }
            case "account":
                if index + 1 < tokens.count {
                    index += 2
                    continue
                }
            default:
                break
            }
            index += 1
        }

        flushMachine()
        return results
    }

    // MARK: - Private Helpers

    private static func stripYAMLQuotesAndComment(_ raw: String) -> String {
        var value = raw
        // Strip inline comments outside quotes.
        if !value.hasPrefix("\"") && !value.hasPrefix("'") {
            if let hashRange = value.range(of: " #") {
                value = String(value[..<hashRange.lowerBound])
            }
        }
        value = value.trimmingCharacters(in: .whitespaces)
        if (value.hasPrefix("\"") && value.hasSuffix("\"")) ||
            (value.hasPrefix("'") && value.hasSuffix("'")) {
            if value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
        }
        return value.trimmingCharacters(in: .whitespaces)
    }

    private static func tokenizeNetrc(_ content: String) -> [String] {
        var result: [String] = []
        for rawLine in content.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            // Stop parsing macdef macro blocks if present.
            if trimmed.hasPrefix("macdef") { break }

            var current = ""
            var inQuotes = false
            for char in trimmed {
                if char == "\"" {
                    inQuotes.toggle()
                } else if char.isWhitespace && !inQuotes {
                    if !current.isEmpty {
                        result.append(current)
                        current = ""
                    }
                } else {
                    current.append(char)
                }
            }
            if !current.isEmpty {
                result.append(current)
            }
        }
        return result
    }
}
