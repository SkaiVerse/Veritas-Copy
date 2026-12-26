# Q5 | Capture, tasks and daily planning

Baseline b48992d8fe59909911ddabf09a052eb17d7f403b on codex/craft-tables. Read the Q4 and 8P.7 handovers. Preserve TK-01 through TK-20, WD-01 through WD-11, DI-01 through DI-12, IX-08 through IX-23, DS-15, DS-16, ST-06, BK-01, KA-05 and PF-30. Verify the protected handwriting, Library and mixed Split controls after integration.

| Baseline and risk | Q5 decision |
|---|---|
| 8P.7 Task composer targets the active child or root. Missing child could fall through to root. | Keep composer and chronology. Recheck the destination and reject missing owners. Add separate Quick Entry. |
| Calendar hides later events and silently loses failed reads. Strict Due Only and Reminder Only filters have existing tests. | Combine independent badges per day by task ID. Keep strict filters and legacy Today. Refresh changed owners and disclose failures. |
| Multiple restored Daily Notes are legal. Header, move and Add Task used the first match. | Ask for the exact note. Preserve manual template creation and explicit blank override. Browsing cannot create. |
| Dates were plain text. Calculator could consume the slash before insertion. | New modern dates carry a civil link. Keep old text. Defer consuming the calculator query until insertion. |
| Home Quick Actions live inside protected LibraryRootView. | Leave Home routing unchanged. Work only on Docs surfaces. No shared schema change. |

Rollback by reverting Q5 only. Keep captured content, ordinary task metadata and earlier note IDs. Date link labels remain readable. No migration or mandatory Inbox.

## Using Q5 in modern Docs

- In a Doc choose More or Folders, then Quick Entry. Press Command-Shift-E with the body focused. Choose text, a web link, a task or a photo. The current child page is the initial destination. Choose another Doc and page or a date. Save with Command-Return. Cancel with Escape. A failed submission keeps the draft in the open sheet. Closing it discards that draft.
- New Task from Folders and the existing Daily card retain the focused composer and child/root switch. Quick Entry can additionally choose other destinations. An open peer must be edited in its own pane. Existing closed Docs are loaded again before writing. A captured photo uses the existing bounded image preparation and deduplicated asset store.
- Calendar displays Daily, Scheduled, Due and Reminder labels for an open task on each applicable civil day. A row appears once per day. Use a row to visit its source. The old Today, Due Only and Reminder Only filters keep their original meanings. Overdue remains a deadline calculation. A Daily Note date alone does not set a deadline.
- Open Daily Notes and set the local default template. Load saved templates to select a custom one. A missing default reports an error. Choose blank explicitly or change the preference. The default is consulted only for explicit new-day creation, including Calendar, Add Task, Quick Entry and Move. Open, Today and arrow navigation never apply it to existing content.
- Use /date or /today to insert a labeled civil-day link. Tap it to browse that date, choose among restored notes or explicitly create. Older prose stays unchanged. In modern Docs /calc leaves the query in text until a result is inserted. A stale target fails validation.

## Source and ownership

[DocsPlanning](../App/Sources/Editor/DocsPlanning.swift) resolves day IDs, templates, badges and reads. [Calendar](../App/Sources/Editor/DocsCalendarView.swift) uses changed summary values, live editor snapshots, cancellation and a generation token. First load reads active saved Docs. Retry reuses successful unchanged entries, pull to refresh or foreground forces a new scan. Debug logs aggregate reads, failures and elapsed seconds only. No persistent task index. Calendar is a Docs sheet also reached from Home.

[Daily Notes](../App/Sources/Editor/DailyNoteSheet.swift) preserves manual presets, saved templates and explicit blank creation. [Task helpers](../App/Sources/Editor/DocsTasksAndDaily.swift) handle day choices and movement. TextBlockIndex already includes the separator after a middle paragraph. Removing another separator could join its neighbors or reject the move. Only the last paragraph needs a preceding separator removed.

[Quick Entry](../App/Sources/Editor/DocsQuickEntry.swift) owns the draft. [Capture](../App/Sources/Editor/DocsCapture.swift) constructs a candidate, checks the page ID, shifts downstream anchors and preserves existing RTF. [Folders](../App/Sources/Editor/DocsFolderBrowser.swift), [Split bridge](../App/Sources/Editor/DocsSplitBridge.swift) and [editor](../App/Sources/Editor/TextDocumentEditorView.swift) check pane ownership, route and edit revision. The existing external-document publisher updates summaries after a throwing save. Only active-body edits use the mounted Undo timeline. Moving writes the destination before source removal. Undo restores the source and does not erase a separately saved destination. These are separate file writes. A prepared but unreferenced photo can remain after write failure until asset cleanup.

## Scope and open items

Q5-01 and Q5-02 remain partial. The protected LibraryRootView Home Quick Actions still route New Task to Calendar, Search Notes to All Notes and Today to the first matching restored note. A failed Home lookup can still open the picker. No change to Home routing, Library storage, Subjects, global search, handwriting editors or shared task filters. The work above covers the Docs routes. Do not mark Home acceptance passed.

Q5-03 through Q5-05 require integrated Apple tests and device evidence. Verify RTF links, plain text and exports, calculator cancellation, keyboard focus, split ownership, reminder rescheduling, changed templates, active-day rollover, photo placement and large-library timing. Avoid interpreting the portable inventory as runtime coverage.

## Q5-06 proposal for owner review

No storage enablement or migration in Q5. The explicit destination chooser remains the default.

1. Offer a local opt-in Inbox backed by a chosen real Doc ID. If absent, deleted, a template, restored ambiguously or not writable, show the chooser with the draft intact. Never treat all Unfiled notes or all unscheduled tasks as Inbox. No new Library folder, automatic note creation or silent reassignment.
2. Keep an optional series on its owning task block with an independent series UUID, civil start, original time zone, interval, weekday or monthly rule and optional end. Generate bounded visible occurrences rather than checklist copies. Index an exception by series UUID and original civil occurrence, even after rescheduling. A move preserves the exception key and changes the owner reference only after a successful save. Duplication creates a new series without copied history.
3. Offer This occurrence and This and future scopes. A single reschedule overrides that occurrence. Skip suppresses just that date. Complete records a timestamp. Cancel records a distinct canceled state and removes pending alerts without increasing completed counts. Ending a series preserves history. Reopen reverses the outcome. Never infer cancellation from deletion or ordinary checkbox completion.
4. Keep one projection and one eligible local alert per occurrence. Combine matching date roles, preserve original schedule for rollover and calculate overdue from due time. Reconcile changed, skipped, completed and canceled occurrences after edits, Undo, archive restore and zone changes. Require a documented DST gap/repeated-hour policy and tests for short months, leap day and midnight before activation.
5. Before enabling storage obtain approval of ownership, exception and retention rules. Test backward decoding, older writer protection, backup/restore ID remapping, failed writes, interrupted moves, reopening and deletion of the Inbox. Keep the feature off for old notes until explicitly enabled.

## Integrated checks

Run [the guide](../Regression/README.md), [DocsPlanningTests](../Regression/iOS/DocsPlanningTests.swift), [mounted workflows](../Regression/iOS/DocsInsertionWorkflowTests.swift), DocsTasksAndDailyTests, TextBlockTaskTests and the complete Apple suite. Use disposable notes.

1. TK-21 and DI-13. In each pane use keyboard and touch capture for all four kinds. Cancel once, fail a write, retry, choose a nested page and move it while open. Verify siblings, anchors, no phantom files and source Undo. Check unused calculator dismiss, successful insert and Undo.
2. WD-12 and WD-13. Restore duplicate days and choose the second via header, link, Calendar, Add Task and Move. Cancel first. Try an unreadable note, blank override, missing default and a custom template. Reopen across DST and compare plain, RTF and visual exports. No extra note on browse.
3. TK-22. Schedule Monday, remind Tuesday and set Friday due. Combine all on one day, complete once, reopen and change the reminder. Compare Calendar, source, inspector, Tasks and Daily. Fail one read, retry and supersede an in-flight scan. Capture cold and incremental read counts and timings on a large library. Check both mixed Split directions, Reading, Classic, handwriting and the Library baseline. No repeat or cancel-state acceptance until Q5-06 is separately enabled.
