# Docs 8M.5 · Selection and page export

Base `d5df38215729eda78072c9638506a2d74d186205` on `codex/craft-tables`. Permanent case: `IT-07` (alongside `IT-03` through `IT-06`, `CL-82` through `CL-90`, `AC-05`, `AC-11`, `DS-07`, `TB-12`, `TB-13`, `ST-05`).

All new UI is strictly scoped to **modern Docs (`!classicToolbars`)**. Existing `exportDocumentRTF()`, `exportDocumentMarkdown()`, `onExportPDF()`, `onExportVeritas()`, Classic toolbars, Canvas, Whiteboard, Pages Notes, Library, and standalone Collections remain completely unchanged. Zero `Codable` schema changes. Zero paywalls.

## Craft reference video evidence

Keyframes were extracted locally outside Git and inspected directly:

| Clip | Inspected times | Observed Craft behavior | Veritas 8M.5 implementation |
|---|---|---|---|
| **V28** (76772) | 0:45, 1:03 | Selected block actions expose export entry; Craft shows a print upgrade prompt only as entry evidence. | Exposed `Export & Preview…` at the top of modern Docs `exportItems`; system `Print` is unlocked locally with zero paywall. |
| **V29** (76866) | 0:10, 0:22, 0:30, 0:45, 1:00, 1:14, 1:24 | Two-pane export preview for Image (`Share Images`) and Markdown (monospace output preview, heading options, frontmatter toggle, `Copy` / `Export`). Subpage sharing warning discloses missing targets without secret links. | Added `DocsExportSheet` (2-pane on wide widths `>= 680 pt`, stacked on compact panes) with live output preview for PDF, PNG, Markdown (frontmatter toggle + `Copy`), HTML, RTF, and Plain Text, plus truthful `omissionWarnings` disclosures. |
| **V43** (78483) | 0:08, 0:16, 0:26, 0:40, 0:48 | Export list covers PDF (live preview, paper size, show title, page numbers), Image, Print, Markdown, and Word share (paywalled). | Added local unlocked `US Letter` / `A4`, `Portrait` / `Landscape`, `Show Title`, `Show Page Numbers`, `Dark Appearance`, and explicit `Print`. Honestly discloses that `.docx` **writing** is not yet supported offline (reading `.docx` does not imply writing `.docx`). |

## Files created and modified

- **New model:** [DocsExport.swift](../Packages/VeritasKit/Sources/DocumentModel/DocsExport.swift) — pure Foundation `DocsExportScope`, `DocsExportFormat`, `DocsExportPaperSize`, `DocsExportOrientation`, `DocsExportOptions` (`includeCollectionPreviews` defaults to `false`), and `DocsExportBuilder` (sanitized filenames, scoped Markdown/HTML/plain text with HTML escaping, and truthful `omissionWarnings`).
- **New UI & renderer:** [DocsExportSheet.swift](../App/Sources/Editor/DocsExportSheet.swift) — `DocsExportRenderer` (real `UIGraphicsPDFRenderer` with image + `markupFilename` compositing, `UIGraphicsImageRenderer` PNG, RTF `NSAttributedString` encoder, atomic temp file writer called **only** on Export/Share) and two-pane `DocsExportSheet` (scope-first picker, format picker, live preview, disclosures, `Copy`, `Print`, `.veritas` backup shortcut).
- **Modified:** [TextDocumentEditorView.swift](../App/Sources/Editor/TextDocumentEditorView.swift) — added `@State private var showDocsExportSheet = false`, `Export & Preview…` at top of modern Docs `exportItems`, and `.sheet(isPresented: $showDocsExportSheet)` computing live scoped body/page/selection.
- **Modified:** [table_tests.py](../Regression/table_tests.py) — included `DocsExport.swift` and `DocsExportTests.swift` in the focused symlink list.
- **New package tests:** [DocsExportTests.swift](../Packages/VeritasKit/Tests/VeritasKitTests/DocsExportTests.swift) — 5 tests covering filename sanitization, scoped Markdown privacy & task conversion, HTML escaping & dark styling, omission disclosures & default-private Collections, and paper size/orientation math.
- **New hosted tests:** [DocsExportTests.swift](../Regression/iOS/DocsExportTests.swift) — 3 tests covering landscape A4 PDF generation (`PDFDocument` validation), dark-mode PNG rendering, and RTF round-trip decoding.
- **Updated catalogue:** [regression-tests.md](regression-tests.md) and [check.py](../Regression/check.py) — registered `IT-07` (total catalogue: `484`).

## Verification

- **Windows Python 3.15:** `python3 Regression/check.py` (portable tests, `484` catalogue entries, diff whitespace, handover gate) and `verify_8m5.py` (delimiters, zero mixed `.frame()`, zero `.obsidian`/`async inout`/`debugDescription`, pure Foundation imports in `DocsExport.swift`, `table_tests.py` completeness, `onExportVeritas` signature, `public TextBlockIndex.end(of:)`). Hosted inventory: `220` test methods across `37` files.
- **Unverified (Apple/device):** Swift compilation, `swift test --package-path Packages/VeritasKit` (Debug/Release), `Regression/table_tests.py` (Debug/Release), XcodeGen, hosted iPad simulator Debug/Release (`DocsExportHostedTests`), and physical iPad verification against V28, V29, V43 (PDF/PNG visual inspection in an independent reader, `UIPrintInteractionController` sheet, wide table clipping, dark appearance, and verifying Cancel writes zero temp files).

## Known limitations & follow-up

- Explicit Collection preview embedding inside `DocsExportSheet` is gated behind the off-by-default toggle and currently relies on the existing `Manage Collections → Export Note with Previews` pipeline for full table rendering.
- Word (`.docx`) writer, public web links, collaboration, and cloud publishing remain intentionally outside scope.

## Rollback

Revert only the Phase 8M.5 commit on `codex/craft-tables`. Zero schema or storage format changes; all existing export routes remain untouched.
