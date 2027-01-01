# Regression execution guide

## Q03 · Matched comparison records

Run `python3 Regression/docs_comparisons.py /private/plan FULL_SHA` against a private plan copy. The command checks 176 IDs, 21 explicit exclusions and four P1 report rows. Its exit code describes the ledger structure only. Review each matched pair at the same viewport and appearance before assigning a result. Record the press, movement, reversal, lift, next action and persisted result separately. Include both swipe directions, return to empty and sparse sweep. Capture VoiceOver, Reduce Motion, large text, keyboard, pointer, portrait and landscape in single and both Split panes. Record version, OS, device, application build, SHA and first mismatch. Keep all recordings private.

## IT-21 · Disposable version recovery

Run the disposable version fixture in DocsScopedExportTests. Check wrong owner and injected budget failure before a successful scratch readback. Actual full-volume errors, retention, deletion, background interruption, cold start, old clients and asset preservation across backup and restore need separate proof before enabling any history writer.

## IT-20 · Migration review

Inspect DocsMigrationReview using disposable data only. Repeat with duplicate source IDs, reordered package members, a changed body and an unrelated destination. Before enabling migration require a verified durable receipt tied to destination readback, conflict handling, source-specific conversion, interrupted writes and rollback without touching the source.

## IT-19 · Read-only TextBundle review

Run MarkdownImporterTests and inspect TextBundleReview against exported v2 members. Test case variants, Unicode normalization, encoded separators, unknown types, repeated links and code samples. Files-provider acquisition and publication remain gated. Reopen and verify exact attachment bytes before enabling an importer.

## IT-18 · Word export

Use DocsScopedExportTests and open the same file independently in Word and Pages. Check Unicode, XML punctuation, empty runs, tabs, bold, table rows, heading levels, breaks before and after tables, repeated images and unique relationships. Test Letter and A4 both ways and with numbering toggled. Inspect every XML and media member in a scoped copy for secrets and hidden siblings. Abort on missing images and changed ownership. Compare share bytes to preview and check cleanup on cancel.

## IT-17 · Local Library usage

Compare saved content byte lengths on a disposable copy with a known set of shared files. Include repeated references, two extensions, Collection-embedded media, a missing target, draft workspace, unreadable, oversized and linked files, trash and both handwriting modes. Cancel then refresh. Inspect read-only operation offline without a backup provider. Confirm large text and VoiceOver labels. Compare note and attachment bytes before and after.

## IT-16 · Hierarchical Docs export

Use a disposable Library. Give sibling folders identical names and one child the same label as its parent. Include path separators and combining marks, repeated titles, empty groups, unfiled Docs, both handwriting modes, trash, a stale revision and a malformed parent. Compare reviewed relative paths with independent ZIP extraction on another platform. Inspect Markdown with and without subpages. Test a mounted peer with newer edits, a private record, a changed selection, oversized output and cancellation. Inspect temporary cleanup. Compare both originals and backup mirror settings before and after.

## CL-116 · Complete record attachment ZIP

Run CL-115 first. Use two same-title rows with different files of the same display name, a voice recording, marked-up picture, sketch, link and private board. Check the explicit archive against the complete source. Extract on another platform and follow each relative attachment link. Verify media bytes, visible markup, separate owners, absent board payloads, nested data and original photos. Cancel a large batch, change the revision and switch scope during review. Check that saved view, drafts and ordinary individual files cannot reach this option.

## CL-115 · Individual record Markdown

Read properties independently as the JSON flow sequence under the YAML properties key. Preserve order, repeated names, Unicode, newlines and literal scalar types. Compare saved view versus explicit Complete with CL-82 and CL-83 fixtures. Verify record counts, hidden lanes, files, relation scope, cancellation, stale revision, provider failure and cleanup. Never include staged private drafts.

## WD-17 · Daily Notes date range

Prepare two different Docs on leap day, another after a spring DST transition, an empty day and a trashed revision. Exercise same-day, reversed and empty ranges. Check sorted filenames, Unicode, restored duplicate identities and which subpages are included. Compare raw Markdown independently. Check a pending save, missing file, stale mounted editor, changed destination, cancellation, share cleanup and both split roles. Confirm the Calendar created no notes. Verify Files, backup mirrors, handwriting and other panes are unchanged.

## AC-20 · Diagram evaluation

Run DocsSourceAndSketchHostedTests in the isolated test target. Compare the node, connector, direction and last-valid transitions. Use a plain code block as a negative control. Reopen and export its literal text unchanged on iPad. No app integration or network provider is part of this test. See the [diagram contract](../progress/docs-mermaid-and-code-contract.md) before any activation.

## AC-19 · Inline formula source

On iPad compare [Craft inline notation](https://support.craft.do/en/write-and-edit/math-formulas) with explicit Formula and normal typing. Select the entire expression including delimiters. Try older single-dollar input, new double-dollar input, mixed scripts, tags before and after, a link, a currency pair and an incomplete expression. Confirm clipboard, caret, IME, original spelling, PDF, RTF, Markdown, restore and older client readability. Separately inspect baseline and inline layout. A preview in a sheet does not establish inline rendering.

## AC-18 · Offline formula coverage

Use [Craft formula examples](https://support.craft.do/en/write-and-edit/math-formulas) in light and dark, large text, narrow panes, keyboard and Pencil. Compare both script orders, tall fractions, roots, matrices, malformed rows, excess columns, oversized source and invalid commands. Check baseline, gap, clipping and reading order. Compare the block, preview and PDF. Verify exact original source through Markdown, backup and older readers. Keep unsupported notation editable. Never treat a parser test as visual proof.

## AC-17 · Recording actions

Use two disposable recordings with different spoken tokens. Reorder or remove the first during transcription of the second. Test duplicate IDs and labels, interrupted recognition, denied permission, stale results after closing and switching panes, existing transcripts, shared filenames and a content-addressed file. Reopen the Doc, record and board after each change. Check the target and peer separately in both handwriting modes.

## DI-22 · Attachment layout

Compare the compact row and tile in V12 at 44 and 52 seconds, plus the wider Web treatment. Exercise each attachment independently with a narrow split, Dynamic Type, keyboard, Reading and a nested record. Check unsupported and missing files. Switch the layout while a thumbnail loads. Verify the card remeasures and the next paragraph remains reachable. The choice is local to the open pane.

## DI-21 · Live Text

On capable and unsupported iPads compare the + menu at a plain caret, a text range, during marked composition and beside a photo. Repeat while recording, in Reading and in both panes with a nested record. Test switching pane with a menu open. Capture disposable Unicode text, cancel, retry, insert, undo, redo and reopen. Verify caret location and unchanged camera roll, clipboard and peer history.

## DI-20 · Capture a photo

Use physical iPad hardware and a disposable test image. Compare Camera, Scan and Gallery. Verify no request until Camera is chosen. Test denied permission, unavailable camera, interruption, recording in progress, swipe dismissal, retry and stale pane. Confirm orientation, one history step, 2048 pixel asset bound, private record ownership, backup and no Photos library write. Run BM-20, DI-07, DI-14 and IX-19.

## BM-24 · Move between documents

Use a disposable library. Select a linked rich paragraph and a sibling. Include a trailing empty row, later photo, nested text and identical titles in different folders. Try a live peer, closed and changed destination, external backlink, legacy source, task, template, Collection and private board. Verify the confirmation identifies both owners. Interrupt publication after staging, destination replacement, source replacement and manifest replacement. Reopen twice and compare both bodies, IDs, assets and links with the before-images or the completed result. Retry, undo, redo and restore. Exercise existing Daily and in-document moves, both panes and handwriting modes independently.

## BM-23 · Merge Into One Block

Follow [Craft block merging](https://support.craft.do/en/write-and-edit/blocks-and-pages) on iPad with a keyboard and pointer. Compare the command, line positions, first style and bold and linked spans. Repeat in a Collection page and subpage. Include empty and final rows, later anchored objects, unrelated links and inbound block links. Reject disjoint selections, wrappers, children of different parents, structural rows and marked text. Change focus, edit, close or swap panes before using a stale action. Exercise failed persistence, undo, redo, reopen, export and both handwriting modes.

## BM-22 · Emoji shorthand

Compare the colon picker in modern titles and blocks with [Craft emoji entry](https://support.craft.do/en/write-and-edit/formatting/emoji). Type and backspace through a code with both keyboards. Scroll to another item, cancel once, then choose. Confirm Return without a highlighted choice remains native. Include an existing emoji, composed marks, a selection, a URL, styled and monospaced text, Slash, mentions, tags and a record subpage. Change route and pane before choosing. Undo, redo and reopen. Check both handwriting modes, Classic and Reading.

## IX-30 · Search across Docs

Use two active Docs and two saved Docs. Put a phrase in a heading, a year in a table and a negative term in a later block of only one owner. Verify mixed queries, title-first ordering, matching previews, embedded sources and duplicate names. Remove a destination and change a peer draft between query and activation. Check cancellation, fresh results and no save, recents change or global search write on a failed jump. Compare separate handwriting search before and after.

## IX-29 · Bounded Docs patterns

Run DocsSearchPatternTests. Repeat the comparison 48 examples with case changes, an emoji prefix and a complex family emoji. Try malformed syntax, backreferences, nested repetition, an oversized query and many thousands of hits. Verify cancellation and failed searches discard accumulated ranges. Check exact positions and adjacent content before and after. Record responsiveness on the same iPad in each pane.

## IX-28 · Docs search syntax

Create Project Plan, Plan for Project and a page named Project under a folder named Plan. Repeat with parent and child tags, duplicate labels, case changes and emoji in both panes. Compare unquoted words with "project plan" and smart quotes. Confirm a phrase cannot bridge fields. Paste 513 UTF-16 units or 33 words, press Return and verify no stale destination opens. Try project -draft, project -"next steps", two exclusions and a quoted "-draft". Check title, path, alias and tag branches. Submit during a query change. Clear and check Recents. Repeat while a closed Doc loads. Check four-finger Quick Open and both handwriting search modes before and after.

## IX-27 · Sidebar document actions

Use a disposable Library. Compare the folder, Starred and tab rows in narrow and docked panes. Verify swipe cancellation, vertical scroll, menu and VoiceOver alternatives. Compare note, asset and catalog contents before and after each action. Test duplicate titles and a save in progress, unmount and remount a peer while confirming Trash, relaunch, check task alerts and OCR, then restore from Trash. Run IX-13 through IX-16, IX-19 and BK-14 alongside this case.

## TK-27 · Managed Inbox ownership

Use isolated candidate records in DocsStorageCompatibilityTests. Do not enable a live writer without IT-15. Test empty, valid, wrong library, missing, ambiguous, publicly indexed, trashed, Daily Note and unstable task IDs. Verify an ordinary Doc named Inbox remains independent. A failed ownership check must never auto-create, overwrite, delete or merge.

## IT-15 · Storage compatibility

Use the [S01 register](../progress/docs-storage-compatibility.md) and disposable old and current builds. Record per-writer preservation, rejection, visibility, recovery and backup outcomes separately. Execute the frozen DTO and real manifest recovery cases in DocsStorageCompatibilityTests. No fixture authorizes a migration.

## WD-16 · Calendar task selection

Compare the actions on an adjacent date with Clip 02. In Home Calendar start from a day menu, review the owner and badges for each item, choose a subset across two disposable Docs, cancel and repeat. Change the last owner before Save, test partial reads, then repeat with success and reopen both Docs. Inspect alerts, history, backup and scheduled completion counts.

## WD-15 · Adjacent Calendar days

Compare V49 at 4 and 12 seconds and V50 at 10 seconds in single and both Split panes. Exercise Monday and Sunday starts, leap day, skipped civil dates, incomplete reads, large type, empty dates and restored duplicates. Compare counts to the selected-day list and confirm unchanged manifest and notes before an explicit action.

## TK-26 · Multiple task changes

Use two disposable Docs and stale the last owner before committing. Compare note, manifest, alert and backup state and repeat with pending saves, same-title rows, filtered and collapsed groups. Measure one RTF encode per changed Doc, large batches and failed publication recovery.

## TK-25 · Pinned task sources

Test 20 and 21 in Tasks with separate windows, narrow Split, search, duplicate titles, an empty Doc and a deleted owner. Compare note and manifest bytes before and after pinning alone. Record scene restoration separately. No cross-device or archive pin persistence is claimed.

## TK-24 · Task groups

Compare V50 at 19 seconds with single and both Split panes, large type and VoiceOver. Follow each duplicate title into its own Doc, then repeat in a flat sort and verify the same block. Check offline after restoring two same-day Daily Notes.

## CL-114 · Collection row position

Use a disposable Collection with title values Match A, Hidden, Match C. Search Match, move A below C via number actions and clear search. Expect C, Hidden, A. Reset, sort and check the guidance. Repeat with two memberships and both Split panes. Verify no status, summary or disk change. For a drag, check the insertion guide, cancellation, external drops and a changed revision before release. Session order expires on remount.

## Docs cover illustrations · DS-25 · 2026-12-31

Run [DS-25](../progress/regression-tests.md) with DS-06, DS-13 and DS-24. Check all three designs on a real iPad, both Split panes, rotation, Cancel and restoring an applied cover from backup. Run DocsPageStyleFocusTests on both simulator configurations. Catalog presence alone is unverified.

## Build 343 · DS-19 DS-18 · 2026-12-29

The portable test test_pages_backdrop_returns_its_view catches the omitted return in this multi-statement helper. Run python3 Regression/check.py --full on macOS and require the hosted DocsBreakR6Tests in Debug and Release. Check Pages in single and both Split panes, portrait and landscape, with two breaks and a table. Verify sheet alignment, moving gutters, zoom, rotation, typing below the boundary and Reduce Motion.

## Build 342 and Collection page tools · CL-109 CL-111 CL-112 CL-113 CL-108 CL-99 CL-101 AC-15 BK-14 DI-07 DS-03 PF-30 IN-01 · 2026-12-29

Run python3 Regression/check.py --full on macOS plus python3 Regression/table_tests.py -c debug and python3 Regression/table_tests.py -c release -Xswiftc -enable-testing. Require CollectionDocsRecordTests and the complete hosted inventory including DocsRecordPageTests in both configurations. The portable test stages the real temporary package and checks source parity without invoking Swift. Audio fixtures verify asset transport only.

Clip 01 associates rich blocks with properties and returns to the row. Clip 05 distinguishes direct Collection creation from adding views. Clip 11 at 03:25–06:12 shows a board between blocks and reopening beyond prior bounds. Use the native private canvas and source jump with a refreshed preview. The 15 clip notes provide no audio reference. Use the existing Veritas recorder, playback and offline transcription. Check access before page capture, stage each take separately, promote to hashed assets, and retain the pending take for retry on import failure.

Exercise the three new rows in [the catalogue](../progress/regression-tests.md) in single, primary and secondary panes, portrait and landscape, large type, VoiceOver and Reduce Motion. Compare ordinary Docs, Pages and Infinite Canvas before and after, with PencilKit and Classic, including undo, deletion and reloading unchanged ink.

## Docs interaction follow-up · BM-18 BM-19 DS-19 DS-18 BL-07 CL-99 CL-101 CL-108 CL-109 DT-07 DT-25 CL-104 CL-105 DS-01 DS-16 PF-30 · 2026-12-29

On a matched Mac run python3 Regression/check.py --full and require package plus the entire hosted inventory in Debug and Release. Use the exact SHA in optimized iPad builds, single and both Split panes, both rotations, light, dark and custom paper, narrow width, software and hardware keyboard, VoiceOver and Reduce Motion. Retain separate results per case and compare against the local reference windows. No visual acceptance by syntax or arithmetic alone.

1. Swipe each way from a paragraph and again on selected and untouched rows. Reverse below threshold and interrupt on background. Verify independent deselection, last-row exit, dot sweep, vertical lift, native caret, IME and system edges at 50, 100 and 200 percent.
2. Insert two breaks via slash and button. Immediately type below. Add, delete and resize text, photos and tables above. Check moving cuts, sheet landing, PDF and print, undo, redo, rotation, interruption and cold reopen.
3. Create a parent, child and grandchild. Open each explicitly once and type a styled first character before any second tap. Test a hidden sibling, cell page, return position, composing input and a newer jump.
4. Reopen the same record from table, board, gallery and Library. Change a field and rich body, save, cancel, interrupt, simulate stale revision, duplicate with links and restore after deleting the scratch directory. Check missing bytes, older reader rejection, no new Library note, no search or export disclosure, unchanged peer, and filtered return. Repeat with large images and the Release keyboard transition.
5. Check untitled cell pages, customized table borders, table removal, selection, gallery pictures, board drag and title, and left gutter alignment. Inspect controls at large type and under a floating keyboard.
6. In separate disposable Pages and Infinite handwriting notes write, erase, Undo, reopen, back up and restore alongside the rich Collection. Compare ink, asset names, viewport and untouched peer content.

## Build 340 device follow-up · PF-30 CL-108 BM-18 DT-07 DS-19 · 2026-12-28

Run python3 Regression/check.py --full on a matched Mac. Require the package suite and all 496 hosted methods separately in Debug and Release. Repeat on a physical iPad with the optimized binary, recording the exact SHA, build and matching symbols. Run in single, primary and secondary panes, both rotations, with software and hardware keyboards, Classic controls, Reading, Reduce Motion and unchanged peer checks.

1. In a disposable two-page Doc insert Table Collection, Gallery and Kanban via slash and both Insert menu sizes with the keyboard visible. Reopen, switch views, repeat, cancel and retry a pending receipt. Check exactly one durable placement, no crash and no duplicate. Exercise Undo, Redo and restart. Preserve a matching symbolicated report privately if it exits.
2. Swipe an inactive paragraph, continue into another row, tap individual circles and clear the last selection. Test the visible Select Block action, hold on objects, drag cancellation, scrolling, IME and active-row protections. Select Collection blocks separately from their records. Tap row numbers and card circles, then open via the row body. Check filters, record return and horizontal scrolling.
3. Tap the table grip and individual cells. Drag a range, toggle disjoint cells and repeat with a narrow pane. Use the fixed trash button and the cell inspector. Cancel once, then confirm, Undo and reopen. Check locked grids and retained page links.
4. Insert Page Break via slash and toolbar, type immediately and repeat beside a tall table. Check the animated gap in Pageless, physical sheet boundary in Pages, control alignment, removal, interrupted motion, Undo and PDF pagination.

## Build 339 · BL-17 · 2026-12-28

On a matching Mac run python3 Regression/check.py --full. Check DocsInsertionWorkflowTests.testPageTwiceWithChildTypingAndReopen and DocsInsertTests.testDetectionUsesLiveUTF16Boundaries in Debug and Release, including teardown. Require the package suite and all 491 hosted methods in each configuration. On iPad repeat in single and both Split panes with both keyboard types, undo, redo, archive restore, cold reopen and unchanged peer. Type NOW immediately after naming the first page. Confirm NOW/page stays literal and /page on the next blank line opens the picker. Confirm both page IDs and parent continuations survive.

## Build 338 · DA-01 · 2026-12-28

Run python3 Regression/check.py --full on the matching Mac. Require the package suite and all 491 hosted methods in each of Debug and Release. Check the 22 prior failures, the new first-edit test and teardown diagnostics in both result bundles. On iPad check single and both Split roles, IME and hardware commands, history after blur and reopen, Pages and Reading in both orientations, Collection placement, child navigation and printed output. Compare DocsAcceptanceTests, DocsInsertionWorkflowTests, DocsParityTests and DocsScopedExportTests with the original failing method list. Check testFirstStorageEditAfterLoadAndUndoWithoutDelegatePreflight in both roles. Keep any teardown failure open even if its original timeout disappears.

## Build 337 · DT-22 · 2026-12-28

Run swift test --package-path Packages/VeritasKit --filter TableCellPageTests and python3 Regression/check.py --full on a matched Mac. Run the focused table suite in Debug and Release. In each pane verify DT-20 through DT-23, including formula-looking page titles, clone versus link, cancel, Undo and offline reopen.

## Build 336 · CL-109 · 2026-12-28

Run python3 Regression/check.py --full on a matched Mac. Require DocsCollectionsR76Tests.testPhase6RecordOriginRoundTripAndFilteredOutState in Debug and Release. Verify single and both Split panes on iPad. Add and Duplicate should select once without restoring a saved row. An explicit Gallery return should scroll once, including after remount.

## Build 335 · AC-15 · 2026-12-28

Run python3 Regression/check.py --full on a matched Mac. Require DocsMediaR77Tests.testIncompletePhotoOnlyPrivatePreviewCanRetry in Debug and Release. On iPad run AC-15 and BM-20 in single and both Split panes. Check missing and corrupt originals, retry with restored bytes, intentional clearing, rotated content and unchanged standalone thumbnails.

## Build 334 · BM-19 · 2026-12-28

Run python3 Regression/check.py --full on a matched Mac. Require testR3DirectDragTeardownPreservesOtherPaneAndIgnoresStaleRelease in DocsInsertionWorkflowTests and all hosted results in Debug and Release. On iPad exercise BM-18 and BM-19 in single and both Split panes. Interrupt during edge scroll, replace the surface, resign active, cancel and disappear. Check no edit on cancellation, one Undo on commit, unchanged peer, typing, pinch and pan after the last release.

## Build 333 · IT-12 · 2026-12-28

Run swift test --package-path Packages/VeritasKit --filter MarkdownImporterTests on a matched Mac. Require both original failures and both new methods to pass, then run the complete Debug and Release suites. Replay IT-12 on iPad in single and both Split roles. Verify no edit on refusal, exact code and one Undo on success, unchanged TXT and CSV.

## Phase 9 · IT-12 AC-16 PF-30

Exercise MarkdownImporterTests and DocsSourceAndMathR79Tests. Cancel unmatched brackets, repeated incomplete links and excess raw rows. Retain Unicode and the 10k grid. Compose and unmark without another key. Check gutter, selection, scroll and wrapped and unwrapped 70k lines. Profile the provisional limits on both devices. Keep results independent in single and both Split roles, both orientations, with cancellation, Undo, restart and peer checks. Use only synthetic libraries.

## Phase 7 · AC-15 BM-20

Run DocsMediaR77Tests. Warm the preview then remove, corrupt and restore the only embedded image. Require a labeled fallback, successful retry and distinct empty result. Verify both panes, restored board destinations and nested backup references. Keep results independent in single and both Split roles, both orientations, with cancellation, Undo, restart and peer checks. Use only synthetic libraries.

## Phase 6 · CL-109

Exercise DocsCollectionsR76Tests. Open, save, return, clear, switch view, hide and remount. Verify no second selection or scroll in either pane. Repeat with filtered rows, Add, Duplicate and cancellation. Keep results independent in single and both Split roles, both orientations, with cancellation, Undo, restart and peer checks. Use only synthetic libraries.

## Phase 4 · IX-26 AC-15

Run DocsMediaR77Tests and DocsWritingR72Tests. Remove and undo the only board block while retaining its descriptor, interrupt indexing, make bytes unavailable and restore them. Require exact typed and ink destinations on reopen without typing. Verify search on each side of a soft break. Keep results independent in single and both Split roles, both orientations, with cancellation, Undo, restart and peer checks. Use only synthetic libraries.

## Phase 2 · BM-06 IX-26

Exercise testSoftBreakKeepsOneHeadingOwner. Reverse short bold and longer body runs around U+2028 and check both caret positions. Require one Outline identity per block, consistent Return and folding, no ID churn after reopen. Keep results independent in single and both Split roles, both orientations, with cancellation, Undo, restart and peer checks. Use only synthetic libraries.

## Phase 1 · BK-11 BK-13 BK-14 BK-15

Exercise RestorePublicationTests and DocsScopedExportTests. Deny writes over a valid old note, damage a before-image, commit an intervening edit and add a peer summary. Check no stale success or bootstrap. Retry from original storage. Interrupt provider writes and reconnect from the original installation. Compare two devices with evicted content and explicit permanent deletion. Verify sticker and board bytes through every destination. Excess shared assets may remain. Keep results independent in single and both Split roles, both orientations, with cancellation, Undo, restart and peer checks. Use only synthetic libraries.

## Docs Phase 11

Use a disposable offline library and the same signed candidate throughout each run. Record full SHA, build, configuration, OS and device, keyboard, zoom, appearance, orientation, pane width, fixture hash and trace location. Check single, primary and secondary with a different Doc or handwritten peer, both orientations, narrow Split, 779/780/781 point widths, Reading, Pageless and Pages. Start without input overlays. Repeat with touch, pointer, Pencil, software, hardware and floating keyboards, marked text, VoiceOver, accessibility text sizes, high contrast, RTL and Reduce Motion. Keep independent results. A missing condition stays Unverified.

### Interaction and interruption

Run both testPhase11 methods in [TextKeyboardHistoryTests](iOS/TextKeyboardHistoryTests.swift) individually in Debug and Release. Repeat DocsAcceptanceTests, DocsInsertTests, DocsInsertionWorkflowTests and DocsAccessibilityAndSplitR711Tests. KA-01, KA-02, KA-03, KA-06 and KA-09 include a transfer between discovery and delivery. The original receiver must ignore the cached key. Verify the new responder and then the original after explicit return. Check hardware Undo, Redo, first input and Escape with a candidate, slash, floating sidebar and Focus in turn. Verify the next touch and keyboard actions independently.

Use P11-v1 with the [Phase 10 synthetic data](#docs-phase-10). In a clean copy run the following without resetting between steps. Then repeat each transition with cancel, replacement, background and pane swap at entry, mid-travel and arrival. Log start, first visible response, intermediate frame, settled frame, announced name, focus order, hit area, selected range, scroll anchor, IDs, history deltas and writes. Repeat with motion reduced. Require the same resting geometry, data, focus and history. Record the actual non-drag action and its result. Expose any missing keyboard or accessible alternative as a gap.

| Test | Input and comparison |
|---|---|
| 03 | Open Insert between Top and End, back out and type Hello immediately. Require one Hello, no residual slash and stable peer. Retry after picker cancel or error. |
| 05 and 27 | Swipe then hold RED1, OMIT2, BLUE3 and a tall photo. Reverse through zero, remove the middle and lift. Compare text handles, accessible selection and Move actions. Check count, gap versus child target, edge scroll, release of locks, cancel and single Undo. |
| 10 | Select Bold7, move the style strip and change weight, list and caption. Tap out while entering. Verify exact ranges after Undo and Redo. Repeat between characters of a composition. |
| 22 | Traverse toolbar, cards, toggle, break, table, evaluated formula, calendar, Completed and board Back. Check labels, values, contrast, target frames, large text wrapping, visible focus and alternatives to reorder. Verify selection and Find remain usable in Reading without edits. |
| 29 and 33 | Type through a manual break beside a photo spanning the proposed gap. Resize, rotate and Undo. Find End123 after Start123, select a duplicate via Outline, close and reopen the rail. Require the latest occurrence to remain visible through reflow. |
| 35 | Type above Child and a Collection, change Caption, resume input, move a paragraph into Child, open explicitly, Undo and Back. Change appearance, reopen and compare IDs, preview and anchor. Retry targeting the gap. Continue through the grid, record, task, media, code and export checks below. |

Repeat 06 rotation, 08 draw and return to writing, and 21 selected blocks and subpages. For each motion sequence check whether a newer request wins and whether scrolling, selection and typing recover immediately. Do not derive a timing budget from the reference videos.

### Physical profiles

For ST-01 through ST-06, CL-38, CL-50, CL-61 and E19 compare the candidate to its parent on the same physical iPad. Keep the earlier 9730473 comparison separate. Match Release optimization, OS, orientation, pane, width, zoom, keyboard, thermal state, instrumentation and data. Keep overlays off. Use a new file per setup and pair. Record the exact binary identity and provenance. Keep all local traces outside Git.

- Use a short control with Start123, End123, emoji, a picture and grid. Use the same content around 20,000 mixed paragraphs with nested blocks, 5,000 tasks, large code, breaks, anchored images and tables. Run with and without a selected table. Try typing while scrolling. Compare UTF-16 anchors, counts and histories after a real offline restart.
- For each of 5,000, 10,000 and 50,000 records use zero-based i, title Item i, score i modulo 250 and two choices of twelve at indices i and i+5 modulo 12. Generate and hash a distinct source fixture for each size once. Reuse identical copies for both revisions. Repeat separately with every tenth record unassigned per [testScaleFixtures5k10k50k](../Packages/VeritasKit/Tests/VeritasKitTests/CollectionDocsInlineModelTests.swift). Require the extra lane. Keep the package test separate from profiling.
- Start cold, then repeat warm. Record first stable view, slow scroll, flick, stop, reverse, immediate X, query, filter, switch, cancel, return, index, save, reopen and export. Record stages separately, including load versus switch. Use End123, filter tasks and switch Outline in Docs. For Collections combine title contains item and score ≥100, descending score then ascending title, multi-choice grouping and visible summaries. Swap views quickly, background during save and return from a record. Check exact eligible IDs, total, median, distinct tags, relations and retained selection. No per-cell reads, obsolete callbacks or per-tick writes.

From the root run `python3 Regression/docs_profiles.py /private/path/run.csv --template 5` for five paired repeats. Increase repeats for tail analysis and keep the sample count visible. Fill the sheet from time-aligned Instruments and input observations. Record full lowercase source SHA and fixture SHA-256, unique build and physical device tags, OS, Release, single/primary/secondary, portrait/landscape and a stable setup label referencing the settings above. Use separate trace references per revision and a local event marker for every row. Keep dashes for inapplicable fields. A blank or missing trace leaves the run open.

Record elapsed milliseconds, first input to visible response in ms, absolute displacement of the intended visible block from its expected viewport offset in points, peak and retained resident MB, bytes written, dropped frames and document writes. Preserve signed offsets, frame timestamps, caret visibility and allocation growth in the trace. Count lost keys, stale results, unsolicited jumps, tick writes and blank frames. Use zero only for observed absence. Compare the next saved content and search results, not just the first paint.

Run `python3 Regression/docs_profiles.py /private/path/run.csv` for JSON with the sample count, median, nearest-rank p95, worst marker and candidate minus baseline changes by event. Incomplete, mixed or duplicate input is rejected. Nonzero anomaly counts produce a report and fail the command. Independently inspect source traces, verify provenance and investigate every regression against applicable budgets. Neither tool completion nor synthetic test data establishes device performance.

### Compatibility and continuous workflow

Replay Test 35 into a grid with 10, 20, 30 and 14. Check 60 and 44 after moving a row, Undo, Redo and reopen. Create Weekly A and B, Monday inside A, and a cell page. Naming stays in the parent or cell until explicit open. Back restores the exact source. Test text, lists, styles, tasks, folds, cards, tables, media, Collections, source, history and recovery on root, child, grandchild, card, record and cell bodies. Record plain-only or disabled surfaces separately. Check the 1,710 command contexts and 37 languages and 19 themes individually, including unavailable and cancellation paths, next character, contrast, scope, order, persisted metadata and reopen.

Create a direct Collection. Filter scores 12–16 and blank to ≥14 and compare 70 to 45. Clear temporary search without changing saved filters. Keep BODY6 inside Mira. Return from a record, complete Friday’s task and find it at source and in Completed. Try five photos in picker order, cancel and retry a private board, then edit Unicode code and an incomplete equation. Compare search, peer, original bytes, history and one Back. Run [E01–E20](#docs-phase-10) on actual output, including saved-view changes, excluded metadata, two readers, print and isolated restore. Check cold offline recovery and re-export after deleting, undoing, retrying a refused write and replaying a stale callback. Preserve the last good copy.

Run testPhase11RawDocumentToArchiveAndRestartKeepsCodeIdentity in [DocsScopedExportTests](iOS/DocsScopedExportTests.swift) in both configurations. It synthesizes a raw document with absent and unknown code IDs. Separately use genuine pre-change files and backups on isolated copies. Compare old and new readers, literal text, unknown fields, IDs, table summaries, board index, nested hashes, links and legacy audio before and after a save. Stop on any loss. Verify schema compatibility and a retained reader before enabling a migration. The shared installer still needs failure propagation and version and nested-asset review.

## Docs Phase 10

The inventory is 555 permanent cases, 459 hosted methods, 299 package methods and 45 portable tests. Run the full suite per Level 1. Require the eight `testPhase10` methods in [DocsScopedExportTests](iOS/DocsScopedExportTests.swift) individually in Debug and Release. The portable guard detects missing results. Repeat [R7.10](iOS/DocsExportR710Tests.swift), [nested PDF](iOS/DocsExportTests.swift), [breaks](iOS/DocsBreakR6Tests.swift), [private boards](iOS/DocsPrivateBoardHostedTests.swift), [Collection exports](iOS/CollectionExportIntegrationTests.swift), [Split and accessibility](iOS/DocsAccessibilityAndSplitR711Tests.swift) and package output and restore suites.

Use synthetic P10-D1-D5-v1 data only. D1 has duplicate Weekly children A and B, grandchild G under A, a peer with the same title, mixed emoji, combining marks, bold and a link. D2 adds a wide table, long multiline cell, two formulas, code, TeX and hard breaks. D3 has two photo placements, separate captions, markup, a cover, file, sketch, audio and private board with a nested image. D4 has 23 records, two excluded by the saved filter, nine visible fields, a hidden field, one repeated membership, a 161-character cell and two placements. D5 varies one failure at a time. Retain a previous good copy off the test path.

Repeat with each pane, narrow split, portrait and landscape, Reading and Pages, both themes, Pencil, software, hardware and floating keyboards, composition, VoiceOver, large text, Reduce Motion and interruption. Start with a clean, offline disposable library. Record actual SHA, configuration, fixture, OS, device, scope, counts, sizes, hashes and observed results separately. Check Cancel and the next key, Undo, Redo, search, fresh launch and independent peer state. Naming stays in the parent or cell until explicit open per BL-17, BL-13 and DT-20.

| Check | Procedure and required observations |
|---|---|
| E01 · BK-05 | Remove the directory, then one required file. Require a specific error, no handoff and a successful retry after repair. |
| E02 · BK-07, BK-11 | Deny legacy audio and shared writes separately. Inspect installed bytes before opening. Missing data or false success blocks recovery acceptance. |
| E03 · BM-16 | Tamper with a hash-named original and shadow it in the other root. Reject both. Preserve two placements, captions and markup when bytes agree. |
| E04 · AC-07, AC-08, AC-09 | Restore private and linked boards. Compare nested names and media, edit one copy, reopen and verify no Home item or standalone fallback. |
| E05 · IT-11, IT-13 | Start each modern shortcut, dismiss, change pane, edit or change format away and back while a view loads. Replay a stale callback last. Require only reviewed bytes. |
| E06 · IT-07, IT-08 | Select RED1 and BLUE3 around OMIT2, then partial styled text and an object. Compare A, A plus G, root alone, whole and deleted A. Check ROOT5 and CHILD5. Inspect title-off file, metadata and link targets. Never include B in A. |
| E07 · IT-14, AC-10, AC-11 | Compare print and the reviewed PDF in two readers. Test Letter and A4 both ways, first, middle and final sheets, consecutive and trailing breaks, child starts, nested links and returns. Resize a paired photo at the page limit and one point either side. |
| E08 · DT-20, DT-22, DT-23, DT-24 | Use A1 through D1 values 10, 20, 30, 14. Verify SUM(A1:C1) = 60 and SUM(A1,B1,D1) = 44 in the editable copy. Keep blank titles, linked and copied cells, independent edits, summary exclusion and the last wrapped row. |
| E09 · IT-10, BM-17 | Check TextBundle on disk. Resolve all relative paths, compare attachment bytes and flattened markup, reject missing or changed assets and path escapes. Exclude unmarked originals and sibling assets. |
| E10 · IT-14, DS-07, DS-12 | Decode RTF, Markdown, HTML and text. Compare copy and print, emphasis, labels, escaped text, code, equations and breaks. Confirm declared flattening. |
| E11 · IT-14 | Decode fixed-ratio and Fit Document PNG. Exceed 10,000 pixels. Verify crop disclosure before sharing and compare full PDF. |
| E12 · IT-09, CL-85, CL-86 | Prove Blue present when enabled, Mira, BODY6 and hidden fields absent. Try 19/20/21 rows, 7/8/9 fields, 159/160/161 characters, repeated groups, hidden lanes and temporary search. Change saved revision without changing values. Revoke, delete a view and refresh. |
| E13 · CL-82, CL-83, CL-84 | Separately compare saved-view CSV and consented complete JSON. Check quoted newlines, inert leading equals, negatives, types and relation IDs. |
| E14 · CL-70, CL-87 | Remove external targets in fresh storage. Confirm references survive, missing dependencies are explained and no unrelated values travel. |
| E15 · BK-11, BK-14 | Interrupt staging, cancel sharing, deny provider access and inject a write failure. Check previous bytes and cleanup. Use an isolated provider and controlled faults only. |
| E16 · BK-08, CL-88 | Exercise preserved legacy JSON, v2, future versions, corrupt inputs, duplicate IDs and renamed files. Record unsupported versions separately. Never overwrite an original. |
| E17 · BK-15, BL-06 | Restore offline without the source or caches. Inspect every asset, metadata, tasks and graph, edit, restart and re-export. Compare placement IDs and remapped references with read-back bytes. |
| E18 · BK-15, IX-18, IX-19 | Start equal-title exports from opposite panes. Cancel one and revoke access to the other. Verify distinct staging and destination bytes where supported. No saved claim on handoff. |
| E19 · ST-05, CL-86 | Measure memory, input delay, time and cancellation for long text, tall and wide tables, dense views and large files. Inspect final content. Keep 5k, 10k and 50k device profiles open. |
| E20 · IX-19, PF-30 | Compare handwritten, standalone board, Library, Classic and mirror-off controls before and after. Reopen legacy data in optimized Release. |

## Docs Phase 09

The inventory is 552 permanent cases, 451 hosted methods, 299 package methods and 44 portable tests. Require individual results in [DocsSourceAndMathR79Tests](iOS/DocsSourceAndMathR79Tests.swift) (guarded by `test_phase9_requires_individual_code_math_and_markdown_results`) alongside [DocsCodeCatalogTests](../Packages/VeritasKit/Tests/VeritasKitTests/DocsCodeCatalogTests.swift), [MarkdownImporterTests](../Packages/VeritasKit/Tests/VeritasKitTests/MarkdownImporterTests.swift), [TextBlockContentTests](../Packages/VeritasKit/Tests/VeritasKitTests/TextBlockContentTests.swift), [DocsSourceAndSketchTests](../Packages/VeritasKit/Tests/VeritasKitTests/DocsSourceAndSketchTests.swift), [DocsInsertionWorkflowTests](iOS/DocsInsertionWorkflowTests.swift), and the full suite in Debug and Release (plus `table_tests.py` in Debug and Release). The portable guard checks missing results and invariants only.

Run [AC-16 and IT-12](../progress/regression-tests.md) together with prior affected IDs (`AC-01..06`, `AC-11`, `AC-12`, `AC-14`, `DI-03`, `IT-04`, `IT-05`, `IX-01`) in single, primary and secondary panes, portrait and landscape, narrow Split, Reading, light/dark paper, and hardware/software keyboard. Verify all 37 exact languages and 19 exact themes (including `Darcula` and `Dracula`) plus unknown custom ID round-trip and dynamic sanitized Markdown fences, `NSLayoutManager`-synchronized logical line-number gutter alignment on soft-wrapped lines and active-line band, Wrap/Preview toggle & Copy reset, `DocsPendingInstallationRetryBanner` single install without duplicating Undo, pinned equation preview staying visible across keyboard open/close with `"Last valid preview"` recovery (`x^2` → `\frac{x^2}{` → Cancel / `\frac{x^2}{2}`), verbatim Mermaid source preservation (`graph LR` / `A --> B`) with zero engine enabled, and isolated modern Docs `Import Markdown…` (`.md`/`.markdown`, UTF-8 BOM, CRLF, Unicode, nested lists, tasks, GFM tables, unclosed fences, missing offline image warning, Cancel zero-Undo, and untouched TXT/CSV/RTF/DOCX/PDF and Library picker). Keep recordings and logs outside Git.

## Docs Phase 08

The inventory is 550 permanent cases, 447 hosted methods, 291 package methods and 43 portable tests. Require individual results in [DocsPlanningR78Tests](iOS/DocsPlanningR78Tests.swift) (guarded by `test_phase8_requires_individual_planning_and_completed_results`) alongside [DocsPlanningTests](iOS/DocsPlanningTests.swift), [DocsTasksAndDailyTests](iOS/DocsTasksAndDailyTests.swift), [DailyNoteTests](iOS/DailyNoteTests.swift), [TextTaskAlertTests](iOS/TextTaskAlertTests.swift), [TextBlockTaskTests](../Packages/VeritasKit/Tests/VeritasKitTests/TextBlockTaskTests.swift), and the full suite in Debug and Release. The portable guard checks missing results and invariants only.

Run [TK-23 and WD-14](../progress/regression-tests.md) together with prior affected IDs (`TK-07..19`, `TK-21..22`, `WD-04..13`, `IT-01..04`, `DI-03`, `DI-11`) in single, primary and secondary panes, portrait and landscape, narrow Split, Reading, hardware/software keyboard, DST/leap-day/timezone shifts, denied/off notifications, and offline restart. Verify explicit `Owner:` display and stale-page refusal/Retry in `DocsQuickEntry`, `Origin:`/`Show in Document` vs Task Details tap in `TextTaskList`, empty-day scheduling in `DocsCalendarView` with a missing default template (zero Daily Notes created, zero template lookup), explicit `.newDaily` opt-in with blank override, duplicate Daily Note disambiguation, `Completed tasks scheduled for YYYY-MM-DD` and `View All Completed Tasks` (including yesterday, `0`/empty states, and unscheduled completed tasks), `Open (N)` / `Completed (N)` in `DocsInspectorSidebar`, empty-state `Completed Tasks` in `DocsDailyTasksCard`, transient guarded `"Completed · <title> · View completed · Undo"` banner, `Move to Daily Note` destination-first write order, and `TextTaskAlerts` opt-in/48-slot bound with `GAP-10` Home Quick Actions untouched. Keep recordings and logs outside Git.

## Docs Phase 07

The inventory is 548 permanent cases, 444 hosted methods, 289 package methods and 42 portable tests. Require individual results in [DocsMediaR77Tests](iOS/DocsMediaR77Tests.swift) (guarded by `test_phase7_requires_individual_media_and_private_board_results`) alongside [DocsPrivateBoardHostedTests](iOS/DocsPrivateBoardHostedTests.swift), [DocsRowsAndMediaTests](iOS/DocsRowsAndMediaTests.swift), [DocsMediaAndLinksTests](../Packages/VeritasKit/Tests/VeritasKitTests/DocsMediaAndLinksTests.swift), [DocsPrivateBoardTests](../Packages/VeritasKit/Tests/VeritasKitTests/DocsPrivateBoardTests.swift), and the full suite in Debug and Release. The portable guard checks missing results only.

Run [BM-20, DI-16 and AC-15](../progress/regression-tests.md) together with prior affected IDs (`BM-11`, `BM-14`, `BM-16`, `BM-17`, `DS-15`, `DI-03`, `DI-07`, `DI-12`, `AC-07..09`, `AC-13`, `BL-05`, `IX-19`, `BK-13`, `KA-02`) in single, primary and secondary panes, portrait and landscape, narrow Split, Reading, hardware/software keyboard, and dark/light paper. Verify non-Docs photo picker keeps its 4-image limit while Docs uses unlimited ordered selection (`maxConcurrentLoads = 2`) with partial failure recovery/Retry/Cancel, 2- and 3-photo aspect-proportioned rows capped within column width (separating 1 leaves 2 paired), drag proxy lift cue, full-screen `DocsImageViewerSheet` return without altering source pixels, distinct file availability badges (`.loaded`/`.pendingDownload`/`.unreadable`/`.unsupportedPlayback`/`.missing`), cancel-safe display rename preserving extension and disk `assetFilename`, QuickLook audio playback snapshot/restore, single-pane and Split private whiteboard native toolbars with a single Back chevron (no redundant `"Return to Text"` pill), dirty preview rendering fitted to rotated content bounds (tables/mind maps/connectors/off-center ink) keeping previous preview on render failure and clearing only when empty, legacy read-only preview fallback without rewriting, and parent-only search/OCR routing to the exact `.whiteboard` block with zero Home/Library item or export leakage. Keep recordings and logs outside Git.

## Docs Phase 06

The inventory is 545 permanent cases, 439 hosted methods, 285 package methods and 41 portable tests. Require individual results in [DocsCollectionsR76Tests](iOS/DocsCollectionsR76Tests.swift) (guarded by `test_phase6_requires_individual_collection_and_record_results`) alongside [DocsCollectionStartTests](iOS/DocsCollectionStartTests.swift), [DocsCollectionInlineTests](iOS/DocsCollectionInlineTests.swift), [DocsCollectionR5Tests](iOS/DocsCollectionR5Tests.swift), [DocsRecordPageTests](iOS/DocsRecordPageTests.swift), [DocsExportR710Tests](iOS/DocsExportR710Tests.swift), [DocsAccessibilityAndSplitR711Tests](iOS/DocsAccessibilityAndSplitR711Tests.swift) and the full suite in Debug and Release. The portable guard checks missing results only.

Run [CL-108, CL-109 and CL-110](../progress/regression-tests.md) together with prior affected IDs (`DI-05`, `DT-08`, `CL-38`, `CL-40`, `CL-42..47`, `CL-50..53`, `CL-55..61`, `CL-71`, `CL-82..86`, `CL-92`, `CL-96..107`, `DS-16`, `IT-05`, `IT-06`, `IT-09`, `KA-04`, `IX-11`, `IX-12`, `DS-08`, `BM-08`) in single, primary and secondary panes, portrait and landscape, narrow Split, Dynamic Type accessibility sizes, light/dark modes, and Reading. Verify direct starter creation skips the setup form with keyboard down, recovery opens for pending/damaged receipts, `Manage Collections` links existing Collections and recovers receipts, failed placement switching after saving a view never duplicates the view, legacy schema `1–5` round-trips while schema `6` and mismatch fail closed (rich writes disabled per [record body contract](../progress/docs-record-body-contract.md)), `DocsRecordOrigin` preserves return state and shows `returnBanner` on filtered-out saves, `MATCH`/`ALL` scope renders beside summary values (`45`/`70`), `Blue`/`Mira`/`BODY6` privacy holds across preview and `.view` exports, `#`/`1..N`/`+` gutter stays pinned horizontally (`DS-16`), Gallery/Table/Board sizing fits `0/1/3/4` items and the Gallery `Add` tile, and Kanban drag clears on exit. Keep recordings, logs and 5k/10k/50k Instruments profiles outside Git.

## Docs Phase 05

The inventory is 542 permanent cases, 433 hosted methods, 285 package methods and 40 portable tests. Require individual results in [DocsTablesR75Tests](iOS/DocsTablesR75Tests.swift) (guarded by `test_phase5_requires_individual_table_and_formula_results`) alongside [DocsTableTests](iOS/DocsTableTests.swift), [DocsTableInspectorTests](iOS/DocsTableInspectorTests.swift), [DocsFormulaTests](iOS/DocsFormulaTests.swift), [DocsCellPageTests](iOS/DocsCellPageTests.swift), [DocsRowsAndMediaTests](iOS/DocsRowsAndMediaTests.swift), [DocsParityTests](iOS/DocsParityTests.swift) and the full suite in Debug and Release. The portable guard checks missing results only.

Run [DT-25, DT-26 and DT-27](../progress/regression-tests.md) together with prior affected IDs (`DI-04`, `DT-01..07`, `DT-09..24`, `BL-05`, `BL-06`, `BL-14`, `IX-16`) in single, primary and secondary panes, portrait and landscape, narrow Split, light/dark/custom paper, hardware/software keyboard, and Reading. Verify adaptive selection tint and un-occluded ellipsis bounds when scrolling past sticky rails, disabled row dimming in `DocsTableInspector`, `DocsTableBar` structure edits preserving selection, `applyGrid` preserving `docsColumnSummaries`, draggable `DocsFormulaBar` clamping without page reflow or lost references (`60`/`44` on `[10, 20, 30, 14]`), `docsCode` -> `docsFont` clearing and INR format/fill copy/clear independence, and cell slash `/page` routing to explicit-open `createCellPage` while preserving all 13 `C01–C13` codes. Keep recordings and logs outside Git.

## Docs Phase 04

The inventory is 539 permanent cases, 428 hosted methods, 285 package methods and 39 portable tests. Require individual results in [DocsNavigationR71Tests](iOS/DocsNavigationR71Tests.swift), [DocsStructureR73Tests](iOS/DocsStructureR73Tests.swift), [DocsStylesR74Tests](iOS/DocsStylesR74Tests.swift) and [DocsInsertionWorkflowTests](iOS/DocsInsertionWorkflowTests.swift) (guarded by `test_phase4_requires_individual_navigation_and_page_surface_results`) alongside the full suite in Debug and Release. The portable guard checks missing results only.

Run [IX-26, BL-17 and DS-24](../progress/regression-tests.md) together with prior affected IDs (`BL-01..16`, `BM-06..08`, `CL-07`, `CL-19`, `CL-39`, `CL-46..48`, `CL-52`, `CL-67`, `CL-78`, `CL-79`, `CL-91`, `DI-06`, `DI-10`, `DS-01..06`, `DS-08`, `DS-13`, `DS-14`, `DS-16`, `DS-17`, `DT-09`, `DT-20..23`, `IX-01..25`, `KA-03`, `KA-06`, `ST-01..03`, `ST-06`, `TK-01..06`, `TK-20`, `WD-01..03`, `WD-07`, `WD-08`) in single, primary and secondary panes, portrait and landscape, narrow Split, Reading and Focus. Verify renaming `Middle`, reordering `Two` before `One` (with `Deep`), active-route outline highlight, closing the rail twice from Find and Outline without losing `End123` (`12-A`/`12-B`), loaded images above, two `#orchid` hits on one line with exact clicked selection, inline `/page` (`Weekly`) and `createCellPage` staying in parent/cell until explicit open, unified `DocsPageEntryRoute` return, reversible `DocsPageDraft` cancel/`restoreInitial`, legacy `.tight` reset, document-swap clear, and Focus exit typing once. Keep recordings and logs outside Git.

## Docs Phase 03

The inventory is 536 permanent cases, 423 hosted methods, 285 package methods and 38 portable tests. Require individual results in [DocsStructureR73Tests](iOS/DocsStructureR73Tests.swift) and [DocsBlockOrganizerTests](iOS/DocsBlockOrganizerTests.swift) (guarded by `test_phase3_requires_individual_toggle_and_drag_results`) alongside the full suite in Debug and Release. The portable guard checks missing results only.

Run [DS-23, BM-18 and BM-19](../progress/regression-tests.md) together with prior affected IDs (`BL-03..06`, `BL-10`, `BL-11`, `BL-15`, `BM-01..17`, `DS-02`, `DS-05`, `DS-08..12`, `DI-06`, `DI-10`, `AC-10`, `KA-04`, `IX-11`, `IX-12`) in single, primary and secondary panes. Verify blank inline toggles (no persisted placeholder; pages/cards/groups still reject blank titles), 3-state first-line disclosure alignment and depth guides, double-toggle-off atomic cleanup, folded Return/Backspace guards, empty trailing child Return lift, nested `Apple`/`Fruits` fold preservation with caret at `Tomato`, interruptible `sectionFold` and Reduce Motion, full-text search without suppressed highlights, continuous swipe-to-sweep across `12 pt` gaps, `OMIT2` removal keeping `{RED1, BLUE3}`, reverse-to-empty exit, `.page` tile hold without opening, indented drop guide anchor ring, gated photo-beside pairing, move inside `.page` or folded `.section` staying closed, silent no-op drops, clamped edge-scroll `dt`, and lock cleanup on `willResignActive`, `deinit` and disappear. Keep recordings and logs outside Git.

## Docs Phase 02

The inventory is 533 permanent cases, 418 hosted methods, 285 package methods and 37 portable tests. Require individual results in [DocsBreakR6Tests](iOS/DocsBreakR6Tests.swift), [DocsInsertTests](iOS/DocsInsertTests.swift), [DocsWritingR72Tests](iOS/DocsWritingR72Tests.swift) and [DocsWritingTests](iOS/DocsWritingTests.swift) alongside the full suite in Debug and Release. The portable guard checks missing results only.

Run [DS-18 through DS-22 and DI-15](../progress/regression-tests.md) in single, primary and secondary editors. Repeat in portrait and landscape, narrow split, Reading, hardware and floating keyboards, with Reduce Motion on and off. Use an isolated offline copy. Record OS, build, pane, exact query including spaces, block ID, screen position, caret and first key, visible margins, Undo depth and reopened content. Compare all 18 contexts individually including unavailable commands. Exercise successful commands, no match, Escape, cancellation and immediate typing in each family. Compare interruption and failure against the original copy. Keep recordings and logs outside Git.

## Docs Phase 01

The current inventory is 527 permanent cases, 409 hosted methods, 285 package methods and 36 portable tests. Run [DocsInsertionWorkflowTests](iOS/DocsInsertionWorkflowTests.swift) and [DocsScopedExportTests](iOS/DocsScopedExportTests.swift) in Debug and Release alongside the full suite. Check individual results, including the eleven methods guarded by `test_phase1_requires_individual_history_file_and_export_results`. The guard checks the runner only.

Repeat DI-14, KA-09, IT-11 and BK-14 with the earlier insertion, keyboard, history, export and recovery rows. Use single, primary and secondary panes, both orientations, narrow split, Reading, marked text and hardware Escape. For files compare the slash and direct Attach File routes with a tiny local video and text control. Record last stage, available memory, pane, first character and reopened paragraph. Keep device diagnostics private. Use isolated offline roots for recovery. Compare actual archive inventory and bytes before and after restart. Keep prior outputs intact and do not deliver a test file to a provider.

For [R7.11 input, accessibility, Split isolation and performance](../progress/docs-r7.11.md), require all 3 methods in [DocsAccessibilityAndSplitR711Tests](iOS/DocsAccessibilityAndSplitR711Tests.swift) (guarded by `test_r711_input_a11y_split_and_perf_require_individual_results`). The inventory now has **399** hosted methods, **285** package methods, and **35** portable tests. Keep all R0–R7.10 checks intact.

For [R7.10 existing import and export workflows](../progress/docs-r7.10.md), require all 3 methods in [DocsExportR710Tests](iOS/DocsExportR710Tests.swift) (guarded by `test_r710_import_export_require_individual_results`). The inventory now has **396** hosted methods, **285** package methods, and **34** portable tests. Keep all R0–R7.9 checks intact.

For [R7.9 code blocks and mathematics](../progress/docs-r7.9.md), require all 3 methods in [DocsSourceAndMathR79Tests](iOS/DocsSourceAndMathR79Tests.swift) (guarded by `test_r79_code_and_math_require_individual_results`). The inventory now has **393** hosted methods, **285** package methods, and **33** portable tests. Keep all R0–R7.8 checks intact.

For [R7.8 Tasks, Calendar, Daily Notes and Quick Entry](../progress/docs-r7.8.md), require all 3 methods in [DocsPlanningR78Tests](iOS/DocsPlanningR78Tests.swift) (guarded by `test_r78_tasks_calendar_daily_and_quick_entry_require_individual_results`). The inventory now has **390** hosted methods, **285** package methods, and **32** portable tests. Keep all R0–R7.7 checks intact.

For [R7.7 images, files, sketches and private Whiteboards](../progress/docs-r7.7.md), require all 3 methods in [DocsMediaR77Tests](iOS/DocsMediaR77Tests.swift) (guarded by `test_r77_media_sketches_and_private_boards_require_individual_results`). The inventory now has **387** hosted methods, **285** package methods, and **31** portable tests. Keep all R0–R7.6 checks intact.

For [R7.6 Collections, records, views and summaries](../progress/docs-r7.6.md), require all 3 methods in [DocsCollectionsR76Tests](iOS/DocsCollectionsR76Tests.swift) (guarded by `test_r76_collections_records_and_sizing_require_individual_results`). The inventory now has **384** hosted methods, **285** package methods, and **30** portable tests. Keep all R0–R7.5 checks intact.

For [R7.5 tables, page cells, formulas and calculations](../progress/docs-r7.5.md), require all 4 methods in [DocsTablesR75Tests](iOS/DocsTablesR75Tests.swift) (guarded by `test_r75_tables_formulas_and_cell_slash_require_individual_results`). The inventory now has **381** hosted methods, **285** package methods, and **29** portable tests. Keep all R0–R7.4 checks intact.

For [R7.4 page styles, templates and viewing modes](../progress/docs-r7.4.md), require all 3 methods in [DocsStylesR74Tests](iOS/DocsStylesR74Tests.swift) (guarded by `test_r74_styles_templates_and_modes_require_individual_results`). The inventory now has **377** hosted methods, **285** package methods, and **28** portable tests. Keep all R0–R7.3 checks intact.

For [R7.3 pages, cards, groups and toggles](../progress/docs-r7.3.md), require all 3 methods in [DocsStructureR73Tests](iOS/DocsStructureR73Tests.swift) (guarded by `test_r73_pages_cards_and_structure_require_individual_results`). The inventory now has **374** hosted methods, **285** package methods, and **27** portable tests. Keep all R0–R7.2 checks intact.

For [R7.2 writing, selection, formatting and commands](../progress/docs-r7.2.md), require all 4 methods in [DocsWritingR72Tests](iOS/DocsWritingR72Tests.swift) (guarded by `test_r72_writing_and_style_panel_require_individual_results`). The inventory now has **371** hosted methods, **285** package methods, and **26** portable tests. Keep all R0–R7.1 checks intact.

For [R7.1 navigation, search and tags](../progress/docs-r7.1.md), require all 5 methods in [DocsNavigationR71Tests](iOS/DocsNavigationR71Tests.swift) (guarded by `test_r71_navigation_search_tags_require_individual_results`). The inventory now has **367** hosted methods, **285** package methods, and **25** portable tests. Keep all R0–R6 checks intact.

For [R6 page breaks, writing continuation, print and export](../progress/docs-r6.md), require all 4 methods in [DocsBreakR6Tests](iOS/DocsBreakR6Tests.swift) (guarded by `test_r6_page_breaks_require_individual_results`). The inventory now has **362** hosted methods, **285** package methods, and **24** portable tests. Keep `DocsExportSheet.swift` existing `!atFreshPage` guard and all R0–R5 checks intact.

For [R5 Docs Collections compact presentation](../progress/docs-r5.md), require all 6 `@MainActor` methods in [DocsCollectionR5Tests](iOS/DocsCollectionR5Tests.swift). The inventory now has **358** hosted methods and **285** package methods. Keep existing `DocsParityTests` starter height (`254 pt`) and `DocsRowsAndMediaTests` `DocsViewTabs.fits` assertions intact.

For [R4 private Doc-owned Whiteboards](../progress/docs-r4.md), require all 5 methods in `Packages/VeritasKit/Tests/VeritasKitTests/DocsPrivateBoardTests.swift` (also linked into `table_tests.py`) and all 7 `@MainActor` methods in [DocsPrivateBoardHostedTests](iOS/DocsPrivateBoardHostedTests.swift). The inventory now has **352** hosted methods and **285** package methods. Verify zero Library/Notes/Search leaks on device alongside intact standalone Whiteboards and deliberate links.

For [R3 block interaction, trailing grip and direct manipulation](../progress/docs-r3.md), require the updated `DocsParityTests.testSelectBlockGutterHandleNeverClipsAcrossZoomAndSidebar` (trailing in-row owner correction), all six new R3 methods in [DocsBlockOrganizerTests](iOS/DocsBlockOrganizerTests.swift), and all four `@MainActor` R3 methods in [DocsInsertionWorkflowTests](iOS/DocsInsertionWorkflowTests.swift). The inventory now has **345** hosted methods including **59** insertion workflows, **22** organizer tests, and **14** parity tests. Keep R0, R1, and R2 checks intact. Pure geometry tests cannot certify physical touch arbitration or visual animation timing on iPad.

For [R2 placement and slash order](../progress/docs-r2.md), require all four R2 methods in [DocsInsertTests](iOS/DocsInsertTests.swift) and four in [DocsInsertionWorkflowTests](iOS/DocsInsertionWorkflowTests.swift). The inventory now has 335 methods including 55 insertion workflows. Keep the R0 nearest-position path separate from the R2 gap handler. Compare the boundaryHit event, live caret, immutable anchor, selected ID, prepared token, Undo and disk snapshots. The handler fixture cannot certify real iPad touch delivery.

For [R1 installation and recovery](../progress/docs-r1.md), retain the R0 workflows and require all seven new R1 methods in both simulator configurations. The stale-render fixture deliberately supplies old data with the new nonce. Only that case expects a rejected render followed by a single successful installation. The R1 inventory had 327 hosted methods, including 51 insertion workflows.

For Build 328, DI-03, DI-04, DI-05, DI-06 and DI-08 follow the [R0 replay and trace guide](../progress/docs-r0.md). Require the four new methods in [DocsInsertionWorkflowTests](iOS/DocsInsertionWorkflowTests.swift) in both configurations. Inspect their lifecycle attachments before inferring a failure from a missing preview. Keep real touch, device restart and protected controls separate.

For DA-01 through DA-06 and ST-07 use the [Q9 integrated review](../progress/docs-q9.md). Include [DocsProjectWorkflowTests](iOS/DocsProjectWorkflowTests.swift) in Debug and Release. Require both inline @MainActor methods in DocsRowsAndMediaTests in each result bundle. The portable suite checks inventory, including IX-25 and unregistered IDs. Fresh store instances exercise disk reads only. Keep actual offline relaunch, mixed Split, native Undo, protected rows and profiles separate.

For IT-08, IT-09, IT-10, BK-13 and KA-08 see the [Q8 procedure](../progress/docs-q8.md). Portable discovery includes four [recovery simulations](test_docs_history.py) on disposable data. Run DocsExportTests and [DocsScopedExportTests](iOS/DocsScopedExportTests.swift) alongside all prior suites. Check both PDF readers, print, scoped assets, reimport and the offline iPad matrix separately. The simulations cover a proposal only.

For CL-106, CL-107, DT-24, BM-16 and BM-17 follow the [Q7 walkthrough](../progress/docs-q7.md). Include [DocsRowsAndMediaTests](iOS/DocsRowsAndMediaTests.swift), DocsRecordPageTests, DocsCollectionInlineTests, DocsParityTests, DocsCellPageTests, DocsFormulaTests, DocsInsertionWorkflowTests and all earlier suites. Compare 5k/10k/50k Collection profiles, media flow and protected surfaces on the integrated build.

For BM-15, IX-24, IX-25, DS-17 and AC-14 see the [Q6 walkthrough](../progress/docs-q6.md). Include DocsWritingRetrievalTests, DocsInsertionWorkflowTests, DocsInspectorTests, DocsParityTests and the full existing Apple suite. Recheck both panes and protected surfaces.

For TK-21, TK-22, WD-12, WD-13 and DI-13 use the [Q5 walkthrough](../progress/docs-q5.md). Include DocsPlanningTests, DocsInsertionWorkflowTests, DocsTasksAndDailyTests, TextBlockTaskTests and all earlier controls. Record Calendar cold and incremental reads, partial failures and device timings. Keep Home Quick Actions and OQ-05 separate.

For IX-20 through IX-23 follow the [Q4 walkthrough](../progress/docs-q4.md), DocsQuickOpenTests and DocsInsertionWorkflowTests with DocsFoldersTests and the Q1 through Q3 matrix. Verify system gestures, native selection, mixed Split, shared spellings, backup and export on the integrated iPad build.

For IX-16 through IX-19 use the [Q3 walkthrough](../progress/docs-q3.md), DocsNavigationStateTests, DocsInsertionWorkflowTests and the full Apple suite. Check both mixed pane directions, the original drawer, Classic, owner changes, canceled work and injected read and save failures.

For IX-13 through IX-15 follow the [Q2 Folders walkthrough](../progress/docs-q2.md). Run DocsFoldersTests, DocsNavigationRailTests and DocsInsertionWorkflowTests. Compare both Split roles and the existing Library and handwriting controls on the final integrated build.

For IX-09 through IX-12 run DocsNavigationRailTests and DocsInsertionWorkflowTests with IX-08, KA-01 through KA-07, WD-01 through WD-03, DS-15, DS-16 and PF-30. Follow the [Q1 walkthrough](../progress/docs-q1.md) and the [permanent catalogue](../progress/regression-tests.md). Use both split roles and compare Classic, mixed and canvas-only controls with the baseline.

For CL-102 through CL-105 run [8L.3 inline Collection views and summaries](../progress/docs-8l3.md) with CollectionDocsInlineModelTests, DocsCollectionInlineTests, CollectionViewTests, CollectionSummaryTests, CollectionBoardTests, CollectionPresentationTests and the full suites. Include the 5k/10k/50k scale fixtures, `12, 13, 14, 15, 16, blank` summary check, isolated placement styling, gated `Move Out`, and V21/V23/V25/V26/V27/V35 comparisons on iPad.

For CL-99 through CL-101 run [8L.2 record pages and fields](../progress/docs-8l2.md) with CollectionDocsRecordTests, DocsRecordPageTests and the full suites. Include the shared Library edit, archive restore, interrupted save, cover cleanup and existing Whiteboard and Pages Notes checks.

For DI-05, DT-08 and CL-96 through CL-98 run [8L.1 Docs Collection creation and recovery](../progress/docs-8l1.md) with DocsCollectionStartTests, DocsInsertionWorkflowTests, DocsInsertTests, CollectionPresentationTests, CollectionPlacementTests and the full suites. Check interruption, separate note and Collection history, two panes and the four reference clips on iPad.

For DT-20 through DT-23 use [8K.4 cell pages](../progress/docs-8k4.md). Include TableCellPageTests and DocsCellPageTests, BL-05 through BL-10, table operations and formula suites, archive and export coverage. On iPad compare V15 and V17 and keep DT-04 and DT-16 open until the build 284 repair passes.

For DT-17 through DT-19 run [8K.3 table popovers and formatting](../progress/docs-8k3.md) alongside the full suite. Include DocsTableInspectorTests, DocsTableTests, DocsFormulaTests, DocsAcceptanceTests, TableLayoutTests and TableOperationsTests. Device checks include VoiceOver, dark paper, both panes, typing history and exported PDFs.

For the [build 286 workflow](../progress/docs-8k2.md#build-286) verify a document save request and reopened table after Return, Undo and Redo. Keep body RTF save assertions separate.

For DT-04, DT-05 and DT-14 through DT-16 use the [8K.2 formula fixture and device checks](../progress/docs-8k2.md). Include DocsFormulaTests, DocsInsertionWorkflowTests, DocsTableTests, DocsAcceptanceTests, the full package and simulator suites, and the PF-30 comparison. Inventory alone cannot verify typing, gesture cancellation, accessibility or performance.

For DI-04 and DT-01 through DT-03 and DT-07 through DT-13 follow the [8K.1 Docs grid review](../progress/docs-8k1.md). Run DocsInsertTests, DocsInsertionWorkflowTests, DocsTableTests, DocsAcceptanceTests, TextKeyboardHistoryTests, TableLayoutTests and TableOperationsTests alongside the full suite. Check horizontal scroll, fixed labels, keyboard clearance and cancellation on hardware.

For BM-09, BM-10 and BL-13 through BL-15 use [Docs page and card checks](../progress/docs-8j2.md). Repeat both build 278 failures in DocsInsertionWorkflowTests, then run DocsBlockOrganizerTests, TextBlockTemplateTests and the full suites. Compare navigation, fold geometry, preview animation, focus and archive recovery on iPad.

For BM-03 through BM-05 and BM-12 through BM-14 use the [Docs inline block walkthrough](../progress/docs-8j1.md). Run TextBlockMoveTests, DocsBlockOrganizerTests, TextBlockEditorTests, DocsInsertionWorkflowTests, DocsTableTests and TextKeyboardHistoryTests. Check gestures, animation, interruption and undo on a physical iPad.

For DS-09 through DS-12 use the [Docs editing bar and list checks](../progress/docs-8i3.md). Run DocsWritingTests, DocsInsertionWorkflowTests, DocsBlockOrganizerTests, TextTaskEditorTests, TextBlockEditorTests, TextBreakTests and the package TextBlockTemplateTests. Compare both keyboard states on iPad before visual acceptance.

For BM-09 through BM-11 and DI-09 through DI-10 run [Docs selection and gaps](../progress/docs-8i2.md). Keep the original build 275 category assertion. Run TextBlockTemplateTests and the hosted DocsInsertTests, DocsBlockOrganizerTests and DocsInsertionWorkflowTests. Verify actual touches, keyboard, alerts and cancellation separately.

For DI-09 through DI-11 run the [Docs command catalogue checks](../progress/docs-8i1.md) with DocsInsertTests, DocsInsertionWorkflowTests, DocsBlockOrganizerTests and TextBlockTemplateTests. Verify pane placement, keyboard occlusion and services on device.

For DI-02 through DI-06 and DA-03 see [Docs 8H.1 insertion workflows](../progress/docs-8h1.md). The hosted tests use disposable writable Docs panes. Compare each lifecycle attachment with the candidate, installed text and fresh store read. Complete the device procedures separately.

For CL-21 through CL-38 run [CollectionViewTests](../Packages/VeritasKit/Tests/VeritasKitTests/CollectionViewTests.swift) via the focused runner in both configurations. LibraryCollectionBackupTests adds configured folder recovery. CollectionBackupIntegrationTests uses a configured view for native folder, ZIP and legacy restore. Compare the complete [catalogue](../progress/regression-tests.md#cl-library-collections) on disposable libraries. For performance, generate 5,000, 10,000 and 50,000 rows with text, a numeric value and two of twelve choices. Time a text and number filter, descending numeric and ascending text sort and multi-choice grouping together. Measure peak memory and test rapid view switches separately from loading and saving.

Begin with [AGENTS.md](../AGENTS.md), the [permanent cases](../progress/regression-tests.md) and [handover](../progress/handover.md). Record the base SHA, changed modules and affected case IDs before coding. Use a temporary library with synthetic content. Keep the device offline from production backups. Never restore into or export real user notes for testing.

## Level 1 — every code change

Read all five briefs in the [required reading list](../AGENTS.md) before planning changes. PF-13 checks that every brief is present, nonempty and linked from the root instructions. A passing check does not establish that a contributor reviewed the briefs or that their contents are current.

Include progress/handover.md in each code commit. Under the newest `###` heading include full IDs (for example LS-10) and evidence. The CI gate checks for the changed handover and a registered ID whenever App, Packages, Regression code or project.yml changes. GitHub compares the push or PR base and CircleCI uses a previous build SHA when available, otherwise the parent commit. This detects omissions, not the accuracy of the report. Use a full checkout. For unrelated new features add appropriate cases before editing.

From the repo root run `python3 Regression/check.py`. On this Windows workstation use `& D:/Softwares/Python/python.exe Regression/check.py`. Python 3.9+ needs no dependencies. The command checks case IDs, test inventory, CI ordering, runner failure cases, diff whitespace and local handover presence. Inspect untracked files and the final diff. It cannot establish app correctness.

On macOS with Xcode 16+ selected, XcodeGen, and an installed iPad simulator for iOS 17+, run `python3 Regression/check.py --full`. This also runs VeritasKit, regenerates the project, runs the hosted Debug and Release tests in an iPad simulator and builds unsigned Release. Use a dedicated test simulator on a development machine. CI jobs run these steps separately before packaging. Keep the app target free of regression sources. Never add test code under App without first excluding it from the recursive application source list.

In CI inspect Swift package counts and the simulator result bundle under build/artifacts. Open the .xcresult in Xcode. Save the attachments from CanvasRenderingTests. GitHub and CircleCI publish results from their build jobs. On failure inspect logs even if a bundle was never created. Record exact job and revision. A missing simulator or skipped suite is a blocker, never a successful verification.

With Swift 5.9+ on Linux or macOS run `python3 Regression/table_tests.py` and `python3 Regression/table_tests.py -c release`. A temporary Swift package links the original Collection and table sources, SpreadsheetML and ZIP readers, the Foundation-only app importer and [workbook tests](WorkbookTests.swift). It creates synthetic stored and deflated XLSX files, including a sparse, multi-sheet example. Linux requires zlib development headers for a [test-only raw DEFLATE adapter](Linux/Compression/Compression.h). Apple uses its system Compression framework. Run the complete Apple suite separately.

### What is actually exercised

| Suite | Coverage and boundaries |
|---|---|
| Existing NativeInkTests and InkPhysicsTests | Ink controls, eraser matching, tilts, graph geometry, profiles, placement, masks, selection, viewport crops, legacy data and physics. |
| CanvasRegressionTests | Real spatial index, geometry erase and hit tests, native exclusion, independent fragments, stored chain eligibility and history snapshots. Does not drive the editor undo stack. |
| CanvasRenderingTests | Actual app brush bridge, eight grip constants, scale and rotation commits, per-frame preview pixel checks on 25 transformed frames with a deleted gap and stationary control. Model-layer renders do not sample live hardware compositing. |
| CollectionModelTests and CollectionStoreTests | CL-01 through CL-10 including legacy notes, independent copies, schema guards, simultaneous writes, injected pre-replacement failure, snapshot errors and 5,000 records. The Linux runner uses disposable directories and the real CollectionStore. It does not exercise Apple file protection or production backup. |
| [CollectionBoardTests](../Packages/VeritasKit/Tests/VeritasKitTests/CollectionBoardTests.swift) and [CollectionPresentationTests](iOS/CollectionPresentationTests.swift) | CL-39 through CL-50 model and draft coverage includes schema selection, layout options, empty columns, grouped filtering, record navigation, dirty detection, column creation and moves, undo, duplication and legacy recovery. LibraryCollectionBackupTests covers local folder staging. Native UI and ZIP recovery need the Apple checks. |
| CollectionBackupTests and CollectionEditingTests | The portable Swift runner exercises legacy file maps, conflict policies, invalid payloads, stale revisions, a mixed sequence of schema and record changes, number parsing, history bounds and relation preservation. |
| LibraryCollectionBackupTests | Package tests for staged payloads, SHA-256, interrupted publication, damaged replacements, missing payloads, storage totals and incremental retention. Run with CryptoKit on macOS. |
| CollectionBackupIntegrationTests | Hosted app tests for Collections-only folder, ZIP and legacy archives, single-note privacy, a mixed restore with a damaged payload, repair and compatibility with an older archive. Real providers, gestures and assistive technology require the device procedures below. |
| LibraryOrganizationTests | The package suite also exercises VeritasLibraryStore.collections, copying and permanently deleting referring notes, snapshot replay and reopening the library. Run on macOS with CryptoKit. |
| TableOperationsTests, TableFormulaTests, TableFormattingTests, TableLayoutTests and TableStabilityTests | Shared model coverage including graph invalidation, copying, structural edits, locale formatting, header toggles, sorting, column edges, divider bounds, resizing, visible bands, picker dimensions, spoken labels, transform and field identity guards, Excel metadata and document coding. |
| TableEditorTests | Hosted checks for formula entry, stale callbacks, XLSX archive retention, inert external TSV, number formats, disjoint colors, Markdown, RTF, PDF result positions and editable archive. Run the device rows separately for gestures, both pane roles, real clipboard and backups. |
| test_portable.py | Comparator catches one bad frame among moving controls, missing or corrupt inputs and unsuitable simulator selection. These are harness tests only. |

## Level 2 — targeted checks and reference documents

Follow the dependency table in the catalogue. Run each relevant row and the following sequences on a physical iPad. Use the same OS, device, appearance, camera position and zoom on a known-good build and candidate. Keep pre-update documents as immutable copies with their build IDs. A candidate must never generate its own accepted historical baseline.

1. Export white.veritas.json, dark.veritas.json and Text-picture-blank.pdf from test attachments. The JSON fixtures contain five brushes, three sizes, two synthetic forces and a rectangle. They are model fixtures, not portable backup archives. Use them for model tests or a disposable test library. The PDF imports directly and has distinct picture, text and blank areas. Synthetic point sizes and force values exercise serialization, not physical Pencil response.
2. Create a matching device note on light and dark paper. Draw three columns of minimum, medium and maximum widths, with light and firm strokes in each row. Include a 16 pt graphite comparison, overlapping markers, a vertical cut, an intact and a snapped shape, a chain and elbow, an arc with the orange handle, a ruler line, a pin, a picture, a text box and a paper sticker. Save a disposable portable backup before editing. Keep a pre-update copy and a dense copy with repeated groups.
3. Record continuously through lift, switch, idle, next action, undo, redo, reopen. Erase across two marks, rapidly switch through all entry points, pan, zoom, write through the old gap and repeat. Check the hole before writing through it. Include old and new notes. Confirm no wrong history or stale layers.
4. Rotate and resize every grip on creation and after Tap and Lasso reselection. Repeat on fragments and mixed groups. Cancel midway, immediately pinch, then undo. Compare moving content to its controls and stationary content to its baseline. Check opposite pivot, bounds and attachment points at lift.
5. Hover, pause, squeeze and dismiss in a 3 by 3 grid at 15%, 50%, 85% of each pane's width and height. Repeat after erasing elsewhere and switching panes. Check ARCH source when available, cursor count, menu clamping and absence of false centre jumps. Compare tilted preview with actual deletion throughout the gesture.
6. Use the PDF to copy/export triangular and curved selections, then test blank areas. Test Files providers and restores only in disposable folders and installations. Record original and recovered asset counts, hashes, page counts and filenames. Verify unrelated files survive.
7. Profile with Instruments using the same device and dense document. Compare frame times, hitches, peak memory, retained canvases and index rebuilds per gesture. Include 100 switches, 100 cuts, 30 seconds of transforms, cancellations, multi-pane focus changes, reading spreads and app suspension. Investigate deterioration against the measured baseline. Record exact hardware, build mode and traces.

### Collections on a disposable iPad library

Run [CL-11 through CL-20](../progress/regression-tests.md#cl-library-collections) alongside BK-01 through BK-12. Start with an empty library and create an active and a trashed Collection. Save full backups through each route. Restore with no Notes directory, then repeat with a mixed library and pre-Collections backups. Compare identifiers, times, typed values, references and counts. Inject a missing payload and a damaged local replacement separately. Verify notes stay recoverable, the previous backup remains readable and warnings identify partial recovery. Repeat over a provider disconnect and reconnect. Leave Subjects mirrors off unless specifically testing them.

Alternate field and record edits with keyboard undo, redo, cancellation, a second writer and reload. Check VoiceOver row and field announcements, all draft controls, dark mode, accessibility sizes, rotation and narrow widths. Monitor memory and responsiveness with 5,000 rows. Recheck existing notes, both panes, PencilKit, Reading Mode and exports against the earlier build.

### Saved Table views on iPad

Run CL-21 through CL-38 on the same disposable library as CL-01 through CL-20. The focused Swift runner also compiles [the presentation state](../App/Sources/Library/CollectionTablePresentation.swift) with [CollectionPresentationTests](iOS/CollectionPresentationTests.swift). This exercises view selection fallback, filter validation, independent drafts, move controls, filtered-save feedback and result keys. Native SwiftUI verification remains separate.

1. Start with a 6B Collection. Duplicate its Table, switch, rename and set All then Any filters, two sorts and grouping. Cancel after editing a nested condition, then apply and undo once. Check stored order and all original record IDs on reopen. Delete the selected view, undo, try removing the last view and open with a missing saved selection.
2. Put one book in two topic groups. Edit either row, check both and the unique count, hide a field and change it from the full editor. Collapse individual groups and all groups. Filter out an edited row and verify the notice. Remove a filtered field and undo. Try removing a filtered option. Check active and trashed settings after each backup route and conflict policy.
3. Use Option-Command-Left/Right and Option-Command-V, Command-S, Escape, Command-N and both history shortcuts. Operate filters, sort order, visibility and group buttons without dragging. Repeat with VoiceOver, accessibility text sizes, dark mode, narrow widths and rotation. Switch rapidly during evaluation and background a pending draft. Verify only the selected revision displays and use Instruments for scrolling and memory. Recheck existing notes, exports, both pane roles, Reading Mode and PencilKit.

### Gallery, Kanban and record pages on iPad

Run CL-39 through CL-50 with the earlier Collection and backup procedures. Run the focused runner in Debug and Release, then the native package and hosted tests. Use disposable copies of 6B and 6C libraries and a device with a hardware keyboard.

1. Open a default and a configured Table. Duplicate to Gallery, change visible properties, reverse a sort, group, collapse, switch rapidly and reopen. Verify independent options, the same IDs and local previews for blank values, literal text, long text, relations and URLs. Clear matches, add a record outside the filter, then remove the filter. Check the empty library and a page with no fields.
2. Try Kanban without a choice field. Add single and multiple choice fields. Include unused choices, records in two columns and Unassigned. Reverse columns and filter out every record. Check each plus button, cancel and save. Move by drag and by menu. Try dropping on the same column, on an empty one, into another view and after a conflicting write. Check unique counts and sort order. Move onto an existing membership, then cancel and confirm clearing several. Undo, redo and reload. Delete the grouping field, check the Table fallback and undo.
3. Open a page from each layout. Navigate with arrows and Option-Command-Left/Right through repeated memberships and both ends. Confirm one stop per matching ID. Enter invalid number text, change a hidden property and type a multiline body. Try switching pages, Escape, Keep Editing and Discard Changes. Check Command-S, undo, redo, delete, backgrounding and a competing save. Confirm a stale save preserves the draft. Check that the Collection shortcuts leave the underlying note history intact.
4. Duplicate, trash and restore boards and pages through folder, ZIP and legacy backups. Compare all settings, text and remapped IDs. Try a damaged file, incompatible version and interrupted write. Confirm a shared note reveals no record values or page text. Preserve originals when testing older readers.
5. Repeat with VoiceOver, large type, dark mode, rotation and a narrow pane. Check column announcements, drag feedback, Move, focus and navigation. Profile the dense fixture described above with 12 choices plus Unassigned. Measure rendering, scrolling, cancellation, memory and writes separately from evaluation. Recheck both pane roles, the four note layouts, Reading Mode, exports and PencilKit.

### Relations and summaries on iPad

Run CL-51 through CL-61 with [CollectionRelationTests](../Packages/VeritasKit/Tests/VeritasKitTests/CollectionRelationTests.swift) and [CollectionSummaryTests](../Packages/VeritasKit/Tests/VeritasKitTests/CollectionSummaryTests.swift) in both builds. Follow the [operation definitions](../progress/craft-text-tables-review.md#phase-6e1-relations-and-summaries).

1. Link A to A and B, and B back to A in a different Collection. Add a second link with the same title. Follow the cycle repeatedly with unsaved source edits. Check Cancel, Save, unlink, undo, redo and reopening. Delete or trash a selected target before saving. Retain older missing links through unrelated edits and restore the target. Duplicate the graph and repeat through all backup routes.
2. Use negative numbers, zero, false, blanks, repeated values, a leap day and several memberships. Apply each operation and compare Matching with All across filters, grouped layouts and hidden fields. Try empty scopes, overflow, field deletion, undo, incompatible versions and restore. Recheck ordinary table results.
3. Check VoiceOver labels, narrow panes, keyboard, large text and contrast. Profile the dense board fixture with matching numeric median, unique tags and all titles counted. Monitor file reads for many links to one target, cancellation and scrolling. Recheck prior Collection, note, backup, undo and pane cases.

### Collections in notes on iPad

Run [CL-62 through CL-71](../progress/regression-tests.md#cl-library-collections) with the earlier Collection and backup cases on a disposable library. Run [CollectionPlacementTests](../Packages/VeritasKit/Tests/VeritasKitTests/CollectionPlacementTests.swift) and [CollectionPresentationTests](iOS/CollectionPresentationTests.swift) in both focused builds. Follow with the full package, [hosted placement tests](iOS/CollectionPlacementEditorTests.swift) and [archive tests](iOS/CollectionBackupIntegrationTests.swift). The hosted tests exercise layout arithmetic, viewport filtering, routed callbacks, snapshot storage and exports. They do not drive UIKit gestures or the live undo timeline.

1. Place the same filtered Table twice and a Gallery and board in separate notes. Use both panes, mixed layouts and the canvas long-press path. Check the selected view, matching count and hidden fields. Open each, inspect summaries, save and undo a record, then reload a stale second writer. Check all visible copies and the Library’s last-view preference.
2. Insert at a UTF-16 caret after emoji and at the same position as a table and another view. Type above, paste, dictate, replace all, delete across anchors, resize and move to another caret. Alternate text, placement and table edits and follow the exact undo and redo order. Rotate, change zoom, switch to Reading and reopen. Compare the original RTF styling and verify no editing through previews in Reading.
3. Move among differently sized pages, reorder, remove a page and recover through Manage. Test negative and distant board locations, viewport center, edge clamping, cancellation, pinch after lift and low zoom. Inspect one save and one undo per completed move. Check Clear Everything, handwriting-only erase, selection, existing ink and exports. Repeat in single, left and right panes with the standard zoom matrix and both reader orientations.
4. Change only one instance, cancel the chooser, remove, undo and redo. Switch notes during presentation. Delete a referenced view, trash a Collection, damage a disposable copy, restore and retry. Duplicate and delete notes. Inspect editable archives, static exports and full backup restores for privacy, ID retention and recovery.
5. Profile the dense fixture with repeated targets, several views and rapid writes. Check cancelled work, visible keys, reads per Collection, memory and frame times. Exercise VoiceOver, large text, dark mode, keyboard shortcuts, split focus, backgrounding, both build configurations and the earlier ink, navigation and backup procedures.

### Phase 6F.1 Table conversion

Run CL-72 through CL-77 with earlier Collection and table checks. Exercise TableCollectionConversionTests and both editor routes. Try mixed and sparse grids, invalid options, XLSX caches, cancellation and storage failure in every layout and both panes. Verify undo and reopen, VoiceOver and keyboard controls.

### Phase 6F.2 Collection search

Run CL-78 through CL-81 with earlier Collection and table checks. Exercise CollectionSearchTests, LibraryRootView and CollectionEditor. Check rapid query switches, edit and restore, VoiceOver, keyboard navigation, mixed source filters and large libraries with unavailable files.

### Phase 6F.3 Scoped exports

Run CL-82 through CL-86 with earlier Collection and table checks. Exercise CollectionExportTests, CollectionExportIntegrationTests, CollectionExportSheet and CollectionExportRenderer. Compare collapsed and hidden fields with complete output and re-decode JSON. Inspect PDF pagination and clipping, multiline text, permission failures, duplicate links and missing placements on iPad.

### Phase 6F.4 Backup compatibility

Run CL-87 through CL-90 with earlier Collection and table checks. Exercise LibraryCollectionBackupMatrixTests, LibraryCollectionBackupTests and CollectionBackupIntegrationTests. Repeat with a disposable Files provider, interrupt sync before manifest publication, disconnect storage, restore mixed archives with every policy and confirm both pane previews refresh.

### Phase 6F.5 Stabilization and review

On codex/craft-tables and codex/integration-80 the CircleCI macOS job also runs the full Release package and the focused workbook, presentation, table and Collection suites in Debug and Release before the hosted simulator. Release tests use `-Xswiftc -enable-testing` to keep the test modules accessible. Inspect the job log for individual counts.

Run CL-91 through CL-95 with earlier Collection and table checks. Exercise CollectionSearchTests, CollectionPlacementTests and CollectionPresentationTests. Test VoiceOver, keyboard, narrow panes, both rotations, dark mode, undo with competing writers and the full CL-01 through CL-95 sequence. Profile large views, repeated placements and exports with Instruments.

### Phase 7A.1 Text block model

BL-01 through BL-06. Check legacy and archived notes, emoji, CRLF, blank lines, rich formatting, divider markers, moves, locked objects and duplicated formulas or shared placements on iPad. Inspect both orientations, single and split panes, light and dark paper and the existing Text Notes undo, export and anchored-object cases.

### Phase 7A.2 Pages and Blocks

BL-07 through BL-12. On iPad use repeated text, trailing blanks, links, dividers and anchored objects. Fold nested headings and sections, drill down and return, then verify range operations, link routing from both panes, deletion, restore and mixed undo across reopen. Check Reading, appearance changes, tablet keyboard focus and long notes. Compare exported content to the unfolded body. Inspect both orientations, single and split panes, light and dark paper and the existing Text Notes undo, export and anchored-object cases.

### Phase 7B.1 Content Templates

TK-01 through TK-06. Use repeated copies in both panes, emoji, empty notes, page titles, dividers, formula cells, wrapped photos, legacy assets and nested links. Change the source, undo and redo, restore an archive and compare the source and copies. Check missing assets, selection and rotation. Reading must prevent changes. Inspect both orientations, single and split panes, light and dark paper and the existing Text Notes undo, export and anchored-object cases.

### Phase 7B.2 Offline Tasks

TK-07 through TK-12. Check old and new checklists, merged and split paragraphs, rich links, typing, completion by tap, schedule edits, move, duplicate, both undo paths and restore. Filter at midnight, change time zone, check offline and open same-name tasks from both sides. Verify selection and focus. Check TK-01 with emoji and combining marks. Inspect both orientations, single and split panes, light and dark paper and the existing Text Notes undo, export and anchored-object cases.

### Phase 7B.3 Local reminders

TK-13 through TK-18. Use a disposable iPad library. Verify disabled and denied states, a foreground and background alert, launch by tap, returning from another open note, stale and completed reminders, undo, restore, time zone change, a queue over 48, unrelated requests and the LiveContainer setting. Inspect keyboard focus, VoiceOver, split layouts and lock-screen privacy. No physical delivery claim. Inspect both orientations, single and split panes, light and dark paper and the existing Text Notes undo, export and anchored-object cases.

### Phase 7C.1 Code and equations

AC-01 through AC-06. Test script and fraction alignment, long snippets, clipboard whitespace, unsupported input, mixed undo, templates, dark paper, anchored objects, PDF text and equation display, keyboard and VoiceOver. Verify legacy and restored libraries on iPad. Inspect both orientations, single and split panes, light and dark paper and the existing Text Notes undo, export and anchored-object cases.

### Phase 7C.2 Whiteboards and explicit page breaks

AC-07 through AC-12. On iPad verify preview refresh, draw and return in each pane, missing boards, mixed undo, selection, copy, keyboard deletion, break positions around images and tables, long or consecutive sections, and printed output. Inspect both orientations, single and split panes, light and dark paper and the existing Text Notes undo, export and anchored-object cases.

### Phase 7D Writing and Daily Notes

WD-01 through WD-10. Verify keyboard, selection, active audio, Focus exit and undo in both panes, narrow layouts, date changes, duplicate restores, backup, cancellation, current-subject creation and template assets on iPad. Inspect both orientations, single and split panes, light and dark paper and the existing Text Notes undo, export and anchored-object cases.

### Phase 7E.1 Text Note discovery

IX-01 through IX-07. Check cold upgrades, restored and deleted notes, open split panes, stale results, dynamic type, keyboard focus and large libraries on iPad. Backlinks reflect saved links, so check pending edits in the opposite pane. Inspect both orientations, single and split panes, light and dark paper and the existing Text Notes undo, export and anchored-object cases.

### Phase 7E.2 Tasks, restore and export

IT-01 through IT-06. Test renamed Daily Notes, midnight, alerts, trash and restore conflicts. Compare old and new archives in a disposable Files provider, including scoped previews beside dividers, emoji, anchored tables and breaks. Inspect both orientations, single and split panes, light and dark paper and the existing Text Notes undo, export and anchored-object cases.

### Phase 7E.3 Keyboard, accessibility and pane history

KA-01 through KA-07. Check both panes with a hardware keyboard, marked text, slash navigation, VoiceOver, large text, Reading, Focus and rotation. Mix task, typing and table undo, switch notes and retry redo after a new edit. Inspect both orientations, single and split panes, light and dark paper and the existing Text Notes undo, export and anchored-object cases.

### Phase 7E.4 Performance and regression review

ST-01 through ST-07. Profile actual iPad memory, open, edit, scrolling, search and export time. Test real keyboard and Pencil input, VoiceOver, both pane roles, both orientations, light and dark paper and provider restore. Inspect both orientations, single and split panes, light and dark paper and the existing Text Notes undo, export and anchored-object cases.

#### Regression review for Phase 7E

Use [the permanent catalogue](../progress/regression-tests.md) for individual actions and expected outcomes. The 396 cases below are the review inventory. Passing a test suite does not close the corresponding device rows. See [the handover](../progress/handover.md) for exact builds, commands, counts and open issues.

| Cases reviewed | Automated evidence to inspect | Still requires device evidence |
|---|---|---|
| FL-01–18, IN-01–16, ER-01–18 | NativeInk, InkPhysics, CanvasRendering, NativeCanvasBaseline | Capture actual Pencil input, latency, pressure, tilt, tool transitions, erase persistence and frame stability. |
| SH-01–15, GU-01–10, LS-01–20, CH-01–13 | CanvasRegression, CubicSpanFit and CanvasRendering cover portions of geometry and identity | Check guides, snapped shapes, lasso precision, fragment styles and connector drags. |
| AR-01–13, NV-01–13, EL-01–12 | CanvasRendering and VeritasPageLayout cover selected placement, navigation and reader cases | Repeat hover, squeeze, gestures, orientation, page changes and object transforms in both panes. |
| UN-01–12, BK-01–12 | TextKeyboardHistory, TextStress, TextStorageIntegration, LibraryCollectionBackupMatrix and CollectionBackupIntegration | Interleave keyboard, gesture and table history past 250 steps. Interrupt Files-provider operations, reopen old notes and compare after updating LiveContainer. |
| PF-01–29 | Portable failure-path tests, native baseline, canvas and optimized build | Keep PF-12, PF-16 and historical hardware reports open. Use the [iPad checklist](../progress/ipad-checklist.md) with Instruments and recordings. |
| TB-01–21, CL-01–105 | Focused Debug and Release runner, TableEditor, CollectionPlacementEditor, CollectionPresentation, CollectionExportIntegration and backup tests | Repeat conversions, editing, resize, archived links, accessibility and dense interactions on the device. |
| BL-01–12, TK-01–18 | TextBlock, TextBlockTemplate, TextBlockTask, TextBlockReminder, TextTaskEditor, TextTemplateEditor and TextTaskAlert | Check dictation, keyboard focus, selections, task navigation, permission and local alert delivery. |
| AC-01–12, WD-01–10, IX-01–07 | AdvancedText, TextBreak, TextBlockDay, DailyNote, TextNoteSearch and TextBacklink | Verify rendered equations, anchored print spacing, drawing returns, restored dates and fresh results across panes. |
| IT-01–06, KA-01–07, ST-01–07 | TextBlockIntegration, TextStorageIntegration, TextKeyboardHistory, TextBlockStress and TextStress | Repeat with VoiceOver, large type, composition, cold start, pending saves and real provider backups. |

For ST-06 use the same device, OS, appearance, orientation, zoom and synthetic fixture on the 7E.1 baseline and candidate. Use 20,000 paragraphs with 200 groups, 5,000 checklist items in a second note and a dense mix of anchored and floating objects. Measure open time, typing and scrolling hitches, search, first and last block jumps, peak resident memory and export time. Record the document dimensions, run count and per-run measurements. The automated fixtures exercise correctness and trimming under load. They do not establish an interactive frame rate or peak device memory.

### Phase 8B Docs shell and Page Style

Include DS-01 through DS-08 in addition to the 396-case 7E baseline. The current inventory is 404 cases. Run TextPageStyleTests in the package and focused runners, then DocsPageTests and TextStorageIntegrationTests in the hosted suite. Validate the native photo bytes across folder, ZIP and single-file backup. Keep the keyboard and mixed undo suites enabled.

On a disposable iPad library open a pre-update RTF note with a linked paragraph, wrapped image, formula table, divider and multiple headings. Compare both toolbars and both split roles beside a canvas. Change paper, set a large cover and crop, rename, hide and reveal the title, restyle matching body runs, cancel and repeat. Check one-step apply, undo/redo across typing, switch note and restore. Verify a cover-only edit preserves legacy line spacing. Switch paper with all three highlighter colors and an imported custom fill. Compare PDF, Markdown and RTF, including page breaks. Verify physical input with docked, floating and external keyboards, Pencil, VoiceOver, large type, both orientations, light/dark, Focus, Reading and active audio. Watch for occlusion, a jumped caret, a late write or a control affecting the other pane. Verify the unchanged native canvas separately.

### Comparing screen recordings

For deterministic repeated captures align frames by action and crop matching regions. Keep full-rate originals. Do not resample or drop transient frames. For moving elements use a matched per-frame expected trajectory or align each frame to document landmarks before comparing. Never align using the suspected drifting ink itself. Exclude tool chrome from ink-only crops. For a stationary patch compare to the approved stationary reference repeated for the same duration.

Example for matching grayscale crops with ffmpeg installed, in a disposable evidence directory with empty subdirectories before and after. Adjust crop and frame range for the recordings. Repeat with the candidate into after.

~~~sh
ffmpeg -i baseline.mp4 -vf "trim=start_frame=30:end_frame=90,crop=320:160:80:200,format=gray" -fps_mode passthrough before/%06d.pgm
ffmpeg -i candidate.mp4 -vf "trim=start_frame=30:end_frame=90,crop=320:160:80:200,format=gray" -fps_mode passthrough after/%06d.pgm
python3 Regression/frames.py before after --background 255
~~~

Use background 0 for black. The tool fails on missing frames, size mismatch or any changed pixel by default. Grayscale differences flag review, not necessarily defects. For compressed recordings calibrate any tolerance against repeated known-good captures, document it and keep originals. Examine changed frames for disappearing ink, restored gaps, duplicates, drift, contrast, edge texture and integrated width. Use a tight horizontal crop for width. Check colours, pressure and texture in full colour at original resolution. Inspect timestamps and Instruments for dropped frames. A matching recording cannot exclude flicker between captured frames.

## Level 3 — replacements and release candidates

For the native note integration start with the [iPad checklist](../progress/ipad-checklist.md). PF-16 covers the seven Build 203 failures. Hosted tests exercise a synthetic late erase callback, revision invalidation, snap identity round-trip, mask clipping, guide routing and repeated hover origins. These cannot prove private PencilKit callback timing or identify a one-frame tile flash on an iPad.

Run every catalogue row, including older notes and all applicable environments. Record capability, pre-change evidence, replacement evidence and result side by side. Resolve failures before release. Do not treat unsigned test packages as device acceptance. Never remove a failing test to unblock a build.

## Completion record for the handover

Copy the following table for each candidate. Expand grouped rows when outcomes differ. Link logs, screenshots, trace names or test results where available. Keep private data out of Git.

| Build and scope | IDs | Command or device procedure | Status | Evidence, blocker and next step |
|---|---|---|---|---|
| Branch, SHA, touched features and dependencies | Relevant IDs | OS, hardware, fixture, exact command | Unverified | Expected vs actual, owner and next action |

Use Passed only for observed successful tests, Failed for observed failures, Unverified for checks not run, Pending only for a scheduled or running job and Not applicable with a specific reason. Include unrelated changes, outstanding issues and rollback. Reopen the same case on recurrence, document why prior checks missed it and add coverage. Register new cases with the next stable ID and extend COUNTS in check.py.

### Phase 8C Docs block manipulation

[BM-01 through BM-08](../progress/regression-tests.md#bm--docs-block-manipulation) bring the inventory to 412. Run TextBlockMoveTests with the complete and focused suites in Debug and Release. Run DocsBlockOrganizerTests, TextBlockEditorTests, TextKeyboardHistoryTests and DocsPageTests in the hosted suite. See the [walkthrough](../progress/craft-text-tables-review.md#phase-8c-docs-blocks).

On a disposable iPad library create two Text Notes and a native canvas. In each pane, make a section with a task, photo, formula table, Collection, page break and child containing emoji and a block link. Use the gutter to sweep and drag, including an outside release and a split swap. Compare with Move To. Try an invalid parent, a locked attachment, copy, duplicate, delete and alternating text/table undo. Verify full export and backup after a fold and a move. Test native selection, links, composition, zoom, VoiceOver, large type, keyboard commands, recording, compact Reading, light and dark, and portrait and landscape. Check the adjacent canvas and the existing Pages & Blocks sheet independently.

### Phase 8D Docs insertion

[DI-01 through DI-08](../progress/regression-tests.md#di--docs-insertion) bring the inventory to 420. Run DocsInsertTests and the existing hosted keyboard, template, history, page, block, Collection and table tests. Compare both toolbars and [command routes](../progress/craft-text-tables-review.md#phase-8d-docs-insert) with TB-01, TB-16, TK-01, CL-63, KA-01 through KA-07 and DS-02.

On a disposable iPad library type commands beside emoji, a link, a divider and anchored tables, images and Collections. Cancel every picker, confirm unchanged text, caret and history, then retry. Use the keyboard, touch, dictation, marked input, VoiceOver, large type, dark paper and both split roles. Confirm a 3 by 4 preview, grid and XLSX part, task, template and matching saved views. Inspect first cell focus, mixed undo, rotation, reopening, export and late responses after switching panes. Check provider denial, scanner, recording, Focus and Reading separately. Verify canvas insertion remains unchanged.

### Docs startup on device

For PF-09 and PF-30 run DocsOpeningTests on the simulator, then install the Release build on iPad. Cold-open a synthetic two-page Doc. Repeat after a whiteboard and two Pages notes. Try both toolbar preferences and both split roles. Type, select, open and dismiss a sheet, undo, close and reopen. Repeat with the affected note privately. If opening still fails collect a matching symbolicated IPS and build number privately. The hosted mount alone cannot reproduce device stack limits.

### Phase 8E Docs tables and cards

Run DocsOpeningTests, DocsTableTests and TableEditorTests with the entire simulator suite. For DT-01 through DT-09 use a disposable two-page Doc in single and both split roles, compact and wide, with dark and light paper, Classic and the new shell. Check keyboard avoidance, VoiceOver order and the [8A reference screens](../progress/docs-8a.md#tables-in-docs) 07–15, 17 and 24–27. Use TB-01 through TB-21 for parity with canvas tables.

Enter 140, 360 and 140 in D2 through D4. Select D5 and enter `=SUM(D2:D4)`. Verify formatted USD 640.00 in en_US and three dependency markers. Try invalid input, replacement after XLSX import, dragging, two taps, selection changes, outside dismissal, Escape, Return, rotation, undo and stale results. Exercise the Style tabs in one draft and test mixed cells, percent, headers, bands, width resets and currency search. Select A1 and C3, clear or delete with confirmation, then undo once. Sort with a fixed header and inspect the warning about totals. Compare sparse and dense grids, anchor shifts, duplication and locking.

Repeat CL-62 through CL-77, AC-01 through AC-12, KA-01 through KA-07 and BK-05 with real saved views, missing assets, linked excerpts, board return, code, equation and page breaks. Compare clipboard, PDF, text formats, editable restore and Reading. Record device, build, screenshots and failures privately. Do not infer visual acceptance from a hosted layout.

For DT-10 repeat quick style changes while typing, undo and redo without dismissing the keyboard. Tab from the last cell to append, undo, then open the address menu. No retired address should remain. Deselect the last custom member and verify that no command implicitly edits the entire grid. Include a sparse fixture missing a stored cell.

### Phase 8F Docs acceptance

See the [review and device run order](../progress/docs-8f.md) for the 8A comparison, recorded results and remaining gaps.

[DA-01 through DA-05](../progress/regression-tests.md#da-docs-acceptance) supplement the existing cases. Use a clean simulator and a disposable, offline library. Run `python3 Regression/check.py --full` on macOS and both focused configurations. The [hosted runner](simulator.py) runs the full XCTest target first in Debug and then Release with testability enabled. Both checks require a passed test-case node for every source method in the matching xcresult bundle and a passing summary without failures or skips. Console lines can interleave. Keep them for diagnostics. Keep one XCTestCase per Swift file. Extensions of the same class are supported. Update the inventory reader and its failure tests if the suite layout changes. CI retains both result bundles and exports Release attachments into the matching build artifact directory.

[DocsAcceptanceTests](iOS/DocsAcceptanceTests.swift) uses a scene window, synthetic notes and temporary stores. Check both sets of test names and the dense sample log, then inspect the exported Pages, Reading, Cell and Formula images alongside [8A](../progress/docs-8a.md). The paired editor test checks column centers at 100% in Pages and verifies that the following line clears the resolved table in Pages and Reading. The Formula test waits for the calculation indicator to leave. An image is evidence for its captured state only. Check for transient overlap during opening and resizing on hardware too. Follow the 8B–8E device procedures and [startup sequence](#docs-startup-on-device) for live interaction. With a composition keyboard active, start marked text after enabling shortcuts, try cached keys and paste a literal tab or newline. Confirm the active candidate remains in the same field and shortcuts resume after confirmation. Check body history, formula completion and table navigation separately.

For ST-06 use the earlier 20,000 paragraph and 5,000 task fixtures. Measure a physical Release build in Instruments on the same iPad as the baseline. Record cold start, stable first frame, peak memory, keyboard input, search, both jump directions, scrolling and export separately. The automated dense sample measures synchronous mount plus a separate text check and size change. It includes fixture host initialization and excludes interactive performance. Keep device results separate from the automated summary and exclude private screenshots and diagnostic reports from Git.

## Docs Phase 01 audit follow-up · BK-14, BK-15, IT-11, KA-09, DI-14 · 2026-12-28

Exercise denied audio, corrupt deduplicated data, unreadable inputs, future envelopes and nested boards on copies. Reopen offline. Replay delayed Escape, picker cancellation and mixed history. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 02 audit follow-up · DS-18, DS-21, DS-22, DI-15 · 2026-12-28

Rotate during typing, then after scrolling away. Paste authored gray and black, exercise mixed headings and lists, and compare every command context with actual mounted availability. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 03 audit follow-up · DS-23, BM-18, BM-19 · 2026-12-28

Interrupt and reverse a fold with a following paragraph, object and existing nested disclosure. Check the next key, VoiceOver, Reduce Motion, selection and a mixed-root drag. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 04 audit follow-up · IX-26, BL-17, DS-24 · 2026-12-28

Delete a selected duplicate heading, load an image above End123, close the rail twice and return from nested pages after reflow. Check manual scroll, style Undo and exact selection. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 05 audit follow-up · DT-26, DT-27, KA-09 · 2026-12-28

Cut two adjacent page cells, paste in the last column and retry in a valid range. Verify no partial history or changed clipboard mode. Check formula values 60 and 44 and transfer focus mid-command. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 06 audit follow-up · CL-108, CL-109, CL-110, DS-16 · 2026-12-28

Rebuild a scrolled placement while a duplicate membership is open, sort before return and test filtered-away recovery. Verify accessibility type, visible Add, the fourth card and the pinned gutter. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 07 audit follow-up · BM-20, DI-16, AC-15 · 2026-12-28

Run delayed ordered batches under memory and disk pressure. Check file states, audio recovery, sketch no-op and original-byte recovery, previews, equal titles, OCR language, filtered hits, reindex and deletion. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 08 audit follow-up · TK-23, WD-14, DI-11 · 2026-12-28

Interrupt between saves, reopen both notes and retry the same block. Check equal-title moves, independent Undo, DST, empty and duplicate days, missing templates, unauthorized alerts, stale peers and all completed recovery. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 09 audit follow-up · AC-16, IT-12, IX-01 · 2026-12-28

Exercise long code lines, IME and rapid style changes, stale callbacks, all language and theme labels, equation failure, picker A–B–A, full-grid import, cancellation and single Undo. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 10 audit follow-up · IT-13, IT-14, BK-14, BK-15 · 2026-12-28

Run E01–E20 against fresh stores. Change same-size originals, check captions and last printed page, folder failure, denied writes, interruption, offline restart and an older reader. Verify independent Collection notices. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

### Q02.1 paired fixture comparison

Prepare two five-repeat CSV files using the template above. In the second run change every tenth Collection record to unassigned. Retain the same short and long document controls, build pair, device, setup and repeat count. Identify the distinct runs with separate trace tags. Run python3 Regression/docs_profiles.py assigned.csv --unassigned unassigned.csv from the root. The two reports remain separate. Inspect the fixtures and raw traces independently. Either run can flag a lost key, stale state, jump, extra tick write or blank. Keep actual device traces outside Git.

## Docs Phase 11 audit follow-up · DS-23, DI-15, KA-09, ST-07, PF-30, BK-15 · 2026-12-28

First identify the build and its protected peer. Run the package, workbook, hosted Debug and Release and unsigned Release checks, then the entire catalogue including the 570 motion rows and two separate five-repeat profiles. Replay the continuous workflow and verify recovered originals independently. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 01 final remediation · BK-14 BK-15 DA-01 IT-12 DI-15 · 2026-12-28

Test failed note and manifest writes, interrupted publication and startup rollback, stale same-size provider files, duplicate boards, missing and substituted notes, legacy raw recovery, Daily copies and genuine audio failure. Check both conflict and retry notices. Collection merges remain independent per file. Provider rollback depends on storage availability. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 02 final remediation · BM-06 BL-07 IX-26 · 2026-12-28

Check minority-first bold and body runs in both orders, ties, CRLF, Return, Outline and re-open. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 03 final remediation · DS-23 PF-30 BL-07 · 2026-12-28

Profile the first and last folds, a branch taller than the screen, rapid reversal, Reduce Motion, inline attachments, scrolling and edits. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 04 final remediation · IX-26 AC-15 BL-08 · 2026-12-28

Test exact, typo, title-only, mixed, stale and untagged hits in both families. Interrupt between parent save and indexing. Preserve standalone title hits. SQL control failed before the change and passed after. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 05 final remediation · DT-26 DT-27 KA-09 DI-15 · 2026-12-28

Cut page and formula in both orders, clip a row or column and retry. Check one move then copy. Retain a delegate after losing focus and test marked input. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 06 final remediation · CL-108 CL-109 CL-110 BL-17 · 2026-12-28

Change query and group after returning, remount, switch views and panes, then reopen and return a second time. Retain filtered state only for the active request. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 07 final remediation · AC-13 AC-15 IX-26 BM-20 · 2026-12-28

Deny sketch asset and note writes independently. Verify a retained drawing and valid retry. Remove, damage and stale the PNG, change ink, clear, switch panes and reopen. Measure mounted card cost. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 08 final remediation · TK-23 TK-09 WD-14 · 2026-12-28

Move from each kind of attachment, reassign the attachment and retry. Reopen both notes and scope the exports. Check the existing empty owner, Undo and interruption. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 09 final remediation · AC-16 DI-03 IT-12 PF-30 · 2026-12-28

Profile long and wide source, wrap, rotation, theme switches and IME. Try 100 × 100, ragged and cumulative Markdown, cancel during parsing and change pane before review. Verify refused files and peers remain intact. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 10 final remediation · BM-20 IT-14 BK-14 · 2026-12-28

Compare editor, PDF and Print after separating the middle photo, swapping, undoing and reopening. Inspect captions and breaks, selected versus excluded content and the complete E01–E20 recovery matrix. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Docs Phase 11 final remediation · BK-14 BK-15 PF-30 AC-16 BM-20 · 2026-12-28

Bind a trusted build to the exact candidate and resume B01.1 first. Verify interruption and recovery at every boundary, missing source, refused provider listing and successful retry. Replay all 59 assignments including 555 catalogue rows, with independent observations for every open device, profiling and Apple check. Use the current SHA in single, primary and secondary with cancellation, edit, Undo, offline restart and an untouched peer. Retain independent results for each [case](../progress/regression-tests.md).

## Phase 10 · BK-14 BK-15 · 2026-12-28

Run RestorePublicationTests and DocsScopedExportTests. Fail encoding over a readable note, refuse the catalog and retry once. Remove a peer file and try recovery by a different library. Verify intact peer bytes and prior catalog. Reject missing and extra board references on folder, ZIP, direct portable and full backup. Correct the graph and verify offline assets. Use disposable copies. Require cold reopen, Undo where applicable, interruption, single, primary and secondary, both orientations and unchanged peer. Keep independent outcomes.

## Phase 11 · IX-26 CL-109 AC-16 PF-30 · 2026-12-28

Run RestorePublicationTests, MarkdownImporterTests, the hosted writing, Collection, media, output and code suites and E01–E20. Interrupt between search families, then undo block removal. Check one Gallery scroll, unmark without selection movement and blank or unavailable previews separately. Keep matched 5k, 10k and 50k profiles, motion, VoiceOver, Reduced Motion and provider tests open. Use disposable copies. Require cold reopen, Undo where applicable, interruption, single, primary and secondary, both orientations and unchanged peer. Keep independent outcomes.

## BK-16 · Verify note ownership before recovery

Use a disposable project and preserve the originals. Run CodexNoteBoundaryTests and CodexLegacyRestoreTests. Keep A and B byte snapshots and a real, independent Inbox. Repeat with damaged, missing and intact manifests, pending writes, same-name file replacement, blocked directory access and interrupted cleanup. A mismatched or unreadable expired note must remain recoverable. Verify valid deletion and orphan cleanup separately. Test a provider-backed legacy restore under each policy. Check both Pages layouts, Infinite and Docs, cold reopen, unchanged ink bytes and real board search destinations. Never direct the app's shared notification scheduler at a test library.
