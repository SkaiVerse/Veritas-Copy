# Phase R6 · Meaningful page breaks, writing continuation, print and export

Baseline [R5](docs-r5.md) at `e791e2f516a9f455ccf37e8116a55cc06132ddfa` on `codex/craft-tables`. Local commit only (do not push). Covers **DS-12, DI-06, BM-02, BM-06, BM-13, IT-08, IT-09, IT-10, DA-01, PF-30**.

## Evidence and source findings

- **`App/Sources/Editor/TextDocumentEditorView.swift` (`printLayoutBackdrop`, `TextDocAnchoredObject.resolve`, `anchoredObjectSpecs`):**
  - Pages (print layout) uses US-Letter scaled sheets (`pageHeight / textWidth = 792 / 504`) separated by `VStack(spacing: 18)`.
  - Previously, `TextDocAnchoredObject.resolve` computed `nextTop = ceil((top + height) / object.sheetStride) * object.sheetStride`. When a `.pageBreak` sat near the bottom of a sheet (so `top + height` crossed the sheet boundary) or already sat at a fresh sheet origin (`y ≈ k * sheetStride`), `ceil` jumped forward an extra full sheet and created a phantom blank page.
  - Inline stride calculation was duplicated inside `anchoredObjectSpecs` rather than shared as a testable pure layout helper.
- **`App/Sources/Editor/TextContentRenderer.swift` (`pdfSections`):**
  - Unlike `DocsExportSheet.swift:345` (which already guarded `.pageBreak` with `if !atFreshPage`), `TextContentRenderer.pdfSections` unconditionally appended `Section(body: part, start: start)` on every `.pageBreak` and unconditionally appended the trailing `part` after the loop, allowing leading, consecutive, or trailing empty breaks to emit phantom blank PDF sections.
- **`App/Sources/Editor/DocsExportPayload.swift` (`text(_:assets:)`):**
  - HTML export styled `.break { break-after: page }` without `border:0;height:0;margin:0;page-break-after:always` (missing legacy WebKit/print rule reset and fallback).
  - Markdown export emitted ambiguous `"---"` for `.pageBreak`, colliding with horizontal rules and YAML frontmatter separators, whereas `TextBlockContent.pageBreak.markdown` already defines `"<!-- pagebreak -->"`.
- **`App/Sources/Editor/TextBoardViews.swift` (`TextBreakCard`):**
  - Added descriptive accessibility labels for the page-break indicator and its `Remove` action and enlarged the `Remove` button minimum touch height to `32 pt`.

## Changes implemented

### `App/Sources/Editor/TextDocumentEditorView.swift`
- Added pure `DocsPageBreakLayout` (`sheetGap = 18`, `sheetStride(columnWidth:)`, `resolvedHeight(top:baseHeight:sheetStride:)`).
  - Guards non-finite/non-positive inputs.
  - Coalesces breaks already sitting within `1.0 pt` of a fresh sheet origin (`currentSheet >= 1`) so no phantom blank sheet is produced.
  - Advances breaks mid-sheet or near the bottom of sheet `k` cleanly to sheet `k + 1` without skipping an extra sheet.
- Updated `TextDocAnchoredObject.resolve` and `anchoredObjectSpecs` to delegate to `DocsPageBreakLayout`.

### `App/Sources/Editor/TextContentRenderer.swift`
- In `pdfSections`, guard `parts.append(Section(body: part, start: start))` with `if part.length > 0` on empty `.pageBreak` blocks, and guard the post-loop append with `if part.length > 0 || parts.isEmpty`. Leading, consecutive, and trailing empty breaks no longer emit phantom blank PDF sections while intentional non-empty sections are preserved.

### `App/Sources/Editor/DocsExportPayload.swift`
- Updated HTML `.break` CSS to `{border:0;height:0;margin:0;break-after:page;page-break-after:always}`.
- Updated Markdown `.pageBreak` output from `"---"` to `"<!-- pagebreak -->"` (matching `TextBlockContent.pageBreak.markdown`), keeping Plain Text as `"\u{000C}"` and HTML as `"<hr class=\"break\">"`.

### `App/Sources/Editor/TextBoardViews.swift`
- Added `"Page break. Starts a new printed page."` and `"Remove page break"` accessibility labels and `minHeight: 32` on the `Remove` button in `TextBreakCard`.

## Protected features unchanged

- Handwritten Notes, Handwritten Pages Notes, Standalone Whiteboards, Infinite Canvas, PencilKit, `InkEngine/*`, Library, Subjects/Dividers/Tags, Home, `FilesFolderBackupManager`, CI workflows, `DocsExportSheet.swift` existing `!atFreshPage` guard, and R0–R5 repairs.

## Regression coverage added

- `Regression/iOS/DocsBreakR6Tests.swift` (**4** methods):
  1. `testR6SheetStrideMatchesUSLetterAndGap`
  2. `testR6ResolvedHeightSnapsWithoutPhantomBlankSheets`
  3. `testR6PDFSectionsCoalesceLeadingAndConsecutiveBreaks`
  4. `testR6MarkdownAndHTMLUseUnambiguousPageBreakMarkers` (using real `TextBlockSnapshot`, `DocsExportSource`, `DocsExportOptions`, and `DocsExportPayload.text(...)`)
- `Regression/test_portable.py`: added `test_r6_page_breaks_require_individual_results` (**24** portable tests total; **362** hosted XCTest methods total; **285** package methods unchanged).

## Unverified on this host

- Windows lacks `swift`, XcodeGen, `xcrun`, and Xcode. Apple compilation, `swift test`, `table_tests.py` (Debug + Release), simulator execution, and physical iPad verification remain open.
- On Mac run:
  - `python3 Regression/check.py --full`
  - `python3 Regression/table_tests.py -c debug`
  - `python3 Regression/table_tests.py -c release -Xswiftc -enable-testing`

## Minimal consolidated iPad smoke test (R6)

1. Open a synthetic Doc in **Pages (print layout)** mode; insert a Page Break mid-sheet, near a sheet bottom, and two consecutive breaks. Confirm writing continues at the top of the next sheet with zero phantom blank sheets.
2. Tap **Remove** on the page-break card with VoiceOver on; confirm both labels read clearly and the target is easy to hit.
3. Open **Export & Preview…** and export **PDF**, **Markdown**, and **HTML**; verify PDF has no extra blank pages from leading/consecutive/trailing breaks, Markdown contains `<!-- pagebreak -->` (not bare `---`), and HTML prints cleanly across pages.
4. Confirm a peer Handwritten Note / Standalone Whiteboard in Split View is completely unaffected.

## Rollback

Revert only this local `[Phase: R6]` commit to restore R5 (`e791e2f516a9f455ccf37e8116a55cc06132ddfa`). No schema migration, asset change, or push.
