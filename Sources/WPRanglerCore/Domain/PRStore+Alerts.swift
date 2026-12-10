// SPDX-License-Identifier: MIT

import Foundation

/// Phase 4 extensions on `PRStore` covering new-PR alert orchestration, snooze/mute controls,
/// click-to-focus routing, and background ETag auto-refresh scheduling.
extension PRStore {
    // MARK: - Alert State Helpers

    /// Returns `true` when new-PR alerts are currently muted (disabled or snoozed).
    public var areAlertsMuted: Bool {
        preferences.notifications.isMuted()
    }

    /// Returns `true` when a temporary snooze window is active.
    public var areAlertsSnoozed: Bool {
        preferences.notifications.isSnoozed()
    }

    /// Refreshes the cached Apple `UserNotifications` authorization status.
    public func refreshNotificationAuthorizationStatus() async {
        notificationAuthorizationStatus = await notificationService.authorizationStatus()
    }

    /// Prompts the user for OS notification permission and refreshes status.
    ///
    /// - Returns: `true` if notification authorization was granted by the user.
    @discardableResult
    public func requestNotificationAuthorization() async -> Bool {
        let granted = await notificationService.requestAuthorization()
        notificationAuthorizationStatus = await notificationService.authorizationStatus()
        return granted
    }

    /// Temporarily mutes new-PR alerts for `minutes` minutes from `now`.
    ///
    /// Passing a non-positive value clears any active snooze immediately.
    ///
    /// - Parameters:
    ///   - minutes: Duration of the temporary mute window in minutes.
    ///   - now: Reference start timestamp (defaults to `Date()`).
    public func snoozeAlerts(forMinutes minutes: Int, from now: Date = Date()) {
        guard minutes > 0 else {
            clearAlertSnooze()
            return
        }
        preferences.notifications.snoozedUntil = now.addingTimeInterval(TimeInterval(minutes * 60))
        persistState()
    }

    /// Mutes new-PR alerts until 9:00 AM local time the next morning.
    ///
    /// - Parameter now: Reference timestamp used to compute tomorrow's 9:00 AM boundary.
    public func snoozeAlertsUntilTomorrow(from now: Date = Date()) {
        let calendar = Calendar.current
        if let nextDay = calendar.date(byAdding: .day, value: 1, to: now),
           let morning = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: nextDay) {
            preferences.notifications.snoozedUntil = morning
        } else {
            preferences.notifications.snoozedUntil = now.addingTimeInterval(12 * 3600)
        }
        persistState()
    }

    /// Clears any active temporary snooze and ensures alerts are enabled.
    public func clearAlertSnooze() {
        preferences.notifications.snoozedUntil = nil
        preferences.notifications.isEnabled = true
        persistState()
    }

    /// Toggles the master new-PR alert enablement flag.
    ///
    /// Re-enabling alerts also clears any active temporary snooze window.
    ///
    /// - Parameter enabled: `true` to allow local new-PR notifications; `false` to mute them.
    public func setAlertsEnabled(_ enabled: Bool) {
        guard preferences.notifications.isEnabled != enabled else { return }
        preferences.notifications.isEnabled = enabled
        if enabled {
            preferences.notifications.snoozedUntil = nil
        }
        persistState()
    }

    /// Sends a test notification so the user can confirm OS banner delivery from Settings.
    ///
    /// - Throws: An error from `notificationService` if posting the test notification fails.
    public func sendTestNotification() async throws {
        try await notificationService.postTestNotification()
        notificationAuthorizationStatus = await notificationService.authorizationStatus()
    }

    // MARK: - Click-to-Focus Routing

    /// Selects a pull request in the main workspace and invokes any registered window-activation hook.
    ///
    /// If the target pull request is currently excluded by active narrowing filters, resets `filterSpec`
    /// to `.default` so the item becomes visible.
    ///
    /// - Parameter pullRequestID: Composite pull request identifier (`"<repoID>#<number>"`) to select.
    public func focusPullRequest(id pullRequestID: String) {
        if !evaluatedQueues.allMatching.contains(where: { $0.id == pullRequestID }) {
            // Reset active narrowing filters if the targeted PR is currently hidden by a filter slice.
            filterSpec = .default
        }
        selectedPRID = pullRequestID
        onFocusPullRequest?(pullRequestID)
    }

    // MARK: - Background Auto-Refresh Scheduler

    /// Starts (or restarts) background ETag polling according to `preferences.autoRefreshIntervalSeconds`.
    public func startAutoRefresh() {
        autoRefreshScheduler.configure(intervalSeconds: preferences.autoRefreshIntervalSeconds) { [weak self] in
            guard let self, !self.isDemoMode, !self.watchedRepositories.isEmpty else { return }
            await self.syncAll()
        }
    }

    /// Stops background ETag polling immediately.
    public func stopAutoRefresh() {
        autoRefreshScheduler.stop()
    }

    /// Updates the background auto-refresh interval (`0` disables auto-refresh) and reconfigures polling.
    ///
    /// - Parameter seconds: Desired polling cadence in seconds (negative values are clamped to `0`).
    public func setAutoRefreshInterval(_ seconds: Int) {
        let clamped = max(0, seconds)
        guard preferences.autoRefreshIntervalSeconds != clamped else { return }
        preferences.autoRefreshIntervalSeconds = clamped
        persistState()
        startAutoRefresh()
    }

    // MARK: - Internal Detection Pipeline

    /// Diffs the latest pull request snapshot against the previous one, records recent alerts, and delivers OS notifications.
    internal func evaluateAndDeliverNewPRAlerts(
        previousPullRequests: [PullRequest],
        priorBaselinedRepoIDs: Set<UUID>,
        now: Date = Date()
    ) async {
        // Clear any expired snooze cleanly.
        if let snoozedUntil = preferences.notifications.snoozedUntil, snoozedUntil <= now {
            preferences.notifications.snoozedUntil = nil
            persistState()
        }

        let alerts = alertDetector.detectNewAlerts(
            previousPullRequests: previousPullRequests,
            currentPullRequests: pullRequests,
            baselinedRepositoryIDs: priorBaselinedRepoIDs,
            accounts: allAccounts,
            teamMemberships: teamMemberships,
            preferences: preferences.notifications,
            now: now
        )

        guard !alerts.isEmpty else { return }

        recentAlerts = Array((alerts + recentAlerts).prefix(25))
        await notificationService.postAlerts(alerts)
    }
}
