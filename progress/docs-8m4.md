# Docs 8M.4 · Media, files, rich links and markup

Base `0cb5c9054f3ce0ceab82a8a7d115c326b0c08b53` on `codex/craft-tables`. Permanent cases: `DS-15`, `DI-12` (alongside `DI-03`, `DI-07`, `DS-06`, `BL-05`, `DT-07`, `IT-03` through `IT-06`).

All new UI and interactions are strictly scoped to **modern Docs (`!classicToolbars`)**. Classic toolbars, Whiteboard, Infinite Canvas, Pages Notes, Single Page Notes, PDF reader, global PencilKit/Metal ink, canvas tables, mind maps, Library, and standalone Collections remain untouched. All new model fields are optional and default to `nil` (`decodeIfPresent`), keeping older `.veritas.json` notes and `.veritasbackup` archives 100% compatible.

## Craft reference video evidence

Keyframes were extracted locally outside Git and inspected directly:

| Clip | Inspected times | Observed Craft behavior | Veritas 8M.4 implementation |
|---|---|---|---|
| **V12** (69338) | 0:17, 0:36, 0:44, 0:52, 1:02 | Attachments sidebar groups Media and Files (`Note.pdf`, `PDF Document`, `953.0 KB`). Compact file row opens full preview and returns to the same block. | Added `DocsFileAttachmentCard`, native `DocsQuickLookSheet` preview, and `.file` + `.link` card indexing in `DocsInspectorModel` / `Find in Page`. |
| **V13** (69399) | 0:04, 0:12, 0:28, 0:33 | File card renders cleanly alongside images and rules without losing asset identity. | Preserved immutable SHA-256 `assetFilename` deduplication via `store.importDeduplicatedAssetDataOrThrow`. |
| **V37** (77713) | 0:21, 0:31, 0:45, 1:14 | Full-screen photo markup overlay over the original photo with PencilKit tools, undo/redo, cancel (`×`), and save (`✓`). Annotated drawing renders cleanly over the image in the Doc. | Added `DocsImageMarkupSheet` (`PKCanvasView` + `PKToolPicker` in image coordinates) and `DocsImageMarkupOverlay`. Original image asset stays immutable; drawing stores separately as deduplicated `markupFilename` (`.pkdrawing`). |
| **V38** (77816) | 0:11, 0:21, 0:43 | Image toolbar exposes side-by-side `Image Fit` (`Fit` / `Fill`) and `Image Size` (`Auto` / `Large`). Compact file rows display thumbnail, filename, type, and size. | Added `DocsImageStylePopover` (`Fit`/`Fill`, `Auto`/`Large`, `Markup`, `Caption`) in modern Docs `photoActions`. Classic `photoActions` stays unchanged. |
| **V44** (78556) | 0:12, 0:24, 0:42 | Attaching a file (`Page 1.docx`, `275.0 KB`) keeps the original immutable and distinct from importing contents; oversized files show a truthful error. | Added `Attach File` (`.fileImporter`) in modern Docs overflow menu with `DocsMediaValidation.validateAttachmentSize` (250 MB truthful local safety cap, zero fake paywall). |
| **V45** (78712) | 0:07, 0:21, 0:26, 0:35 | Rich URL cards offer `Small`, `Regular`, and `Card` layouts, plus `Turn into Text Link`, `Reload Link Info`, `Copy`, and `Remove`. | Added `DocsRichLinkCardView`, `DocsLinkStylePicker`, `Convert to Card` action on `tappedLinkBanner`, and explicit-only `DocsMetadataFetcher` (never auto-fetches; 8s timeout, 256 KB cap, discards stale responses after note switch or card removal). |
| **V47** (78944) | 0:11, 0:17, 0:24 | `More >` capture menu separates File, Scan, Live Text, Gallery, and Camera. | Kept existing capture providers intact while cleanly separating `Attach File` from content import/conversion. |

## Files created and modified

- **New model:** [DocsMediaAndLinks.swift](../Packages/VeritasKit/Sources/DocumentModel/DocsMediaAndLinks.swift) — `DocsImageFit`, `DocsImageSize`, `DocsLinkDisplayStyle`, `DocsFileAttachment`, `DocsRichLinkCard`, and `DocsMediaValidation` (pure Foundation; URL validation, 250 MB local safety cap, HTML `og:title`/`og:description`/`<title>` extraction).
- **Modified model:** [VeritasDocument.swift](../Packages/VeritasKit/Sources/DocumentModel/VeritasDocument.swift) — optional default-`nil` `displayFit`, `displaySize`, `markupFilename`, `caption` on `VeritasImageObject`; optional default-`nil` `docsFiles` and `docsLinkCards` on `VeritasDocument`. Verified `VeritasLibraryStore.collectAssetNames` automatically preserves every key ending in `filename` (`assetFilename`, `markupFilename`, `thumbnailFilename`).
- **New UI:** [DocsMediaAndLinks.swift](../App/Sources/Editor/DocsMediaAndLinks.swift) — `DocsMetadataFetcher`, `DocsImageStylePopover`, `DocsImageMarkupOverlay`, `DocsImageMarkupSheet`, `DocsFileAttachmentCard`, `DocsQuickLookSheet`, `DocsRichLinkCardView`, and `DocsLinkStylePicker`.
- **Modified:** [DocsInspectorModel.swift](../App/Sources/Editor/DocsInspectorModel.swift) — added `.file` kind and indexed `document.docsFiles` and `document.docsLinkCards` for Attachments tab and `Find in Page`.
- **Modified:** [TextDocumentEditorView.swift](../App/Sources/Editor/TextDocumentEditorView.swift) — wired strictly under `!classicToolbars`: image `Fit`/`Fill` & `Auto`/`Large`, markup overlay/sheet, caption editor, `docsMediaSection`, `Attach File` importer using throwing `importDeduplicatedAssetDataOrThrow`, `QuickLook` preview, `Convert to Card` in `tappedLinkBanner`, and stale-fetch-guarded `reloadLinkCardMetadata`.
- **New package tests:** [DocsMediaAndLinksTests.swift](../Packages/VeritasKit/Tests/VeritasKitTests/DocsMediaAndLinksTests.swift) — 5 tests covering legacy decoding, metadata round-trip, file formatting/size cap, URL/HTML validation, offline defaults, and document round-trip.
- **New hosted tests:** [DocsMediaAndLinksTests.swift](../Regression/iOS/DocsMediaAndLinksTests.swift) — 3 tests covering Inspector `.file`/`.link` indexing & Find, non-destructive markup identity separation, and malformed HTML handling.
- **Updated catalogue:** [regression-tests.md](regression-tests.md) and [check.py](../Regression/check.py) — registered `DS-15` and `DI-12` (total catalogue: `483`).

## Verification

- **Windows Python 3.15:** `python3 Regression/check.py` (portable tests, `483` catalogue entries, diff whitespace, handover gate) and `verify_8m4.py` (balanced delimiters including raw strings, zero mixed `.frame()`, zero `.obsidian`, zero `async inout`, zero `debugDescription`, zero `TextBlockIndex.offsets(`, zero invalid `TextBlock(` args, zero `try` on non-throwing `importDeduplicatedAssetData`, exhaustive `DocsInspectorAttachmentItem.Kind` check). Hosted inventory: `217` test methods across `36` files.
- **Unverified (Apple/device):** Swift compilation, `swift test --package-path Packages/VeritasKit` (Debug/Release), XcodeGen, hosted iPad simulator Debug/Release, and physical iPad verification against V12, V13, V37, V38, V44, V45, V47 (including PencilKit markup rendering & coordinate alignment across resize/rotation, QuickLook preview return, provider denial/eviction, offline link reload error, and backup/restore of `.pkdrawing` and attached files).

## Known limitations & follow-up

- Markup overlay uses a display-only `PKDrawing.image(from:scale:)` render scaled to fit the image frame; exact vector alignment on arbitrarily cropped `.fill` photos and Docs PDF export compositing of `markupFilename` are tracked for `8M.5` / post-Phase-8 retrospective parity review.
- Comments/reactions seen in `V38` remain deferred to `8M.7` explicit scope decisions.
- Automatic background link fetching and remote stock image search remain intentionally disabled for privacy/offline-first design.

## Rollback

Revert only the Phase 8M.4 commit on `codex/craft-tables`. All new model fields are optional (`decodeIfPresent`), so older notes decode cleanly and unreferenced assets remain preserved until manual cleanup.

## Build 301 repair

CircleCI build 301 step 105 passed all **262/262 `VeritasKit` package tests** (0 failures in `0.820s`, including all 5 new `DocsMediaAndLinksTests` and all `TextPageStyleTests`). The focused runner `Regression/table_tests.py` failed because its explicit `Sources/DocumentModel` symlink list omitted `DocsMediaAndLinks.swift`.

- Added `DocsMediaAndLinks.swift` to `Sources/DocumentModel` and `DocsMediaAndLinksTests.swift` to `Tests/VeritasKitTests` in [table_tests.py](../Regression/table_tests.py).
- Rollback: revert only this repair commit to restore the missing symlink error in `table_tests.py`.
