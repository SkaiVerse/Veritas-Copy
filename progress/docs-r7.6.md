# Phase R7.6 · Collections, records, views and summaries

Baseline: `codex/craft-tables` at [R7.5](docs-r7.5.md) `a8b6233666eb9c6f0093e0f3a3a7b14e0ba827e7` (local only, **13 ahead** of origin before commit). Local commit only (do not push). Covers **R7.6-A through R7.6-E** (`F28–29`, `F32–33`, `A08–11`, `DI-05`, `DT-08`, `CL-38`, `CL-40`, `CL-42..47`, `CL-50..53`, `CL-55..61`, `CL-71`, `CL-92`, `CL-96..107`, `DS-16`, `DA-01`, `PF-30`). Rich nested record bodies and shared schema changes remain held under `Q7-01`.

## Evidence inspected

- Handoff files `35 R7 feature plan.md`, `36 R7 work items.csv` (exact `R7.6` rows `A`–`E`), `37 R7 coverage.csv` (120 R7.6-routed rows).
- Source files read: `DocsCollectionPlacement.swift`, `DocsCollectionGallery.swift`, `DocsCollectionBoard.swift`, `DocsRecordDraft.swift`, `DocsRecordCover.swift`, `DocsCollectionInlineStore.swift`, targeted R5/height wiring in `DocsCollectionCard.swift`, and `DocsCollectionInlineProjection.State` in `CollectionTablePresentation.swift`.

## Work-item disposition

| Row | Status | Confirmed findings and action |
|---|---|---|
| R7.6-A | No change needed | Verified R5 compact view setup, placement-local `viewOrder`, `showViewTabs` opt-in, and missing-data recovery (`DocsCollectionCard.swift`, `DocsCollectionViewSetup.swift`, `DocsCollectionInlineStore.swift`). Shared Library view order untouched. |
| R7.6-B | No change needed | Audited `DocsCollectionGallery` and `DocsCollectionBoard`: drag revision/collection/view/column guards, drop-line clearing, multi-choice clear confirmation, and accessible Move menu are sound in source. |
| R7.6-C | No change needed | Audited `DocsRecordDraft` and `DocsRecordCover`: self-relation incoming draft reflection, self-link remapping on duplicate, and deduplicated JPEG cover limits are sound in source. Added duplicate self-link regression test. |
| R7.6-D | No change needed | Verified `showCalculationRow` toggle preserves summary rules and `CollectionViewEvaluator` matches the `12,13,14,15,16,blank` filtered `>= 14` fixture (`45` matching / `70` all numeric). Added regression test. |
| R7.6-E | Implemented | Fixed mismatch between `DocsCollectionGallery` (switches to 1 column at `typeSize.isAccessibilitySize`) and `DocsCollectionSizing.height` (still computed multi-column height from `columnWidth`), which underestimated Gallery height by up to 3× under Dynamic Type accessibility sizes. Added optional `accessibilitySize: Bool = false` parameter and wired `typeSize.isAccessibilitySize` from `DocsCollectionCard`. |

## Files changed

- `App/Sources/Editor/DocsCollectionPlacement.swift`: optional `accessibilitySize: Bool = false` forcing `columns = 1` for Gallery height under accessibility Dynamic Type.
- `App/Sources/Editor/DocsCollectionCard.swift`: pass `accessibilitySize: typeSize.isAccessibilitySize` to `DocsCollectionSizing.height(...)`.
- `Regression/iOS/DocsCollectionsR76Tests.swift` (new, 3 methods).
- `Regression/test_portable.py`: added `test_r76_collections_records_and_sizing_require_individual_results`.

## Protected areas untouched

Shared Library Collection editor, `CollectionViewDraft`, `CollectionViewOptionsSheet`, `CollectionEditing`, `VeritasCollection.views` ordering, Handwritten Notes, Handwritten Pages, Standalone Whiteboards, Home, shared tags, FTS5 indexing, `FilesFolderBackupManager`, Classic toolbars, original Split, CI workflows, and R0–R7.5 repairs. All four owner holds stay in effect.

## Verification & limitations

- **Windows portable checks (`Python 3.11.9`):** `Regression/check.py` passed (`523` catalogue entries, **30/30** portable tests OK).
- **AST syntax parse (`@ast-grep/lang-swift`):** **0 syntax errors** across `DocsCollectionPlacement.swift`, `DocsCollectionCard.swift`, and `DocsCollectionsR76Tests.swift`.
- **Inventories:** **384** hosted XCTest methods (`+3` in `DocsCollectionsR76Tests`), **285** package methods, **30** portable tests (`+1`).
- **Unverified on Windows:** `Regression/check.py --full` stops at `swift missing. Apple tests unverified.` Apple compilation, type checking, `swift test`, `table_tests.py` (Debug + Release), simulator execution, physical drag/drop, Dynamic Type Gallery rendering, and large-scale profiling (reserved for R7.11) remain **Unverified**.

## Rollback & next step

Revert only this local `[Phase: R7.6]` commit to restore R7.5 (`a8b6233`). No schema, asset, or migration changes. **Stop after R7.6** — next sub-phase when authorized is **R7.7** (images, files, sketches and private Whiteboards).
