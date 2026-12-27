# Phase R7.11 · Input, accessibility, Split isolation and performance

Baseline: `codex/craft-tables` at [R7.10](docs-r7.10.md) `c2a610369122936f87e630c5bdb7654eb1c20508` (local only, **18 ahead** of origin before commit). Local commit only (do not push). Covers **R7.11-A through R7.11-E** (`F41`, `F42`, `KA-01..08`, `IX-11`, `IX-12`, `IX-19`, `DS-01`, `DS-08`, `DT-09`, `BM-08`, `ST-01..06`, `CL-38`, `CL-50`, `CL-61`, `GAP-34..36`, `DA-01`, `PF-30`). **Final R7 sub-phase** — all four owner holds stay in effect (no R8 acceptance, no iPad walkthrough, no post-R8 / S-phase planning).

## Evidence inspected

- Handoff files `35 R7 feature plan.md`, `36 R7 work items.csv` (exact `R7.11` rows `A`–`E`), `37 R7 coverage.csv` (35 R7.11-routed rows).
- Source files audited: `DocsNavigationRail.swift`, `DocsQuickTap.swift`, `DocsSplitBridge.swift`, `DocsTasksAndDaily.swift` (`DocsDailyTasksCard`), plus repo-wide grep across `App/Sources/Editor/Docs*.swift` for `accessibilityReduceMotion`, `accessibilityAction`, `onKeyPress`, and all 15 `withAnimation(...)` calls.
- Existing tests inspected: `TextKeyboardHistoryTests.swift`, `TextStressTests.swift`.

## Work-item disposition

| Row | Status | Confirmed findings and action |
|---|---|---|
| R7.11-A | No change needed | Audited `WordUndoTextView` (`TextKeyboardHistoryTests`: receiving-view-only `keyCommands`, Reading mode filters disallowed commands, `Escape` closes slash before exiting Focus, `SplitPaneCommandBus` clears both redo stacks without touching peer), `DocsQuickOpen` (`onKeyPress` arrows/Escape), and `DocsInspectorSidebar` (`onKeyPress(.escape)` on Find). Added `DocsTapSequence` rejection test. |
| R7.11-B | Implemented | Audited all 15 `withAnimation(...)` calls across `App/Sources/Editor/Docs*.swift`: 14 guarded with `reduceMotion`/`reduce`, and **1 unguarded** call in `DocsDailyTasksCard` (`DocsTasksAndDaily.swift:410`). Added `@Environment(\.accessibilityReduceMotion)` and gated animation with `reduceMotion ? nil : .easeOut(duration: 0.16)`. Verified RTL-aware swipe, `44×44 pt` targets, `.accessibilityAction(.escape)`, and VoiceOver guard in `DocsQuickTap`. |
| R7.11-C | No change needed | Audited `DocsNavigationTransaction`, `DocsRailSession`, and `DocsNavigationRail` (synchronous preflight validation before flush/save/publish, `lease.retired` check, handwritten canvases never registered in `DocsRailSession`, confirmation dialog before replacing a left-pane handwritten note). Added stale-owner/failed-flush peer-isolation and `779/780/781 pt` `DocsRailLayout` tests. |
| R7.11-D | No change needed (profiles unverified) | Verified bounded stress guards in `TextStressTests` (1,000 anchored objects, 2,000 code lines, `veritasUndoMemoryBudgetBytes` = `128 MB`, `250`-step cap, zero per-frame document writes). **5k / 10k / 50k live Collection profiles, peak memory, and frame timings remain Unverified** on Windows (no Xcode/Instruments/iPad). |
| R7.11-E | No change needed | Confirmed zero new extensions, entitlements, external dispatch, widgets, Siri, or window-management changes. Sharing stays local via `UIActivityViewController` and `UIPrintInteractionController`. Separate native windows remain unverified and out of scope. |

## Files changed

- `App/Sources/Editor/DocsTasksAndDaily.swift`: respect `accessibilityReduceMotion` in `DocsDailyTasksCard` completed-tasks toggle.
- `Regression/iOS/DocsAccessibilityAndSplitR711Tests.swift` (new, 3 methods).
- `Regression/test_portable.py`: added `test_r711_input_a11y_split_and_perf_require_individual_results`.

## Factual R7 completion summary (`R7.1`–`R7.11`)

All eleven planned R7 sub-phases are now implemented locally on `codex/craft-tables` over R6 (`ba3d19a`), committed individually and **never pushed**. Every sub-phase preserved Handwritten Notes, Standalone Whiteboards, PencilKit/canvas tools, Library, Subjects, Dividers, Home Quick Actions (`GAP-10`), shared tags, FTS5 indexing, `FilesFolderBackupManager`, shared `CollectionExportSheet`, Classic toolbars, original Split, and CI workflows.

- **Local commit chain after R6 (`ba3d19a`):** R7 plan (`1cb62f2`) → R7.1 (`18e237f`) → R7.2 (`22a5446`) → R7.3 (`e7dd546`) → R7.4 (`a28ef5e`) → R7.5 (`a8b6233`) → R7.6 (`2f9b2bc`) → R7.7 (`6662f40`) → R7.8 (`40a81dd`) → R7.9 (`8ceff97`) → R7.10 (`c2a6103`) → **R7.11** (this commit).
- **Windows inventories at R7.11:** **35** portable tests (all passing on Python 3.11.9), **399** hosted XCTest methods (`Regression/iOS`), **285** package methods (`Packages/VeritasKit`), **523** catalogue entries (328 protected 8P rows intact).
- **Still unverified (requires macOS / Xcode / physical iPad):** Apple compilation, type checking, `swift test`, `table_tests.py` (Debug + Release), simulator execution, 5k/10k/50k Instruments profiles, live `UNUserNotificationCenter` delivery, PDF reader/print checks, VoiceOver/Trackpad/Pencil/touch gestures, and all physical iPad acceptance.

## Verification & limitations

- **Windows portable checks (`Python 3.11.9`):** `Regression/check.py` passed (`523` catalogue entries, **35/35** portable tests OK).
- **AST syntax parse (`@ast-grep/lang-swift`):** **0 syntax errors** across `DocsTasksAndDaily.swift` and `DocsAccessibilityAndSplitR711Tests.swift`.
- **Unverified on Windows:** `Regression/check.py --full` stops at `swift missing. Apple tests unverified.`

## Rollback & stop notice

Revert only this local `[Phase: R7.11]` commit to restore R7.10 (`c2a6103`). No schema, entitlement, asset, or migration changes. **R7 implementation is finished. Stop here** — do not start R8 integrated acceptance, iPad walkthroughs, post-R8 gap assessments, or S-phase work without explicit owner authorization.
