// SPDX-License-Identifier: MIT

import Foundation

/// Structured background polling scheduler honoring `AppPreferences.autoRefreshIntervalSeconds`.
///
/// Uses Swift concurrency (`Task.sleep`) with zero timers or third-party scheduling libraries.
/// Each tick invokes `PRStore.syncAll()`, which automatically sends `If-None-Match` ETag headers
/// so unchanged repositories cost zero GitHub API rate-limit budget.
///
/// ```text
///   PRStore.startAutoRefresh()
///         |
///         v
///   PRAutoRefreshScheduler (single cancellable Task)
///         | sleep(intervalSeconds) -> onTick() -> PRStore.syncAll() (ETag 304)
///         `-- intervalSeconds == 0 or stop() cancels immediately
/// ```
@MainActor
public final class PRAutoRefreshScheduler {
    /// Injectable sleep function so unit tests can drive ticks deterministically in milliseconds.
    public typealias SleepHandler = @Sendable (Int) async throws -> Void

    private let sleepHandler: SleepHandler
    private var pollingTask: Task<Void, Never>?
    private var activeIntervalSeconds: Int = 0

    /// Creates a scheduler with an optional custom sleep handler for deterministic tests.
    ///
    /// - Parameter sleepHandler: Async closure invoked between polling ticks with the interval in seconds.
    public init(sleepHandler: @escaping SleepHandler = { seconds in
        try await Task.sleep(for: .seconds(seconds))
    }) {
        self.sleepHandler = sleepHandler
    }

    /// True while a background polling loop is currently active.
    public var isRunning: Bool {
        pollingTask != nil && !(pollingTask?.isCancelled ?? true)
    }

    /// Currently configured polling interval in seconds (`0` when stopped).
    public var currentIntervalSeconds: Int {
        activeIntervalSeconds
    }

    /// Starts or reconfigures periodic polling. Passing `intervalSeconds <= 0` stops polling.
    ///
    /// - Parameters:
    ///   - intervalSeconds: Polling cadence in seconds; values `<= 0` cancel any running task.
    ///   - onTick: Main-actor closure executed after each sleep interval.
    public func configure(
        intervalSeconds: Int,
        onTick: @escaping @MainActor () async -> Void
    ) {
        if intervalSeconds > 0 && isRunning && activeIntervalSeconds == intervalSeconds {
            return
        }
        stop()
        guard intervalSeconds > 0 else { return }

        activeIntervalSeconds = intervalSeconds
        let sleeper = sleepHandler

        pollingTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await sleeper(intervalSeconds)
                } catch {
                    break
                }
                guard !Task.isCancelled, self != nil else { break }
                await onTick()
            }
        }
    }

    /// Cancels any active background polling task immediately.
    public func stop() {
        pollingTask?.cancel()
        pollingTask = nil
        activeIntervalSeconds = 0
    }
}
