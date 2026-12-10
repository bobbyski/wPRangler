# Bell — Specification

*A sample specification, written to show the shape we want: every part of the product
described in prose **and** drawn. Architecture, data, communications and screens each get a
diagram or a mock-up beside the words, because a paragraph alone leaves too much to the
reader's imagination and a picture alone leaves too much to the artist's.*

**Bell** is the app a high-school teacher uses to run their teaching day: take attendance in
the first minute of each period, record scores, and see where a class or a student stands. It
is a client talking to a school server, and it must keep working when the wifi does not.

---

## 1. Who it is for, and the day it has to survive

One teacher, five or six periods, twenty to thirty-five students in each. The day is a series
of short, hard deadlines: the bell rings, thirty people walk in, and attendance is due before
the first minute is out.

::: columns

::: column What the teacher does

- Opens Bell between classes, sees the period that is about to start
- Marks the absent — most students are present, so present is the default
- Records scores after class, or during if there is a quiet moment
- Answers "how is my child doing?" at a parents' evening, from one screen

::: column What Bell must never do

- Make them wait for the network before they can mark anyone
- Lose a mark because the wifi dropped in a concrete classroom
- Ask them to pick a period when the timetable already says which one it is
- Show another teacher's class by accident

:::

**The hard requirement behind all of it:** attendance for a period of thirty-five must be
takeable in under thirty seconds, offline, with one hand, on an iPad held in the other.

---

## 2. Architecture

Bell is three pieces: a client that holds the whole of a teacher's own data, a server that
holds the school's, and an importer that takes the roster from whatever the school's student
information system is. The client is the source of truth for a mark **until it syncs**; the
server is the source of truth for the roster.

```mermaid
flowchart TD
    Teacher([Teacher]) --> Client[Bell client<br/>iPad and Mac]
    Client --> Store[(Local store<br/>every period, every mark)]
    Client -->|HTTPS, batched| API[Bell server API]
    API --> DB[(School database)]
    SIS[(School SIS)] -->|nightly import| Importer[Roster importer]
    Importer --> DB
    API -->|roster changes| Client
    Office([Office staff]) --> Reports[Reports and exports]
    Reports --> DB
```

```showsource
Show source
```

- **The client is offline-first.** Every screen reads the local store. The network is a
  background concern, never a gate on an action.
- **The server owns the roster.** Who is in which period comes from the SIS through the
  importer; Bell never invents a student.
- **The client owns marks until they are acknowledged.** A score or an attendance mark lives
  locally the moment it is made and is pushed when there is a network.

---

## 3. The data

Nine entities. A **period** is one class that meets at one time — what a teacher calls "third
period" — and an **enrollment** is a student's place in it, which is what lets a student move
between periods mid-term without rewriting history.

```mermaid
erDiagram
    TEACHER {
        uuid id PK
        text email UK "lowercased"
        text display_name
        uuid school_id FK
        timestamptz created_at
        timestamptz deactivated_at "null while live"
    }
    PERIOD {
        uuid id PK
        uuid teacher_id FK
        text name "P3 Chemistry"
        text subject
        text room
        int slot "1-8, which bell"
        text term "2026-SPRING"
        bool archived
    }
    STUDENT {
        uuid id PK
        text sis_number UK "from the SIS"
        text family_name
        text given_name
        text preferred_name "null if same"
        int year_group
        timestamptz synced_at
    }
    ENROLLMENT {
        uuid id PK
        uuid period_id FK
        uuid student_id FK
        date starts_on
        date ends_on "null while enrolled"
        int seat "optional"
    }
    MEETING {
        uuid id PK
        uuid period_id FK
        date meets_on
        text state "scheduled/confirmed/canceled"
        timestamptz confirmed_at "when taken"
        uuid confirmed_by FK
    }
    ATTENDANCE {
        uuid id PK
        uuid meeting_id FK
        uuid enrollment_id FK
        text mark "present/absent/late/excused/left"
        int minutes_late "only when late"
        text note
        timestamptz marked_at "decides which wins"
        uuid device_id FK
        bool superseded "a later record won"
    }
    ASSIGNMENT {
        uuid id PK
        uuid period_id FK
        text title
        text category "homework/lab/quiz/exam"
        numeric points_possible
        numeric weight "share of the term, 0-1"
        date due_on
        timestamptz deleted_at "soft delete"
    }
    SCORE {
        uuid id PK
        uuid assignment_id FK
        uuid enrollment_id FK
        numeric points "null is unmarked, not zero"
        bool excused
        text comment
        timestamptz marked_at
        uuid device_id FK
        bool superseded
    }
    DEVICE {
        uuid id PK
        uuid teacher_id FK
        text name "the iPad in room 114"
        text platform "ipad or mac"
        text push_token
        timestamptz last_synced_at
        bigint sync_cursor "last change seen"
    }
    TEACHER ||--o{ PERIOD : teaches
    PERIOD ||--o{ ENROLLMENT : holds
    STUDENT ||--o{ ENROLLMENT : has
    PERIOD ||--o{ MEETING : meets
    MEETING ||--o{ ATTENDANCE : records
    ENROLLMENT ||--o{ ATTENDANCE : of
    PERIOD ||--o{ ASSIGNMENT : sets
    ASSIGNMENT ||--o{ SCORE : receives
    ENROLLMENT ||--o{ SCORE : earns
    TEACHER ||--o{ DEVICE : signs_in
    DEVICE ||--o{ ATTENDANCE : wrote
    DEVICE ||--o{ SCORE : wrote
```

```showsource
Show source
```

The fields are in the chart, so they are not repeated here. What the table adds is the part a
field list cannot say: who is allowed to write the row.

| Entity | What it is | Owner |
| --- | --- | --- |
| `Teacher` | The person signed in | Server |
| `Period` | A class meeting at a time | Server |
| `Student` | A person on a roster | Server, from the SIS |
| `Enrollment` | A student's place in a period | Server |
| `Meeting` | One day's instance of a period | Client, then server |
| `Attendance` | One student, one meeting | **Client** |
| `Assignment` | Something scored | **Client** |
| `Score` | One student's result | **Client** |
| `Device` | A signed-in client | Server, except `sync_cursor` |

**Two columns carry the whole sync design.** `marked_at` is the ordering, and `superseded` is
what the latest record does to the one before it. Nothing is updated in place and nothing is
deleted, so §5's rule has no merge in it: a conflict is two records, and the later one wins.
`deleted_at` on `ASSIGNMENT` is the same idea from the other side — an assignment removed on
one device must still exist for a score made offline against it, or that score has nowhere to
go. `points` being null is a third case of the same care: unmarked is not zero, and a teacher
can tell the difference at a glance.

**Marks are append-only.** Changing a mark writes a new record with a later `marked_at`; the latest
wins and the earlier ones are the audit trail. This is what makes the sync rule in §5 simple
enough to be trusted: there is no merge, only an ordering.

An attendance `mark` is one of:

| Mark | Means | Counts as present |
| --- | --- | --- |
| `present` | Default, written only when the teacher confirms the period | Yes |
| `absent` | Not here | No |
| `late` | Arrived after the bell, with the minute recorded | Yes |
| `excused` | Office has a reason on file | Yes |
| `left` | Left during the period | Partly — reported separately |

### What a row actually looks like

Two attendance records for one student, in the order they were written. Tola was marked absent
at 10:21 and walked in at 10:26, six minutes after the bell; the teacher changed the mark, and
nothing was overwritten to do it.

| `id` | `enrollment_id` | `mark` | `marked_at` | `superseded` |
| --- | --- | --- | --- | --- |
| `a1f3c6` | `e77c90` | `absent` | `2027-03-09T10:21:04Z` | `true` |
| `b204e8` | `e77c90` | `late` | `2027-03-09T10:26:41Z` | `false` |

The second record answers "was Tola here?". The first answers "what did the teacher think at
10:21?", which is the question an attendance dispute actually asks, and it is the reason the
first row is still there.

### What the importer is given

The SIS exports one row per enrollment and nothing else. Every `STUDENT`, `PERIOD` and
`ENROLLMENT` in the chart above is built from this file and the timetable that comes with it.

```csv
student_id,last,first,year,period_code,enrolled_from,enrolled_to
10294,Adeyemi,Tola,11,CHEM-P3,2026-09-01,
10295,Brandt,Ida,11,CHEM-P3,2026-09-01,
10311,Duong,Kim,11,CHEM-P3,2026-09-01,2027-03-09
```

An empty `enrolled_to` is the normal case — enrolled until the year ends. Kim's is not empty,
and that one date is why a mark for Kim on 12 March comes back as a rejection in §5 rather
than as a mark, and why the teacher sees it in §6's modal.

---

## 4. Client and server

### What each side is responsible for

::: columns

::: column The client

- Holds every period, enrollment, meeting and mark the teacher can see
- Writes marks locally, immediately, with no network call in the path
- Decides what to send and when: batched, on a timer, and on foreground
- Shows what has not reached the server yet, honestly

::: column The server

- Owns the roster and publishes changes to it
- Accepts batches of marks and acknowledges them individually
- Never silently rewrites a teacher's mark
- Answers "what changed since this cursor?" and nothing broader

:::

### The endpoints

| Method and path | What it does | Request | Response |
| --- | --- | --- | --- |
| `POST /session` | Signs a device in | Email, password or SSO token, device name | Session token, teacher, device ID |
| `GET /roster?since=` | Roster changes since a cursor | Cursor | Periods, enrollments, students, new cursor |
| `POST /marks` | Pushes a batch of marks | Attendance and score records | Per-record acknowledgement |
| `GET /marks?since=` | Marks made on the teacher's other devices | Cursor | Records, new cursor |
| `POST /meeting/:id/confirm` | Closes a meeting's attendance | Meeting, counts | Confirmation, office-visible flag |

### What the wire carries

`POST /marks` is the one worth writing out: it sends a batch, and it is answered **per record**
rather than per batch. A day offline is one request of a hundred and eighty records, of which
two may be refused.

::: columns

::: column The batch

```json
{
  "device_id": "d4b1f0",
  "cursor": "2027-03-09T09:00:00Z/318",
  "attendance": [
    {
      "id": "b204e8",
      "meeting_id": "m88c21",
      "enrollment_id": "e77c90",
      "mark": "late",
      "minutes_late": 6,
      "marked_at": "2027-03-09T10:26:41Z"
    }
  ],
  "scores": [
    {
      "id": "s019ab",
      "assignment_id": "a55e13",
      "enrollment_id": "e77c90",
      "points": 18,
      "marked_at": "2027-03-09T16:02:10Z"
    }
  ]
}
```

::: column The answer

```json
{
  "accepted": ["b204e8", "s019ab"],
  "rejected": [
    {
      "id": "c7e104",
      "reason": "enrollment_ended",
      "detail": "Kim Duong left CHEM-P3 on 2027-03-09"
    }
  ],
  "cursor": "2027-03-09T16:04:00Z/412"
}
```

:::

**Every id in the batch comes back in exactly one of the two lists.** A batch is never half
acknowledged in silence, and a client that sees an id in neither list retries it rather than
assuming the best. The `reason` is from a closed set, because §6's rejection screen has to
turn it into a sentence a teacher can act on:

| `reason` | What the teacher is told | What they can do about it |
| --- | --- | --- |
| `enrollment_ended` | "Kim Duong left your class on 9 March" | Discard it, or re-mark against the period the student moved to |
| `meeting_confirmed` | "Another device confirmed this period" | Look at what that device sent, then re-mark |
| `assignment_deleted` | "That assignment was deleted" | Discard it, or put the assignment back |

A reason the client does not know is shown verbatim as `detail` and kept — an unreadable
message a teacher can photograph beats a mark that quietly disappears.

### Signing in, and the first sync

```mermaid
sequenceDiagram
    Teacher->>Client: email and password
    Client->>Server: POST /session
    Server-->>Client: token, teacher, device id
    Client->>Server: GET /roster?since=0
    Server-->>Client: periods, enrollments, students, cursor
    Client->>Store: write everything
    Client-->>Teacher: today's periods
```

```showsource
Show source
```

### Taking attendance, which must not touch the network

```mermaid
sequenceDiagram
    Teacher->>Client: open third period
    Client->>Store: meeting for today
    Store-->>Client: thirty-five enrollments
    Teacher->>Client: mark four absent
    Client->>Store: four attendance records
    Client-->>Teacher: done, 31 present
    Note over Client,Server: later, on a timer
    Client->>Server: POST /marks (batch)
    Server-->>Client: acknowledged, per record
```

```showsource
Show source
```

### Coming back from a day with no wifi

```mermaid
sequenceDiagram
    Client->>Server: POST /marks (180 records)
    Server-->>Client: 178 accepted, 2 rejected
    Client->>Store: flag the two
    Client-->>Teacher: "Two marks need you"
    Teacher->>Client: resolve
    Client->>Server: POST /marks (2 records)
    Server-->>Client: accepted
```

```showsource
Show source
```

---

## 5. Sync, and what happens when two devices disagree

Every mark a client makes moves through four states. Nothing is ever deleted to resolve a
conflict; a rejected mark waits for the teacher.

```mermaid
stateDiagram-v2
    [*] --> Local : teacher marks
    Local --> Sending : batch leaves
    Sending --> Synced : acknowledged
    Sending --> Local : network failed, retry
    Sending --> NeedsTeacher : rejected
    NeedsTeacher --> Local : teacher re-marks
    Synced --> [*]
```

```showsource
Show source
```

> [!WARNING]
> `marked_at` comes from the device's clock, and the device's clock decides who wins. The
> server stamps `received_at` too, and refuses a `marked_at` more than ten minutes ahead of
> it: a teacher whose iPad is an hour fast would otherwise beat every later correction, from
> anybody, for the rest of the day.

**A mark is rejected only for reasons the teacher can act on:** the enrollment ended before
the date, the meeting was already confirmed by another device, or the assignment was deleted.
A later mark for the same student and meeting is **not** a conflict — it is the new truth, and
the earlier record stays as history.

---

## 6. The screens

### Today — what opens when the app opens

The period that is running now, or the next one if between classes. Attendance is one tap per
absent student; everyone else is present when the teacher confirms.

```wireframe
wireframe: ipad (suite: ActiveUI)
window "Bell — Today" {
  toolbar { !label "Tuesday, 14 March"  !spacer  !button "Sync" }
  row {
    list { "P1 Biology 8:15" "P2 Biology 9:10" "P3 Chemistry 10:20" "P4 Free" "P5 Chemistry 13:30" }
    column {
      !label "P3 Chemistry — Room 114 — 10:20"
      row { !search "Find a student"  !spacer  !label "31 of 35 present" }
      list { "Adeyemi, Tola" "Brandt, Ida" "Castellanos, Mateo" "Duong, Kim" "Eriksen, Lars" }
      row { !spacer !button "Mark all present" !button "Confirm attendance" default }
    }
  }
}
```

```showsource
Show source
```

### The gradebook — one period, one grid

Students down, assignments across. A cell is a score; an empty cell is not zero, it is
unmarked, and the difference matters to a teacher.

```wireframe
wireframe: mac (suite: ActiveUI)
window "Bell — P3 Chemistry" {
  toolbar { !menu "P3 Chemistry"  !spacer  !button "New assignment"  !button "Export" }
  column {
    row { !label "Student" !label "Lab 4" !label "Quiz 2" !label "Titration" !label "Average" }
    list { "Adeyemi, Tola   18/20   9/10   —   92%" "Brandt, Ida   16/20   8/10   24/25   87%" "Castellanos, Mateo   —   7/10   22/25   —" }
    row { !label "Unmarked: 4"  !spacer  !toggle "Show withdrawn" }
  }
}
```

```showsource
Show source
```

### One student, across the term

What a parents' evening needs: everything about one student on one screen, with attendance and
scores together because the question is always about both.

```wireframe
wireframe: mac (suite: ActiveUI)
window "Tola Adeyemi — P3 Chemistry" {
  column {
    row { !image "photo"  column { !label "Tola Adeyemi"  !label "Year 11 — enrolled since September" } !spacer !button "Print" }
    group {
      !label "Attendance: 54 of 57 — 2 absent, 1 late"
      !progress
    }
    group {
      !label "Scores"
      list { "Lab 4   18/20" "Quiz 2   9/10" "Titration   not marked" }
    }
    row { !spacer !button "Add a note" !button "Close" default }
  }
}
```

```showsource
Show source
```

### When marks need the teacher

The only modal screen in Bell, and it appears only after a sync rejects something.

```wireframe
wireframe: mac (suite: ActiveUI)
window "Two marks need you" {
  column {
    !text "These were made offline and the server would not take them."
    list { "Kim Duong — absent, 12 March — left your class on 9 March" "Lars Eriksen — 18/20 Lab 4 — assignment was deleted" }
    row { !spacer !button "Discard" !button "Fix these" default }
  }
}
```

```showsource
Show source
```

---

## 7. What it must do, beyond features

|  | Requirement | How it is checked |
| --- | --- | --- |
| **Speed** | Attendance for 35 students in under 30 seconds, offline | Timed on an iPad with the network off |
| **Offline** | A full teaching day with no network loses nothing | Airplane mode for six periods, then sync |
| **Privacy** | A teacher sees only their own periods; marks leave the device encrypted | Signed-in-as-another-teacher test; TLS pinning |
| **Retention** | Marks are append-only and keep their history for the school year | History visible in the student screen |
| **Accessibility** | Every action reachable by VoiceOver and a keyboard | A full pass per screen, recorded |
| **Capacity** | 6 periods × 35 students × 180 days on the device | Store filled with a year of data, screens still open under 200 ms |

---

## 8. Timeline

The work is nine months, and the date that matters is none of the engineering ones: it is the
first bell of the next school year. A school cannot adopt an attendance app in week three of a
term, so everything below is arranged to make September — with one teacher using it for real a
term earlier, because a pilot that starts in September is not a pilot.

**This is the shape of the work, not its state.** Every bar is hollow because none of it has
started: a specification says what is planned, and what is actually done belongs in the plan,
which fills these same bars in against these same milestones. The colored bars are the ones
with no slack in them.

```mermaid
gantt
    title Bell — from nothing to the first bell of next year
    dateFormat YYYY-MM-DD

    section Foundations
    Data model and local store        :store,     2026-11-30, 4w
    Roster importer, on a real export :importer,  2026-12-07, 5w
    Sign-in and the timetable         :signin,    after store, 3w
    The roster is real                :milestone, m1, 2027-01-18, 0d

    section Offline core
    Attendance, offline, on an iPad   :crit, attend, after signin, 4w
    Thirty seconds for thirty-five    :crit, milestone, m2, after attend, 0d
    The gradebook grid                :grades,    after attend, 4w
    Append-only marks and history     :history,   after attend, 2w

    section Screens
    Today, and the running period     :today,     after attend, 3w
    The student screen                :student,   after grades, 3w
    Rejections, and their screen      :reject,    after student, 2w
    One teacher's whole day           :milestone, m3, 2027-04-19, 0d

    section Sync
    Batched push and acknowledgement  :push,      after grades, 3w
    Two devices, one period           :devices,   after push, 2w
    A day with no wifi, then sync     :crit, soak, after reject, 2w

    section Beyond features
    VoiceOver and keyboard, per screen :access,   after student, 3w
    A year of data on the device      :capacity,  after soak, 2w
    Privacy review and TLS pinning    :privacy,   after soak, 2w

    section Rollout
    Pilot with one teacher            :crit, pilot, 2027-04-26, 8w
    Pilot survived a term             :milestone, m4, 2027-06-21, 0d
    What the pilot sent back          :feedback,  after pilot, 4w
    Office staff and reports          :office,    after feedback, 4w
    School-wide, first bell           :crit, milestone, m5, 2027-09-06, 0d
```

```showsource
Show source
```

|  | Milestone | Date | What has to be true | Who agrees it is |
| --- | --- | --- | --- | --- |
| **M1** | The roster is real | 18 Jan 2027 | A real SIS export becomes periods, students and enrollments with nothing hand-edited | The school's SIS administrator |
| **M2** | Thirty seconds, offline | 15 Feb 2027 | §7's speed requirement, timed on an iPad with the network off | The timing, recorded and repeatable |
| **M3** | One teacher's whole day | 19 Apr 2027 | All four screens of §6, five periods, nothing but the local store | The pilot teacher |
| **M4** | The pilot survived a term | 21 Jun 2027 | A term of real marks for real students, and §5 never lost one | The pilot teacher and the attendance officer |
| **M5** | School-wide | 6 Sep 2027 | Every teacher, every period, and the office's reports | The school |

**Attendance offline is the critical path.** M2 gates the gradebook, the screens and all of
§5: they read the same local store, and until it holds a teaching day's marks safely there is
nothing to show and nothing to sync. The three passes under *Beyond features* are deliberately
**off** the path — they run beside the pilot, checked against §7, and a week's slip in any of
them costs September nothing.

**The pilot starts on a term boundary, not when the engineering finishes.** 26 April is a
school date; if M3 arrives late the pilot does not slide a week, it waits for the next term,
which is why M3 has two weeks of air in front of it and the bar for the pilot does not.

**The empty weeks before September are the margin.** The last engineering lands in mid-August
and the chart leaves the rest of the month blank on purpose: it is what the pilot's findings
and the first week of term will want, and it is the first thing a slip eats.

---

## 9. Open questions

1. **Does the office see attendance before the teacher confirms it?** Assumed no — confirmation
   is what publishes it — but the school's attendance officer should say.
2. **What happens to a mark for a student who withdraws later?** Kept, shown struck through,
   excluded from averages. Needs the registrar's agreement.
3. **One device or many?** The spec assumes a teacher may use an iPad and a Mac, which is why
   `GET /marks` exists. If one device is the rule, that endpoint and half of §5 go away.
4. **SSO or passwords?** `POST /session` takes either; the school's identity provider decides,
   and that decision changes the sign-in screen.
5. **Whose term does the pilot borrow, and who teaches it?** §8 puts the pilot on 26 April with
   one teacher and five periods. Until a name and a timetable are attached to it, M3 and M4
   have a date and no owner, and the April term boundary is the one date in §8 that cannot be
   negotiated with engineering.
