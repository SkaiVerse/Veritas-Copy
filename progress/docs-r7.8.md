# Phase R7.8 · Tasks, Calendar, Daily Notes and Quick Entry

Baseline: `codex/craft-tables` at [R7.7](docs-r7.7.md) `6662f40de5202a4796a6507e49016511478c2f4f` (local only, **15 ahead** of origin before commit). Local commit only (do not push). Covers **R7.8-A through R7.8-E** (`F34–35`, `A13`, `TK-02`, `TK-07..22`, `WD-04..13`, `DI-03`, `DI-11`, `IT-01..04`, `DA-01`, `PF-30`).

## Evidence inspected

- Handoff files `35 R7 feature plan.md`, `36 R7 work items.csv` (exact `R7.8` rows `A`–`E`), `37 R7 coverage.csv` (96 R7.8-routed rows).
- Source files read: `DocsPlanning.swift`, `DocsCapture.swift`, `DocsQuickEntry.swift`, `DocsCalendarView.swift`, `DailyNoteSheet.swift`, `DocsTasksAndDaily.swift`, `DocsFolderBrowser.swift`, `DocsInspectorSidebar.swift`, `TextTaskEditor.swift`, `TextTaskAlerts.swift`, `TextTaskList.swift`, `TextBlockDay.swift`, `TextBlockReminder.swift`, `TextBlockTask.swift`, and `TextDocumentEditorView.swift` task/capture/Daily wiring.
- Existing test suites inspected: `DocsPlanningTests.swift`, `DocsTasksAndDailyTests.swift`, `DailyNoteTests.swift`, `TextBlockTaskTests.swift`, `TextBlockDayTests.swift`, `TextBlockReminderTests.swift`.

## Work-item disposition

| Row | Status | Confirmed findings and action |
|---|---|---|
| R7.8-A | Implemented | Audited `DocsCapture`, `DocsQuickEntry`, `DocsFolderBrowser`, and `TextDocumentEditorView` capture/external-save guards (no root fallback, no peer overwrite, draft preserved on failure, Home shortcuts untouched). Fixed stale page-load `failure` banner persisting in `DocsQuickEntry` when switching `owner` to a valid Doc (clear `failure = nil` in `.onChange(of: owner)`, preserving `.onChange(of: matches.map(\.id))`). |
| R7.8-B | Implemented | Audited `DocsPlannedTask`, `DocsTaskScan`, `TextTaskRow.select`, and `DocsCalendarView.plannedWork` (independent civil days, strict Today / Due Only / Reminder Only / Rollover / Upcoming predicates, live-owner precedence, cancellation tokens). Fixed nondeterministic Dictionary-order sorting for same-title tasks in `DocsCalendarView.plannedWork` by adding pure `DocsPlannedTask.ordered(on:rows:zone:)` (`title` → `noteTitle` → `noteID.uuidString` → `ordinal`). |
| R7.8-C | No change needed | Verified `DocsDayLink` (strict `veritas-day://daily/<YYYY-MM-DD>` round-trip), `TextNoteDay` (DST/leap/timezone-safe Gregorian civil day), `DailyNoteIndex` (explicit choice on duplicate days, latest-by-ID deletion handling), and `DocsCalendarView` / `DailyNoteSheet` (browsing never creates duplicates). |
| R7.8-D | Implemented | Audited `DailyNoteWorkflow.make`, `DocsDailyPlan.template`, `DocsMoveToDailyNoteSheet`, `DocsTaskMutation.extractBlock` / `appendingMovedItem`, `moveBlockToDaily` (writes destination before removing source), and `DocsTaskDetailsSheet`. Fixed `DocsTaskDetailsSheet.save(remove: false)` allowing existing task titles to be cleared to whitespace (`"○ "`, omitted from Tasks inspector and `DocsDailyTasksCard`). |
| R7.8-E | No change needed | Audited `TextTaskAlerts` and `TextBlockReminder`: explicit permission checks, honest denied/partial status (no false success), serialized `reconcile` with `dirty` re-check, `edits` live merge over pending `scan`, GMT/Gregorian non-repeating triggers, stale/completed/template/deleted exclusion via `TextBlockReminder.obsolete`, and 48-slot bounded queue. Preserved `activeIDs` guard so deleted notes cannot re-queue reminders. H23–24 external routes, Inbox persistence, recurrence, and new permissions remain outside R7.8. |

## Files changed

- `App/Sources/Editor/DocsQuickEntry.swift`: clear stale `failure` when switching `owner`.
- `App/Sources/Editor/DocsPlanning.swift`: add pure deterministic `DocsPlannedTask.ordered(on:rows:zone:)`.
- `App/Sources/Editor/DocsCalendarView.swift`: use `DocsPlannedTask.ordered(on:rows:)` in `plannedWork`.
- `App/Sources/Editor/DocsTasksAndDaily.swift`: reject empty trimmed titles for all non-remove saves in `DocsTaskDetailsSheet`.
- `Regression/iOS/DocsPlanningR78Tests.swift` (new, 3 methods).
- `Regression/test_portable.py`: added `test_r78_tasks_calendar_daily_and_quick_entry_require_individual_results`.

## Protected areas untouched

Handwritten Notes, Handwritten Pages, Standalone Whiteboards, PencilKit/canvas tools, Library, Subjects, Dividers, Home Quick Actions (`GAP-10`: New Task → Calendar, Search Notes → All Notes, Today → first match), shared tags, FTS5 indexing, `FilesFolderBackupManager`, Classic toolbars, original Split, CI workflows, and R0–R7.7 repairs. All four owner holds stay in effect.

## Verification & limitations

- **Windows portable checks (`Python 3.11.9`):** `Regression/check.py` passed (`523` catalogue entries, **32/32** portable tests OK).
- **AST syntax parse (`@ast-grep/lang-swift`):** **0 syntax errors** across `DocsQuickEntry.swift`, `DocsPlanning.swift`, `DocsCalendarView.swift`, `DocsTasksAndDaily.swift`, and `DocsPlanningR78Tests.swift`.
- **Inventories:** **390** hosted XCTest methods (`+3` in `DocsPlanningR78Tests`), **285** package methods, **32** portable tests (`+1`).
- **Unverified on Windows:** `Regression/check.py --full` stops at `swift missing. Apple tests unverified.` Apple compilation, type checking, `swift test`, `table_tests.py` (Debug + Release), simulator execution, live `UNUserNotificationCenter` permissions/delivery, and physical iPad Quick Entry/Calendar/Daily/task workflows remain **Unverified**.

## Rollback & next step

Revert only this local `[Phase: R7.8]` commit to restore R7.7 (`6662f40`). No schema, asset, or migration changes. **Stop after R7.8** — next sub-phase when authorized is **R7.9** (Code blocks and mathematics).
