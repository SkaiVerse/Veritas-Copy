# Q8 · Docs exports, recovery and iPad integration

## Boundaries and rollback

Base 2b6bd55 on codex/craft-tables. Local only. Preserve Q7 block ownership, captions and paired photos, Q6 identity and Q5 civil dates. No Library, standalone Collection, handwritten editor, shared persistence, backup, permission or extension changes. OQ-07 is a design gate. Keep Word output unsupported. Roll back only this commit to restore the previous sheet and planner. No stored migration or user asset cleanup is required.

| Baseline and dependencies | Q8 work |
|---|---|
| AC-10, DS-12, IT-05 through IT-07, DT-20 through DT-23. 8P.5 PDF scope, hard breaks and XYZ links. Builds 322 and 323 exposed glyph clipping and PDFKit text extraction line splits. | IT-08. Fail closed when a child is missing. Preserve point drawing, normalized sentinel checks, card destinations, return coordinates and explicit full backup confirmation. |
| CL-70, CL-103, CL-107. Saved filters, field order and shared records. Existing sheet labels a placeholder with an ID. | IT-09. Opt in per scope. Use a frozen, bounded saved view. Show omissions, missing views and retry. No unselected records. |
| BM-16, BM-17, AC-13, BK-01. Captioned photos, paragraph media, private boards and TextBundle v2. | IT-10. Compare scoped ordering, links, rich runs, relative assets, missing files, PNG and print. Preserve cancellation and file safety. |
| BK-12, KA-07, IX-18, PF-30. Session Undo, backups, Split and offline deployment. | BK-13 and KA-08. Model local history failure paths without persistence and audit integration constraints. Keep Apple and iPad verification open. |

## Q8-01 | Export from the current pane

Start in Docs with Export & Preview or the block selection Export command. [TextDocumentEditorView](../App/Sources/Editor/TextDocumentEditorView.swift) captures the current note identity, text snapshot, route and selection before focus changes. [DocsExportSource](../App/Sources/Editor/DocsExportSource.swift) validates the tree and intersects text ranges with visible paragraphs. Selected blocks can include their visible attachments. An explicitly selected object does not grant access to surrounding text. Selecting a page card never requests its subtree. If the selection or page is no longer valid, reselect it. The sheet closes on note replacement.

[DocsExportPlan](../Packages/VeritasKit/Sources/DocumentModel/DocsExport.swift) emits parent content and cards in place, then child sections with their own content, recursively. A child export excludes its parent and siblings. Include Subpages starts on for whole Docs and pages. Switch it off for root alone or child alone. This removes nested cards, their content and unowned media. Unowned items are eligible only in a complete export. Hard breaks and the separate new-page-per-subpage option apply to print layout. Editable full-note backup remains a separately confirmed action and always includes all pages.

[DocsExportSheet](../App/Sources/Editor/DocsExportSheet.swift) starts with previews off. No Collection loads are needed until opt-in. Changing scope or subpage inclusion revokes consent. A saved change notification for a referenced Collection clears the preview. Refresh starts a new request. Late results cannot replace the new request. Copy, print and share wait for resolution. Loads group by Collection then saved view, limited to in-scope placements. Review saved filters before export. A temporary search is ignored, so a preview can show more than the search result.

Saved sort, grouping, visible fields and hidden Kanban lanes apply. Repeated group membership counts once. The proposed presentation limits are 20 records, eight fields and 160 characters per value. Read the displayed totals and shortening notice. Relations show counts. No record bodies, covers, hidden columns, summaries or internal identifiers are requested for display. Missing, deleted, invalid or fieldless views produce a visible unavailable message. Use Refresh Saved Views after repair. This is a bounded preview, not a full database transfer.

### Reference and output checks

The supplied Craft Handbook PDF has 50 A4 pages of approximately 595 by 842 points. Inspection found 131 URI actions and 46 internal XYZ destinations. Page 1 cards point to pages 4, 8, 11 and 15, including targets partway down a page. Page 4 has a return to page 1. The reader warned about two cross-reference entries. Pages 1, 4 and 5 rendered for inspection. This supports checking targets, reading order and returns independently of physical page count. The Handbook is a structural reference. Veritas uses labeled cards and does not reproduce all thumbnails. No private PDF, page images or logs in Git.

[DocsExportPayload](../App/Sources/Editor/DocsExportPayload.swift) feeds output actions from one scoped list. The following describes the source paths to verify on Apple hardware.

| Output | Expected result | Limit or follow-up |
|---|---|---|
| PDF and Print | Point-drawn text, portable bold, italic, strike and underline where text matches, hard breaks, card and back destinations, validated URL cards, grids, photos, captions, sketches and filtered rows. Print uses the same PDF route. | Check wide grids, long captions, page breaks and clipped glyphs. Files are badges. Linked boards stay labels. PDF import creates a Pages note, with no round trip to editable Docs blocks. |
| PNG | Rasterized print pages, including markup and consecutive same-group photo pairs. Fixed aspect uses page one. Fit Document stacks pages up to 10,000 points and warns on truncation. | Compare portrait and landscape paper, cropping, memory and contrast. No interactive links. |
| Markdown and HTML | Tables, child headings and ordinal card and return links. Optional Markdown frontmatter limits dates to whole Docs. HTML escapes content. | Inline styles flatten. Markdown readers may strip anchors. Media use labels. Test in an offline reader. |
| Plain text and RTF | Ordered text, badges and readable grid values. RTF preserves basic matched emphasis. | Reimport TXT and RTF on disposable fixtures. Check content and emphasis without expecting stable block identities. |
| TextBundle v2 | [Asset writer](../App/Sources/Editor/DocsExportAssets.swift) builds info.json, text.md and ordinal relative links under assets. Files retain original bytes. Photos use the existing 2048 px path with markup flattened. Sketches render to PNG. | Inspect file contents and metadata before sharing. A missing required asset aborts staging. Verify after moving the folder. Markdown, HTML and TextBundle reimport are unverified. |
| Word | Existing DOCX import remains separate. No writer. | OQ-07 requires an independent decision before adding a writer. |

### Acceptance procedure

1. Create a disposable root with a hard break and siblings A and B. Add A1 inside A, two emphasized runs, mixed media with captions, a link, a sketch, a page cell, a board link and a Collection with two placements. Put FORBIDDEN-B in B's text, asset names and a record. Hide one field and one board lane. Filter out a row. Put distinct sentinels in record bodies and relationship targets.
2. Check root, root only, A, A only, text range, block and single object. Use whole Doc as positive control. Compare every output, filenames, HTML source, PDF text and annotations, and bundle file list and bytes. No B sentinel outside its scope. No private record content anywhere. No parent cover in A or selection. Disable title, toggle dark mode and rotate. Check stale selection, duplicate names, missing view, offline retry and changing scope while loading.
3. Exercise zero, one and 21 records, nine fields, a long value, multi-group membership, hidden lanes and two saved views. Compare displayed counts and visible order against saved filters. Confirm no reads before opt-in, no stale result after refresh and no share file from cancelling before export. Check full backup confirmation independently.
4. Compare A4 output in PDFKit and a second reader. Follow each card to the correct line and return to that card. Check same-sheet destinations, hard breaks, fresh-page preference, print preview and long text. Inspect actual glyphs as well as normalized extracted strings per builds 322 and 323. Verify marked photos never substitute a bare original if ink is missing. Test a missing file and an unsafe path. Check large assets, external reimport and restart offline on test data only.
5. Run [planner tests](../Packages/VeritasKit/Tests/VeritasKitTests/DocsExportTests.swift), [hosted export tests](../Regression/iOS/DocsScopedExportTests.swift), prior PDF and backup regressions and the full [execution guide](../Regression/README.md). Repeat in both Split roles. Capture build SHA, viewport, timings, memory, first mismatch, failing fixture and reader version. Keep release acceptance open.

## Q8-02 | OQ-07 recovery proposal only

Session Undo remains chronological. Existing backups remain the durable transfer mechanism. No new history storage, cleanup, backup format or restore command ships here.

- Proposed default off. When enabled, checkpoint changed Docs only after a durable save at session close or an explicit checkpoint. Skip unchanged revisions and gesture ticks. Start with up to 20 revisions per Doc for 30 days, 64 MiB per Doc and 512 MiB total. Charge referenced history-only bytes once globally and once per referencing Doc for per-Doc admission. Ask for approval before adopting these limits.
- Store a revision ID, parent revision, schema, timestamp, ordered tree, rich body, internal link map and asset digests. References to live Collections and boards stay references. Never snapshot their private contents. Use content-addressed retention with separate history references. Keep files reachable from any live note, backup operation, trash, active writer or retained revision. With uncertain reachability, pause cleanup and report it.
- Read-only preview shows date, differences, deleted descendants, scope, linked objects, missing assets and estimated cost. Restore as Copy creates a new Doc with fresh identities, remaps internal links including page cells, and preserves external targets without editing them. Recover deleted children into that copy. Never resurrect trashed notes automatically.
- Validate revision, schema, hashes and space before staging. Serialize revalidation and publication with the document writer. A changed draft requires another review. A collision, missing asset, low space or interruption leaves the new copy unpublished. Journal staging and index changes. On restart reconcile verified commits and discard only provably abandoned staging. Expire oldest history first under the agreed policy. If still over budget, skip capture and explain. Never remove the live draft.
- [Four disposable simulations](../Regression/test_docs_history.py) exercise separate identity and shared assets, stale writer and destination collision, missing or corrupt bytes, interruption, insufficient budget and non-Docs rejection. Temporary hard-link publication models no-replace behavior. These tests do not prove production concurrency, cleanup, backup restore or iPad filesystem guarantees. Separate approval and failure injection are required before any store or backup change.

## Q8-03 | Offline iPad audit

Source evidence comes from [targets](../project.yml), [app entry](../App/VeritasApp.swift), [import bridge](../App/Sources/DocumentIO/TextAndEbookImportManager.swift), the app plist and entitlements, DocsCalendarView, DocsCollectionBoard and the export sheet. No new provider, permission, transfer, extension, dependency or install.

| Area | Evidence and remaining check |
|---|---|
| Touch, Pencil, pointer, keyboard and accessibility | Native Doc and system controls. Verify visible focus, keyboard traversal, hover, drag cancellation, VoiceOver labels, Dynamic Type and reduced motion in single, dual Doc and mixed Split. Compare protected editors and Library before and after. |
| Drag and drop | Local Collection lane and field drags do not establish support for inbound and outbound system drops. Test text, files and images both ways with Files and a second app. Check rejected types and read-only destinations. |
| Stage Manager and windows | Full screen is optional. Multiple scenes and WindowGroup are declared. Resize through compact and regular layouts. Verify per-window selection, independent drafts, conflicting edits, relaunch and share-sheet ownership before claiming support. |
| File links and Share Sheet | onOpenURL handles file intake. Declared note and PDF types and outbound activity sharing are present. No registered custom URL scheme or inbound Share extension found. Test Files access, cancellation and unavailable providers offline. |
| Shortcuts and widgets | App and hosted test targets only. No App Intent or widget target found. Empty entitlements do not establish App Group access. Keep inactive pending separate scope and signing review. |
| Calendar and Reminders | Existing local planning is independent of EventKit. No store integration or usage descriptions found. Do not request access. Test local dates, offline restart and denial-safe operation without external data. |

No hosted publishing, collaboration, cloud history, AI, remote accounts or stock search. Optional table research is outside Q8. Q9 integrated acceptance remains a separate phase.
