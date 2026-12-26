# Q1 · One navigation sidebar for modern Docs

**Source baseline**  codex/craft-tables at a7c5133a829992ab27a5f9c6d92e321162801580. The Build 323 PDF test repair precedes this milestone. Its Apple rerun is unverified.

## Controls

Tap the sidebar icon beside Back, or beside the secondary pane controls, to reopen the last mode for that side of the editor. Long press or right-click the collapsed icon to jump directly to a mode. When open, use the adjacent chevron, horizontal swipe inside the sidebar or one of three labeled dots. The Folders menu includes a Show Starred preference. The mode menu keeps Focus and Pages & Blocks.

- Folders lists starred and active Docs from the existing summary snapshot plus live panes. Selecting a different Doc targets the requesting side. An already open Doc receives focus. Subject hierarchy, tabs and further customization are Q2.
- Documents reuses Table of Contents, Tasks, Attachments, Find, Replace and Info. Direct inspector commands route here. Disclosure, search controls and row anchors belong to the mounted editor and survive mode changes. Restoration across full document replacement remains a later task.
- Split keeps the primary-title action, the explicit right-side button, active and opened states, swap and Close Split. Tapping a title already on the right swaps panes. Dismissing the sidebar leaves Split intact.

The two-finger Undo and three-finger Redo recognizers are unchanged. Four-finger Quick Open and inline tags belong to Q4.

## Implementation boundaries

The [editor](../App/Sources/Editor/TextDocumentEditorView.swift) keeps the body mounted outside [sidebar transitions](../App/Sources/Editor/DocsNavigationRail.swift). At 780 pt and above the leading dock reserves 276 pt. The editor uses the remaining writing width, including zoom and the gutter calculation. Narrow panes overlay the sidebar. The mode buttons have their own footer. A wide dock stays present during Insert. Reading uses the existing editing restrictions.

The hosting editor owns one [Docs session](../App/Sources/Editor/DocsSplitBridge.swift). Editors register role, identity, presentation and a weak flush callback. Loading and saving use a synchronous transaction. Reject a missing or trashed target, changed pane owner, unresolved draft, marked text, serialization error or failed write before publishing. Check live bindings again after flushing. Swap and close complete through existing Split routines after preflight. Existing canvas save handlers are void callbacks, so durability inside those handlers still needs device evidence. The synchronous access cost on very large notes needs profiling.

No schema, Library, handwriting, global settings or original shared switcher changes. Do not change the Library manifest to populate an empty sidebar. Folders uses only existing summaries. A missing cache can temporarily limit the list to the open Docs.

## Acceptance and rollback

Run the [permanent cases](regression-tests.md) IX-08 through IX-12 with [transaction tests](../Regression/iOS/DocsNavigationRailTests.swift) and [hosted editor tests](../Regression/iOS/DocsInsertionWorkflowTests.swift). Also run KA-01 through KA-07, WD-01 through WD-03, DS-15, DS-16 and PF-30. Record exact build and environment. Keep device acceptance open until observed.

1. Compare single Doc, dual Docs, and each mixed orientation with disposable Pages, Single Page and Whiteboard notes. Check the original Classic and handwriting-only drawer separately. Verify the existing note list, swap, ratio, resize, close and per-note Undo. Confirm the same spelling of a tag in a handwritten note remains unchanged.
2. In a nested Doc, select text, fold a page, scroll the inspector, switch all modes, collapse and reopen. Check caret, scroll and stable connected text view. Repeat with an empty summary cache and a secondary Doc.
3. At 779/780/781 pt, open Insert, Page Style, formula and Find, test Escape, rotate and vary text size. Check VoiceOver, RTL, Reduce Motion, pointer, docked selection and reading position. Confirm no hidden footer rows, unwanted global gestures or overlapping pane.
4. Fail destination read, outgoing write and text serialization independently. Force stale owners. Confirm no displaced draft or history, correct error feedback, then retry after resolving the error. Check a mixed swap with pending ink and a rapid second switch. Profile large files and optimized Release.

Rollback the isolated Q1 commit if necessary. Restore the old modern Outline and Switch note entry points together. No data migration or document downgrade is required. Preserve all newer work and historical test evidence.
