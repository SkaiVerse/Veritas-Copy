# Phase R4 · Private Doc-owned embedded Whiteboards

Baseline [R3](docs-r3.md) at `dbf690b729d1de39c59f84103966735b437e50e0` on `codex/craft-tables`. Local commit only (do not push). Covers **AC-07, AC-08, AC-09, AC-13, DI-03, DI-06, BM-17, IX-19** with backup/asset checks **BK-01..04** and release control **PF-30**.

## Owner decision and evidence

- **`RPReplay_Final1798306104.mov` (`42.0 s`, `47.6 s`, `50.0 s`, `51.4 s`) & `05 Board ownership.md`:** Creating a Whiteboard inside a Doc previously saved a normal `.whiteboard` `VeritasDocument` into `Notes/` and called `publishBoard(board)` — leaking a standalone note into Home/Library and creating an orphan even when parent insertion failed.
- **Owner policy:** Apply private parent-only ownership strictly to **new Whiteboards created inside Docs**. Leave existing test boards, legacy `.whiteboard(UUID)` references, and deliberately linked standalone Library boards untouched (no migration, no review screen, no bulk copy, no cleanup). Normal standalone Whiteboards and Handwritten Pages remain completely independent.

## Source audit findings before implementation

1. `TextDocumentEditorView.embedBoard` and `finishInsertion` (`.board`) saved a standalone `.whiteboard` note via `store.saveDocument(board)` and published it via `publishBoard(board)` before/independently of the parent Doc write.
2. `TextDocumentEditorView.saveExternalCapture` also uses `publishBoard` for external Daily Note / Quick Entry capture — preserved untouched.
3. `NoteEditorView.openEmbeddedBoard` always resolved `.whiteboard(UUID)` through `allSummaries` + `store.loadDocument(id:)` and saved the board separately on return.
4. `VeritasCanvasPaneView.swift:1335` directly calls `store.scheduleSaveDocument(document, debounce: 0.15)` after viewport pan/zoom ticks, and `VeritasCanvasPaneView` / `VeritasCanvasPaneActions` invoke `ocrIndexer.indexEntireDocument`, `syncImagesImmediately`, and `syncTypedContentImmediately`. Hosting a private board without fail-closed guards would silently write a `Notes/` file or index it into global FTS5 search!
5. `VeritasLibraryStore.collectAssetNames` recursively retains every JSON key ending in `filename` across all `Notes/*.veritas.json`. Using `AssetRef { assetFilename: String }` automatically protects nested assets inside private board payloads during `cleanUpUnusedAssets` and backup sync without modifying `cleanUpUnusedAssets` or `FilesFolderBackupManager`.

## Changes implemented

### Pure-Foundation model (`Packages/VeritasKit/Sources/DocumentModel/`)
- **`DocsPrivateBoard.swift` (new):**
  - `DocsPrivateBoard` manifest entry (`currentSchemaVersion = 1`, `id`, `title`, `schemaVersion`, `revision`, `payloadFilename`, `previewFilename`, `assetRefs: [AssetRef]`, `createdAt`, `modifiedAt`, `isSupportedSchema`, `allAssetFilenames`).
  - `DocsPrivateBoardError`: `.missingManifestEntry`, `.unsupportedSchema(Int)`, `.missingPayload`, `.corruptPayload`, `.wrongOwner`, `.staleRevision`, `.notWhiteboard`, `.libraryWriteBlocked`, `.duplicateBoardID`.
  - `DocsPrivateBoardRules`: explicit manifest-based `entry(for:in:)` / `isPrivate(id:in:)` (never guesses by title/age/folder), `validateManifest(in:)`, `makeInitialBoard(title:id:)` (sets `subjectId = nil`, `isPrivateDocBoard = true`), and `remappingCopies(in:)` (assigns fresh IDs to private boards on Doc duplication while keeping deliberate external standalone links intact and reusing immutable SHA-256 asset bytes).
- **`VeritasDocument.swift`:** Added two optional backwards-compatible `decodeIfPresent` properties:
  - `docsPrivateBoards: [DocsPrivateBoard]? = nil` (parent Doc manifest).
  - `isPrivateDocBoard: Bool? = nil` (always `nil` on Library notes; `true` strictly on private Doc-owned board payloads).
- **`VeritasLibraryStore.swift`:** Two fail-closed guards:
  - `saveDocument(_:)` throws `DocsPrivateBoardError.libraryWriteBlocked` when `document.isPrivateDocBoard == true`.
  - `scheduleSaveDocument(_:debounce:)` returns immediately when `document.isPrivateDocBoard == true`.

### App layer
- **`App/Sources/HandwritingSearch/VisionOCRIndexer.swift`:** Three 1-line guards (`guard document.isPrivateDocBoard != true else { return }`) in `indexEntireDocument`, `syncImagesImmediately`, and `syncTypedContentImmediately` so private Doc boards never leak into global FTS5 search.
- **`App/Sources/DocumentIO/PDFAndExportManager.swift`:** Extended `referencedAssetNames(in:)` and `installRestoredAssets(...)` to bundle and remap `payloadFilename`, `previewFilename`, and `assetRefs[].assetFilename` for `document.docsPrivateBoards`.
- **`App/Sources/Editor/DocsPrivateBoardStore.swift` (new):**
  - `stageNew(title:store:)` encodes a private `.whiteboard` payload, imports via `store.importDeduplicatedAssetDataOrThrow(_:fileExtension: "json")`, verifies readability, and returns a `DocsPrivateBoard` entry without touching `Notes/` or `manifest.json`.
  - `loadPayload(_:parentID:store:)` loads strictly from the manifest's `payloadFilename` in `Assets/`, enforces `isSupportedSchema` and `layoutMode == .whiteboard`, and **never** falls through to `store.loadDocument(id:)` even if a same-UUID note exists in the Library.
  - `commit(_:entry:expectedRevision:into:store:previewData:)` verifies schema, parent manifest ownership, and `expectedRevision`, writes an immutable SHA-256 payload (and optional preview PNG), collects nested `assetRefs`, increments `revision`, and returns `(updatedParent, updatedEntry)`.
  - `DocsPrivateBoardCard`: compact inline card showing title, `"Private"` badge, optional preview or `"Tap to open private whiteboard"`, and clear error states for missing payloads or future schemas (never querying Library summaries).
- **`App/Sources/Editor/TextBoardViews.swift`:** Updated `TextBoardPicker` footer copy to distinguish private creation inside the Doc from linking an existing standalone Library whiteboard. `TextBoardCard` stays unchanged.
- **`App/Sources/Editor/TextDocumentEditorView.swift`:**
  - `advancedCard(.whiteboard(target), id:)` renders `DocsPrivateBoardCard` when `DocsPrivateBoardRules.entry(for: target, in: document)` exists, otherwise renders the unchanged `TextBoardCard`.
  - `embedBoard` and `finishInsertion` (`.board`) stage a `DocsPrivateBoard` via `DocsPrivateBoardStore.stageNew(...)` and commit both the block placement and manifest entry in **one single parent Doc write** — never calling `store.saveDocument(board)` or `publishBoard(board)`. On failure, zero orphan Library note is created.
  - Choosing an existing Library whiteboard keeps its existing external link route (now also rejecting `isPrivateDocBoard == true`).
  - `saveExternalCapture` retains `publishBoard` unchanged.
- **`App/Sources/Editor/NoteEditorView.swift`:**
  - Added pane-local `privateBoards: [SplitPaneRole: PrivateBoardSession]`.
  - `openEmbeddedBoard` resolves Doc-owned boards explicitly via `DocsPrivateBoardStore.loadPayload`, focuses the existing pane if already open (single writer), and never falls through to `store.loadDocument(id:)`. Legacy/linked standalone boards keep the exact existing route.
  - `editorPaneView` hosts the **existing `VeritasCanvasPaneView`** with `privateBoard: true`, routing `onSaveDocument` strictly to the in-memory session draft (`dirty = true`) and `onDismissPrimary`/`onToggleSwitcher`/safe-area `"Return to Text"` button to `returnFromPrivateBoard(role:)`.
  - `returnFromPrivateBoard(role:)` flushes the canvas, commits via `DocsPrivateBoardStore.commit`, writes ONLY the parent Doc, clears the session, focuses the pane, and jumps back to the owning block. On failure, keeps the session open with an error toast so drawing data is never lost.

## Protected features unchanged

- Handwritten Notes, Handwritten Pages Notes, Standalone Whiteboards, `VeritasCanvasPaneView`, `VeritasCanvasPaneActions`, `InkEngine/*`, `PaperTemplateRenderer`, `PagesReaderOverlay`.
- Library listing, Subjects, Dividers, Tags, Home, Search UI, Trash, `manifest.json` format, `FilesFolderBackupManager`, `cleanUpUnusedAssets`, `DocsExport` privacy-safe whiteboard badge, and R0–R3 repairs.
- Existing `.whiteboard(UUID)` test boards and deliberate Library links remain untouched with zero migration or cleanup.

## Regression coverage added

- **`Packages/VeritasKit/Tests/VeritasKitTests/DocsPrivateBoardTests.swift` (5 methods):** manifest round-trip & legacy `nil` decode, explicit manifest ownership (no title guessing), manifest validation (duplicates / future schema / empty payload), copy ID remapping preserving external standalone links, `makeInitialBoard` isolation.
- **`Regression/iOS/DocsPrivateBoardHostedTests.swift` (7 `@MainActor` methods):** asset-only `stageNew` (zero `Notes/` file), no fallthrough to colliding same-ID Library board, stale revision / missing entry / future schema rejection, commit revision increment & nested `assetRefs`, portable `.veritas` archive bundle/remap round-trip, three same-title controls (parent deletion leaves standalone & linked boards intact), and fail-closed `saveDocument`/`scheduleSaveDocument` + `referencedAssetFilenames` retention.
- **`Regression/table_tests.py`:** Added `DocsPrivateBoard.swift` and `DocsPrivateBoardTests.swift` to the focused runner symlink list (avoiding Build 301-style omission).
- **`Regression/test_portable.py`:** Added `test_r4_private_board_isolation_requires_individual_results`.

## Unverified / remaining risks

- **Apple compilation & execution unverified:** Windows lacks Swift, XcodeGen, `xcrun`, and Xcode. All 11 R4 Swift files parsed with **0 syntax errors** via `@ast-grep/lang-swift`. Run on Mac: `python3 Regression/check.py --full`, `python3 Regression/table_tests.py -c debug`, `python3 Regression/table_tests.py -c release -Xswiftc -enable-testing` (**352** hosted methods including **7** `DocsPrivateBoardHostedTests`, **285** package methods including **5** `DocsPrivateBoardTests`).
- **Physical iPad verification unverified:** End-to-end drawing/erasing/undo inside the hosted private canvas, preview thumbnail refresh (currently `previewData` is optional; live canvas snapshot hook on return can be verified/added if desired), Split View pane isolation with unsaved ink on both sides, offline relaunch, backup/restore through real Files providers, and zero leaks across Home/All Notes/Recents/Search/Trash/Quick Open/Board Picker remain open.
- **Note on `VeritasDocument` copy path:** `DocsPrivateBoardRules.remappingCopies(in:)` is implemented and tested, while `VeritasDocument.renewIdentityForCopy()` retains its existing behavior for non-Docs callers.
- **Older app versions:** As noted in `05 Board ownership.md`, adding optional Codable fields alone cannot prevent older versions from dropping `docsPrivateBoards` on resave; test downgrade safety on disposable data only.

## Minimal consolidated iPad smoke test (R4)

1. Use three disposable controls named `"Board"`: create a standalone Library Whiteboard, link a second standalone Whiteboard in a Doc, and use **Create and Embed** inside the Doc (and inside a nested child page).
2. Confirm only the first two appear in Home, All Notes, Recents, Search, Board Picker, and Split Picker. Confirm the Doc card shows **Private**.
3. Open the private board, draw/erase/undo with normal Veritas tools, and tap **Return to Text**: confirm focus returns to the owning block, reopen offline and verify ink survives, and confirm no third note appeared anywhere.
4. Remove the linked standalone reference and trash the parent Doc: confirm both standalone Library boards remain intact and editable. Restore the parent and verify the private board returns only there.
5. Repeat beside a live handwritten note in Split View and verify zero ink/tool/save leakage.

## Rollback

Disable private board creation (`embedBoard` / `.board`) while **retaining** `DocsPrivateBoard` decoding, `DocsPrivateBoardStore.loadPayload`, and `PDFAndExportManager` asset traversal so any previously created private payloads remain readable and recoverable. Reverting the commit completely returns cleanly to R3 (`dbf690b729d1de39c59f84103966735b437e50e0`) for pre-R4 documents.
