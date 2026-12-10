// SPDX-License-Identifier: MIT

import Foundation
import Testing
@testable import WPRanglerCore

@Suite("AccountCoordinator & Keychain Precedence")
struct AccountCoordinatorTests {
    private struct StubScanner: HomeDotfileScanning {
        let items: [DiscoveredHomeCredential]
        func scan(in homeDirectoryURL: URL) -> [DiscoveredHomeCredential] { items }
    }

    @Test("Normalizes github.com and GitHub Enterprise Server URLs")
    func normalizesHosts() {
        let gh = GitHubHostNormalizer.normalize(host: "https://github.com/org/repo")
        #expect(gh.host == "github.com")
        #expect(gh.apiBaseURL.absoluteString == "https://api.github.com")
        #expect(gh.webBaseURL.absoluteString == "https://github.com")

        let ghe = GitHubHostNormalizer.normalize(host: "github.corp.internal")
        #expect(ghe.host == "github.corp.internal")
        #expect(ghe.apiBaseURL.absoluteString == "https://github.corp.internal/api/v3")
        #expect(ghe.webBaseURL.absoluteString == "https://github.corp.internal")
    }

    @Test("Keychain accounts override dotfile discoveries and disabling clears ephemeral memory")
    func keychainPrecedenceAndOptInToggle() throws {
        let tokenStore = InMemoryTokenStore()
        let scanner = StubScanner(items: [
            DiscoveredHomeCredential(
                host: "github.com",
                login: "bobby",
                token: "ghp_dotfile_shadowed",
                source: .ghHostsYAML,
                sourcePath: "~/.config/gh/hosts.yml"
            ),
            DiscoveredHomeCredential(
                host: "github.corp.internal",
                login: "corp-bobby",
                token: "ghp_dotfile_corp",
                source: .netrc,
                sourcePath: "~/.netrc"
            )
        ])

        let coordinator = AccountCoordinator(tokenStore: tokenStore, dotfileScanner: scanner)
        let keychainAccount = try coordinator.addKeychainAccount(
            label: "Personal",
            host: "github.com",
            login: "bobby",
            token: "ghp_keychain_wins",
            syncToiCloudKeychain: false
        )

        // Default preference is OFF — must return zero discovered accounts.
        #expect(AppPreferences.default.discoverHomeDirectoryTokens == false)
        let whenOff = coordinator.refreshDotfileDiscovery(isEnabled: false, existingKeychainAccounts: [keychainAccount])
        #expect(whenOff.isEmpty)

        // Opt-in ON — github.com/bobby is shadowed by Keychain; only corp-bobby appears.
        let whenOn = coordinator.refreshDotfileDiscovery(isEnabled: true, existingKeychainAccounts: [keychainAccount])
        #expect(whenOn.count == 1)
        #expect(whenOn[0].host == "github.corp.internal")
        #expect(try coordinator.token(for: whenOn[0]) == "ghp_dotfile_corp")
        #expect(try coordinator.token(for: keychainAccount) == "ghp_keychain_wins")

        // Turning OFF clears ephemeral dotfile tokens immediately while Keychain stays intact.
        let afterDisable = coordinator.refreshDotfileDiscovery(isEnabled: false, existingKeychainAccounts: [keychainAccount])
        #expect(afterDisable.isEmpty)
        #expect(try coordinator.token(for: whenOn[0]) == nil)
        #expect(try coordinator.token(for: keychainAccount) == "ghp_keychain_wins")
    }

    @Test("Importing a discovered dotfile account promotes it into Keychain")
    func importToKeychainPromotion() throws {
        let tokenStore = InMemoryTokenStore()
        let scanner = StubScanner(items: [
            DiscoveredHomeCredential(
                host: "github.corp.internal",
                login: "bobby",
                token: "ghp_imported_secret",
                source: .ghHostsYAML,
                sourcePath: "~/.config/gh/hosts.yml"
            )
        ])

        let coordinator = AccountCoordinator(tokenStore: tokenStore, dotfileScanner: scanner)
        let discovered = coordinator.refreshDotfileDiscovery(isEnabled: true, existingKeychainAccounts: [])
        #expect(discovered.count == 1)

        let promoted = try coordinator.importDiscoveredAccountToKeychain(discovered[0], label: "Enterprise")
        #expect(promoted.source == .keychain)
        #expect(promoted.label == "Enterprise")
        #expect(try tokenStore.readToken(for: promoted.id) == "ghp_imported_secret")
        #expect(tokenStore.isSynchronizable(for: promoted.id) == false)
    }

    @Test("Per-account browser preference persists cleanly and PR displayNumber omits commas")
    func accountBrowserPreferenceAndPRNumberFormatting() throws {
        #expect(AccountBrowserPreference.allCases == [.system, .safari, .chrome, .firefox, .edge])
        #expect(AccountBrowserPreference.system.macOSBundleIdentifier == nil)
        #expect(AccountBrowserPreference.safari.macOSBundleIdentifier == "com.apple.Safari")
        #expect(AccountBrowserPreference.chrome.macOSBundleIdentifier == "com.google.Chrome")
        #expect(AccountBrowserPreference.firefox.macOSBundleIdentifier == "org.mozilla.firefox")
        #expect(AccountBrowserPreference.edge.macOSBundleIdentifier == "com.microsoft.edgemac")

        let account = GitHubAccount(
            label: "Enterprise",
            host: "github.corp.internal",
            login: "bobby",
            preferredBrowser: .chrome
        )
        let data = try JSONEncoder().encode(account)
        let decoded = try JSONDecoder().decode(GitHubAccount.self, from: data)
        #expect(decoded.preferredBrowser == .chrome)

        // Verify PR numbers >= 1000 never include locale grouping commas.
        let pr = PullRequest(
            accountID: account.id,
            repositoryID: UUID(),
            repositoryFullName: "core/auth-svc",
            number: 12345,
            title: "Large PR number test",
            authorLogin: "bobby",
            htmlURL: URL(string: "https://github.corp.internal/core/auth-svc/pull/12345")!
        )
        #expect(pr.displayNumber == "#12345")
        #expect(!pr.displayNumber.contains(","))
    }
}
