# Phase 8O.3 — Insertion Routes & Selected-Block Commands (`G8`, `G9`, `G10`)

**Branch:** `codex/craft-tables`  
**Base:** `94abced539e5383ab35cb68dcb7506ea4452322d`  
**Scope:** Modern Docs (`!classicToolbars`) only. Classic toolbars, Whiteboard, Infinite Canvas, Pages Notes, Single Page Notes, PDF reader, PencilKit/Metal ink, canvas tables, mind maps, Library, and standalone Collections are untouched.

## Findings addressed

### G8 — Separate true `/file` and `/sketch` from image import and Whiteboard

- **Root cause:** `/file` launched `ImageFileDocumentPicker` instead of the generic file importer, and `sketch` was merely a keyword on `/whiteboard` instead of launching the bounded single-page `DocsSketchSheet`.
- **Fix:**
  - `App/Sources/Editor/DocsInsert.swift`: added `.imageFile` and `.sketch` to `TextDocSlashOption.Kind`; mapped `.file` (`"Attach File"`) → `.insert(.attachFile)`, `.sketch` (`"Sketch"`) → `.insert(.sketch)`, and `.imageFile` (`"Choose Image File"`) → `.picker`; removed `"sketch"` from `/whiteboard` keywords so `/sketch` and `/whiteboard` never collide.
  - `App/Sources/Editor/DocsInsertPicker.swift`: added `.attachFile` and `.sketch` to `DocsInsertResult` and moved `ImageFileDocumentPicker` under `case .imageFile:`.
  - `App/Sources/Editor/TextDocumentEditorView.swift`: handled `.attachFile` and `.sketch` in `finishInsertion` (erasing any typed slash text and persisting before presenting `showAttachFileImporter` / `showNewSketchSheet`, with an immediate fast-path when `insertion.slash == nil`).

### G9 — Unify `/code`, `/equation`, and `/template` editors across entry points

- **Root cause:** Modern `DocsInsertPicker` still launched legacy `TextTemplateSheet` and `AdvancedTextSheet` instead of the redesigned `DocsTemplateGallerySheet`, `DocsCodeEditorSheet`, and `DocsEquationEditorSheet`.
- **Fix:**
  - `App/Sources/Editor/DocsInsertPicker.swift`: routed `.template` → `DocsTemplateGallerySheet`, `.code` → `DocsCodeEditorSheet`, and `.equation` → `DocsEquationEditorSheet` using the captured `request.target` snapshot. Classic continues using its original sheets untouched.

### G10 — Direct `Copy As` and `Export Selection…` for selected blocks

- **Root cause:** `DocsDirectBar`'s `Actions` menu only offered `Duplicate` and `Organize Blocks`, and `TextDocumentEditorView` always passed `selectedBlockLines: nil` to `DocsExportSheet`.
- **Fix:**
  - `App/Sources/Editor/DocsDirectBlocks.swift`: added optional `copyAs: ((DocsCopy) -> Void)?` and `exportSelection: (() -> Void)?` closures and exposed a `Copy As` submenu (`Plain Text`, `Markdown`, `HTML`, `RTF`) plus `Export Selection…` directly inside the `Actions` menu.
  - `App/Sources/Editor/TextDocumentEditorView.swift`: added `@State private var exportSelectedBlockLines: [String]?` (cleared on sheet dismiss), `selectedDirectBlockLines(layout:pick:)` (collects covered blocks in document order plus directly selected image/table/collection summaries), and `selectedDirectAttributedString(layout:pick:)`. Wired both into `directBar(_:)` and passed `selectedBlockLines: exportSelectedBlockLines` into `DocsExportSheet`.

## Tests & verification

- Updated `Regression/iOS/DocsInsertTests.swift` for the expanded catalogue (`imagefile`, `sketch`) and updated route assertions (`.attachFile`, `.sketch`, `.imageFile`).
- Portable check (`python3 Regression/check.py`) and static audit passed on Windows; Apple `swift test`, simulator, and iPad checks remain pending CircleCI / device verification.

## Regression IDs

`DI-02`, `DI-04`, `DI-06`, `BM-09`, `BM-10`, `TK-20`, `AC-13`, `IT-07`

## Rollback

Revert only this commit. Zero schema changes.
