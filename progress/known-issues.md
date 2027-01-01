# Veritas known issues

## CircleCI CL-119 TB-18 IX-16 · 2027-01-01

A green CircleCI step hid a branch condition. Builds 359 through 363 on codex/integration-80 did not run Release VeritasKit or isolated TableChecks. Confirm actual log markers and test totals on the next run.

## Build 362 IX-16 CL-120 CL-119 · 2027-01-01

The Library compiled. Debug ran 926 hosted methods with 923 passing. Two navigation fixtures confused stored outline folds with active ancestors revealed by DocsPageRoute. A nested dismissal consumed the outer record suspension before checking its ID. Match the presenter and record before clearing focus. Check nested records even with the same title field. Model the explicit reset used by leave before moving drafts. Test live ancestor expansion independently of retained fold memory, sibling folds and history. Native retest pending.

## Build 361 WD-18 IX-16 DS-26 · 2027-01-01

The Library body exceeded the Swift type-checking limit at the search task after planning detail integration. Split the existing modifier chain into separately typed sections and computed the search identifier independently. Preserve the same modifier order, compact route, lifecycle, search cancellation and thumbnail refresh. Native retest pending.

## Build 360 CL-114 CL-119 BM-25 · 2027-01-01

Xcode could not resolve the Gallery preview chain with a stray clipping modifier. The Table landing modifier also referenced a palette outside its scope. Extracted the Gallery lift preview, compared complete drag identities and passed the table accent to the landing modifier. Kept session, revision, group, read-only, menu and cancellation behavior. Native retest pending.

## Build 359 IX-16 CL-119 · 2027-01-01

The duplicate-title pane test assigned three entries through a constant DocsNavigationCache value. The struct requires a mutable binding for its subscript. Made only the fixture mutable and added a declaration check alongside the existing history assertions. Native retest pending.

## Build 358 CL-119 · 2027-01-01

Build 358 on f8db3a7d stopped in VeritasKit Debug with three assertions across two new CL-119 tests. Both grouped reset projections returned 1,3,5,7,2,4,6. A backup containing two fixtures restored both. The tests assumed ungrouped order and one file. Local corrections retain all records, verify both groups against their original views and load the independent control after restore. Apple rerun outstanding.

## Docs CL-119 CL-120 AC-21 DS-27 · 2027-01-01

CL-119 reopened during integration. The save callback had landed in both Table calls beside duplicate rowOrder arguments. Guard each constructor independently. AC-21 must match the end of the UIKit deletion range to a collapsed caret. Comparing ranges directly missed Backspace. Verify adjacent break accessibility overlap and owner selection. CL-120 field focus with Pencil, DS-27 preview fit, DS-26 palette, BM-25 swipe and DI-23 placement still need Apple evidence. Preserve fractional bottom handling from 357.

## Docs DS-26 BM-25 DI-23 WD-18 · 2027-01-01

Device reports showed a blank selection band, clipped slash lists, missing Doc style in thumbnails and sheet-based planning navigation. Test touch arbitration, empty board composition, explicit ink, stale thumbnails, filters and compact return on iPad. Source changes alone do not close these cases.

CL-118 CL-119. Verify direct checkbox writes, scroll contrast and stale edits. Gallery currently uses the saved-view order. Shared order and the connected lock across Table and Kanban remain open pending D15. Nested record chrome and page break proposals also remain open.


## Docs WD-15 TK-22 · 2027-01-01

Splitting only on LF could include nested page text in the calendar or drop later root paragraphs. Added a hosted test with a soft break inside the child, empty child row, emoji and following root. Portable coverage also checks the two task date control paths.

## Docs TK-19 TK-22 · 2027-01-01

Date-only fields inherited the sheet opening time. Schedules should use local noon and deadlines the last second of the chosen day. New hosted coverage checks both US DST transitions.

## Docs BL-13 BL-14 DS-04 DS-17 TK-20 · 2027-01-01

Whitespace-only overrides could hide titles. Swatches and layout changes are source-checked only. Confirm the right fallback, sufficient height and legible default star on the device. No change to stored titles, assets, defaults or ink.

## Docs DI-12 DI-16 · 2027-01-01

Matching a URL after suspension allowed a replacement to inherit an earlier playback result. The hosted test swaps same-sized files during the actual decision path and checks retry, an in-place edit and damaged addressed data. Verify latency on maximum-size clips and background return. A probe does not watch for future filesystem changes.

## Docs IT-14 IT-08 · 2027-01-01

JSON encoding alone could leave YAML separators and control characters in scoped metadata. Metadata escaping alone left DEL in the visible heading. Verify output using the new hosted suite. DeepSeek packet integrity checked against Git. Its separate same-path playback identity question remains outside this change.

## Docs AC-13 AC-17 DI-20 · 2027-01-01

The store can return an existing damaged file. No change to storage or recording semantics. The new hosted tests have not run on Apple.

## Docs AC-10 AC-11 DS-19 · 2027-01-01

Test the actual Docs container with the same 88 pt exclusion, original owner and suffix assertions, plus removal returning text to the original line. Portable checks only verify wiring. Build 356 predates this fix. Five failing methods across 17 assertions remain unverified after local changes.

## Docs DI-06 AC-07 CL-112 CL-96 CL-104 CL-108 · 2027-01-01

The old whiteboard checks expected visible text in candidate, live body and reopened RTF. Both commands must leave an empty anchored line and an identified board. Two sizing checks still used a 36 pt row. Keep the Kanban, empty-state, footer and cap checks. AC-10 still fails independently.

## Docs DI-03 DS-15 DS-24 ST-07 · 2027-01-01

An existing destination can be damaged even if the importer returns a filename. The prior write check alone missed this case. A failed comparison must leave the old document and asset untouched. Existing private board corruption tests cover the common importer. New portable coverage checks all seven publication sites.

## Docs DS-02 BM-09 DS-21 · 2027-01-01

The prior heading scope test checked range computation only. The common formatting epilogue selected the entire heading and risked replacing it on the next typed character. Physical keyboard and undo behavior remain unverified.

## Docs AC-10 AC-11 CL-96 CL-104 CL-108 · 2027-01-01

CircleCI 355 at 931cdf6a passed portable, package and table checks. Both suffixes in DocsBreakR6Tests placed the next line at 40.57421875 instead of 129 or later. Rounding to 41 left its origin outside the exclusion. The simulator then stopped producing output for 10 minutes after direct Collection publication and repeated Optional<CGFloat> updates. The old 36-point estimate disagreed with 42-point rows and fed lazy measurements back to the parent. No stack was captured. The timeout cause is unconfirmed. No IPA.

## Docs BM-14 BM-16 DI-07 AC-01 AC-02 AC-16 AC-18 KA-06 · 2027-01-01

A late picker completion could outlive its sheet. A duplicate ID with a different caption still passed the first uniqueness guard. New coverage counts IDs independently. The picker hook affects ordered batches only. Verify UIKit teardown and physical cancellation.

## Docs BM-03 BM-04 BM-18 AC-10 KA-06 · 2027-01-01

The previous highlight united the blank line with a rectangle at the exclusion top. A hold also used its latest point alone, so short drift across a boundary could select the next row. Device delivery remains open.

## Docs CL-112 AC-07 BK-14 ST-07 · Build 354 · 2027-01-01

Build 354 stopped at DocsPrivateBoardStore.swift line 177 during simulator compilation. A String? went to verifyAssetData requiring String. The earlier portable ordering check missed that mismatch. Local correction requires an Apple rerun, corrupt and valid preview tests, and nested board reopen on iPad.

## Docs AC-10 AC-11 AC-12 DS-02 DS-18 · 2027-01-01

Build 353 moved preceding content below the break and displayed a cover outside Pages. The old glyph-only bottom can intersect its own line. Test on hardware before accepting. Create Image uses offline illustrations.

## Docs DS-02 DS-21 BM-18 BL-07 · 2027-01-01

Build 353 More appeared inert and heading traits could affect only subsequent typing. Reference body and larger heading highlight heights are about 29 and 38 points at assumed 2x. Other role metrics are estimates pending physical matching.

## Docs BM-10 BL-07 AC-07 CL-112 · 2027-01-01

Build 353 could not focus below Sketch or Whiteboard. Check real Pencil return, incoming focus and keyboard behavior. Do not remove legacy text that could have been edited by the user.

## Docs BM-03 BM-04 BM-12 BM-18 BM-19 KA-06 · 2027-01-01

Reopened following physical Build 353 failure. Prior geometry and threshold tests did not establish recognizer delivery. Check release motion and actual touch arbitration against Craft before closing.

## Docs DT-20 DT-21 CL-101 DS-16 · 2027-01-01

Device reference shows Veritas missing the record contents icon. Verify content-only pages, gutter alignment and touch targets. Clipboard restoration must not silently create links.

## Docs CL-101 CL-105 AC-07 DT-02 KA-10 CL-104 TK-08 WD-04 IX-11 IT-08 · 2027-01-01

Windows integration initially caught a stale literal-only worker density assertion. Match the localized buttons with identical icons, modes and copy action. Native translation and device checks remain open.

## Docs KA-10 DT-02 DT-03 DT-17 · 2027-01-01

Draft translations need native review. Additional helper-driven inspector labels and dynamic format strings remain outside this batch. Check clipping on narrow panes.

## Docs KA-10 DT-02 DT-03 DT-17 · 2027-01-01

Batch 06 table control localization (79 wrapped sites, 59 new `App/Docs.xcstrings` draft keys, `166 → 225`) passes Windows portable validation only. Swift compilation, hosted XCTests, VoiceOver readouts, RTL layout, narrow Split View wrapping, Classic/Daily preservation, and native-speaker review of all 59 draft translations across the 12 non-English locales remain **Unverified**. `Select Range` and `Copy Cells` in `DocsTableBar.swift` remain unwrapped due to `test_portable.py` pins (paired Codex proposal written), and `DocsTableInspector.swift` `main` pinned tiles/rows plus remaining interpolated/dynamic labels remain deferred.

## Docs TK-07 ST-07 · 2027-01-01

Proportional title mapping could move links onto inserted text. Exercise a prefix insertion with emoji and a link on one word, plus a fully styled title replacement. Multiple disjoint edits may lose mixed styles inside the replaced middle.

## Docs F01 F04 TK-07 ST-07 · 2027-01-01

Syntax-safety follow-up to task title attribute preservation (`oldTitle` explicit if/else); Apple execution remains open.

## Docs F01 F04 TK-07 TK-10 TK-21 ST-07 · 2027-01-01

The DeepSeek branch preserves scoped title link/format attributes when editing a task title (`TextTaskEditor`). Apple hosted/device RTF round-trip and Undo checks remain unverified on Windows.

## Docs IT-08 IT-14 DT-24 DT-25 CL-109 CL-102 IX-24 BL-10 · 2027-01-01

Prior inline formatting could render literal delimiters. Merging the worker scanner alone lost separator protection. Check mixed formatting and emoji frontmatter on Apple.

## Docs S02 S03 IX-24 IX-25 BL-10 ST-07 · 2027-01-01

The DeepSeek branch parses equal-length backtick code spans for inline tag exclusions. Apple hosted/device tag decoration and completion checks remain unverified on Windows.

## Docs E03 E04 CL-102 CL-103 ST-07 · 2027-01-01

The DeepSeek branch deduplicates manifest summaries via `latestByID` in `DocsViewReferenceInspector`. Apple hosted/device execution and merged-manifest UI counts remain unverified on Windows.

## Docs G05 IT-14 S04 ST-07 · 2027-01-01

The DeepSeek branch emits portable Markdown emphasis markers for scoped bold/italic/strike/underline and code spans. Apple hosted execution and independent Markdown renderer checks remain unverified on Windows.

## Docs E03 E04 CL-109 CL-101 ST-07 · 2027-01-01

The DeepSeek branch applies `.docsPage` record before field changes so a record can clear a choice in the same save that removes the option; other-record use still blocks. Apple package/hosted execution and device record/undo checks remain unverified on Windows.

## Docs G05 S04 IT-14 ST-07 · 2027-01-01

`yamlQuoted` uses a UTF-16 unit scanner preserving surrogate pairs; Apple execution remains unverified on Windows.

## Docs D02 D01 DT-24 DT-25 ST-07 · 2027-01-01

The DeepSeek branch includes docsColumnIDs/docsColumnSummaries in `hasSameGrid` so stale table sheets cannot overwrite newer column metadata via `applyGrid`. Apple package/hosted execution and device sheet/undo checks remain unverified on Windows.

## Docs G05 IT-08 IT-14 S04 ST-07 · 2027-01-01

The DeepSeek branch limits the sketch omission warning to Markdown/HTML/RTF/Plain Text; Word/PDF/PNG embed sketches. Apple package/hosted execution and device disclosure checks remain unverified on Windows.

## Docs PF-31 PF-11 PF-30 · 2027-01-01

PF-31 remains open until an actual rebuilt app and IPA report [2]. The prior project-only setting did not override the generated target default. Test the gate with XML and binary plists and the original IPA metadata.

## Docs IT-08 IT-14 IX-25 AC-15 · 2027-01-01

Original worker root export change could also include unresolved anchors in a narrower export. Test invalid owners separately. App-level hidden-title behavior and explicit provenance remain unchanged. Apple and device checks pending.

## Docs G05 S04 IT-14 IT-08 ST-07 · 2027-01-01

The DeepSeek branch escapes backslashes/control characters in Markdown frontmatter titles (`yamlQuoted`). Apple package/hosted execution and independent YAML parser verification remain unverified on Windows.

## Docs G03 S02 IX-25 AC-15 ST-07 · 2027-01-01

The DeepSeek branch prioritizes exact board body/title matches over earlier fuzzy phrase candidates in `TextBlockSearch.destination`. Apple package/hosted execution and device search-jump checks remain unverified on Windows.

## Docs G05 S04 IT-08 IT-14 ST-07 · 2027-01-01

The DeepSeek branch keeps root-owned orphan media in whole-document exports when Include Subpages is off (`includeOrphans: scope == .wholeDocument`). Apple package/hosted execution and independent output readers remain unverified on Windows; verify active-page scope still excludes root orphans.

## Docs BK-14 BK-16 DS-19 AC-01 BL-15 BM-18 KA-06 · 2027-01-01

Build 352 failed in DocsInsertionWorkflowTests at 132, DocsScopedExportTests at 851 and GeminiP1GeometryTests at 16 and 18. Test corrections follow DocsInsertion preparation and DocsBlockGutterLayout coordinate contracts. The one approved run is consumed. Apple confirmation remains open.

## Docs DI-12 DI-16 · 2027-01-01

Apple verification for the async preview remains open. No change to capture, audio tracks, asset storage or handwriting.

## Docs KA-10 TK-23 WD-04 · 2027-01-01

Planning controls used implicit SwiftUI localization despite available Docs entries. Catalog misses fall back to the original label. Translation quality, spoken results and fit require device review.

## Docs IX-25 IX-29 IT-13 DS-07 CL-104 · 2027-01-01

The earlier negative control could pass solely on a length mismatch. Retain that check and separately mutate the target block. Keep the hidden-title policy from IT-13. Native verification pending.

## Docs BM-16 BM-18 KA-06 · 2027-01-01

Job 351 exited 65 before simulator execution. Added an initialization-order regression check. Windows cannot confirm compilation. The single approved run is consumed. No IPA.

## Docs KA-10 DS-04 TK-23 IX-21 CL-104 AC-16 · 2027-01-01

Fixed labels previously used the default SwiftUI table despite matching Docs translations. Human translation, clipping and VoiceOver verification remain open.

## Docs IX-25 IX-29 IT-08 IT-13 IT-14 DI-12 DI-14 DS-07 · 2027-01-01

Review prevented disclosure of a hidden scope name and credential-bearing URLs. Hosted and package examples cover both title settings and legacy card retention. No changes to handwriting or persistence.

## Docs G05 IT-08 IT-14 ST-07 · 2027-01-01

Hosted `DeepSeekExportParentTitleTests` covers child back-link parent titles with Show Title off/on on the DeepSeek branch. Apple Debug/Release execution and independent output readers remain unverified on Windows.

## Docs G02 G05 IT-14 DI-12 ST-07 · 2027-01-01

The DeepSeek branch aligns link-card URL validation with Word's hyperlink policy (reject credentials and >8192-byte URLs). Apple package/hosted export/readback tests and device link-card UI checks remain unverified on Windows; verify existing stored cards degrade to readable text without data loss.

## Docs G02 DI-12 DI-14 IT-12 ST-07 · 2027-01-01

The DeepSeek branch makes HTML metadata entity decoding single-pass (no double-decoding `&amp;lt;`) and preserves emoji/unknown entities. Package `DeepSeekMediaAndLinksTests` and hosted DocsMediaR77Tests remain unverified on Windows/Apple; verify explicit Reload Link Info, offline behavior and both panes on iPad.

## Docs S02 IX-25 IX-29 IX-30 ST-07 · 2027-01-01

The DeepSeek branch adds divider normalization/mapping in `DocsContentSearch.Occurrence.resolve` and hosted `DeepSeekSearchDividerTests`. Apple Debug/Release execution and device jump/highlight evidence remain unverified on Windows; check custom divider rules, emoji offsets and both panes.

## Docs G05 IT-08 IT-14 AC-11 ST-07 · 2027-01-01

The DeepSeek branch fixes the Show Title off “Back to Parent” label by passing the real scope title to `DocsExportPlan.build`. Apple package/hosted export suites and independent Word/Pages/PDF readers remain unverified on Windows; P5/P7 physical checks for Show Title off remain open.

## Docs CL-99 CL-104 DS-04 TK-23 WD-04 IX-21 BL-14 AC-16 KA-06 · 2027-01-01

Worker source checks alone missed a restricted setter and actor boundaries. Check Apple test discovery and visual behavior. Localization proposal remains open.

## Docs BM-18 BM-03 BM-04 BM-12 DS-02 DT-04 CL-104 TK-23 IX-21 AC-16 BL-14 KA-10 · 2027-01-01

All 14 owned Gemini 72h code/test commits (`B01`–`B03`, `C01`–`C02`, `D01`–`D02`, `E01`–`E02`, `F02`–`F03`, `G01`, `G04`, `B05`) pass portable Python checks on Windows (`400/400`), but remain **Unverified** on Apple/device: (1) zero local `swift`/`xcodebuild` on Windows, so all 22 newly added XCTest methods across `Gemini*Tests.swift` are discovered only (0 executed); (2) `Clip-15` (`VID_20261228_150019.mp4`) is missing and zero raw touch traces exist for P1 gestures (`crossedThreshold` vertical continuation after returning through zero remains untouched pending iPad `Clip-04`/`Q01`); (3) `Comparison 152` / `Q03` English UI literals remain across 6 owned files (`DocsCollectionGallery`, `DocsTableGrid`, `DocsFormulaBar`, `DocsPageStyleDock`, `DocsStylePanel`, `DocsDirectBlocks`) awaiting coordinated `Docs.xcstrings` + `test_portable.py` updates and native-speaker review; (4) unowned `TextDocumentEditorView.swift` host items (`H3`, `H5`, `H6`, `M7`, `M8`, `L3`, empty page-title VO label, Build 343 page-backdrop check) remain in Codex's proposal queue; (5) `gemini/docs-ui-02` predates four Codex repairs at `28f0608`; and (6) research subagents hit `RESOURCE_EXHAUSTED (code 429)` after Batch 1, so Batches 2–5 used structured self-review and should receive an independent Apple-compiled review at integration.

## Docs BM-03 BM-12 KA-06 · 2027-01-01

Job 350 reported ambiguous nan and infinity at lines 145 and 147. Portable guard now checks explicit types. One authorized build used. Native confirmation pending.

## Docs CL-99 CL-109 IX-25 KA-06 · 2027-01-01

The inline host lost the banner on close and kept an invisible record selected. Verify the banner and selected state after actual reload on device.

## Docs CL-91 CL-94 CL-109 IX-25 · 2027-01-01

A Find hit missing from the visible order previously produced Reopen and an invisible selection. Check hidden records stay outside normal row navigation and do not alter filters.

## Docs TK-10 TK-12 TK-17 TK-27 · 2027-01-01

Partial scans could discard alerts for temporarily unreadable notes. Verify delivery after recovery, opt-out and the 48-item cap on an isolated device.

## Docs BK-16 IX-06 TK-27 ST-07 · 2027-01-01

Stale callbacks could replay captured entries after a later publication. Verify cache warmth and large-note performance on Apple and rerun the previous expiry cases.

## Docs CL-99 CL-109 CL-117 · 2027-01-01

The proposed visible-first opener intercepted ordinary property taps and lost the real title action. Verify read-only, sorting, selection and grouped navigation.

## Docs DT-03 DT-04 DT-25 DT-26 DS-02 DS-08 KA-06 · 2027-01-01

Old previews could speak stale results or the original plain destination. Confirm VoiceOver after an edit, cancellation, composition and locale change on device.

## Docs BK-16 IX-02 IX-04 TK-27 ST-07 · 2027-01-01

Windows exercised rollback of the extracted SQL on disposable tables. Run isolated hosted reconciliation, blocked recovery, real FTS5 and editor searches on Apple. Test private boards and both drawing modes after the one-time typed refresh. The subsequent OCR repopulation is incremental, so interrupted rebuilds may still need a retry.

## Docs CL-117 CL-105 CL-114 CL-109 ST-07 · 2027-01-01

The DeepSeek branch adds package test `CollectionProjectionOrderTests` and portable guard `test_deepseek_p4_projection.py`. Swift package and isolated table execution remain unverified on Windows. P4 visual/device checks for hidden/reordered columns, grouped and peer widths, filtered rows, pinned gutter and both panes stay open; the test confirms model projection and source structure only.

## Docs BM-03 BM-04 BM-12 BM-18 BM-19 DS-21 KA-06 DI-17 · 2027-01-01

Candidate 02 needs UIKit, timing, accessibility, rotation, narrow panes, editing-line vs nonediting swipe and hardware P1/P9 checks. An unfocused pane must receive focus before entry. Verify both tap and first swipe during focus transfer.

## Docs TK-20 KA-10 ST-07 · 2027-01-01

The local integration candidate adds request capture and source recovery after the separate Templates review. Verify the stale-source and missing-photo distinction, coalesced cancellation and both panes on iPad.

## Docs TK-20 KA-10 · 2026-12-31

Modern Docs template gallery state, 13-locale catalog coverage (`App/Docs.xcstrings` 64 → 166 keys), locale-aware search, narrow-pane/accessibility/V52 refinements, and all four Checkpoint 03 review corrections (per-attempt preview ownership, separated source-vs-destination stale recovery, neutral `.incomplete(count:)` scan states, raw stored-title `localizedStandardCompare` ordering) are implemented locally on `gemini/docs-ui-02` with portable checks only. Apple compilation, hosted execution of `DocsTemplatePresentationTests` and `TextTemplateEditorTests`, human native-speaker review of all 12 non-English template translations (including 5 new Checkpoint 03 keys), RTL fallback, VoiceOver/Dynamic Type rendering, both entry routes (`+` and `/template`), slow-preview cancel/retry, peer Split stale-source and stale-destination flows, Classic/Daily preservation, and both handwriting modes remain unverified on Apple/device. Residual source-level limits logged outside this UI scope: `TextNoteLibrary.preview` does not wrap detached I/O in `withTaskCancellationHandler` (UI attempt ownership prevents stale publication), `TextBlockTemplate.init` malformed metadata errors reuse `TextBlockError.stale`, `TextNoteLibrary.scan` does not distinguish readable non-templates from total failure, `+` menu nests Content Templates under `More` → `Quick Insert`/`All Commands`, and dead `templateTarget` path in `TextDocumentEditorView` diverges from `finishInsertion`.

## Docs BK-16 BK-11 BK-14 TK-27 ST-07 · 2027-01-01

Ordinary note identity protection is implemented in the local candidate. Native execution, cache warmup under load, legacy provider aliases, backup negatives, OCR and iPad evidence remain open. Keep experimental OCR and scheduler test seams out of live tests.

## Docs IX-08 WD-05 ST-07 · 2026-12-31

CircleCI 349 at dbaf62e cleared the former Collection compile error in Debug. 20 of 775 hosted methods failed with 31 failure records. Local repairs cover all six suites. Windows cannot establish execution of the corrected methods. Keep Debug and Release discovery, device build, IPA, both handwriting modes, Split View and physical checks open. The independent filename and internal ID mismatch investigation remains outside these repairs.

## Docs CL-117 CL-105 CL-114 CL-109 ST-07 · 2026-12-31

The simulator scope error at `App/Sources/Editor/DocsCollectionTable.swift:477` is corrected locally by passing `visibleFields` to `dataRow`. The exact-SHA Apple run must confirm simulator Debug/Release compilation, hosted tests, device build and IPA. Visible versus hidden columns, reordered properties, grouped rows, saved widths, filtered/grouped manual moves, sorted rejection, stale revisions and both Split panes remain unverified on iPad.

## Docs TK-29 TK-27 TK-28 TK-08 TK-10 TK-16 TK-17 TK-21 WD-04 BK-14 · 2026-12-31

Exercise TK-29 on iPad with both handwriting modes and confirm backup recovery. Rich attachments, cancellation history, links to moved tasks and recurrence remain open. Development stopped at the requested boundary.

## Docs AC-20 DS-19 ST-07 · 2026-12-31

Verify simulator compilation, formula rendering and page cuts. No device pass inferred.

## Docs TK-27 IT-03 IT-04 BK-11 BK-14 · 2026-12-31

Verify actual interruption, reopen, folder provider and archive import with both handwriting modes. Task UI and reminder activation follow separately.

## Docs TK-28 TK-08 TK-19 WD-04 BK-14 · 2026-12-31

Check inline undo, transfer, backup, daylight-saving and old rows in the Apple builds. Calendar day display and production Inbox remain separate.

## Docs BM-18 BM-03 BM-04 BM-12 BM-19 DT-07 CL-108 · 2026-12-31

Match P1 touch and animation on an optimized iPad in both directions, sparse gaps and rotation. All four reports stay open.

## Docs CL-117 CL-105 CL-114 CL-109 BK-14 · 2026-12-31

Test layout persistence, alternate views, sorted and filtered drops, stale writes, Undo and backup restore on iPad.

## Docs integration · DA-01 ST-07 PF-30 · 2026-12-31

DA-01 ST-07. The previous four reported CircleCI errors lack step diagnostics. No current Apple success follows from a local portable run. Check the GitHub push workflow at the exact new SHA, including results per configuration. PF-30 and handwriting require physical hardware.

## Docs Q05.1 · ST-07 KA-06 KA-10 BK-14 WD-03 BM-18 IN-11 · 2026-12-31

Q05.1 remains unverified on Apple. Build the final SHA on Apple, verify the four physical P1 scenarios, recovery and both handwriting modes, and continue the gated work only with its evidence. Keep Q05 open.

## Docs Q03.4 · KA-10 KA-04 TK-08 TK-19 TK-22 · 2026-12-31

Q03.4 remains unverified on Apple. Verify task filters, completion, pinned groups, alert sheet, dynamic type and language changes. Untranslated controls, messages, full language coverage and device evidence remain open.

## Docs Q03.3 · KA-10 KA-04 BM-03 DI-01 · 2026-12-31

Q03.3 remains unverified on Apple. Check VoiceOver, hardware shortcuts, pointer, language fallback and visual review at every width. Other UI remains in English.

## Docs Q03.2 · KA-10 KA-04 TK-08 WD-04 CL-96 · 2026-12-31

Q03.2 remains unverified on Apple. Verify compiled resources and translation quality, system language choice, narrow viewports, RTL fallback and mixed-language content. Remaining English UI stays open.

## Docs Q04.3 · WD-03 IN-11 PF-30 ST-01 ST-06 KA-06 · 2026-12-31

Q04.3 remains unverified on Apple. Observe pause and pane replacement at the tick boundary on both handwriting surfaces. Keep real performance and recovery open.

## Docs Q04.2 · WD-03 AC-15 AC-17 DI-16 KA-06 IN-11 · 2026-12-31

Q04.2 remains unverified on Apple. Run shared-file switching and failed starts, seek and close a private board. Verify clock cancellation during swaps.

## Docs Q04.1 · WD-03 AC-15 AC-17 IN-11 UN-01 KA-06 · 2026-12-31

Q04.1 remains unverified on Apple. Exercise capture and focus changes with both writing modes and a board, reopen and compare metadata. Check playback ownership separately.

## Docs Q03.1 · BM-03 BM-04 BM-12 BM-18 KA-01 KA-04 KA-06 KA-08 KA-09 · 2026-12-31

Q03.1 remains unverified on Apple. Run Regression/docs_comparisons.py with the private folder and full SHA. Require real recordings and native input for interaction and appearance. Next Q04 recovery, handwriting and stress.

## Docs Q02.1 · IT-19 PF-30 KA-07 ST-07 · 2026-12-31

Q02.1 remains unverified on Apple. Run --full on macOS, swift test --package-path Packages/VeritasKit -c release -Xswiftc -enable-testing and python3 Regression/table_tests.py -c debug and -c release -Xswiftc -enable-testing. Record versions, exact SHA, both simulator results and job IDs. Hold packaging.

## Docs Q01.1 · BM-03 BM-04 BM-12 BM-18 BM-19 · 2026-12-31

Q01.1 remains unverified on Apple. Device still needed for P1 left and right pull, deselection, frame fit, scrolling and release. Compare soft and physical input, both Split panes and native caret behavior before closing the report.

## Docs S05.1 · KA-08 IT-01 TK-18 · 2026-12-31

S05.1 remains unverified on Apple. Deployment and permission denial checks require separately approved adapters and a paired installation. Next Q01 interaction review. See [service decisions](docs-service-decisions.md).

## Docs S04.29 · IT-21 BK-15 BK-14 IT-15 UN-01 · 2026-12-31

S04.29 remains unverified on Apple. History browsing, durable retention, real storage exhaustion, asset lifecycle and downgrade compatibility remain open. TextBundle and migration publication need a separate Library change. Next S05 provider decisions.

## Docs S04.28 · IT-20 IT-19 IT-15 BK-14 · 2026-12-31

S04.28 remains unverified on Apple. Source-specific adapters, durable receipts, transaction recovery and shared importer approval remain open. Next assess version recovery to a disposable copy.

## Docs S04.27 · IT-19 IT-12 IT-15 BK-14 · 2026-12-31

S04.27 remains unverified on Apple. Files provider acquisition, richer link resolution, attachment publication and reopen proof remain gated by S01.4 and owner decisions. Next handle guided migration preview and cancellation.

## Docs S04.26 · CL-116 CL-115 IT-16 · 2026-12-31

S04.26 remains unverified on Apple. Check iPad provider sharing, cancellation and extracted files with independent viewers. Nested Collections, private boards and covers are intentionally excluded. Next reconcile gated import and history work.

## Docs S04.25 · CL-116 CL-115 AC-10 IT-14 · 2026-12-31

S04.25 remains unverified on Apple. Next gate the archive behind an explicit Complete Collection control. Check visual fidelity and recovery on a paired iPad.

## Docs S04.24 · CL-116 CL-115 IT-16 · 2026-12-31

S04.24 remains unverified on Apple. Next flatten photos and sketches. Require explicit ZIP selection, revision checks, independent extraction and cleanup before acceptance.

## Docs S04.23 · CL-115 CL-82 IT-14 · 2026-12-31

S04.23 remains unverified on Apple. Next implement a separate complete-scope attachment package. Physical sharing and Markdown viewer checks are open.

## Docs S04.22 · CL-115 CL-82 CL-83 IT-14 · 2026-12-31

S04.22 remains unverified on Apple. Next add optional record-relative files for a complete export only. Verify independent parsing, share and provider cancellation on iPad.

## Docs S04.21 · IT-18 IT-08 IT-14 CL-82 · 2026-12-31

Device verification remains open for S04.21. External Word and Pages layout, VoiceOver, long documents, missing assets, drawing output and both Split panes remain unverified. Check S04 conditional import and history gates next.

## Docs S04.20 · IT-18 IT-14 IT-08 CL-82 · 2026-12-31

Device verification remains open for S04.20. Next expose Word in the format picker with in-memory readback review and existing final delivery guards. Confirm formatting and native open in Word and Pages.

## Docs S04.19 · IT-18 IT-14 AC-10 · 2026-12-31

Device verification remains open for S04.19. Next connect only scoped export fragments to the writer. Check markup, repeated photos, external layout, link targets and memory on Apple.

## Docs S04.18 · IT-18 IT-14 IT-08 · 2026-12-31

Device verification remains open for S04.18. Next embed verified photos and sketches. Confirm Word and Pages navigation, merged adjacent grids, printed boundaries and links in external viewers.

## Docs S04.17 · IT-18 IT-16 IT-14 IT-12 · 2026-12-31

Device verification remains open for S04.17. Next scoped tables and page links, verified drawings and review. Verify independent Word and Pages opening and pagination on Apple.

## Docs S04.16 · IT-17 BK-14 PF-30 · 2026-12-31

Device verification remains open for S04.16. Compare independent file sizes, offline refresh, large libraries and accessibility on device. Saved figures can change during a scan. Next Word export.

## Docs S04.15 · IT-17 IT-15 BK-14 PF-30 · 2026-12-31

Device verification remains open for S04.15. Next expose read-only statistics alongside existing Settings. Validate partial scans, simultaneous updates and large libraries on device.

## Docs S04.14 · IT-16 IT-08 WD-17 BK-14 · 2026-12-31

Device verification remains open for S04.14. Check share lifecycle, Files providers, memory, large type, nested folders and both panes on iPad. This text archive excludes assets and empty folders. Next inspect storage usage.

## Docs S04.13 · IT-16 IT-15 IT-14 BK-14 · 2026-12-31

Device verification remains open for S04.13. Next expose folder and All Docs review. Check cancellation, memory, error presentation, provider behavior, hidden data and both panes on device.

## Docs S04.12 · IT-16 IT-15 BK-14 IN-11 · 2026-12-31

Device verification remains open for S04.12. Next connect this reader to the batch renderer. Exercise concurrent saves, same-second replacement and large batches on Apple.

## Docs S04.11 · IT-16 IT-08 IT-14 BK-14 · 2026-12-31

Device verification remains open for S04.11. Next bind verified archives to reviewed source revisions. Run the Swift fixture, independent unzip and memory checks on Apple hardware.

## Docs S04.10 · IT-16 IT-08 IT-14 BK-14 · 2026-12-31

Device verification remains open for S04.10. Next build a checked archive, revalidate live owners, then connect review. Verify independent extraction and both panes on iPad.

## Docs S04.9 · CL-115 CL-82 CL-83 CL-86 · 2026-12-31

Device verification remains open for S04.9. Verify iPad share, stable filenames, independent YAML and Markdown reading, memory and provider cancellation. No attachment package is claimed. Next review folder scope and other S04 read-only outputs.

## Docs S04.8 · CL-115 CL-82 CL-83 CL-86 WD-17 · 2026-12-31

Device verification remains open for S04.8. Next add explicit file-per-record and properties controls, leaving the existing single-file choice and defaults in place. Verify Apple share and provider behavior.

## Docs S04.7 · CL-115 CL-82 CL-83 CL-86 · 2026-12-31

Device verification remains open for S04.7. Next stage the batch for explicit sharing and check the revision again before delivery. Verify actual Files cancellation and both handwriting modes on Apple.

## Docs S04.6 · CL-115 CL-82 CL-83 CL-86 · 2026-12-31

Device verification remains open for S04.6. Next recheck the saved Collection around rendering and verified temporary staging. Attachments remain outside this text-only option. Verify Files, cancellation and independent import on Apple.

## Docs S04.5 · WD-17 WD-12 IT-08 IT-14 · 2026-12-31

Device verification remains open for S04.5. Verify file order, cancellation and actual Files-provider behavior, memory, interaction and live Split owners on Apple. Next review remaining S04 format and storage gates.

## Docs S04.4 · WD-17 WD-12 IT-08 BM-08 · 2026-12-31

Device verification remains open for S04.4. Next connect Calendar dates, subpage scope and explicit sharing. Verify both live owners, provider cancellation, keyboard focus and large ranges on Apple.

## Docs S04.3 · WD-17 WD-12 IT-08 IT-14 · 2026-12-31

Device verification remains open for S04.3. Next connect both pane snapshots and the Calendar form. Verify large-range responsiveness, cancellation, independent Markdown readback, share cleanup and Files on Apple.

## Docs S04.2 · WD-17 WD-12 IT-08 IT-14 · 2026-12-31

Device verification remains open for S04.2. Next stage checked files with cancellation and cleanup, then wire the calendar and both pane readers. Verify output in independent readers on Apple.

## Docs S04.1 · WD-17 WD-12 IT-08 IT-14 · 2026-12-31

Device verification remains open for S04.1. Next freeze Markdown output for each selected Doc with live and closed owner checks. Verify calendar ranges and exported files independently on iPad.

## Docs S03.11 · AC-20 AC-05 AC-16 IT-12 · 2026-12-31

Device verification remains open for S03.11. S03 has a first pass. Full diagrams and slash insertion remain gated under D04.3. Verify PDF and the inline math editor on Apple. Next S04 date-range export.

## Docs S03.10 · AC-20 AC-05 AC-16 IT-12 · 2026-12-31

Device verification remains open for S03.10. Next measure the test-only vector preview and source fallback. Leave the full renderer, diagram slash action and new type disabled pending the separate decision and compatibility proof.

## Docs S03.9 · AC-19 AC-03 BM-09 BL-10 · 2026-12-31

Device verification remains open for S03.9. Verify actual baselines, partial invalidation, accessibility, search, selection, appearance, long lines and iPad performance. Existing PDF and interchange preserve source. Unverified visuals and exports remain open.

## Docs S03.8 · AC-19 AC-03 BM-09 BL-10 · 2026-12-31

Device verification remains open for S03.8. Connect the bounded display projection only when glyphs fit their existing line. Verify editing, wrapping, accessibility, copy, search, screen rotation and undo on iPad.

## Docs S03.7 · AC-19 IX-24 BM-09 · 2026-12-31

Device verification remains open for S03.7. Next review source-preserving render options and the offline diagram boundary. Check live tag navigation, caret, restore and Reading on Apple.

## Docs S03.6 · AC-19 AC-03 BL-10 BM-09 · 2026-12-31

Device verification remains open for S03.6. Next protect adjacent tags and literal inputs. Actual inline rendering and baseline proof remain open. Verify Apple selection, IME, PDF, export, undo, reopen and old readers.

## Docs S03.5 · AC-03 AC-05 AC-06 AC-18 · 2026-12-31

Device verification remains open for S03.5. Verify PDF and source roundtrip, baseline clipping, misaligned conditions and light and dark contrast on iPad. Next inspect inline formula source and display compatibility.

## Docs S03.4 · AC-03 AC-05 AC-06 AC-18 · 2026-12-31

Device verification remains open for S03.4. Next add piecewise cases and literal text. Verify baseline, relation alignment, editing, dark mode, oversized fallback and PDF on Apple.

## Docs S03.3 · AC-03 AC-05 AC-06 AC-18 · 2026-12-31

Device verification remains open for S03.3. Check brackets, fractions, nested and oversized formulas, dark mode, reflow and PDF on iPad. Next address aligned lines and cases.

## Docs S03.2 · AC-03 AC-05 AC-06 AC-18 · 2026-12-31

Device verification remains open for S03.2. Check radical alignment, menu scrolling and copy, undo, reopen and PDF on Apple. Next handle supported multiline and matrix environments.

## Docs S03.1 · AC-03 AC-05 AC-06 AC-18 · 2026-12-31

Device verification remains open for S03.1. Check baseline position and clipping in previews, blocks and PDF on iPad. Next extend bounded indexed radical support.

## Docs S02.33 · BM-24 BM-05 BM-08 BL-10 BK-14 · 2026-12-31

Device verification remains open for S02.33. Verify both entry points, pointer and touch cancellation, source-only Undo and interrupted publication on Apple. Unsupported content stays on existing paths. Next S03 offline renderer review.

## Docs S02.32 · BM-24 BM-01 BM-08 BL-10 BK-14 · 2026-12-31

Device verification remains open for S02.32. Next connect direct selections. Verify live pane changes, identical titles, source-only Undo, process interruption, index refresh and backup recovery on Apple. External links outside active Doc bodies cannot be checked.

## Docs S02.31 · BM-24 BM-01 BM-08 BL-10 · 2026-12-31

Device verification remains open for S02.31. Next wire Move To from Organize Blocks. Verify matching titles, confirmation routing, keyboard, focus and live owner cancellation on Apple.

## Docs S02.30 · BM-24 BM-08 BL-10 BK-14 · 2026-12-31

Device verification remains open for S02.30. Next connect the closed destination picker and live link checks. Actual process interruption, recovery, backups and Apple integration are unverified.

## Docs S02.29 · BM-24 BM-01 BM-08 BL-10 · 2026-12-31

Device verification remains open for S02.29. Next bind both candidates to a revision-checked destination-first publication. Confirm RTF, formatting, undo scope and interruption recovery on Apple.

## Docs S02.28 · BM-24 BM-01 BM-08 BL-10 · 2026-12-31

Device verification remains open for S02.28. Next prepare both rich bodies and verify content, identities, links and anchor ownership. Retain the existing publication marker and never introduce an unrecognized storage feature.

## Docs S02.27 · BM-23 BM-03 BM-04 BM-08 BL-10 · 2026-12-31

Device verification remains open for S02.27. Device proof remains open for secondary click versus long press, slash, selection geometry, RTF and anchor persistence, cancel and undo. Next comparison 66, cross-document movement.

## Docs S02.26 · BM-23 BM-15 BM-08 BL-10 · 2026-12-31

Device verification remains open for S02.26. Next connect trackpad secondary click on the selected surface. Check shortcut routing, popover dismissal and both panes with a physical keyboard.

## Docs S02.25 · BM-23 BM-09 BM-08 BL-10 · 2026-12-31

Device verification remains open for S02.25. Verify pointer and keyboard placement, rich formatting, Back, Undo, failure and reopening on Apple. Slash with selected blocks remains to compare. Next check the existing transfer transaction for comparison 66.

## Docs S02.24 · BM-23 BM-07 BM-08 BL-10 · 2026-12-31

Device verification remains open for S02.24. Next connect whole native text selections to the pointer edit menu. Exercise pointer, VoiceOver, swipe, sheet dismissal and failed writes on iPad.

## Docs S02.23 · BM-23 BM-07 BM-08 BL-10 · 2026-12-31

Device verification remains open for S02.23. Next wire Organizer and the native pointer menu. Verify on device, including rejected save, cross-Doc links and cancellation. Scans cover active catalogued Docs, excluding external pasted URLs and unmounted record bodies.

## Docs S02.22 · BM-23 BL-10 BL-07 · 2026-12-31

Device verification remains open for S02.22. Next connect the active owner, live and saved backlink scan, save and one undo step. Verify iPad rich-text decoding and failure feedback.

## Docs S02.21 · BM-23 BM-07 BM-08 BL-10 · 2026-12-31

Device verification remains open for S02.21. Next require a verified RTF round trip and check other Docs for inbound links before publication. Confirm Apple soft-break behavior and persistence on hardware.

## Docs S02.20 · BM-23 BM-07 BM-08 BL-10 · 2026-12-31

Device verification remains open for S02.20. Next render internal breaks while retaining first identity, inline formatting, links and anchors. Exercise BM-23 in both panes.

## Docs S02.19 · BM-22 BM-15 BL-10 · 2026-12-31

Device verification remains open for S02.19. Verify notification delivery from the SwiftUI multiline title field, both physical keyboards, title Undo, IME cancellation and picker placement on iPad. Exact Craft emoji alias coverage remains open. Next classify mergeable paragraphs and protect structural content.

## Docs S02.18 · BM-22 BM-15 IX-23 BL-10 · 2026-12-31

Device verification remains open for S02.18. Next cover title entry and verify real keyboard behavior, IME, nested record pages and both handwriting modes.

## Docs S02.17 · BM-22 BM-15 IX-23 · 2026-12-31

Device verification remains open for S02.17. Next connect body completion to native edit and undo, then integrate title input. Exact vendor alias coverage and physical keyboard behavior are unverified.

## Docs S02.16 · IX-25 IX-30 IT-09 · 2026-12-31

Device verification remains open for S02.16. Verify live Collection updates, title ordering, unavailable views, exact placement jumps and disclosure across split panes. Next address emoji shorthand. Both handwriting modes require Apple device proof.

## Docs S02.15 · IX-25 IX-30 IT-09 · 2026-12-31

Device verification remains open for S02.15. Next connect the projection to the cancellable owner scan and revalidate revisions on opening. Test filters, hidden lanes and both handwriting modes on device.

## Docs S02.14 · IX-25 IX-28 IX-30 · 2026-12-31

Device verification remains open for S02.14. Next check more secondary sources and linked Collection scope. On iPad test narrow panes, long folder paths, VoiceOver, rapid result refresh, keyboard and both handwriting modes.

## Docs S02.13 · IX-25 IX-26 IX-30 · 2026-12-31

Device verification remains open for S02.13. Next disambiguate equal-title results and address secondary sources. Verify current, peer and closed destinations, focus, return and both handwriting modes on iPad.

## Docs S02.12 · IX-25 IX-28 IX-29 IX-30 · 2026-12-31

Device verification remains open for S02.12. Next improve peer and closed-Doc occurrence highlighting, distinguish duplicate owner names and check addressable non-text results. Verify live focus, actual UI and both handwriting modes on iPad.

## Docs S02.11 · IX-25 IX-28 IX-29 IX-30 · 2026-12-31

Device verification remains open for S02.11. Next present the separate Search Docs results and recheck the selected hit before navigation. Validate simultaneous typing and interrupted searches on device.

## Docs S02.10 · IX-25 IX-28 IX-29 IX-30 · 2026-12-31

Device verification remains open for S02.10. Next connect live and saved owners with cancellation, result presentation and safe route revalidation. Linked Collection fields remain a separate search concern. Verify both handwriting modes and Split View on iPad.

## Docs S02.9 · IX-24 IX-29 TB-21 · 2026-12-31

Device verification remains open for S02.9. Next reconcile comparison 48 against cross-document search and preserve offline boundaries. Exercise dense tables, formulas, scope changes, retry and split focus on iPad.

## Docs S02.8 · IX-24 IX-25 IX-29 · 2026-12-31

Device verification remains open for S02.8. Next check table search limits, active page scope and stale result routing. Test repeated placements, unsaved records, large boards and both handwriting modes on iPad.

## Docs S02.7 · IX-24 IX-29 BL-10 TB-21 · 2026-12-31

Device verification remains open for S02.7. Confirm one Undo and Redo, cell protection, large tables, keyboard and record draft cancellation on iPad. Next verify secondary source search failures and remaining comparison 48 scope.

## Docs S02.6 · IX-24 IX-29 BL-10 TB-21 · 2026-12-31

Device verification remains open for S02.6. Next implement atomic Replace All. Exercise persistence errors, IME, protected sources, mixed rich runs, both handwriting modes and split pane changes on Apple.

## Docs S02.5 · IX-24 IX-25 IX-29 · 2026-12-31

Device verification remains open for S02.5. Next validate pattern edits against exact live ranges and protected structures. Measure large table and record scans. Pattern syntax is bounded and accent-sensitive. Actual rendered results and both handwriting modes still need Apple hardware.

## Docs S02.4 · IX-24 IX-25 IX-28 IX-29 · 2026-12-31

Device verification remains open for S02.4. Next integrate explicit regular expression mode in Find. Quick Open currently searches destinations and aliases only. Verify keyboard examples and large indexes on iPad.

## Docs S02.3 · IX-24 IX-28 IX-29 · 2026-12-31

Device verification remains open for S02.3. Next integrate regex: in Quick Open and add an explicit Find mode with fail-closed editing. The matcher deliberately supports one quantified character or class, no quantified groups, lookarounds or capture substitution. Verify ICU behavior and performance on Apple.

## Docs S02.2 · IX-24 IX-25 IX-28 · 2026-12-31

Device verification remains open for S02.2. Next implement bounded patterns. Keep document Find literal by default and verify exact replacements, including stale rows. Apple keyboard and both handwriting checks remain open.

## Docs S02.1 · IX-24 IX-25 IX-28 · 2026-12-31

Device verification remains open for S02.1. Next add exclusions. Full document search and explicit pattern mode are separate. Exercise key focus, paste, duplicate tags and concurrent refresh on iPad.

## Docs G05.17 · IT-08 IT-13 IT-14 · 2026-12-31

Device verification remains open for G05.17. G05 actual viewer comparisons, recovery, print and matched iPad captures remain open. G now has a first pass on all five orders. Continue with S02 query syntax.

## Docs G05.16 · IT-08 IT-14 AC-13 · 2026-12-31

Device verification remains open for G05.16. Exercise files, sketches, private boards, marked photos, archive and bundle in both panes and a record page. Next check Unicode filenames.

## Docs G05.15 · IT-12 IT-14 · 2026-12-31

Device verification remains open for G05.15. Verify insertion, reopen, export and Undo on iPad. Next validate bundle ownership boundaries.

## Docs G05.14 · AC-13 IT-08 IT-13 IT-14 · 2026-12-31

Device verification remains open for G05.14. On Apple inspect actual PDF, PNG and bundle against the four-corner Sketch in each orientation. Verify both handwriting modes separately. Next check bundle completeness and filenames.

## Docs G05.13 · IT-12 ST-05 · 2026-12-31

Device verification remains open for G05.13. Exercise actual Files providers and cancellation. Next check attachment integrity in TextBundle and image output.

## Docs G05.12 · AC-11 IT-05 IT-12 IT-14 · 2026-12-31

Device verification remains open for G05.12. Verify Pages, printing, cancellation and Undo after import. Next inspect file staging and malformed input handling.

## Docs G05.11 · IT-12 AC-11 ST-05 · 2026-12-31

Device verification remains open for G05.11. Run Markdown staging and reopen on Apple, including cancellation. Next check the explicit Markdown page break marker.

## Docs G05.10 · AC-01 AC-11 IT-12 ST-05 · 2026-12-31

Device verification remains open for G05.10. Run FileParsers and Apple fixtures with actual files. Verify long lines, typing, Undo and cancellation. Next check staged warnings and page break import.

## Docs G05.9 · AC-11 IT-08 IT-12 IT-14 ST-05 · 2026-12-31

Device verification remains open for G05.9. Verify actual files and Markdown clients. Multiline inline code falls back to escaped text. Next check import warnings and original files.

## Docs G05.8 · AC-11 IT-05 IT-08 IT-14 ST-05 · 2026-12-31

Device verification remains open for G05.8. Inspect actual RTF fonts and printed glyphs, page count and mixed-script text. Next inspect Markdown and HTML spans.

## Docs G05.7 · CL-85 CL-86 IT-05 IT-08 · 2026-12-31

Device verification remains open for G05.7. Run on Apple with restored dividers and older notes. Exercise Pages, Single Page and Infinite Canvas placement export without editing ink. Next check text formatting in scoped output.

## Docs G05.6 · CL-85 CL-86 IT-05 IT-09 IT-11 · 2026-12-31

Device verification remains open for G05.6. Exercise a removed or changed view during rendering, individual and all placements and both handwriting modes. Next check malformed anchors and missing pages.

## Docs G05.5 · CL-82 CL-83 CL-84 CL-86 IT-11 IT-13 · 2026-12-31

Device verification remains open for G05.5. Verify cancellation and change the Collection during a long PDF or JSON render in both panes. Next guard opt-in Manage Collections exports.

## Docs G05.4 · CL-82 CL-85 CL-86 CL-110 IT-05 IT-09 · 2026-12-31

Device verification remains open for G05.4. Compare physical preview taps and Manage Collections outputs in Docs and both handwriting modes. Next check missing or stale previews and delivery.

## Docs G05.3 · CL-82 CL-85 CL-110 IT-09 IT-11 · 2026-12-31

Device verification remains open for G05.3. Run package tests, Apple PDF and RTF exports, verify visible and excluded tokens on hardware. Next compare bounded Collection previews and their tap targets.

## Docs G05.2 · IT-08 IT-09 IT-11 IT-13 · 2026-12-31

Device verification remains open for G05.2. Exercise both panes, disjoint rows, changed routes, stale taps and all shortcuts including explicit full backup dismissal. Next verify Collection preview consent.

## Docs G05.1 · AC-11 IT-05 IT-08 IT-11 IT-14 · 2026-12-31

Device verification remains open for G05.1. Run hosted PDFKit and RTF, print both page sizes and orientations, verify actual exported files and hidden tokens. Next check shortcut selection scope.

## Docs G04.12 · AC-01 AC-02 AC-03 AC-06 AC-16 · 2026-12-31

Device verification remains open for G04.12. Run the hosted workflow on Apple. Exact timings, input, large code, glyph alignment and unknown ID reopens remain open. Continue with G05 output scope.

## Docs G04.11 · AC-01 DI-03 DI-17 AC-16 · 2026-12-31

Device verification remains open for G04.11. Check touch, keyboard, menu order and active destination at both iPad widths. Next adjust the hosted full-screen presentation fixture.

## Docs G04.10 · AC-01 AC-16 DI-17 · 2026-12-31

Device verification remains open for G04.10. Verify RTF, paste, typing after slash deletion, multi-run selection, VoiceOver, appearance, undo and export. Next compare command names and ordering.

## Docs G04.9 · AC-01 AC-02 AC-06 AC-16 · 2026-12-31

Device verification remains open for G04.9. Compare live narrow widths, dark and light menus, hardware Escape, Reading, VoiceOver, theme contrast, cursor and keyboard. Next verify inline code separation.

## Docs G04.8 · AC-03 AC-06 AC-16 · 2026-12-31

Device verification remains open for G04.8. Check dark mode, keyboard, VoiceOver and failed Save feedback with the real renderer. Next consolidate code controls.

## Docs G04.7 · AC-03 AC-06 AC-16 · 2026-12-31

Device verification remains open for G04.7. Exercise keyboard, undo, VoiceOver, composition, stale input and reopen in both panes. Next check preview changes and command layout.

## Docs G04.6 · AC-01 AC-03 AC-06 AC-16 · 2026-12-31

Device verification remains open for G04.6. Exercise write failure, retry, removal, stale pane, record Cancel and undo after closing a full-screen editor. Next address equation input.

## Docs G04.5 · AC-01 AC-02 AC-06 AC-16 · 2026-12-31

Device verification remains open for G04.5. Verify a full save, reopen, duplicate, restore and export cycle. Next guard existing source writes against failure.

## Docs G04.4 · AC-01 AC-02 AC-06 AC-16 · 2026-12-31

Device verification remains open for G04.4. Confirm hardware and accessibility focus, IME, native undo and persisted source. Next check exact source metadata.

## Docs G04.3 · AC-01 AC-02 AC-06 AC-16 · 2026-12-31

Device verification remains open for G04.3. Verify undo continuity, keyboard, IME, offset clamping across rotation and accessibility with both Split positions. Next address indentation.

## Docs G04.2 · AC-01 AC-02 AC-06 AC-16 · 2026-12-31

Device verification remains open for G04.2. Exercise cancellation, failed save, keyboard and source return in both panes, Collection pages, portrait and landscape. Check Debug and Release type checking and stack depth. Next address source focus.

## Docs G04.1 · AC-01 AC-02 AC-06 AC-16 · 2026-12-31

Device verification remains open for G04.1. Check keyboard and caret stability, menu opening position, VoiceOver, narrow panes, source and theme round trips. Continue to editor presentation.

## Docs G03.16 · AC-13 DI-14 DI-16 CL-112 UN-01 · 2026-12-31

Device verification remains open for G03.16. G03 first pass. Device, Apple, interruption, storage and native handwriting checks remain open. G04 code, notation and math follows using Clip 10.

## Docs G03.15 · AC-13 DI-16 KA-06 · 2026-12-31

Device verification remains open for G03.15. Verify file replacement and recovery during rendering, editor retry, re-entry and large sketches on iPad. Next protect Sketch removal.

## Docs G03.14 · AC-13 DI-16 KA-06 · 2026-12-31

Device verification remains open for G03.14. Check line and grid alignment at all pane widths, appearance switching and custom sizes. Next distinguish damaged from blank sketches.

## Docs G03.13 · AC-13 DI-14 DI-16 CL-112 KA-06 · 2026-12-31

Device verification remains open for G03.13. Compare physical Pencil and finger input, erasers, corner marks, clipping, toolbar and keyboard return. Next match paper and preview availability.

## Docs G03.12 · AC-17 DI-16 CL-113 WD-03 KA-06 · 2026-12-31

Device verification remains open for G03.12. Exercise interruption, seeking, rapid A to B, playback during capture, audio focus and record retries on iPad. Next inspect the bounded sketch.

## Docs G03.11 · AC-17 CL-113 WD-03 BK-14 · 2026-12-31

Device verification remains open for G03.11. Check rapid stop and restart and permission denial in all owners. Review delayed playback completion next.

## Docs G03.10 · AC-08 AC-15 AC-17 CL-113 KA-06 WD-03 · 2026-12-31

Device verification remains open for G03.10. Test two boards open together, swap, return and peer close, active recording on one side, native history and re-entry in both handwriting modes. Next check same-second take collisions and interrupted recording.

## Docs G03.9 · AC-08 AC-15 AC-17 CL-113 WD-03 BK-14 · 2026-12-31

Device verification remains open for G03.9. Verify microphone, interrupted saves, same-second takes, storage pressure, archive and restore, peer focus, Back, record cancellation and playback on hardware. Check host close and swap routes next.

## Docs G03.8 · AC-17 CL-113 WD-03 KA-06 PF-30 · 2026-12-31

Device verification remains open for G03.8. Check hardware recording across split panes, both handwriting modes, playback, stop, retry and return. Next address the host toolbar, dismissal and private board promotion.

## Docs G03.7 · AC-17 CL-113 WD-03 BK-14 KA-06 · 2026-12-31

Device verification remains open for G03.7. Check transcription, delayed denial, deletion and retry on Apple hardware across Doc, board, record and both standalone handwriting modes. Continue with capture ownership.

## Docs G03.6 · AC-08 AC-15 CL-112 CL-113 WD-03 BK-14 · 2026-12-31

Device verification remains open for G03.6. Test paper, highlighter, recordings and peer focus on the device, including record Save and Discard. Next guard delayed transcript and removal actions.

## Docs G03.5 · AC-07 AC-08 AC-09 AC-15 CL-112 BK-14 DI-14 · 2026-12-31

Device verification remains open for G03.5. Verify first tap, stale owners, IME, Back while dirty, both panes and both handwriting modes. Next check board recording and modal ownership.

## Docs G03.4 · AC-07 AC-08 AC-09 AC-15 CL-112 BK-14 DI-14 · 2026-12-31

Device verification remains open for G03.4. Check private record creation, replacement, removal and Save versus Discard. Keep ordinary Doc external links. Next check board return identity and capture ownership.

## Docs G03.3 · AC-07 AC-08 AC-09 AC-15 CL-112 BK-14 DI-14 · 2026-12-31

Device verification remains open for G03.3. Compare empty, stale, unavailable, nonempty and Reading on iPad. Confirm the first tap enters the correct board. Check the record picker next.

## Docs G03.2 · AC-07 AC-08 AC-09 AC-15 CL-112 BK-14 DI-14 · 2026-12-31

Device verification remains open for G03.2. Verify same-title originals and copies side by side, both handwriting modes, restored copies and independent previews. Keep the line-start slash rule from Build 339 despite Clip 11 showing Above/wh. Check the empty prompt next.

## Docs G03.1 · AC-07 AC-08 AC-09 AC-15 CL-112 BK-14 DI-14 · 2026-12-31

Device verification remains open for G03.1. Verify first tap, undo, permission and storage failure, record dismissal, nested navigation and explicit links. Next check the empty board appearance and the inline slash shown after Above.

## Docs G02.23 · DS-15 BM-20 DI-14 IX-19 UN-01 · 2026-12-31

Device verification remains open for G02.23. Exercise disk failure, Clear and retry, nested cancel and record save. Pending G02 device tests also include permission prompts, live drag redistribution, keyboard recovery, playback, reflow and visual comparison. Next G03 board entry.

## Docs G02.22 · DS-15 BM-20 IX-19 KA-06 · 2026-12-31

Device verification remains open for G02.22. Check corner strokes, Pencil and finger positions, clear, undo and reopening across rotation and resizing on iPad. Existing unsized markup has no original size to recover. Check write failure next.

## Docs G02.21 · DS-15 BM-20 DI-14 IX-19 UN-01 · 2026-12-31

Device verification remains open for G02.21. Check locking during caption edit, storage failure, Viewer return and Classic controls. Address markup dimensions next.

## Docs G02.20 · DI-12 DI-14 DI-16 IX-19 UN-01 · 2026-12-31

Device verification remains open for G02.20. Verify alert dismissal, nested record save and cancel, storage failure, Find refresh, typing and undo in both panes. Check photo edits next.

## Docs G02.19 · DI-12 DI-16 DI-22 IX-19 · 2026-12-31

Device verification remains open for G02.19. Compare the tile and row on iPad and check accessibility, reflow, narrow panes, asset replacement and unchanged export. Check stale rename and remove next.

## Docs G02.18 · DI-12 DI-14 DI-16 IX-19 · 2026-12-31

Device verification remains open for G02.18. Verify Quick Look fallback, PDF and Office thumbnails, VoiceOver, interruption, repeated taps and replacement while loading on iPad. Check the V12 tile next.

## Docs G02.17 · DI-01 DI-07 DI-14 DI-21 IX-19 · 2026-12-31

Device verification remains open for G02.17. Verify availability, cancellation, Unicode insertion and undo on real iPads in both panes and Collection pages. Review attachment actions next.

## Docs G02.16 · DI-01 DI-07 DI-14 DI-20 BM-20 IX-19 · 2026-12-31

Device verification remains open for G02.16. Verify iPad camera permission, orientation, capture limits, cancellation, storage failure and undo in both panes and nested record pages. Live Text follows.

## Docs G02.15 · DI-12 DI-14 IX-19 UN-01 · 2026-12-31

Device verification remains open for G02.15. Exercise rapid reload, cancelled connection, switch and return, undo deletion and same-title links in both panes. Verify retry and no stale error presentation.

## Docs G02.14 · DI-12 DI-14 IX-19 · 2026-12-31

Device verification remains open for G02.14. Verify network cancellation, redirect behavior, offline preservation and resource use under actual iPad connectivity.

## Docs G02.13 · DI-12 DI-14 DI-16 AC-15 IX-19 · 2026-12-31

Device verification remains open for G02.13. Test Quick Look with audio/video, stop and seek in the peer, permission interruption and same-owner keyboard return on iPad.

## Docs G02.12 · DI-12 DI-14 DI-16 BM-14 IT-12 · 2026-12-31

Device verification remains open for G02.12. Exercise Files provider transitions, offline retry, media availability and actual Quick Look and Share behavior on device.

## Docs G02.11 · BM-14 BM-16 BM-20 DI-07 DI-14 IT-08 · 2026-12-31

Device verification remains open for G02.11. Check real preview latency, crop, Pencil marks, finger tracking, bounds and cancellation. Neighbors reflow on committed drop. Continuous pre-drop redistribution remains unverified.

## Docs G02.10 · BM-14 BM-16 BM-20 DI-07 DI-14 IT-08 · 2026-12-31

Device verification remains open for G02.10. Verify touch tracking, edge cancellation, grouped to independent movement, autoscroll and Undo from tap and block modes on device.

## Docs G02.9 · BM-14 BM-16 BM-20 DI-07 DI-14 IT-08 · 2026-12-31

Device verification remains open for G02.9. Check exact lift size, marker visibility, tracking during autoscroll and reduced motion at 50 to 200 percent. Ordinary selected-image drag is a separate interaction.

## Docs G02.8 · BM-14 BM-16 BM-20 DI-07 DI-14 IT-08 · 2026-12-31

Device verification remains open for G02.8. Compare travelling divider, commit, cancellation, live lift appearance and separation onto an independent line in both panes.

## Docs G02.7 · BM-03 BM-14 BM-16 BM-18 BM-20 IX-19 · 2026-12-31

Device verification remains open for G02.7. Exercise first-lane taps and holds, swap, zoom, wrapped captions and continuous selection in both orientations.

## Docs G02.6 · BM-16 BM-20 DS-15 IX-19 BK-14 · 2026-12-31

Device verification remains open for G02.6. Verify low disk, retry, corrupted assets, Clear, undo, backup and relaunch with Pencil. This guards asset import, not later asynchronous note-write failure.

## Docs G02.5 · BM-16 BM-20 DS-15 IX-19 DI-14 · 2026-12-31

Device verification remains open for G02.5. Check viewer dismissal, rapid repeated taps, rotation, focus, caption keyboard and Markup return in both panes.

## Docs G02.4 · BM-16 BM-20 DS-15 IX-19 · 2026-12-31

Device verification remains open for G02.4. Compare all four corners and saved marks at 1× through 4×, rotation, pan limits and viewer return on iPad. No visual pass claimed.

## Docs G02.3 · BM-14 BM-16 BM-20 DI-07 DI-14 IT-08 · 2026-12-31

Device verification remains open for G02.3. Exercise the style panel and full-screen viewer, same-anchor ordering and PDF after partial row changes, Undo, Redo and reopen.

## Docs G02.2 · BM-14 BM-16 BM-20 DI-07 DI-14 IT-08 · 2026-12-31

Device verification remains open for G02.2. Compare crop and Fit behavior with the paired video and printed output. Verify actual narrow gutter, handle accessibility and caption overflow on device.

## Docs G02.1 · BM-14 BM-16 BM-20 DI-07 DI-14 IT-08 · 2026-12-31

Device verification remains open for G02.1. Compare live grouping, captions, PDF, constrained widths, delayed picker failure and one-step Undo. Next check pair sizing and drag reflow.

## Docs G01.20 · IX-07 IX-16 IX-17 IX-19 IX-25 BL-16 · 2026-12-31

Device verification remains open for G01.20. Check lazy loading, large library cost, updated sources after Refresh, same-page reveal, split focus and Back on iPad. Preview is a snapshot until refreshed.

## Docs G01.19 · IX-07 IX-16 IX-17 IX-19 IX-25 BL-16 · 2026-12-31

Device verification remains open for G01.19. Test unsaved incoming links, switching panes, interruption, restored drafts, Reading and same-title sources before enabling inline preview.

## Docs G01.18 · IX-11 IX-12 IX-13 IX-14 IX-19 IX-27 KA-08 · 2026-12-31

Device verification remains open for G01.18. Verify vertical scrolling, finger following, cancellation, RTL, VoiceOver, full swipe, focus and Trash confirmation on hardware. Width and motion are provisional.

## Docs G01.17 · IX-19 IX-27 IT-08 IT-09 IT-12 BK-14 · 2026-12-31

Device verification remains open for G01.17. Test same-name documents with different legacy paths, mounted transitions, print, cancel and Share via menu and swipe.

## Docs G01.16 · IX-19 IX-27 IT-08 IT-09 IT-12 BK-14 · 2026-12-31

Device verification remains open for G01.16. Connect row Share. Check preview, changed file rejection and cleanup in both panes with mixed assets and explicit backup.

## Docs G01.15 · IX-13 IX-14 IX-15 IX-19 IX-27 BK-14 · 2026-12-31

Device verification remains open for G01.15. Check marked text and failed flush, secondary favorite after close, ordinary undo, persistence after relaunch and alerts.

## Docs G01.14 · IX-13 IX-14 IX-15 IX-19 IX-27 BK-14 · 2026-12-31

Device verification remains open for G01.14. Exercise cancellation and retry from each row. Next add owner-local actions and swipe access. Check task alerts and backup after Trash and restore.

## Docs G01.13 · IX-13 IX-14 IX-15 IX-19 IX-27 BK-14 · 2026-12-31

Device verification remains open for G01.13. Connect sidebar controls and test failed publication, recovery, OCR, task alerts, backup and both mounted panes on Apple.

## Docs G01.12 · IX-16 IX-19 IX-20 IX-21 · 2026-12-31

Device verification remains open for G01.12. Check handoff under Quick Open and staggered four-finger entry beside both handwriting modes. Confirm no stale page or tag routes.

## Docs G01.11 · IX-16 IX-24 IX-25 · 2026-12-31

Device verification remains open for G01.11. Review narrow rail truncation, color and large Collection scan costs on device.

## Docs G01.10 · IX-16 IX-19 IX-24 IX-25 IX-26 · 2026-12-31

Device verification remains open for G01.10. Verify a live edit during Find, then Reading, Back and repeated rail close around the same record.

## Docs G01.9 · IX-16 IX-19 IX-24 IX-25 · 2026-12-31

Device verification remains open for G01.9. Exercise repeated placements, unavailable views and retry after recovery. Check notifications during a long scan.

## Docs G01.8 · IX-16 IX-19 IX-25 AC-15 · 2026-12-31

Device verification remains open for G01.8. Verify imported track ordering, playback and both list labels with a disposable Doc.

## Docs G01.7 · IX-11 IX-16 IX-19 IX-24 IX-25 IX-26 · 2026-12-31

Device verification remains open for G01.7. Check focus, contrast and highlight truncation on device and ensure body attributes and exported text stay unchanged.

## Docs G01.6 · IX-11 IX-16 IX-19 IX-24 IX-25 IX-26 · 2026-12-31

Device verification remains open for G01.6. Verify actual media jumps, file preview, audio, deleted attachments and links after reflow and Reading. Check table cells and attachment name highlighting separately.

## Docs G01.5 · IX-11 IX-16 IX-19 IX-24 IX-25 IX-26 · 2026-12-31

Device verification remains open for G01.5. Test repeated board text and a changed private payload in both panes. Confirm the correct parent Doc and no standalone board exposure.

## Docs G01.4 · IX-11 IX-16 IX-19 IX-20 IX-21 IX-25 · 2026-12-31

Device verification remains open for G01.4. Check four fingers, Command O, Return, Escape, hidden sections and both panes. New Tab opens a chooser. Home remains inside Docs.

## Docs G01.3 · IX-19 IX-20 IX-21 IX-22 IX-23 IX-25 · 2026-12-31

Device verification remains open for G01.3. Compare tag hierarchy with the reference on iPad. Verify arrow navigation, swap, two Docs, simultaneous panes and Reading. Next confirm related Quick Open scopes.

## Docs G01.2 · IX-11 IX-16 IX-19 IX-24 IX-25 IX-26 · 2026-12-31

Device verification remains open for G01.2. Check soft lines, stale heading tap during composition, renamed page, cell pages, fold state, Back and two rail closes on iPad.

## Docs G01.1 · IX-11 IX-16 IX-19 IX-24 IX-25 IX-26 · 2026-12-31

Device verification remains open for G01.1. Exercise End123 and repeated tags across rotation, loaded media and both panes. Check actual pin placement and large-query latency. Next check attachment and source targets.

## Docs F04.2 · TK-13 TK-16 TK-17 TK-27 IT-02 IT-03 IT-04 IT-15 WD-10 · 2026-12-31

Device verification remains open for F04.2. S01.1 blocks production activation until old writer and full transport proof. Other F04 proposals retain separate decisions. Proceed with independent G01 navigation and retrieval.

## Docs F04.1 · TK-13 TK-16 TK-17 TK-27 IT-02 IT-03 IT-04 IT-15 WD-10 · 2026-12-31

Device verification remains open for F04.1. Validate isolated backup contents and restore collisions next. Live Inbox remains gated on S01.1 and full transport proof.

## Docs S01.4 · IT-03 IT-04 CL-109 BK-14 IN-11 IT-15 BK-15 · 2026-12-31

Device verification remains open for S01.4. Run package and Apple suites and verify the actual old builds, folder, ZIP and single-file restore. F04 can exercise owner resolution on disposable data, with no writer enabled.

## Docs S01.3 · IT-03 IT-04 CL-109 BK-14 IN-11 IT-15 TK-13 TK-16 TK-17 WD-10 · 2026-12-31

Device verification remains open for S01.3. Check archived task IDs, attachments, reminder scheduling and notification denial in real builds. Next record the remaining document storage boundaries.

## Docs S01.2 · IT-03 IT-04 CL-109 BK-14 IN-11 IT-15 CL-114 CL-112 · 2026-12-31

Device verification remains open for S01.2. Run both Collection recovery fixtures on Apple. Check an actual old build and provider interruption. Next classify remaining task and editor proposals.

## Docs S01.1 · IT-03 IT-04 CL-109 BK-14 IN-11 IT-15 TK-16 TK-17 · 2026-12-31

Device verification remains open for S01.1. Next check each Collection and Docs extension against old writers and full backup paths. Keep unproven Inbox, Logbook and recurrence writes disabled.

## Docs F03.18 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-16 TK-22 · 2026-12-31

Device verification remains open for F03.18. Test all three destinations and failure recovery across DST. Outstanding F03 proof includes day anchor versus exact scroll, drop delivery, keyboard, visual match and physical pane behavior. Next S01 before F04.

## Docs F03.17 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-11 TK-19 · 2026-12-31

Device verification remains open for F03.17. Check live peer edits, timing of refresh, large library cost, nested jumps, cancellation, accessibility and handoff. No external owner edits in the inline card.

## Docs F03.16 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-16 TK-22 · 2026-12-31

Device verification remains open for F03.16. Physical proof needed for List drop delivery, scrolling, drag cancellation, confirmation, VoiceOver, stale drop and split windows. Compare against the day picker route.

## Docs F03.15 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-13 · 2026-12-31

Device verification remains open for F03.15. Exercise /time, date-only and timed links at DST, undo, export and selection in both panes. Check exact badge styling separately.

## Docs F03.14 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-16 TK-22 · 2026-12-31

Device verification remains open for F03.14. Compare legacy note bytes before editor edits, title and completion changes between load and jump, nested owner highlight, both panes and keyboard return.

## Calendar navigation · WD-12 · 2026-12-31

Separate GAP-10 boundary in docs-planning-contract.md still applies to Library Home Quick Actions. Today’s shortcut currently uses the first restored Daily Note and New Task opens Calendar. This scope covers the Calendar and Daily Note pickers. Keep the Home shortcut discrepancy visible for disposition.

## Docs F03.13 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-16 · 2026-12-31

Device verification remains open for F03.13. Compare typography, thumbnail crop and duplicate titles on iPad. Check large libraries, missing covers, stale previews and scrolling.

## Docs F03.12 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-16 · 2026-12-31

Device verification remains open for F03.12. Confirm exact source highlight, return card and keyboard on iPad. Check long lists and both orientations. Restores a card anchor rather than a pixel offset inside a long card.

## Docs F03.11 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-16 TK-26 · 2026-12-31

Device verification remains open for F03.11. Check device time zone changes, stale owner, independent reminders and deadlines, and calendar destination after save.

## Docs F03.10 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 WD-16 TK-26 · 2026-12-31

Device verification remains open for F03.10. Check partial reads, disabled filters, cancel and stale final owner, same-title rows and recovery after a failed save. Rescheduling follows separately.

## Docs F03.9 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 TK-22 · 2026-12-31

Device verification remains open for F03.9. Check Cancel, save, stale title retry, links, large text layout, editor dismissal and exact source highlight.

## Docs F03.8 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 TK-22 · 2026-12-31

Device verification remains open for F03.8. Check both completed disclosures after a write, reminder cancellation, narrow layouts, Dynamic Type and failed write recovery.

## Docs F03.7 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 TK-22 · 2026-12-31

Device verification remains open for F03.7. Check narrow sheet versus popover, selected weekday and same-title nested tasks. Editor Calendar uses live source navigation.

## Docs F03.6 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 TK-24 · 2026-12-31

Device verification remains open for F03.6. Test two quick appends, failed writes and navigation after save. New Daily Note creation still follows the Daily workflow.

## Docs F03.5 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 TK-22 · 2026-12-31

Device verification remains open for F03.5. Check rollover after midnight, a zone change and reopening. Inline Daily Note cross-owner projection remains separate.

## Docs F03.4 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 · 2026-12-31

Device verification remains open for F03.4. Check all eight visibility combinations, two windows, system locale changes and date picker week starts on iPad.

## Docs F03.3 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 · 2026-12-31

Device verification remains open for F03.3. Next handle calendar preferences. Verify restored duplicates, inactive panes, missing templates and rapid date changes.

## Docs F03.2 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 · 2026-12-31

Device verification remains open for F03.2. Next provide day menus and preferences. Compare matched heights, date selection, keyboard, large text and day-level return on iPad.

## Docs F03.1 · WD-04 WD-07 WD-09 WD-12 WD-14 WD-15 TK-23 IT-01 · 2026-12-31

Device verification remains open for F03.1. Next connect day cards. Verify Sunday and Monday starts, restore, DST, skipped dates and no implicit notes.

## Docs F02.17 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-21 · 2026-12-31

Device verification remains open for F02.17. Next work through Calendar and Daily Notes. Test keys with hardware, pending sheets, split focus, device language and Reading.

## Docs F02.16 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-09 · 2026-12-31

Device verification remains open for F02.16. Next verify task shortcuts. Compare matched sizes, VoiceOver, Dynamic Type, translated dates and long text on Apple.

## Docs F02.15 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-09 · 2026-12-31

Device verification remains open for F02.15. Next verify compact dates and shortcut access. Profile large RTF notes, colors, links, dark mode and Dynamic Type on Apple.

## Docs F02.14 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-09 BK-14 · 2026-12-31

Device verification remains open for F02.14. Next refine task appearance and shortcuts. Verify failures, title validation, restore, index and reminder routing.

## Docs F02.13 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-09 TK-26 BK-14 · 2026-12-31

Device verification remains open for F02.13. Next cover explicit new-document moves. Exercise links, competing destination edits, backup and failure recovery.

## Docs F02.12 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-09 TK-26 · 2026-12-31

Device verification remains open for F02.12. Next connect moves between owners. Verify links, locked placements, paste, date filtering and offline restore.

## Docs F02.11 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-26 BK-14 · 2026-12-31

Device verification remains open for F02.11. Next verify duplicate and move paths and visual details. Test VoiceOver, narrow width, cross-midnight selection and forced write failures on Apple.

## Docs F02.10 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-26 BK-14 · 2026-12-31

Device verification remains open for F02.10. Next enable scoped multi-selection. Verify link preservation, competing edits, alerts, failure and publication latency on Apple.

## Docs F02.9 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-25 · 2026-12-31

Device verification remains open for F02.9. Next add scoped multi-selection. Check scene restoration, separate windows, large source menus and label clipping in narrow Split.

## Docs F02.8 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-21 · 2026-12-31

Device verification remains open for F02.8. Next add pinning and multi-selection. Verify destination switching and compact keyboard recovery. Inbox remains behind S01.

## Docs F02.7 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 IT-01 TK-13 · 2026-12-31

Device verification remains open for F02.7. Next add searchable destinations. Check date picker size, selected date, compact adaptation, rollover and denied notification rights.

## Docs F02.6 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-21 · 2026-12-31

Device verification remains open for F02.6. Next add compact date choices and searchable destinations. Test Create & Open, keyboard, unavailable sources and return on iPad.

## Docs F02.5 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 TK-16 · 2026-12-31

Device verification remains open for F02.5. Next add task creation within a source group. Test interrupted edits, keyboard behavior and alert delivery on iPad.

## Docs F02.4 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 BK-14 TK-15 · 2026-12-31

Device verification remains open for F02.4. Next present a local task editor. Test latency, double taps, failure, reminder removal and restoration and both handwriting modes after backup.

## Docs F02.3 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 BK-14 IT-03 · 2026-12-31

Device verification remains open for F02.3. Next wire the Library-only completion control. Measure link cache rebuild and write latency. Verify failure recovery, active editors and backup.

## Docs F02.2 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 · 2026-12-31

Device verification remains open for F02.2. Next verify and implement direct list completion against a fresh library owner. Check labels, dynamic type, dark contrast, VoiceOver and narrow pane scrolling.

## Docs F02.1 · TK-08 TK-11 TK-19 TK-22 TK-23 TK-24 · 2026-12-31

Device verification remains open for F02.1. Next build the filter strip with all existing filters and completed recovery. Check VoiceOver and large-type headings and duplicate names.

## Docs F01.5 · TK-07 TK-10 TK-12 TK-21 IT-01 TK-08 TK-09 TK-19 · 2026-12-31

Device verification remains open for F01.5. Proceed to F02. Verify notification source, first edit and sidebar focus on iPad. Test legacy save and undo, both time zones and both handwriting modes.

## Docs F01.4 · TK-07 TK-10 TK-12 TK-21 IT-01 TK-08 TK-19 · 2026-12-31

Device verification remains open for F01.4. Next share the marker reader between sidebar and task results. Verify attributed RTF, shifts, undo and read-only in both pane roles.

## Docs F01.3 · TK-07 TK-10 TK-12 TK-21 IT-01 TK-13 TK-14 TK-15 TK-16 TK-17 TK-22 · 2026-12-31

Device verification remains open for F01.3. Next align native and legacy task recognition. Test notification denial, late callbacks, taps and membership changes.

## Docs F01.2 · TK-07 TK-10 TK-12 TK-21 IT-01 · 2026-12-31

Device verification remains open for F01.2. Next compare inspector and library markers and reminders. Check nested return in both pane roles.

## Docs F01.1 · TK-07 TK-10 TK-12 TK-21 IT-01 · 2026-12-31

Device verification remains open for F01.1. Next add nested page identity. Verify failed reads, alerts, retry and cancelled scans on Apple.

## Docs E04.8 · CL-100 CL-102 CL-103 CL-105 CL-110 · 2026-12-31

Device verification remains open for E04.8. Check 70/45 totals, large data search timing, compact and expanded results, All and Any logic and clearing search in each pane. Reciprocal external links, durable position and width remain gated at S01. Proceed to F01.

## Docs E04.7 · CL-100 CL-102 CL-103 CL-105 CL-110 · 2026-12-31

Device verification remains open for E04.7. Test removal while open in the peer pane, field draft cancellation and explicit saves. Verify in-memory fields created inside a record before parent Save. Cross-Collection reciprocal writes remain behind S01.

## Docs E04.6 · CL-100 CL-102 CL-103 CL-105 CL-110 · 2026-12-31

Device verification remains open for E04.6. Check a peer edit, empty or duplicate name, failed write, user cancellation, Add Field and Edit Field from both presentations. Next reject missing field identities.

## Docs E04.5 · CL-100 CL-102 CL-103 CL-105 CL-110 · 2026-12-31

Device verification remains open for E04.5. Confirm UIKit popover outside taps, swipe dismissal, keyboard Cancel, nested filter sheets, peer changes, no-op and failed commits on iPad. Do not infer native callback delivery from the portable checks.

## Docs E04.4 · CL-100 CL-102 CL-103 CL-105 CL-110 CL-104 CL-107 · 2026-12-31

Device verification remains open for E04.4. Exercise regular, compact and accessibility expansion, rotation and return. Check file revision before and after Reading Mode, then verify editing still works on exit. Outside dismissal remains.

## Docs E04.3 · CL-100 CL-102 CL-103 CL-105 CL-110 · 2026-12-31

Device verification remains open for E04.3. Verify iPad pointer and finger anchors, placement and rotation, keyboard clearance, field handoff and layout changes. Next handle attempted outside dismissal of a changed draft.

## Docs E04.2 · CL-100 CL-102 CL-103 CL-105 CL-110 · 2026-12-31

Device verification remains open for E04.2. Check V23 Cancel, Save, add field, peer change, disabled busy state and reversible layout switch. Test outside dismissal and preserved fields in both panes.

## Docs E04.1 · CL-100 CL-102 CL-103 CL-105 CL-110 · 2026-12-31

Device verification remains open for E04.1. Test two panes and two saved views, peer changes, failed writes and unchanged history. Next preserve layout changes during the Kanban prompt and guard interactive dismissal.

## Docs E03.7 · CL-99 CL-101 CL-109 CL-111 CL-112 CL-113 AC-15 · 2026-12-31

Device verification remains open for E03.7. Check real permission grants, denial, cancellation, audio interruptions, nested boards, competing panes and retry after failed import. Apple execution and visual checks remain. Proceed to E04 view controls.

## Docs E03.6 · CL-99 CL-101 CL-109 CL-111 CL-112 CL-113 · 2026-12-31

Device verification remains open for E03.6. Exercise transient low storage, malformed body, valid retry and navigation, then check that disk and backup contents are unchanged. Verify nested child edits, audio and board transitions on Apple.

## Docs E03.5 · CL-99 CL-101 CL-109 CL-111 CL-112 CL-113 · 2026-12-31

Device verification remains open for E03.5. Test formula, cell, slash, picker, child page and marked-text transitions with Save, Delete, Cancel, previous and next. Ensure the warning clears on resolution and first type remains usable.

## Docs E03.4 · CL-99 CL-101 CL-109 CL-111 CL-112 CL-113 BK-05 BK-14 · 2026-12-31

Device verification remains open for E03.4. Use a disposable connected folder for pending and in-flight sync. Edit nested Collections, board and audio, cancel and save, restore and compare complete manifests. Verify both handwriting notes and unrelated library edits survive. Roll back only with nested draft sync disabled.

## Docs E03.3 · CL-99 CL-101 CL-109 CL-111 CL-112 CL-113 · 2026-12-31

Device verification remains open for E03.3. Test sort, search, group changes, multi-choice repeats, previous/next, deletion and cancel on both presentations. Next verify draft isolation, failure handling, nested metadata and asset ownership.

## Docs E03.2 · CL-99 CL-101 CL-109 CL-111 CL-112 CL-113 · 2026-12-31

Device verification remains open for E03.2. Check paging through multi-choice memberships from both presentations. Test save after a search match disappears and after the original group changes. Confirm selection and return on iPad.

## Docs E03.1 · CL-99 CL-101 CL-109 CL-111 CL-112 CL-113 · 2026-12-31

Device verification remains open for E03.1. Check first hardware and touch input, title to body, board return and nested navigation on iPad. Keep existing record opens free of forced focus. Next reconcile navigation with visible rows.

## Docs E02.8 · CL-99 CL-100 CL-103 CL-105 CL-107 CL-114 · 2026-12-31

Device verification remains open for E02.8. Compare V25 at accessibility sizes, long tags, sparse fields, press, VoiceOver, movement and count labels. Verify Apple builds, guide timing and session ordering. S01 owns durable width and order decisions. Continue E03 record lifecycle.

## Docs E02.7 · CL-99 CL-100 CL-103 CL-105 CL-107 CL-114 · 2026-12-31

Device verification remains open for E02.7. Verify repeated memberships, guide, cancellation, clear confirmation and filtered lane changes across panes. Same-lane position stays local pending S01. Check sparse Board fields next.

## Docs E02.6 · CL-99 CL-100 CL-103 CL-105 CL-107 CL-114 · 2026-12-31

Device verification remains open for E02.6. Verify V25 timing and line position, cancellation, read-only interaction, Library interoperation, selection, VoiceOver and lane changes on device. Same-lane placement and card fields remain.

## Docs E02.5 · CL-99 CL-100 CL-103 CL-105 CL-107 CL-114 · 2026-12-31

Device verification remains open for E02.5. Verify native lift and edge scrolling, guide, context menu coexistence, cancellation, sorted state, split isolation and return after edits. Next check Board lane and card targets.

## Docs E02.4 · CL-99 CL-100 CL-103 CL-105 CL-107 CL-114 · 2026-12-31

Device verification remains open for E02.4. Check visible order across expansion and both panes. Drag guide and lane targets next. Durable order and widths remain gated on S01.

## Docs E02.3 · CL-99 CL-100 CL-103 CL-105 CL-107 · 2026-12-31

Device verification remains open for E02.3. Check horizontal scrolling and divider arbitration, rotation, RTL, VoiceOver, cancellation, expansion and adjacent panes. Row and Board positioning remain.

## Docs E02.2 · CL-99 CL-100 CL-103 CL-105 CL-107 · 2026-12-31

Device verification remains open for E02.2. Compare V23 filtering and grouping, header menus, relation limits, cancel, stale saves, Undo and sibling views. Resizing and row positioning remain.

## Docs E02.1 · CL-99 CL-100 CL-103 CL-105 CL-107 · 2026-12-31

Device verification remains open for E02.1. Check focus, keyboard, relation sheets, stale and failed saves, history and filtered returns. Header, sizing and movement remain.

## Docs E01.5 · CL-96 CL-102 CL-104 CL-108 CL-110 · 2026-12-31

Device verification remains open for E01.5. Verify touch, pointer, VoiceOver focus, scroll cancellation, first open and paired Gallery endpoints on device. Next compare table property interaction and Kanban.

## Docs E01.4 · CL-96 CL-102 CL-104 CL-108 CL-110 · 2026-12-31

Device verification remains open for E01.4. Verify narrow cards, many choices, long titles, accessibility and field visibility under search. Check pressed and selected states next.

## Docs E01.3 · CL-96 CL-102 CL-104 CL-108 CL-109 · 2026-12-31

Device verification remains open for E01.3. Compare portrait and landscape covers, replacement and first image fallback under scrolling, selection and title clearance in both panes. Check bounded decode and memory on device.

## Docs E01.2 · CL-96 CL-102 CL-104 CL-108 CL-110 · 2026-12-31

Device verification remains open for E01.2. Paired native Small and Large captures with the same viewport, records and fields remain required. Compare cover crop, long fields, width changes, measured heights and accessibility stacking on device.

## Docs E01.1 · CL-96 CL-102 CL-104 CL-108 CL-98 ST-07 · 2026-12-31

Device verification remains open for E01.1. Exercise real delayed storage, keyboard exit, pane switches, retry and first tap for all layouts. Verify crash and handwriting sentinels. Compare Gallery sizing next.

## Docs D03.4 · DT-20 DT-21 DT-22 DT-24 BL-17 DT-03 · 2026-12-31

Device verification remains open for D03.4. Check timing, clipboard, formula remapping, nested page identity and confirmation on device. Check repeated top confirmations and ordinary bottom messages with the keyboard open. Check Collection insertion and gallery next.

## Docs D03.3 · DT-20 DT-21 DT-22 DT-24 BL-17 DT-02 · 2026-12-31

Device verification remains open for D03.3. Try same and other table paste after refusal, Cut then Paste twice, duplicate pages and explicit links in each pane. Verify copy feedback.

## Docs D03.2 · DT-20 DT-21 DT-22 DT-24 BL-17 · 2026-12-31

Device verification remains open for D03.2. Test both entry points, dismissal and keyboard on real iPad, narrow and wide columns, mixed text, save failure, Undo and explicit page open. Check copy, cut and paste next.

## Docs D03.1 · DT-20 DT-21 DT-22 DT-24 BL-17 · 2026-12-31

Device verification remains open for D03.1. Verify immediate Open, first child character, Back after scrolling, Outline jumps, Undo and rich editing from nested record pages. Compare naming a new page in its cell with Clip 14.

## Docs D02.4 · DT-03 DT-04 DT-14 DT-15 DT-19 DT-23 DT-26 DT-06 · 2026-12-31

Device verification remains open for D02.4. Compare preview and committed color, typography, number format, currency and header switches on real custom paper, including both panes, large type, Cancel and Undo. Check cell page copy next.

## Docs D02.3 · DT-03 DT-04 DT-14 DT-15 DT-19 DT-23 DT-26 · 2026-12-31

Device verification remains open for D02.3. Verify typed prefixes, hardware arrows and Tab with IME composition, short keyboard bounds, context help and status. Compare formatting previews next.

## Docs D02.2 · DT-03 DT-04 DT-14 DT-15 DT-19 DT-23 DT-26 · 2026-12-31

Device verification remains open for D02.2. Check wide-grid scrolling, typed references, drag cancellation, non-color cues, accessibility, formula suggestions and keyboard navigation.

## Docs D02.1 · DT-03 DT-04 DT-14 DT-15 DT-19 DT-23 DT-26 · 2026-12-31

Device verification remains open for D02.1. Verify range versus separate taps, keyboard dismissal, accessibility names, result wrapping, rotation, grip clamp and source position on an iPad.

## Docs D01.5 · DT-01 DT-06 DT-07 DT-12 DT-17 DT-18 DT-25 DT-09 · 2026-12-31

Device verification remains open for D01.5. Check moving and widening in both orientations, cancellation and final caret after a drop. Compare stroke with the recording on device. Continue with formula references and formatting.

## Docs D01.4 · DT-01 DT-06 DT-07 DT-12 DT-17 DT-18 DT-25 DT-13 · 2026-12-31

Device verification remains open for D01.4. Exercise the inspector in narrow and regular panes, compare focus and disabled actions, test range membership, removal and Undo with keyboard visible.

## Docs D01.3 · DT-01 DT-06 DT-07 DT-12 DT-17 DT-18 DT-25 DT-09 · 2026-12-31

Device verification remains open for D01.3. Compare tinted paper, custom borders, single and multiple selections, sticky rail and custom column sizes at several zoom levels. Verify table action visibility.

## Docs D01.2 · DT-01 DT-06 DT-07 DT-12 DT-17 DT-18 DT-25 DT-13 DT-20 · 2026-12-31

Device verification remains open for D01.2. Verify first character, keyboard, range handles, drag cancellation, document focus and Undo on iPad. Compare grid rules on custom paper.

## Docs D01.1 · DT-01 DT-06 DT-07 DT-12 DT-17 DT-18 DT-25 DS-18 · 2026-12-31

Device verification remains open for D01.1. Verify new and existing tables on device and compare the cell and whole selection states. Inspect paper, grid lines and header tint next.

## Docs C03.15 · TK-01 TK-03 TK-04 TK-05 TK-06 TK-20 WD-07 · 2026-12-31

Device verification remains open for C03.15. Compare touch, keyboard and VoiceOver traversal, accessibility text, closing with Back, and nested pages. Check both entry paths and example insertion in each pane.

## Docs C03.14 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Device verification remains open for C03.14. Check both versions from slash and plus in all panes, then two independent inserts and Undo. Next work is gallery preview and insertion checks.

## Docs C03.13 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Device verification remains open for C03.13. Check both versions from slash and plus in all panes, then two independent inserts and Undo. Next work is Personal Journal.

## Docs C03.12 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Device verification remains open for C03.12. Check both versions from slash and plus in all panes, then two independent inserts and Undo. Next work is Household List.

## Docs C03.11 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Device verification remains open for C03.11. Check both versions from slash and plus in all panes, then two independent inserts and Undo. Next work is Portfolio.

## Docs C03.10 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Device verification remains open for C03.10. Check both versions from slash and plus in all panes, then two independent inserts and Undo. Next work is Trip Planner.

## Docs C03.9 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Device verification remains open for C03.9. Check both versions from slash and plus in all panes, then two independent inserts and Undo. Next work is Project Tracker.

## Docs C03.8 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Device verification remains open for C03.8. Check both versions from slash and plus in all panes, then two independent inserts and Undo. Next work is Daily Plan.

## Docs C03.7 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Device verification remains open for C03.7. Check both versions from slash and plus in all panes, then two independent inserts and Undo. Next work is Reading Log.

## Docs C03.6 · TK-01 TK-04 TK-05 TK-20 · 2026-12-31

Device verification remains open for C03.6. Check slash and plus previews, insertion, competing edits and Undo. Weekly Review is next.

## Docs C03.5 · TK-01 TK-04 TK-05 TK-20 WD-07 · 2026-12-31

Device verification remains open for C03.5. Run the formula engine and inspect nested insertion and export on Apple. Upgrade meeting, review and reading templates next.

## Docs C03.4 · TK-01 TK-04 TK-05 TK-20 WD-07 · 2026-12-31

Device verification remains open for C03.4. Verify the live task projection, wrapping on narrow widths, two insertions, one Undo each and the Daily default. Continue with planned and actual expenses.

## Docs C03.3 · TK-01 TK-04 TK-05 TK-20 WD-07 · 2026-12-31

Device verification remains open for C03.3. Verify insertion at an emoji boundary, editing period inputs, accessibility, independent copies and one Undo. Revision Schedule is next.

## Docs C03.2 · TK-02 TK-03 TK-04 TK-05 TK-06 TK-20 WD-07 · 2026-12-31

Device verification remains open for C03.2. Verify shared links, stale note and selection handling, cancel during image preparation and single Undo. User preview is text and table based with photo and Collection counts. Continue with Lab Report.

## Docs C03.1 · TK-01 TK-04 TK-05 TK-06 TK-20 WD-07 · 2026-12-31

Device verification remains open for C03.1. Check Back, Cancel, actual grid, one Undo, stale caret and nested Split insertion. Add equivalent personal-template review before upgrading each built-in.

## Docs C02.9 · DS-13 DS-04 DI-19 DS-17 · 2026-12-31

Device verification remains open for C02.9. Verify live light and dark designs and the narrower samples, including overrides after Undo. Decorative image tape remains outside the eight current styles. Continue C03 with built-in template insertion and examples.

## Docs C02.8 · DS-25 DS-06 DS-13 DS-24 · 2026-12-31

Device verification remains open for C02.8. Verify the actual three cover designs on iPad and in exported sheets. Exercise Cancel, Undo and all backup paths. Inspect separator previews and remaining controls.

## Docs C02.7 · DS-04 DS-06 DS-13 DS-17 DS-24 · 2026-12-31

Device verification remains open for C02.7. Review the three first examples on Apple before signing off the catalog. Original header treatments and richer divider controls still need work. Keep all visual results open.

## Docs C02.6 · DS-24 DS-06 DS-13 DS-04 · 2026-12-31

Device verification remains open for C02.6. Exercise slow loads, both panes, Reset during decoding, removal, cancellation and reuse of the same photo. Confirm loading controls recover and no stale save occurs.

## Docs C02.5 · DS-06 DS-13 IT-10 IT-13 · 2026-12-31

Device verification remains open for C02.5. Inspect PDF and PNG crop at both limits and midpoint, with a missing photo and in scoped exports. Check dated and ordinary pages.

## Docs C02.4 · DS-13 DS-04 IT-10 IT-13 · 2026-12-31

Device verification remains open for C02.4. Verify reviewed payload pixels, text contrast and page fill after switching formats. Check cover crop and vertical position next.

## Docs C02.3 · DS-04 DS-06 DS-13 DS-17 DS-24 · 2026-12-31

Device verification remains open for C02.3. Compare all three in print and on device. Inspect linked text, chips and code separately. Existing body restyling remains opt-in.

## Docs C02.2 · DS-04 DS-13 DS-17 DS-24 · 2026-12-31

Device verification remains open for C02.2. Compare light and dark tiles and accessibility text against live applied styles. Review the three exemplars before expanding.

## Docs C02.1 · DS-04 DS-06 DS-13 DS-17 DS-24 · 2026-12-31

Device verification remains open for C02.1. Check identical preset Apply with keyboard history, custom photos and dated Docs. Compare V07 and V51 gallery measurements next.

## Docs B06.4 · DS-18 BM-20 IT-10 AC-11 · 2026-12-31

Device verification remains open for B06.4. Compare page starts for uneven groups, text and oversized tables. PDF caption placement, paragraph metrics and table wrapping still differ from the editor. Apple checks remain open.

## Docs B06.3 · DS-19 DS-18 AC-10 AC-11 · 2026-12-31

Device verification remains open for B06.3. Compare the live first and subsequent cuts with Clip 06. Check Pages at successive boundaries and print after upstream changes.

## Docs B06.2 · DS-18 AC-11 IT-05 · 2026-12-31

Device verification remains open for B06.2. Compare the printed pair and triplet at the last fitting line and one point later. Check opening motion next.

## Docs B06.1 · DS-18 DS-19 AC-10 AC-11 IT-05 · 2026-12-31

Device verification remains open for B06.1. Next align PDF caption measurement with its actual rendering and verify long caption pagination. Require paired preview, PDF and print, exact boundaries, fit and device comparisons.

## Docs B05.15 · BL-15 DS-23 DS-08 · 2026-12-31

Device verification remains open for B05.15. Check nested disclosure, rotation, Reduce Motion, first input and folds on hardware. Continue B06 preview and print page boundaries.

## Docs B05.14 · BL-15 DS-23 DI-12 · 2026-12-31

Device verification remains open for B05.14. Verify the three placements in expanded and folded states, undo, backup and reopen. Next compare empty disclosure prompts and nested guides.

## Docs B05.13 · DS-23 BL-15 BM-09 · 2026-12-31

Device verification remains open for B05.13. Verify actual native handles, composition, undo, Style dismissal, folding with a focused peer and rapid reversal. Next match the empty toggle child prompt and guide.

## Docs B05.12 · BL-07 BL-13 BL-15 KA-06 · 2026-12-31

Device verification remains open for B05.12. Verify frame timing, rapid reversal, late overlay publication, tall pages, both panes and Release memory on device. Next review disclosure and depth behavior.

## Docs B05.11 · BL-07 BL-14 BL-17 BM-03 · 2026-12-31

Device verification remains open for B05.11. Verify real thumbnail cache, captions, missing assets, large pages, selection bounds, VoiceOver and live reflow. Next B05 Back transition.

## Docs B05.10 · BL-14 BM-20 BK-14 · 2026-12-31

Device verification remains open for B05.10. Check actual preview, photo cancellation, references after cleanup and backup, both Split positions, VoiceOver and short heights. Next compare the plain page preview and Back transition.

## Docs B05.9 · BL-14 DS-08 BK-14 · 2026-12-31

Device verification remains open for B05.9. Verify Files and Photos delays, retry, cancellation, rotation and saved asset identity on iPad. Next improve the local background picker. New saved color variants stay with S01 compatibility work.

## Docs B05.8 · BL-14 DS-08 DS-09 · 2026-12-31

Device verification remains open for B05.8. Verify real touch arbitration, Apply, VoiceOver, keyboard and all five sizes. Next compare and protect background selection.

## Docs B05.7 · BL-14 BL-17 DS-08 · 2026-12-31

Device verification remains open for B05.7. Next compare and implement configuration choices and backgrounds. Check actual thumbnails, page content, motion preferences and archive round trips.

## Docs B05.6 · BL-14 BM-20 DS-08 · 2026-12-31

Device verification remains open for B05.6. Check image cropping, long titles, empty and missing assets, old stacks, VoiceOver and Apply on iPad. Next compare Book and Sticky Note treatments.

## Docs B05.5 · BL-14 BM-16 BM-20 · 2026-12-31

Device verification remains open for B05.5. Next B05.6 gallery layout. Check real ordered photo insertion, swaps, reopening, nested previews and PDF on iPad.

## Docs B05.4 · BL-14 BL-17 DS-08 · 2026-12-31

Device verification remains open for B05.4. Confirm popover focus, VoiceOver, Reduce Motion, draft cancellation and Apply on device. Next B05.5 gallery previews.

## Docs B05.3 · BL-07 BL-13 BL-17 BM-10 · 2026-12-31

Device verification remains open for B05.3. Verify first typing and multiline paste, active keyboard, title editing, cancelled entry, record/cell destinations, page fit, and IME on iPad. Next compare horizontal navigation and card options.

## Docs B05.2 · BL-07 BL-13 BL-17 BM-10 · 2026-12-31

Device verification remains open for B05.2. Next B05.3 bind this boundary to the live editor and explicit insertion. Verify focus, paste, IME, Undo and no mutation on opening.

## Docs B05.1 · BL-07 BL-13 BL-17 DS-09 · 2026-12-31

Device verification remains open for B05.1. Verify keyboard on and off across six levels, rapid Back, pane switches, table and record entry. Compare horizontal travel separately. Next check first-open behavior on pages with only structured children.

## Docs B04.20 · DS-02 DS-22 DS-23 · 2026-12-31

Device verification remains open for B04.20. Check list changes, Back, IME, VoiceOver and nested disclosure on device. Next B05 page creation and return routing. Full B04 interaction and comparison approval remains open.

## Docs B04.19 · DS-22 DS-11 BM-09 · 2026-12-31

Device verification remains open for B04.19. Check typing after style changes, link edges, composition and heading Return on device. Next review list-state indicators.

## Docs B04.18 · DS-08 DS-11 DS-20 · 2026-12-31

Device verification remains open for B04.18. Verify compact popovers, selection retention, highlights, custom picker dismissal and color adaptation on iPad. Continue B04 command coverage.

## Docs B04.17 · DS-11 DS-22 DS-20 · 2026-12-31

Device verification remains open for B04.17. Next B04.18 highlight popover. Confirm colors, target width and VoiceOver in narrow panes and light or dark paper.

## Docs B04.16 · BL-16 DS-11 DI-02 DI-03 · 2026-12-31

Device verification remains open for B04.16. Next B04.17 writing palette. Verify actual keyboard event arbitration, arrows, Escape and VoiceOver on iPad.

## Docs B04.15 · BL-16 DS-11 DI-03 BM-09 · 2026-12-31

Device verification remains open for B04.15. Next B04.16 hardware navigation for mentions. Verify dismissal, selection, typing latency and undo in deeply nested and split Docs.

## Docs B04.14 · BL-16 DS-11 DI-03 · 2026-12-31

Device verification remains open for B04.14. Next B04.15 connect the lookup model to the body and verify selection, cancellation and typing on device.

## Docs B04.13 · BL-16 DS-11 DI-03 · 2026-12-31

Device verification remains open for B04.13. Next B04.14 typed mention discovery. Inline rendering beyond the supported TeX subset remains tracked by G04 and S03. Verify cancellation, keyboard return and stale pane rejection on iPad.

## Docs B04.12 · DI-02 DI-09 DI-01 · 2026-12-31

Device verification remains open for B04.12. Next B04.13 inline notation and mention entry. Check plus and slash query transitions, scroll position, IME, focus and Split on iPad.

## Docs B04.11 · DI-01 DI-02 DI-05 DI-09 · 2026-12-31

Device verification remains open for B04.11. Next B04.12 category and query recovery. Compare live tap targets, Reduce Motion, scrolling and keyboard focus. Remaining commands require separate evidence.

## Docs B04.10 · DI-01 DI-02 DI-05 DI-09 KA-06 · 2026-12-31

Device verification remains open for B04.10. Next B04 slash and contextual ranking. G02 owns camera and Live Text. Check native menu size, ordering, scrolling, hardware keys, Pencil and pane isolation on device. Restore the previous button to roll back this entry point.

## Docs B04.9 · DI-17 DI-03 IX-23 BM-09 · 2026-12-31

Device verification remains open for B04.9. Next B04.10 command discovery. Check autocorrection, keyboard, copy, export, inline equations and internal mention workflows.

## Docs B04.8 · AC-01 AC-16 DI-03 DI-17 DI-18 · 2026-12-31

Device verification remains open for B04.8. Next B04.9 inline links. Verify smart punctuation, pasted code, source fidelity, history and Split keyboard transfer on iPad.

## Docs B04.7 · DI-06 DI-03 DI-10 BM-09 · 2026-12-31

Device verification remains open for B04.7. Next B04.8 typed code fences. Verify fast typing into the nested child and cancellation during a pane switch.

## Docs B04.6 · DS-19 DI-19 DI-06 BM-09 · 2026-12-31

Device verification remains open for B04.6. Next B04.7 typed toggle and code. Test rapid NEXT, interruption, rejection and physical page separation, including nested routes.

## Docs B04.5 · DI-19 DS-12 DS-13 DI-18 · 2026-12-31

Device verification remains open for B04.5. Next B04.6 typed page break. Check iPad autocorrection of hyphens, RTL, export and ornament interaction. The editable three dots lack attachment selection.

## Docs B04.4 · DS-12 DS-13 DI-18 · 2026-12-31

Device verification remains open for B04.4. Next B04.5 typed divider shortcuts. Compare widths, rotation, style preview, undo and reopen in both panes.

## Docs B04.3 · DI-18 BM-09 DI-02 DS-20 · 2026-12-31

Device verification remains open for B04.3. Next B04.4 typed separators. Verify quote styling, heading exit, completed tasks, numbering and iPad input. Persistent number pinning across later list rewrites is still open.

## Docs B04.2 · DI-17 BM-09 DI-02 DS-20 · 2026-12-31

Device verification remains open for B04.2. Next B04.3 line prefixes. Verify composition, paste, nested ranges, dark contrast, hardware and software keyboard.

## Docs B04.1 · BM-03 BM-09 BM-21 DI-10 · 2026-12-31

Device verification remains open for B04.1. Next B04.2 delimiter shortcuts. Verify the actual recognizer, both directions, protected inputs and undo on iPad.

## Docs C01.6 · DS-02 DS-08 DT-01 DT-04 · 2026-12-30

Device verification remains open for C01.6. Next B04 writing and command routing. Compare dark, light, narrow and accessible inspector states on device.

## Docs C01.5 · DS-02 DS-08 DS-22 DT-04 · 2026-12-30

Device verification remains open for C01.5. Next C01 inspector surface. Verify short panes, drag cancellation, keyboard, photo picker and Apply/Cancel on iPad.

## Docs C01.4 · DS-02 DS-08 DS-22 DT-04 · 2026-12-30

Device verification remains open for C01.4. Next compare the inspector and page-style surfaces before B04 writing commands. Verify large text and floating keyboard reach on hardware.

## Docs C01.3 · DS-02 DS-08 DS-22 DT-04 · 2026-12-30

Device verification remains open for C01.3. Next C01 short-height layout and controls. Check live floating keyboards, offscreen targets, reset and Split panes.

## Docs C01.2 · DS-02 DS-08 DS-22 DT-04 · 2026-12-30

Device verification remains open for C01.2. Next C01 formula placement relative to the active cell. Check narrow height, large type and keyboard clearance on device.

## Docs C01.1 · DS-02 DS-08 DS-22 DT-04 · 2026-12-30

Device verification remains open for C01.1. Next C01.2 apply the same surface to the formula field using S42. Verify contrast, typing and reset after keyboard and pane changes.

## Docs B03.3 · BM-04 BM-05 BM-08 BM-13 BM-19 KA-06 · 2026-12-30

Device verification remains open for B03.3. Check edge scrolling, cancellation and nested drops on iPad. Next C01 shared Docs appearance before B04.

## Docs B03.2 · BM-04 BM-05 BM-08 BM-13 BM-19 KA-06 · 2026-12-30

Device verification remains open for B03.2. Test simultaneous Docs and canvas use and recovery after backgrounding on iPad. Next review sweep interruption and long-press handling.

## Docs B03.1 · BM-04 BM-05 BM-08 BM-13 BM-19 KA-06 · 2026-12-30

Device verification remains open for B03.1. Next B03 interruption and pane drag protection. Check actual Split resizing during sweep and lift on iPad.

## Docs B02.3 · BM-03 BM-12 BM-18 KA-08 · 2026-12-30

Device verification remains open for B02.3. Next B03 gesture ownership and stale selection during reflow. Verify short pull, final removal and continuous sweep in both panes.

## Docs B02.2 · BM-03 BM-12 BM-18 KA-08 · 2026-12-30

Device verification remains open for B02.2. Next B02 release and cancellation checks. Compare the initial body pull with an active selection on iPad. No recorded timing claimed.

## Docs B02.1 · BM-03 BM-12 BM-18 KA-08 · 2026-12-30

Device verification remains open for B02.1. Next B02.2 feedback and reversals. CircleCI returned error for A00, A01, B01.1 and B01.2 with no step detail available. No further pushes.

## Docs B01.2 · BM-03 BM-04 BM-18 DS-21 · 2026-12-30

Device verification remains open for B01.2. Next B02 input arbitration. Verify P1 at several text sizes and across reflow on iPad.

## Docs B01.1 · BM-03 BM-04 BM-18 DS-21 · 2026-12-30

Device verification remains open for B01.1. Continue B01 with wrapped text pull preview. Preserve sparse sweep and cancellation. Confirm real touch alignment including cards and terminal empty rows.

## Docs A01 · BM-18 CL-104 DS-19 · 2026-12-30

A01 evidence distinguishes 32 Craft recordings, 26 Veritas and one mixed sequence. No confirmed pair of Gallery endpoints or successful measured horizontal pull distance. Preserve measured versus provisional values separately.

## Docs A00 · PF-30 KA-06 ST-07 · 2026-12-30

The parent of 9d71ffe failed build 343. The CircleCI build status for 9d71ffe is successful. No physical verification follows from that result. BM-03 BM-12 BM-18 remain open for swipes in either direction, missing pull and inaccurate selection paint. Preserve the working sweep. No release clearance.

## Build 343 · DS-19 DS-18 · 2026-12-29

Xcode 26.6 stopped at TextDocumentEditorView.swift line 3111 in the Debug simulator build. printLayoutBackdrop computed page dimensions and count, then discarded the modified VStack. Explicitly return the complete stack, including its frame and offset. Simulator execution did not start. Apple compilation, existing Swift concurrency warnings and device appearance remain open.

## Build 342 and Collection page tools · CL-109 CL-111 CL-112 CL-113 CL-108 CL-99 CL-101 AC-15 BK-14 DI-07 DS-03 PF-30 IN-01 · 2026-12-29

Build 342 passed 315 package tests and failed compiling TableChecks at CollectionModel.swift line 176. Its source list omitted VeritasLibraryStore. Stage all DocumentModel sources, including LibraryCollectionBackup, and retain the production hash check. Linux TableChecks uses Apple Swift Crypto via SwiftPM and needs a cache or network on first run. Apple builds keep CryptoKit.

Unverified on Apple and Linux. Run TableChecks Debug and Release, full package, hosted simulator and optimized app checks. On an iPad check both handwriting modes, microphone permission and interruptions, both Split panes, cold reopen, backup provider failures, memory and stack with large nested media, and visual motion. The eight-level Collection bound protects recursive decoding. Linked excerpts remain Library-only. No release or R8 clearance.

## Docs interaction follow-up · BM-18 BM-19 DS-19 DS-18 BL-07 CL-99 CL-101 CL-108 CL-109 DT-07 DT-25 CL-104 CL-105 DS-01 DS-16 PF-30 · 2026-12-29

No Apple build, physical interaction, motion, print, provider recovery, stack high-water, large-media performance, VoiceOver or handwriting verification here. Movie notes and sampled frames are design references only. Record editing supports rich text, nested pages, tables, tasks, code, equations, breaks, sketches and imported assets. Library-only Collection placements, audio recording, whiteboards and linked excerpts stay outside the record draft. Existing plain records remain readable. A schema-5 app cannot open a Collection with rich rows. Verify new records using disposable data before relying on them. Release and R8 remain on hold.

The previous build 340 keyboard crash still requires a matched optimized iPad run. Exercise the additional nested editor at maximum depth and the temporary asset lifecycle on interruption. Rich record backups are larger because their media is self-contained. Verify RTF internal links separately after duplication.

## Build 340 device follow-up · PF-30 CL-108 BM-18 DT-07 DS-19 · 2026-12-28

The owner reports a crash adding a Collection, selection failures across blocks, tables and records, no discoverable table removal and a labeled line where a page cut was expected. Build 340 launch logs and the supplied MetricKit report show a thread-zero SIGSEGV in the stack guard during a SwiftUI update nested in keyboard handling. The exact Swift function is unsymbolicated. No SHA is recorded in the report. A separate backup write failed with a permission error. No evidence connects it to the crash. Treat PF-30, CL-108, BM-18, DT-07 and DS-19 as open until the matched Apple run. Confirm backup destination access independently before relying on a new backup. Existing B01.1 and B01.2 holds remain.

## Build 339 · BL-17 · 2026-12-28

Build 339 step 107 ran 491 Debug simulator methods in Xcode 26.6. 490 passed, including 21 of the 22 prior failures and the new first-edit case. Only testPageTwiceWithChildTypingAndReopen failed. The menu timeout was followed by an unexpected InvalidTransition (removedFromContainer). Exit 65. No checkout SHA or Release result in the step. Build 338 restored the earlier undo path. The next command exposed an occupied line in the fixture. Verify both passes and independently check for a remaining teardown error on the corrected SHA.

## Build 338 · DA-01 · 2026-12-28

Build 338 step 107 reached Debug simulator tests with Xcode 26.6. Of 490 methods, 468 passed and 22 failed. The 47 reports include 13 unexpected InvalidTransition errors (removedFromContainer) after workflow timeouts. Exit 65. The step has no checkout SHA or Release result. The 13 errors coincide with timeouts. Their cause remains unconfirmed. Recheck responder transfer, rejected saves, composition, first edit and redo after reload, measured gap anchors, continuation IDs and PDF text on a matched build. Retain B01.1 and B01.2 holds.

## Build 337 · DT-22 · 2026-12-28

Build 337 step 107 stopped before Debug simulator tests in Xcode 26.6. The editor tried to use the internal spreadsheetFormula setter in createCellPage, copyPageCells and replaceCells. The log lacks a checkout SHA. Run swift test --package-path Packages/VeritasKit --filter TableCellPageTests and python3 Regression/check.py --full on a matched Mac. Run the focused table suite in Debug and Release. In each pane verify DT-20 through DT-23, including formula-looking page titles, clone versus link, cancel, Undo and offline reopen. Separate compiler warnings remain outside the failing paths.

## Build 336 · CL-109 · 2026-12-28

Build 336 step 107 stopped at Debug simulator compilation in Xcode 26.6. DocsCollectionsR76Tests used added before declaring it. No hosted tests ran and the log lacks a checkout SHA. Separate warnings remain in TextDocumentEditorView, PencilKitWritingSurface and DocsMediaAndLinks. Run python3 Regression/check.py --full on a matched Mac. Require DocsCollectionsR76Tests.testPhase6RecordOriginRoundTripAndFilteredOutState in Debug and Release. Verify single and both Split panes on iPad. Add and Duplicate should select once without restoring a saved row. An explicit Gallery return should scroll once, including after remount.

## Build 335 · AC-15 · 2026-12-28

Build 335 step 107, Xcode 26.6 Debug arm64 iPad simulator. LibraryRootView does not declare drawWhiteboardOverview. One compiler error was repeated and testing was cancelled with exit 65. The step log lacks a checkout SHA. Other warnings remain in CollectionDraftView, TextDocumentEditorView, DocsMediaAndLinks and DocsPageStyleDock. Verify optional backdrop handling independently. Run python3 Regression/check.py --full on a matched Mac. Require DocsMediaR77Tests.testIncompletePhotoOnlyPrivatePreviewCanRetry in Debug and Release. On iPad run AC-15 and BM-20 in single and both Split panes. Check missing and corrupt originals, retry with restored bytes, intentional clearing, rotated content and unchanged standalone thumbnails.

## Build 334 · BM-19 · 2026-12-28

Build 334 step 107, Xcode 26.6 Debug arm64 iPad simulator. Swift rejected the direct write to the main-actor resize flag in nonisolated Surface.deinit. The repeated diagnostic is one compile error. Testing was cancelled. The log lacks a checkout SHA. A separate Swift 6 compatibility warning for NSLayoutManagerDelegate on TextDocRichTextView.Coordinator remains open. No change to TextKit or shared Ink. Run python3 Regression/check.py --full on a matched Mac. Require testR3DirectDragTeardownPreservesOtherPaneAndIgnoresStaleRelease in DocsInsertionWorkflowTests and all hosted results in Debug and Release. On iPad exercise BM-18 and BM-19 in single and both Split panes. Interrupt during edge scroll, replace the surface, resign active, cancel and disappear. Check no edit on cancellation, one Undo on commit, unchanged peer, typing, pinch and pan after the last release.

## Build 333 · IT-12 · 2026-12-28

Build 333 step 104 ran 310 Debug package tests with two Markdown failures. The log lacks a checkout SHA. A single zero in 41 00 42 43 was misread as evidence of UTF-16 before decoded NUL validation. An unclosed fence ending in a separator kept the synthetic empty line. Run swift test --package-path Packages/VeritasKit --filter MarkdownImporterTests on a matched Mac. Require both original failures and both new methods to pass, then run the complete Debug and Release suites. Replay IT-12 on iPad in single and both Split roles. Verify no edit on refusal, exact code and one Undo on success, unchanged TXT and CSV.

## Phase 11 · IX-26 CL-109 AC-16 PF-30 · 2026-12-28

Run RestorePublicationTests, MarkdownImporterTests, the hosted writing, Collection, media, output and code suites and E01–E20. Interrupt between search families, then undo block removal. Check one Gallery scroll, unmark without selection movement and blank or unavailable previews separately. Keep matched 5k, 10k and 50k profiles, motion, VoiceOver, Reduced Motion and provider tests open. All Apple and physical acceptance remains open.

## Phase 10 · BK-14 BK-15 · 2026-12-28

Run RestorePublicationTests and DocsScopedExportTests. Fail encoding over a readable note, refuse the catalog and retry once. Remove a peer file and try recovery by a different library. Verify intact peer bytes and prior catalog. Reject missing and extra board references on folder, ZIP, direct portable and full backup. Correct the graph and verify offline assets. All Apple and physical acceptance remains open.

## Phase 9 · IT-12 AC-16 PF-30 · 2026-12-28

Exercise MarkdownImporterTests and DocsSourceAndMathR79Tests. Cancel unmatched brackets, repeated incomplete links and excess raw rows. Retain Unicode and the 10k grid. Compose and unmark without another key. Check gutter, selection, scroll and wrapped and unwrapped 70k lines. Profile the provisional limits on both devices. Apple and physical acceptance remain open.

## Phase 7 · AC-15 BM-20 · 2026-12-28

Run DocsMediaR77Tests. Warm the preview then remove, corrupt and restore the only embedded image. Require a labeled fallback, successful retry and distinct empty result. Verify both panes, restored board destinations and nested backup references. Apple and physical acceptance remain open.

## Phase 6 · CL-109 · 2026-12-28

Exercise DocsCollectionsR76Tests. Open, save, return, clear, switch view, hide and remount. Verify no second selection or scroll in either pane. Repeat with filtered rows, Add, Duplicate and cancellation. Apple and physical acceptance remain open.

## Phase 4 · IX-26 AC-15 · 2026-12-28

Run DocsMediaR77Tests and DocsWritingR72Tests. Remove and undo the only board block while retaining its descriptor, interrupt indexing, make bytes unavailable and restore them. Require exact typed and ink destinations on reopen without typing. Verify search on each side of a soft break. Apple and physical acceptance remain open.

## Phase 2 · BM-06 IX-26 · 2026-12-28

Exercise testSoftBreakKeepsOneHeadingOwner. Reverse short bold and longer body runs around U+2028 and check both caret positions. Require one Outline identity per block, consistent Return and folding, no ID churn after reopen. Apple and physical acceptance remain open.

## Phase 1 · BK-11 BK-13 BK-14 BK-15 · 2026-12-28

Exercise RestorePublicationTests and DocsScopedExportTests. Deny writes over a valid old note, damage a before-image, commit an intervening edit and add a peer summary. Check no stale success or bootstrap. Retry from original storage. Interrupt provider writes and reconnect from the original installation. Compare two devices with evicted content and explicit permanent deletion. Verify sticker and board bytes through every destination. Excess shared assets may remain. Apple and physical acceptance remain open.

## Docs Phase 11 final remediation · BK-14 BK-15 PF-30 AC-16 BM-20 · 2026-12-28

Bind a trusted build to the exact candidate and resume B01.1 first. Verify interruption and recovery at every boundary, missing source, refused provider listing and successful retry. Replay all 59 assignments including 555 catalogue rows, with independent observations for every open device, profiling and Apple check.  Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 10 final remediation · BM-20 IT-14 BK-14 · 2026-12-28

Compare editor, PDF and Print after separating the middle photo, swapping, undoing and reopening. Inspect captions and breaks, selected versus excluded content and the complete E01–E20 recovery matrix.  Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 09 final remediation · AC-16 DI-03 IT-12 PF-30 · 2026-12-28

Profile long and wide source, wrap, rotation, theme switches and IME. Try 100 × 100, ragged and cumulative Markdown, cancel during parsing and change pane before review. Verify refused files and peers remain intact.  Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 08 final remediation · TK-23 TK-09 WD-14 · 2026-12-28

Move from each kind of attachment, reassign the attachment and retry. Reopen both notes and scope the exports. Check the existing empty owner, Undo and interruption.  Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 07 final remediation · AC-13 AC-15 IX-26 BM-20 · 2026-12-28

Deny sketch asset and note writes independently. Verify a retained drawing and valid retry. Remove, damage and stale the PNG, change ink, clear, switch panes and reopen. Measure mounted card cost.  Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 06 final remediation · CL-108 CL-109 CL-110 BL-17 · 2026-12-28

Change query and group after returning, remount, switch views and panes, then reopen and return a second time. Retain filtered state only for the active request.  Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 05 final remediation · DT-26 DT-27 KA-09 DI-15 · 2026-12-28

Cut page and formula in both orders, clip a row or column and retry. Check one move then copy. Retain a delegate after losing focus and test marked input.  Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 04 final remediation · IX-26 AC-15 BL-08 · 2026-12-28

Test exact, typo, title-only, mixed, stale and untagged hits in both families. Interrupt between parent save and indexing. Preserve standalone title hits. SQL control failed before the change and passed after.  Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 03 final remediation · DS-23 PF-30 BL-07 · 2026-12-28

Profile the first and last folds, a branch taller than the screen, rapid reversal, Reduce Motion, inline attachments, scrolling and edits.  Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 02 final remediation · BM-06 BL-07 IX-26 · 2026-12-28

Check minority-first bold and body runs in both orders, ties, CRLF, Return, Outline and re-open.  Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 01 final remediation · BK-14 BK-15 DA-01 IT-12 DI-15 · 2026-12-28

Test failed note and manifest writes, interrupted publication and startup rollback, stale same-size provider files, duplicate boards, missing and substituted notes, legacy raw recovery, Daily copies and genuine audio failure. Check both conflict and retry notices. Collection merges remain independent per file. Provider rollback depends on storage availability.  Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 11 audit follow-up · DS-23, DI-15, KA-09, ST-07, PF-30, BK-15 · 2026-12-28

First identify the build and its protected peer. Run the package, workbook, hosted Debug and Release and unsigned Release checks, then the entire catalogue including the 570 motion rows and two separate five-repeat profiles. Replay the continuous workflow and verify recovered originals independently. The earlier Insert File crash lacks a matched device trace. No release or R8 acceptance. Revert only the affected phase in reverse dependency order on an isolated copy after protecting originals and verifying history. Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 10 audit follow-up · IT-13, IT-14, BK-14, BK-15 · 2026-12-28

Run E01–E20 against fresh stores. Change same-size originals, check captions and last printed page, folder failure, denied writes, interruption, offline restart and an older reader. Verify independent Collection notices. Multiple final saves are not atomic. Restored assets may remain unreferenced after failure. Preserve the last good store, inspect the manifest and both owners before retrying. Unreadable folder notes and independent Collection failures retain separate notices. Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 09 audit follow-up · AC-16, IT-12, IX-01 · 2026-12-28

Exercise long code lines, IME and rapid style changes, stale callbacks, all language and theme labels, equation failure, picker A–B–A, full-grid import, cancellation and single Undo. Formatting and Markdown conversion still involve main-thread UIKit work. Profile latency and memory. No remote content fetch. Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 08 audit follow-up · TK-23, WD-14, DI-11 · 2026-12-28

Interrupt between saves, reopen both notes and retry the same block. Check equal-title moves, independent Undo, DST, empty and duplicate days, missing templates, unauthorized alerts, stale peers and all completed recovery. Cross-document persistence and Undo remain non-atomic. Inspect both owners after interruption and avoid automated deletion. Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 07 audit follow-up · BM-20, DI-16, AC-15 · 2026-12-28

Run delayed ordered batches under memory and disk pressure. Check file states, audio recovery, sketch no-op and original-byte recovery, previews, equal titles, OCR language, filtered hits, reindex and deletion. Existing FTS schema and external board route retained. Finite replacement requires native parity and compatible recovery evidence. Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 06 audit follow-up · CL-108, CL-109, CL-110, DS-16 · 2026-12-28

Rebuild a scrolled placement while a duplicate membership is open, sort before return and test filtered-away recovery. Verify accessibility type, visible Add, the fourth card and the pinned gutter.  Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 05 audit follow-up · DT-26, DT-27, KA-09 · 2026-12-28

Cut two adjacent page cells, paste in the last column and retry in a valid range. Verify no partial history or changed clipboard mode. Check formula values 60 and 44 and transfer focus mid-command.  Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 04 audit follow-up · IX-26, BL-17, DS-24 · 2026-12-28

Delete a selected duplicate heading, load an image above End123, close the rail twice and return from nested pages after reflow. Check manual scroll, style Undo and exact selection.  Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 03 audit follow-up · DS-23, BM-18, BM-19 · 2026-12-28

Interrupt and reverse a fold with a following paragraph, object and existing nested disclosure. Check the next key, VoiceOver, Reduce Motion, selection and a mixed-root drag.  Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 02 audit follow-up · DS-18, DS-21, DS-22, DI-15 · 2026-12-28

Rotate during typing, then after scrolling away. Paste authored gray and black, exercise mixed headings and lists, and compare every command context with actual mounted availability.  Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 01 audit follow-up · BK-14, BK-15, IT-11, KA-09, DI-14 · 2026-12-28

Exercise denied audio, corrupt deduplicated data, unreadable inputs, future envelopes and nested boards on copies. Reopen offline. Replay delayed Escape, picker cancellation and mixed history. A multi-note restore is not a single filesystem transaction. Inspect both stores after interruption. The preliminary gate required the handover entry before it could finish. Hardware, earlier failures and dependent acceptance remain open.

## Docs Phase 11 · 2026-12-28

KA-01, KA-02 and KA-06 remain open on Apple. Previous detached selector tests did not transfer the responder before delivery. Confirm the mounted positives, switch, first character, marked text and accessibility path. Check the large-note jump and all 5k, 10k and 50k profiles on hardware. A raw synthetic note cannot prove a genuine older backup survives editing. Shared archive version handling, silent audio or asset installation failures and nested board remapping still need separate review. Preserve existing data. See [handover](handover.md).

## Docs Phase 10 · 2026-12-28

IT-11, IT-13, IT-14, BK-14 and BK-15 remain open on Apple. Prior source review missed hidden output names, mixed menu routes, a saved-view change between preview and share, trailing empty PDF sheets and a 400-point cell measurement cap. Test rapid changes, attachment failures, final printed lines and read-back on this candidate. Long card labels may shorten, fixed PNG uses the first page and Fit Document has a 10,000-pixel cap. Profile synchronous UIKit rendering and TextBundle work, archive encoding and peak memory on large fixtures.

Shared installation can still ignore audio errors or return a name after a failed import. Its reader does not enforce a v2-only gate. Metadata-only remapping can strand names inside private board drafts. Modern Docs rejects an unverifiable preparation. A clean offline restore after interruption and provider save remain unverified. Any shared remediation requires separate review.

## Docs Phase 09 · 2026-12-28

AC-16 and IT-12 remain unverified on Apple/iPad (`Needs device`). Verify actual Swift compilation (including `import FileParsers` in `DocsSourceAndMathR79Tests.swift`, `VeritasTableObject.setHeaders`, `DocsCodeGutterView`, `DocsActiveLineTextView`, and `DocsSynchronizedCodeEditor`), `@MainActor` isolation, `451` hosted / `299` package XCTest runs (including 4 new hosted tests in `DocsSourceAndMathR79Tests` and 8 new package tests across `DocsCodeCatalogTests` and `MarkdownImporterTests`), `table_tests.py` Debug/Release, real soft-wrapped line-number alignment and active-line band across scroll/zoom/rotation, all 37 languages and 19 themes (incl. `Darcula`/`Dracula`) + unknown ID round-trip, `DocsPendingInstallationRetryBanner` single-install Retry, pinned equation preview + `x^2` → `\frac{x^2}{` → Cancel recovery, and isolated Docs `Import Markdown…` (BOM/CRLF/Unicode, unclosed fences, missing offline image, Cancel zero-Undo, and untouched TXT/CSV/RTF/DOCX/PDF/Library picker). Earlier Phase 00–08 device checks and 5k/10k/50k Instruments profiles remain open. Mermaid remains intentionally unenabled per [docs-mermaid-and-code-contract.md](docs-mermaid-and-code-contract.md). Offline `@ast-grep/lang-swift` was unavailable; a full Swift lexer delimiter balance audit checks all created/modified Swift files.

## Docs Phase 08 · 2026-12-28

TK-23 and WD-14 remain unverified on Apple/iPad (`Needs device`). Verify Swift compilation, `@MainActor` isolation, `447` hosted / `291` package XCTest runs (including 3 new hosted tests in `DocsPlanningR78Tests` and 2 new package tests in `TextBlockTaskTests`), `DocsCalendarTaskSheet` empty-day scheduling with missing default template (zero Daily Notes created, zero template lookup), explicit `.newDaily` opt-in and blank override, duplicate Daily Note disambiguation, stale removed page warning in `DocsQuickEntry` with `Retry` preserving draft, `TextTaskList` `Origin:`/`Show in Document` vs row tap, `Completed on YYYY-MM-DD` / `View All Completed Tasks` (including yesterday, `0`/empty states, and unscheduled completed tasks), `DocsInspectorSidebar` `Open`/`Completed` counts, `TaskCompletionNotice` `"Completed · <title> · View completed · Undo"` staleness guard, `Move to Daily Note` non-atomic partial-move inspection note, and live `UNUserNotificationCenter` opt-in/denial/48-slot behavior. Earlier Phase 00–07 device checks and 5k/10k/50k Instruments profiles remain open. Durable Inbox, task descriptions, recurrence, and dated completion log remain intentionally unenabled per [docs-planning-contract.md](docs-planning-contract.md). Offline `@ast-grep/lang-swift` was unavailable; a full Swift lexer delimiter balance audit checked all modified Swift files.

## Docs Phase 07 · 2026-12-28

BM-20, DI-16 and AC-15 remain unverified on Apple/iPad (`Needs device`). Verify actual Swift compilation, `@MainActor` isolation, `444` hosted / `289` package XCTest runs (including 5 new hosted tests in `DocsMediaR77Tests` and 4 new package tests across `DocsMediaAndLinksTests` and `DocsPrivateBoardTests`), real `PHPickerViewController` 5+ ordered selection with reverse-order completion and item-2 failure recovery, `2+3` Clip-11 photo arrangement, drag proxy lift cue, full-screen `DocsImageViewerSheet` zoom/return and orientation preservation, real `AVURLAsset.isPlayable` media probing / QuickLook audio playback restore, cancel-safe file display rename, single-pane and Split private whiteboard native toolbar parity + single Back chevron (including failed-save retry keeping draft open), rotated-square preview refit on return and legacy nil-preview read-only fallback, and parent-only FTS5 typed + Vision handwriting OCR search with zero Home/Library item or export leakage (plus `DocsSketchSheet` visual parity check). Earlier Phase 00–06 device checks and 5k/10k/50k profiles remain open. Offline `@ast-grep/lang-swift` was unavailable; a full Swift lexer delimiter balance audit passed `0/0/0` across all 17 modified Swift files.

## Docs Phase 06 · 2026-12-28

CL-108, CL-109 and CL-110 remain unverified on Apple/iPad (`Needs device`). Verify Swift compilation, `@MainActor` isolation, `439` hosted / `285` package XCTest runs (including 6 new Phase 06 tests in `DocsCollectionsR76Tests`), direct `/collection`/`/gallery`/`/kanban` insertion with keyboard dismissal and crash-recovery retry, `Manage Collections` link-existing & recovery flows, `switchToNewView` failure recovery, `DocsRecordOrigin` restore in both Split panes, `MATCH`/`ALL` summary footer layout, `Blue`/`Mira`/`BODY6` export outputs, `DS-16` pinned gutter horizontal scrolling with zero drift/flicker, Gallery `Add` tile & dynamic heights (`0/1/3/4` items, accessibility Dynamic Type), Kanban drag exit cleanup, and 5k/10k/50k Instruments profiles. Rich nested record bodies inside `CollectionRecord` remain intentionally disabled pending separate schema-6/backup authorization ([docs-record-body-contract.md](docs-record-body-contract.md)). Earlier Phase 00–05 device checks remain open. Offline `@ast-grep/lang-swift` was unavailable in local npm cache on this host.

## Docs Phase 05 · 2026-12-28

DT-25, DT-26 and DT-27 remain unverified on Apple/iPad (`Needs device`). Verify actual Swift compilation, `@MainActor` isolation, `433` hosted / `285` package XCTest runs (including 5 new Phase 05 tests in `DocsTablesR75Tests`), adaptive grid contrast on light/dark/custom paper, sticky-rail ellipsis bounds, disabled inspector row dimming, `DocsTableBar` summary footer persistence, draggable `DocsFormulaBar` clamping and touch pass-through to reference cells, `60`/`44` live formula row moves and malformed cancel, `docsCode` -> `docsFont` clearing across Back, INR copy/clear independence, and `/page` cell slash creation/copy isolation. Earlier Phase 00–04 device checks remain open. `@ast-grep/lang-swift` was unavailable in local npm cache on this host (delimiter balance and manual Swift call-site audits performed).

## Docs Phase 04 · 2026-12-28

IX-26, BL-17 and DS-24 remain unverified on Apple/iPad (`Needs device`). Verify actual Swift compilation, `@MainActor` isolation, `428` hosted / `285` package XCTest runs (including updated explicit-open tests in `DocsInsertionWorkflowTests`), real `End123` viewport stability across two Find and two Outline rail closures with images loaded above / rotation / Split / Reading, duplicate `#orchid` exact selection, inline `/page` `Weekly` + immediate `NOW` typing, `createCellPage` cell focus preservation, reversible `DocsPageStyleDock` cancel/apply/undo, and Focus exit typing. Earlier Phase 00–03 device checks remain open. Offline `@ast-grep/lang-swift` was unavailable in local npm cache on this host (delimiter balance and manual Swift call-site audits passed).

## Docs Phase 03 · 2026-12-28

DS-23, BM-18 and BM-19 remain unverified on Apple/iPad (`Needs device`). Verify actual Swift compilation, `@MainActor` isolation, XCTest execution (`423` hosted / `285` package methods), continuous swipe-to-sweep touch arbitration vs `UIScrollView` scroll, `0.22s` `sectionFold` transition feel and Reduce Motion behavior, first-line toggle alignment under Dynamic Type/wrapping/zoom, photo-beside pairing geometry and `paperBackground` lift dimming on custom/dark paper, edge-scroll cadence, and `VeritasFingerModifierTracker` lock cleanup on interruption and Split View disappear. Older Phase 00–02 device gaps (`B01.2`, `H01.2`, `H03.3`, `U04.1`) remain open. Offline `@ast-grep/lang-swift` was unavailable in local npm cache on this host (delimiter balance and manual Swift call-site audits passed).

## Docs Phase 02 · 2026-12-28

DS-18 through DS-22 and DI-15 remain open. Check real TextKit fragment placement, final caret, tall grids, animation interruption, paste delegation, custom ink, selection ownership and first-key delivery. Near-neutral imported ink has no reliable author-intent marker. Older device gaps remain open.

**[Docs Phase 01](handover.md) · 2026-12-28.** DI-14, KA-09 and IT-11 need Apple execution. The reported Insert File crash cause remains unconfirmed. BK-14 remains open. The shared archive writer can omit unavailable data, the installer can return a filename after a failed write, and nested board names need read-back verification. Review equal-title outputs, unsupported versions and prior-copy retention before relying on recovery.

**Build 329 CI fixes (over `b65bbbf`):** Build 329 compiled cleanly and passed **394 / 399** hosted XCTests in Debug. Repaired `DocsPageBreakLayout.resolvedHeight` bottom-of-sheet overshoot (`836` vs `810`), Escape focus return in `DocsInsertPanel.InputField.Field.route(_:)` (resigns before `owner?.close()`), `InsertionRun.reopen(expected:)` in `testR1RejectedPassCannotConsumePendingTableOrStealFirstCell`, and `DocsStructureR73Tests` fail-closed `init` expectation. Apple Debug + Release rerun (**399/399**) and physical iPad verification remain open.

[R7.11 candidate](docs-r7.11.md) closes the local R7 implementation sequence (`R7.1`–`R7.11`) after gating `DocsDailyTasksCard` on `accessibilityReduceMotion` (`R7.11-B`). Apple compilation (**399** hosted / **285** package methods), 5k/10k/50k live Collection profiles, live notifications, PDF reader/print checks, VoiceOver/Trackpad/Pencil gestures, and physical iPad verification remain open across all of R0–R7.11.

[R7.10 candidate](docs-r7.10.md) adds the missing `160 characters per value` disclosure in `DocsExportSheet` (`R7.10-C`). `R7.10-A/B/D` had no confirmed source defect. `F40` history, `BK-13` proposals, and new export-integrity policies remain held. Apple compilation (**396** hosted / **285** package methods) and physical iPad verification remain open.

[R7.9 candidate](docs-r7.9.md) fixes broken Markdown code-fence / escaped equation output in `DocsExportPayload` (`R7.9-C`) and stale `copied` badge in `DocsCodeEditorSheet` (`R7.9-A`). `R7.9-B` had no confirmed source defect. Line-number gutter still assumes 1 row per `\n` (wrapped lines drift on narrow panes). Apple compilation (**393** hosted / **285** package methods) and physical iPad verification remain open.

[R7.8 candidate](docs-r7.8.md) fixes stale `DocsQuickEntry` page-load failure on `owner` switch, nondeterministic same-title task ordering in `DocsCalendarView`, and blank-title saves in `DocsTaskDetailsSheet` (`R7.8-A/B/D`). `R7.8-C/E` had no confirmed source defect. Apple compilation (**390** hosted / **285** package methods), live notification delivery, and physical iPad verification remain open.

[R7.7 candidate](docs-r7.7.md) adds a `Task.isCancelled` guard in `DocsTemplateGallerySheet` (`R7.7-C`). `R7.7-A/B/D` had no confirmed source defect. Apple compilation (**387** hosted / **285** package methods) and physical iPad verification remain open.

[R7.6 candidate](docs-r7.6.md) aligns `DocsCollectionSizing.height` with single-column accessibility Dynamic Type Gallery layout (`R7.6-E`). `R7.6-A/B/C/D` had no confirmed source defect. Apple compilation (**384** hosted / **285** package methods) and physical iPad verification remain open.

[R7.5 candidate](docs-r7.5.md) fixes sparse-selection mixed-state detection (`DocsCellTraits`) and formula completion case/bounds safety (`DocsFormulaBuffer`). `R7.5-A/C/E/F` had no confirmed source defect. Apple compilation (**381** hosted / **285** package methods) and physical iPad verification remain open.

[R7.4 candidate](docs-r7.4.md) releases stale cover bitmap state in `DocsCover` on removal (`R7.4-A`). `R7.4-B/C/D` had no confirmed source defect. Apple compilation (**377** hosted / **285** package methods) and physical iPad verification remain open.

[R7.3 candidate](docs-r7.3.md) adds zero-height/invalid-zoom drop guards in `DocsDirectLayout.drop` (`R7.3-C`). `R7.3-A/B/D` had no confirmed source defect. Apple compilation (**374** hosted / **285** package methods) and physical iPad verification remain open.

[R7.2 candidate](docs-r7.2.md) fixes 3 concrete defects in `DocsStylePanel` and `DocsFormat.contrast` (`R7.2-D`). `R7.2-A/B/C/E` had no confirmed source defect. Apple compilation (**371** hosted / **285** package methods) and physical iPad verification remain open.

[R7.1 candidate](docs-r7.1.md) fixes 7 targeted Docs navigation/search/backlink/tag defects across `R7.1-A`, `B`, `D`, and `E` (`IX-01..25`, `BL-08/09/16`). `R7.1-C` (`DocsQuickTap`/`DocsQuickOpen`) had no confirmed source defect. Apple compilation (**367** hosted / **285** package methods) and physical iPad verification (4-finger tap, VoiceOver, dynamic animations) remain open; `GAP-10` Home routing remains a protected observation.

[R7 planned](docs-r7.md) leaves R0–R6 Apple and device evidence open. The first check is R7.1-A on a cold secondary Doc with empty caches and constrained pane width. Home quick actions remain protected differences. The capped Doc preview and the separate Complete Collection export have different scopes. No new export, recovery or release policy was adopted and no runtime case was closed by planning.

[R6 candidate](docs-r6.md) addresses phantom blank sheets in Pages mode, empty leading/consecutive/trailing PDF sections, HTML print-CSS `.break` resets/fallback, ambiguous Markdown `"---"` page breaks, and `TextBreakCard` accessibility (`DS-12`, `DI-06`, `BM-02`, `BM-06`, `BM-13`, `IT-08–10`). Apple compilation (362 hosted methods per configuration) and physical iPad verification remain open.

[R5 candidate](docs-r5.md) addresses blank-name New View creation, duplicated selector+tab strips, placement-local view reordering, independent Table calculation-row visibility, and hardcoded 2-column Gallery sizing (`CL-96–98`, `CL-102–107`). Apple compilation (358 hosted methods per configuration) and physical iPad verification remain open.

[R4 candidate](docs-r4.md) removes standalone Library creation/publication for new Doc-created Whiteboards (`AC-07`–`AC-09`, `R6104`). Apple compilation (285 package, 352 hosted), live canvas preview thumbnail capture on return, physical iPad Split isolation, offline relaunch, and backup/restore verification remain open. Older app versions may drop optional `docsPrivateBoards` on resave.

[R3 candidate](docs-r3.md) addresses the detached left-side grip (`IMG_0714.jpg`), caret-height swipe rejections, `UIScrollView` swipe competition, unselected object drag/pickup coupling, and keyboard-open hold-to-select. Apple compilation (345 hosted methods per configuration) and physical iPad verification of touch arbitration, animation timing vs `R5381`, VoiceOver, and mixed Split isolation remain open.

[R2 candidate](docs-r2.md) addresses the Build 328 below-table query and Collection ranking. A stable anchor and a consumed query are separate checks. Await the mounted Apple runs and a real iPad replay, including the virtual caret, tight gaps, cancellation, marked input, rich paste and actual selected result. Keep the original failure open.

[R1 candidate](docs-r1.md) covers DI-03 through DI-08 and DI-13. The old loader could consume a rejected revision. The recorded Build 328 sequence still needs a matched Apple trace. Verify keyboard clearance, first cell, preview, cancellation and page-break continuation on iPad. Do not close placement, gesture, board ownership or pagination issues from this change.

[Build 328 · R0](docs-r0.md) reopens DI-03, DI-04, DI-05, DI-06 and DI-08. Retained commands and delayed content were reported on 78321ec. Placement, visual reveal, block gestures and page-break continuation need separate checks. The added traces have not run on Apple. No editor fix or board migration in R0.

[Build 327](docs-q9.md#build-327) timed out checking the Docs editor body. Expression split verified structurally. Apple compilation, all hosted results and device acceptance remain open, including the prior BM-09 and IT-10 fixes.

[Build 326](docs-q9.md#build-326) reached hosted compilation without the Build 325 PDF errors. BM-09 lost its main actor annotation during Q6. Restored and guarded locally. Require both BM-09 and BM-15 in each configuration. No simulator result yet.

[Build 325](docs-q9.md#build-325) failed before simulator tests. IT-10 PDF helper isolation repaired locally, Apple rerun required with 316 hosted tests. The separate Swift 6 conformance warning for TextDocRichTextView.Coordinator and NSLayoutManagerDelegate remains open.

[Q9](docs-q9.md) corrected the DA-01 inline actor inventory gap and missing IX-25 requirement locally. Verify all 315 hosted methods per configuration. DA-06, Build 323 rerun, Apple compilation, real relaunch, profiles, 328 protected controls and the combined walkthrough remain unverified. Home still hosts shared Daily and Calendar screens. Check their behavior when returning to Library.

[Q8](docs-q8.md) awaits Apple tests, two PDF readers, print, large media and view performance, Split, import and iPad checks. Rich runs and thumbnail fidelity are partial. Fixed-aspect PNG is first-page only. External integrations, editable Word export and production history remain unverified or absent.

[Q7](docs-q7.md) awaits Apple compilation, hosted tests, Split and iPad checks, large Collection profiles and real export comparisons. Separate alt text and rich record storage remain open. Flat exports can stack grouped photos. No change to the 2048 px policy.

[Q6](docs-q6.md) awaits Apple and iPad checks for selection, marked text, history, page-scoped replacement, record refresh, Split, title weights and style presentation. Local child layouts do not travel with exports. Additional renderers and Markdown reimport remain proposals.

[Q5](docs-q5.md) leaves Library Home New Task, Search Notes and Today routing open. Verify Swift compilation, iPad coverage, gesture and keyboard focus, civil links in exports, reminder delivery, template failures and scan timing. Cross-Doc writes do not share one Undo or atomic transaction. Inbox and recurrence await decisions.

[Q4](docs-q4.md) awaits Apple and device checks for gesture competition, focus, native selection, accessibility, tag rendering, large-library scan cost and restored exports. Identical repeated tags use ordinal position. Refresh after reordering them.

[Q3](docs-q3.md) awaits Apple compilation, hosted tests, history and position restoration, focus, mixed Split and large-note checks. Original canvas flush cannot surface all internal errors. Checked navigation validates separate writes without multi-file atomicity.

[Q2](docs-q2.md) awaits Apple and device checks for scene restoration, both Split roles, interrupted writes and scale. Literal saved-text pins precede Q4. Calendar browsing retains Q5 scan limitations. Unfiled summaries may be reassigned by existing Library startup.

[Q1 · IX-09 through IX-12](docs-q1.md) awaits Apple compilation, hosted tests, device gestures, mixed Split saves, row restoration and performance checks. Empty summary feeds currently list only open Docs. Build 323 repair verification remains separate.

**DI-02, DI-03, DI-04, DI-06, DS-15, AC-13 · Build 316** (Xcode 26.6 Debug simulator, step 107) compiled with **0 errors** and passed **233/235** hosted tests (`129.956 s`), confirming Build 313 (`testCodeAndFormulaAtEndOfBlankDoc`) and `testSketchSlashCancelPreservesQueryAndNoDiskWrite` (both panes). Sole failure: `testFileSlashCancelPreservesQueryAndNoDiskWrite` (`Missing ["dismiss"]` + SwiftUI `.fileImporter` `InvalidTransition`). Replaced Docs-only `.fileImporter` with `.sheet` + `DocsAttachFilePicker` (`UIDocumentPickerViewController`); awaiting CircleCI rerun.

**DI-02, DI-03, DI-04, DI-06, AC-13, DS-15 · Build 315** (Xcode 26.6 Debug simulator, step 107) compiled all of `VeritasKit` and `VeritasRegressionTests` with 1 error (`TextDocumentEditorView.swift:6590:100`: local `let route` shadowed `self.route` when reading `route.path`). Fixed with `self.route.path`; awaiting CircleCI rerun.

**AC-13, DI-02, DI-04, TK-20 · Build 313** compiled cleanly with **0 compiler errors** and passed **231/232** hosted simulator tests (`100.899 s`). The sole failure (`DocsInsertionWorkflowTests.testCodeAndFormulaAtEndOfBlankDoc` looking for `UITextView` with `accessibilityLabel == "Source"`) is fixed in `DocsCodeInputRepresentable` (along with `adaptiveTextColor: true` for Light Mode TeX input in `DocsEquationEditorSheet`); awaiting CircleCI rerun.

**PF-30, DA-01–05, KA-01–07, ST-01–07 · [8O.1–8O.9 Remediation & Final Review](docs-8o8-and-8o9.md)** implemented fixes for `G1`–`G13`, `G15`–`G18`, `G20` (TextBundle v2 manifest), `G25`, and `G26` across commits `8b0abd4`–`4cb8d47`. Awaiting CircleCI Debug/Release verification, `5k`/`10k`/`50k` profiling, `G19` iPad typography measurement, and physical device walkthrough. `G14`, `G20` (`.docx` writer), `G21`, and `G22`–`G24` remain explicitly gated awaiting owner scope decisions.

**BK-01, IT-07, DS-15, AC-13 · [8O.1 Backup integrity & export correctness](docs-8o1.md)** implemented fixes for `G1`, `G2`, `G26`, `G3`, `G4`, and `G25`. Awaiting Apple compilation, Debug/Release package/focused/hosted suites, and empty-library clean-restore verification on iPad.

**DS-16, PF-30, DA-01–05, KA-01–07, ST-01–07** · [8M.7 & 8N.1 scope decisions & retrospective Craft parity audit](docs-8m7-and-8n1.md) fixed dynamic title scaling (`default.css` tiers) and pinned `#`/`1..N`/`+` gutter in `DocsCollectionTable`. Full CircleCI Debug/Release (`226` hosted methods) and physical iPad matrix (starting with `-O` `PF-30` launch) remain open before release sign-off. Local comments/reactions, `Move Out`, `M6d` Mermaid, and `.docx` writer stay explicitly gated.

**AC-13, TK-20, AC-01–07, TK-01–06** · [8M.6 Source blocks, native drawing and templates](docs-8m6.md) await Apple compilation, Debug/Release package & hosted tests (`DocsSourceAndSketchTests`, `DocsSourceAndSketchHostedTests`), `table_tests.py`, and physical iPad verification against V40, V41, V46, V47, V52. M6d Mermaid stays gated pending a populated example.

**IT-07, IT-03–06, DS-07, AC-05, AC-11** · [8M.5 Selection and page export](docs-8m5.md) await Apple compilation, Debug/Release package & hosted tests (`DocsExportTests`, `DocsExportHostedTests`), `table_tests.py`, and physical iPad verification against V28, V29, V43 (independent PDF/HTML/Markdown reader inspection, `Print` sheet, dark mode, wide table wrapping, and Cancel safety).

**DS-15, DI-12 · [Build 301](docs-8m4.md#build-301-repair)** passed all `262/262` `VeritasKit` package tests (`0.820s`) and failed only in `Regression/table_tests.py` because `DocsMediaAndLinks.swift` was missing from the symlink list. Added `DocsMediaAndLinks.swift` and `DocsMediaAndLinksTests.swift`; awaiting CircleCI rerun.

**DS-15, DI-12, DI-03, DI-07, DS-06** · [8M.4 Media, files, rich links and markup](docs-8m4.md) await Apple compilation, Debug/Release package & hosted tests (`DocsMediaAndLinksTests`, `DocsMediaAndLinksHostedTests`), and physical iPad verification against V12, V13, V37, V38, V44, V45, V47 (markup alignment on resize/rotation, QuickLook return, provider denial/size error, offline/stale link fetch, `.pkdrawing` backup/restore).

**TK-19, WD-11 · [Build 299](docs-8m3.md#build-299-repair)** failed in Debug `SwiftCompile` on one error: `TextBlockIndex.offsets` is `internal` to `DocumentModel` (`DocsTasksAndDaily.swift:241:63`). Replaced with public `TextBlockIndex(existingPlain, saved: destination.textBlocks).blocks`; awaiting CircleCI rerun.

**TK-19, WD-11 · [Build 298](docs-8m3.md#build-298-repair)** failed in Debug `SwiftCompile` because `TextBlock.init` does not accept `task:` (`DocsTasksAndDailyTests.swift:26,56,133` plus 3 cascading errors, and 2 proactive sites in `DocsTasksAndDaily.swift:144,267`). All 5 fixed; awaiting CircleCI rerun.

**TK-19, WD-11, TK-07–18, WD-04–10** · [8M.3 Tasks, reminders and daily notes inside Docs](docs-8m3.md) await Apple compilation, Debug/Release hosted tests (`DocsTasksAndDailyTests`), and physical iPad verification against V11, V32, V34, V48–V51 (inline mirroring, editable task title, offline/LiveContainer reminder handling, Move-to-Daily write ordering, DST/midnight rollover, and Page Style preservation on dated Docs).

**IX-08, BL-16 · [Build 296](docs-8m2.md#build-296-repair)** failed in Debug `EmitSwiftModule` because `DocsInspectorFindHit.Source` omitted `Hashable`. Added conformance; awaiting CircleCI rerun.

**IX-08, BL-16, DS-03, DS-05** · [8M.2 Document sidebar, search and links](docs-8m2.md) await Apple compilation, Debug/Release hosted tests (`DocsInspectorTests`), and physical iPad verification against V08, V09, V11, V14, V33 and V35 (docked vs floating width switch, disclosure folding, empty-task exclusion, Find match jumping, `@` recents, Page Info stats).

**DS-13, DS-14 · [Build 294](docs-8m1.md#build-294-repair)** passed `EmitSwiftModule` (confirming the build 293 `.dark` fix) and failed in `SwiftCompile` on mixed `.frame(maxWidth:height:)` at `DocsPageStyleDock.swift:148` (plus lines `211` and `245`). All 3 replaced with `minHeight:/maxHeight:`; awaiting CircleCI rerun.

**DS-13, DS-14 · [Build 293](docs-8m1.md#build-293-repair)** failed during Debug `EmitSwiftModule` on `PaperThemeColor.obsidian` in `DocsStyleGallery.swift:27,67,75` (plus 2 additional sites found in `DocsPageStyleDock.swift`). All 5 replaced with `.dark`; awaiting CircleCI rerun and Apple/device verification.

**DS-13, DS-14, DS-03–08, WD-01–03** · [8M.1 Page style, layout and Focus](docs-8m1.md) await Apple compilation, Debug/Release package & hosted tests (`TextPageStyleTests`, `DocsPageStyleFocusTests`), and physical iPad verification against V07, V08, V31, V35, V36 and V51 (backdrop blur perf, live preview cancellation, contrast warnings, Focus exit/audio controls, PDF export with custom paper/ink). Ghidra 12.2 + JDK 27 + REA 6.10.1 are now verified healthy locally at `C:\rea-work\tools\ghidra_12.2_PUBLIC`.

**CL-102 through CL-105** · [8L.3 inline Collection views and summaries](docs-8l3.md) await Apple compilation, Debug/Release package & hosted test execution (including 5k/10k/50k scale fixtures), and iPad visual/gesture verification against V21, V23, V25, V26, V27 and V35. `Move Out` remains gated pending owner decision. Left `#`/`1..N`/`+` table gutter currently scrolls inside the shared horizontal `ScrollView` to guarantee zero vertical row-number drift; pinned gutter and per-card drag insertion markers are tracked for `8N.1`.

**DI-02, DI-09 · [Build 290](docs-8i1.md#build-290)** Release missed the Insert search responder. The test now checks readiness before sending keys. Confirm on Apple. Both configurations passed DocsRecordPageTests including the CL-100 build 289 repair.

**CL-100 · [Build 289](docs-8l2.md#build-289)** stopped during Debug compilation of the Docs relation picker. The store argument is corrected. Apple compilation and picker verification remain open.

**CL-99 through CL-101** · [8L.2 device checks](docs-8l2.md) await Apple execution and video comparison. Older builds reject schema 5. Profile large cover sets, keyboard transitions and split-pane return. Test shared Library edits and all archive paths including cleanup before release. External relations remain directed and covers use Files or Photos.

**DI-05, DT-08, CL-96 through CL-98** · [8L.1](docs-8l1.md) addresses the saved-view-only path on an empty store. Two writes remain independent. Verify interrupted placement, relinking, both panes and the four video comparisons on Apple hardware. Bounded cards use the existing detail editors. Richer record pages and full inline configuration remain later work.

**Build 286** · [DT-04 and DT-16](docs-8k2.md#build-286) now reach formula preview 44 and queue Return. The mounted test waited on an RTF checkpoint. Rerun with the document save and disk checks before closing. All four DocsCellPageTests passed in Debug. Release and iPad checks remain open.

**Docs 8K.4** · DT-20–23 await package, hosted and [iPad checks](docs-8k4.md). Check transition reversal, first responder, large grids, scroll restoration, stale prompts and PDF clipping. Build 284 DT-04 and DT-16 remain open until rerun. Cross-note clipboard transfer carries literal titles.

[Build 284](docs-8k2.md#build-284) reopened DT-04 and DT-16. One of 182 hosted tests failed. UITextField lookup and preview previously shared a failure line. Retest the revised workflow on Apple. All six DocsTableInspectorTests passed in the supplied run.

[8K.3](docs-8k3.md) · DT-17 through DT-19 need Apple execution and iPad checks for popover placement, keyboard priority, repeated structure edits, selection changes, large type, dark-paper contrast and exported typography. Preserve earlier 281 and 8K.2 verification items. Older readers can drop the optional Docs font and code overrides on resave.

[8K.2](docs-8k2.md) reopens DT-04 with DT-14 through DT-16. Verify repeated addresses, focus, keyboard clearance, interrupted drags, imported replacement, stale errors, graph performance and visual timing on iPad. Apple compile and hosted results remain open for both build 281 repair and K2.

[Build 281](docs-8k1.md#build-281--dt-09-and-di-04) · DT-09 reopened for a missing Classic renderer return. Debug compilation failed before simulator execution. Confirm the repair on Apple and retain build 279 verification.

[Docs 8K.1](docs-8k1.md) · DI-04 and DT-11 through DT-13 await Apple execution and physical checks. Verify pinned labels at zoom, edge scroll, multiline text, custom widths, floating keyboard, drag cancellation, long-sheet performance and exact visual timing. Preserve build 279 retests. DT-04 reference selection remains K2.

[Build 279](docs-8j2.md#build-279-follow-up) · Debug passed BM-09, nested creation and card archive tests. BM-10 failed again with overlapping adjacent carets. DI-03, DI-06, DI-09 and BL-13 remain open after missing menu restoration on Cancel and a transition error in teardown. Both repairs await Apple reruns and a physical check.

[Build 278 and 8J.2](docs-8j2.md) · BM-09 and BM-10 remain open after three Debug assertions in two tests. Live UTF-16 offsets and terminal line spacing changes await Apple execution. BL-13 through BL-15 need real navigation, keyboard, fold, image, archive, backlink and motion checks. Remote backdrop browsing and interactive card appearance in flat exports are outside this implementation.

BM-03 through BM-05 and BM-12 through BM-14 await Apple builds and physical iPad verification. Check press arbitration, native text, edges, zoom, rotation, long notes, pane changes and one-step undo. The complete mixed PDF drop depends on M4 file cards. [Device checks](docs-8j1.md).

8I.3 DS-09 through DS-12 await Apple execution and a recorded keyboard comparison. Verify native RTF, typed Return, paste representations, applied ranges and nested dismissal. Focus lines are editor decoration. Formula inserts editable source and Mention targets this Doc. Older builds may show the new divider markers. [Device scope](docs-8i3.md).

Build 275 Debug showed both Page history journeys passing and one DI-09 failure for the Page card title. [Search repair and 8I.2 device matrix](docs-8i2.md) await Apple verification. BM-09 through BM-11 remain open for physical handles, double taps, protected replacements, focus, layout and interrupted drags. Check rich paste and input that bypasses delegate preflight.

DI-09 through DI-11 track 8I.1 menu placement, block entry and command effects. Verify the [device matrix](docs-8i1.md) and pending 8H.2 Page history run. Keyboard occlusion, real provider outcomes and complete visual and per-command parity remain open.

Build 273 Debug passed both Insert keyboard routes. DI-06 and KA-07 are open for mixed Page and typing history. A save expectation received queued and reload. [Follow-up tests](docs-8h2.md#build-273-follow-up) distinguish a recovered first edit from a normal snapshot. Release and iPad results are outstanding.

DI-02, DI-04, DI-08 reopened on the 8H.1 shortcut failure. A clean end-edit save and reload preceded the missing picker. [8H.2](docs-8h2.md) addresses this sequence and stale writes. Apple rerun and physical DI-03 through DI-06 confirmation remain open. No evidence links every reported device failure to this sequence. Empty-store creation stays in L1. PF-30 remains independent.

DI-03, DI-04 and DI-06 remain open. [8H.1](docs-8h1.md) adds tests for retained prefixes, stale completions, target loss and persistence. A command sharing a reload pass can consume the revision without installing the body. Whether that ordering occurred on the affected device is unknown. DI-05 still requires an existing saved view. No PF-30 change.

Docs device evidence after 8F reopens DI-03, DI-04, DI-06 and DT-04 for live verification. Page, Toggle and Code can leave slash text. A table can coexist with its prefix. An equation preview did not establish visible insertion. A range pick produced an adjacent repeated reference. No root cause or repair is established. DI-05 covers saved views, while creation from an empty store is a missing route. BM-05 remains a direct manipulation gap. [Reproductions and timestamps](docs-8g.md) · [First divergence procedure](docs-8g-work.md#h1). PF-30 still needs hardware evidence.

DA-02 and PF-30 — Job 269 showed centered sheets and readable text under the resolved table in both modes. Check stale positions on the first frame, large type with truncated dates, horizontal popup controls and the original startup incident on iPad. The DA-01 console parsing failure in job 268 was corrected using structured test results. See [evidence](docs-8f.md).

DA-01 through DA-05 and PF-30 — No physical iPad is attached to the Windows checkout. The Debug-only simulator baseline did not exercise optimized startup. Marked text could still trigger cached history and navigation actions. Confirm the guards with live input methods. Keep Release hardware performance, provider recovery, VoiceOver, Pencil and the reported crash open.

PF-30, DT-01 through DT-10 — Job 265 passed against 10d2b64. The mounted simulator test preserves a single writing view across widths. The original signal 11 happened on physical hardware in build 261. An optimized launch on the same device and private document remains necessary to confirm the mitigation. Keep keyboard, gesture, accessibility, preview and export acceptance open.

DT-01 through DT-09 — Physical iPad acceptance remains open. Verify dirty sheet dismissal, keyboard retention, focus after style and formula edits, VoiceOver, small gutters, custom colors on dark paper, dense grid performance, shared placement recovery, Classic, Reading, both panes and native restore. The hosted tests cannot establish device visuals or fix confirmation for PF-30.

PF-09 and PF-30 — Build 261 crashed twice on opening a two-page Doc. Swift runtime recursion suggests stack pressure. No app call site is identified. Verify the new lazy boundaries in optimized builds on the affected iPad and collect a symbolicated IPS privately on recurrence. No evidence connects canvas redraw warnings to these crashes.

DI-01 through DI-08 — Check actual keyboard and IME selection retention, compact keyboard fit, Focus, VoiceOver, Files and photo provider cancellation, multi-page scanner, microphone permission and stale picker completion during pane switches. Test automatic and manual asset cleanup after undo. The prior slash menu deleted the prefix before a picker returned. The new picker checks the source before committing.

BM-01 through BM-08 — Verify the horizontal gesture beside native selection and screen edges, row dragging and cancellation, sweep versus scroll, compact layouts, VoiceOver, hardware keys and split swaps on an iPad. Dragging targets visible rows. Use Move To for distant or collapsed destinations. TextKit editing and print retain the unfolded document. Moving between notes still requires recovery and incoming-link support.

DS-01 through DS-08 — Verify the new Docs header, context bar, Aa presentation and nested font/color pickers on iPad. Check compact split panes, floating keyboard avoidance, marked text, VoiceOver, custom text contrast across paper changes, long notes, cover cropping, interrupted provider restore and history after cleanup. The 8A visuals were proposals. No live Craft or physical Veritas visual comparison yet. RTF has no swatch identity. An imported opaque fill within one RGB byte per channel of a built-in highlight can follow the ink when switching paper or exporting PDF. Check custom colors on device.

Phase 8A evidence gap — The [Docs review](docs-8a.md) combines published Craft guidance and package metadata. Native Craft visuals, actual iPad gestures, keyboard avoidance, VoiceOver, pane behavior and rendering remain unverified. Mockups do not close any device cases.

KA-01, KA-02 — [Job 250](https://app.circleci.com/workflow/298613ed-c657-4e32-933d-121d10d232f8/job/f71573c2-6635-4740-830d-34edd8af8b80) on 14019c8 passed package and focused suites. Hosted tests did not run because UIKeyCommand.action is optional. TextKeyboardHistoryTests lines 18, 27 and 41 now require a selector with XCTUnwrap before dispatch. The [cumulative 7E build](handover.md) passed all four keyboard and history tests with the original assertions. Check real keyboards and assistive input on iPad.

Phase 7E.4 Performance and regression review — Profile actual iPad memory, open, edit, scrolling, search and export time. Test real keyboard and Pencil input, VoiceOver, both pane roles, both orientations, light and dark paper and provider restore.

Phase 7E.3 Keyboard, accessibility and pane history — Check both panes with a hardware keyboard, marked text, slash navigation, VoiceOver, large text, Reading, Focus and rotation. Mix task, typing and table undo, switch notes and retry redo after a new edit.

Phase 7E.2 Tasks, restore and export — Test renamed Daily Notes, midnight, alerts, trash and restore conflicts. Compare old and new archives in a disposable Files provider, including scoped previews beside dividers, emoji, anchored tables and breaks.

Phase 7E.1 Text Note discovery — Check cold upgrades, restored and deleted notes, open split panes, stale results, dynamic type, keyboard focus and large libraries on iPad. Backlinks reflect saved links, so check pending edits in the opposite pane.

Phase 7D Writing and Daily Notes — Verify keyboard, selection, active audio, Focus exit and undo in both panes, narrow layouts, date changes, duplicate restores, backup, cancellation, current-subject creation and template assets on iPad.

AC-06 — The editor sheet chain exceeded the Swift type-checking budget on 5f3257b. Job 244 passed the hosted suite and Release build on ebe64ff after splitting the view expressions. Check presentation, dismissal and pane focus on hardware. See [7C evidence](handover.md).

Phase 7C.2 Whiteboards and explicit page breaks — On iPad verify preview refresh, draw and return in each pane, missing boards, mixed undo, selection, copy, keyboard deletion, break positions around images and tables, long or consecutive sections, and printed output.

Phase 7C.1 Code and equations — Test script and fraction alignment, long snippets, clipboard whitespace, unsupported input, mixed undo, templates, dark paper, anchored objects, PDF text and equation display, keyboard and VoiceOver. Verify legacy and restored libraries on iPad.

TK-01 — Empty range conversion accepted a caret inside an emoji on macOS in job 239. The composed-character check passed jobs 240 and 241 with the original assertion and a new combining-mark case. Verify keyboard placement and paste on iPad. See [7B evidence](handover.md).

Phase 7B.3 Local reminders — Use a disposable iPad library. Verify disabled and denied states, a foreground and background alert, launch by tap, returning from another open note, stale and completed reminders, undo, restore, time zone change, a queue over 48, unrelated requests and the LiveContainer setting. Inspect keyboard focus, VoiceOver, split layouts and lock-screen privacy. No physical delivery claim.

Phase 7B.2 Offline Tasks — Check old and new checklists, merged and split paragraphs, rich links, typing, completion by tap, schedule edits, move, duplicate, both undo paths and restore. Filter at midnight, change time zone, check offline and open same-name tasks from both sides. Verify selection and focus. Check TK-01 with emoji and combining marks.

Phase 7B.1 Content Templates — Use repeated copies in both panes, emoji, empty notes, page titles, dividers, formula cells, wrapped photos, legacy assets and nested links. Change the source, undo and redo, restore an archive and compare the source and copies. Check missing assets, selection and rotation. Reading must prevent changes.

BL-06 — The 7A.1 model build failed. After restoring Hashable on TextBlock, the corrected model and cumulative editor job passed. [Build evidence](handover.md) covers automated verification. Physical iPad rows below remain open.

Phase 7A.2 Pages and Blocks — On iPad use repeated text, trailing blanks, links, dividers and anchored objects. Fold nested headings and sections, drill down and return, then verify range operations, link routing from both panes, deletion, restore and mixed undo across reopen. Check Reading, appearance changes, tablet keyboard focus and long notes. Compare exported content to the unfolded body.

Phase 7A.1 Text block model — Check legacy and archived notes, emoji, CRLF, blank lines, rich formatting, divider markers, moves, locked objects and duplicated formulas or shared placements on iPad.

The [CircleCI cumulative build](https://app.circleci.com/workflow/8b9c08f3-fc5e-496a-98da-95c980b03b80/job/3ad3fcc2-e0ba-4227-a08a-c0fb7900571c) passed on ca49dbd with all 6F.4 tests present. The earlier dafead6 job error has no confirmed cause. Verification still requires physical iPad input, VoiceOver, display and keyboard checks, real Files providers and performance traces. See [the Phase 6 review](craft-text-tables-review.md#phase-6-architecture-review).

Phase 6F.5 — Test VoiceOver, keyboard, narrow panes, both rotations, dark mode, undo with competing writers and the full CL-01 through CL-95 sequence. Profile large views, repeated placements and exports with Instruments. Device verification remains open.

Phase 6F.4 — Repeat with a disposable Files provider, interrupt sync before manifest publication, disconnect storage, restore mixed archives with every policy and confirm both pane previews refresh. Device verification remains open.

Phase 6F.3 — Compare collapsed and hidden fields with complete output and re-decode JSON. Inspect PDF pagination and clipping, multiline text, permission failures, duplicate links and missing placements on iPad. Device verification remains open.

Phase 6F.2 — Check rapid query switches, edit and restore, VoiceOver, keyboard navigation, mixed source filters and large libraries with unavailable files. Device verification remains open.

Phase 6F.1 — Try mixed and sparse grids, invalid options, XLSX caches, cancellation and storage failure in every layout and both panes. Verify undo and reopen, VoiceOver and keyboard controls. Device verification remains open.

Phase 6E.2 passed the [CircleCI macOS and simulator job](https://app.circleci.com/workflow/89a3caa2-8b44-44a8-b923-c6fadce0676b/job/9b147bce-e206-4a95-862b-77f58cdf0293) on 56ba06d. Physical iPad [placement checks](../Regression/README.md#collections-in-notes-on-ipad) remain open. Verify focus and keyboard shortcuts with the editor over either pane, drag cancellation and immediate pinch, text reflow with dictation, paste, undo and rotation, repeated placements, deleted pages, shared refresh, single-note privacy and provider restore. Measure scrolling and peak memory with many distinct saved views. Canvas previews are viewport-limited. Text Notes and the manager request all represented views, and each distinct view still evaluates the filtered dataset. Back up notes and Collections separately before downgrading. Older writers can discard placement geometry. The checkpoint's Linux MOBI and stationary grid failures remain unresolved.

Phase 6E.1 requires Apple validation of the nested relation picker, draft retention, summary controls and [CL-51 through CL-61 device steps](../Regression/README.md#relations-and-summaries-on-ipad). Opening the picker still uses the existing library listing, which decodes each Collection once. Check memory with large libraries. The related page inspector is read only. Preserve a separate full library before downgrading schema 4. Linux MOBI and stationary grid failures remain open.

Phase 6D adds [CL-39 through CL-50](../Regression/README.md#gallery-kanban-and-record-pages-on-ipad). Older readers cannot open schema 3 Collections. Keep full originals before downgrading or restoring on another installation. Board moves and page saves use the existing whole-Collection history and file writes. Check large bodies, memory limits, scroll position after re-evaluation and interrupted writes. Record text is plain text. Relation selection and note embedding remain future work.

Linux evidence covers the underlying data, presentation and local backup paths. Native builds, hosted folder, ZIP and legacy recovery, single-note privacy, provider failures, drag recognition, keyboard focus, VoiceOver, rotation, accessibility sizes and Instruments still need Apple verification. Both expanded builds retain the 6C MOBI missing-content failure and NativeInk stationary grid failure. See [handover](handover.md) for counts and controls. No release sign-off.

Phase 6C.2 still needs native compilation and iPad evidence for CL-21 through CL-38. Check shortcuts with a hardware keyboard and a sheet open, pinned headers, narrow layouts, VoiceOver, a saved record leaving a view, repeated membership edits, filtered-empty tables, large text and fast view changes. The focused tests cover underlying drafts and presentation state. They cannot establish SwiftUI focus, layout, scroll continuity or Files provider behavior. The two previously recorded Linux failures reproduce on 80dfac4 and both 6C builds. No release sign-off.

6C.1 adds a schema boundary. A 6B reader will report a configured Collection as unavailable. Save the full library separately before downgrading. Verify schema 2 through native Files, ZIP and legacy restore, including trash and interrupted writes. CL-37 and CL-38 require device checks. Model timings exclude file decoding, snapshot encoding, SwiftUI layout and scrolling. Existing library listing and undo costs still apply.

Phase 6B addresses the 6A backup gap and the note requirement for folder restore. Keep BK-01 through BK-12 and CL-01 through CL-20 open for native verification. Test the Files picker, temporary drop URLs, providers with evicted files, atomic replacement, space exhaustion, file protection, interrupted sync, older archives and Collections-only ZIPs on Apple platforms. A provider that refuses atomic replacement will report an error. Other devices writing the same destination concurrently remain unverified. Old app versions can drop placements on resave or omit Collections on the next backup. Preserve the originals and a separate full backup.

Damaged or future-version Collections are unavailable. A fresh export preserves their bytes. A changed unreadable file blocks replacement of a published copy. Restore skips unreadable local Collections even on overwrite. Preserve damaged files separately and recover into a clean library. Legacy archives materialize the entire library in memory. Listing validates each file and undo encodes the current Collection. Check dense libraries and large histories on device, including navigation, VoiceOver, Dynamic Type, keyboard shortcuts, rotation and pane focus. Relation selection and note embedding are outside 6B.

The supplemental Linux package run reproduced two failures on 3632133 and Phase 6B. Foundation returned nil decoding CP1252 in the MOBI fixture. The ink preview test reported two failed containment checks with Linux CGRect and a scratch scale adapter. See [the comparison](handover.md). Rerun FileParsersTests and NativeInkTests with Apple frameworks before drawing conclusions about import or rendering. Preserve the original tests.

Phase 5 addresses the earlier XLSX source-loss observation for new imports. A lost expression in an older note cannot be reconstructed from a result. Keep the original workbook. Shared, array, external, absolute and off-page formulas remain marked unsupported. Earlier Veritas versions may discard the new metadata or interpret a stored expression differently. Verify TB-18 through TB-21 on Apple, including Files providers, VoiceOver action order, keyboard and Pencil interaction, cancellation and anchored text reflow. The Linux ZIP test adapter exercises zlib. Apple's Compression framework still needs the native suite.

TB-14 through TB-17 still need Apple builds and iPad evidence. Check tap targets at low zoom, narrow Split View, rotation, cancelled drags, dark-paper contrast, keyboard focus after insertion, anchored wrap and undo. Compare exported PDF text positions and colors with the source. The appearance preview uses address labels on white. Markdown, RTF and plain clipboard text retain their existing text representations. Earlier apps can discard new optional width and tint fields on resave.

TB-10 through TB-13 need Apple UI, PDF, clipboard, search, undo and iPad coverage. Check narrow sheets, currency names, dark-paper headers, trimming, wrapped text and both panes. Numeric source input retains the existing decimal-point syntax. Formatting localizes the display. Earlier versions can drop formatting and header metadata when resaving.

TB-08 and TB-09 require real clipboard, search, PDF, portable restore and both-pane verification. A very fragmented sort may expand an expression beyond the parser limit. Check #LIMIT! and undo before saving if needed. Local formula copy retains metadata within the running app only. Number display formats and persistent headers remain separate work.

TB-07 still needs the hosted TableEditorTests and keyboard, rotation and narrow Split View checks on Apple hardware. Confirm Enter, Escape, caret insertion, focus after dismissal and undo chronology. The sheet uses a separate reference grid to preserve canvas gestures.

TB-05 through TB-09 require Apple and device tests. Keep legacy and pasted expressions inert. Preserve source when displaying, searching and exporting results. Older app versions can discard optional formula intent on resave.

TB-01 through TB-04 await Apple build and device evidence. Check late editor writes after sorting and narrow-pane menus. The existing [XLSX formula fidelity risk](craft-text-tables-review.md) remains open. No workbook parser change in this pass.

PF-17 simulator on 0234e43 moved ink by the correct page distance but failed the absolute position check by 0.1 pt at 15% zoom. Corrected test pending Apple rerun. Device issue remains open.

PF-17 reopened on Build 213 after bf08b05. Drawer order updates while canvas ink stays at old coordinates or disappears. Verify immediate PencilKit placement, including repeated swaps with both pages visible. A conversion error was logged but its connection to rearranging is unknown.

PF-17, PF-20, PF-23 and PF-24 remain open after 1d7dcfa. Check page movement without a zoom, Insert Space with dense mixed content and nested Pencil shapes in both reading modes. Changes pending Apple build and iPad recording.

Build 211 recurrence. Lasso selection, held connectors and labels, page reorder, reader grain, marker flashes, Insert Space, transform bounds, images, media and mind maps require device verification. The isolated missing stroke has no confirmed cause. Inspect INK rejection events if it recurs. Pin clipping at the bottom of the pane is tracked by PF-29.

Build 210 on c61cc3e reopened PF-16. PF-17 through PF-26 require iPad evidence for history, page reorder, fixed pins, previews, shape contours, reader grain, hover and transform stability. No hardware closure from portable checks.


This is a triage list. The [catalogue](regression-tests.md) defines acceptance and the [handover](handover.md) holds detailed attempts. A historical report is not proof that the current branch still fails. Record the exact tested SHA, environment, evidence and remaining risk when changing a status.

## First priority — stationary ink

**Build 203, PF-16.** All seven issues remain open for hardware acceptance. See the [iPad checklist](ipad-checklist.md) and [phase records](handover.md). Check native selection and Chain on newly held shapes, partial erase bounds, Lasso and eraser cursor replay, stale deletion display, rapid barrel switching and switching out of object tools. Do not infer the cause of a specific flash solely from SwiftUI update frequency.

**Native baseline PF-14 and integration PF-15.** The user ran the scratchpad and reported successful snap and eraser tilt with no flicker. Mixed undo, marker order, page edges, delayed callbacks, guides, selection and distant whiteboard rebasing still need device testing. Native recognition uses the existing private bridge and may be unavailable on another OS. Keep editor issues open until compared in real notes.

**Build 200.** First Pencil shape flashes on creation. Lasso and eraser cursors can flash at drag origin. Local work over 949fe6d covers initial canvas handoff and hover replay. Check the [build 200 procedure](regression-tests.md#incident-history). The report also shows erase refreshes up to at least 234 ms. Performance remains open.

**Build 199.** First-cut brightening on snapped Pencil geometry and a stuck hover ring after snapping remain open. The local candidate over 3d9a690 coordinates native ink with the shape update and separates contact from hover. Verify the [first-cut sequence](regression-tests.md#incident-history) on hardware before closing. Include presentationMs in performance comparisons.

**Build 196 device recurrence.** Lag and flicker after shape cuts, delayed or lost hover and misplaced Arch remain open. Local changes over 294d124 address page ownership, damage tracking, mask work and hover state. Check the combined sequence in [incident history](regression-tests.md#incident-history). The report does not establish the build SHA, simulator result or exact frame cost.

**FL-14, FL-16, ER-08, UN-03. Historical simulator failure at 79f254d. Candidate be3474e needs verification.**

[CircleCI job 195](https://app.circleci.com/pipelines/gh/SkaiVerse/Veritas-Copy/195/workflows/dda6edcb-3b02-4aab-bd0d-4eaf52d840c7/jobs/195/parallel-runs/0/steps/0-106) showed six differences in one test. The cached alpha, changed region and deletion probes passed. Display alpha changed from 130 to 132 at steps 1–4 and to 139 at steps 5–6. Stored identity, crop growth, point alignment and filtering alone did not resolve display instability.

The candidate uses fixed 256-pixel display cells and clears stale damage on raster refresh. Check the newest build for its actual SHA before editing again. Inspect [CanvasRenderingTests](../Regression/iOS/CanvasRenderingTests.swift), especially `testEraseAndHistoryKeepStationaryGrid`. Preserve exact comparisons, replacement and empty-drawing checks. On iPad examine fractional zoom seams, dense-note memory, eraser switching, pan, undo, guides and selection resize in each pane. Distinguish older notes from new ones.

## Reports to verify when touching these areas

| Cases | Last concern | Evidence needed |
|---|---|---|
| CH-01–CH-05, CH-13, LS-02, LS-10 | Fragments changed style or blurred, gaps selected deleted ink, reselection flickered | Cut an outline twice, select each piece, shrink one axis, rotate, reopen and compare untouched ink and gaps |
| SH-01, SH-13, SH-14, GU-01, GU-02 | Snap and guides lost Pencil grain or width | Compare held, lifted and reopened marks at matching width, pressure and angle |
| AR-01–AR-09 | Ghost eraser or Arch at a stale position | Test hover, pause, squeeze, tool changes and pane switching with a supported Pencil |
| CH-08, EL-11 | Distant endpoint attraction and locked-object interaction | Exercise rotated edges, groups, undo, reopen and both split panes |
| BK-01–BK-07 | Files picker stayed open on folder selection despite successful portable restore | Repeat on a clean disposable installation with real local and cloud providers |
| PF-12 | Subject color change crashed once and worked after restart | User asked to defer changes. If repeated, collect matching crash report and reproduction steps privately |

Close issues only against the requested behavior. Preserve failed approaches and link the successful build or device report. Do not mark an unrun case passed.
