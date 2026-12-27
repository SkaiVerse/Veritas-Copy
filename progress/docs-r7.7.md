# Phase R7.7 · Images, files, sketches and private Whiteboards

Baseline: `codex/craft-tables` at [R7.6](docs-r7.6.md) `2f9b2bcce5101845048020886e739176682bddb0` (local only, **14 ahead** of origin before commit). Local commit only (do not push). Covers **R7.7-A through R7.7-D** (`F30–31`, `F36–37`, `A07`, `A16`, `BM-11`, `BM-14`, `BM-16`, `BM-17`, `DS-15`, `DI-03`, `DI-07`, `DI-12`, `AC-07..09`, `AC-13`, `BL-05`, `IX-19`, `DA-01`, `PF-30`).

## Evidence inspected

- Handoff files `35 R7 feature plan.md`, `36 R7 work items.csv` (exact `R7.7` rows `A`–`D`), `37 R7 coverage.csv` (59 R7.7-routed rows).
- Source files read: `DocsPhotoRows.swift`, `DocsPrivateBoard.swift`, `DocsPrivateBoardStore.swift`, `DocsMediaAndLinks.swift` (metadata fetch, image style popover, markup, rich link cards), and `DocsSourceAndSketch.swift` (sketch sheet + template gallery scan).

## Work-item disposition

| Row | Status | Confirmed findings and action |
|---|---|---|
| R7.7-A | No change needed | Audited `DocsPhotoRows`: pairs only on explicit multi-photo insert, stacks in narrow `< 300 pt` panes, and protects locked/other-page peers during separate/swap. Audited non-destructive `DocsImageMarkupSheet` / `DocsImageStylePopover`. Added regression test. |
| R7.7-B | No change needed | Audited `DocsMetadataFetcher` (explicit-only HTTP/HTTPS fetch, 256 KB cap, 8 s timeout, zero auto-fetch) and `DocsRichLinkCardView`. Added non-web scheme rejection test. |
| R7.7-C | Implemented | Audited `DocsSketchSheet` (keeps sheet open on save failure) and `DocsTemplateGallerySheet` (in `DocsSourceAndSketch.swift`). Added missing `guard !Task.isCancelled else { return }` after `await TextNoteLibrary.scan(...)` so cancelling/dismissing during scan cannot write stale state. |
| R7.7-D | No change needed | Verified `DocsPrivateBoardRules` and `DocsPrivateBoardStore`: manifest-only ownership, immutable SHA-256 `Assets/` payloads, zero fallthrough to standalone Library boards, and fresh UUID remapping on Doc duplication while keeping external standalone links untouched. Added same-title isolation regression test. |

## Files changed

- `App/Sources/Editor/DocsSourceAndSketch.swift`: guard `Task.isCancelled` after `TextNoteLibrary.scan` in `DocsTemplateGallerySheet`.
- `Regression/iOS/DocsMediaR77Tests.swift` (new, 3 methods).
- `Regression/test_portable.py`: added `test_r77_media_sketches_and_private_boards_require_individual_results`.

## Protected areas untouched

Handwritten Notes, Handwritten Pages, Standalone Whiteboards, PencilKit/canvas tools, Library, Subjects, Dividers, Home, shared tags, FTS5 indexing, `FilesFolderBackupManager`, Classic toolbars, original Split, CI workflows, and R0–R7.6 repairs. All four owner holds stay in effect.

## Verification & limitations

- **Windows portable checks (`Python 3.11.9`):** `Regression/check.py` passed (`523` catalogue entries, **31/31** portable tests OK).
- **AST syntax parse (`@ast-grep/lang-swift`):** **0 syntax errors** across `DocsSourceAndSketch.swift` and `DocsMediaR77Tests.swift`.
- **Inventories:** **387** hosted XCTest methods (`+3` in `DocsMediaR77Tests`), **285** package methods, **31** portable tests (`+1`).
- **Unverified on Windows:** `Regression/check.py --full` stops at `swift missing. Apple tests unverified.` Apple compilation, type checking, `swift test`, `table_tests.py` (Debug + Release), simulator execution, physical photo/markup/sketch/private-board interactions, and live preview capture remain **Unverified**.

## Rollback & next step

Revert only this local `[Phase: R7.7]` commit to restore R7.6 (`2f9b2bc`). No schema, asset, or migration changes. **Stop after R7.7** — next sub-phase when authorized is **R7.8** (Tasks, Calendar, Daily Notes and Quick Entry).
