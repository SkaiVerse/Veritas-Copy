# Phase R7.10 · Existing import and export workflows

Baseline: `codex/craft-tables` at [R7.9](docs-r7.9.md) `8ceff97e652d3bffabc82dcf46bc0685316fe28d` (local only, **17 ahead** of origin before commit). Local commit only (do not push). Covers **R7.10-A through R7.10-D** (`F12`, `F39`, `F40`, `IT-04..10`, `DS-07`, `DS-12`, `AC-10`, `AC-11`, `CL-82..86`, `BK-13`, `GAP-30..33`, `DA-01`, `PF-30`). Owner hold #1 strictly preserved: **no new export-integrity release requirements, recovery pipeline, archive redesign, or shared backup changes.**

## Evidence inspected

- Handoff files `35 R7 feature plan.md`, `36 R7 work items.csv` (exact `R7.10` rows `A`–`D`), `37 R7 coverage.csv` (34 R7.10-routed rows).
- Source files read: `DocsExportSource.swift`, `DocsExportAssets.swift`, `DocsExportPayload.swift`, `DocsExportSheet.swift`, `Packages/VeritasKit/Sources/DocumentModel/DocsExport.swift` (paper size/orientation/canvas specs), and `Regression/iOS/DocsScopedExportTests.swift`.

## Work-item disposition

| Row | Status | Confirmed findings and action |
|---|---|---|
| R7.10-A | No change needed | Verified `DocsExportSource` freezes document/snapshot/selection/route before opening `DocsExportSheet`, returns `nil` for missing page UUIDs (never broadening scope), isolates duplicate-titled pages and `FORBIDDEN-B` sentinels, and cancels stale preview loads via `requestID` on scope/subpage changes. Added duplicate-title + missing-owner test. |
| R7.10-B | No change needed | Verified `DocsExportRenderer.renderPDF` supports US Letter/A4, portrait/landscape, R6 coalescing (`!atFreshPage`), opt-in `newPagePerSubpage`, image pairs (`Left:`/`Right:` captions), repeating table headers across page splits, internal/external PDFKit link annotations, and private whiteboard label-only export. Added private board label + Letter/A4 dimension test. |
| R7.10-C | Implemented | Verified `DocsExportRows` enforces **20 records**, **8 visible fields**, and **160 characters** per value, saved filters only, and `CollectionStore.didChange` invalidation. Fixed `DocsExportSheet.swift` inline consent disclosure omitting the `160 characters` truncation limit. Shared Complete Collection JSON/CSV export route remains untouched. Added exact `21/9/161` boundary test. |
| R7.10-D | No change needed | Verified Markdown, HTML, RTF, plain text, PNG, PDF, and TextBundle export routes, explicit `.docx` write-unsupported disclosure, and atomic fail-closed `writeBundle` asset staging. F40 history, `BK-13` recovery proposals, and any new backup/integrity work remain strictly held per owner hold #1. |

## Files changed

- `App/Sources/Editor/DocsExportSheet.swift`: disclose `160 characters per value` in the inline Collection preview consent note.
- `Regression/iOS/DocsExportR710Tests.swift` (new, 3 methods).
- `Regression/test_portable.py`: added `test_r710_import_export_require_individual_results`.

## Protected areas untouched

Handwritten Notes, Handwritten Pages, Standalone Whiteboards, PencilKit/canvas tools, Library, Subjects, Dividers, Home Quick Actions (`GAP-10`), shared tags, FTS5 indexing, `FilesFolderBackupManager`, shared `CollectionExportSheet` / `CollectionExport`, Classic toolbars, original Split, CI workflows, and R0–R7.9 repairs. All four owner holds stay in effect.

## Verification & limitations

- **Windows portable checks (`Python 3.11.9`):** `Regression/check.py` passed (`523` catalogue entries, **34/34** portable tests OK).
- **AST syntax parse (`@ast-grep/lang-swift`):** **0 syntax errors** across `DocsExportSheet.swift` and `DocsExportR710Tests.swift`.
- **Inventories:** **396** hosted XCTest methods (`+3` in `DocsExportR710Tests`), **285** package methods, **34** portable tests (`+1`).
- **Unverified on Windows:** `Regression/check.py --full` stops at `swift missing. Apple tests unverified.` Apple compilation, type checking, `swift test`, `table_tests.py` (Debug + Release), PDF reader/print preview checks, TextBundle sharing, and physical iPad export/import workflows remain **Unverified**.

## Rollback & next step

Revert only this local `[Phase: R7.10]` commit to restore R7.9 (`8ceff97`). No schema, asset, archive, or migration changes. **Stop after R7.10** — next (final R7) sub-phase when authorized is **R7.11** (Input, accessibility, Split isolation and performance).
