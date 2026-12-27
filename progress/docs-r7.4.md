# Phase R7.4 · Page styles, templates and viewing modes

Baseline: `codex/craft-tables` at [R7.3](docs-r7.3.md) `e7dd54625ee64a4981dead847cae1ac21c26395a` (local only, **11 ahead** of origin before commit). Local commit only (do not push). Covers **R7.4-A through R7.4-D** (`F16–18`, `F35` template handoff, `DS-01`, `DS-03..06`, `DS-08`, `DS-13`, `DS-14`, `DS-16`, `DS-17`, `TK-01..06`, `TK-20`, `WD-01..03`, `WD-07`, `WD-08`, `DA-01`, `PF-30`).

## Evidence inspected

- Handoff files `35 R7 feature plan.md`, `36 R7 work items.csv` (exact `R7.4` rows `A`–`D`), `37 R7 coverage.csv` (110 R7.4-routed rows).
- Source files read: `DocsSavedStyles.swift`, `DocsStyleGallery.swift`, `DocsPageStyle.swift`, `TextPageStyle.swift`, `TextBlockTemplate.swift`, and `DocsPageStyleDock.swift` Apply/Reset/Cancel controls.

## Work-item disposition

| Row | Status | Confirmed findings and action |
|---|---|---|
| R7.4-A | Implemented | Audited `DocsPageStyle`, `DocsPageStyleDock`, `DocsStyleGallery`, and `TextPageStyle`. Fixed `DocsCover` `.task(id: style.coverFilename)` so removing a cover immediately releases `loaded` / `loadedName` (matching `DocsBackdropView` instead of holding up to a 2048 px `UIImage` in `@State`). Verified title tiers (`49/50/51/99/100/101`), draft isolation, and Apply error handling. |
| R7.4-B | No change needed | Audited `DocsSavedStyles`: strips photos/crops/presetID/image backdrop on save, rejects duplicate/blank names, preserves target cover photos on apply, restricts `defaultID` to Folders blank Docs, and cleans default/child overrides on delete. Added regression test. |
| R7.4-C | No change needed | Audited `TextBlockTemplate`: fresh block/object IDs, internal link remapping, external URL retention, table cell page ID remapping, neighbor anchor shifting, and stale source/destination guards. Added regression test. |
| R7.4-D | No change needed | Confirmed Focus, Reading, Pages, Pageless, and zoom stay presentation-only (`UserDefaults`, never persisted on `VeritasDocument`) and Reading keeps selection without mutation. Apple & device checks remain open. |

## Files changed

- `App/Sources/Editor/DocsPageStyle.swift`: clear `loaded` and `loadedName` inside `DocsCover` `.task(id: style.coverFilename)` when `coverFilename == nil`.
- `Regression/iOS/DocsStylesR74Tests.swift` (new, 3 methods).
- `Regression/test_portable.py`: added `test_r74_styles_templates_and_modes_require_individual_results`.

## Protected areas untouched

Handwritten Notes, Handwritten Pages, Standalone Whiteboards, Library, Subjects, Dividers, Home, shared tags, FTS5 indexing, `FilesFolderBackupManager`, Classic toolbars, original Split, CI workflows, and R0–R7.3 repairs. All four owner holds stay in effect.

## Verification & limitations

- **Windows portable checks (`Python 3.11.9`):** `Regression/check.py` passed (`523` catalogue entries, **28/28** portable tests OK).
- **AST syntax parse (`@ast-grep/lang-swift`):** **0 syntax errors** across `DocsPageStyle.swift` and `DocsStylesR74Tests.swift`.
- **Inventories:** **377** hosted XCTest methods (`+3` in `DocsStylesR74Tests`), **285** package methods, **28** portable tests (`+1`).
- **Unverified on Windows:** `Regression/check.py --full` stops at `swift missing. Apple tests unverified.` Apple compilation, type checking, `swift test`, `table_tests.py` (Debug + Release), simulator execution, physical rendering/zoom/Focus/Reading transitions, and VoiceOver remain **Unverified**.

## Rollback & next step

Revert only this local `[Phase: R7.4]` commit to restore R7.3 (`e7dd546`). No schema, asset, or migration changes. **Stop after R7.4** — next sub-phase when authorized is **R7.5** (ordinary tables, page cells, formulas and calculations).
