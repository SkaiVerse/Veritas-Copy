# Collection Record Body Migration Contract (C01.3)

## Build 342 and Collection page tools · CL-109 CL-111 CL-112 CL-113 CL-108 CL-99 CL-101 AC-15 BK-14 DI-07 DS-03 PF-30 IN-01 · 2026-12-29

Schema 6 continues to carry version 1 bodies. New bodies with nested Collections, private boards or audio use version 2. Old body readers reject them. Each record owns a temporary Collection store, including unplaced siblings and revisions. A successful write marks the session dirty even with identical parent text. Save checks the child write marker and record revision. Existing Collection backup and restore carry the complete value. A duplicate has its own namespace. No new standalone notes or global search entries.

The previous restriction on nested Collections, private whiteboards and audio is superseded. Only direct children in the private store are resolved. Preserve unplaced siblings for relation and placement recovery. Require a matching board ID, manifest, payload and referenced bytes. Validate body version, track identity and asset hashes before publication. To roll back, disable the new editor entry points first, keep the version 2 reader and asset checks, and retain pre-change backups. Never overwrite a migrated Collection using an older build.

## Owner-approved implementation · 2026-12-29 · CL-109

The owner authorized the versioned rich-body changes across shared storage, backup, restore and older-client write protection. The initial design below is retained as the pre-change inventory. The following implementation supersedes its hold.

A record with a rich body raises the containing Collection to schema 6. View-only and old plain data retain their derived schema. Body version 1 carries a record-ID-owned text document value, including text blocks, RTF, tables and media descriptors, plus its referenced SHA-256 asset bytes. The temporary editor root is disposable. It has no Library publication or global OCR owner. Opening a plain record alone does not migrate it. Save checks RTF projection and the current record before applying one Collection edit. Cancel discards the draft.

The Collection decoder checks body version, owner, block structure, projection, asset manifest and hashes before restore. The existing Collection backup copies the self-contained file. Schema 5 rejects it before writing. Shared plain editors preserve rich bodies and cannot modify their projection. Complete export renders structured lines. View export still excludes the body. Recursive placements and Library-only capture tools are excluded. Do not roll back to a schema-5 writer over migrated files. Apple, physical and provider tests remain open.

## Original design and inventory

## 1. Exhaustive `pageText` Reader & Writer Inventory

All non-Collection hits (`PDFAndExportManager.swift` PDF text, `VeritasCanvasPaneView.swift` `jumpToPageText`, `VisionOCRIndexer.swift` `pageTexts`) are excluded.

| File | Lines | Role | Must Change Before Rich Writes? |
| --- | --- | --- | --- |
| `Packages/VeritasKit/Sources/DocumentModel/CollectionModel.swift` | 110, 115, 118, 123, 132, 146, 199, 342 | Stored `pageText: String?`, explicit `CodingKeys`, `schemaVersion` derivation (`>= 3` when `pageText != nil`), `duplicate(named:)` copy | Yes — add optional versioned `docsBody`, reject unknown fields/versions on write, deep-remap internal block IDs and self-links on `duplicate` |
| `Packages/VeritasKit/Sources/DocumentModel/CollectionStore.swift` | 245–275 | `decodeBackupFile`, `mergeBackupFile`, atomic persistence & revision bump | Yes — refuse writes from writers that do not understand a record's `docsBody` schema version |
| `Packages/VeritasKit/Sources/DocumentModel/LibraryCollectionBackup.swift` | 5–77 | SHA-256 backup staging; verifies `decodeBackupFile` before replacing provider copy | Yes — include referenced owned asset blobs in backup reachability & verify no orphaned rich assets |
| `Packages/VeritasKit/Sources/DocumentModel/CollectionExport.swift` | 63 | `Scope.complete` exports `pageText`; `Scope.view` sets `includeBody = false` | Yes — keep `Scope.view` body-free; define structured/Markdown projection for `Scope.complete` |
| `Packages/VeritasKit/Sources/DocumentModel/CollectionRelations.swift` | 5 | `relationTitle` fallback uses `pageText.prefix(80)` | Keep plain projection (`pageText`) so titles stay bounded and cycle-free |
| `Packages/VeritasKit/Sources/DocumentModel/CollectionSearch.swift` | 112 | Library search index reads `pageText` | Keep indexing the synchronized plain projection; never leak hidden fields or cross-Collection payloads |
| `App/Sources/Editor/DocsCollectionGallery.swift` | 175 | `.document` preview mode renders `pageText.prefix(200)` | Keep reading plain projection (bounded, no nested object traversal) |
| `App/Sources/Editor/DocsFindRecords.swift` | 58 | Scoped Doc Find checks `pageText` only for placed Collections | Keep scoped to placed Collections and plain projection; respect visited-ID bounds |
| `App/Sources/Editor/DocsRecordDraft.swift` | 93 | `duplicate(_:in:)` copies `pageText` and `docsCoverJPEG` and remaps self-links | Yes — deep-copy `docsBody` with fresh internal block IDs and remapped internal references |
| `App/Sources/Editor/DocsRecordPage.swift` | 197, 208–209, 253 | Plain multiline editor + trailing `/cover` command | Yes — only enable shared block controls once `CollectionRecord` rich persistence, backup, and old-client gates pass |
| `App/Sources/Library/CollectionCards.swift` | 39 | Shared Library card excerpt reads `pageText.prefix(240)` | Keep reading plain projection |
| `App/Sources/Library/CollectionDraftView.swift` | 122–123 | Shared Library record `TextEditor` edits `pageText` | **Critical gate** — must treat records carrying `docsBody` as read-only (never overwrite/clear `docsBody`) |
| `App/Sources/Library/CollectionLinks.swift` | 180 | Read-only related-record inspection renders `pageText` | Keep read-only plain projection with visited-ID cycle guard (`CollectionLinkPath`) |
| `App/Sources/Editor/DocsExportSource.swift` | 175–213 | `DocsExportRows` projects saved filters + visible fields only (max 20 records, 8 fields, 160 chars) | Already excludes `pageText`; preserve exclusion for future `docsBody` |

## 2. Original storage proposal before approval

- **Ownership key:** `(collectionID: UUID, recordID: UUID)`. Records never spawn standalone Library `VeritasDocument` notes or separate undo timelines.
- **Schema bump:** Optional `docsBody: CollectionRecordBody?` introduced only under a new `schemaVersion = 6`. Touched records with `docsBody == nil` continue serializing as schema `1–5` byte-for-byte compatible with prior builds.
- **Body payload:** `{ version: Int, blocks: [TextBlock], rtfData: Data?, plainProjection: String, mediaAssets: [String], embeddedPlacements: [CollectionReference] }`.
  - All block IDs inside `blocks` must be unique (`duplicateID` rejected).
  - `mediaAssets` must use SHA-256 content-addressed names under `Assets/` (`importDeduplicatedAssetData`).
  - `plainProjection` mirrors `pageText` atomically on every committed rich save so search, Gallery `.document` previews, relation titles, and read-only views stay consistent without parsing RTF.
- **Recursion guard:** Maintain a visited `(collectionID, recordID)` set whenever resolving embedded placements or relation previews; self-links and cyclic links never expand recursively.
- **Reversible fixture conversion:** Opening an old plain record writes nothing. Converting `pageText` → `docsBody` on first rich edit must pass a round-trip check (`plainProjection == pageText`, zero dropped Unicode/newline characters) inside a disposable fixture before replacing the file atomically.
- **Asset failure protection:** If any dependent asset write (e.g., cover JPEG or embedded image) fails, abort the save before modifying the record so no half-migrated record or dangling reference persists.

## 3. Old-Client Write Policy & Rollback

1. **Decoding:** `CollectionModel` already throws `CollectionValidationError.unsupportedSchema(version)` for `version > currentSchemaVersion` and `.invalidMetadata` when `schemaVersion` disagrees with serialized fields.
2. **Backup safety:** `LibraryCollectionBackup.stage(from:replacing:publish:)` rejects replacing a readable provider backup with an unreadable local file, preserving the previous valid backup for recovery.
3. **Old-client writers:** Any writer that does not support a record's `docsBody` version (`CollectionDraftView`, older app builds) must leave the file intact and surface a read-only recovery state — never drop `docsBody` to save plain `pageText`.
4. **Rollback:** If rich persistence fails after future activation, disable new rich writes while keeping the schema-6 reader enabled. Never roll back to a schema-5 plain-text writer once schema-6 records exist.
