// SPDX-License-Identifier: MIT

import Foundation
import OSLog
import UserNotifications

/// Normalized notification permission status exposed to SwiftUI Settings views.
public enum PRNotificationAuthorizationStatus: String, Sendable, Equatable {
    /// The user has not yet been prompted for notification permission.
    case notDetermined
    /// The user denied notification permission in System Settings.
    case denied
    /// Notifications are fully authorized by the user.
    case authorized
    /// Notifications are quietly authorized on a provisional basis.
    case provisional
    /// System notifications are unavailable because the process is not running inside a `.app` bundle.
    case unavailable

    /// User-facing status badge text.
    public var displayTitle: String {
        switch self {
        case .notDetermined: return "Not Requested"
        case .denied: return "Denied in System Settings"
        case .authorized: return "Enabled"
        case .provisional: return "Provisional"
        case .unavailable: return "Unavailable (Unbundled)"
        }
    }
}

/// Errors thrown when attempting to post a test notification.
public enum PRNotificationError: Error, LocalizedError, Sendable, Equatable {
    /// Notification center cannot be accessed outside a bundled `.app` process.
    case unavailable
    /// Notification delivery was denied by the user in System Settings.
    case permissionDenied

    /// Human-readable error description displayed in Settings.
    public var errorDescription: String? {
        switch self {
        case .unavailable:
            return "System notifications require running the bundled wPRangler app."
        case .permissionDenied:
            return "Notifications are disabled for wPRangler in System Settings."
        }
    }
}

/// Abstraction over Apple `UserNotifications` enabling deterministic offline unit tests.
public protocol PRNotificationServiceProtocol: Sendable {
    /// Checks the current notification authorization state.
    ///
    /// - Returns: The normalized ``PRNotificationAuthorizationStatus``.
    func authorizationStatus() async -> PRNotificationAuthorizationStatus
    /// Requests alert, badge, and sound permission from the operating system.
    ///
    /// - Returns: `true` if notification delivery was granted; otherwise `false`.
    func requestAuthorization() async -> Bool
    /// Delivers local notifications for each newly detected pull request alert.
    ///
    /// - Parameter alerts: Newly discovered pull request alerts to post.
    func postAlerts(_ alerts: [NewPRAlert]) async
    /// Sends a single sample notification so the user can verify banner delivery from Settings.
    ///
    /// - Throws: ``PRNotificationError`` if notifications are unavailable or permission is denied,
    ///   or a system `UNUserNotificationCenter` error if scheduling fails.
    func postTestNotification() async throws
    /// Installs a callback invoked with the clicked notification's `pullRequestID`.
    ///
    /// - Parameter handler: Sendable closure executed when the user clicks a delivered PR alert.
    func installNotificationClickHandler(_ handler: @escaping @Sendable (String) -> Void)
}

/// Native Apple `UNUserNotificationCenter` implementation (zero third-party libraries).
///
/// Guards `UNUserNotificationCenter.current()` behind a `.app` bundle check so running under
/// unbundled CLI or `swift test` hosts safely reports `.unavailable` rather than trapping.
public final class UserNotificationCenterService: NSObject, PRNotificationServiceProtocol, @unchecked Sendable {
    private static let pullRequestIDKey = "pullRequestID"
    private let logger = Logger(subsystem: "com.wprangler.app", category: "Notifications")
    private let lock = NSLock()
    private var clickHandler: (@Sendable (String) -> Void)?
    private var isDelegateInstalled = false

    /// Creates a notification service backed by `UNUserNotificationCenter`.
    public override init() {
        super.init()
    }

    /// Returns `true` only when executing inside a macOS `.app` bundle with a bundle identifier.
    ///
    /// Accessing `UNUserNotificationCenter.current()` outside a `.app` bundle raises an Objective-C
    /// exception on macOS, so all center lookups are gated on this check.
    private var isRunningInAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    /// Returns the shared `UNUserNotificationCenter` when bundled, installing `self` as delegate once.
    private func centerIfAvailable() -> UNUserNotificationCenter? {
        guard isRunningInAppBundle else { return nil }
        let center = UNUserNotificationCenter.current()
        lock.withLock {
            if !isDelegateInstalled {
                center.delegate = self
                isDelegateInstalled = true
            }
        }
        return center
    }

    /// Queries macOS notification settings and maps them to ``PRNotificationAuthorizationStatus``.
    ///
    /// - Returns: `.unavailable` outside a `.app` bundle, or the current authorization state.
    public func authorizationStatus() async -> PRNotificationAuthorizationStatus {
        guard let center = centerIfAvailable() else { return .unavailable }
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized: return .authorized
        case .provisional: return .provisional
        case .ephemeral: return .authorized
        @unknown default: return .notDetermined
        }
    }

    /// Prompts the user for `.alert`, `.sound`, and `.badge` notification permissions.
    ///
    /// - Returns: `true` if permission was granted; `false` if unavailable, denied, or an error occurs.
    public func requestAuthorization() async -> Bool {
        guard let center = centerIfAvailable() else { return false }
        do {
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            logger.error("Notification authorization failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    /// Posts up to 5 individual local notifications for `alerts`, collapsing any remainder into one summary banner.
    ///
    /// Automatically requests authorization when the current status is `.notDetermined`.
    ///
    /// - Parameter alerts: Newly detected pull request alerts to deliver.
    public func postAlerts(_ alerts: [NewPRAlert]) async {
        guard !alerts.isEmpty, let center = centerIfAvailable() else { return }

        let status = await authorizationStatus()
        if status == .notDetermined {
            let granted = await requestAuthorization()
            guard granted else { return }
        } else if status == .denied || status == .unavailable {
            return
        }

        // Cap per-sync burst notifications so a big repo push stays calm.
        let maxIndividual = 5
        for alert in alerts.prefix(maxIndividual) {
            let content = UNMutableNotificationContent()
            content.title = alert.notificationTitle
            content.subtitle = alert.notificationSubtitle
            content.body = alert.notificationBody
            content.sound = .default
            content.userInfo = [Self.pullRequestIDKey: alert.pullRequestID]

            let request = UNNotificationRequest(
                identifier: "wprangler.pr.\(alert.pullRequestID)",
                content: content,
                trigger: nil
            )
            do {
                try await center.add(request)
            } catch {
                logger.error("Failed posting PR alert: \(error.localizedDescription, privacy: .public)")
            }
        }

        if alerts.count > maxIndividual {
            let overflow = alerts.count - maxIndividual
            let summary = UNMutableNotificationContent()
            summary.title = "wPRangler"
            summary.body = "+\(overflow) more new Pull Requests require attention."
            summary.sound = .default
            let request = UNNotificationRequest(
                identifier: "wprangler.pr.overflow.\(Int(Date().timeIntervalSince1970))",
                content: summary,
                trigger: nil
            )
            try? await center.add(request)
        }
    }

    /// Posts a sample notification immediately to verify macOS banner and sound delivery.
    ///
    /// - Throws: ``PRNotificationError/unavailable`` when unbundled, ``PRNotificationError/permissionDenied``
    ///   when denied, or any error returned by `UNUserNotificationCenter.add(_:)`.
    public func postTestNotification() async throws {
        guard let center = centerIfAvailable() else {
            throw PRNotificationError.unavailable
        }
        let status = await authorizationStatus()
        if status == .notDetermined {
            let granted = await requestAuthorization()
            guard granted else { throw PRNotificationError.permissionDenied }
        } else if status == .denied {
            throw PRNotificationError.permissionDenied
        }

        let content = UNMutableNotificationContent()
        content.title = "wPRangler · Test Notification"
        content.subtitle = "Requested your review · by @octocat"
        content.body = "Alerts for newly added Pull Requests are configured and active."
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "wprangler.test.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try await center.add(request)
    }

    /// Registers a thread-safe callback invoked with the notification's `pullRequestID` on click.
    ///
    /// - Parameter handler: Closure receiving the tapped pull request's identifier.
    public func installNotificationClickHandler(_ handler: @escaping @Sendable (String) -> Void) {
        lock.withLock {
            clickHandler = handler
        }
        _ = centerIfAvailable()
    }
}

extension UserNotificationCenterService: UNUserNotificationCenterDelegate {
    /// Ensures banners, sounds, and Notification Center entries remain visible even while wPRangler is foregrounded.
    ///
    /// - Parameters:
    ///   - center: The notification center delivering the notification.
    ///   - notification: The incoming notification about to be presented.
    /// - Returns: Presentation options enabling banner, sound, and list display.
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    /// Routes notification click responses to the registered click handler using the stored `pullRequestID`.
    ///
    /// - Parameters:
    ///   - center: The notification center reporting the user interaction.
    ///   - response: The user's response payload containing notification `userInfo`.
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let prID = response.notification.request.content.userInfo[Self.pullRequestIDKey] as? String
        let handler = lock.withLock { clickHandler }
        if let prID, let handler {
            handler(prID)
        }
    }
}

/// Thread-safe in-memory notification service spy used by unit tests and offline harnesses.
public final class InMemoryPRNotificationService: PRNotificationServiceProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var status: PRNotificationAuthorizationStatus
    private var postedAlertsStorage: [NewPRAlert] = []
    private var testCountStorage: Int = 0
    private var clickHandler: (@Sendable (String) -> Void)?

    /// Creates an in-memory notification spy initialized with a starting permission state.
    ///
    /// - Parameter initialStatus: Simulated authorization status (defaults to `.authorized`).
    public init(initialStatus: PRNotificationAuthorizationStatus = .authorized) {
        self.status = initialStatus
    }

    /// Snapshot of all ``NewPRAlert`` values recorded via ``postAlerts(_:)``.
    public var postedAlerts: [NewPRAlert] {
        lock.withLock { postedAlertsStorage }
    }

    /// Total number of successful calls to ``postTestNotification()``.
    public var testNotificationCount: Int {
        lock.withLock { testCountStorage }
    }

    /// Returns the simulated authorization status.
    ///
    /// - Returns: Current ``PRNotificationAuthorizationStatus``.
    public func authorizationStatus() async -> PRNotificationAuthorizationStatus {
        lock.withLock { status }
    }

    /// Simulates requesting notification permission, transitioning `.notDetermined` to `.authorized`.
    ///
    /// - Returns: `true` if the resulting status is `.authorized` or `.provisional`.
    public func requestAuthorization() async -> Bool {
        lock.withLock {
            if status == .notDetermined {
                status = .authorized
            }
            return status == .authorized || status == .provisional
        }
    }

    /// Appends `alerts` to ``postedAlerts`` for test assertions.
    ///
    /// - Parameter alerts: Alerts to record.
    public func postAlerts(_ alerts: [NewPRAlert]) async {
        lock.withLock {
            postedAlertsStorage.append(contentsOf: alerts)
        }
    }

    /// Increments ``testNotificationCount`` or throws ``PRNotificationError`` based on simulated status.
    ///
    /// - Throws: ``PRNotificationError/permissionDenied`` when `.denied`, or ``PRNotificationError/unavailable`` when `.unavailable`.
    public func postTestNotification() async throws {
        try lock.withLock {
            if status == .denied {
                throw PRNotificationError.permissionDenied
            }
            if status == .unavailable {
                throw PRNotificationError.unavailable
            }
            testCountStorage += 1
        }
    }

    /// Stores the click callback invoked by ``simulateNotificationClick(pullRequestID:)``.
    ///
    /// - Parameter handler: Closure receiving the simulated notification's `pullRequestID`.
    public func installNotificationClickHandler(_ handler: @escaping @Sendable (String) -> Void) {
        lock.withLock {
            clickHandler = handler
        }
    }

    /// Simulates a user clicking a delivered notification for `pullRequestID`.
    ///
    /// - Parameter pullRequestID: Pull request identifier forwarded to the installed click handler.
    public func simulateNotificationClick(pullRequestID: String) {
        let handler = lock.withLock { clickHandler }
        handler?(pullRequestID)
    }
}
