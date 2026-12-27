# Phase R7.5 · Ordinary tables, page cells, formulas and calculations

Baseline: `codex/craft-tables` at [R7.4](docs-r7.4.md) `a28ef5e2f5f6746180286dc6de3f4de815697cbe` (local only, **12 ahead** of origin before commit). Local commit only (do not push). Covers **R7.5-A through R7.5-F** (`F21–27`, `A12`, `DT-01..24`, `DI-04`, `DA-01`, `PF-30`). `F27` spreadsheet extensions remain research-only (charts, merging, conditional formatting, cross-table refs, scientific extensions, and ink cells NOT implemented).

## Evidence inspected

- Handoff files `35 R7 feature plan.md`, `36 R7 work items.csv` (exact `R7.5` rows `A`–`F`), `37 R7 coverage.csv` (124 R7.5-routed rows).
- Source files read: `DocsCellSlash.swift`, `DocsCellPage.swift`, `DocsFormulaBuffer.swift`, `DocsTableTypography.swift`, `DocsCellTraits.swift`, `DocsFormulaBar.swift`, `DocsTableInspector.swift` (first 220 lines), `DocsTableGrid.swift` summary footer/keyboard sections, and `TableOperations.swift` Docs summary APIs.

## Work-item disposition

| Row | Status | Confirmed findings and action |
|---|---|---|
| R7.5-A | No change needed | Audited `DocsTableGrid` layout, keyboard clearing, lock guards, and margin alignment; sound in source. Apple & device replay remain open. |
| R7.5-B | Implemented | Fixed sparse-selection mixed-state bug in `DocsCellTraits.swift`: unwritten blank cells were absent from `table.cells`, so selecting a bold cell + unwritten blank falsely reported Bold: On / non-Mixed alignment. Now includes a default `VeritasTableCell` when `materialized.count < range.resolvedCells.count`. |
| R7.5-C | No change needed | Verified all 13 `DocsCellSlashCommand` codes (`C01–C13`), edge guards, formula/fraction/date rejection, suffix preservation for `C05`, and stale target rejection. Added regression tests. |
| R7.5-D | Implemented | Hardened `DocsFormulaBuffer.insert(_:completing:)` to match `name.uppercased().hasPrefix(word.uppercased())` and guard `range.location >= word.utf16.count`. Verified `SUM(A1:C1)=60` and `SUM(A1,B1,D1)=44` on the R7.5 fixture without altering the original `DT-15` fixture. |
| R7.5-E | No change needed | Audited `DocsCellPage.swift`: page-cell titles remain text, `DocsPageClipboard` strips `docsPageID` from the system clipboard, and `DocsCellPageEdit` works on private copies before saving. |
| R7.5-F | No change needed | Verified `DocsTableGrid.summaryFooter` aligns to `layout.columns.width(c)` and `TableOperations.setDocsColumnSummary` / `docsColumnSummary` never alter `table.rows` or formula references. `F27` extensions remain research-only. |

## Files changed

- `App/Sources/Editor/DocsCellTraits.swift`: include default unwritten cell when sparse selection contains unmaterialized coordinates.
- `App/Sources/Editor/DocsFormulaBuffer.swift`: case-insensitive completion prefix and underflow guard in `insert(_:completing:)`.
- `Regression/iOS/DocsTablesR75Tests.swift` (new, 4 methods).
- `Regression/test_portable.py`: added `test_r75_tables_formulas_and_cell_slash_require_individual_results`.

## Protected areas untouched

Handwritten Notes, Handwritten Pages, Standalone Whiteboards, Canvas tables, Library, Subjects, Dividers, Home, shared tags, FTS5 indexing, `FilesFolderBackupManager`, Classic toolbars, original Split, CI workflows, and R0–R7.4 repairs. All four owner holds stay in effect.

## Verification & limitations

- **Windows portable checks (`Python 3.11.9`):** `Regression/check.py` passed (`523` catalogue entries, **29/29** portable tests OK).
- **AST syntax parse (`@ast-grep/lang-swift`):** **0 syntax errors** across `DocsCellTraits.swift`, `DocsFormulaBuffer.swift`, and `DocsTablesR75Tests.swift`.
- **Inventories:** **381** hosted XCTest methods (`+4` in `DocsTablesR75Tests`), **285** package methods, **29** portable tests (`+1`).
- **Unverified on Windows:** `Regression/check.py --full` stops at `swift missing. Apple tests unverified.` Apple compilation, type checking, `swift test`, `table_tests.py` (Debug + Release), simulator execution, physical grid pan/keyboard/popover/VoiceOver, and all 27 formula help tokens runtime checks remain **Unverified**.

## Rollback & next step

Revert only this local `[Phase: R7.5]` commit to restore R7.4 (`a28ef5e`). No schema, asset, or migration changes. **Stop after R7.5** — next sub-phase when authorized is **R7.6** (Collections, records, views and summaries).
