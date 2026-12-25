# Docs 8O.1 · Backup integrity and export correctness

Base `ccf13e859e92aa67c1fe429b7c6ee6b00650d848` on `codex/craft-tables`. Addresses audit items `G1`, `G2`, `G26`, `G3`, `G4`, and `G25` under permanent cases `BK-01`–`12`, `IT-07`, `CL-82`–`86`, `DS-15`, and `AC-13`.

## Root causes verified & fixes applied

- **G1 (P0) — Portable `.veritas` archive asset omission:** `PDFAndExportManager.referencedAssetNames(in:)` and `installRestoredAssets(_:into:assetDirectory:store:)` now pack and remap `images[].markupFilename`, `docsFiles[].assetFilename`, `docsSketches[].drawingFilename`, and `docsLinkCards[].thumbnailFilename` alongside existing media, covers, and audio.
- **G2 (P0) — Fail-closed scoped export:** Added `DocsExportScopedContent.resolve(...)` in `DocsExport.swift`. `.selection` and `.activePage` never fall back to `wholeBody`; when invalid/empty, Export, Copy, and Print stay disabled with an explicit explanation. Relabeled `.veritas` export to **`Export Full Note Backup (.veritas)`** with a confirmation dialog when previewing a partial scope.
- **G26 (P1) — Duplicated / leaked page title:** `TextDocumentEditorView` now builds `activePageBody` from `(row + 1)..<end` (children only), keeping `activePageTitle` strictly separate so `Show Title` emits it once and hiding removes it completely.
- **G3 (P0) — Structured pagination & untruncated PNG:** `DocsExportRenderer.renderPDF` now splits paragraphs taller than one page cleanly line-by-line via `NSTextStorage`/`NSLayoutManager`, draws actual table grids with header shading, and composites covers + photo markup. `renderImage` removes the silent `2200 pt` clamp (uses `maxSafeImageHeightPoints = 10_000` with explicit `wasTruncated` warning). `DocsExportBuilder` emits Markdown/HTML tables.
- **G4 (P1) — Honest Collection Previews toggle:** `includeCollectionPreviews` stays off by default (`false`). Enabling it emits a truthful `Collections` section instead of silently suppressing the warning with zero output. Full bounded table-row previews remain routed through `Manage Collections → Export Note with Previews`.
- **G25 (P2) — Craft V29 (`0:24`) Image Export layout controls:** Added `DocsExportImageAspect` (`Fit Document`, `Portrait`, `Landscape`, `Square`), `DocsExportFontSize` (`Small`, `Regular`, `Large`), and `Show Cover` toggle driving the real PNG preview.

## Files modified

- [PDFAndExportManager.swift](../App/Sources/DocumentIO/PDFAndExportManager.swift)
- [DocsExport.swift](../Packages/VeritasKit/Sources/DocumentModel/DocsExport.swift)
- [DocsExportSheet.swift](../App/Sources/Editor/DocsExportSheet.swift)
- [TextDocumentEditorView.swift](../App/Sources/Editor/TextDocumentEditorView.swift)
- [DocsExportTests.swift](../Packages/VeritasKit/Tests/VeritasKitTests/DocsExportTests.swift) (`8` package tests)
- [DocsExportTests.swift](../Regression/iOS/DocsExportTests.swift) (`4` hosted tests)

## Verification

- **Windows Python 3.15:** `python3 Regression/check.py` (portable suite, `487` catalogue entries, `git diff --check`), static Swift audit (delimiters, mixed `.frame()`, `VeritasTableObject.cell(row:col:)` non-optional fix caught pre-commit).
- **Unverified (Apple/device):** Swift compilation, `swift test --package-path Packages/VeritasKit` (Debug/Release), `Regression/table_tests.py` (Debug/Release), hosted iPad simulator tests, and clean-library offline `.veritas` restore with PDF attachment + marked photo + sketch.

## Rollback

Revert only the `8O.1` commit. Existing `.veritas` archives and optional `Codable` fields remain compatible.
