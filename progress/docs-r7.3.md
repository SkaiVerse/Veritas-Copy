# Phase R7.3 · Pages, cards, groups and toggles

Baseline: `codex/craft-tables` at [R7.2](docs-r7.2.md) `22a54469d0168d68327117310344ecab5320d5ef` (local only, **10 ahead** of origin before commit). Local commit only (do not push). Covers **R7.3-A through R7.3-D** (`F10–12`, `F14–15`, `BL-01..15`, `BM-01`, `BM-02`, `BM-05..08`, `BM-13`, `BM-14`, `DS-14`, `AC-10`, `IX-16`, `DA-01`, `PF-30`).

## Evidence inspected

- Handoff files `35 R7 feature plan.md`, `36 R7 work items.csv` (exact `R7.3` rows `A`–`D`), `37 R7 coverage.csv` (62 R7.3-routed rows).
- History: [Docs 8J.2](docs-8j2.md).
- Source files read: `DocsPageFlow.swift`, `DocsPageCard.swift`, `TextBlockPlan.swift`, and `DocsDirectBlocks.swift` drop logic, plus `DocsPageTests` / `TextBlockMoveTests` / `DocsBlockOrganizerTests` drop assertions.

## Work-item disposition

| Row | Status | Confirmed findings and action |
|---|---|---|
| R7.3-A | No change needed | Audited `DocsPageRoute` (`reveal`, `reconcile`, `ancestors`), `DocsPageFlow`, and `DocsPagePosition.restore`. Stable UUID routing, moved-parent reconciliation (no false lost toast when current page moves under a new ancestor), folded-branch unfolding, and endpoint restoration are sound in source. Added duplicate-title 3-level moved-parent test. |
| R7.3-B | No change needed | Audited `DocsPageTile`, `DocsCardEditor`, and `TextBlockPlan` (`.presentation`, `.duplicate`, internal link remapping, external URL retention, card reset/cancel). Added duplicate-subtree link-remapping test. |
| R7.3-C | Implemented | Fixed missing `rect.height > 0`, `rect.width > 0`, and `zoom.isFinite && zoom > 0` guards in `DocsDirectLayout.drop` (`DocsDirectBlocks.swift`) so degenerate zero-height frames cannot divide by zero and produce `NaN` drop fractions/destinations. Preserved existing folded `.inside` drop contract verified in `DocsBlockOrganizerTests.swift:85`. |
| R7.3-D | No change needed | Audited `DocsPageFlow` hidden/suppressed glyph ranges, `DocsFlowManager`, and `TextBlockPlan` (`.ungroup` / `.lift`). Hidden descendants preserve order, anchors, and ownership. Apple & device checks remain open. |

## Files changed

- `App/Sources/Editor/DocsDirectBlocks.swift`: guard `zoom.isFinite`, `zoom > 0`, `rect.height > 0`, and `rect.width > 0` inside `DocsDirectLayout.drop`.
- `Regression/iOS/DocsStructureR73Tests.swift` (new, 3 methods using real `DocsBlockSession` and `DocsDirectLayout` initializers).
- `Regression/test_portable.py`: added `test_r73_pages_cards_and_structure_require_individual_results`.

## Protected areas untouched

Handwritten Notes, Handwritten Pages, Standalone Whiteboards, Library, Subjects, Dividers, Home, shared tags, FTS5 indexing, `FilesFolderBackupManager`, Classic toolbars, original Split, CI workflows, and R0–R7.2 repairs. All four owner holds stay in effect.

## Verification & limitations

- **Windows portable checks (`Python 3.11.9`):** `Regression/check.py` passed (`523` catalogue entries, **27/27** portable tests OK).
- **AST syntax parse (`@ast-grep/lang-swift`):** **0 syntax errors** across `DocsDirectBlocks.swift` and `DocsStructureR73Tests.swift`.
- **Inventories:** **374** hosted XCTest methods (`+3` in `DocsStructureR73Tests`), **285** package methods, **27** portable tests (`+1`).
- **Unverified on Windows:** `Regression/check.py --full` stops at `swift missing. Apple tests unverified.` Apple compilation, type checking, `swift test`, `table_tests.py` (Debug + Release), simulator execution, physical drag/lift/cancel/card-carousel animations, and VoiceOver remain **Unverified**.

## Rollback & next step

Revert only this local `[Phase: R7.3]` commit to restore R7.2 (`22a5446`). No schema, asset, or migration changes. **Stop after R7.3** — next sub-phase when authorized is **R7.4** (page styles, templates and viewing modes).
