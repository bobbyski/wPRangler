// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Modal sheet for adding a new GitHub.com or GitHub Enterprise Server account into Apple Keychain.
public struct WPRAddAccountSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Shared store into which the verified GitHub account and Keychain token are added.
    @Bindable public var store: PRStore

    @State private var label: String = ""
    @State private var host: String = "github.com"
    @State private var token: String = ""
    @State private var preferredBrowser: AccountBrowserPreference = .system
    @State private var syncToiCloud: Bool = false
    @State private var isSaving: Bool = false
    @State private var errorMessage: String?

    /// Creates the modal Add Account sheet.
    ///
    /// - Parameter store: Central pull request store that verifies and saves the new account.
    public init(store: PRStore) {
        self.store = store
    }

    /// Form sheet capturing account label, host, Personal Access Token, and optional iCloud Keychain sync.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        ZStack {
            WPRWindowBackground()
            VStack(alignment: .leading, spacing: 14) {
                Text("Add GitHub Account")
                    .font(WPRMetrics.titleFont)
                    .foregroundStyle(palette.text)

                WPRCard {
                    VStack(alignment: .leading, spacing: 10) {
                        fieldRow("Label", placeholder: "Enterprise Corp or Personal", text: $label, palette: palette)
                        fieldRow("Host", placeholder: "github.com or github.corp.internal", text: $host, palette: palette)

                        VStack(alignment: .leading, spacing: 4) {
                            WPRSectionLabel("Personal Access Token (Stored in Apple Keychain)")
                            SecureField("ghp_… or github_pat_…", text: $token)
                                .textFieldStyle(.plain)
                                .font(WPRMetrics.monoFont)
                                .padding(8)
                                .background(
                                    RoundedRectangle(cornerRadius: WPRMetrics.radiusField)
                                        .fill(palette.field)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: WPRMetrics.radiusField)
                                        .strokeBorder(palette.lineStrong, lineWidth: 1)
                                )
                        }

                        #if os(macOS)
                        VStack(alignment: .leading, spacing: 4) {
                            WPRSectionLabel("External Browser for This Account")
                            WPRSegmentedControl(
                                options: AccountBrowserPreference.allCases,
                                selection: $preferredBrowser
                            ) { option in
                                Text(option.displayTitle)
                            }
                        }
                        #endif

                        Toggle("Sync token via iCloud Keychain (optional)", isOn: $syncToiCloud)
                            .toggleStyle(WPRToggleStyle())
                            .font(WPRMetrics.secondaryFont)
                            .foregroundStyle(palette.textSecondary)
                    }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(WPRMetrics.secondaryFont)
                        .foregroundStyle(palette.bad)
                }

                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }
                        .buttonStyle(WPRGlassButtonStyle())
                    Button {
                        save()
                    } label: {
                        HStack(spacing: 5) {
                            if isSaving { ProgressView().controlSize(.small) }
                            Text("Verify & Save to Keychain")
                        }
                    }
                    .buttonStyle(WPRPrimaryButtonStyle())
                    .disabled(isSaving || token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(18)
        }
        .frame(minWidth: 420, minHeight: 310)
    }

    /// Renders a labeled plain-text input row styled with Freebird field tokens.
    private func fieldRow(
        _ title: String,
        placeholder: String,
        text: Binding<String>,
        palette: WPRPalette
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            WPRSectionLabel(title)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(WPRMetrics.bodyFont)
                .padding(8)
                .background(
                    RoundedRectangle(cornerRadius: WPRMetrics.radiusField)
                        .fill(palette.field)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: WPRMetrics.radiusField)
                        .strokeBorder(palette.lineStrong, lineWidth: 1)
                )
        }
    }

    /// Verifies credentials against GitHub, persists the token to Keychain, and dismisses the sheet on success.
    private func save() {
        errorMessage = nil
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                _ = try await store.addAccount(
                    label: label.isEmpty ? host : label,
                    host: host,
                    token: token,
                    syncToiCloudKeychain: syncToiCloud,
                    preferredBrowser: preferredBrowser,
                    verifyConnection: true
                )
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// Modal sheet for adding a repository by typing `owner/repo` or picking from the account's GitHub repos.
public struct WPRAddRepositorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Shared store providing configured accounts, repository browsing, and watched-repo registration.
    @Bindable public var store: PRStore

    @State private var selectedAccountID: UUID?
    @State private var repoInput: String = ""
    @State private var remoteRepos: [RemoteRepositorySummary] = []
    @State private var isLoadingRepos: Bool = false
    @State private var errorMessage: String?

    /// Creates the modal Add Watched Repository sheet preselected to the first configured account.
    ///
    /// - Parameter store: Central pull request store managing accounts and watched repositories.
    public init(store: PRStore) {
        self.store = store
        self._selectedAccountID = State(initialValue: store.allAccounts.first?.id)
    }

    /// Currently selected GitHub account, falling back to the first available account.
    private var selectedAccount: GitHubAccount? {
        store.allAccounts.first(where: { $0.id == selectedAccountID }) ?? store.allAccounts.first
    }

    /// Form sheet allowing manual `owner/repo` entry or interactive browsing of accessible repositories.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        ZStack {
            WPRWindowBackground()
            VStack(alignment: .leading, spacing: 14) {
                Text("Add Watched Repository")
                    .font(WPRMetrics.titleFont)
                    .foregroundStyle(palette.text)

                if store.allAccounts.isEmpty {
                    WPRCard {
                        Text("Add a GitHub account in Settings › Accounts before watching repositories.")
                            .font(WPRMetrics.bodyFont)
                            .foregroundStyle(palette.textSecondary)
                    }
                } else {
                    WPRCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                WPRSectionLabel("Account")
                                Spacer()
                                Picker("Account", selection: $selectedAccountID) {
                                    ForEach(store.allAccounts) { acct in
                                        Text("\(acct.label) (\(acct.host))").tag(Optional(acct.id))
                                    }
                                }
                                .labelsHidden()
                            }

                            VStack(alignment: .leading, spacing: 4) {
                                WPRSectionLabel("Repository (owner/repo or URL)")
                                HStack(spacing: 8) {
                                    TextField("e.g. core/auth-svc", text: $repoInput)
                                        .textFieldStyle(.plain)
                                        .font(WPRMetrics.monoFont)
                                        .padding(8)
                                        .background(RoundedRectangle(cornerRadius: WPRMetrics.radiusField).fill(palette.field))
                                        .overlay(RoundedRectangle(cornerRadius: WPRMetrics.radiusField).strokeBorder(palette.lineStrong, lineWidth: 1))

                                    Button("Browse") {
                                        loadRemoteRepos()
                                    }
                                    .buttonStyle(WPRGlassButtonStyle())
                                    .disabled(isLoadingRepos)
                                }
                            }

                            if isLoadingRepos {
                                HStack(spacing: 6) {
                                    ProgressView().controlSize(.small)
                                    Text("Fetching accessible repositories…")
                                        .font(WPRMetrics.captionFont)
                                        .foregroundStyle(palette.textDim)
                                }
                            } else if !remoteRepos.isEmpty {
                                ScrollView {
                                    VStack(spacing: 4) {
                                        ForEach(remoteRepos) { repo in
                                            Button {
                                                repoInput = repo.fullName
                                            } label: {
                                                HStack {
                                                    Text(repo.fullName)
                                                        .font(WPRMetrics.monoSmallFont)
                                                        .foregroundStyle(palette.secondary)
                                                    if repo.isPrivate {
                                                        WPRChip("Private", tone: .neutral)
                                                    }
                                                    Spacer()
                                                }
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 5)
                                                .background(
                                                    RoundedRectangle(cornerRadius: 6)
                                                        .fill(repoInput == repo.fullName ? palette.accentWash : palette.surfaceOpaque)
                                                )
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                }
                                .frame(maxHeight: 150)
                            }
                        }
                    }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .font(WPRMetrics.secondaryFont)
                        .foregroundStyle(palette.bad)
                }

                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }
                        .buttonStyle(WPRGlassButtonStyle())
                    Button("Add Repository") {
                        addManualRepo()
                    }
                    .buttonStyle(WPRPrimaryButtonStyle())
                    .disabled(selectedAccount == nil || repoInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(18)
        }
        .frame(minWidth: 440, minHeight: 280)
    }

    /// Fetches repositories accessible to `selectedAccount` for quick selection in the sheet.
    private func loadRemoteRepos() {
        guard let account = selectedAccount else { return }
        errorMessage = nil
        isLoadingRepos = true
        Task {
            defer { isLoadingRepos = false }
            do {
                remoteRepos = try await store.fetchAccessibleRepositories(for: account)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Validates the entered repository slug or URL, adds it to watched repositories, and triggers a sync.
    private func addManualRepo() {
        guard let account = selectedAccount else { return }
        guard let parsed = WatchedRepository.parseOwnerAndName(from: repoInput) else {
            errorMessage = "Enter a valid owner/repo slug or GitHub repository URL."
            return
        }
        store.addWatchedRepository(accountID: account.id, owner: parsed.owner, name: parsed.name)
        Task { await store.syncAll() }
        dismiss()
    }
}

/// Small modal sheet for naming and pinning the active filter specification into the sidebar.
public struct WPRSaveFilterSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Shared store whose active `filterSpec` will be persisted under the entered name.
    @Bindable public var store: PRStore
    @State private var name: String = ""

    /// Creates the modal Save Filter View sheet.
    ///
    /// - Parameter store: Central pull request store that saves the active filter into the sidebar.
    public init(store: PRStore) {
        self.store = store
    }

    /// Compact form sheet prompting for a filter name and saving the current filter specification.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        ZStack {
            WPRWindowBackground()
            VStack(alignment: .leading, spacing: 14) {
                Text("Save Filter View")
                    .font(WPRMetrics.titleFont)
                    .foregroundStyle(palette.text)

                WPRCard {
                    VStack(alignment: .leading, spacing: 6) {
                        WPRSectionLabel("Filter Name")
                        TextField("e.g. Security Team Urgent", text: $name)
                            .textFieldStyle(.plain)
                            .font(WPRMetrics.bodyFont)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: WPRMetrics.radiusField).fill(palette.field))
                            .overlay(RoundedRectangle(cornerRadius: WPRMetrics.radiusField).strokeBorder(palette.lineStrong, lineWidth: 1))
                    }
                }

                HStack {
                    Spacer()
                    Button("Cancel") { dismiss() }
                        .buttonStyle(WPRGlassButtonStyle())
                    Button("Save to Sidebar") {
                        store.saveCurrentFilter(named: name)
                        dismiss()
                    }
                    .buttonStyle(WPRPrimaryButtonStyle())
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(18)
        }
        .frame(minWidth: 360, minHeight: 190)
    }
}
