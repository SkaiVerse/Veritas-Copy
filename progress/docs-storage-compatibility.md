# Docs storage compatibility · S01

## Updated owner decision after Q05.1

New production formats may start fresh. Older development clients and backups need not support newly introduced features. Existing data stays intact and existing readers and tests remain where possible. Avoid implicit destructive upgrades. Protect recovered notes, current-version backups, interrupted writes and both handwriting modes. Assess each new writer on those criteria. The older downgrade requirements below describe the earlier design review.

## Baseline and release rule

Reference writer 9d71ffe. Source inspection and test fixtures do not prove an old binary ran. Use disposable copies only. Compare actual old and current builds on identical data before enabling any gated writer. Keep untouched libraries byte-stable. [Planning contract](docs-planning-contract.md) §3 approves the managed Inbox and full backup protection. Other proposed data changes have independent gates.

## S01.1 · Old writer and hidden owner

### TK-27 implementation update

Store the task-only owner inside the native library manifest with an independently journaled copy outside Notes. Restore checks IDs, task order, revision ancestry and ordinary-document collisions. Never silently combine divergent history. Ordinary saves preserve the verified latest copy. A mismatched registration or damaged copy requires recovery. Development downgrade is unsupported. Earlier review follows.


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

### CL-117 implementation update

The fresh-format decision supersedes the earlier session-only restriction below. Saved layouts now derive schema 7 only when needed. Reset removes unused metadata. Keep the existing revision guard and preserve outgoing relations. Test duplicate, restore and old-reader refusal on disposable copies.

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

## S01.3 · Tasks and reminders

### TK-28 implementation update

The approved baseline permits a new optional block event for the current checked state. Older checked rows have no known date. A development downgrade can lose the event on rewrite. No retrospective history is inferred. Verify both native restores, inline undo and task transfers before acceptance. This supersedes the earlier completion-write hold below.


| Proposal | Writer decision | Release evidence required |
|---|---|---|
| 1 · Managed Inbox | Approved design, persistence blocked by S01.1. No registration in ordinary manifest or activity inferred from a name. | Stable owner registration bound to the library, missing-owner recovery, duplicate and foreign-owner rejection, history and asset protection in every transport. |
| 9 · Image and smart-link tasks | Keep existing ordinary Doc attachments. Block new attachment ownership in task metadata. | Immutable shared assets, original placement, cross-owner move rollback, cleanup and restore. |
| 10 · Task pages and previews | Read existing titles and ancestry. Block new task page or description storage. | Rich source bytes, nested ownership and deep links through duplicate, interrupted move and recovery. |
| 15 · Recurrence | Block new series fields and scheduling. | Distinct occurrence identity and exactly one successor after retry, DST, month end, reopening, undo and restored copies. |
| 16 · Cancellation | Block a new terminal state. Never convert cancellation to a checked marker. | Independent state, reopening, old display, search, alert reconciliation and history. |
| 17 · Dated Logbook | Keep the scheduled-day and all-completed destinations. Block inferred and new timestamps. | Durable event identity, actual time, undo, unknown legacy dates and stable identity across moves and archive merges. |
| 20 · Reminders on any block | Keep the task-only alert projection. Block new reminder payloads on unrelated blocks. | Persistent block identity, split, merge, move, removal and notification routing. |
| 21 · Standalone reminders | Block unowned reminders. | Explicit recoverable owner, alert policy, backup, duplicate handling and local permission denial. |

Current task support uses TextTaskRow.checkedRows, TextTaskDraft and DocsTaskWorkspace for existing checklist metadata. TextBlockReminder derives addresses from stable block IDs and whole-second dates. TextTaskAlerts reconciles after publication. Verify the 48-slot queue without requesting authorization in a fixture. Pending, missing, duplicated and trashed sources must fail before publishing. Re-run RestorePublicationTests for interruption at each marker boundary.

A separate planning store would need its own library identity, version ceiling, selection of authoritative copies, conflict log, inventory of referenced assets and joint publication with dependent Doc edits. A separate file alone cannot guarantee backup coverage or prevent an old client from deleting assets. No such store or migration is enabled here.

## S01.4 · Remaining conditional capabilities

These are storage dispositions for the 32 conditional comparisons. They do not substitute for implementation, approval of new features, licenses, entitlements or test results. “Existing” means the current on-disk types can be used for the named operation once verified. “Blocked” identifies a missing boundary. Keep providers off until separately authorized.

| Comparison | Storage decision | Boundary and acceptance evidence |
|---|---|---|
| 24 · Apple Reminders import | Blocked | No import identity ledger. Require opt-in reads, list and item identity, revocation, cancellation and idempotent second import. |
| 32 · External calendar events | Blocked | No provider or permission integration. Require per-source scope, revoked access, all-day time zone handling and zero implicit notes. |
| 33 · Event Notes | Blocked | No occurrence identity survives moves or deletion. Prove detached occurrence recovery and no silent duplicate note. |
| 37 · Date-range export | Existing read only | Filter civil days, preserve distinct restored owners and missing days, test leap day and DST without generating files for empty dates. |
| 48 · Advanced search syntax | Existing read only | No new FTS fields or saved queries. Validate bounded work, cancellation, literal fallback, exact occurrence and private-board destinations. |
| 54 · Maps | Blocked | No external provider or cached coordinates by default. Preserve ordinary links and inspect offline export and privacy. |
| 65 · Merge paragraphs | Existing for supported rich paragraphs | Gate unsupported children, anchors, structural and task boundaries before edits. Verify full attributed runs, links, selection, undo and reopen. |
| 66 · Cross-Doc movement | Existing rich paragraphs only. Block new structures. | S02.28–33 use the current two-owner recovery journal, destination first. BM-24 requires interruption, retry, restore, reference and stale-edit checks. Source Undo restores a copy. Exclude tasks, attachments, structures, open peers and record drafts. |
| 69 · Prose scripts | Blocked pending RTF proof | Test mixed baselines through TextBlockRTF, copy, reopening, PDF and unsupported export. No permanent custom keys without old-reader proof. |
| 71 · Emoji shorthand | Existing plain text | Require explicit choice. Exclude marked text, URLs, code and formula contents. Check grapheme boundaries and chronological undo. |
| 110 · Reciprocal external relations | Blocked | See S01.2. Validate both identities, stale edits, trash, move and restore together. |
| 130 · Live diagrams | Existing source only | No new renderer dependency or stored preview. Bound offline rendering, reject external references, retain invalid source and test export. |
| 131 · Inline mathematics | Blocked for new inline representation | Require stable source ranges alongside emoji and links, copy and editing, accessible fallback and source-preserving RTF. |
| 132 · Block equations | Existing source only | Preserve exact equation text and style. Bound invalid or oversized matrices and verify readable fallback on older builds. |
| 134 · TextBundle | Blocked pending importer approval | Stage validated paths, collision handling, supported attachments and content-addressed files before publishing. Abort on missing required bytes. |
| 136 · Guided migration | Blocked | Require independent readback, item counts, explicit destination, cancellation before publication and rollback without touching originals. |
| 137 · Word export | Existing read only | No document schema change. Require independent package validation and external viewer evidence for page breaks, tables, links and image IDs. |
| 140 · Collection files and frontmatter | Existing read only | Derive from revision-pinned public records. Preserve stable filenames, escaping, multiline values and verified attachments. Exclude private drafts. |
| 144 · Folder export | Existing read only | IT-16 uses taskEditSnapshot and readExportDocument for closed Docs. Require matching catalogue and note hashes at delivery without flushing pending saves. Keep Subjects mirrors opt-in. Test duplicate filenames, selected hierarchy, privacy exclusions and cancelled staging. |
| 146 · Share extension | Blocked | No new app groups or incoming queue without deployment approval and cold-start, repeated delivery and cancellation proof. |
| 147 · Safari clipping | Blocked | No extension or external fetch. Require independent target approval, resource validation, offline fallback and source review. |
| 150 · Public commands | Blocked | Internal day links remain local. Do not register new public routes or silent mutations. Require explicit allowlist, validation and owner confirmation. |
| 154 · Durable history | Blocked | Session undo is separate. Require versioned retention, asset reachability, space limits, recovery to a disposable copy and backup coverage. |
| 156 · Storage reporting | Existing read only | Count physical content-addressed assets once and show logical references separately. No migration, cleanup or automatic deletion. |

Additional preference boundaries. Keep Tasks pins in scene state until cross-window persistence is approved and covered. Day return and display filters are presentation only. Preserve defaults for existing Documents, Photos, Code, Formula, Collection and handwriting data. A proposed new export cannot modify the source as a side effect.
