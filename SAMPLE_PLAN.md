# Bell — Build Plan

*The plan that goes with [the specification](SAMPLE_SPEC.md), written to show the shape we want.
**The dashboard is the first thing in the file** — anyone who opens a plan is asking where the
work has got to, and they should not have to scroll to find out. Everything under it is
evidence for a number in it. Every check names the section of the specification it builds, so
a plan is never the second place a requirement is written down: §3 is the data, §5 is sync,
§6 is the screens, §7 is what it must do beyond features, §8 is the timeline, §9 the questions
nobody has answered yet.*

**Snapshot: Monday 22 February 2027.** The dates are §8's dates, and the project is three
months old.

---

## Dashboard

```
Overall Progress  ████████░░░░░░░░░░░░░░░░░░░░░░░░   28%   (10 / 36 checks)

Phase 1 · Foundations              ██████████████████████████  100%  ✅ Complete
Phase 2 · Offline core             ███████████████░░░░░░░░░░░   57%  🔄 In Progress
Phase 3 · The screens              ░░░░░░░░░░░░░░░░░░░░░░░░░░    0%  ⏳ Pending
Phase 4 · Sync                     ░░░░░░░░░░░░░░░░░░░░░░░░░░    0%  ⏳ Pending
Phase 5 · Beyond features          ░░░░░░░░░░░░░░░░░░░░░░░░░░    0%  ⏳ Pending
Phase 6 · Rollout                  ░░░░░░░░░░░░░░░░░░░░░░░░░░    0%  ⏳ Pending
```

**Status key:** ✅ Done &nbsp;|&nbsp; 🔄 In Progress &nbsp;|&nbsp; ⏳ Pending &nbsp;|&nbsp; 🚫 Blocked

| # | Phase | Spec | Progress | % | Status |
| --- | --- | --- | --- | --- | --- |
| 1 | Foundations | §2, §3, §4.3 | 6 / 6 | 100% | ✅ Complete |
| 2 | Offline core | §3, §5, §6, §7 | 4 / 7 | 57% | 🔄 In Progress |
| 3 | The screens | §6 | 0 / 6 | 0% | ⏳ Pending |
| 4 | Sync | §4, §5 | 0 / 6 | 0% | ⏳ Pending |
| 5 | Beyond features | §7 | 0 / 6 | 0% | ⏳ Pending |
| 6 | Rollout | §8, §9 | 0 / 5 | 0% | ⏳ Pending |

**Denominator: 36 checks across six phases**, listed in the phase tables below and nowhere
else. A check is done when its code is written, a test covers it, and the evidence column says
where to look. Nothing is counted for a phase that is merely under way: phase 2 is 4 of 7
because four checks are finished, not because it feels about half built.

### Where that sits against §8

The specification drew this chart with every bar hollow, because nothing had started. This is
the same chart with the bars filled in: **green is finished, blue is running, hollow has not
started, and pink has no slack in it.**

```mermaid
gantt
    title Bell — where the plan stands on 22 February 2027
    dateFormat YYYY-MM-DD

    section Now
    This snapshot            :milestone, now, 2027-02-22, 0d

    section Done
    Foundations              :done, p1, 2026-11-30, 7w
    The roster is real       :milestone, m1, 2027-01-18, 0d
    Attendance, offline      :done, p2a, 2027-01-18, 4w
    Thirty seconds, offline  :milestone, m2, 2027-02-19, 0d

    section Running
    The gradebook grid       :active, p2b, 2027-02-15, 4w
    Marks and history        :p2c, 2027-02-15, 2w

    section To come
    The screens              :p3, 2027-03-15, 6w
    Sync                     :p4, 2027-03-15, 5w
    One teacher's whole day  :milestone, m3, 2027-04-19, 0d
    Beyond features          :p5, 2027-04-05, 4w
    Pilot with one teacher   :crit, p6, 2027-04-26, 8w
    Pilot survived a term    :milestone, m4, 2027-06-21, 0d
    School-wide, first bell  :crit, milestone, m5, 2027-09-06, 0d
```

```showsource
Show source
```

### The milestones of §8

|  | Milestone | §8 said | Met | What proved it |
| --- | --- | --- | --- | --- |
| **M1** | The roster is real | 18 Jan 2027 | ✅ 18 Jan 2027 | A March export from the school's SIS imported to 6 periods, 198 students and 211 enrollments with nothing hand-edited. Signed off by the SIS administrator |
| **M2** | Thirty seconds, offline | 15 Feb 2027 | ✅ 19 Feb 2027, four days late | Thirty-five students marked in 21 seconds on an iPad in airplane mode, run five times, slowest 24 seconds. §7's requirement, timed as §7 says to |
| **M3** | One teacher's whole day | 19 Apr 2027 | ⏳ | All four screens of §6, five periods, local store only |
| **M4** | The pilot survived a term | 21 Jun 2027 | ⏳ | A term of real marks for real students, and §5 never lost one |
| **M5** | School-wide | 6 Sep 2027 | ⏳ | Every teacher, every period, and the office's reports |

**M2 was four days late and September did not move.** The four days came out of the empty
weeks before September that §8 set aside for exactly this. They did **not** come out of the
pilot: the pilot starts on a school term boundary, so it cannot absorb a slip — it can only
wait a whole term for the next one.

---

## How this plan is kept

A check moves through four states, and only one of them counts toward the number at the top.

```mermaid
stateDiagram-v2
    [*] --> Planned : written here, with its §
    Planned --> Building : someone picked it up
    Building --> Tested : a test covers it
    Tested --> Done : evidence recorded
    Building --> Blocked : needs a decision
    Blocked --> Building : decided
    Done --> [*]
```

```showsource
Show source
```

- **The dashboard is updated in the same work unit as the check**, before the commit that
  closes it. A plan that is accurate on Fridays is not a plan.
- **A check carries its evidence**, not an assurance: a test name, a recording, a timing run,
  a person who agreed. "Done" with an empty evidence column is not done.
- **The GUI is a check, not a footnote.** Every phase that adds a capability also has the line
  that makes it reachable without editing anything by hand. A feature whose only way in is a
  file or a URL is unfinished, and it is unfinished in the phase that added it.
- **Slips are recorded where they land.** A date that moves changes a milestone row and the
  chart above, and the paragraph that says what absorbed it.
- **The specification is the source.** Where this plan and §1–§9 disagree, the specification
  is right and this file has a bug. Where the specification is silent, the question goes in
  §9 rather than being settled quietly here.

---

## Phase 1 — Foundations ✅ 100%

The store, the roster and the way in. Builds §2's architecture and §3's nine entities.

| # | Check | Spec | Status | Evidence |
| --- | --- | --- | --- | --- |
| 1.1 | The nine entities as a local store, `marked_at` and `superseded` included | §3 | ✅ Done | BELL-2. `StoreSchemaTests`, 14 tests; a migration test opens a store from the first build |
| 1.2 | The roster importer reads a real SIS export | §2, §3 | ✅ Done | BELL-3. Run against the March export; 198 students, no hand edits. M1 |
| 1.3 | `POST /session` and the timetable it returns | §4.3 | ✅ Done | BELL-4. `SessionTests`; both the SSO and password paths of §4.3, pending §9.4 |
| 1.4 | No screen waits on the network to open | §2 | ✅ Done | BELL-5. A UI test with the network off opens every screen built so far |
| 1.5 | The importer never invents a student | §2 | ✅ Done | BELL-6. An unknown student id is an import error with a row number, not a new row |
| 1.6 | **GUI:** first run picks the school, signs in, and shows today — nothing typed | §4.3 | ✅ Done | BELL-7. Recorded walkthrough, 90 seconds, no file paths and no URLs |

---

## Phase 2 — Offline core 🔄 57%

The hard requirement of §1 and §7, and the marks behind it. **This is the critical path**: §5,
§6 and everything in phases 3 and 4 read the store this phase fills.

| # | Check | Spec | Status | Evidence |
| --- | --- | --- | --- | --- |
| 2.1 | A mark is written locally the moment it is made | §5 | ✅ Done | BELL-11. `MarkWriteTests`; the write path has no network call in it, asserted by a test that fails the build if one appears |
| 2.2 | Present is the default; one tap marks absent | §6 | ✅ Done | BELL-12. `AttendanceDefaultTests`; confirming an untouched period marks 35 present |
| 2.3 | **GUI:** Confirm attendance, Mark all present, and the search field | §6 | ✅ Done | BELL-13. All three on the Today screen of §6, reachable by keyboard and VoiceOver |
| 2.4 | Thirty-five students in under thirty seconds, offline | §7 | ✅ Done | BELL-14. Five timed runs, slowest 24 s. **M2**, four days late |
| 2.5 | The gradebook grid, where an empty cell is unmarked and not zero | §6 | 🔄 Building | BELL-15. Grid draws; the unmarked/zero distinction is written and not yet covered by a test |
| 2.6 | Append-only marks, with withdrawn students struck through | §3, §9.2 | 🚫 Blocked | BELL-16. Waiting on the registrar — see **Blocked, and on whom** |
| 2.7 | A full teaching day offline loses nothing | §7 | ⏳ Pending | Six periods in airplane mode, then a sync. Needs phase 4 |

---

## Phase 3 — The screens ⏳ 0%

The four screens of §6, drawn from the wireframes in the specification rather than from a
description of them.

| # | Check | Spec | Status | Evidence |
| --- | --- | --- | --- | --- |
| 3.1 | Today — the period running now, or the next one between classes | §6 | ⏳ Pending |  |
| 3.2 | The gradebook — one period, students down, assignments across | §6 | ⏳ Pending |  |
| 3.3 | One student across the term, attendance and scores together | §6 | ⏳ Pending |  |
| 3.4 | The rejection screen, the only modal in Bell | §6 | ⏳ Pending |  |
| 3.5 | **GUI:** every screen reachable from the one before it | §6 | ⏳ Pending |  |
| 3.6 | The screens and §6's wireframes stay in step | §6 | ⏳ Pending | A drawing that no longer matches the app is worse than no drawing |

---

## Phase 4 — Sync ⏳ 0%

§5's four states, and the endpoints of §4.2 under them.

| # | Check | Spec | Status | Evidence |
| --- | --- | --- | --- | --- |
| 4.1 | Batched push: marks leave in one request, not one each | §4.2 | ⏳ Pending |  |
| 4.2 | The four states of §5 as the client's own state machine | §5 | ⏳ Pending |  |
| 4.3 | A failed send retries without sending twice | §5 | ⏳ Pending |  |
| 4.4 | A rejection reaches the teacher; nothing is dropped quietly | §5 | ⏳ Pending |  |
| 4.5 | Two devices, one period: the later mark wins, the earlier is history | §5, §9.3 | ⏳ Pending |  |
| 4.6 | **GUI:** Sync says what it did, and the rejections are one tap away | §6 | ⏳ Pending |  |

---

## Phase 5 — Beyond features ⏳ 0%

§7's table, each row checked the way §7 says to check it. **Off the critical path on purpose**
— these run beside the pilot, and a week's slip in any of them costs September nothing.

| # | Check | Spec | Status | Evidence |
| --- | --- | --- | --- | --- |
| 5.1 | Speed, re-timed with the whole app rather than the attendance path alone | §7 | ⏳ Pending |  |
| 5.2 | A teaching day with no network loses nothing, then syncs | §7 | ⏳ Pending |  |
| 5.3 | Privacy: another teacher's periods are unreachable; TLS pinned | §7 | ⏳ Pending |  |
| 5.4 | Retention: a mark's history is visible in the student screen | §7 | ⏳ Pending |  |
| 5.5 | Accessibility: a recorded VoiceOver and keyboard pass per screen | §7 | ⏳ Pending |  |
| 5.6 | Capacity: a year of data on the device, screens under 200 ms | §7 | ⏳ Pending |  |

---

## Phase 6 — Rollout ⏳ 0%

§8's last two milestones, and the questions of §9 closed one way or the other.

| # | Check | Spec | Status | Evidence |
| --- | --- | --- | --- | --- |
| 6.1 | A pilot with one teacher, for a full term | §8 | ⏳ Pending | **M4**. Starts 26 April, a term date |
| 6.2 | What the pilot sent back, triaged into this plan | §8 | ⏳ Pending | New checks here, with their § — not a separate list |
| 6.3 | Office staff: reports and exports | §2 | ⏳ Pending |  |
| 6.4 | Every teacher, every period, on the first day of term | §8 | ⏳ Pending | **M5** |
| 6.5 | §9's questions answered, or written down as decisions | §9 | ⏳ Pending | An open question at rollout is a decision somebody made by accident |

---

## What moved, and why

| Date | What changed | Where it landed |
| --- | --- | --- |
| 19 Feb 2027 | **M2 met four days late.** Marking was fast enough on the third run; the two before it were slow on first launch, and the fix was to warm the period's roster when Today opens | The margin before September (§8), not the pilot |
| 12 Feb 2027 | **2.6 blocked.** Striking through a withdrawn student needs the registrar's agreement on what happens to their marks (§9.2); building it either way would have to be undone | Phase 2 is 4 of 7 rather than 5 of 7 |
| 4 Jan 2027 | **1.3 grew a second path.** §9.4 is still open, so sign-in was built to take SSO *or* a password rather than waiting for the answer | No date moved; the sign-in screen has two states until §9.4 closes |

---

## Blocked, and on whom

| Check | Needs | From | Since | What it costs |
| --- | --- | --- | --- | --- |
| 2.6 Append-only marks, withdrawn students | §9.2: are a withdrawn student's marks kept, struck through, and out of the averages? | The registrar | 12 Feb 2027 | Two weeks of phase 2, and it is on the critical path |
| 6.1 The pilot | §9.5: whose term does the pilot borrow, and who teaches it? | The school | 15 Nov 2026 | M3 and M4 have a date and no owner. 26 April cannot move by a week — only by a term |

**Nothing else is waiting on anybody.** Both of these are questions §9 already asked; they are
repeated here because a question in a specification is a thing to decide, and a question in a
plan is a thing that is costing time right now.
