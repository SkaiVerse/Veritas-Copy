# Phase 8O.5 — Collections & Record Pages (`G15`, `G16`, `G17`, `G14`)

**Branch:** `codex/craft-tables`  
**Base:** `b55ad50e2e8c5d627a508b213276529e7e6e140a`  
**Scope:** Modern Docs inline Collections only (`DocsCollectionInlineStore`, `DocsCollectionCard`, `DocsCollectionMenus`, `DocsCollectionTable`). Standalone Collections, Library, Whiteboard, Pages Notes, Canvas, and Classic toolbars are untouched.

## Findings addressed

### G15 — Single-pass async view reference inspection with incomplete-count warning

- **Root cause:** `requestDeleteView` ran two synchronous full-library scans on the main thread and silently skipped unreadable notes.
- **Fix:**
  - `App/Sources/Editor/DocsCollectionInlineStore.swift`: added `DocsViewReferenceInspector.Report` (`placements`, `notes`, `unreadableNotes`, `isIncomplete`) and single-pass `inspect(collectionID:viewID:in:)`. Existing count helpers delegate cleanly.
  - `App/Sources/Editor/DocsCollectionCard.swift`: updated both inline and expanded `requestDeleteView` to run `inspect` once in a detached background task and surface an explicit warning when `unreadable > 0` (`"Warning: N note(s) could not be read, so link counts may be incomplete."`).

### G16 — Eliminate redundant row filtering between gutter and grid

- **Root cause:** `DocsCollectionTable` evaluated `projection.matchingRows(in:query:)` twice per render (once for the pinned gutter, once inside `rowsArea`).
- **Fix:** Passed the precomputed `groupsWithRows` (`[(group: CollectionViewResult.Group, rows: [CollectionViewResult.Row])]`) and `totalMatched` directly into `rowsArea`, cutting search/projection filtering work in half per frame.
- **Remaining gap:** Profiling 5k/10k/50k records on physical iPad hardware and cross-card revision-keyed snapshot sharing remain pending Apple/device verification.

### G17 — Drag handles for property reordering & explicit summary scope labels

- **Root cause:** Property reordering had only step buttons, and the calculation footer labeled saved-filter scope simply `"Matching"`, which could look ambiguous when live search was active.
- **Fix:**
  - `App/Sources/Editor/DocsCollectionMenus.swift`: retained accessible `chevron.up`/`chevron.down` step buttons and added `line.3.horizontal` drag handles using native SwiftUI `.draggable`/`.dropDestination`.
  - `App/Sources/Editor/DocsCollectionTable.swift`: labeled scope `"Matching (saved filters)"` vs `"All records"` and added an explicit `"Summaries reflect saved filters, not live search."` note inside the menu whenever live search is active.

### G14 — Decision boundary for rich record bodies and reciprocal links

- Rich block record bodies inside Collection records and editable two-way cross-Collection links remain intentionally gated behind explicit owner storage/migration approval. No destructive schema migration or automatic two-way linking was introduced.

## Tests & verification

- Added unit test `testViewReferenceInspectorReportMarksUnreadableNotesIncomplete` in `Regression/iOS/DocsParityTests.swift`.
- Portable check (`python3 Regression/check.py`) and static audit passed on Windows; Apple `swift test`, simulator, and 5k/10k/50k physical iPad profiling remain pending CircleCI / device testing.

## Regression IDs

`CL-23`, `CL-55`, `CL-82`, `CL-94`, `CL-102`, `CL-103`

## Rollback

Revert only this commit. Zero schema changes.
