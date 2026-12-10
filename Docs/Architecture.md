<!-- SPDX-License-Identifier: MIT -->
# wPRangler — Architecture

`wPRangler` is a universal SwiftUI GitHub Pull Request client for **macOS 15+**, **iPadOS 18+**, and **iOS 18+**, built strictly on **Apple first-party frameworks only** (zero third-party Swift packages, zero ActiveUI CSS, zero external parsers).

---

## 1. Layered System Overview

```text
+-----------------------------------------------------------------------------+
|                      PRESENTATION LAYER (WPRanglerUI)                       |
|  SwiftUI · Observation · WebKit (WKWebView) · WPRTheme (Light/Dark/System)  |
|                                                                             |
|  +------------------+  +------------------+  +---------------------------+  |
|  | Adaptive Shell   |  | Dual-Queue Views |  | Detail & Quick Review     |  |
|  | - macOS/iPad     |  | - List Mode      |  | - Overview/Checks/Files   |  |
|  | - iOS Compact    |  | - Grid Mode      |  | - Quick Review Composer   |  |
|  | - Settings       |  | - Disclosure (v) |  | - Embedded WKWebView      |  |
|  +------------------+  +------------------+  +---------------------------+  |
+------------------------------------+----------------------------------------+
                                     | Observes @Observable PRStore
                                     v
+-----------------------------------------------------------------------------+
|                         DOMAIN LAYER (WPRanglerCore)                        |
|                       Pure Swift · Deterministic · Testable                 |
|                                                                             |
|  +------------------+  +------------------+  +---------------------------+  |
|  | PRStore          |  | PRFilterEngine   |  | AccountCoordinator        |  |
|  | (@MainActor)     |  | - Dual Queues    |  | - Keychain precedence     |  |
|  | - Sync loop      |  | - 7-Axis Facets  |  | - Opt-in dotfile merge    |  |
|  | - Review submit  |  | - Team matching  |  | - Import to Keychain      |  |
|  +------------------+  +------------------+  +---------------------------+  |
+-------------------+---------------------------+-----------------------------+
                    | Protocol Boundaries       |
                    v                           v
+--------------------------------------+  +-----------------------------------+
|      NETWORK & CACHE ADAPTERS        |  |       CREDENTIAL ADAPTERS         |
|  - GitHubAPIClient (URLSession)      |  |  - KeychainTokenStore (Security)  |
|    * github.com + Enterprise Server  |  |    * kSecClassGenericPassword     |
|    * ETag / If-None-Match 304 cache  |  |    * ThisDeviceOnly default       |
|  - LocalCacheStore (Foundation JSON) |  |  - HomeDotfileScanner (macOS)     |
|    * App Support metadata & PR cache |  |    * OFF by default in Settings   |
|    * Zero secrets ever written       |  |    * hosts.yml / .git-credentials |
|                                      |  |      / .netrc (pure Swift)        |
+--------------------------------------+  +-----------------------------------+
```

---

## 2. Dependency Audit

`Package.swift` declares `dependencies: []`. Only Apple system SDK frameworks are imported:

- `SwiftUI` & `Observation` — declarative views, adaptive layout, state propagation
- `Foundation` (`URLSession`, `FileManager`, `JSONEncoder`/`JSONDecoder`) — HTTPS REST v3 transport, ETag caching, Application Support persistence, pure-Swift dotfile parsers
- `Security` — hardware-backed Keychain storage for Personal Access Tokens
- `WebKit` — embedded `WKWebView` PR inspection (strictly isolated from Keychain tokens)
- `OSLog` — privacy-safe diagnostics with redacted credentials
- `UserNotifications` — local macOS/iOS banners for newly opened Pull Requests with click-to-focus routing
- `AppKit` / `UIKit` — minimal platform bridges (`WKWebView` representable, clipboard copy, browser handoff)

---

## 3. Security & Credential Flow

```text
User adds account (github.com or GHE)
   |
   +--> Token saved via KeychainTokenStore (Security.framework)
   +--> Non-secret metadata saved via LocalCacheStore (Application Support JSON)

macOS Opt-In Home Directory Discovery (Preference: OFF by default)
   |
   +-- OFF (default) --> Zero filesystem reads outside App Support; memory cleared
   +-- ON (explicit) --> Read-only scan:
                          1. ~/.config/gh/hosts.yml
                          2. ~/.git-credentials
                          3. ~/.netrc
                         Precedence: Keychain > hosts.yml > .git-credentials > .netrc
                         Optional user click: "Import to Keychain"
```

Keychain API tokens are attached only to `URLSession` requests matching the account's configured `apiBaseURL`. They are **never** written to disk, logged, or injected into `WKWebView`.

---

## 4. Visual System (Freebird Look Without CSS)

`WPRTheme` encodes the Freebird Desktop Style Guide palette directly in native SwiftUI (`Color`, `ViewModifier`, `ButtonStyle`, `ToggleStyle`) supporting **Light, Dark, and System** appearances only:

- **Two hues:** Ember primary (`#FFA51F` → `#FF7A1A` → `#E8590C`, `#2B1405` ink) for selection, focus, and the single primary action per screen; Violet secondary (`#5B3FC4` / `#A08BFF`) for PR numbers, repo links, and team badges.
- **Surfaces:** Ambient ember/violet radial wash behind window chrome, sidebars, and cards; **flat opaque** surface (`#FBF8F5` light / `#1E1F23` dark) edge-to-edge behind PR tables and grids. Under Increase Contrast, the wash turns off and hairlines strengthen.
- **Zero system blue leaks:** Custom button, toggle, segmented control, and selection modifiers keep ember consistent across controls.

---

## 5. Module Layout

- `Sources/WPRanglerCore`: Platform-independent domain models, Keychain & dotfile scanners, GitHub REST v3 client, local JSON cache, deterministic filter engine, `NewPRAlertDetector`, `PRNotificationService` (`UserNotifications`), `PRAutoRefreshScheduler`, and `@Observable PRStore`.
- `Sources/WPRanglerUI`: Universal SwiftUI views for macOS, iPadOS, and iOS (`WPRTheme`, adaptive split/stack shell, List & Grid views with disclosure triangles, Detail & Quick Review, Embedded `WKWebView`, Filter Popover, Settings including Notifications, and macOS Menu Bar popover).
- `Sources/wPRanglerApp`: Multiplatform `@main` SwiftUI app entry point, macOS Settings scene, macOS Menu Bar icon/menu (`MenuBarExtra`), and Apple `UserNotifications` new-PR alert routing.
- `Tests/WPRanglerCoreTests`: Offline Swift Testing unit test suite covering dotfile parsing, Keychain precedence, ETag caching, team matching, 7-axis filtering, Quick Review submission, cache hygiene, baseline-safe new-PR alert detection, snooze/mute, click routing, and background auto-refresh.
