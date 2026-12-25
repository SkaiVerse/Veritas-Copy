# Docs 8M.3 · Tasks, reminders and daily notes inside Docs

Base `57a8733a44e9789ea5fed84f6472c5fd301b83b8` on `codex/craft-tables`. Permanent cases: `TK-19`, `WD-11` (alongside `TK-07` through `TK-18`, `WD-04` through `WD-10`, `IT-01` through `IT-04`, `ST-02`).

All UI and interaction changes are strictly scoped to **modern Docs (`!classicToolbars`)**. Classic toolbars keep `TextTaskSheet` unchanged. No new global Calendar, Tasks, or Library UI was introduced; Whiteboard, Infinite Canvas, Pages Notes, Single Page Notes, PDF reader, PencilKit/Metal ink, canvas tables, mind maps, Library, and standalone Collections remain untouched. Zero `Codable` schema changes.

## Craft reference video evidence

Keyframes were extracted locally outside Git from the supplied recordings and inspected directly:

| Clip | Inspected times | Observed Craft behavior | Veritas 8M.3 implementation |
|---|---|---|---|
| **V11** (69221) | 0:06, 0:14, 0:19, 0:26, 0:38, 0:48 | Tasks tab shows `TASKS`, ancestor breadcrumb (`When? › Why?`), divider, square/blue-check checkboxes mirrored with the body; selected task highlights its body row; blank task lines are excluded. | Fixed `DocsInspectorModel` to recognize native Veritas `"○ "` / `"☑ "` task markers (in addition to legacy `"☐ "` / `"- [ ] "` prefixes), added inline checkbox toggle directly in `DocsInspectorSidebar`, `+` quick-add button, priority dot, scheduled/due/reminder badges, overdue red tint, and trailing details button. |
| **V32** (77282) | 0:50, 0:55, 0:60, 0:68, 0:80 | Block Actions exposes `Move to Daily Note >`, opening a searchable date list (`Sun, 3 Jan 2027`, etc.). | Added `DocsMoveToDailyNoteSheet` with searchable upcoming/existing civil dates and arbitrary `DatePicker`, saving the destination Daily Note to disk **first** before removing the block from the source note (so source data is never lost on write failure). |
| **V34** (77440) | 0:30, 0:34, 0:40, 0:48, 0:58 | Mixed bullet, numbered, and task lists keep consistent spacing and distinct checkbox affordance. | Preserved native `○ ` / `☑ ` list markers and UTF-16 anchor offsets across edits, toggles, and renames. |
| **V48** (79251) | 0:12, 0:20, 0:38, 0:49, 0:74, 0:98 | Global Tasks inbox/upcoming/all view is an external surface; Docs tasks remain tied to their source document and heading path. | Documented as interoperability check only; no new global Tasks UI created. Source ancestor path is displayed in both `DocsInspectorSidebar` and `DocsTaskDetailsSheet`. |
| **V49** (79377) | 0:12, 0:25, 0:35, 0:52, 0:70, 0:78, 0:88 | Dated Doc shows bold relative title (`Tomorrow, Sat, 26 Dec`) with `< 26 Dec 2026 >` pill. Quick task composer exposes distinct Schedule (`calendar`) and Deadline (`flag`) pickers with `Clear`. Setting a reminder while alerts are off shows a dismissible `Turn on Notifications` card without blocking save. | Added `DocsDailyNoteHeaderBar`, `DocsQuickTaskComposer`, and `DocsTaskDetailsSheet` with editable title, checkbox, segmented Priority, distinct `Schedule` / `Deadline` / `Remind Me` pickers with `Set` / `Clear`, and a calm dismissible local-alerts notice wired to `TextTaskAlerts.shared.setEnabled(true, ...)` only on explicit tap. Tasks and reminder dates remain saved even when LiveContainer notifications are unavailable or denied. |
| **V50** (80593) | 0:05, 0:10, 0:16, 0:20, 0:25 | Today's Daily Note highlights `Today` in accent blue and displays an inline `Tasks` card with `+` quick add and a collapsible `Completed Tasks` row. | Added `DocsDailyTasksCard` projecting live tasks directly from `DocsInspectorProjection.tasks` with zero duplicate storage. |
| **V51** (80684) | 0:04, 0:12, 0:24 | Dated Doc supports the same Page Style and View menus as ordinary Docs without losing date identity. | `DocsDailyNoteHeaderBar` and `DocsDailyTasksCard` live inside `titleHeadingSection` alongside `DocsCover` and `activePageStyle`, preserving `dailyDate` across preview, Cancel, Apply, and reopen. |

## Files created and modified

- **New:** [DocsTasksAndDaily.swift](../App/Sources/Editor/DocsTasksAndDaily.swift) — `DocsTaskMutation` (`@MainActor` helpers `toggleTaskCompletion`, `appendTask`, `extractBlock`, `appendingMovedItem`, plus pure `formatRelativeDayHeader` and `civilDateWindow`), `DocsDailyNoteHeaderBar`, `DocsDailyTasksCard`, `DocsTaskDetailsSheet`, `DocsQuickTaskComposer`, and `DocsMoveToDailyNoteSheet`.
- **Modified:** [TextTaskEditor.swift](../App/Sources/Editor/TextTaskEditor.swift) — optional `editedTitle: String? = nil` on `TextTaskDraft` so modern Docs can rename existing task titles while preserving block ID, strikethrough, and UTF-16 anchor shifts. Classic `TextTaskSheet` stays identical.
- **Modified:** [DocsInspectorModel.swift](../App/Sources/Editor/DocsInspectorModel.swift) — recognizes native Veritas `"○ "` / `"☑ "` task markers (fixing prior `"☐ "` mismatch), adds `priority`, `scheduledLabel`, `dueLabel`, `reminderLabel`, `hasReminder`, and `isOverdue`.
- **Modified:** [DocsInspectorSidebar.swift](../App/Sources/Editor/DocsInspectorSidebar.swift) — inline checkbox toggle, `+` quick-add task button, priority dot, distinct schedule/due/reminder badges, overdue tint, and trailing details button.
- **Modified:** [TextDocumentEditorView.swift](../App/Sources/Editor/TextDocumentEditorView.swift) — wired strictly under `!classicToolbars`: `DocsDailyNoteHeaderBar` + `DocsDailyTasksCard` for dated Docs, `DocsTaskDetailsSheet`, `DocsQuickTaskComposer`, `DocsMoveToDailyNoteSheet`, `presentTask(for:)`, `toggleTaskInline(_:)`, `appendQuickTask(title:details:)`, `openExistingDailyDay(_:summary:)`, and `moveBlockToDaily(snapshot:day:)`.
- **New test:** [DocsTasksAndDailyTests.swift](../Regression/iOS/DocsTasksAndDailyTests.swift) — 5 hosted tests covering native `"○ "`/`"☑ "` projection & empty-line exclusion, inline toggle mirroring & block ID retention, quick append & editable title, relative day header & `Move to Daily Note` extraction/append, and DST/leap-day civil date windowing.
- **Updated catalogue:** [regression-tests.md](regression-tests.md) and [check.py](../Regression/check.py) — registered `TK-19` and `WD-11` (total catalogue: `481`).

## Key safety & compatibility invariants

1. **Zero schema change:** Uses existing `VeritasDocument.dailyDate`, `TextBlock.task`, `TextBlockTask`, `TextBlockReminder`, `TextNoteDay`, and `DailyNoteIndex`.
2. **Atomic Move-to-Daily ordering:** `moveBlockToDaily` validates, builds, saves, and flushes the destination Daily Note **before** committing removal from the source note. If destination creation/write fails, the source note stays untouched. Source removal uses ordinary document undo.
3. **LiveContainer-safe reminders:** Setting `Remind Me` persists locally immediately. Device alerts remain opt-in and off by default; denied/unavailable notifications never block or discard a task or reminder date.
4. **No new global UI:** External task lists, global Calendar views, and batch cross-doc task actions remain outside Docs-only scope (`V48–V50`).

## Verification

- **Windows Python 3.15:** `python3 Regression/check.py` (portable tests, catalogue `481` entries, diff whitespace, handover gate) and `verify_8m3.py` (delimiter balance, zero mixed `.frame()`, zero `.obsidian`, zero `async inout`, zero `debugDescription`, exact `@MainActor` verification for `TextBlockRTF.saving`). Hosted inventory: `214` test methods across `35` files.
- **Unverified (Apple/device):** Swift compilation, `swift test --package-path Packages/VeritasKit` (Debug/Release), XcodeGen, hosted iPad simulator Debug/Release (including `DocsTasksAndDailyTests` and `DocsInspectorTests`), and physical iPad verification against V11, V32, V34, V48, V49, V50, V51 (including LiveContainer notification availability/denial, DST/midnight rollover, and split-pane switching).

## Known limitations & follow-up

- `Move to Daily Note` currently moves a single paragraph/task block; multi-block selection moving stays in `DocsBlockOrganizer` / `8N.1` retrospective review.
- Creating a brand-new Daily Note via `Move to Daily Note` saves it to `manifest.json` and `Notes/` without force-switching away from the source note; `NoteEditorView`'s in-memory `allSummaries` refreshes on next library sync or Daily Notes reopen.
- Craft's inline block-level hover date pill and inline task composer directly inside the TextKit stream (vs sheet presentation) are tracked for the post-Phase-8 retrospective 1:1 Craft parity pass.

## Rollback

Revert only the Phase 8M.3 commit on `codex/craft-tables`. Because there are zero schema or storage format changes, existing documents, tasks, reminders, and Daily Notes remain 100% readable by prior builds.

## Build 298 repair

CircleCI build 298 (`xcodebuild test` Debug simulator, Xcode 26.6) failed in `SwiftCompile` on `extra argument 'task' in call` because `TextBlock.init` only accepts `(kind:depth:content:)` (`task` is a mutable stored property assigned after initialization).

- Fixed 3 reported sites in [DocsTasksAndDailyTests.swift](../Regression/iOS/DocsTasksAndDailyTests.swift) (lines 23, 55, 133). The other 3 errors (`items[0].priority`, `extracted.taskDetails.priority`, `trimmingCharacters(in: .whitespacesAndNewlines)`) cascaded from those failed declarations.
- Proactively fixed 2 identical sites in [DocsTasksAndDaily.swift](../App/Sources/Editor/DocsTasksAndDaily.swift) (lines 144, 267).
- Full repo scan confirmed zero remaining `TextBlock(` calls with invalid `task:`/`id:`/`focusRule:`/`card:`/`isCellPage:` arguments.
- Rollback: revert only this repair commit to restore the `extra argument 'task'` compile errors.

## Build 299 repair

CircleCI build 299 (`xcodebuild test` Debug simulator, Xcode 26.6) confirmed the build 298 fix and failed on a single error: `TextBlockIndex.offsets` is `internal` to `DocumentModel` (`DocsTasksAndDaily.swift:241:63`).

- Replaced the manual `offsets` check with `TextBlockIndex(existingPlain, saved: destination.textBlocks).blocks`, which uses the `public` initializer and also enforces `TextBlockIndex.valid(_:)`.
- Repo scan across `App/Sources` and `Regression/iOS` confirmed zero remaining `TextBlockIndex.offsets` references.
- Rollback: revert only this repair commit to restore the `internal` access error.
