# Phase 8O.7 — Templates & Document Interchange (`G13`, `G20`)

**Branch:** `codex/craft-tables`  
**Base:** `bb4e6408e5d3a184c8e2441db0f8c88814c9a01b`  
**Scope:** Modern Docs built-in template gallery and pure-Foundation TextBundle v2 export manifest. Classic templates, Whiteboard, Pages Notes, Canvas, and Library are untouched.

## Findings addressed

### G13 — Structured fixtures for all built-in templates

- **Root cause:** Only `lab-report`, `revision-schedule`, and `expense-tracker` returned dedicated structured documents; `meeting-notes`, `weekly-review`, and `reading-log` synthesized plain paragraphs from `previewLines`, turning action items into un-tasked text.
- **Fix:** `App/Sources/Editor/DocsSourceAndSketch.swift` now builds real structured `VeritasDocument` fixtures via `structuredTemplate(title:sections:)` with collapsible `.section` headers, nested `depth: 1` children, real `TextBlockTask()` metadata on action items, and fresh block UUIDs on every insertion (inserting the same template twice produces strictly independent IDs).

### G20 — Portable offline TextBundle v2 manifest (and `.docx` writer gate)

- **Fix:** Added `DocsTextBundleManifest` in `Packages/VeritasKit/Sources/DocumentModel/DocsExport.swift` generating TextBundle v2 `info.json`, Markdown body with relative asset references, and collision-safe deduplication (`Report.pdf` → `Report-2.pdf`).
- **Decision boundary:** `.docx` writing remains explicitly gated pending owner approval; `DOCXParser` (read-only import) stays untouched. Full UIKit `.textbundle` folder share sheet hookup can consume `DocsTextBundleManifest` directly when approved.

## Tests & verification

- Added `testTextBundleManifestDeduplicatesCollidingFilenames` to `Packages/VeritasKit/Tests/VeritasKitTests/DocsExportTests.swift`.
- Portable check (`python3 Regression/check.py`) and static audit passed on Windows; Apple `swift test`, simulator, and repeated-template iPad checks remain pending CircleCI / device verification.

## Regression IDs

`TK-01`, `TK-02`, `TK-20`, `CL-96`, `IT-03`, `IT-07`, `BK-01`

## Rollback

Revert only this commit. Zero schema changes.
