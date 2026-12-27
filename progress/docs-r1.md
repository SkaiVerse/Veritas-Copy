# R1 · Show the committed insertion in the open Doc

Local work on `codex/craft-tables` over R0 `c4168d1e6fe7463501023d8032bb3781ac3717b4`. Build 328 at `78321ec55842d63758b0fcc87c3efb54bfac8088` is the owner-identified failing build. Read the [original sequences and trace guide](docs-r0.md) and the [permanent DI cases](regression-tests.md). The source establishes a failure path. The first difference on the recorded iPad is still unknown.

## Evidence and repair

In R0, present the new nonce with an old body while a prepared installation is waiting. The old load path rejected the candidate, decoded the incoming RTF or plain text, then unconditionally recorded that nonce and cleared the candidate and caret. A corrected render with the same nonce could be skipped during editing. An earlier success on disk could therefore coexist with an old visible body. The R1 hosted fixture deliberately injects that ordering. It does not establish how frequently SwiftUI delivers it.

| Boundary | Existing behaviour to preserve | R1 change and observable result |
|---|---|---|
| Capture and validation | Attributed text, links, exact UTF-16 selection, original block identities and offsets | [DocsInsert](../App/Sources/Editor/DocsInsert.swift) validates the literal token. Capture requires a successful body flush. Check mount, role, page route including folds and character edit generation before accepting a delayed result. Leave an unused calculator query intact. |
| Confirmation | Explicit document save, asset deduplication and mixed text/object history | [Docs editor](../App/Sources/Editor/TextDocumentEditorView.swift) keeps the checked operation through publication. Record a single document snapshot without flushing the old draft again after persistence. Wide Page now saves the width and command removal together. Leave the existing inline text Undo path, audio salvage and board ownership policy in place. |
| Installation | Keep the existing UITextView and its text history | The pending operation checks owner, revision, RTF bytes, plain text, block metadata and object offsets before the coordinator accepts the render. Only the current view with matching live storage acknowledges it. Mismatches retain the candidate and caret. Retry showing the insertion asks the bridge to render again without replaying the picker, asset import, save or Undo. Undo or an explicit owner switch supersedes the delivery. An empty decoded body with a nonempty plain fallback uses the plain text on load. |
| Layout and focus | Separate pane coordinates, child IDs, reduce motion, native selection and input | Check the current route, view and revision before publishing layout, headings, cursor or a jump. Resolve the stored ID before consuming a jump. A table waits for its geometry and picker dismissal before A1. Use the enclosing scroll view, safe area and keyboard for minimum vertical movement. Reuse the editable continuation after a break or supply one in the transaction. Retain the existing grid's horizontal cell scrolling. |
| Files and sketches | Separate attachment menu and original asset store | Each presentation has an identity distinct from the operation. A stale result cannot turn into a standalone attachment. Both routes validate again before persistence. [Docs sketch sheet](../App/Sources/Editor/DocsSourceAndSketch.swift) keeps the drawing open after failure. Retry only with the original valid destination. |

The [picker observer](../App/Sources/Editor/DocsInsertPicker.swift) remains optional. No content logging or new persistent fields. No changes to the handwritten Pages or Whiteboard editors, Library, subject/divider/tag model, backups, shared canvas, storage code or CI. A board created through Docs still follows the existing publication policy until R4. Do not use a personal board for these checks.

## Regression procedure

Run the [execution guide](../Regression/README.md) and the original R0 controls. The [hosted suite](../Regression/iOS/DocsInsertionWorkflowTests.swift) now includes these seven R1 methods. Require individual Debug and Release results. The [portable guard](../Regression/test_portable.py) exercises result accounting only.

| Method suffix after testR1 | Cases | Required observation |
|---|---|---|
| RejectedPassCannotConsumePendingTableOrStealFirstCell | DI-04, DI-08 | Publish a table, show a stale binding, inject change and blur, reject duplicate completion, restore the candidate, then verify one install, A1, text exports, Undo, Redo, next key and disk. |
| InstallationChecksBodyAnchorsOwnerAndActiveOperation | DI-03, DI-05, DI-06 | Reject each mismatch separately, including same text with different IDs and a replaced view or operation. |
| EmptyRTFFallbackKeepsNonemptyDraftAndBlocks | DI-06 | Empty decoded RTF must not erase a populated fallback or write anything on mount. |
| BreakNextKeyAndUndoKeepTheLiteralSlash | DI-06, DS-12 | Resolve the break ID, type on the following row, undo typing then insertion. Preserve an identical literal slash elsewhere. R0 also checks the nested parent and sibling. |
| WidePageUndoesSettingAndQueryTogether | DI-06 | One Undo restores both width and draft. Redo restores the clean result. Compare plain, Markdown and rich text output. |
| DelayedMediaAndRevealRequireOriginalPaneRouteAndEdit | DI-03, DI-07, DI-08 | Reject expired attachment tickets and stale focus after a pane, mount, route, revision or text change. |
| RevealOnlyScrollsToClearTheOccludedPortion | DI-04, DI-05, DI-08 | Cover clear, partially covered, offscreen and oversized targets. Ignore a floating keyboard outside the target column. |

Keep DI-02, DI-13, DA-01, DA-03, CL-96, KA-07, AC-07 and PF-30 in the rerun. Include composition, pasted links, emoji, cancellation, failed write then retry, stale picker, legacy Classic, Reading and unchanged opposite pane. Preserve the four R0 traces. A deliberate rejection is expected only in the injected mismatch test. Use the first mismatch and operation ID to diagnose further failures.

For a short physical smoke test, use disposable notes in an iPad split with a separate handwritten peer. Repeat in both roles.

1. Insert a 3 × 3 table using `/tabl`, finish A1, tap below it, type `/ga`, choose Gallery. Before leaving, inspect the original line, both objects and keyboard clearance. Undo once, Redo and type. Repeat with `/coll` by explicitly choosing Collection and via +. Record hit position and order separately.
2. In the second of two same-named pages insert `/brea` and type a letter. Confirm it lands after the break. Cancel a file and an unused `/calc`, then retry. Inspect sketch save failure on a disposable fixture. Confirm one preview, no extra placement, export order, blur and offline reopen.
3. Repeat with an image, excerpt, recording, scan, link, task, card, toggle, code, equation and a disposable board. Verify PDF, original asset readability and backup restore separately. Switch notes or panes before completion. Check normal handwritten tools, Library counts, tags and search against the unchanged control. Preserve all 328 protected case rows.

## Status and rollback

See the [handover](handover.md) for commands and results. Source inspection and Windows checks cannot close the iPad failures. No Apple runtime trace is available yet. R2 owns same-offset placement and slash ranking, R3 owns selection, R4 owns Doc-private boards, and R6 owns page layout and printing. R1 only addresses the editing continuation for breaks. Revert the local R1 commit as a unit to return to R0. No migration or asset cleanup is required.
