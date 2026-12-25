# Phase 8O.2 — Document Flow & Block Ownership (`G5`, `G6`)

**Branch:** `codex/craft-tables`  
**Base:** `8b0abd48818980d7fb2439f22f7faa8bf6e4c79b`  
**Scope:** Modern Docs (`!classicToolbars`) only. Classic toolbars, Whiteboard, Infinite Canvas, Pages Notes, Single Page Notes, PDF reader, PencilKit/Metal ink, canvas tables, mind maps, Library, and standalone Collections are untouched.

## Findings addressed

### G5 — Margin-bound image and table blocks

- **Root cause:** Modern Docs still exposed `Anchored`/`Floating`, `Wrap Text`/`Break Text`/`In Front of Text`, `Float Table`/`Follow Text`, and free left/center/right X-offset buttons, allowed horizontal dragging in `DocsImageDraft` and `tableGesture`, and offset `modernTableObjectView` by `rect.x`.
- **Fix:**
  - `App/Sources/Editor/DocsTableBar.swift`: removed `Float Table`/`Follow Text` and `Wrap Text`/`Break Text`/`In Front` menu items from modern Docs table menus (mounted only inside `TextDocumentEditorView`).
  - `App/Sources/Editor/TextDocumentEditorView.swift`:
    - Wrapped `Anchored`/`Floating`, `Wrap Text`/`Break Text`/`In Front of Text`, and free horizontal alignment controls inside `if classicToolbars { ... }` in `photoActions(_:)`.
    - Guarded `case .placement:` with `guard classicToolbars else { return }`.
    - Centered modern Docs images strictly inside `effectiveColumnWidth` (`cx = classicToolbars ? (CGFloat(rect.x) + w * 0.5) : (effectiveColumnWidth * 0.5)`).
    - Passed `marginBound: !classicToolbars` into `DocsImageDraft` in `imageGesture`.
    - Locked `tableGesture` horizontal drag (`draft.rect.x = 0`) and full-column resize width (`effectiveColumnWidth`) in modern Docs while preserving Classic behavior.
    - Updated `gridLayout` to use `effectiveColumnWidth` (ignoring legacy `rect.x`) and left-aligned `modernTableObjectView` at `x: grid.totalWidth / 2` so legacy floating tables preview cleanly inside the writing margins while keeping horizontal grid scrolling for wide tables.
  - `App/Sources/Editor/DocsTextBoundaries.swift`: added `marginBound: Bool = false` to `DocsImageDraft` so modern Docs drags only adjust vertical block position (`rect.x = 0`) and resizes preserve aspect ratio clamped to the writing column width.
- **Data compatibility:** Zero schema changes. Legacy documents keep their stored `rect.x`, `placement`, and `textWrapMode` untouched on open (no destructive auto-migration).

### G6 — Unified block ownership & ordering for files, link cards and sketches

- **Root cause:** `docsMediaSection` looped over `sketches`, `files`, and `links` in three separate category groups; creation sites left `blockID` unset (`nil`); and `DocsBlockSession` did not index block-owned files, link cards, or sketches.
- **Fix:**
  - `App/Sources/Editor/DocsBlockOrganizer.swift`:
    - Updated `DocsBlockSession.anchors(_:index:)` to index `docsFiles`, `docsLinkCards`, and `docsSketches` via `blockID` using public `TextBlockIndex.location(of:)`.
    - Added `DocsMediaFlowItem` and `DocsMediaFlowOrder.sorted(files:links:sketches:blockOrder:)` to interleave sketches, files, and link cards by owning block order, then timestamp ascending, then stable ID (unanchored items last).
  - `App/Sources/Editor/TextDocumentEditorView.swift`:
    - Added `capturedActiveBlockID()` and passed `blockID: capturedActiveBlockID()` when creating new `DocsFileAttachment` (`handleAttachFileResult`), `DocsRichLinkCard` (`addRichLinkCard`), and `DocsSketchObject` (`saveSketch`, preserving existing `blockID` on edits).
    - Replaced the three category-grouped loops in `docsMediaSection` with a single interleaved `ForEach` over `orderedDocsMediaFlow`.
    - Added accessible per-item `Reveal Block`, `Move Up`, and `Move Down` controls in non-read-only mode; reordering swaps `(blockID, timestamp)` anchors atomically inside a single `pushDocUndo()` step (with a `1 ms` bump if timestamps match).
- **Known limitation (honest boundary):** `docsMediaSection` renders the unified interleaved flow immediately beneath the live body `UITextView` rather than hosting sketches/files/links inline between live `UITextView` paragraphs. Keeping the body as one `UITextView` preserves native cross-paragraph text selection and undo stability; per-block inline TextKit hosting remains a future architectural step if ever requested.

## Tests & verification

- Added unit coverage in `Regression/iOS/DocsParityTests.swift`:
  - `testMarginBoundImageDraftLocksHorizontalOffsetAndPreservesClassic`
  - `testDocsMediaFlowOrderInterleavesByBlockAndTimestamp`
- Portable check (`python3 Regression/check.py`) and static audit run on Windows; Apple `swift test`, Xcode simulator, and physical iPad checks remain pending CircleCI / device verification.

## Regression IDs

`BM-03`, `BM-04`, `BM-10`, `DT-01`, `DT-07`, `DI-04`, `CL-63`, `DS-15`, `AC-13`

## Rollback

Revert only this commit. Zero schema changes and no automatic data migration.
