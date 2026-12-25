# Docs 8M.6 · Source blocks, native drawing and templates

Base `5f61c5866153e578e9f76c2bbbdeaa14128d3805` on `codex/craft-tables`. Permanent cases: `AC-13`, `TK-20` (alongside `AC-01` through `AC-12`, `DI-06`, `TK-01` through `TK-06`, `WD-07`, `WD-08`).

All new UI is strictly scoped to **modern Docs (`!classicToolbars`)**. Classic toolbars keep `AdvancedTextSheet` and `TextTemplateSheet` unchanged; Veritas's native unbounded `Whiteboard` (`TextBoardViews`), Infinite Canvas, Pages Notes, Single Page Notes, PDF reader, Library, and standalone Collections remain untouched. New model property `VeritasDocument.docsSketches` is optional and defaults to `nil` (`decodeIfPresent`).

## Craft reference video evidence

Keyframes were extracted locally outside Git and inspected directly:

| Clip | Inspected times | Observed Craft behavior | Veritas 8M.6 implementation |
|---|---|---|---|
| **V40** (78026) | 0:10, 0:24 | Owner's handwritten note directs using Veritas's own native whiteboard rather than copying Craft's. | Kept existing native `TextBoardPicker` / `Whiteboard` route completely unchanged. |
| **V41** (78114) | 0:07, 0:20, 0:55 | Owner's handwritten annotation clarifies Sketch is *"the Pages Note, only one page!"* with PencilKit pixel/object erasers, undo/redo, and Done. | Added separate bounded single-page `DocsSketchSheet` (`PKCanvasView` + `PKToolPicker`, `Blank`/`Grid`/`Lined`/`Dark` paper, Undo/Redo, Clear, Cancel/Discard, Save) + `DocsSketchCardView`, storing `.pkdrawing` data via `store.importDeduplicatedAssetDataOrThrow`. Distinct from unbounded Whiteboard. |
| **V46** (78858) | 0:07, 0:14, 0:24 | Dark line-numbered code editor with top-right language picker (`</>`), copy button, and checkmark save (`✓`). | Added `DocsCodeEditorSheet` (line-number gutter, smart punctuation off, preview toggle with `TextContentRenderer.code`, language picker, copy, save, remove confirmation) and `DocsEquationEditorSheet` (TeX quick-insert chips, live preview with recoverable error banner, exact source copy). |
| **V47** (78944) | 0:24, 0:39 | Mermaid shows an empty placeholder only. | **M6d Mermaid remains gated** per `docs-8g-work.md#m6` pending a populated owner example and approved local rendering/export spec. Zero speculative parser or external loader added. |
| **V52** (80751) | 0:07, 0:17, 0:32 | Searchable categorized visual template gallery with card previews and `Use Template` insertion at the current slot. | Added `DocsTemplateGallerySheet` (search bar, `Planning`/`Study & Notes`/`Trackers` categories, 6 built-in presets including `Lab Report`, `Revision Schedule`, `Expense Tracker`, `Meeting Notes`, `Weekly Review`, `Reading Log`, `My Templates` section, `Use This Note as Template` toggle, fresh-copy vs shared-Collection notice). |

## Files created and modified

- **New model:** [DocsSourceAndSketch.swift](../Packages/VeritasKit/Sources/DocumentModel/DocsSourceAndSketch.swift) — pure Foundation `DocsSketchBackground`, `DocsSketchObject` (clamped dimensions `200..2048 × 160..2048`, `drawingFilename` automatically preserved by `VeritasLibraryStore.collectAssetNames`), `DocsTemplateCategory`, and `DocsTemplateCardDescriptor`.
- **Modified model:** [VeritasDocument.swift](../Packages/VeritasKit/Sources/DocumentModel/VeritasDocument.swift) — optional default-`nil` `docsSketches: [DocsSketchObject]?`.
- **New UI:** [DocsSourceAndSketch.swift](../App/Sources/Editor/DocsSourceAndSketch.swift) — `DocsCodeEditorSheet`, `DocsEquationEditorSheet`, `DocsSketchCardView`, `DocsSketchSheet`, and `DocsTemplateGallerySheet`.
- **Modified:** [TextDocumentEditorView.swift](../App/Sources/Editor/TextDocumentEditorView.swift) — wired strictly under `!classicToolbars`: `DocsCodeEditorSheet` / `DocsEquationEditorSheet`, `DocsTemplateGallerySheet`, `New Sketch` overflow button, `DocsSketchCardView` rendering inside `docsMediaSection`, `DocsSketchSheet` create/edit sheets, and `saveSketch` / `removeSketch` using throwing `importDeduplicatedAssetDataOrThrow`.
- **Modified:** [table_tests.py](../Regression/table_tests.py) — included `DocsSourceAndSketch.swift` and `DocsSourceAndSketchTests.swift`.
- **New package tests:** [DocsSourceAndSketchTests.swift](../Packages/VeritasKit/Tests/VeritasKitTests/DocsSourceAndSketchTests.swift) — 4 tests covering sketch clamping/round-trip, legacy `nil` decoding, template gallery filtering, and code-fence / equation parser safety.
- **New hosted tests:** [DocsSourceAndSketchTests.swift](../Regression/iOS/DocsSourceAndSketchTests.swift) — 3 tests covering independent block IDs across repeated template insertions, invalid TeX error handling, and exact whitespace preservation in code highlighting.
- **Updated catalogue:** [regression-tests.md](regression-tests.md) and [check.py](../Regression/check.py) — registered `AC-13` and `TK-20` (total catalogue: `486`).

## Verification

- **Windows Python 3.15:** `python3 Regression/check.py` (portable tests, `486` catalogue entries, diff whitespace, handover gate) and `verify_8m6.py` (delimiters, mixed `.frame()`, `.obsidian`, `async inout`, `debugDescription`, pure Foundation `DocsSourceAndSketch.swift`, `table_tests.py` completeness, throwing `importDeduplicatedAssetDataOrThrow`, invalid `TextBlock(` args). Hosted inventory: `223` test methods across `38` files.
- **Unverified (Apple/device):** Swift compilation, `swift test --package-path Packages/VeritasKit` (Debug/Release), `Regression/table_tests.py` (Debug/Release), hosted iPad simulator Debug/Release (`DocsSourceAndSketchHostedTests`), and physical iPad verification against V40, V41, V46, V47, V52 (line-number scroll sync on very long snippets, PencilKit pixel/object eraser persistence, one-page containment, and repeated template insertions with media/Collections).

## Explicitly deferred / gated

- **M6d (Mermaid):** gated per `docs-8g-work.md#m6` pending populated example and owner-approved local renderer/export contract.
- **8M.7 (Explicit scope decisions):** local comments/reactions, online services, remote AI/assistant, public sharing, paid presets, and remote version history remain pending explicit owner decisions.

## Rollback

Revert only the Phase 8M.6 commit on `codex/craft-tables`. Optional `decodeIfPresent` `docsSketches` keeps older notes 100% readable.
