# Q9 | Integrated Docs acceptance

**Local review complete. Release acceptance remains open.** Q9-01 covers DA-01 through DA-06, ST-01 through ST-07, PF-30, KA-04 and the 8P.8 protection requirement R14. Q9 changes regression tooling, tests and documentation only. There is no new build, device result or push.

Use the pre-Q1 baseline `a7c5133a829992ab27a5f9c6d92e321162801580` and Q8 app source `5121f2ee1118a648fd3df75f3d2807bb35ad6f5d`. Use the **actual candidate SHA** for every new test result, including the Q9 test changes. The baseline contains the Build 323 PDFKit assertion repair. Its rerun is unverified. Neither a historical CI log nor a binary with unknown provenance qualifies.

## What the local review established

| Comparison | Observation | Remaining proof |
|---|---|---|
| Pre-Q1 to Q8 | 38 production paths changed, comprising 32 Docs-prefixed editor files, DailyNoteSheet, TextBlockBacklinks, TextDocumentEditorView, NoteEditorView, VeritasApp and the package DocsExport planner. No direct Library, ink, canvas, shared store, document schema, backup, theme, OCR or global search changes. | Exercise indirect dependencies. The root injects a folder snapshot. Home hosts the shared Daily and Calendar views. The editor hosts both pane types. |
| Mixed and handwriting-only Split | The canvasPaneView and noteSwitcherDrawerOverlay sections in [NoteEditorView](../App/Sources/Editor/NoteEditorView.swift) match the baseline. The Docs bridge has its own preflight and reuses swap and close publication. | Check all seven layouts below. The canvas flush callback cannot report every failure. Separate saves do not make a two-file transaction. |
| Catalogue and Swift sources | All 487 original cases retained with their actions and expectations. All 328 protected IDs still present. Q9 adds DA-06 for 523 total. Package methods grew from 278 to 280 and hosted methods from 243 to 315. No original file and method pair lost. | Inventory only. Verify actual execution, including both simulator configurations, all protected controls and older data. |
| DA-01 | The simulator counted 311 of 313 pre-Q9 methods. It missed two inline @MainActor declarations. A synthetic reproduction and a check of real Q7 methods failed before the fix. [Runner](../Regression/simulator.py) now requires both. | Require distinct results for testCoverOnlyConsumesMatchingFinalLineFromSlash and testTabsKeepCompactAndAccessibilityMenu. A passing aggregate cannot replace either result. |
| IX-25 | The checker required IX-01 through IX-24 despite listing IX-25. [Catalogue check](../Regression/check.py) now enforces both directions. [Portable tests](../Regression/test_portable.py) exercise a missing IX-25 and an unregistered ID. | Still verify real record, Find, backlink and Back destinations. |

## One project from capture to export

Start with disposable fresh and migrated copies. Use a project Doc, two pages A and B both titled Review, a nested A1, two placements of one saved Collection view, and another open Doc. Label B with FORBIDDEN-B, a private record body with PRIVATE-BODY and the last root line with END-ROOT. Include a captioned photo, a sketch, a file, a hard break and a page link. Keep one clean copy per candidate. Never run failure injection on real notes.

| Stage and cases | Procedure and expected result |
|---|---|
| [Q1](docs-q1.md) and [Q2](docs-q2.md), IX-09 through IX-15 | Browse nested Subjects and Unfiled, switch all three modes, cancel then confirm one new Doc in a real Subject. Reopen the tab and verify one root, correct parent and child, no duplicate writer. Count descendants once. Check empty summary cache, stale child, renamed folder, trash and restore. |
| [Q3](docs-q3.md) and [Q4](docs-q4.md), IX-16 through IX-23 | Fold a branch, set a search, follow a backlink to the other pane and return. Repeat after swapping, then close only the drawer. Reopen with a stale result and failed load, flush and save in turn. Neither binding may change on failure. Retry. Use four fingers, Command-O and the visible route. Check two and three fingers, VoiceOver and marked input. Change one repeated tag and undo. |
| [Q5](docs-q5.md), TK-21, TK-22, WD-12, WD-13, DI-13 | In A cancel Quick Entry, then save one task “Review invoice #project” scheduled Monday, reminded Tuesday and due Friday. Check one in-pane Undo and Redo. Keep B intact. Restart offline. Open #project and all three Calendar events. Check one identical task ID, three distinct event labels and one completion. Browse an empty date and cancel without creating a note. Explicitly choose the second of two restored Daily Notes. Fail a read, retry and reject stale results. |
| [Q6](docs-q6.md), BM-15, IX-24, IX-25, DS-17, AC-14 | Compare page Find and full Doc, then return to A by identity. Test a replacement and Undo. Confirm child width settings, 49/50/51 and 99/100/101 character titles, and a default design applied only to a newly created blank Doc. |
| [Q7](docs-q7.md), CL-106, CL-107, DT-24, BM-16, BM-17 | Edit the shared record title from Original to Approved. Switch Table, Gallery and Kanban, verify the same record revision in both placements. Reject a stale edit. Record history stays separate from Doc Undo. Recheck cell commands, summary column identity, pairs, captions, sibling sketch isolation and board return. |
| [Q8](docs-q8.md), IT-08 through IT-10, BK-13, KA-08 | Restart, export A with previews off then explicitly on. Expect Approved exactly once when enabled. Exclude Original, PRIVATE-BODY, hidden fields, filtered rows, B and its assets. Toggle A1 inclusion. Compare root, whole, selection and stale scopes. Verify two PDF readers, print, RTF, HTML, text, Markdown, PNG disclosure and TextBundle asset paths. Verify ordinary backup separately. |

[DocsProjectWorkflowTests](../Regression/iOS/DocsProjectWorkflowTests.swift) connects capture, fresh disk readers, tag lookup, three civil dates, shifted sibling placement, a real record draft commit and saved-view text exports. A separate method tries stale and valid tag navigation in both roles beside each of four peer layouts. These tests use temporary stores and transaction callbacks. Actual termination, rendered layout, focus, mixed gestures, undo chronology and performance still require the app.

## Engineering checks before owner testing

1. Record branch, clean status, full SHA and tool versions. On macOS run the [execution guide](../Regression/README.md) commands below. Keep both xcresult bundles, Release attachments and first failure. Run the complete [catalogue](regression-tests.md) for release. Recheck Build 313/315/316 insertion and cancellation, 319/320 tables and Home, and 322/323 PDFKit sentinels and link destinations. Preserve all earlier open results.

   ```sh
   git rev-parse HEAD
   python3 Regression/check.py --full
   python3 Regression/table_tests.py
   python3 Regression/table_tests.py -c release
   ```

2. Use one Doc, two Docs, Doc beside Pages in both orders, Doc beside Whiteboard in both orders, then two handwritten notes. Include Single Page and seamless Pages. Compare the original drawer, tools, shared tag spellings, backup, focus, save, undo, scene restoration, dividers, favorites, global search, trash and assets. Repeat Classic, Reading, portrait and landscape, light and dark, hardware keyboard, Pencil, RTL, accessibility sizes, Reduce Motion and per-pane widths 779/780/781 pt. Require a single 276 pt dock only at or above 780. A dismiss must never close Split.
3. Compare matched Release builds on the same iPad, OS, power state, viewport, scale and fixture. Log cold open, warm reopen, first edit, scroll frame times, filter, sort, group, view switching, search, export and peak memory separately. Use 20,000 paragraphs and disposable 5k, 10k and 50k Collection seeds with title, number, date, checkbox and two of twelve choices. Compare three runs per size, keep raw samples and medians, investigate regressions. Check all 328 protected rows and [iPad controls](ipad-checklist.md). No generated fixtures in Git.
4. Log each outcome by SHA, configuration, hardware, OS, fixture, role, viewport, exact action, expected and actual result, first divergence, evidence path and next owner. Keep simulator and device results separate. Stop on lost data, unexpected disclosure, crash or locked gesture. Preserve the disposable before/after copies, reopen the same case, fix at the source and rerun dependent checks.

## One owner walkthrough after engineering checks pass

- [ ] **Write and navigate.** In A, cancel /file and /sketch. Create two pages with /page, go Back, undo and redo. Try /pag and search across categories. Swipe an inactive paragraph, use the gap and type chooser, scroll over an unselected photo then select and move it. Switch Folders → Documents → Split → Documents, change tabs, collapse and rotate. Check caret, independent scroll, unclipped handles at 50/100/200%, stable docks, four-finger Quick Open and two/three-finger history.
- [ ] **Plan and export.** Capture the task above, reopen offline and follow the three dates. Try the duplicate day and cancel path. Edit the shared record, compare 3 and 20+ rows, pinned calculations and view tabs. In an ordinary table try /ins, cancel Formula, type =A1/B1 and move a summarized column. Export A and the whole Doc. Verify A1, the hard break, PDF return links, TextBundle and scope exclusions.
- [ ] **Protect other notes.** On disposable Pages, Single Page and Whiteboard notes, swap sides with a Doc. Write, highlight, erase, lasso, zoom, undo, redo and type / in a canvas table. Change the matching Docs tag, reopen and check ink, tags, tools, viewport and Library organization. Verify Return to Text only on a Docs-linked board. Record the first unexpected screen, step and pane.

## Open scope and rollback

Home Quick Actions still route New Task to Calendar and Search Notes to All Notes. Today tries the first match and opens Daily Notes if absent or unreadable. The protected Home route remains outside Q9. Q5-06 Inbox and recurrence, Q7-01 rich record storage and Q8-02 production history require separate decisions. Advanced renderers, editable Word output and external integrations remain outside acceptance. No new permissions or schema.

Revert Q9 alone to remove the new test and evidence checks. No app migration or user content rollback. Preserve evidence and isolate any product repair to the responsible phase. No release sign-off until matched Apple and physical checks are recorded.

## Build 325

Step 107 stopped in the Debug simulator compile before any hosted test ran. Xcode 26.6 identified two synchronous calls to isolated methods in the photo and sketch helpers, plus a related source access warning. The enclosing renderer already had main actor isolation. Its nested functions needed explicit isolation too. The [renderer](../App/Sources/Editor/DocsExportSheet.swift) now keeps all three helpers on the main actor within the same synchronous PDF pass. Asset validation, drawing, pagination and links are unchanged.

Run [DocsScopedExportTests](../Regression/iOS/DocsScopedExportTests.swift) including testScopedPDFRendersPhotoCaptionAndSketchWithoutSiblingMedia. Require the emphasized paragraph, photo caption and sketch title in the child PDF, with no unavailable labels or sibling or grandchild content. Compare the actual pictures in preview and print on device. Require 316 hosted methods in each simulator configuration after this change. The separate Swift 6 layout delegate warning remains open. The supplied step has no checkout SHA.

## Build 326

Debug compilation advanced to VeritasRegressionTests. All eleven errors came from testThreeParagraphRangeMenuDeleteUndoAndReopen. The Q6 insertion in 0ec12b6 placed the new bracket test directly after the original @MainActor line. The original method lost isolation for RTF saving, native menu and selection, key handling, event observation and reopening. Both adjacent [workflow tests](../Regression/iOS/DocsInsertionWorkflowTests.swift) now carry their own annotation. Their bodies and assertions are unchanged.

The [portable check](../Regression/test_portable.py) caught the missing annotation before repair and checks all 40 insertion workflows. On the matching Apple build require both methods in Debug and Release, plus the scoped PDF test from Build 325. Confirm selection, Unicode offsets, links, block IDs and a single Undo after reopening. The supplied log stopped before test execution. Separate nonblocking warnings remain in the layout delegate, backdrop choices and Library draft view.

## Build 327

Step 107 stopped in the Debug app compile. Xcode flagged the final indexing call inside the editor's disappearance closure while checking the whole SwiftUI expression. The indexer accepts a VeritasDocument. Preserve the live document, existing save order and owner checks. Build 326 errors were absent, but no hosted results were produced.

The [Docs editor](../App/Sources/Editor/TextDocumentEditorView.swift) now splits the modifier chain across focus, session, document changes, content changes and table controls. Appearance, disappearance and document reset have separate functions. No extra view layers or scheduling. Removed a stray ViewBuilder from the grid geometry function. A local comparison reconstructed the original source exactly by reversing these extractions and restoring that attribute in memory.

The [mounted inspector workflow](../Regression/iOS/DocsInsertionWorkflowTests.swift) now clears the initial cache before checking the active editor's checkpoint, then retires that pane and attempts a late checkpoint. Require both roles, matching root IDs, restored search and no stale cache write. Rerun Debug and Release with all 316 hosted methods. Check Classic, mixed Split, undo after reopening, search indexing, table focus and PF-30 on a matched iPad build.
