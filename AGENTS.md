# AGENTS.md — Veritas Engineering Guide

## 1. Project Overview & Environment
- **Stack:** iPadOS 17.0+ (`TARGETED_DEVICE_FAMILY: "2"`), Swift 5.0 (`project.yml`), SwiftUI + UIKit + Metal (`MetalInkRenderer`) + CoreGraphics + PDFKit + Vision + SQLite3 (`FTS5`). Local SPM package `Packages/VeritasKit` (`DocumentModel`, `InkEngineMath`, `SearchCore`) + app target `App/`.
- **Deployment (LiveContainer + SideStore):** Sideloaded iPadOS app with **no iCloud / CloudKit entitlements**. All persistence, asset storage, and backups are offline-first (`Application Support/VeritasLibrary`) or Files-provider based using `NSFileCoordinator` and security-scoped bookmarks (`FilesFolderBackupManager`). App updates happen in-place inside LiveContainer; startup reconciliation must tolerate stale index/cache files from prior versions.
- **Build & CI:** There is **no local `xcodebuild` / Swift toolchain on this Windows host**. Compilation, `swift test --package-path Packages/VeritasKit`, XcodeGen (`project.yml`), and unsigned `.ipa` packaging run via GitHub Actions (`.github/workflows/build-ipa.yml`) and CircleCI (`.circleci/config.yml`). Before finishing any edit, statically verify imports, `@MainActor`/`Sendable` boundaries, access modifiers, and Swift type consistency.
- **Branching:** Stay on active feature branch **`Split-Screen-Fixes`** unless explicitly instructed otherwise. Keep commits small and scoped (ideally 1–2 files per task).

---

## 2. File & Module Map

### `Packages/VeritasKit`
- `Sources/DocumentModel/VeritasDocument.swift`: Core `Codable` models (`VeritasDocument`, `VeritasPage`, `InkStroke`, `ShapeObject`, `NoteTextBox`, `StickerObject`, `MediaEmbedObject`, `VeritasTableObject`, `VeritasSettings`, `CanvasLayoutMode`, `PaperColor`).
- `Sources/DocumentModel/VeritasLibraryStore.swift`: Disk persistence (`ioQueue`), `manifest.json`, `Notes/*.veritas.json`, SHA-256 `Assets/` store (`importDeduplicatedAssetData`), `links_and_tags_index.json` backlinks/tags cache.
- `Sources/InkEngineMath/InkPhysics.swift`, `OneEuroFilter.swift`, `SpatialQuadTree.swift`, `InkCalibrationPreset.swift`: Ink velocity/tilt curves, smoothing, quadtree spatial hit-testing, and calibration presets.
- `Sources/SearchCore/SQLiteFTS5Index.swift`: Thread-safe SQLite FTS5 spatial index (`HandwritingSearchHit`, `IndexedPageSourceKey`) stored in `search_fts5.sqlite3`.
- `Sources/FileParsers/*.swift`: Pure-Foundation document readers for the non-PDF import path — `ZipArchiveReader` (raw-DEFLATE OOXML/zip container reader), `PlainTextImporter` (TXT/CSV encoding + RFC 4180 parsing), `FB2Parser`, `MOBIParser` (PalmDB + PalmDoc LZ77; rejects DRM/HUFF-CDIC), `EPUBParser` (container/OPF/spine + HTML named-entity normalisation; rejects DRM), `DOCXParser`, `XLSXParser`, `PPTXParser`, plus `XMLTreeBuilder` (namespace-agnostic XML tree with interleaved text/element content). Unit-tested via `swift test`; must stay UIKit-free so it builds on macOS CI.

### `App/Sources`
- `App/VeritasApp.swift`: `@main` app lifecycle, crash log init, library bootstrap, `VisionOCRIndexer.reconcileWithLibrary` launch cleanup, and `LibraryRootView` / `NoteEditorView` hosting.
- `App/Sources/Library/LibraryRootView.swift` & `SettingsSheetView.swift`: Offline library grid/list, subjects/dividers/tags, global FTS5 search, Settings UI, and backup/index triggers.
- `App/Sources/Theme/VeritasTheme.swift`: `VeritasThemePalette` adaptive colors, dark-paper tokens, and WCAG AA badge tokens (`accentBadgeBackground`/`Foreground`).
- `App/Sources/Editor/NoteEditorView.swift`: Top-level editor shell, Split View host (`.primary`/`.secondary`), unified toolbar/Squeeze Arch chrome, `PagesReaderOverlay` host, and exporter/import triggers.
- `App/Sources/Editor/SplitPaneCommandBus.swift`: Cross-pane `SplitPaneRole`, `SplitPaneCommandBus`, `PaneCommandHandlers`, `veritasUndoHistoryLimit` (`250`) / `veritasUndoMemoryBudgetBytes` (`128 MB`), `IsolatedEditorNode`, and `LazyTypeErasedNode`.
- `App/Sources/Editor/VeritasCanvasPaneView.swift` & `VeritasCanvasPaneActions.swift`: Reusable single/split canvas pane view, element overlays, PDF word/anchor selection, lasso transforms, undo/redo (`EditorUndoSnapshot`), and the two-axis Insert Space tool (`InsertSpaceAxis`).
- `App/Sources/Editor/CanvasSelectionTransforms.swift`: `UniversalConnectorHelper` arrow attachments and lasso group/rotate/scale transforms (multi-page layout uses the fixed `16 pt` vertical page gap).
- `App/Sources/InkEngine/InkCanvasView.swift` & `MetalInkRenderer.swift`: 240Hz UIKit touch/Pencil recognizer, `VeritasFingerModifierTracker`, two-finger pan/pinch & Shift-hold tracking, and Metal ink rendering.
- `App/Sources/Editor/PaperTemplateRenderer.swift`: CoreGraphics page/template renderer (`PaperCanvasUnderlayView`), bounded `imageCache` (`64 MB`, `48` items, ImageIO downsampling).
- `App/Sources/Editor/PagesReaderOverlay.swift`: Responsive Book Reading & Presentation viewer (`ReaderSpreadContainerView`, lazy source `PDFDocument` + per-page `ReaderAnnotationOverlayView`, PDF link taps, draggable selection anchors, compact action pill).
- `App/Sources/Editor/TextDocumentEditorView.swift`: Rich-text `CanvasLayoutMode.textDocument` editor (`WordUndoTextView`, RTF persistence, `/` slash commands, floating wrapping photos/tables, chronological `docUndoTimeline`). The View menu adds presentation-only **Pageless / Pages (print layout) / Reading** modes (Reading is read-only but keeps text selection), an app-global **zoom** (`50–200%`, clamped to what the pane can show since the stage has no horizontal scroll), and a dockable heading **Outline**; all of it lives in `UserDefaults` and is never written onto the document.
- `App/Sources/Editor/TableCellTextEditorView.swift` & `Tools/CanvasTablesAndMindMapViews.swift`: `Tab`/`Shift+Tab`/`Enter`/`Esc` table cell navigation, `VeritasTableCellRange` (contiguous & `customCells` selection), `VeritasTableOverlayLayer`, and mind maps.
- `App/Sources/Editor/PageManagerDrawer.swift`: Slide-out page/media manager (`onStructureChanged` spatial index rebuild hook, `onPagesRemovedFrom` OCR prune).
- `App/Sources/DocumentIO/PDFAndExportManager.swift`: Vector PDF export (including stickers, clickable media links, tables/mind maps), multi-page text-doc PDF export, RTF/MD export, `.veritasbackup` archives, and `2048 px` image import downsampling.
- `App/Sources/DocumentIO/TextAndEbookImportManager.swift`: Non-PDF import bridge. Books — EPUB/FB2/MOBI — are paginated into a text-selectable PDF and imported as page-based notes (identical to a PDF import: page flip, Reading Mode, ink, word selection) with the book cover applied as `coverSpec`; TXT/CSV/RTF/DOCX → `textDocument` notes; XLSX/PPTX → page-based notes with native tables/text boxes/images. Wired into `LibraryRootView.importExternalURLs` + `UniversalFileImportPicker`; legacy `.doc/.xls/.ppt` throw a "save as .docx/.xlsx/.pptx" `FileParseError`.
- `App/Sources/DocumentIO/EBookPDFBuilder.swift`: UIKit/TextKit book paginator — builds the attributed body (inline image attachments) and renders a multi-page US-Letter vector PDF for `TextAndEbookImportManager`.
- `App/Sources/BackupManager/FilesFolderBackupManager.swift`: Incremental Files-folder sync (`NSFileCoordinator`, bookmarks), portable archive restore, asset/sticker/audio coverage, and optional `Subjects/` mirror export.
- `App/Sources/HandwritingSearch/VisionOCRIndexer.swift`: Background Vision OCR + PDFKit extraction, stale startup reconciliation, and active-note live search filtering.

---

## 3. Non-Negotiable Invariants
1. **SHA-256 Content-Addressed `Assets/`:** All new PDFs, images, audio, and thumbnails must enter `store.importDeduplicatedAssetData(_:fileExtension:)` (stored under `Assets/<sha256>.<ext>`). `cleanUpUnusedAssets` / backup sync must preserve legacy `Assets/<noteID>/` paths, `Stickers/`, and referenced `audioTracks`.
2. **`Subjects/` Backup Mirrors Default OFF:** `VeritasSettings.autoExportReadablePDFsOnBackup` MUST default to `false` (`decodeIfPresent(...) ?? false`). Never auto-generate or auto-delete `Subjects/` PDFs unless explicitly enabled or confirmed by the user.
3. **Backwards-Compatible `Codable`:** Every new stored property on `DocumentModel` or backup manifest structs must be optional or decoded with `try c.decodeIfPresent(...) ?? default` so older `.veritas.json` notes and `.veritasbackup` archives always decode.
4. **Canvas Modes (`seamless` / `singlePage` vs `whiteboard` vs `textDocument`):** `.seamless` and `.singlePage` use sequential pages separated by a fixed `16.0 pt` vertical gap and enforce element/page boundary clamping; `.whiteboard` is unbounded and locks page creation in `PageManagerDrawer`; `.textDocument` uses a single flowing rich-text stage plus anchored tables/images.
5. **Full Split View Parity & Coordinate Spaces:** `.primary`, `.secondary`, and single-pane views share `VeritasCanvasPaneView` and route unified toolbar/archive/excerpt commands through `SplitPaneCommandBus` and `paneRole.coordinateSpaceName`. Never hardcode single-pane globals or mix left/right coordinate spaces.
6. **Dark-Paper Adaptive Ink & Theme Contrast:** Use `VeritasThemePalette` tokens (`accentBadgeBackground`/`Foreground` for high contrast) and `ColorRGBA.adaptedForDarkPaper(...)` / `invertedForDarkPaper()` when `isDarkPaper && contentMatchesTheme`. Imported PDF pages (`page.pdfAssetFilename != nil`) keep their own paper ink un-inverted.
7. **Release `-O` Stack-Overflow Safety:** Deep generic SwiftUI view bodies in `VeritasCanvasPaneView` can overflow iOS's 1 MB main-thread stack in Release `-O` builds. Keep complex overlay layers wrapped in `IsolatedEditorNode` or `LazyTypeErasedNode` (`SplitPaneCommandBus.swift`).

---

## 4. Known Fragile Areas & Gotchas
- **Gesture & Modifier Lock (`VeritasFingerModifierTracker`):** Two-finger Shift holds snap shapes/rotations/resizes (`isShiftHeldForCommit(graceSeconds: 0.14)`). Any element resize, rotation, lasso transform, or text-anchor drag MUST set `VeritasFingerModifierTracker.shared.isActivelyResizingElement = true` during drag and unconditionally reset it to `false` in `.onEnded`, `@GestureState` cancellation watchers, and `.onDisappear`—otherwise canvas pinch-zoom/pan or page swiping stays deadlocked.
- **Insert Space Axis (`InsertSpaceAxis`):** The tool has two axes — `.row` (horizontal rail, pushes content **down**, the only mode Pages notes get) and `.column` (vertical rail, pushes content **right**, Infinite Canvas only, routed through `CanvasSelectionTransforms.insertHorizontalSpace`). Infinite notes expose it as a toolbar icon whose Row/Column choice lives in the `contextSubTray`; Pages notes keep the press-and-hold capsule "Space" entry and never show the axis switch. Ink is offset live through `selectedStrokeTranslation` (a `Vec2`, so both axes work) and only baked into the document on release — never write the document per drag frame.
- **Persistence Queue (`ioQueue`) & Indexes:** `VeritasLibraryStore` serializes file writes on `ioQueue`. Updating/trashing/deleting notes must keep `manifest.json`, `links_and_tags_index.json` (`linksTagsLock`), and `VisionOCRIndexer` (`knownActiveNoteIDs`) in sync. `PageManagerDrawer` structural edits must call `onStructureChanged()` (rebuilds `SpatialStrokeIndex`) and `onPagesRemovedFrom()`.
- **Undo Depth & Chronology:** Both Canvas (`EditorUndoSnapshot` / compact `InkDelta`) and Text Document (`docUndoStack` + `TextDocRichTextView`) cap at `250` steps trimmed by `veritasUndoMemoryBudgetBytes` (`128 MB`). In `TextDocumentEditorView`, text edits and table/image edits share `docUndoTimeline` (`TextDocUndoSource`)—do not bypass `performUndo()` in `WordUndoTextView.onHardwareUndo`, or table deletions will be skipped.
- **PDF Coordinate Flipping:** PDFKit page space is **bottom-left origin, Y-up** (`cropBox` + `pdfPage.transform(for: .cropBox)`), whereas Canvas/`UIView.draw`/`UIGraphicsPDFRenderer` CG contexts are **top-left origin, Y-down**. Always account for `pdfPage.rotation`, `cropBox` transform, and `pageHeight - y` flips when converting rects, link annotations (`PDFActionGoTo`, `ann.bounds`), or CG image/link annotations (`ctx.setURL`).
- **Reading Mode & Image Memory:** Never export an entire multi-hundred-page `VeritasDocument` upfront on Reading Mode open (`PagesReaderOverlay` opens cached source `PDFDocument(url:)` lazily and composites `ReaderAnnotationOverlayView` per visible page). Keep raster image imports capped at `2048 px` (`PDFAndExportManager.preparedImageAssetData`) and `PaperCanvasUnderlayView.imageCache` bounded (`64 MB` / `48` entries).

---

## 5. Agent Working Rules
1. **Inspect before editing:** Open only the relevant slice of target files; avoid broad repository scans.
2. **Surgical edits only:** Do not refactor Split View wiring, gesture recognizers, or unrelated UI unless required by the task.
3. **Verify both Split View panes:** Confirm gesture coordinate spaces, focus (`focusPane()`), undo hooks, and live overlays work identically in Left (`.primary`), Right (`.secondary`), and single-pane modes, plus Portrait & Landscape Reading Mode spreads.
4. **No local compiler:** Double-check `import` statements (`SwiftUI`, `UIKit`, `PDFKit`, `AVFoundation`, `DocumentModel`, etc.), access control (`public` vs `private`), and optionals by reading call sites before committing.
