# Phase R0 · Docs insertion baseline

The owner identified the Veritas side of the failed insertions as **Build 328**, commit `78321ec55842d63758b0fcc87c3efb54bfac8088` on `codex/craft-tables`. Git resolves the supplied prefix to that exact starting revision. The mapping comes from the owner. A matching build log, installed binary inspection, iPadOS version and keyboard configuration were unavailable here. Keep Build 327's type-check repair separate from this report.

This phase extends the [hosted workflows](../Regression/iOS/DocsInsertionWorkflowTests.swift) and adds [test-only measurements](../Regression/iOS/DocsInsertionProbe.swift). The [observer](../App/Sources/Editor/DocsInsertPicker.swift) is absent in normal use. No app data collection, persistent diagnostic switch, new document format or change to command ranking, editing, gestures, placement, history or board ownership. R0 is ready to run on Apple. The first failed live checkpoint and a matching post-repair run remain open.

## Evidence and scope

| Cases and audit locators | Starting evidence | Question to resolve |
|---|---|---|
| DI-04, DI-05, DI-08, CL-96 · A01–03, F04, F21 | The annotated Gallery example shows a retained query above the table and Gallery below. R5880 at 73.2 s and 77.5 s shows the Collection variant. R6104 at 11.25 s shows A1 and the table query together. | Does a point below the table resolve to the original line, does the first edit move its anchor, or is the cleaned body lost later? Inspect before leaving the editor. |
| DI-03, DI-06, AC-07 · F06, F36 | R6104 at 47.6 s and 51.4 s shows different results before and after return. | Separate creation, save, publication, load, frame and visible preview. New private Doc boards are R4. Leave existing links, test boards and normal Whiteboards alone. |
| DI-06, DS-12 · F12 | R6380 at 22.5–24.5 s shows a command and a later rule. V36 at 16.90 s shows the reference caret on a lower surface. | Compare break identity, visible continuation, next typed character and print pagination independently. |
| BM-12, BM-13, DI-08 · A04–05 | Swipe and hold failures are reported. Existing policy limits which rows and object regions qualify. | Did the recognizer receive a touch and, if so, which guard stopped it? Keep native editing, vertical scroll and existing authoring gestures. |

Earlier [8H.1](docs-8h1.md) and [8H.2](docs-8h2.md) checks include isolated pickers and prepared revision installation. They did not capture the second command at a location derived from the newly laid out table. Keep their cancellation, failed-save, late callback, child typing, mixed history and Classic cases. Prior 8P and [Q9](docs-q9.md) results remain historical. Never infer a successful live edit from an isolated picker test or a fresh disk read.

## Four mounted reproductions

All use a disposable store and an opposite-pane Doc. The observer records a synthetic operation ID after capture, an attempt number before it, route and row identities, UTF-16 ranges and lengths, marked input, responder state, anchor offsets, layout, revision and history. No text, ink, file paths or RTF bytes enter the trace. Keep run artifacts private.

1. **testR0TableThenGalleryFromMeasuredGapInEmptyBody** starts with a titled empty Doc. Type `/tabl`, choose a 3 × 3 table, require actual cell focus, send Escape and wait for the cell editor to leave. Ask UITextView for the position under the grid. Type `/ga` there, create Gallery, check order, Undo, Redo, type again and blur.
2. **testR0TableThenCollectionAmongStyledRepeatedRowsInSecondary** repeats in the right pane with a bold heading, emoji, duplicate lines and adjacent blank paragraphs. Select Collection explicitly from `/coll` even if Toggle ranks first. Preserve the heading, table and placement. The Toggle keyword `collapse` explains an early substring match. It does not explain retained text.
3. **testR0WhiteboardCancelThenCreateInDisposableStore** cancels `/white`, checks the intact query, retries, creates a synthetic board and looks for one card. The publishing callback is a temporary spy. An external publication is recorded without making it a requirement. No actual Library UI or handwritten editor is mounted.
4. **testR0BreakInRepeatedChildPageBeforeReopening** enters a second identically named page, issues `/brea`, verifies the parent by ID, records the continuation position and tests the next edit. Keep the sibling intact. Treat a caret before the bottom as an R6 lead even if serialization succeeds.

Each workflow compares the original view with its saved result before detaching the host. It separately drains pending saves, opens a new store, and mounts a second editor on the saved Doc. A remount is still in the same process. Launch after termination, restoration of the previous route and actual display remain device checks.

## Reading the evidence

Open **Docs insertion lifecycle** in the matching XCTest result. Keep failed traces. Record SHA, scheme, configuration, device, OS, viewport, appearance, keyboard, fixture and both pane roles alongside the attachment. Simulator bundle versions can be defaults. Associate each result with its checkout independently.

| Earliest difference | How to read it | Next step |
|---|---|---|
| belowGrid, nearest, query, boundary | Compare the point, caret band, pending offsets, table frame, token and table ID. Equal offsets alone do not prove wrong placement. | If typing after an object moved the query above it, investigate R2 before changing reload logic. Preserve before-object typing and same-offset siblings. |
| validated, prepared | Compare the chosen ID with ordered results. The open picker still owns an intact draft. Only the prepared target should have lost that exact token. | Split ranking from selection, token validation and cancellation. Avoid blanket slash removal. |
| candidate, persisted, published | Check decoded RTF, anchors, IDs and the live binding. An independent reader checks the explicit save before publication. The original writer is drained later. | Identify a failed save or overwrite before changing the live view. Extra reads in the fixture can affect timing. Repeat uninstrumented on device. |
| source, installed, reload, jump | Inspect prepared, decoded or plain load, any owner, revision, data or block rejection, mounted identity, live storage and index. | A clean candidate with stale TextKit is R1. Compare the next save generation before changing focus. |
| layout, frame, live, continuation | Coordinates are local to the enclosing pane. The viewport and keyboard intersection are separate. A projected object frame can exist without visible content. | Compare actual pixels before changing reveal, sizing, or rendering. Repeat at different keyboard positions. |
| nextKey, endEditing, saved, disk, remounted | Compare live text, decoded RTF, anchors and selection on blur and reopen. Undo can restore a draft deliberately. | Find the first writer or callback that diverges. Distinguish an explicit Undo from spontaneous reappearance. |

`firstSignal` captures the first diagnostic lead, including geometry or selecting a lower-ranked option. `firstMismatch` records the first checked invariant failure or missing callback. Review raw events and XCTest failures even when the summary is empty. A test can finish successfully while a visual discrepancy remains.

## Run and repeat

- On Windows run `D:/Softwares/Python/python.exe -B Regression/check.py`. The portable guard tests that each of the four workflows needs its own distinct result. It does not execute UIKit.
- On a Mac run `python3 Regression/check.py --full`, `python3 Regression/table_tests.py -c debug` and `python3 Regression/table_tests.py -c release -Xswiftc -enable-testing`. Include the complete Release package suite. Use [the single-test command](docs-8h1.md#run-the-hosted-workflows) with the desired method for isolation, then require the full 320-method inventory in each simulator configuration. Preserve PF-30 and the earlier BM-09 and IT-10 checks.
- On iPad compare a cold run and a warm repeat on disposable notes. Tap the first blank below a table with a finger. Repeat above and between adjacent objects. Compare a software keyboard, hardware Return and a tapped result. Check the same screen before dismissal, after dismissal, next key, Undo, Redo, offline relaunch and backup restore. Record real screen evidence for both orientations, dark and light, split roles and a mixed handwritten peer. The hosted test drives key input, UIKit nearest-position lookup and picker callbacks. It cannot establish touch delivery, preview visibility or animation timing.
- For selection, compare a focused row with an inactive row. Try the caret band, wrapped line, padding, object header, hold, drag cancellation, native text selection and vertical scroll. The optional observer distinguishes tap, swipe admission and rejection, release, cancellation and pickup eligibility when such inputs reach a hosted editor. No physical gestures are generated by the four tests.
- Follow [the full guide](../Regression/README.md) and [protected controls](docs-q9.md). Use the same disposable assets and backup on the comparison device. Check native Pages, normal Whiteboards, Split, Library organisation, tags and search. Preserve all 328 protected case IDs.

Rollback removes this diagnostic commit as one unit. No data migration or recovery action is required. Keep prior evidence, do not switch branches, and do not push without separate authorization.
