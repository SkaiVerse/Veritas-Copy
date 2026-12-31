# Docs storage compatibility · S01

## Baseline and release rule

Reference writer 9d71ffe. Source inspection and test fixtures do not prove an old binary ran. Use disposable copies only. Compare actual old and current builds on identical data before enabling any gated writer. Keep untouched libraries byte-stable. [Planning contract](docs-planning-contract.md) §3 approves the managed Inbox and full backup protection. Other proposed data changes have independent gates.

## S01.1 · Old writer and hidden owner

| Boundary | Checked source | Consequence |
|---|---|---|
| Task data | TextBlockTask, TextBlock, VeritasDocument.CodingKeys | 9d71ffe only stores priority, scheduled, due and reminder on a task. Unknown fields disappear on synthesized encoding. Optional decoding alone cannot protect a role, recurrence rule or completion event. |
| Owner and manifest | VeritasLibraryStore.LibraryManifest, NoteCardSummary, saveManifest, scheduleSaveManifest | No durable system role. A normal summary joins the visible catalogue. A new optional manifest field disappears on an old rewrite. |
| Startup | loadManifestOrBootstrap, recoverManifestFromNotesLocked | A corrupt manifest triggers a scan of decodable Notes/*.veritas.json. A hidden ordinary Doc can reappear and be rehomed. A soft-deleted placeholder is eligible for permanent purge after 30 days. |
| Writes | loadDocument, scheduleSaveDocument, saveDocument, taskEditSnapshot, publishRestoredNotes | Ordinary reads can flush pending writes. Require revision-checked ownership and a single recoverable publication. The private-board guard is specific to boards. Never reuse it as an Inbox flag. |
| Normal library | LibraryRootView, duplicateNote, batchMoveToTrash, deleteDocumentsPermanently, runGlobalSearchAsync, VisionOCRIndexer | No system-owner filter. Naming a Doc Inbox, hiding its folder or removing one card fails identity, duplication, search and deletion guarantees. |
| Sharing | exportNoteFromLibrary, batchExportSelectedNotes, PDFAndExportManager.exportVeritasArchive | Ordinary Docs participate in user exports. An Inbox must be excluded even during batch export and explicit Subjects mirrors. |
| Full backup | FilesFolderBackupManager.prepareSingleFileCloudBackup, performSingleFileRestore, preparePortableZipBackup, prepareBackupStagingFolder, restoreFromCloudFolder | Scans and restore paths handle ordinary notes, assets, stickers, library data and versioned Collections. No independent Inbox owner, recovery log or asset root is guaranteed. Validate all full backup formats independently. |
| Cleanup | scanReferencedAssetFilenames, cleanUpUnusedAssets, deduplication, TextTaskAlerts | A separate file outside Notes cannot rely on ordinary asset reachability, pending reminders or automatic restore. Check attachments and the 48-request limit after restore. |

**Verdict**  Block new managed-owner writes in ordinary Notes, summaries, settings and task details. Do not create an empty owner. A separate store requires an explicit compatibility and backup design. Retain existing task writes and offline access.

### Reproduction

1. Run the VeritasKit DocsStorageCompatibilityTests on macOS. The frozen DTOs model only the named fields of 9d71ffe. The manifest-recovery case uses the real disposable store and an ordinary Doc named Inbox.
2. On disposable builds save a proposed new fixture, open with the oldest supported build, edit unrelated text and settings, restart and return to current. Compare role, IDs, title runs, dates and attachments. Capture whether the older binary blocks, exposes, discards or modifies the owner.
3. Repeat with a damaged manifest, missing or duplicate owner, stale writer, soft-delete expiry, edited task, denied saves and interrupted publication. Compare a full ZIP, folder and single-file restore. Preserve the pre-test library and backups.
4. Reopen ordinary Docs and both handwriting modes. Compare document bytes before interaction, rendering, Pencil input, history and exports. Keep writers disabled until the applicable case evidence exists.

See [cases](regression-tests.md) and [planning](docs-implementation.md).

## S01.2 · Collections and record pages

| Capability | Current protection | Verdict |
|---|---|---|
| Already supported records | VeritasCollection derives schema 1–6 and rejects unsupported or inconsistent versions. CollectionRecordBody owns versions 1–2. CollectionStore checks revision and identity before replacement. | Keep existing writes. Test a version 2 body with an independent child through duplicate, trash, restore and both backup representations. No upgrade of untouched records. |
| New column widths and per-view manual order | Additional keys under schema 6 can be discarded on re-encode. A future schema must be derived from real metadata, checked for nested bodies too and rejected before editing on older builds. | Keep session-only E02 behavior. Require separate schema approval and old-binary evidence before persistence. Preserve stable field and record IDs, hidden positions, filters, sort precedence and independent views. |
| Reciprocal relation fields | Existing checks cover additions in one revision. CollectionStore.save does not commit a second Collection as part of that replacement. | Keep current outgoing links. Block automatic inverse writes until both revisions, recovery and stale-target refusal are covered together. |
| Backup and restore | CollectionBackup keeps opaque single-file bytes. LibraryCollectionBackup.stage hashes provider payloads, checks replacements and can retain previously unseen opaque files for recovery. Both restorers call mergeBackupFile and issue new revisions. | Keep current formats. Preserve good local and provider predecessors on failed, future, corrupt or mismatched replacements. A fresh opaque snapshot alone cannot prove restore compatibility. |

Run the S01 Collection methods with CollectionDocsRecordTests, CollectionStoreTests, LibraryCollectionBackupTests and LibraryCollectionBackupMatrixTests. Test cloud provider interruption with the actual Files transport separately. The fixtures use temporary directories and a memory payload map.
