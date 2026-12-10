<!-- SPDX-License-Identifier: MIT -->
# wPRangler — Specification

*Every part of wPRangler described in prose and drawn, matching the repository's specification shape and the approved [Concept Paper](wPRangler-Concept-Paper.pdf). All code and documentation are MIT licensed.*

**wPRangler** is a universal SwiftUI GitHub Pull Request client for macOS, iPadOS, and iOS built strictly on Apple first-party frameworks for restrictive enterprise environments. It unifies multiple `github.com` and GitHub Enterprise Server accounts into two default approval queues with composable wide-spread filtering, in-app Quick Review actions, and an embedded `WKWebView` + default browser handoff.

---

## 1. Who it is for, and the day it has to survive

An engineer working inside a locked-down corporate network where third-party Swift libraries cannot easily pass security approval, juggling open Pull Requests across both an internal GitHub Enterprise Server and `github.com`.

- **Opens straight to two actionable queues:** *PRs Needing My Approval* and *My PRs Waiting for Approval*, both open by default behind independent disclosure triangles (`▾`), switchable between **List** and **Grid** modes.
- **Zero non-Apple dependencies:** Only Apple first-party SDKs (`SwiftUI`, `Observation`, `Foundation`, `Security`, `WebKit`, `OSLog`, `UserNotifications`) are imported.
- **Strict credential hygiene:** Personal Access Tokens live in Apple Keychain (`Security.framework`). macOS home-directory token discovery (`~/.config/gh/hosts.yml`, `~/.git-credentials`, `~/.netrc`) is strictly **off by default** in Settings and read-only when opted in.
- **Freebird look, Apple appearance only:** Native SwiftUI tokens (`WPRTheme`) carry the Freebird visual grammar across **Light, Dark, and System** appearances with zero ActiveUI CSS or custom theme engine.

**Hard requirements:**
1. Local filtering across 500 cached PRs completes in under **20 ms** in memory with zero network calls.
2. Zero third-party SwiftPM dependencies (`dependencies: []` in `Package.swift`).
3. Keychain tokens are never written to `UserDefaults`, local JSON cache, logs, or `WKWebView` headers/DOM.

---

## 2. Architecture

Three strictly separated layers behind focused Swift protocols so every domain rule can be unit-tested offline without touching Keychain or live GitHub servers.

```mermaid
flowchart TD
    User([Engineer]) --> UI[Presentation Layer<br/>SwiftUI · WPRTheme · WKWebView]
    UI --> Store[Domain Layer<br/>PRStore · PRFilterEngine · AccountCoordinator]
    Store --> API[GitHubAPIClient<br/>URLSession + ETag 304]
    Store --> KC[KeychainTokenStore<br/>Security.framework]
    Store --> Dot[HomeDotfileScanner<br/>macOS Opt-In · Pure Swift]
    Store --> Cache[(LocalCacheStore<br/>App Support JSON)]
    API -->|HTTPS REST v3| GH[(github.com &amp; GHE)]
```

- **Presentation (`wPRanglerUI` / App views):** Pure SwiftUI adaptive views (`NavigationSplitView` on macOS/regular iPadOS; `NavigationStack` + bottom sheets on compact iOS). Owns layout and interaction state; never talks directly to `URLSession` or `Security`.
- **Domain (`wPRanglerCore`):** Plain Codable models, pure `PRFilterEngine`, `AccountCoordinator`, `TeamMembershipResolver`, and `@MainActor @Observable PRStore`.
- **Infrastructure Adapters:** Protocol-backed `GitHubAPIClient` (`URLSession`), `KeychainTokenStore` (`Security.framework`), macOS-only `HomeDotfileScanner` (`Foundation`), and `LocalCacheStore` (`Foundation`).

---

## 3. The data

```mermaid
erDiagram
    GITHUB_ACCOUNT {
        uuid id PK
        string label
        url api_base_url
        string host
        string login
        string source "keychain | dotfile"
        string source_path "nullable; macOS dotfile provenance"
        bool is_enabled
        bool sync_icloud_keychain "default false"
    }
    WATCHED_REPO {
        uuid id PK
        uuid account_id FK
        string owner
        string name
        string last_etag "nullable; 304 cache"
        datetime last_synced_at "nullable"
    }
    TEAM_MEMBERSHIP {
        string id PK "accountID:org/slug"
        uuid account_id FK
        string org
        string slug
        string name
    }
    PULL_REQUEST {
        string id PK "repoID#number"
        uuid account_id FK
        uuid repo_id FK
        int number
        string title
        string body
        string author_login
        string state "open | closed"
        bool is_draft
        string head_branch
        string base_branch
        url html_url
        string ci_state "passing | failing | pending | none"
        int ci_passed
        int ci_total
        int additions
        int deletions
        int changed_files
        datetime updated_at
    }
    SAVED_FILTER {
        uuid id PK
        string name
        json filter_spec
    }
    GITHUB_ACCOUNT ||--o{ WATCHED_REPO : owns
    GITHUB_ACCOUNT ||--o{ TEAM_MEMBERSHIP : belongs_to
    WATCHED_REPO ||--o{ PULL_REQUEST : tracks
```

| Entity | Storage | Owner |
| --- | --- | --- |
| `GitHubAccount` (metadata) | Application Support JSON | User / App |
| `GitHubAccount` (token secret) | **Apple Keychain** (`com.wprangler.github`) or ephemeral memory (opt-in dotfile) | Security.framework |
| `WatchedRepo` | Application Support JSON | User |
| `PullRequest`, `TeamMembership` | Application Support Cache JSON | GitHub API |
| `SavedFilter` | Application Support JSON | User |

---

## 4. Outside edges — GitHub REST v3 & Home Directory Credential Files

### 4.1 GitHub REST v3 API

Every account normalizes its base URL: `github.com` → `https://api.github.com`; GitHub Enterprise Server `https://github.corp.internal` → `https://github.corp.internal/api/v3`.

| Method & Path | Purpose | Conditional Cache |
| --- | --- | --- |
| `GET /user` | Verify token & resolve authenticated `login` | No |
| `GET /user/teams?per_page=100` | Resolve org/slug team memberships | `ETag` |
| `GET /user/repos?per_page=100&sort=updated` | Repository picker when adding watched repos | No |
| `GET /repos/{owner}/{repo}/pulls?state=open&per_page=100` | List open PRs | `ETag` (`If-None-Match`) |
| `GET /repos/{owner}/{repo}/pulls/{n}/reviews` | Compute approval tally & user's latest review | No |
| `GET /repos/{owner}/{repo}/issues/{n}/comments` | Detect `@mentions` in PR conversation | No |
| `GET /repos/{owner}/{repo}/commits/{sha}/check-runs` | Compute CI pass/fail/pending status | No |
| `GET /repos/{owner}/{repo}/pulls/{n}/files` | List changed files (`A`/`M`/`D`, `+add −del`) | No |
| `POST /repos/{owner}/{repo}/pulls/{n}/reviews` | Submit Quick Review (`APPROVE`, `REQUEST_CHANGES`, `COMMENT`) | No |

### 4.2 Opt-In macOS Home Directory Discovery (OFF by Default)

When the user explicitly enables **Discover tokens from home directory files** in **Settings › Accounts**, `HomeDotfileScanner` performs a read-only scan of:

1. `~/.config/gh/hosts.yml` (pure Swift indentation parser — zero YAML libraries)
2. `~/.git-credentials` (RFC 3986 `https://user:token@host` lines)
3. `~/.netrc` (`machine <host> login <user> password <token>` entries)

Precedence: **Keychain > `hosts.yml` > `.git-credentials` > `.netrc`**. Disabling the toggle clears discovered credentials from memory immediately without modifying any file or Keychain entry.

---

## 5. Dual Queues & Wide-Spread Composable Filtering

1. **Default Queue 1 — PRs Needing My Approval:** Open, non-draft PR authored by another user where at least one trigger matches the repository's account identity (`requested_reviewers` contains `login`, `requested_teams` intersects resolved `TeamMembership`, or `title`/`body`/comments contain word-boundary `@<login>`), and the user's latest review is not `APPROVED`.
2. **Default Queue 2 — My PRs Waiting for Approval:** Open PR authored by the account's authenticated `login` across any enabled account.
3. **Wide-Spread Composable Facets:** Queue scope, multi-select Labels (include/exclude, OR/AND), Triggers (`requestingMe`, `requestingMyTeams`, `mentionsMe`, `authoredByMe` with `any`/`all` trigger mode), Account & Repository scope, PR State (`open`, `draft`, `closed`), CI Status (`passing`, `failing`, `pending`, `any`), Stale age threshold, and instant free-text search across `#number`, title, author, repo, branch, and body.

### 5.1 New-PR Alert Detection & Notifications

When background or manual sync discovers pull requests not seen in the prior repository snapshot:
- **Baseline suppression:** The very first sync of a newly added repository establishes the baseline and emits **zero** alerts so users are never flooded by pre-existing open PRs.
- **Configurable alert triggers (Settings › Notifications):** Alert on newly opened PRs matching *Needs My Approval* (direct request, team request, `@mentions`) by default, with an optional toggle to alert on *All New PRs in Watched Repositories*, plus temporary **Mute / Snooze** controls.
- **Native Apple `UserNotifications`:** Delivers local notifications (`UNUserNotificationCenter`) containing `#number`, repo, title, author, and trigger reason. Clicking a notification brings wPRangler forward and selects that PR.

---

## 6. The Screens (Universal SwiftUI — Freebird Look)

- **Main Window (macOS & regular iPadOS):** `NavigationSplitView` with standard Apple `sidebar.left` toggle, Refresh, `+ Repo`, **List | Grid** format selector, search field, Filters opaque popover, and one ember primary action (`Quick Review`). Main pane renders both default queues on a flat opaque surface behind **open-by-default disclosure triangles (`▾`)** in both List and Grid layouts, with a persistent bottom action bar and macOS 22pt status bar.
- **PR Detail Inspector:** Title, violet `#number`, branch arrow, `+add −del`, Freebird `.words` tabs (`Overview`, `Checks`, `Files`, `Embedded Web View`), and the **Quick Review** composer with segmented `Comment | Request Changes | Approve` control.
- **Embedded Web View (`WKWebView`):** Native WebKit view with Back/Forward/Reload, violet URL pill, `Jump to Conversation`, `Copy URL`, and `Open in Browser` (`⌘O`), strictly isolated from Keychain tokens.
- **iOS / Compact Width:** `NavigationStack` with segmented queue switcher (`Needs Me` / `My PRs`), pull-to-refresh, filter sheet, detail view, Quick Review bottom sheet, and modal web view sheet.
- **Settings:** `General`, `Appearance` (`Light | Dark | System` only), `Notifications` (new-PR alert triggers, polling interval, quiet/snooze, Test Alert), `Accounts` (Keychain + opt-in macOS dotfile discovery), `Repositories`, and `Saved Filters`.
- **macOS Menu Bar Icon & Menu:** Always-available `MenuBarExtra` icon with live approval count badge, expandable menu listing *PRs Needing My Approval* and *My PRs Waiting* with one-click focus in app (or browser handoff), **Sync Now**, **Mute Alerts**, **Open wPRangler**, and **Settings…**.

---

## 7. Non-Functional Requirements & Checks

| Requirement | How it is checked |
| --- | --- |
| **Zero third-party libraries** | `Package.swift` has `dependencies: []`; `xcodebuild` / `swift test` passes offline |
| **Filter latency < 20 ms** | Unit benchmark filtering 500 PRs across all 7 facets |
| **Keychain isolation** | Unit tests verify `LocalCacheStore` JSON never serializes tokens and `WKWebView` receives zero auth headers |
| **Opt-in dotfile safety** | Unit tests verify default preference is `false`, toggling off clears discovered accounts, and Keychain takes precedence |
| **Contrast & Accessibility** | Every `WPRTheme` color pair ≥ 4.5:1; Increase Contrast disables ambient wash and strengthens hairlines |

---

## 8. Milestones & Phases

- **Phase 1 — Foundations & Auth:** MIT repo, `WPRTheme`, `KeychainTokenStore`, `HomeDotfileScanner`, `AccountCoordinator`
- **Phase 2 — Sync & Filter Engine:** `GitHubAPIClient` + ETag, `TeamMembershipResolver`, `LocalCacheStore`, `PRFilterEngine`, `PRStore`
- **Phase 3 — Mac, iPad & iOS Views:** List/Grid views with disclosure triangles, Detail & Quick Review, Embedded `WKWebView`, Filter Bar/Popover, Settings, Universal Xcode Project
- **Phase 4 — Menu Bar & New-PR Alerts:** Rich macOS Menu Bar icon & menu, background ETag polling scheduler, `NewPRAlertDetector` (baseline-safe), Apple `UserNotifications` alerts, and Settings › Notifications
- **Phase 5 — Hardening & v1.0 Ship:** Accessibility & VoiceOver audit, live enterprise GHE soak, Increase Contrast pass, v1.0 release
- **Phase 6 — v2.0 Native Diff Workbench (Future):** Native syntax-highlighted diffs (`--code-*`), inline comments, native merge
