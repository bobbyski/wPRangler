// SPDX-License-Identifier: MIT

import Foundation
import OSLog
import UserNotifications

/// Normalized notification permission status exposed to SwiftUI Settings views.
public enum PRNotificationAuthorizationStatus: String, Sendable, Equatable {
    case notDetermined
    case denied
    case authorized
    case provisional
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
    case unavailable
    case permissionDenied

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
    func authorizationStatus() async -> PRNotificationAuthorizationStatus
    /// Requests alert, badge, and sound permission from the operating system.
    func requestAuthorization() async -> Bool
    /// Delivers local notifications for each newly detected pull request alert.
    func postAlerts(_ alerts: [NewPRAlert]) async
    /// Sends a single sample notification so the user can verify banner delivery from Settings.
    func postTestNotification() async throws
    /// Installs a callback invoked with the clicked notification's `pullRequestID`.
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

    public override init() {
        super.init()
    }

    private var isRunningInAppBundle: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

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

    public func requestAuthorization() async -> Bool {
        guard let center = centerIfAvailable() else { return false }
        do {
            return try await center.requestAuthorization(options: [.alert, .sound, .badge])
        } catch {
            logger.error("Notification authorization failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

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

    public func installNotificationClickHandler(_ handler: @escaping @Sendable (String) -> Void) {
        lock.withLock {
            clickHandler = handler
        }
        _ = centerIfAvailable()
    }
}

extension UserNotificationCenterService: UNUserNotificationCenterDelegate {
    public func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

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

    public init(initialStatus: PRNotificationAuthorizationStatus = .authorized) {
        self.status = initialStatus
    }

    public var postedAlerts: [NewPRAlert] {
        lock.withLock { postedAlertsStorage }
    }

    public var testNotificationCount: Int {
        lock.withLock { testCountStorage }
    }

    public func authorizationStatus() async -> PRNotificationAuthorizationStatus {
        lock.withLock { status }
    }

    public func requestAuthorization() async -> Bool {
        lock.withLock {
            if status == .notDetermined {
                status = .authorized
            }
            return status == .authorized || status == .provisional
        }
    }

    public func postAlerts(_ alerts: [NewPRAlert]) async {
        lock.withLock {
            postedAlertsStorage.append(contentsOf: alerts)
        }
    }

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

    public func installNotificationClickHandler(_ handler: @escaping @Sendable (String) -> Void) {
        lock.withLock {
            clickHandler = handler
        }
    }

    /// Simulates a user clicking a delivered notification for `pullRequestID`.
    public func simulateNotificationClick(pullRequestID: String) {
        let handler = lock.withLock { clickHandler }
        handler?(pullRequestID)
    }
}
