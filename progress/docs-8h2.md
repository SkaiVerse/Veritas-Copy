# Docs 8H.2 · Keeping an insertion through reload

[Work queue](docs-8g-work.md#h2) · [Original trace and simulator instructions](docs-8h1.md) · [Permanent cases](regression-tests.md#di--docs-insertion) · [Run guide](../Regression/README.md)

## Evidence and scope

The owner supplied a Debug simulator result after 8H.1. Of 126 tests, one method produced two failures. In `testInsertShortcutUsesCapturedCaretWithoutSlash`, capture and menu were followed by endEditing, saved, menu, reload and more menu events. No prepared request or picker appeared. The missing callback also threw noCallback. The other seven hosted insertion workflows passed. The excerpt has no SHA. Preserve that distinction when comparing builds.

The shortcut opens search, which takes first responder. The old delegate forcibly serialized even an unchanged body during this handoff. That exposed a reload between capture and choice and could invalidate the live range or rich snapshot. This explains why an unchanged Doc could be rewritten. The trace does not establish which property differed or whether the earlier physical iPad failures had the same cause. The original test still drives the body keyboard route. A second test drives the actual search field.

## Behavior to preserve and verify

| Boundary | Existing behavior retained | 8H.2 change |
|---|---|---|
| +, shortcut, slash and Classic | Same catalogue, live UTF-16 caret, marked text veto and receiving pane | Flush dirty edits, release the body before mounting expanded search, resolve Return from the latest highlight. Clean focus loss does no write. |
| Choice and cancel | Existing pickers, saved Collection views and layout rules | Keep one request until completion or dismissal. Validate the source body, revision, selection, IDs and offsets. A cancelled unchanged slash request restores its menu and caret if free to regain focus. Reject late and duplicate completions. |
| Structured blocks and anchored objects | Existing template, task and anchor transforms, local links, divider encoding and native undo | Decode changed RTF and compare its plain text, block hierarchy, IDs and destination before writing. A mismatched index cannot silently mint a replacement target. Non-slash object placement keeps unchanged RTF. |
| Store and history | Existing document snapshot, undo chronology, parent save notifications, search and OCR | Use the throwing atomic store write for confirmed compound insertion. A failed write requeues the previous body because the writer cancels pending saves. Keep the query and history intact for retry. This adds synchronous write cost at confirmation, which needs measurement on large Docs. Ordinary typing stays debounced. |
| Reload and navigation | Same TextKit view, selection, shared jump route and pane scroll | Install the checked body and index before acknowledging a revision or executing a matching command. Reject obsolete view, note, revision and save generation. A missing destination after commit reports that the content was saved. |
| External content | Existing asset store, independent Library boards and audio files | Prepare payloads before publishing references. If the Doc write fails after board creation, retain the board in Library and offer reuse. A stopped recording stays attached in memory with a save warning. A started recording remains controllable. Unreferenced deduplicated files follow existing cleanup. No multi-file atomicity claim. |

## Build 273 follow-up

The supplied Debug log reports 131 tests on Xcode 26.6. Eleven of twelve insertion workflows passed, including both Insert keyboard routes. Only `testPageTwiceWithChildTypingAndReopen` failed. The two reported failures came from one method. It expected a text save and saw a queued document save and reload, followed by a teardown error. The shared wait helper did not identify which save wait timed out. The log contains no commit SHA.

DI-06 and KA-07 remain open. A native mutation can take the storage and save path without the usual pre-edit snapshot. The editor now retains the checked body through the first edit, captures the affected UTF-16 range and uses the original IDs and anchors if the normal history path did not record it. Regular snapshots, reload and history restore invalidate that retained body. When following a text history entry, the editor checks the live stack before skipping it. Toolbar availability can lag behind the coordinator. The original failure did not identify which of these paths ran.

Keep the original two-pass Page assertions including child save, separate Undo and Redo operations, native archive restore and another insertion. The first edit must record exactly one `textUndoRecorded`. The secondary-pane `testChildStorageChangeWithoutPreflightUndoesBeforePage` also requires one `firstEditRecovered` after a direct storage mutation. A timeout now points to the calling line. Compare the attachment for the first mismatch on the next Debug and Release runs. Keep the earlier device check unchanged.

## Verification and next action

Run `python3 Regression/check.py --full` on macOS with Xcode, XcodeGen and an iPad simulator. Compare Debug and optimized Release on the same commit. Use [the hosted tests](../Regression/iOS/DocsInsertionWorkflowTests.swift) and [validation cases](../Regression/iOS/DocsInsertTests.swift). Preserve the **Docs insertion lifecycle** attachment for the first failure. The following checks extend the 8H.1 suite.

- DI-02, DI-04, DI-08. Both keyboard routes must reach Table at the captured caret without a clean save or reload. Rapid arrows followed by Return must choose the last highlighted row.
- DI-03, DI-06. Cancel an unchanged sheet, invoke an obsolete callback, change the same note before TextKit updates, inject an old end-edit callback after publication and obstruct a synthetic note write. Check the query, selection, single retry, opposite pane and undo depth.
- DI-05. Reject an incompatible saved view before committing a compatible one. Creating a Collection from an empty store stays in L1.
- DI-06. Reject bad RTF, mismatched plain text, regenerated IDs and invalid targets. Check the adjacent link. Type in a child, undo typing then insertion, redo each, export and restore the native archive, mount it and insert again.

**Minimal owner check after a passing build.** In one disposable Doc, insert a titled page with /page and type in its child. Insert /3x4 on an empty line and enter a number. Close and reopen once. Check both commands disappeared and the title, text and populated grid survived. Stop at the first failure. If launch fails, track PF-30 separately. No second device run requested now.

The complete [device matrix](docs-8h1.md) remains open, including Reading, rotation, accessibility, Split View, IME, external payloads and recovery under storage pressure. Passing portable tests or syntax review cannot certify those cases. Keep I1 and later work separate.

Rollback by reverting the 8H.2 editor, picker, search and associated test changes together on the integration branch. Keep the original failing workflow and historical case notes. No migration or document conversion is required.
