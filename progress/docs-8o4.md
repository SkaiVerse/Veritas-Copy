# Phase 8O.4 — Attachments, Links, Sketches & Markup (`G7`, `G11`, `G18`)

**Branch:** `codex/craft-tables`  
**Base:** `b50260a87f2588cd45084944fcc2a75fe62d935a`  
**Scope:** Modern Docs (`!classicToolbars`) only (plus two optional backwards-compatible `Double?` fields on `VeritasImageObject`). Classic toolbars, Whiteboard, Infinite Canvas, Pages Notes, Single Page Notes, PDF reader, global PencilKit/Metal ink, Library, and standalone Collections are untouched.

## Findings addressed

### G7 — `Turn into Text Link` replaces the card without overwriting the clipboard

- **Root cause:** `turnLinkCardIntoText(id:)` wrote the URL to `UIPasteboard.general.string` and deleted the card without inserting an attributed link into the document.
- **Fix:** `App/Sources/Editor/TextDocumentEditorView.swift` now builds an attributed link (`[.link, .foregroundColor, .underlineStyle, .font]`) using the card's display title (or URL), inserts it at the end of the owning `blockID` (or end of body if unanchored), removes the card, saves via `TextBlockRTF.saving(...)` inside **one** `pushDocUndo()` step, and calls `reloadStructuredText()` so the live `UITextView` updates immediately. `UIPasteboard.general` is never touched.

### G11 — Persist canonical authored image markup canvas dimensions

- **Root cause:** `DocsImageMarkupOverlay` and `DocsExportSheet` rasterized `PKDrawing` against `drawing.bounds.union(1000×1000)` instead of the fitted canvas rect where the user drew, causing drift on portrait/panorama images and `Fit`/`Fill` crops.
- **Fix:**
  - `Packages/VeritasKit/Sources/DocumentModel/VeritasDocument.swift`: added optional `markupCanvasWidth: Double?` and `markupCanvasHeight: Double?` to `VeritasImageObject` (`decodeIfPresent`).
  - `App/Sources/Editor/DocsMediaAndLinks.swift`: updated `DocsImageMarkupSheet` to track the fitted canvas size via `.onAppear`/`.onChange` and pass it to `onSave`; updated `DocsImageMarkupOverlay` to use the canonical rect when present (keeping the legacy fallback untouched for older drawings) and match `.scaledToFill()` vs `.scaledToFit()`.
  - `App/Sources/Editor/DocsExportSheet.swift`: PDF export now rasterizes markup using the same canonical rect when stored (legacy fallback preserved).
  - `App/Sources/Editor/TextDocumentEditorView.swift`: wired `canvasSize` and `isFill` into `DocsImageMarkupOverlay` and persisted `markupCanvasWidth`/`markupCanvasHeight` in `saveImageMarkup`.

### G18 — Inspector indexes sketches and discloses truncated body `Find` matches

- **Root cause:** `DocsInspectorAttachmentItem.Kind` had no `.sketch` case, and `find(...)` silently capped body matches at 250.
- **Fix:**
  - `App/Sources/Editor/DocsInspectorModel.swift`: added `case sketch = "Sketches"` (`scribble`), emitted items for `document.docsSketches`, and added `FindResult` + `findWithLimit(...)` reporting `isTruncated` (keeping existing `find(...)` signature intact).
  - `App/Sources/Editor/DocsInspectorSidebar.swift`: switched to `findWithLimit(...)` and added a `"Showing first N body matches."` banner with a `"Show more"` button stepping the limit by `+250`.

## Tests & verification

- Added unit tests in `Regression/iOS/DocsParityTests.swift`:
  - `testInspectorIndexesSketchesAndReportsFindTruncation`
  - `testImageMarkupCanonicalCanvasDimensionsRoundTrip`
- Portable check (`python3 Regression/check.py`) and static audit passed on Windows; Apple `swift test`, simulator, and physical iPad corner-mark verification remain pending CircleCI / device testing.

## Regression IDs

`DS-15`, `DI-12`, `IX-08`, `AC-13`, `BK-01`

## Rollback

Revert only this commit. Optional `decodeIfPresent` fields keep older `.veritas.json` notes and legacy drawings compatible.
