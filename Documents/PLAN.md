<!-- SPDX-License-Identifier: MIT -->
# wPRangler — Build Plan

*Tracks execution against [the Specification](SPEC.md) and [the Concept Paper](wPRangler-Concept-Paper.pdf). Every check cites its specification section and carries concrete test or build evidence before it is marked Done.*

**Snapshot: Thursday 10 December 2026.** Target: Complete Phases 1–3 cleanly with full unit test coverage and universal macOS/iPadOS/iOS build verification.

---

## Dashboard

```
Overall Progress  ░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░░    0%   (0 / 26 checks)

Phase 1 · Foundations & Auth       ░░░░░░░░░░░░░░░░░░░░░░░░░░    0%  🔄 In Progress
Phase 2 · Sync & Filter Engine     ░░░░░░░░░░░░░░░░░░░░░░░░░░    0%  ⏳ Pending
Phase 3 · Mac, iPad & iOS Views    ░░░░░░░░░░░░░░░░░░░░░░░░░░    0%  ⏳ Pending
Phase 4 · Hardening & v1.0 Ship    ░░░░░░░░░░░░░░░░░░░░░░░░░░    0%  ⏳ Pending
```

**Status key:** ✅ Done &nbsp;|&nbsp; 🔄 In Progress &nbsp;|&nbsp; ⏳ Pending &nbsp;|&nbsp; 🚫 Blocked

| # | Phase | Spec | Progress | % | Status |
| --- | --- | --- | --- | --- | --- |
| 1 | Foundations & Auth | §1, §2, §3, §4.2, §6 | 0 / 7 | 0% | 🔄 In Progress |
| 2 | Sync & Filter Engine | §2, §3, §4.1, §5 | 0 / 7 | 0% | ⏳ Pending |
| 3 | Mac, iPad & iOS Views | §6, §7 | 0 / 8 | 0% | ⏳ Pending |
| 4 | Hardening & v1.0 Ship | §7, §8 | 0 / 4 | 0% | ⏳ Pending |

**Denominator: 26 checks across four v1.0 phases**, listed in the phase tables below and nowhere else.

---

## Phase 1 — Foundations & Auth 🔄 0%

| # | Check | Spec | Status | Evidence |
| --- | --- | --- | --- | --- |
| 1.1 | Zero-dependency SwiftPM package (`WPRanglerCore`) & MIT headers | §1, §2 | ⏳ Pending | |
| 1.2 | `WPRTheme` native SwiftUI tokens (Light/Dark/System, Increase Contrast, custom controls) | §1, §6 | ⏳ Pending | |
| 1.3 | `KeychainTokenStore` (`Security.framework`) + `TokenStoreProtocol` + mock | §3, §7 | ⏳ Pending | |
| 1.4 | `HomeDotfileScanner` pure-Swift parsers (`hosts.yml`, `.git-credentials`, `.netrc`) | §4.2 | ⏳ Pending | |
| 1.5 | Opt-in dotfile preference **OFF by default**, Keychain precedence, clear-on-off | §4.2, §7 | ⏳ Pending | |
| 1.6 | `AccountCoordinator` supporting multiple `github.com` + GHE accounts & import-to-Keychain | §3, §4.1 | ⏳ Pending | |
| 1.7 | **GUI:** Settings › Accounts & Appearance (Light/Dark/System only, opt-in toggle OFF by default) | §6 | ⏳ Pending | |

---

## Phase 2 — Sync & Filter Engine ⏳ 0%

| # | Check | Spec | Status | Evidence |
| --- | --- | --- | --- | --- |
| 2.1 | `GitHubAPIClient` (`URLSession`) REST v3 for `github.com` + GHE with `ETag` 304 caching | §4.1 | ⏳ Pending | |
| 2.2 | `TeamMembershipResolver` (`/user/teams` × `requested_teams` matching) | §4.1, §5 | ⏳ Pending | |
| 2.3 | `LocalCacheStore` JSON persistence in Application Support (zero token serialization) | §3, §7 | ⏳ Pending | |
| 2.4 | `PRFilterEngine` dual default queues (*Needs My Approval* & *My PRs Waiting*) | §5 | ⏳ Pending | |
| 2.5 | `PRFilterEngine` wide-spread 7-axis filtering (labels, `@mentions`, requesting me, teams, CI, state, text) | §5, §7 | ⏳ Pending | |
| 2.6 | `PRStore` (`@Observable`) sync coordinator, Quick Review submission, saved filters | §2, §4.1 | ⏳ Pending | |
| 2.7 | **GUI:** Add Repository picker & manual `owner/repo` entry wired to `PRStore` | §6 | ⏳ Pending | |

---

## Phase 3 — Mac, iPad & iOS Views ⏳ 0%

| # | Check | Spec | Status | Evidence |
| --- | --- | --- | --- | --- |
| 3.1 | Universal adaptive shell (`NavigationSplitView` + standard Apple `sidebar.left` icon) | §6 | ⏳ Pending | |
| 3.2 | Main workspace **List Mode** (flat opaque table, 2pt ember spine, bottom action strip, 22pt status bar) | §6 | ⏳ Pending | |
| 3.3 | Main workspace **Grid Mode** (`List \| Grid` toolbar selector, adaptive multi-column PR cards) | §6 | ⏳ Pending | |
| 3.4 | Independent **disclosure triangles (`▾`)** on both default queue headers (both open by default) | §6 | ⏳ Pending | |
| 3.5 | PR Detail inspector with Freebird `.words` tabs (`Overview`, `Checks`, `Files`, `Web View`) & **Quick Review** | §6 | ⏳ Pending | |
| 3.6 | Embedded `WKWebView` (macOS + iOS/iPadOS) + `Open in Browser` handoff with strict PAT isolation | §6, §7 | ⏳ Pending | |
| 3.7 | Filter Bar (removable tokens) + Opaque multi-axis Filter Popover + Save Filter | §5, §6 | ⏳ Pending | |
| 3.8 | Universal Xcode project (`wPRangler.xcodeproj`) compiling cleanly for macOS & iOS/iPadOS | §1, §6 | ⏳ Pending | |

---

## Phase 4 — Hardening & v1.0 Ship ⏳ 0%

| # | Check | Spec | Status | Evidence |
| --- | --- | --- | --- | --- |
| 4.1 | Full VoiceOver & keyboard navigation pass per screen | §7 | ⏳ Pending | |
| 4.2 | Live GitHub.com + GitHub Enterprise Server end-to-end verification | §4.1 | ⏳ Pending | |
| 4.3 | Increase Contrast & Dynamic Type visual verification | §7 | ⏳ Pending | |
| 4.4 | Final security checklist & v1.0 release tagging | §1, §7 | ⏳ Pending | |
