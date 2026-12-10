// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import WPRanglerCore

@Suite("LocalCacheStore Hygiene & Round-Trip")
struct LocalCacheStoreTests {
    @Test("Persists non-secret metadata cleanly and strips ephemeral dotfile accounts")
    func stripsDotfileAccountsAndPersistsSafely() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("wprangler-cache-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = LocalCacheStore(fileURL: tempURL)
        let keychainAcct = GitHubAccount(label: "Corp", host: "github.corp.internal", login: "bobby", source: .keychain)
        let dotfileAcct = GitHubAccount(label: "Dotfile", host: "github.com", login: "bobby", source: .ghHostsYAML)
        let repo = WatchedRepository(accountID: keychainAcct.id, owner: "core", name: "auth-svc", lastETag: "W/\"abc\"")

        let snapshot = LocalCacheSnapshot(
            keychainAccounts: [keychainAcct, dotfileAcct],
            watchedRepositories: [repo],
            pullRequests: [],
            teamMemberships: [TeamMembership(accountID: keychainAcct.id, organization: "core", slug: "sec", name: "Sec")],
            savedFilters: [SavedFilter(name: "Security", spec: FilterSpec(includedLabels: ["security"]))],
            preferences: .default
        )

        try store.save(snapshot)
        let rawJSON = try String(contentsOf: tempURL, encoding: .utf8)
        #expect(!rawJSON.contains("ghp_"))

        let reloaded = try store.load()
        #expect(reloaded.keychainAccounts.count == 1)
        #expect(reloaded.keychainAccounts[0].source == .keychain)
        #expect(reloaded.watchedRepositories.count == 1)
        #expect(reloaded.watchedRepositories[0].lastETag == "W/\"abc\"")
        #expect(reloaded.savedFilters.count == 1)
        #expect(reloaded.preferences.discoverHomeDirectoryTokens == false)
    }
}
