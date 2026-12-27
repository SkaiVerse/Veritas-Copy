# Phase R7.9 · Code blocks and mathematics

Baseline: `codex/craft-tables` at [R7.8](docs-r7.8.md) `40a81dd45850f9a03ceff654f3c6bd7848c36b49` (local only, **16 ahead** of origin before commit). Local commit only (do not push). Covers **R7.9-A through R7.9-C** (`F38`, `AC-01..06`, `AC-11`, `AC-12`, `AC-14`, `IX-01`, `GAP-23`, `DA-01`, `PF-30`).

## Evidence inspected

- Handoff files `35 R7 feature plan.md`, `36 R7 work items.csv` (exact `R7.9` rows `A`–`C`), `37 R7 coverage.csv` (24 R7.9-routed rows).
- Source files read: `Packages/VeritasKit/Sources/DocumentModel/DocsSourceAndSketch.swift`, `TextBlockContent.swift`, `App/Sources/Editor/DocsSourceAndSketch.swift`, `AdvancedTextContent.swift`, `TextContentRenderer.swift`, `DocsExportPayload.swift`, and `DocsExportSheet.swift` fallback section.
- Existing tests inspected: `Packages/VeritasKit/Tests/VeritasKitTests/DocsSourceAndSketchTests.swift`, `TextBlockContentTests.swift`, and `DocsWritingRetrievalTests.swift` references.

## Active renderer inventory

- **Code languages (6):** `Plain text`, `Swift`, `Python`, `JavaScript`, `JSON`, `SQL` (lexical accents bounded to `65536` UTF-16 units; whitespace/comments/strings/numbers/emoji preserved in `NSString` ranges).
- **Equations:** Offline bounded TeX subset (`TextEquation.parse`, max `1024` UTF-16 units, depth `< 16`) with Greek letters, operators, scripts (`^`, `_`), `\frac`, and `\sqrt`. Unsupported/incomplete expressions throw and display recoverable raw source. Mermaid, inline math rendering, expanded language engines, and third-party renderers remain unimplemented and out of scope pending separate decision.

## Work-item disposition

| Row | Status | Confirmed findings and action |
|---|---|---|
| R7.9-A | Implemented | Audited `DocsCodeEditorSheet`, `CodeSample`, `TextBlockContent.Language.tokens`, and `TextContentRenderer.code` (smart quotes/dashes/autocorrect disabled, literal source attribute prevents divider token corruption, slash characters inside code never trigger slash commands). Fixed stale `copied = true` checkmark persisting in `DocsCodeEditorSheet` after editing `source` or changing `language` (matching `AdvancedTextPreview`). Noted limitation: line-number gutter assumes 1 visual row per `\n`, so soft-wrapped lines drift on narrow panes. |
| R7.9-B | No change needed | Audited `DocsEquationEditorSheet`, `AdvancedTextSheet`, `ContentSample`, `TextEquation.parse`, and `TextContentRenderer.equation`/`pdf`. Malformed expressions show an orange warning and preserve recoverable raw monospaced source on preview and PDF fallback. Save remains enabled for non-empty source; undo/cancel stay scoped to one commit. |
| R7.9-C | Implemented | Fixed `DocsExportPayload.text(.markdown)` emitting `"<Language>\n\n    ..."` indented blocks for `.codeBlock` and escaping raw TeX via `CollectionExport.escapeMarkdown` for `.equationBlock`. Now reuses `TextBlockContent.code(lang, source).markdown` (dynamic backtick fences) and `TextBlockContent.equation(source).markdown` (`$$\n...\n$$`). Left PDF fallback formatting (`DocsExportSheet.swift:431`) for R7.10. |

## Files changed

- `App/Sources/Editor/DocsExportPayload.swift`: reuse `TextBlockContent.code(_:_:).markdown` and `TextBlockContent.equation(_:).markdown` for Markdown export.
- `App/Sources/Editor/DocsSourceAndSketch.swift`: reset `copied = false` on `source` / `language` changes in `DocsCodeEditorSheet`.
- `Regression/iOS/DocsSourceAndMathR79Tests.swift` (new, 3 methods).
- `Regression/test_portable.py`: added `test_r79_code_and_math_require_individual_results`.

## Protected areas untouched

Handwritten Notes, Handwritten Pages, Standalone Whiteboards, PencilKit/canvas tools, Library, Subjects, Dividers, Home Quick Actions (`GAP-10`), shared tags, FTS5 indexing, `FilesFolderBackupManager`, Classic toolbars, original Split, CI workflows, and R0–R7.8 repairs. All four owner holds stay in effect.

## Verification & limitations

- **Windows portable checks (`Python 3.11.9`):** `Regression/check.py` passed (`523` catalogue entries, **33/33** portable tests OK).
- **AST syntax parse (`@ast-grep/lang-swift`):** **0 syntax errors** across `DocsExportPayload.swift`, `DocsSourceAndSketch.swift`, and `DocsSourceAndMathR79Tests.swift`.
- **Inventories:** **393** hosted XCTest methods (`+3` in `DocsSourceAndMathR79Tests`), **285** package methods, **33** portable tests (`+1`).
- **Known limitation:** `DocsCodeEditorSheet` line-number gutter counts newline-delimited lines rather than wrapped visual line fragments on narrow panes.
- **Unverified on Windows:** `Regression/check.py --full` stops at `swift missing. Apple tests unverified.` Apple compilation, type checking, `swift test`, `table_tests.py` (Debug + Release), simulator execution, live equation rasterization/VoiceOver, and physical iPad code/equation editing remain **Unverified**.

## Rollback & next step

Revert only this local `[Phase: R7.9]` commit to restore R7.8 (`40a81dd`). No schema, asset, or migration changes. **Stop after R7.9** — next sub-phase when authorized is **R7.10** (Existing import and export workflows).
