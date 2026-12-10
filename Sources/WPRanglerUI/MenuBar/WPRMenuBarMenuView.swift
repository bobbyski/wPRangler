// SPDX-License-Identifier: MIT

#if os(macOS)
import AppKit
import SwiftUI
import WPRanglerCore

/// Rich macOS Menu Bar popover presenting both default approval queues, quick one-click focus
/// or browser handoff, Sync Now, Snooze/Mute alerts, Open Window, and Settings.
///
/// Styled natively with `WPRTheme` (Light / Dark / System only, zero external libraries).
public struct WPRMenuBarMenuView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings

    /// Shared store supplying baseline approval queues, sync state, and alert mute controls.
    @Bindable public var store: PRStore
    /// Callback activating or opening the main wPRangler workspace window.
    public var onOpenMainWindow: () -> Void
    /// Callback focusing a specific pull request by ID inside the main window.
    public var onFocusPullRequest: (String) -> Void

    /// Creates the macOS menu bar popover view.
    ///
    /// - Parameters:
    ///   - store: Central pull request store backing the approval queues and sync actions.
    ///   - onOpenMainWindow: Closure invoked to bring the main window forward.
    ///   - onFocusPullRequest: Closure invoked with a pull request's identifier when a row is clicked.
    public init(
        store: PRStore,
        onOpenMainWindow: @escaping () -> Void,
        onFocusPullRequest: @escaping (String) -> Void
    ) {
        self.store = store
        self.onOpenMainWindow = onOpenMainWindow
        self.onFocusPullRequest = onFocusPullRequest
    }

    /// Popover layout combining the sync header, scrollable dual approval queues, and action footer.
    public var body: some View {
        let palette = WPRPalette(colorScheme: colorScheme, contrast: contrast)
        let baseline = store.baselineQueues

        VStack(spacing: 0) {
            headerBar(palette: palette, needsCount: baseline.needsMyApproval.count)

            Rectangle().fill(palette.lineStrong).frame(height: 1)

            // Dual approval queues on flat opaque surface
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    queueHeader(
                        title: "PRs Needing My Approval",
                        count: baseline.needsMyApproval.count,
                        tone: baseline.needsMyApproval.isEmpty ? .neutral : .ember,
                        palette: palette
                    )

                    if baseline.needsMyApproval.isEmpty {
                        emptyQueueRow("All caught up — no PRs awaiting your review.", palette: palette)
                    } else {
                        ForEach(baseline.needsMyApproval.prefix(8)) { item in
                            prMenuRow(item: item, palette: palette)
                        }
                    }

                    queueHeader(
                        title: "My PRs Waiting for Approval",
                        count: baseline.myPRsWaiting.count,
                        tone: .info,
                        palette: palette
                    )

                    if baseline.myPRsWaiting.isEmpty {
                        emptyQueueRow("No open PRs authored by you.", palette: palette)
                    } else {
                        ForEach(baseline.myPRsWaiting.prefix(6)) { item in
                            prMenuRow(item: item, palette: palette)
                        }
                    }
                }
            }
            .frame(maxHeight: 330)
            .background(palette.surfaceOpaque)

            Rectangle().fill(palette.lineStrong).frame(height: 1)

            footerBar(palette: palette)
        }
        .frame(width: 360)
        .background(palette.canvas)
        .preferredColorScheme(store.preferences.appearance.swiftUIColorScheme)
    }

    // MARK: - Header

    /// Renders the popover header bar with branding, pending review badge, mute status, and Sync Now button.
    private func headerBar(palette: WPRPalette, needsCount: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.pull")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.accent)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("wPRangler")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.text)
                    if needsCount > 0 {
                        WPRChip("\(needsCount) to review", tone: .ember)
                    }
                    if store.areAlertsMuted {
                        WPRChip(store.areAlertsSnoozed ? "Snoozed" : "Muted", tone: .warn)
                    }
                }
                Text(syncSubtitle)
                    .font(WPRMetrics.captionFont)
                    .foregroundStyle(palette.textDim)
            }

            Spacer()

            Button {
                Task { await store.syncAll() }
            } label: {
                if store.isSyncing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                }
            }
            .buttonStyle(WPRGlassButtonStyle(compact: true))
            .help("Sync Now (⌘R)")
            .disabled(store.isSyncing)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(palette.bar)
    }

    /// Concise status line describing active sync progress, last sync time, or watched repository count.
    private var syncSubtitle: String {
        if store.isSyncing {
            return "Syncing repositories…"
        }
        if let synced = store.lastSyncedAt {
            return "Updated \(synced.formatted(.relative(presentation: .named)))"
        }
        return "\(store.watchedRepositories.count) watched repos"
    }

    // MARK: - Queue Sections

    /// Renders a section header strip displaying a queue title and count chip.
    private func queueHeader(
        title: String,
        count: Int,
        tone: WPRChipTone,
        palette: WPRPalette
    ) -> some View {
        HStack {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(palette.textSecondary)
            Spacer()
            WPRChip("\(count)", tone: tone)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(palette.surfaceSunken)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.line).frame(height: 1)
        }
    }

    /// Renders a dimmed placeholder row when a menu bar approval queue is empty.
    private func emptyQueueRow(_ message: String, palette: WPRPalette) -> some View {
        Text(message)
            .font(WPRMetrics.captionFont)
            .foregroundStyle(palette.textDim)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
    }

    /// Renders a compact pull request row with main-window focus and one-click browser handoff actions.
    private func prMenuRow(item: EvaluatedPullRequest, palette: WPRPalette) -> some View {
        let pr = item.pullRequest
        return HStack(alignment: .center, spacing: 8) {
            Button {
                onFocusPullRequest(pr.id)
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(pr.displayNumber)
                            .font(WPRMetrics.monoFont)
                            .foregroundStyle(palette.secondary)
                        Text(pr.title)
                            .font(WPRMetrics.bodySemiboldFont)
                            .foregroundStyle(palette.text)
                            .lineLimit(1)
                    }
                    HStack(spacing: 6) {
                        if let account = store.allAccounts.first(where: { $0.id == pr.accountID }) {
                            WPRChip(account.label, tone: .violet)
                        }
                        Text(pr.repositoryFullName)
                            .font(WPRMetrics.captionFont)
                            .foregroundStyle(palette.textSecondary)
                            .lineLimit(1)
                        Text("· @\(pr.authorLogin)")
                            .font(WPRMetrics.captionFont)
                            .foregroundStyle(palette.textDim)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        statusDot(for: pr.ciStatus, palette: palette)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                WPRPlatformBridge.openInDefaultBrowser(
                    pr.htmlURL,
                    browser: store.preferredBrowser(for: pr.accountID)
                )
                dismiss()
            } label: {
                Image(systemName: "safari")
                    .font(.system(size: 11.5))
                    .foregroundStyle(palette.textSecondary)
                    .padding(5)
                    .background(
                        Circle().fill(palette.surfaceSunken)
                    )
            }
            .buttonStyle(.plain)
            .help("Open \(pr.displayNumber) in Browser")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) {
            Rectangle().fill(palette.line).frame(height: 1)
        }
    }

    /// Renders a semantic 7pt status dot reflecting a pull request's aggregated CI state.
    private func statusDot(for state: CIStatus, palette: WPRPalette) -> some View {
        let color: Color
        switch state {
        case .passing: color = palette.ok
        case .failing: color = palette.bad
        case .pending: color = palette.warn
        case .none: color = palette.textDim
        }
        return Circle()
            .fill(color)
            .frame(width: 7, height: 7)
    }

    // MARK: - Footer Controls

    /// Renders the popover footer with Open Window, Snooze/Mute menu, Settings, and Quit controls.
    private func footerBar(palette: WPRPalette) -> some View {
        HStack(spacing: 6) {
            Button("Open wPRangler") {
                onOpenMainWindow()
                dismiss()
            }
            .buttonStyle(WPRPrimaryButtonStyle())

            Menu {
                if store.areAlertsMuted {
                    Button("Resume Alerts") {
                        store.clearAlertSnooze()
                    }
                } else {
                    Button("Snooze 1 Hour") {
                        store.snoozeAlerts(forMinutes: 60)
                    }
                    Button("Snooze 4 Hours") {
                        store.snoozeAlerts(forMinutes: 240)
                    }
                    Button("Mute Until Tomorrow") {
                        store.snoozeAlertsUntilTomorrow()
                    }
                    Divider()
                    Button("Disable New-PR Alerts") {
                        store.setAlertsEnabled(false)
                    }
                }
            } label: {
                Image(systemName: store.areAlertsMuted ? "bell.slash.fill" : "bell")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(store.areAlertsMuted ? "Alerts Muted — Click to Resume" : "Mute or Snooze New-PR Alerts")

            Spacer()

            Button("Settings…") {
                NSApplication.shared.activate(ignoringOtherApps: true)
                openSettings()
                dismiss()
            }
            .buttonStyle(WPRGlassButtonStyle(compact: true))

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(WPRGlassButtonStyle(isDestructive: true, compact: true))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(palette.bar)
    }
}
#endif
