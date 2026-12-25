# 8K.2 · Formula entry on the Docs grid

## Scope and rollback

Base `188be045490e4ff1d36a62bafe6719b150a4ee18`. Follow [K2](docs-8g-work.md#k2), [V15](docs-8g-recordings.md#v15) at 106–122 s and [V19](docs-8g-recordings.md#v19) at 6–31 and 56–75 s. Preserve Classic, Reading, canvas tables, the file format and shared engine. No 8K.3 changes.

| Baseline | Modern Docs plan | Cases |
|---|---|---|
| Sheet field completion, directions and operators | Compact keyboard-aware material panel, adaptive suggestions, caret completion and direct reference picking. Keep the sheet available. | DT-04, DT-09, KA-07 |
| Each independent insertion replaces only the current text selection. An empty selection can append a second address. | Track the original UTF-16 span until manual input, caret movement or an operator. Normalize a range and toggle ordered function arguments. | DT-14, DT-15, TB-04–09 |
| Snapshot preview, import warning and table commit | Check source, graph, locale, destination, grid, lock and undo revision before Apply. Keep Cancel, copy, undo and reopen. | DT-03–05, DT-10, DT-16, TB-12–13, TB-18–21 |
| Wide grid, variable widths, visible rows and edge scroll | Reuse layout and scrolling. Reference gestures must not edit or replace cell contents, resize, or leak into another pane. | DT-11–13, PF-30 |

If needed use the separate grid, or enable Classic before opening the formula. Revert just the 8K.2 commit to restore the 8K.1 renderer with the build 281 repair. No data migration.

## What changed

The repeated address in DT-04 is consistent with two insertions into a collapsed selection. The old picker used FormulaInput.insert with only the current caret. The new [buffer](../App/Sources/Editor/DocsFormulaBuffer.swift) replays the pick against the original selection. Reversing a drag normalizes both axes. Caret or text changes retire the pick. Select Cells toggles an ordered list at a variadic argument boundary. A removed and re-added member goes last. Empty membership restores the exact text and selection.

The [formula bar](../App/Sources/Editor/DocsFormulaBar.swift) keeps a pane-local draft. The [grid](../App/Sources/Editor/DocsTableGrid.swift) uses the same visible rows, edges, column widths, local drag space and scroll marker. Drag previews update the token only. The detached calculation runs on a copy after release. Apply offers missing closing parentheses only after evaluating the candidate. Manual close takes precedence. Import replacement requires confirmation. Grid identity, lock, undo revision, draft ID and destination are checked before the normal Docs history write. Errors leave the text editable and a stale draft can still be copied. The separate grid opens on the current source and its Cancel returns to the live draft.

Absolute syntax in unselected text is preserved verbatim. The existing parser does not evaluate arbitrary Excel dollar syntax. Unsupported imports retain their original formula and cached value until explicit replacement. No new engine syntax.

## Visual comparison

- V15 at 106 s shows a floating dark material panel with four direction choices above the software keyboard. At 110–122 s the result returns to a selected cell, then the destination is cyan, a reference is purple and a subsequent address changes in green. Check the label rails, focus, operators, tint changes and return to the selected cell.
- V19 at 6–31 s changes a single reference, shows the native text menu, accepts a colon and returns a result. At 56–75 s the reverse expression is visible, deleting text reveals suggestions and the four directions, then a three-column quick-function grid. Verify text selection, suggestion navigation with arrows and Tab, backspace, close, interruption and reversal.
- Veritas adds visible Range, Cells, copy, Cancel, Apply and fallback controls. The panel is centered at the pane bottom above the docked keyboard. A destination badge, explicit selected address and dependency arrow supplement the colors. Motion uses the Docs selection transition and estimated 140–160 ms highlight and suggestion transitions with Reduce Motion. Exact timing, sizes, hardware keyboard positioning and visual fidelity remain unverified on iPad.

## Verification

1. Put 12, 14, 18, 7 and 3 in A1, B1, C1, D1 and V1. At A2 type `=SUM(`, tap A1, choose Select Range, then tap C1. Reverse from C1 to A1 by drag. Expect `=SUM(A1:C1)` and 44. Cancel mid-drag near an edge and confirm prior membership. Repeat with a manually typed close.
2. Start again with Select Cells inside SUM. Pick A1, B1, D1, V1. Expect `=SUM(A1,B1,D1,V1)` and 36. Toggle B1 off for 22 and back on for 36. Check duplicate prevention, an interior argument, emojis, quotes, operators, marked text and a caret move. Repeat the V19 average at B2 with C1 changed to 45. Expect 71/3 before display rounding.
3. Verify cancelled edits, import warning, unsupported references, cycles, fallback, locked or stale target, one undo and redo, save and reopen, copy, row insertion and sort. Repeat in both panes and single, dark and light, with zoom, floating and docked keyboards, VoiceOver, large type, Classic, Reading and canvas controls.
4. Run [DocsFormulaTests](../Regression/iOS/DocsFormulaTests.swift) and [the mounted workflow](../Regression/iOS/DocsInsertionWorkflowTests.swift) with the full suite. Compare the 500 × 22 fixture at this build and 188be04 on the same iPad using Instruments. Record frame time, allocations and latency during typing, scrolling and reverse drag. The hosted measurement covers calculation alone. Keep the separate grid until hardware comparison passes.

## Build 284

The supplied simulator run executed 182 tests. The only failure was DocsInsertionWorkflowTests.testLiveDocsFormulaReturnUndoRedoAndReopen at line 875, a shared UITextField timeout after /3x4. The log cannot distinguish the focus wait from the preview wait. The six DocsTableInspectorTests passed. Ignore simulator haptic diagnostics unrelated to that assertion.

DT-04 and DT-16 now cover committed UIKeyInput delivery as well as the existing delegate path. Intercept a standalone equals sign in an empty live Docs cell before it reaches storage. Keep paste, composition and canvas handling intact. Transfer the initial UTF-16 caret once after attachment, retry on layout only if UIKit declined focus, and read the committed field text and selection after insertText. The existing coordinator ignores duplicate change events. The mounted test checks storage and full expression and reports mount, focus and preview separately. Retain Return, undo, redo, reopen and pane isolation. No timeout increase. Revert this repair alone to compare against 29e14fe.

## Build 286

DT-04 and DT-16 remain open. Preserve DI-04 insertion, the build 284 input repair, the live preview of 44, keyboard history, RTF, pane isolation and actual disk verification. Build 286 reached Return at line 892 and recorded queued. The next line waited for saved, which only the body RTF writer emits. The same incorrect expectation was present for document Undo and Redo. The timeout and teardown error belong to one hosted test. All four DocsCellPageTests passed.

Repair only the mounted regression. For each table action require the document save callback since the action began. Flush the note's pending writes and reopen it from a fresh store before checking the full persisted table against the binding and expected cell state. Keep saved waits for real body changes. No app changes or longer timeouts. Reverting this follow-up restores the incorrect waits and leaves the build 284 input repair intact.
