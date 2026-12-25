# Docs 8H.1 · Tracing a lost insertion

[Work queue](docs-8g-work.md#h1) · [Earlier device failures](docs-8g.md) · [Recording index](docs-8g-recordings.md) · [Permanent cases](regression-tests.md#di--docs-insertion) · [Run guide](../Regression/README.md)

**Follow-up** — [8H.2 evidence and repairs](docs-8h2.md) supersede the diagnostic hold below. This page describes the original baseline.

**Status** — Instrumentation and regression fixtures are in place. The failure on the affected iPad remains open. No fix, new command, editor redesign or change to another mode is included. Start from base `b11807ecbbfa4d32bb35710a52fe4340cf1cdcea` for comparison. Use the new revision for the hosted workflows.

## What can be established from source

- [The picker](../App/Sources/Editor/DocsInsertPicker.swift) offers saved Collection views. Gallery additionally filters by layout. An empty store has no eligible view. The missing Create route precedes any placement write. Track it under L1 and preserve existing placements.
- [The insertion draft](../App/Sources/Editor/DocsInsert.swift) intentionally keeps the query in the original body during selection. The cleaned text is in the target snapshot. Compare this first, then the serialized candidate in [the editor](../App/Sources/Editor/TextDocumentEditorView.swift). Checking only whether the old body contains the prefix while the sheet is open produces a false alarm.
- Page and Toggle submit a title with a child paragraph. Code and math submit content blocks. These paths use TextBlockRTF.insert and a block jump. Table and Collection use the separate anchored-object path and a caret reload for slash entry. A successful table render alone cannot establish text consumption.
- The coordinator records a changed external revision before checking whether a text command ran in that update. A simultaneous command can therefore skip that reload. `skippedReload` detects this ordering. A missing target also has other possible causes. No device evidence currently ties that ordering to the reported failure.
- End editing can force a body save. The existing revision and generation guards, prefix validation, undo grouping, editor lifetime and store debounce remain intact. Compare the live index and saved IDs before changing any guard. The earlier synthetic insertion and mount tests could not identify this boundary.

## Run the hosted workflows

Run `python3 Regression/check.py --full` on a Mac with Xcode, XcodeGen and an available iPad simulator. [The runner](../Regression/simulator.py) discovers [DocsInsertionWorkflowTests](../Regression/iOS/DocsInsertionWorkflowTests.swift) in both Debug and optimized Release. For an individual reproduction after generation, choose the simulator UDID and run the following from the root with a fresh result path.

```sh
xcodebuild test -project Veritas.xcodeproj -scheme Veritas \
  -configuration Debug -destination "platform=iOS Simulator,id=$UDID" \
  -only-testing:VeritasRegressionTests/DocsInsertionWorkflowTests/testPageTwiceWithChildTypingAndReopen \
  -parallel-testing-enabled NO -resultBundlePath "$RESULT_PATH" \
  ENABLE_TESTABILITY=YES CODE_SIGNING_ALLOWED=NO
```

Inspect the **Docs insertion lifecycle** attachment in each test result, including failures. Multiple mounts each emit a trace. The active and control notes have different synthetic IDs. Only the hosted test supplies a pane-local observer. There is no user-facing switch and no real document trace. The attachment includes metadata and equality checks. Keep failures and device captures private.

| Test method | Evidence to inspect |
|---|---|
| testPageTwiceWithChildTypingAndReopen | Type /page one character at a time. Submit the title from a real field. Flush before dismissal on the first attempt. Verify jump and child typing, read from another store instance, then mount the reopened note for the second attempt. |
| testToggleAfterResponderLossAndEarlyFlush | Insert /toggle as a single input in the secondary pane with Classic controls. Force the query through the store before accepting. Verify undo restores the query and redo restores the same section. |
| testCodeAndFormulaAtEndOfBlankDoc | Start with an empty Doc, type into the source editor, compare source, rendered title, block content, RTF and disk. |
| testTablePickerAndDirectDimensions | Compare /table and /3x4. Require one 3 by 4 grid, exact UTF-16 anchor and identical clean body. |
| testEmptyAndPopulatedCollectionPickers | Establish an empty Collection store, then seed a table and a Gallery view. Exercise compatibility filtering, current-view validation and the placement callback. Only the synthetic setup creates a Collection. |
| testStalePickerCannotPublishAfterSelectionChange | Replace selected content with /page, move selection during the sheet and reject the stale submit. |
| testLatePageCompletionAfterNoteSwitch | Change the receiving binding before completing a captured Page request. Require no write to either note from that completion. |
| testInsertShortcutUsesCapturedCaretWithoutSlash | Open Insert with Control-Command-I. Navigate to Table with arrow commands, accept and verify the token-free path. |

The host uses writable bindings, a real text view and coordinator, a presented SwiftUI picker, synthetic data and a temporary library. It sends key actions and uses shared submit handlers instead of simulating a finger on a SwiftUI button. Source drafts come from the mounted input. A single input is a replacement test, not a system pasteboard transaction. The test deliberately positions the caret on the child after verifying the current jump target. It does not certify automatic child entry or Back. Paired panes do not exercise the entire NoteEditorView shell, system focus changes, hardware or OS lifecycle.

## Find the first divergence

1. Compare `capture` with `prepared`. The source must retain the query, the prepared target must remove exactly its UTF-16 span and retain ordered IDs. A stale or cancelled submit must never reach `candidate`.
2. Check candidate plain text and decoded RTF against the fixture. Check the inserted target in the ordered block IDs. Then compare `published` and the one-step undo delta. A failure here precedes layout. `queued` means a save request, not durability.
3. Compare revision, save generation, responder, selection and IDs at `endEditing`, `saved`, `reload` and `jump`. A rejected save can be correct. A serialization failure, missing target or skipped reload needs the preceding successful checkpoint. A jump may occur before or after sheet dismissal. No sleep is used to impose an order.
4. Compare fresh `disk` results after the store barrier with the binding, live body and candidate. Check the opposite pane separately. If the candidate is correct and the binding later regresses, locate the first writer that changed it. If the binding and disk agree while the screen differs, inspect reload and the TextKit index.
5. Record revision, configuration, test name, operation ID, first mismatch, expected and actual event order, and a redacted result location in the handover. On intermittent failures retain a success with the same fixture. If the simulator passes, keep the device issue open.

## Hardware and remaining evidence

Start with PF-30 on the affected device using the [startup procedure](../Regression/README.md#docs-startup-on-device). Use disposable notes. Keep the device offline from production backups. Run DI-02 through DI-06, DI-08, BL-01 through BL-03, BM-06, AC-01, AC-03, DT-01 and DA-02 through DA-05 as applicable.

- In one Doc, then both pane roles, create a heading, duplicate paragraphs with emoji, a gap between them and a sentinel at the end. Leave another sentinel in the opposite pane. Try a blank Doc and existing RTF as controls.
- Type /page into the gap, tap Page, enter the title, tap Insert, type in its child, return and reopen twice. Compare earlier 6195 with V30. Repeat with software Return, hardware Return, actual paste, +, Classic, selected text replacement and the final line. Capture the first place where a prefix survives or a target disappears.
- Repeat for Toggle, Code, Formula, Table and both Collection choices with empty and populated stores. Test cancellation, stale selection, marked input, rotation, background and return, pane change, delayed dismissal, undo, redo and native restore. Confirm the opposite note remains unchanged.
- Record touch, keyboard, orientation, device model, OS, build, exact source revision and visible outcome. Keep PF-30 independent. Do not begin the 8H.2 repair on an unconfirmed hypothesis.

Rollback of this diagnostic slice removes the observer calls, rejoins the unchanged picker handlers and removes the new fixture as one reviewed revert. Preserve the historical failure notes and earlier tests. There is no migration or persisted format change.
