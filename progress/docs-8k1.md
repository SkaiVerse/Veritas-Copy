# Docs 8K.1 · Table insertion, editing and navigation

Base `5936c08a0e7a39469c001700d914813ecc148d24` on codex/craft-tables. [Plan and clips](docs-8g-work.md#k1) · [Craft table guide](https://support.craft.do/en/write-and-edit/tables). Cover TB-01 through TB-04, TB-14 through TB-17, TB-20, TB-21, DI-04, DT-01 through DT-03 and DT-07 through DT-10, BM-12 through BM-14, KA-07 and PF-30. Leave the build 279 follow-up and DT-04 reference pick open.

## Parity before changes

| Existing capability | Preserve or change |
|---|---|
| Checked slash replacement and import, /table chooser, 1–9 dimensions, A1 focus | Keep one anchored insertion and undo, the existing custom grid and worksheet picker. Add square presets inline and a path back to writing. |
| All columns squeezed into the visible width, fixed heights, optional gutters | Keep Classic and canvas as baselines. Modern Docs use local horizontal scrolling, content-aware rows and independent address rails. Use one layout for search, placement, scrolling and selection. |
| First tap edits, range dot, sparse membership, style, clipboard and calculation | Follow V15 for tap then edit. Keep keyboard and modifier routes, provide explicit selection modes, prevent sparse paste and avoid widening when switching modes. |
| Grip movement, resize, wrap, lock, block selection and undo | Preserve existing gesture ownership and keyboard history. Expose direct block selection separately from cell tools. Keep the same live cell field while typing and styling. |

Roll back this unit together to restore 8J.2 after a native backup. Keep the WIP branch, document schema and canvas defaults unchanged.

## Reference review and ownership

- [V15](docs-8g-recordings.md#v15) 3–13s and 22–35s shows square presets, a cyan selection moving between cells, the right-hand ellipsis, keyboard and floating cell commands. [DocsInsert](../App/Sources/Editor/DocsInsert.swift) adds 2×2 through 9×9 results after Table for /ta through /table. /1x1 and rectangular dimensions use the existing parser. The [chooser](../App/Sources/Tools/TableSizeSheet.swift) accepts a Docs flag for animation and host-owned dismissal. A failed save can be retried. Canvas retains its original default.
- [V16](docs-8g-recordings.md#v16) 40–60s shows independent header toggles and a whole-table outline. [DocsTableBar](../App/Sources/Editor/DocsTableBar.swift) serves both the bottom strip and the selected cell popover. Tap the ellipsis to edit structure, add content, select cells, open Format or Insert Formula. Back returns from structure to the cell menu. Header styling never changes the address rails.
- [V18](docs-8g-recordings.md#v18) 7–13s, 24–38s and 43–62s shows wide insertion, local pan, Edit Table and vertical document movement. [DocsTableGrid](../App/Sources/Editor/DocsTableGrid.swift) uses the model’s column proportions over a scrollable width. Row heights use the installed font and available width for plain text. The top rail follows horizontal movement and the number rail follows the document. Mount visible rows plus the editing row. Search, wrapping exclusions, anchored block outlines and cell hit tests share this layout.
- [V20](docs-8g-recordings.md#v20) 4–17s shows table movement and a mixed selection. [TextDocumentEditorView](../App/Sources/Editor/TextDocumentEditorView.swift) keeps the table grip separate from cell taps and divider handles. Tap the grip for table actions. Choose Select Block in the address menu for the existing 8J.1 multi-block route. Drag the grip for placement and use Write Below for an anchored writing destination.
- The [keyboard section of Craft’s guide](https://support.craft.do/en/write-and-edit/tables) informs the modern Docs edge rules. Tab on the right appends a column and Return at the bottom appends a row. Shift+Tab and ordinary moves use the existing navigation helper. Escape exits editing to the selected cell. Classic and canvas retain the shared edge rules.

## Selection and safety

Tap once to select a resting cell, tap again to edit. Direct insertion retains first-cell focus. Select Range uses a selected singleton as anchor or starts fresh on the first tap. Tap the extent in either direction or drag across the grid. The handle also extends a rectangle. Only release commits a drag selection. A display link follows the pointer at scroll edges during a drag. Select Cells toggles exact membership. Shift extends, Command or Control toggles. Switching modes preserves the shape until the next explicit choice. Use Clear Selection or Done. Sparse Paste remains disabled with an explanation. Lock and Reading gate edits.

No new rows or columns are stored for the rails. The original table, formula source, break/wrap settings and asset identities remain authoritative. The column viewport and multiline layout are editor presentation. PDF, TSV, CSV, XLSX and backup formats are unchanged. Formula reference gestures and formula/style popup parity remain K2 and K3. Pages inside cells remain K4.

## Verification and continuation

See [handover](handover.md) for current results. [Regression guide](../Regression/README.md) · [cases](regression-tests.md) · [hosted geometry and mode tests](../Regression/iOS/DocsTableTests.swift) · [mounted insertion tests](../Regression/iOS/DocsInsertionWorkflowTests.swift).

1. In a disposable Pageless Doc cancel /table, then insert /3x4. Check the prefix is consumed once. Type, use Tab, Shift+Tab, Return, Escape, the cell ellipsis and Write Below. Repeat at the right and bottom edges. Try undo and redo, close and reopen.
2. In a narrow Split pane use a 22-column and a 28-column worksheet. Pan through Z9 and AA10. Change both headers, resize first and last dividers, add a multiline value and search. Select A1 and C3, format and clear. Verify B2 is unchanged. Select a rectangle in reverse, cancel a drag, copy and paste, move a row, undo, redo and reopen. Leave the opposite pane unchanged.

For acceptance also inspect portrait, landscape, zoom, floating and docked keyboards, dark paper, VoiceOver, locked and Reading states, Classic and canvas controls. Compare the recorded selection, popover placement, animation timing and Reduce Motion on iPad. Widths and timing are estimates. Confirm long-sheet scrolling and keyboard avoidance with actual hardware. Do not infer visual parity from portable checks.

## Build 281 · DT-09 and DI-04

Preserve both Docs rendering paths, Classic insertion, keyboard history and canvas defaults. The 8K.1 split left the view builder on the dispatcher. The extracted Classic helper has local bindings and must return its stack explicitly. The supplied Debug compile stopped at TextDocumentEditorView.swift line 4223 before hosted tests. Syntax parsing did not check opaque return inference. Add a mounted Classic /3x4 workflow alongside modern dimensions and run the full Apple suite. Revert only this follow-up if necessary, keeping DT-09 open.
