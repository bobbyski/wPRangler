// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Settings pane for managing custom pull request approval rules (both flat approval totals
/// and multi-group quotas such as 2 Company + 1 Consulting approvals).
public struct WPRApprovalRulesSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Shared store owning persisted approval rules and connected GitHub accounts.
    @Bindable public var store: PRStore

    @State private var editingRule: ApprovalRule?
    @State private var isCreatingNewRule: Bool = false

    /// Creates the Approval Rules settings pane.
    ///
    /// - Parameter store: Central ``PRStore`` owning configured rules and accounts.
    public init(store: PRStore) {
        self.store = store
    }

    /// Renders the approval rules list, quick-start template action, and rule editor sheet.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                WPRCard {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            WPRSectionLabel("Approval Rules (\(store.approvalRules.count))")
                            Spacer()
                            Button("+ 2 Company + 1 Consulting") {
                                isCreatingNewRule = true
                                editingRule = ApprovalRule.companyAndConsultingTemplate(
                                    accountID: store.allAccounts.first?.id
                                )
                            }
                            .buttonStyle(WPRGlassButtonStyle(compact: true))
                            .help("Start from a 2 Company + 1 Consulting approval rule template")

                            Button("+ Add Rule…") {
                                isCreatingNewRule = true
                                editingRule = ApprovalRule(
                                    name: "",
                                    accountID: nil,
                                    repositoryPattern: nil,
                                    minimumTotalApprovals: 2,
                                    groups: []
                                )
                            }
                            .buttonStyle(WPRPrimaryButtonStyle())
                        }

                        Text("Define required approval counts globally, per GitHub account, or per repository (supporting wildcards like org/*). When multiple rules match a PR, the most specific rule applies.")
                            .font(WPRMetrics.captionFont)
                            .foregroundStyle(palette.textDim)

                        if store.approvalRules.isEmpty {
                            Text("No custom approval rules configured yet. Pull requests still display live approval counts (e.g., 2 ✓) and any branch-protection minimum.")
                                .font(WPRMetrics.secondaryFont)
                                .foregroundStyle(palette.textDim)
                                .padding(.top, 4)
                        } else {
                            ForEach(store.approvalRules) { rule in
                                ruleRow(rule, palette: palette)
                            }
                        }
                    }
                }
            }
            .padding(16)
        }
        .sheet(item: $editingRule) { rule in
            WPRApprovalRuleEditorSheet(
                initialRule: rule,
                accounts: store.allAccounts,
                isNew: isCreatingNewRule
            ) { saved in
                if isCreatingNewRule {
                    store.addApprovalRule(saved)
                } else {
                    store.updateApprovalRule(saved)
                }
            }
        }
    }

    /// Renders a single configured rule row with scope chips, group requirements, and Edit/Delete actions.
    private func ruleRow(_ rule: ApprovalRule, palette: WPRPalette) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Toggle("", isOn: Binding(
                    get: { rule.isEnabled },
                    set: { enabled in
                        var updated = rule
                        updated.isEnabled = enabled
                        store.updateApprovalRule(updated)
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(rule.name)
                            .font(WPRMetrics.bodySemiboldFont)
                            .foregroundStyle(rule.isEnabled ? palette.text : palette.textDim)
                        WPRChip("\(String(rule.effectiveRequiredTotal)) required", tone: .ok, monospaced: true)
                    }
                    HStack(spacing: 5) {
                        if let accountID = rule.accountID,
                           let acct = store.allAccounts.first(where: { $0.id == accountID }) {
                            WPRChip(acct.label, tone: .violet)
                        } else {
                            WPRChip("All Accounts", tone: .neutral)
                        }
                        let repo = (rule.repositoryPattern ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                        if !repo.isEmpty {
                            WPRChip(repo, tone: .info, monospaced: true)
                        } else {
                            WPRChip("All Repos", tone: .neutral)
                        }
                    }
                }

                Spacer()

                Button("Edit") {
                    isCreatingNewRule = false
                    editingRule = rule
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))

                Button("Delete") {
                    store.deleteApprovalRule(rule)
                }
                .buttonStyle(WPRGlassButtonStyle(isDestructive: true, compact: true))
            }

            if !rule.groups.isEmpty {
                FlowChipLayout(spacing: 6) {
                    ForEach(rule.groups) { group in
                        let matchers = Self.matcherSummary(for: group)
                        WPRChip(
                            "\(group.name): \(String(group.requiredCount)) (\(matchers))",
                            tone: .ember
                        )
                    }
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                .fill(palette.surfaceOpaque)
        )
        .overlay(
            RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                .strokeBorder(palette.line, lineWidth: 1)
        )
    }

    /// Formats a concise matcher summary for a group requirement chip.
    private static func matcherSummary(for group: ApprovalGroupRequirement) -> String {
        var parts = group.memberLogins.map { "@\(ApprovalGroupRequirement.normalizeLogin($0))" }
            + group.loginPatterns
        if group.matchesAnyUnmatched {
            parts.append("any other reviewer")
        }
        return parts.isEmpty ? "no matchers" : parts.joined(separator: ", ")
    }
}

/// Modal editor sheet for creating or editing a single ``ApprovalRule`` and its reviewer groups.
private struct WPRApprovalRuleEditorSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    let initialRule: ApprovalRule
    let accounts: [GitHubAccount]
    let isNew: Bool
    let onSave: (ApprovalRule) -> Void

    @State private var name: String
    @State private var selectedAccountID: UUID?
    @State private var repositoryPattern: String
    @State private var minimumTotalApprovals: Int
    @State private var groupDrafts: [GroupDraft]

    private struct GroupDraft: Identifiable {
        let id: UUID
        var name: String
        var requiredCount: Int
        var matchersText: String
        var matchesAnyUnmatched: Bool

        init(from requirement: ApprovalGroupRequirement) {
            self.id = requirement.id
            self.name = requirement.name
            self.requiredCount = requirement.requiredCount
            let combined = requirement.memberLogins.map { "@\(ApprovalGroupRequirement.normalizeLogin($0))" }
                + requirement.loginPatterns
            self.matchersText = combined.joined(separator: ", ")
            self.matchesAnyUnmatched = requirement.matchesAnyUnmatched
        }

        init(name: String, requiredCount: Int = 1, matchersText: String = "", matchesAnyUnmatched: Bool = false) {
            self.id = UUID()
            self.name = name
            self.requiredCount = requiredCount
            self.matchersText = matchersText
            self.matchesAnyUnmatched = matchesAnyUnmatched
        }

        func toRequirement() -> ApprovalGroupRequirement? {
            let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedName.isEmpty else { return nil }
            let tokens = matchersText
                .split(whereSeparator: { $0 == "," || $0 == "\n" || $0 == ";" })
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }

            var logins: [String] = []
            var patterns: [String] = []
            for token in tokens {
                if token.contains("*") {
                    patterns.append(ApprovalGroupRequirement.normalizePattern(token))
                } else {
                    logins.append(ApprovalGroupRequirement.normalizeLogin(token))
                }
            }
            return ApprovalGroupRequirement(
                id: id,
                name: trimmedName,
                requiredCount: max(1, requiredCount),
                memberLogins: logins,
                loginPatterns: patterns,
                matchesAnyUnmatched: matchesAnyUnmatched
            )
        }
    }

    init(
        initialRule: ApprovalRule,
        accounts: [GitHubAccount],
        isNew: Bool,
        onSave: @escaping (ApprovalRule) -> Void
    ) {
        self.initialRule = initialRule
        self.accounts = accounts
        self.isNew = isNew
        self.onSave = onSave
        self._name = State(initialValue: initialRule.name)
        self._selectedAccountID = State(initialValue: initialRule.accountID)
        self._repositoryPattern = State(initialValue: initialRule.repositoryPattern ?? "")
        self._minimumTotalApprovals = State(initialValue: initialRule.minimumTotalApprovals)
        self._groupDrafts = State(initialValue: initialRule.groups.map(GroupDraft.init(from:)))
    }

    private var groupMinimumSum: Int {
        groupDrafts.reduce(0) { $0 + max(1, $1.requiredCount) }
    }

    private var effectiveTotal: Int {
        max(minimumTotalApprovals, groupMinimumSum)
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && effectiveTotal > 0
    }

    var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(isNew ? "New Approval Rule" : "Edit Approval Rule")
                    .font(WPRMetrics.titleFont)
                    .foregroundStyle(palette.text)
                Spacer()
                WPRChip("Effective total: \(String(effectiveTotal))", tone: .ok, monospaced: true)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        WPRSectionLabel("Rule Name")
                        TextField("e.g., Work Enterprise (2 Company + 1 Consulting)", text: $name)
                            .textFieldStyle(.roundedBorder)
                    }

                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 4) {
                            WPRSectionLabel("Account Scope")
                            Picker("Account", selection: $selectedAccountID) {
                                Text("All Accounts").tag(UUID?.none)
                                ForEach(accounts) { account in
                                    Text("\(account.label) (\(account.host))").tag(UUID?.some(account.id))
                                }
                            }
                            .labelsHidden()
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            WPRSectionLabel("Repository Pattern (Optional)")
                            TextField("All repos, or org/*, or owner/repo", text: $repositoryPattern)
                                .textFieldStyle(.roundedBorder)
                        }
                    }

                    HStack {
                        Stepper(
                            "Minimum Total Approvals: \(String(minimumTotalApprovals))",
                            value: $minimumTotalApprovals,
                            in: 0...20
                        )
                        .font(WPRMetrics.bodyFont)
                        Spacer()
                    }

                    Divider().overlay(palette.line)

                    HStack {
                        WPRSectionLabel("Reviewer Group Quotas (\(groupDrafts.count))")
                        Spacer()
                        Button("+ Add Group") {
                            groupDrafts.append(GroupDraft(name: "Group \(groupDrafts.count + 1)"))
                        }
                        .buttonStyle(WPRGlassButtonStyle(compact: true))
                    }

                    Text("Enter comma-separated GitHub usernames (@alice, @bob) and/or wildcard patterns (*-secu, JB*). Use \"Match any other reviewer\" for a catch-all group like Consulting.")
                        .font(WPRMetrics.captionFont)
                        .foregroundStyle(palette.textDim)

                    ForEach($groupDrafts) { $group in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                TextField("Group name (e.g., Company)", text: $group.name)
                                    .textFieldStyle(.roundedBorder)
                                Stepper("Required: \(String(group.requiredCount))", value: $group.requiredCount, in: 1...10)
                                    .font(WPRMetrics.secondaryFont)
                                    .fixedSize()
                                Button {
                                    groupDrafts.removeAll { $0.id == group.id }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(WPRGlassButtonStyle(isDestructive: true, compact: true))
                                .help("Remove group")
                            }

                            TextField("Matching @logins or wildcards (e.g., *-secu, JB*, @alice)", text: $group.matchersText)
                                .textFieldStyle(.roundedBorder)
                                .font(WPRMetrics.monoSmallFont)

                            Toggle("Match any other reviewer not matched by another group", isOn: $group.matchesAnyUnmatched)
                                .font(WPRMetrics.captionFont)
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                                .fill(palette.surfaceOpaque)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                                .strokeBorder(palette.line, lineWidth: 1)
                        )
                    }
                }
            }

            Divider().overlay(palette.line)

            HStack {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .buttonStyle(WPRGlassButtonStyle(compact: true))
                .keyboardShortcut(.cancelAction)

                Button("Save Rule") {
                    let trimmedRepo = repositoryPattern.trimmingCharacters(in: .whitespacesAndNewlines)
                    let saved = ApprovalRule(
                        id: initialRule.id,
                        name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                        accountID: selectedAccountID,
                        repositoryPattern: trimmedRepo.isEmpty ? nil : trimmedRepo,
                        minimumTotalApprovals: minimumTotalApprovals,
                        groups: groupDrafts.compactMap { $0.toRequirement() },
                        isEnabled: initialRule.isEnabled
                    )
                    onSave(saved)
                    dismiss()
                }
                .buttonStyle(WPRPrimaryButtonStyle())
                .disabled(!canSave)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(minWidth: 520, minHeight: 420)
        .background(palette.surfaceOpaque)
    }
}
