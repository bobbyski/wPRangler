// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Popover for adding and removing labels on a pull request directly from the Overview tab.
struct WPRLabelPickerPopover: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    @Bindable var store: PRStore
    let pullRequest: PullRequest

    @State private var query: String = ""
    @State private var isMutating: Bool = false
    @State private var errorMessage: String?

    private var currentPR: PullRequest {
        store.pullRequests.first(where: { $0.id == pullRequest.id }) ?? pullRequest
    }

    private var attachedLowercased: Set<String> {
        Set(currentPR.labels.map { $0.name.lowercased() })
    }

    private var filteredLabels: [PRLabel] {
        let all = store.availableLabels(for: currentPR)
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return all }
        return all.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var queryMatchesExistingExactly: Bool {
        guard !trimmedQuery.isEmpty else { return true }
        return store.availableLabels(for: currentPR).contains {
            $0.name.caseInsensitiveCompare(trimmedQuery) == .orderedSame
        }
    }

    var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                WPRSectionLabel("Manage Labels")
                Spacer()
                if store.loadingLabelsRepoIDs.contains(currentPR.repositoryID) || isMutating {
                    ProgressView().controlSize(.small)
                }
            }

            HStack(spacing: 6) {
                TextField("Search or type a label…", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        if !trimmedQuery.isEmpty {
                            toggleOrAdd(labelName: trimmedQuery)
                        }
                    }

                if !trimmedQuery.isEmpty && !queryMatchesExistingExactly {
                    Button("Add") {
                        toggleOrAdd(labelName: trimmedQuery)
                    }
                    .buttonStyle(WPRPrimaryButtonStyle())
                    .disabled(isMutating)
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(WPRMetrics.captionFont)
                    .foregroundStyle(palette.bad)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if !trimmedQuery.isEmpty && !queryMatchesExistingExactly {
                        Button {
                            toggleOrAdd(labelName: trimmedQuery)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "plus.circle.fill")
                                    .foregroundStyle(palette.accent)
                                Text("Add label \"\(trimmedQuery)\"")
                                    .font(WPRMetrics.secondaryFont)
                                    .foregroundStyle(palette.text)
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(palette.accentWash)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isMutating)
                    }

                    if filteredLabels.isEmpty && trimmedQuery.isEmpty {
                        Text("No repository labels found yet. Type any label name above and press Return.")
                            .font(WPRMetrics.captionFont)
                            .foregroundStyle(palette.textDim)
                            .padding(.vertical, 8)
                    } else {
                        ForEach(filteredLabels) { label in
                            let isAttached = attachedLowercased.contains(label.name.lowercased())
                            Button {
                                toggleOrAdd(labelName: label.name)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: isAttached ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 12))
                                        .foregroundStyle(isAttached ? palette.ok : palette.textDim)
                                    Circle()
                                        .fill(Self.color(fromHex: label.colorHex, fallback: palette.secondary))
                                        .frame(width: 8, height: 8)
                                    Text(label.name)
                                        .font(WPRMetrics.secondaryFont)
                                        .foregroundStyle(palette.text)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isAttached ? palette.okWash.opacity(0.6) : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(isMutating)
                        }
                    }
                }
            }
            .frame(maxHeight: 240)
        }
        .padding(12)
        .frame(width: 290)
        .background(palette.surfaceOpaque)
        .task(id: currentPR.repositoryID) {
            await store.loadRepositoryLabelsIfNeeded(for: currentPR)
        }
    }

    private func toggleOrAdd(labelName: String) {
        let isAttached = attachedLowercased.contains(labelName.lowercased())
        isMutating = true
        errorMessage = nil
        Task {
            defer { isMutating = false }
            do {
                if isAttached {
                    try await store.removeLabel(labelName, from: currentPR)
                } else {
                    try await store.addLabel(labelName, to: currentPR)
                    if !queryMatchesExistingExactly {
                        query = ""
                    }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private static func color(fromHex hex: String, fallback: Color) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return fallback }
        let r = Double((value >> 16) & 0xFF) / 255.0
        let g = Double((value >> 8) & 0xFF) / 255.0
        let b = Double(value & 0xFF) / 255.0
        return Color(red: r, green: g, blue: b)
    }
}

/// Popover for requesting or removing user and team reviewers on a pull request directly from the Overview tab.
struct WPRReviewerPickerPopover: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    @Bindable var store: PRStore
    let pullRequest: PullRequest

    @State private var query: String = ""
    @State private var isMutating: Bool = false
    @State private var errorMessage: String?

    private var currentPR: PullRequest {
        store.pullRequests.first(where: { $0.id == pullRequest.id }) ?? pullRequest
    }

    private var requestedUsersLowercased: Set<String> {
        Set(currentPR.requestedReviewerLogins.map { $0.lowercased() })
    }

    private var requestedTeamSlugsLowercased: Set<String> {
        Set(currentPR.requestedTeams.map { $0.slug.lowercased() })
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedQueryToken: String {
        var raw = trimmedQuery
        if raw.hasPrefix("@") { raw.removeFirst() }
        return raw
    }

    private var isTeamQuery: Bool {
        normalizedQueryToken.contains("/")
    }

    private var filteredUsers: [String] {
        let all = store.candidateReviewers(for: currentPR)
        guard !normalizedQueryToken.isEmpty else { return all }
        return all.filter { $0.localizedCaseInsensitiveContains(normalizedQueryToken) }
    }

    private var filteredTeams: [RequestedTeamRef] {
        let all = store.candidateTeams(for: currentPR)
        guard !normalizedQueryToken.isEmpty else { return all }
        return all.filter {
            $0.displayHandle.localizedCaseInsensitiveContains(normalizedQueryToken)
                || $0.slug.localizedCaseInsensitiveContains(normalizedQueryToken)
        }
    }

    private var exactCandidateMatch: Bool {
        guard !normalizedQueryToken.isEmpty else { return true }
        if isTeamQuery {
            let slug = String(normalizedQueryToken.split(separator: "/").last ?? "")
            return store.candidateTeams(for: currentPR).contains {
                $0.slug.caseInsensitiveCompare(slug) == .orderedSame
            }
        }
        return store.candidateReviewers(for: currentPR).contains {
            $0.caseInsensitiveCompare(normalizedQueryToken) == .orderedSame
        }
    }

    var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        VStack(alignment: .leading, spacing: 10) {
            HStack {
                WPRSectionLabel("Request Reviews")
                Spacer()
                if store.loadingReviewersRepoIDs.contains(currentPR.repositoryID) || isMutating {
                    ProgressView().controlSize(.small)
                }
            }

            HStack(spacing: 6) {
                TextField("Search or type @user or org/team…", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit {
                        submitTypedQuery()
                    }

                if !normalizedQueryToken.isEmpty && !exactCandidateMatch {
                    Button("Request") {
                        submitTypedQuery()
                    }
                    .buttonStyle(WPRPrimaryButtonStyle())
                    .disabled(isMutating)
                }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(WPRMetrics.captionFont)
                    .foregroundStyle(palette.bad)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if !normalizedQueryToken.isEmpty && !exactCandidateMatch {
                        Button {
                            submitTypedQuery()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: isTeamQuery ? "person.2.fill" : "person.badge.plus")
                                    .foregroundStyle(palette.accent)
                                Text(isTeamQuery ? "Request team \(normalizedQueryToken)" : "Request @\(normalizedQueryToken)")
                                    .font(WPRMetrics.secondaryFont)
                                    .foregroundStyle(palette.text)
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(palette.accentWash)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(isMutating)
                    }

                    if !filteredTeams.isEmpty {
                        WPRSectionLabel("Teams")
                            .padding(.horizontal, 6)
                            .padding(.top, 2)
                        ForEach(filteredTeams) { team in
                            let isRequested = requestedTeamSlugsLowercased.contains(team.slug.lowercased())
                            Button {
                                toggleTeam(team.slug, isRequested: isRequested)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: isRequested ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 12))
                                        .foregroundStyle(isRequested ? palette.secondary : palette.textDim)
                                    Image(systemName: "person.2")
                                        .font(.system(size: 11))
                                        .foregroundStyle(palette.secondary)
                                    Text(team.displayHandle)
                                        .font(WPRMetrics.monoSmallFont)
                                        .foregroundStyle(palette.text)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isRequested ? palette.secondaryWash.opacity(0.6) : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(isMutating)
                        }
                    }

                    if !filteredUsers.isEmpty {
                        WPRSectionLabel("Reviewers")
                            .padding(.horizontal, 6)
                            .padding(.top, filteredTeams.isEmpty ? 2 : 6)
                        ForEach(filteredUsers, id: \.self) { login in
                            let isRequested = requestedUsersLowercased.contains(login.lowercased())
                            Button {
                                toggleUser(login, isRequested: isRequested)
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: isRequested ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 12))
                                        .foregroundStyle(isRequested ? palette.accent : palette.textDim)
                                    Text("@\(login)")
                                        .font(WPRMetrics.monoSmallFont)
                                        .foregroundStyle(palette.text)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(isRequested ? palette.accentWash.opacity(0.6) : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(isMutating)
                        }
                    }

                    if filteredUsers.isEmpty && filteredTeams.isEmpty && normalizedQueryToken.isEmpty {
                        Text("Type any GitHub @username or org/team slug above and press Return to request a review.")
                            .font(WPRMetrics.captionFont)
                            .foregroundStyle(palette.textDim)
                            .padding(.vertical, 8)
                    }
                }
            }
            .frame(maxHeight: 260)
        }
        .padding(12)
        .frame(width: 300)
        .background(palette.surfaceOpaque)
        .task(id: currentPR.repositoryID) {
            await store.loadCandidateReviewersIfNeeded(for: currentPR)
        }
    }

    private func submitTypedQuery() {
        guard !normalizedQueryToken.isEmpty else { return }
        if isTeamQuery {
            let slug = String(normalizedQueryToken.split(separator: "/").last ?? "")
            let isRequested = requestedTeamSlugsLowercased.contains(slug.lowercased())
            toggleTeam(normalizedQueryToken, isRequested: isRequested, clearQueryOnAdd: true)
        } else {
            let isRequested = requestedUsersLowercased.contains(normalizedQueryToken.lowercased())
            toggleUser(normalizedQueryToken, isRequested: isRequested, clearQueryOnAdd: true)
        }
    }

    private func toggleUser(_ login: String, isRequested: Bool, clearQueryOnAdd: Bool = false) {
        isMutating = true
        errorMessage = nil
        Task {
            defer { isMutating = false }
            do {
                if isRequested {
                    try await store.removeRequestedReviewer(login: login, from: currentPR)
                } else {
                    try await store.requestReviewer(login: login, on: currentPR)
                    if clearQueryOnAdd { query = "" }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func toggleTeam(_ slug: String, isRequested: Bool, clearQueryOnAdd: Bool = false) {
        isMutating = true
        errorMessage = nil
        Task {
            defer { isMutating = false }
            do {
                if isRequested {
                    try await store.removeRequestedTeam(teamSlug: slug, from: currentPR)
                } else {
                    try await store.requestTeamReview(teamSlug: slug, on: currentPR)
                    if clearQueryOnAdd { query = "" }
                }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
