# Phase R7.1 · Navigation, search and tags

Baseline: `codex/craft-tables` planning commit `1cb62f2bb4ad586fb639374e581f2ec1ee4c0ceb` over [R6](docs-r6.md) `ba3d19a8196b0613a29c0d9f65629ad9f4c25e88` (local only, **8 ahead** of origin before commit). Local commit only (do not push). Covers **R7.1-A through R7.1-E** (`F01–03`, `F19–20`, `A15`, `GAP-01..10`, `GAP-20`, `IX-01..25`, `BL-08`, `BL-09`, `BL-16`, `DA-01`, `PF-30`). `GAP-10` (Home New Task / Search Notes / Today) remains a protected observation outside Docs scope.

## Evidence inspected

- Handoff files `35 R7 feature plan.md`, `36 R7 work items.csv`, `37 R7 coverage.csv` (53 R7.1-routed rows across `F01–03`, `F19–20`, `GAP-01..10`, `GAP-20`, `CL-78..81`, `BL-08/09/16`, `IX-01..25`), `38 R7 agent prompt.txt`, `12 Prior gaps.csv`.
- Historical Q handoffs: `progress/docs-q1.md` through `docs-q4.md` and `docs-q6.md`.
- NAV stills inspected locally via `read_file`: `t_04p60s.jpg`, `t_05p75s.jpg`, `t_16p10s.jpg`, `t_21p00s.jpg` (confirming Folders/Documents/Split sidebar structure, mode menu popover, collapsed toolbar layout; Veritas intentionally retains its dedicated bottom footer row so scrolled rows clear the mode pill).
- All 14 R7.1 source files read in full (`DocsNavigationRail`, `DocsNavigationState`, `DocsSplitBridge`, `DocsFolders`, `DocsFolderBrowser`, `DocsFolderSheets`, `DocsInspectorModel`, `DocsInspectorSidebar`, `DocsQuickTap`, `DocsQuickOpen`, `DocsQuickIndex`, `DocsFind`, `DocsFindRecords`, `DocsInlineTags`) plus `TextBlockBacklinks.swift` and targeted slices of `NoteEditorView.swift` and `TextDocumentEditorView.swift`.
- Missing/not re-sampled in this session: live iPad gesture timing and dynamic animations (recorded as unverified).

## Work-item disposition

| Row | Status | Confirmed findings and action |
|---|---|---|
| R7.1-A | Implemented | Verified `DocsRailLayout` (`779/780/781 pt`), deduplicated `DocsFolders` counts, cycles/unresolved/Unfiled, and dedicated footer clearance. Fixed non-deterministic `railNotes` sort tie-break (`TextDocumentEditorView.swift`) and empty-title VoiceOver label in `DocsNavigationRail.swift` (`"Open Untitled on the right"`). |
| R7.1-B | Implemented | Verified `DocsRailSession` / `DocsNavigationTransaction` / `DocsTabHistory` preflight, flush, late-callback, swap/close, and pane-local caches. Fixed empty-title `"Close tab Untitled"` VoiceOver label (`DocsFolderBrowser.swift`) and cleared stale `find.match` on blank query during `DocsNavigationState.reconcile(with:)`. |
| R7.1-C | No change needed | Audited `DocsQuickTap` (overlapping 4-finger chord, `historyCount` handoff for 2/3-finger Undo/Redo, VoiceOver/drift/stagger/composition guards), `DocsQuickOpen`, `DocsQuickIndex`, Command-O, and `quickEligible`. No confirmed source defect found. Apple & hardware gesture checks remain open. |
| R7.1-D | Implemented | Fixed `DocsInspectorSidebar.swift` hardcoded `250` and missing `findBodyLimit` reset on `searchQuery` change; fixed `DocsFindRecords.swift` empty doc/ancestor title fallbacks (`"Document"` / `"Untitled (#N)"`); fixed `TextBlockBacklinks.swift` zero-length `.link` guard (avoiding `NSMaxRange(range) - 1 == -1`), empty note title fallback (`"Untitled"`), and whitespace-only filter query handling. Verified `DocsFindOptions`, locked/formula/page-cell Replace guards, and duplicate-path disambiguation. |
| R7.1-E | Implemented | Fixed `TextDocumentEditorView.swift` `inlineTagBar` suggestion sort from ASCII case-sensitive `.sorted()` to `localizedStandardCompare` so Unicode and mixed-case tags sort cleanly. Verified `DocsInlineTags` Unicode grammar, URL/code/equation/link/fence exclusions, transient `CAShapeLayer` decoration (zero RTF mutation), single-occurrence `replaceTag`, and legacy non-semantic pin routing. |

## Files changed

- `App/Sources/Editor/DocsNavigationRail.swift`: empty-title fallback in `splitRow` VoiceOver label.
- `App/Sources/Editor/DocsFolderBrowser.swift`: empty-title fallback in `tab` close-button VoiceOver label.
- `App/Sources/Editor/DocsNavigationState.swift`: reset `find.match = 0` during `reconcile(with:)` when `find.query` is blank/whitespace-only.
- `App/Sources/Editor/DocsInspectorSidebar.swift`: reset `memory.findBodyLimit` to `DocsInspectorProjection.defaultBodyFindLimit` on both `options` and `searchQuery` changes.
- `App/Sources/Editor/DocsFindRecords.swift`: `"Document"` / `"Untitled (#N)"` fallbacks for empty doc or ancestor titles.
- `App/Sources/Editor/TextBlockBacklinks.swift`: guard `range.length > 0` before `NSMaxRange(range) - 1`, `"Untitled"` fallback for empty source note title, and whitespace-trimmed filter check.
- `App/Sources/Editor/TextDocumentEditorView.swift`: deterministic `railNotes` tie-break (`id.uuidString`) and `localizedStandardCompare` ordering in `inlineTagBar`.
- `Regression/iOS/DocsNavigationR71Tests.swift` (new, 5 methods).
- `Regression/test_portable.py`: added `test_r71_navigation_search_tags_require_individual_results`.

## Protected areas untouched

Handwritten Notes, Handwritten Pages, Standalone Whiteboards, Library, Subjects, Dividers, Home shortcuts (`GAP-10`), shared tags, FTS5 indexing, `FilesFolderBackupManager`, Classic toolbars, original Split system, CI workflows, and R0–R6 repairs. All four owner holds remain in effect (no export-integrity release policy, no live Craft Web exploration, no R8 acceptance, no post-R8 / S-phase planning).

## Verification & limitations

- **Windows portable checks (`Python 3.11.9`):** `Regression/check.py` passed (`523` catalogue entries, **25/25** portable tests OK).
- **AST syntax parse (`@ast-grep/lang-swift`):** **0 syntax errors** across all 8 modified/added R7.1 Swift files.
- **Inventories:** **367** hosted XCTest methods (`+5` in `DocsNavigationR71Tests`), **285** package methods, **25** portable tests (`+1`).
- **Unverified on Windows:** `Regression/check.py --full` stopped at `swift missing. Apple tests unverified.` Apple compilation, type checking, `swift test`, `table_tests.py` (Debug + Release), simulator execution, physical touch/VoiceOver/4-finger Quick Open, and live animation parity remain **Unverified**.

## Rollback & next step

Revert only this local `[Phase: R7.1]` commit to restore `1cb62f2bb4ad586fb639374e581f2ec1ee4c0ceb` (R6 code `ba3d19a`). No schema, asset, or migration changes. **Stop after R7.1** — next sub-phase when authorized is **R7.2** (writing, selection, formatting and contextual commands).
