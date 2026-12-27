# Phase R7.2 · Writing, selection, formatting and contextual commands

Baseline: `codex/craft-tables` at [R7.1](docs-r7.1.md) `18e237f0326ffe6d732cd9d440be84ff0ffd4885` (local only, **9 ahead** of origin before commit). Local commit only (do not push). Covers **R7.2-A through R7.2-E** (`F04–10`, `F13`, `F15–16`, `A01–05`, `DI-01..11`, `DI-13`, `DT-11`, `BM-03`, `BM-04`, `BM-07`, `BM-09`, `BM-10`, `BM-12`, `BM-13`, `BM-15`, `DS-02`, `DS-05`, `DS-09..12`, `DA-01`, `PF-30`).

## Evidence inspected

- Handoff files `35 R7 feature plan.md`, `36 R7 work items.csv` (exact `R7.2` rows `A`–`E`), `37 R7 coverage.csv` (202 R7.2-routed rows across `F04–10`, `F13`, `F15–16`, `31 Command comparisons.csv`, `19 Veritas command checks.csv`, `32 Prior workflows.csv`, `11 Case register.csv`).
- Repair notes: [R1](docs-r1.md), [R2](docs-r2.md), [R3](docs-r3.md).
- Source files read in full: `DocsWritingBoundary.swift`, `DocsWriting.swift`, `DocsTextBoundaries.swift`, `DocsDraftDismissal.swift`, `DocsInsert.swift`, `DocsInsertPicker.swift`, `DocsStylePanel.swift`, plus existing tests `DocsInsertTests.swift` / `DocsWritingTests.swift` inventories.

## Work-item disposition

| Row | Status | Confirmed findings and action |
|---|---|---|
| R7.2-A | No change needed | Audited `DocsWritingBoundary`, `DocsInsert`, `TextDocSlashState.detect`, and `DocsInsertNavigation`: `/co`, `/coll`, `/code`, `/collapse`, `/ga`, `/kan`, `/tab`, `/3x4`, `/page`, `/page c`, `/brea`, submenu Back, and equal-offset stack splits are sound in source. Apple & device replay remain open. |
| R7.2-B | No change needed | Audited `DocsInsertion.check/prepared`, `DocsInsertPicker`, `DocsMediaTicket`, and `DocsInsertionReveal`: untouched `/calc` cancellation, exact slash validation, suffix preservation, delayed media rejection, and grouped history are sound in source. Added extra suffix/stale-edit test. Apple & device checks remain open. |
| R7.2-C | No change needed | R3 (`DocsActiveRowGeometry`, trailing in-row grip, `blockSwipe`, hold-before-move) and Q6 (`BM-15` bracket wrap) remain intact with zero source regressions found. Apple & hardware touch/IME checks remain open. |
| R7.2-D | Implemented | Fixed 3 concrete defects: (1) `DocsStylePanel.swift` disabled **Outdent / Indent** during `state.mixed == true` when the sampled paragraph sat at depth `0` or `8`; (2) `DocsStylePanel.swift` retained a stale contrast `warning` when toggling the `Color` picker between `Text` and `Background`; (3) `DocsWriting.swift` `DocsFormat.contrast` passed unclamped extended-sRGB values to `pow(value, 2.4)` (risking `NaN` on Display P3 colours). |
| R7.2-E | No change needed | Verified all 5 `DocsRule` separator weights/patterns (`dotted`, `regular`, `strong`, `dashed`, `pattern`), clipboard conversion (`VeritasDividerAttachment` → `"---"`), token stripping (`DocsRule.plain`), and R6's separate `.pageBreak` semantics. |

## Files changed

- `App/Sources/Editor/DocsStylePanel.swift`: allow Outdent/Indent on mixed selections; clear stale contrast `warning` when toggling Text/Background.
- `App/Sources/Editor/DocsWriting.swift`: clamp extended-sRGB components to `[0, 1]` inside `DocsFormat.contrast` before applying gamma power.
- `Regression/iOS/DocsWritingR72Tests.swift` (new, 4 methods).
- `Regression/test_portable.py`: added `test_r72_writing_and_style_panel_require_individual_results`.

## Protected areas untouched

Handwritten Notes, Handwritten Pages, Standalone Whiteboards, Library, Subjects, Dividers, Home, shared tags, FTS5 indexing, `FilesFolderBackupManager`, Classic toolbars, original Split, CI workflows, and R0–R7.1 repairs. All four owner holds stay in effect.

## Verification & limitations

- **Windows portable checks (`Python 3.11.9`):** `Regression/check.py` passed (`523` catalogue entries, **26/26** portable tests OK).
- **AST syntax parse (`@ast-grep/lang-swift`):** **0 syntax errors** across all 3 R7.2 Swift files.
- **Inventories:** **371** hosted XCTest methods (`+4` in `DocsWritingR72Tests`), **285** package methods, **26** portable tests (`+1`).
- **Unverified on Windows:** `Regression/check.py --full` stops at `swift missing. Apple tests unverified.` Apple compilation, type checking, `swift test`, `table_tests.py` (Debug + Release), simulator execution, physical touch/IME/VoiceOver, and live animation parity remain **Unverified**.

## Rollback & next step

Revert only this local `[Phase: R7.2]` commit to restore R7.1 (`18e237f`). No schema, asset, or migration changes. **Stop after R7.2** — next sub-phase when authorized is **R7.3** (pages, cards, groups and toggles).
