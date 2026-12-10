<!-- SPDX-License-Identifier: MIT -->
# wPRangler — Build Plan

*Tracks execution against [the Specification](SPEC.md) and [the Concept Paper](wPRangler-Concept-Paper.pdf). Every check cites its specification section and carries concrete test or build evidence before it is marked Done.*

**Snapshot: Thursday 10 December 2026.** Phases 1–4 are complete with zero non-Apple dependencies, 21/21 Swift unit tests passing across 7 suites, and clean Swift 6 compilation across macOS 15+, iPadOS 18+, and iOS 18+.

---

## Dashboard

```
Overall Progress  ████████████████████████████░░░░   88%   (28 / 32 checks)

Phase 1 · Foundations & Auth       ██████████████████████████  100%  ✅ Complete
Phase 2 · Sync & Filter Engine     ██████████████████████████  100%  ✅ Complete
Phase 3 · Mac, iPad & iOS Views    ██████████████████████████  100%  ✅ Complete
Phase 4 · Menu Bar & New-PR Alerts ██████████████████████████  100%  ✅ Complete
Phase 5 · Hardening & v1.0 Ship    ░░░░░░░░░░░░░░░░░░░░░░░░░░    0%  ⏳ Pending
```

**Status key:** ✅ Done &nbsp;|&nbsp; 🔄 In Progress &nbsp;|&nbsp; ⏳ Pending &nbsp;|&nbsp; 🚫 Blocked

| # | Phase | Spec | Progress | % | Status |
| --- | --- | --- | --- | --- | --- |
| 1 | Foundations & Auth | §1, §2, §3, §4.2, §6 | 7 / 7 | 100% | ✅ Complete |
| 2 | Sync & Filter Engine | §2, §3, §4.1, §5 | 7 / 7 | 100% | ✅ Complete |
| 3 | Mac, iPad & iOS Views | §6, §7 | 8 / 8 | 100% | ✅ Complete |
| 4 | Menu Bar & New-PR Alerts | §5.1, §6 | 6 / 6 | 100% | ✅ Complete |
| 5 | Hardening & v1.0 Ship | §7, §8 | 0 / 4 | 0% | ⏳ Pending |

**Denominator: 32 checks across five v1.0 phases**, listed in the phase tables below and nowhere else.

---

## Phase 1 — Foundations & Auth ✅ 100%

| # | Check | Spec | Status | Evidence |
| --- | --- | --- | --- | --- |
| 1.1 | Zero-dependency SwiftPM package (`WPRanglerCore`) & MIT headers | §1, §2 | ✅ Done | `Package.swift` (`dependencies: []`), `LICENSE`, SPDX headers across all files; `swift test` passes offline |
| 1.2 | `WPRTheme` native SwiftUI tokens (Light/Dark/System, Increase Contrast, custom controls) | §1, §6 | ✅ Done | `WPRTheme.swift` & `WPRControls.swift` compiled cleanly for macOS 15+ and iOS 18+ Simulator with 0 warnings |
| 1.3 | `KeychainTokenStore` (`Security.framework`) + `TokenStoreProtocol` + mock | §3, §7 | ✅ Done | `TokenStore.swift`; `AccountCoordinatorTests` (`importToKeychainPromotion`, `keychainPrecedenceAndOptInToggle`) |
| 1.4 | `HomeDotfileScanner` pure-Swift parsers (`hosts.yml`, `.git-credentials`, `.netrc`) | §4.2 | ✅ Done | `HomeDotfileScannerTests` (4/4 tests passing, including nested `users:` YAML & precedence order) |
| 1.5 | Opt-in dotfile preference **OFF by default**, Keychain precedence, clear-on-off | §4.2, §7 | ✅ Done | `AccountCoordinatorTests.keychainPrecedenceAndOptInToggle` & `LocalCacheStoreTests` |
| 1.6 | `AccountCoordinator` supporting multiple `github.com` + GHE accounts & import-to-Keychain | §3, §4.1 | ✅ Done | `AccountCoordinatorTests.normalizesHosts` & `importToKeychainPromotion` |
| 1.7 | **GUI:** Settings › Accounts & Appearance (Light/Dark/System only, opt-in toggle OFF by default) | §6 | ✅ Done | `WPRSettingsView.swift`, `WPRAccountsSettingsView.swift`, `WPRAddSheets.swift` compiled for macOS & iOS |

---

## Phase 2 — Sync & Filter Engine ✅ 100%

| # | Check | Spec | Status | Evidence |
| --- | --- | --- | --- | --- |
| 2.1 | `GitHubAPIClient` (`URLSession`) REST v3 for `github.com` + GHE with `ETag` 304 caching | §4.1 | ✅ Done | `GitHubAPIClientTests.conditionalETagReturnsNotModified` & `submitsQuickReview` |
| 2.2 | `TeamMembershipResolver` (`/user/teams` × `requested_teams` matching) | §4.1, §5 | ✅ Done | `TeamMembershipResolver.swift`; `PRFilterEngineTests.wideSpreadComposableFiltering` & `PRStoreTests` |
| 2.3 | `LocalCacheStore` JSON persistence in Application Support (zero token serialization) | §3, §7 | ✅ Done | `LocalCacheStoreTests.stripsDotfileAccountsAndPersistsSafely` verifies zero token leakage |
| 2.4 | `PRFilterEngine` dual default queues (*Needs My Approval* & *My PRs Waiting*) | §5 | ✅ Done | `PRFilterEngineTests.evaluatesDualQueues` & `approvedPRLeavesNeedsApprovalQueue` |
| 2.5 | `PRFilterEngine` wide-spread 7-axis filtering (labels, `@mentions`, requesting me, teams, CI, state, text) | §5, §7 | ✅ Done | `PRFilterEngineTests` (word-boundary `@mentions`, AND/OR combinators, 500 PRs filtered in 4 ms) |
| 2.6 | `PRStore` (`@Observable`) & `PRSyncService` sync coordinator, Quick Review submission, saved filters | §2, §4.1 | ✅ Done | `PRStoreTests.fullStoreSyncAndQuickReview` verifies sync, ETag storage, and optimistic Quick Review approval |
| 2.7 | **GUI:** Add Repository picker & manual `owner/repo` entry wired to `PRStore` | §6 | ✅ Done | `WPRAddRepositorySheet` (`WPRAddSheets.swift`) supporting manual slug/URL + `GET /user/repos` browse |

---

## Phase 3 — Mac, iPad & iOS Views ✅ 100%

| # | Check | Spec | Status | Evidence |
| --- | --- | --- | --- | --- |
| 3.1 | Universal adaptive shell (`WPRRootView` / `WPRCompactRootView` + Apple `sidebar.left` icon) | §6 | ✅ Done | `WPRRootView.swift`, `WPRToolbarView.swift`, `WPRCompactRootView.swift` verified on macOS + iOS 18 SDK |
| 3.2 | Main workspace **List Mode** (flat opaque table, 2pt ember spine, bottom action strip, 22pt status bar) | §6 | ✅ Done | `WPRPRListView.swift` & `WPRWorkspaceView.swift` compiled with 0 warnings |
| 3.3 | Main workspace **Grid Mode** (`List \| Grid` toolbar selector, adaptive multi-column PR cards) | §6 | ✅ Done | `WPRPRGridView.swift` & `WPRToolbarView.swift` (`LazyVGrid` `.adaptive(minimum: 205)`) |
| 3.4 | Independent **disclosure triangles (`▾`)** on both default queue headers (both open by default) | §6 | ✅ Done | `WPRQueueDisclosureHeader` in `WPRControls.swift` bound to `isNeedsApprovalExpanded` / `isMyPRsWaitingExpanded` (`true` default) |
| 3.5 | PR Detail inspector with Freebird `.words` tabs (`Overview`, `Checks`, `Files`, `Web View`) & **Quick Review** | §6 | ✅ Done | `WPRPRDetailView.swift` & `WPRQuickReviewView.swift` wired to `store.submitQuickReview` |
| 3.6 | Embedded `WKWebView` (macOS + iOS/iPadOS) + `Open in Browser` handoff with strict PAT isolation | §6, §7 | ✅ Done | `WPREmbeddedWebView.swift` (`NSViewRepresentable` & `UIViewRepresentable`, zero token header injection) |
| 3.7 | Filter Bar (removable tokens) + Opaque multi-axis Filter Popover + Save Filter | §5, §6 | ✅ Done | `WPRFilterBarView.swift`, `WPRFilterPopoverView.swift`, `FlowChipLayout` |
| 3.8 | Universal Xcode project (`wPRangler.xcodeproj`) compiling cleanly for macOS & iOS/iPadOS | §1, §6 | ✅ Done | Generated from `project.yml` via `xcodegen`; `swiftc` verified `WPRanglerCore`, `WPRanglerUI`, and `wPRanglerApp` on macOS 15 & iOS 18 Simulator |

---

## Phase 4 — Menu Bar & New-PR Alerts ✅ 100%

Native macOS Menu Bar icon & rich menu, background ETag auto-refresh scheduler, and Apple `UserNotifications` alerts when new PRs arrive.

| # | Check | Spec | Status | Evidence |
| --- | --- | --- | --- | --- |
| 4.1 | `NewPRAlertDetector` pure diff engine (first-sync baseline suppression, PR ID deduplication, trigger matching) | §5.1 | ✅ Done | `NewPRAlertDetector.swift`; `NewPRAlertTests` (`initialBaselineSyncEmitsZeroAlerts`, `detectsConfiguredTriggersAndDeduplicates`) |
| 4.2 | `PRNotificationService` (`UserNotifications` protocol + mock, notification click activates app & selects PR) | §5.1 | ✅ Done | `PRNotificationService.swift` (`UNUserNotificationCenter` + `InMemoryPRNotificationService`), `PRStore+Alerts.swift`; `storeSyncDeliversAlertsAndRoutesClick` |
| 4.3 | Background auto-refresh scheduler respecting `autoRefreshIntervalSeconds` & ETag 304 caching | §4.1, §5.1 | ✅ Done | `PRAutoRefreshScheduler.swift`, `PRStore+Alerts.swift`; `NewPRAlertTests.autoRefreshSchedulerLifecycle` |
| 4.4 | Rich macOS Menu Bar icon & menu (live badge, dual-queue PR list, Open in App / Browser, Sync Now, Mute Alerts) | §6 | ✅ Done | `WPRMenuBarMenuView.swift` & `wPRanglerApp.swift` (`MenuBarExtra` `.window` style); verified cleanly via `swiftc` macOS 15+ & iOS 18+ SDK checks |
| 4.5 | **GUI:** Settings › Notifications pane (enable alerts, trigger toggles, polling interval, Snooze, Test Notification) | §5.1, §6 | ✅ Done | `WPRNotificationsSettingsView.swift` & `WPRSettingsView.swift`; compiled cleanly on macOS 15+ and iOS 18+ Simulator |
| 4.6 | Unit tests covering new-PR detection, initial-sync suppression, snooze/mute, and alert payload formatting | §5.1 | ✅ Done | `NewPRAlertTests.swift` — 5/5 Phase 4 tests passing; 21/21 total tests passing across 7 suites in 0.097s |

---

## Phase 5 — Hardening & v1.0 Ship ⏳ 0%

| # | Check | Spec | Status | Evidence |
| --- | --- | --- | --- | --- |
| 5.1 | Full VoiceOver & keyboard navigation pass per screen | §7 | ⏳ Pending | |
| 5.2 | Live GitHub.com + GitHub Enterprise Server end-to-end verification | §4.1 | ⏳ Pending | |
| 5.3 | Increase Contrast & Dynamic Type visual verification | §7 | ⏳ Pending | |
| 5.4 | Final security checklist & v1.0 release tagging | §1, §7 | ⏳ Pending | |
