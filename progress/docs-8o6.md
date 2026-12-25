# Phase 8O.6 — Tasks & Daily Notes (`G12`, `G21`)

**Branch:** `codex/craft-tables`  
**Base:** `39ee6ba03b5c26ce1fd5b707507338968a61c9f0`  
**Scope:** Modern Docs tasks and Daily Note moves only. Global Library, Calendar, Whiteboard, Pages Notes, Canvas, and Classic toolbars are untouched.

## Findings addressed

### G12 — Rich-content preservation, same-note rejection, concurrency guard & alert reconciliation on `Move to Daily`

- **Root cause:** `DocsTaskMutation.extractBlock` / `appendingMovedItem` dropped rich attributed runs (bold/italic/colors/links), `moveBlockToDaily` did not reject moving onto the same Daily Note, did not check for concurrent destination edits before saving, and did not reconcile source-note task alerts after removal.
- **Fix:**
  - `App/Sources/Editor/DocsTasksAndDaily.swift`:
    - `extractBlock` now returns `richContent: NSAttributedString` preserving the exact attributed substring of the moved block.
    - `appendingMovedItem` accepts optional `richContent: NSAttributedString? = nil` and appends the preserved attributed runs directly (falling back cleanly to plain title when `nil`).
  - `App/Sources/Editor/TextDocumentEditorView.swift`:
    - Rejected moving a block onto the active note's own `dailyDate` (`"Already on YYYY-MM-DD"`).
    - Recorded `expectedDestinationModifiedAt` and re-verified before `store.saveDocument(destination)`, throwing `TextBlockError.stale` if modified concurrently.
    - Called `TextTaskAlerts.shared.changed(extracted.sourceAfterRemoval)` alongside `TextTaskAlerts.shared.changed(destination)` so stale reminders on the source note are reconciled immediately.
- **Honest remaining note:** `TextBlock.id` is an immutable `let` property on `DocumentModel.TextBlock`, so a moved block receives a new UUID in the destination note; cross-note atomic transaction journal / backlink rewrite remains a future design item if needed.

### G21 — Task recurrence & global task workspace (Decision boundary)

- Recurrence rules (stable occurrence IDs, completion exceptions, timezone/alert dedup) and a global Library Inbox/Today/Upcoming/Calendar workspace extend beyond Docs scope and remain explicitly gated pending owner approval.

## Tests & verification

- Verified existing `DocsTasksAndDailyTests.swift` compatibility (`richContent` defaults to `nil`, named tuple members preserved).
- Portable check (`python3 Regression/check.py`) and static audit passed on Windows; Apple `swift test`, simulator, and LiveContainer alert reconciliation checks remain pending CircleCI / device testing.

## Regression IDs

`TK-07`, `TK-19`, `WD-01`, `WD-11`, `KA-01`, `BL-07`

## Rollback

Revert only this commit. Zero schema changes.
