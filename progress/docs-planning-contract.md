# Veritas Docs Planning, Inbox, Recurrence & Completion Contract

Status: **Design & boundary specification only** (Phase 08 — `D03.1`, `D03.2`, `D03.3`, `D03.4`).
No unapproved Inbox, recurrence, description, or dated completion-log schema fields are written by the app today.

## 1. Current Implemented Behavior & Protected Boundaries

- **Single task owner (`D03.1`):**
  - Checklist markers (`"○ "` / `"☑ "`) inside the owning `TextBlock` own the task title and completion state.
  - `TextBlockTask` stores only explicit metadata (`priority`, `scheduled`, `due`, `reminder`).
  - `DocsQuickEntry` and `DocsCapture` write only to an explicit target (`.doc(owner, page)` or `.daily(day, id)`), refuse stale removed pages without redirecting to root, refuse peer Split View owners (`DocsPlanningError.peer`), retain the exact draft on failure with an explicit Retry button, and surface `Owner:` before saving.
  - `TextTaskList` labels origin explicitly (`Origin: <noteTitle> · Daily Note <day>` or `· Document`) and separates row tap (open Task Details in note) from the trailing `"Show in Document"` button (`edit: false`).
  - `DocsTaskDetailsSheet` displays `Owner: <ancestorPath>` adjacent to Schedule, Deadline, and Remind Me controls.
- **Independent day actions (`D03.2`):**
  - Browsing `DocsCalendarView`, `DailyNoteSheet`, or `DocsDayLink` never creates notes or triggers template lookups.
  - `DocsCalendarView` resolves and validates `DocsDayTaskDestination` (`.existingDoc`, `.existingDaily`, or explicit opt-in `.newDaily`) **before** any template lookup.
  - Scheduling a task into an existing non-daily Doc sets `details.scheduled` without creating a Daily Note or loading a Daily template.
  - `Move to Daily Note` saves the destination **first** (`saveExternalCapture`) before removing the source block. Cross-document Undo is **not** atomic: if the app terminates after destination persistence and before source removal, inspect both owners before retrying. Materialize the source identity, verify the saved destination, then persist removal. Another append of the same block ID stops with an inspection message. Never delete by title.
- **Completed recovery (`D03.3`):**
  - `DocsPlannedTask.ordered(on:rows:zone:)` and `DocsPlannedTask.completed(on:rows:zone:)` share one internal `matching(_:rows:completed:zone:)` rule and one deterministic sort (`title → noteTitle → noteID → ordinal`), with separate inclusion criteria. Open matches any badge. Completed matches scheduled civil day only (owner Test 25). Due, reminder and Daily alone never establish completion time.
  - `DocsPlannedTask.allCompleted(rows:)` exposes unscheduled completed tasks alongside dated ones.
  - Completed tasks remain stored at their original source block and are surfaced explicitly with live counts in:
    - `DocsInspectorSidebar` Tasks tab (`Open (N)` / `Completed (N)` segmented view, pure view state in `DocsRailMemory.showCompletedTasks`).
    - `DocsCalendarView` (`Completed tasks scheduled for YYYY-MM-DD` and `View All Completed Tasks`, including `0` / empty and yesterday states).
    - `DocsDailyTasksCard` (`Completed Tasks` disclosure with count and empty state).
    - `TextTaskList` (`View Completed Tasks (N)` quick action derived from the same `TextTaskRow.select(..., filter: .completed, ...)` rule).
  - Completing a task inline in modern Docs shows a transient `"Completed · <title> · View completed · Undo"` banner (`TaskCompletionNotice`), guarded by `document.id`, `docUndoTimeline.count`, `document.richBodyPlainText`, `!docViewMode.isReadOnly`, and `undoAvailable`.
- **Protected untouched boundaries (`D03.4`):**
  - `TextTaskAlerts` keeps explicit opt-in `UNUserNotificationCenter` authorization, `activeIDs` guard, 48-slot bounded future queue (`TextBlockReminder.pending`), generic privacy-preserving copy, GMT/Gregorian non-repeating triggers, and reconciliation across suspension points.
  - `DocsTaskScan` keeps generation-guarded cancellation and live-pane precedence over disk reads.
  - Classic `TextTaskSheet`, `LibraryRootView` Home Quick Actions (`GAP-10`), `FilesFolderBackupManager`, handwritten notes, standalone whiteboards, and Canvas tables remain unchanged.

## 2. Inventory: Menu Parity vs New Data Work (`D03.4`)

| Capability | Current Status | Storage / Authority |
| --- | --- | --- |
| Task sorting (`due`, `scheduled`, `priority`, `note`, `reminder`) | Implemented (view-only) | Transient state; never mutates documents |
| Task grouping (by ancestor path in Inspector, by day badges in Calendar) | Implemented (view-only) | Transient state; never mutates documents |
| Cancel draft / picker (`Quick Entry`, `Add Task`, `Task Details`, `Move to Daily`) | Implemented | Dismisses with zero write and unchanged caret/undo |
| Quick Entry (`Cmd+Shift+E` / menu) | Implemented | Explicit `.doc` / `.daily` target; draft preserved on error |
| Reminders (offline dates + opt-in local alerts, 48-slot bound) | Implemented | `TextBlockTask.reminder`; `TextTaskAlerts` opt-in |
| Durable Inbox owner | **Proposal only (not enabled)** | Requires agreed owner decision (Section 3) |
| Task descriptions / sub-notes | **Proposal only (not enabled)** | Requires optional versioned schema (Section 4) |
| Recurrence / repeat series | **Proposal only (not enabled)** | Requires optional versioned schema (Section 4) |
| Dated completion history log | **Proposal only (not enabled)** | Distinct from Completed items view (Section 4) |
| External calendar / EventKit / H23–H24 routes | **Out of scope** | Prohibited without explicit authorization & entitlements |

## 3. Proposed Durable Inbox Contract (`D03.1` — Not Enabled)

Before introducing a dedicated Inbox instead of routing to an explicitly chosen existing Document (`.doc(owner, page)`), owner approval is required for:

1. **Durable owner & identity:** A single canonical `UUID` (or explicit `isInbox` flag on an ordinary `VeritasDocument`), never a hidden synthetic Daily Note.
2. **Visibility:** Explicitly visible in Library/Docs folders and exportable as a normal document (no hidden orphan files).
3. **Backup & restore:** Covered by existing SHA-256 `Assets/`, `manifest.json`, `.veritasbackup`, and `FilesFolderBackupManager` sync with deterministic duplicate conflict resolution if two backups restore an Inbox (never auto-merge).
4. **Deletion & recovery:** Trashing the Inbox follows normal Trash/Restore semantics; Quick Entry must report unavailable owner rather than silently recreating a replacement or redirecting to Root.
5. **Migration & rollback:** Older app versions read it as a regular `TextDocument` without data loss.

## 4. Proposed Optional Schema for Recurrence, Descriptions & Completion Log (`D03.4` — Not Enabled)

If approved in a future phase, extend `TextBlockTask` strictly with **optional** `decodeIfPresent` properties under an explicit `schemaVersion: Int?` (`nil` = current v1 4-field tasks) and add round-trip + unknown-field preservation tests **before** enabling any UI write:

1. **Task description (`description: String?`):** Plain optional text kept separate from the checklist marker line so existing v1 readers still display the title and completion state.
2. **Recurrence (`recurrence: RecurrenceSpec?`):**
   - `seriesID: UUID` — stable identity shared across occurrences of one recurring series.
   - `rule` — calendar-unit frequency (`daily`, `weekly`, `monthly`, `yearly`, `interval`, `weekdays`), never fixed `86_400`-second arithmetic.
   - `anchorDay: TextNoteDay` & `timeZoneID: String?` — civil-day anchor for schedule/due dates vs explicit instant + recorded zone ID for timed reminders.
   - `skippedOccurrences: [TextNoteDay]?` — explicitly skipped civil dates; skipping records the date in the series and does **not** delete the series or spawn a blank note.
   - `exceptions: [RecurrenceException]?` — per-occurrence overrides (`rescheduledDay`, `customReminder`, `detachedNoteBlockID`). Editing one occurrence creates/updates an exception; editing the series preserves existing exceptions unless explicitly reset.
   - **Single-successor idempotency:** Completing occurrence `k` records `spawnedForOccurrence: TextNoteDay?` keyed to `(seriesID, occurrenceDay)`. Reopening occurrence `k` and completing it again, or retrying after a crash, checks whether a successor for `k` already exists (active or completed) and **never** spawns a second successor.
   - **Series ownership:** One explicit owning document/block owns the recurrence definition; moving the series keeps `seriesID`, `skippedOccurrences`, and `exceptions` intact. Deleting or converting to text must prompt: *this occurrence only* vs *entire series*.
   - **Timezone & DST changes:** Civil-day rules evaluate in the task's recorded `timeZoneID` (or current device zone only when explicitly opted into floating local time). Spring-forward / fall-back transitions must never skip or double-fire an occurrence; timed reminders still serialize as GMT/Gregorian non-repeating `UNCalendarNotificationTrigger` requests.
3. **Dated completion log (`completionLog: [CompletionEntry]?`):**
   - Kept strictly distinct from the current **Completed items list** (which reflects blocks currently marked `"☑ "`).
   - Records `{ completedAt: Date, occurrenceDay: TextNoteDay?, actorNoteID: UUID, blockID: UUID }` only if historical completion analytics are explicitly requested.
   - Bounded/compacted policy and export disclosure required before persistence.
4. **Migration & rollback:**
   - Opening a v1 note writes nothing.
   - Older writers encountering unknown optional fields must remain read-only on those blocks or preserve unknown JSON keys rather than overwriting them.
   - On owner/version mismatch, disable the new write route, preserve the draft, and keep the explicit v1 destination path active.
