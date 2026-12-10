// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Settings › Accounts view managing Keychain-backed GitHub accounts (github.com & GHE)
/// and the macOS-only opt-in Home Directory Discovery toggle (strictly OFF by default).
public struct WPRAccountsSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Shared store managing Keychain accounts, connection tests, and optional dotfile discovery.
    @Bindable public var store: PRStore
    /// Callback presenting the modal Add Account sheet.
    public var onAddAccount: () -> Void
    @State private var importError: String?

    /// Creates the Settings › Accounts view.
    ///
    /// - Parameters:
    ///   - store: Central pull request store backing account persistence and verification.
    ///   - onAddAccount: Closure invoked when the user clicks **+ Add Account…**.
    public init(store: PRStore, onAddAccount: @escaping () -> Void) {
        self.store = store
        self.onAddAccount = onAddAccount
    }

    /// Scrollable account management cards for Keychain credentials and macOS home directory discovery.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Card 1: Apple Keychain Accounts
                WPRCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            WPRSectionLabel("Keychain Accounts (Apple Security.framework)")
                            Spacer()
                            Button("Test All") {
                                Task {
                                    for account in store.allAccounts {
                                        await store.testAccountConnection(account)
                                    }
                                }
                            }
                            .buttonStyle(WPRGlassButtonStyle(compact: true))
                            .disabled(store.allAccounts.isEmpty)

                            Button("+ Add Account…", action: onAddAccount)
                                .buttonStyle(WPRPrimaryButtonStyle())
                        }

                        if store.keychainAccounts.isEmpty {
                            Text("No Keychain accounts configured yet. Add a github.com or GitHub Enterprise Server Personal Access Token.")
                                .font(WPRMetrics.secondaryFont)
                                .foregroundStyle(palette.textDim)
                                .padding(.vertical, 6)
                        } else {
                            ForEach(store.keychainAccounts) { account in
                                accountRow(account, palette: palette)
                            }
                        }
                    }
                }

                // Card 2: macOS-only Home Directory Discovery (OFF by default)
                #if os(macOS)
                WPRCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 3) {
                                WPRSectionLabel("Home Directory Discovery (macOS Only)")
                                Text("Read GitHub tokens from home directory files")
                                    .font(WPRMetrics.bodySemiboldFont)
                                    .foregroundStyle(palette.text)
                            }
                            Spacer()
                            if !store.preferences.discoverHomeDirectoryTokens {
                                WPRChip("OFF BY DEFAULT", tone: .neutral)
                            }
                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { store.preferences.discoverHomeDirectoryTokens },
                                    set: { store.setHomeDirectoryDiscoveryEnabled($0) }
                                )
                            )
                            .labelsHidden()
                            .toggleStyle(WPRToggleStyle())
                            .accessibilityLabel("Discover GitHub tokens from home directory files")
                        }

                        Text("When enabled, wPRangler performs a read-only scan of ~/.config/gh/hosts.yml, ~/.git-credentials, and ~/.netrc. Existing Keychain accounts always take precedence, and turning this off immediately clears discovered tokens from memory.")
                            .font(WPRMetrics.captionFont)
                            .foregroundStyle(palette.textSecondary)

                        if store.preferences.discoverHomeDirectoryTokens {
                            Divider().overlay(palette.line)
                            if store.discoveredDotfileAccounts.isEmpty {
                                Text("No additional GitHub credentials found in ~/.config/gh/hosts.yml, ~/.git-credentials, or ~/.netrc.")
                                    .font(WPRMetrics.captionFont)
                                    .foregroundStyle(palette.textDim)
                            } else {
                                ForEach(store.discoveredDotfileAccounts) { discovered in
                                    discoveredRow(discovered, palette: palette)
                                }
                            }
                        }

                        if let importError {
                            Text(importError)
                                .font(WPRMetrics.captionFont)
                                .foregroundStyle(palette.bad)
                        }
                    }
                }
                #endif
            }
            .padding(16)
        }
    }

    /// Renders a Keychain-backed account row with connection status, browser preference, isolated cookie clear, Test, and Remove actions.
    private func accountRow(_ account: GitHubAccount, palette: WPRPalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(account.label)
                            .font(WPRMetrics.bodySemiboldFont)
                            .foregroundStyle(palette.text)
                        Text(account.host)
                            .font(WPRMetrics.monoSmallFont)
                            .foregroundStyle(palette.secondary)
                    }
                    let teamCount = store.teamMemberships.filter { $0.accountID == account.id }.count
                    Text(verbatim: "@\(account.login.isEmpty ? "unverified" : account.login) · \(teamCount) teams · Stored in Keychain")
                        .font(WPRMetrics.monoSmallFont)
                        .foregroundStyle(palette.textDim)
                }
                Spacer()

                WPRChip(
                    account.connectionStatus.label,
                    tone: account.connectionStatus == .connected ? .ok : (account.connectionStatus == .authFailed ? .bad : .neutral),
                    showDot: true
                )

                Button("Test") {
                    Task { await store.testAccountConnection(account) }
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))

                Button("Remove") {
                    store.removeAccount(account)
                }
                .buttonStyle(WPRGlassButtonStyle(isDestructive: true, compact: true))
            }

            HStack(spacing: 8) {
                #if os(macOS)
                Text("External Browser")
                    .font(WPRMetrics.captionFont)
                    .foregroundStyle(palette.textSecondary)

                WPRSegmentedControl(
                    options: AccountBrowserPreference.allCases,
                    selection: Binding(
                        get: { store.preferredBrowser(for: account.id) },
                        set: { store.updateAccountBrowser(account.id, browser: $0) }
                    )
                ) { option in
                    Text(option.displayTitle)
                }
                #endif

                Spacer()

                Button("Clear Web Cookies") {
                    Task {
                        await WPRPlatformBridge.clearIsolatedWebSession(for: account.id)
                    }
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))
                .help("Clear isolated embedded WKWebView cookies and session data for \(account.label)")
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusControl, style: .continuous)
                .fill(palette.surfaceOpaque)
        )
        .overlay(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusControl, style: .continuous)
                .strokeBorder(palette.line, lineWidth: 1)
                .allowsHitTesting(false)
        )
    }

    /// Renders a read-only home-directory-discovered credential row with browser preference and Import to Keychain action.
    private func discoveredRow(_ discovered: GitHubAccount, palette: WPRPalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(discovered.host)
                            .font(WPRMetrics.monoFont)
                            .foregroundStyle(palette.secondary)
                        WPRChip(discovered.source.displayBadge, tone: .violet, monospaced: true)
                    }
                    Text("Login: \(discovered.login.isEmpty ? "(resolved on sync)" : "@\(discovered.login)") · Read-Only")
                        .font(WPRMetrics.captionFont)
                        .foregroundStyle(palette.textDim)
                }
                Spacer()
                Button("Import to Keychain") {
                    do {
                        importError = nil
                        try store.importDiscoveredAccount(discovered)
                    } catch {
                        importError = error.localizedDescription
                    }
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))
            }

            #if os(macOS)
            HStack(spacing: 8) {
                Text("External Browser")
                    .font(WPRMetrics.captionFont)
                    .foregroundStyle(palette.textSecondary)

                WPRSegmentedControl(
                    options: AccountBrowserPreference.allCases,
                    selection: Binding(
                        get: { store.preferredBrowser(for: discovered.id) },
                        set: { store.updateAccountBrowser(discovered.id, browser: $0) }
                    )
                ) { option in
                    Text(option.displayTitle)
                }
                Spacer()
            }
            #endif
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusControl, style: .continuous)
                .fill(palette.surfaceSunken)
        )
        .overlay(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusControl, style: .continuous)
                .strokeBorder(palette.line, lineWidth: 1)
                .allowsHitTesting(false)
        )
    }
}
