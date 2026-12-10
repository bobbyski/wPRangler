// SPDX-License-Identifier: MIT

import SwiftUI
import WPRanglerCore

/// Polling interval choices presented in Settings › Notifications.
private enum AutoRefreshOption: Int, CaseIterable, Identifiable {
    /// Disables automatic background polling.
    case off = 0
    /// Polls every 60 seconds.
    case oneMinute = 60
    /// Polls every 5 minutes.
    case fiveMinutes = 300
    /// Polls every 10 minutes.
    case tenMinutes = 600
    /// Polls every 15 minutes.
    case fifteenMinutes = 900

    var id: Int { rawValue }

    /// Compact segmented-control label for this interval.
    var label: String {
        switch self {
        case .off: return "Off"
        case .oneMinute: return "1m"
        case .fiveMinutes: return "5m"
        case .tenMinutes: return "10m"
        case .fifteenMinutes: return "15m"
        }
    }

    /// Maps an arbitrary persisted interval in seconds to the nearest selectable preset.
    static func closest(to seconds: Int) -> AutoRefreshOption {
        if seconds <= 0 { return .off }
        return allCases.filter { $0 != .off }.min(by: { abs($0.rawValue - seconds) < abs($1.rawValue - seconds) }) ?? .fiveMinutes
    }
}

/// Settings › Notifications pane configuring new-PR alert triggers, ETag background polling,
/// temporary Snooze/Mute, and Apple `UserNotifications` verification.
public struct WPRNotificationsSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    /// Shared store holding notification preferences, authorization status, and snooze controls.
    @Bindable public var store: PRStore
    @State private var testFeedback: String?
    @State private var testFeedbackIsError: Bool = false

    /// Creates the Settings › Notifications pane.
    ///
    /// - Parameter store: Central pull request store backing notification settings and test delivery.
    public init(store: PRStore) {
        self.store = store
    }

    /// Scrollable notification trigger and background polling cards with live authorization refresh.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)

        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                alertsCard(palette: palette)
                pollingAndSnoozeCard(palette: palette)
            }
            .padding(16)
        }
        .task {
            await store.refreshNotificationAuthorizationStatus()
        }
    }

    // MARK: - Alert Triggers Card

    /// Builds the card configuring master alert enablement, OS authorization prompt, and trigger rules.
    private func alertsCard(palette: WPRPalette) -> some View {
        WPRCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    WPRSectionLabel("New Pull Request Alerts")
                    Spacer()
                    WPRChip(
                        store.notificationAuthorizationStatus.displayTitle,
                        tone: authorizationTone(store.notificationAuthorizationStatus),
                        showDot: true
                    )
                }

                Toggle(
                    "Notify when new Pull Requests arrive",
                    isOn: Binding(
                        get: { store.preferences.notifications.isEnabled },
                        set: { store.setAlertsEnabled($0) }
                    )
                )
                .toggleStyle(WPRToggleStyle())
                .font(WPRMetrics.bodySemiboldFont)
                .foregroundStyle(palette.text)

                if store.notificationAuthorizationStatus == .notDetermined {
                    HStack {
                        Text("Grant macOS/iOS notification permission to receive banners when new PRs arrive.")
                            .font(WPRMetrics.captionFont)
                            .foregroundStyle(palette.textSecondary)
                        Spacer()
                        Button("Allow Notifications") {
                            Task { await store.requestNotificationAuthorization() }
                        }
                        .buttonStyle(WPRPrimaryButtonStyle())
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: WPRMetrics.radiusField, style: .continuous)
                            .fill(palette.surfaceOpaque)
                    )
                }

                Divider().overlay(palette.line)

                VStack(alignment: .leading, spacing: 9) {
                    Text("Alert Triggers")
                        .font(WPRMetrics.secondaryFont)
                        .foregroundStyle(palette.textSecondary)

                    Toggle(
                        "Direct review requests (requested_reviewers)",
                        isOn: notificationBinding(\.alertOnDirectReviewRequest)
                    )
                    .toggleStyle(WPRToggleStyle())
                    .font(WPRMetrics.bodyFont)
                    .foregroundStyle(palette.text)

                    Toggle(
                        "Team review requests (groups that include me)",
                        isOn: notificationBinding(\.alertOnTeamReviewRequest)
                    )
                    .toggleStyle(WPRToggleStyle())
                    .font(WPRMetrics.bodyFont)
                    .foregroundStyle(palette.text)

                    Toggle(
                        "@mentions in PR title, body, or comments",
                        isOn: notificationBinding(\.alertOnMention)
                    )
                    .toggleStyle(WPRToggleStyle())
                    .font(WPRMetrics.bodyFont)
                    .foregroundStyle(palette.text)

                    Toggle(
                        "All new PRs opened in watched repositories",
                        isOn: notificationBinding(\.alertOnAllNewPRs)
                    )
                    .toggleStyle(WPRToggleStyle())
                    .font(WPRMetrics.bodyFont)
                    .foregroundStyle(palette.text)
                }
                .disabled(!store.preferences.notifications.isEnabled)
                .opacity(store.preferences.notifications.isEnabled ? 1.0 : 0.5)

                Text("Initial sync of a newly added repository establishes a baseline and emits zero alerts so pre-existing PRs never flood Notification Center.")
                    .font(WPRMetrics.captionFont)
                    .foregroundStyle(palette.textDim)
            }
        }
    }

    // MARK: - Background Polling & Snooze Card

    /// Builds the card configuring ETag auto-refresh cadence, temporary alert snoozing, and test notifications.
    private func pollingAndSnoozeCard(palette: WPRPalette) -> some View {
        WPRCard {
            VStack(alignment: .leading, spacing: 12) {
                WPRSectionLabel("Background Polling & Quiet Controls")

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Auto-Refresh Interval")
                            .font(WPRMetrics.bodyFont)
                            .foregroundStyle(palette.text)
                        Text("Uses conditional ETag (304) headers — zero GitHub API rate-limit cost when unchanged.")
                            .font(WPRMetrics.captionFont)
                            .foregroundStyle(palette.textDim)
                    }
                    Spacer()
                    WPRSegmentedControl(
                        options: AutoRefreshOption.allCases,
                        selection: Binding(
                            get: { AutoRefreshOption.closest(to: store.preferences.autoRefreshIntervalSeconds) },
                            set: { store.setAutoRefreshInterval($0.rawValue) }
                        )
                    ) { option in
                        Text(option.label)
                    }
                }

                Divider().overlay(palette.line)

                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Temporary Snooze")
                            .font(WPRMetrics.bodyFont)
                            .foregroundStyle(palette.text)
                        if let snoozedUntil = store.preferences.notifications.snoozedUntil,
                           snoozedUntil > Date() {
                            Text("Muted until \(snoozedUntil.formatted(date: .omitted, time: .shortened))")
                                .font(WPRMetrics.captionFont)
                                .foregroundStyle(palette.warn)
                        } else {
                            Text("Temporarily silence banners without changing trigger rules.")
                                .font(WPRMetrics.captionFont)
                                .foregroundStyle(palette.textDim)
                        }
                    }
                    Spacer()
                    if store.areAlertsSnoozed {
                        Button("Resume Alerts") {
                            store.clearAlertSnooze()
                        }
                        .buttonStyle(WPRPrimaryButtonStyle())
                    } else {
                        Button("1h") {
                            store.snoozeAlerts(forMinutes: 60)
                        }
                        .buttonStyle(WPRGlassButtonStyle(compact: true))

                        Button("4h") {
                            store.snoozeAlerts(forMinutes: 240)
                        }
                        .buttonStyle(WPRGlassButtonStyle(compact: true))

                        Button("Until Tomorrow") {
                            store.snoozeAlertsUntilTomorrow()
                        }
                        .buttonStyle(WPRGlassButtonStyle(compact: true))
                    }
                }

                Divider().overlay(palette.line)

                HStack {
                    Button("Send Test Notification") {
                        Task {
                            do {
                                try await store.sendTestNotification()
                                testFeedback = "Test notification delivered."
                                testFeedbackIsError = false
                            } catch {
                                testFeedback = error.localizedDescription
                                testFeedbackIsError = true
                            }
                        }
                    }
                    .buttonStyle(WPRGlassButtonStyle())

                    if let testFeedback {
                        Text(testFeedback)
                            .font(WPRMetrics.captionFont)
                            .foregroundStyle(testFeedbackIsError ? palette.bad : palette.ok)
                    }
                    Spacer()
                }
            }
        }
    }

    // MARK: - Helpers

    /// Creates a persisting boolean binding for a field in `NotificationPreferences`.
    private func notificationBinding(_ keyPath: WritableKeyPath<NotificationPreferences, Bool>) -> Binding<Bool> {
        Binding(
            get: { store.preferences.notifications[keyPath: keyPath] },
            set: { newValue in
                guard store.preferences.notifications[keyPath: keyPath] != newValue else { return }
                store.preferences.notifications[keyPath: keyPath] = newValue
                store.persistState()
            }
        )
    }

    /// Maps the OS notification authorization status to its corresponding semantic chip tone.
    private func authorizationTone(_ status: PRNotificationAuthorizationStatus) -> WPRChipTone {
        switch status {
        case .authorized, .provisional: return .ok
        case .notDetermined: return .info
        case .denied: return .bad
        case .unavailable: return .warn
        }
    }
}
