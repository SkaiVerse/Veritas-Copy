# Veritas Docs · Phase 8A design review

**Decision requested** — Adopt a document-first layout with one contextual action bar, direct block selection and a table inspector that keeps the grid visible. The proposal covers Text Notes only. It changes no shipping behavior. The six [table extensions](docs-8a-research.md) are independent research decisions.

[Open the 27-screen review](docs-8a.html) in a browser from the local checkout. Everything is embedded. The sample document, amounts and coastal illustration are original. The outer strip, caption, screen numbers and theme switch belong to the review. Use the menu, arrow keys or linked controls. Try the slash filter and the appearance toggle. Some controls illustrate a state only. The review does not edit files, calculate formulas, reproduce touch input or persist changes.

| Review path | What to evaluate |
|---|---|
| 01 → 03 → 22 → 23 | Tap the opening paragraph, then Style or Move. Can a writer tell when an entire block is selected and where a group will land? |
| 01 → 04 → 05 | Select Aa, then Page. Is the scope obvious before changing the appearance? |
| 06 → 07 → 08 → 24 | Filter for `/3x4`, preview dimensions, inspect the populated example, then tap the range badge. Does copying a calculation feel distinct from editing a formula? |
| 08 → 09 → 10 → 09 | Edit the **existing** D5 total, tap the preview to simulate a zero divisor, then remove it. Does the draft stay understandable? |
| 08 → 11 → 12 → 13 → 14 | Compare cell fill, whole-table appearance, value formatting and structural changes. |
| 09 → 15 → 26 | Tap the source twice to compare wide, narrow and keyboard-up layouts. Try dark paper. |
| 16–19, 25, 27 | Inspect tasks, linked records, Focus, the document menu, import conflicts and advanced content. |
| 20–21 | Evaluate future table ideas separately. |

## Evidence and boundaries

The original [Craft study](craft-text-tables-review.md#scope-and-decisions) preserved the existing UI. The owner now permits a full Docs visual redesign to reduce relearning. Keep Library, native canvas, Pages notes, Single Page, Infinite Canvas and their menus unchanged. **Pages inside a Text Note** remains a print layout. A **child page** is a nested group in that same note. Neither opens a new canvas.

| Evidence | Finding | Design consequence |
|---|---|---|
| [Craft hierarchy and grouping](https://support.craft.do/en/introduction/documents) and iOS selection tips | On iOS a sideways swipe selects blocks. Grouping acts on the selection. | Use selection circles, sweep selection and Group on the bottom bar. Offer explicit Select in the block menu. |
| [Craft styling](https://support.craft.do/en/write-and-edit/styling) | iOS exposes selected-text formatting, a block menu and page styling from More. | Preserve these entrances. Add a brush shortcut at regular widths. Put scope in each popup title. |
| [Craft slash menu](https://support.craft.do/en/introduction/slash-menu) | Available commands depend on the current selection. | Share one searchable list across +, slash and keyboard dispatch. |
| [Craft tables](https://support.craft.do/en/write-and-edit/tables) | iOS supports insertion from +, actions below selected cells and a cell menu. Formula entry uses equals and suggestions. | Keep the active grid on screen, expose ƒx, and let the user pick references directly. |
| [Craft drawing](https://support.craft.do/en/write-and-edit/drawings) | Sketch and Scribble have different outcomes. | Keep drawing attachments separate from typed cell input. |
| Local archive, Craft 3.7.3 build 2834 | Read Info.plist, English localization and the formula function registry with Python ZIP, plist and JSON readers. Relevant keys include `tipsandtricks.getting.started.multiselect.ios.desc`, `tipsandtricks.styling.block.ios.desc`, `tipsandtricks.organize.move.ios.desc`, `table.modify.selection.hint`, `table.cell.style`, `table.table.style`, `table.formula.*` and `table.header.*`. | The labels support multi-selection, page moves, separate style scopes, header switches and function help. They cannot establish geometry, visual hierarchy, gesture thresholds or runtime availability. |

The archive analysis used ordinary read-only tools. No REA server or CLI was available. No Craft executable ran. Current help pages can differ from the archived version. Direct iOS reference images could not be retrieved in this session. All dimensions, illustrations, control placement, extra affordances and error flows below are design proposals. Verify with a running iPad before claiming visual or interaction parity. No Craft resources ship in the mockup.

## Writing surface

**01, 02, 18, 19.** Keep the header quiet. Leading controls open the outline and go back. Tap an ancestor in the breadcrumb to return to its saved scroll position and caret. Collapse middle ancestors into a labelled overflow in compact panes. Trailing controls expose Undo, Redo, Find, Page Style, Export and More. Hide disabled history actions only when space is constrained, keeping them in More. Close an overlay before navigating out of a document.

| Component | Regular proposal | Compact or increased text size |
|---|---|---|
| Document | Center a 680–760 pt column, 32 pt outer insets when possible. Optional 4.6 to 1 cover with reposition, remove and alt text. Title 38–42 pt, section 24 pt, body 17–18 pt at default size. | 16–24 pt margins. Wrap titles, preserve heading hierarchy, truncate middle breadcrumbs only. Never shrink the writing surface to simulate a tablet. |
| Controls | 20–22 pt symbols in at least 44 pt targets. Use 8 pt increments, 12 pt card corners, 16–18 pt popover corners and thin semantic separators. Selected controls use accent tint plus a check, shape or label. | Increase target height with text. Move secondary controls into labelled menus in a stable order. Allow two-line rows and scroll long lists. |
| Popup | Prefer 320–368 pt beside the target if text or grid still has at least 500 pt and the target stays visible. Pin title and commit controls. Keep a single inspector per pane. | Use a pane-local sheet above the actual keyboard frame, including floating keyboards. Collapse suggestions first. Expand a dedicated grid if no usable references fit. Never cover the other pane. |
| Color | Reuse adaptive theme tokens. On white use near-black ink, quiet gray separators, blue for focus and green for results. Reserve destructive red for warnings and removal. | Re-evaluate automatic color and contrast on dark paper. Keep author colors, provide a contrast warning, use symbols for errors and outlines for ranges. Support Increase Contrast, Reduce Motion and VoiceOver. |

**Context bar.** Anchor above the safe area or keyboard, with scroll insets so the last line is reachable. While writing show + Insert, Aa, task, table, media, link, recording and More. On word selection show text actions. On block selection replace the bar with a count and block commands. Inside a table show the cell or range address and table actions. The previous bar returns after Done or Cancel. Keep a recording stop control accessible throughout. No concurrent competing toolbars.

**Text and page styling, 04–05 and 22.** Aa edits the selected run or future typing at a caret. Keep bold, italic, underline, strike, size steps, link edit/remove, custom colors, reset swatches and clear formatting. A highlight is a proposed addition. Block offers Body, H1–4, Mono, checklists, bullets, numbering, alignment, collapsible section and page. Mixed selections show Mixed until edited. Page offers title visibility, cover, background, font defaults, spacing and width. Never overwrite deliberate local formatting. Preview through a temporary style draft. Apply once, Cancel cleanly. A new per-document setting needs a compatible optional model and a tested export path. Keep existing global zoom and view preferences out of document data.

**Pages, reading and focus.** Retain Pageless, Pages, Reading, zoom 50–200% bounded by available space, outline and print boundaries. In Reading retain selection, Copy, Find, navigation and safe export. Suppress insertion, replacement, style edits, drag, task toggles and mutation shortcuts. Focus preserves the editor, current caret, undo and active recording. Escape handles composition and the innermost menu first. Exit Focus restores the prior layout.

## Direct manipulation and insertion

1. **Choose scope.** Tap to place the caret. Native text selection takes priority over block gestures on selected text. A horizontal swipe on inactive text or an explicit Select Block action enters block mode. Keep edge navigation, marked text, table drags, native selection handles, object resize and vertical scrolling out of that recognizer. A gutter handle appears on focus, hover or selection. Avoid permanent handles beside every paragraph.
2. **Select and organize, 03, 22–23.** Tap circles or sweep along the gutter. Show the count. Keep same-parent contiguous selection for structural commands. Disable unsupported combinations with a reason. Preserve Move Up/Down, indent, lift, duplicate, group as section/page, ungroup, add child, copy link and delete. A drag carries descendants and attached objects. Show a single insertion line and provide Move To without dragging. Reject drops inside the source or onto a stale revision. Cancel restores the original selection.
3. **Fold and return.** The chevron hides descendants in the active pane. A count indicates collapsed content. A child card enters the group and Back restores context. A search hit or block link reveals its ancestors. Preserve IDs, offsets, full-body export, search and undo. A fold is presentation only. The existing sheet remains a fallback until inline layout can preserve wrapping, selection, keyboard traversal and print output. Cross-note and Daily Note moves require two-document recovery, incoming-link repair and explicit history design before enabling.
4. **Insert, 06–07.** Show common actions in a horizontally scrollable + strip and an All list. The mockup shows the expanded list. Use the same entries for slash, filtering by label or alias. Preserve headings, lists, checklist, divider, table, image, link, audio, calculator and monospaced text. Add page, toggle, task, template, code snippet, equation, page break, whiteboard, Collection, Gallery and Kanban. Distinguish `/code` from `/mono`. Gallery and Kanban choose a compatible saved view. Keep arrow navigation, Return and Escape. Remove the typed prefix only on success. A dismissed picker leaves the original text and caret.
5. **Links and small controls.** Offer @ search for note or block, plus existing Add, Paste Block Link, Open, Edit, Copy and Remove. Show a broken destination with Relink and Keep text. Backlinks show source note and paragraph. Find counts include folded matches. Replace skips derived values. Preserve independent excerpt links, hardware shortcuts and the original source check when jumping across panes.

## Tables in Docs

An ordinary table stays embedded at its current size and anchor. The budget link on screen 01 jumps to a table section, illustrated enlarged in 08. Existing inline tables never silently turn into cards or Collections.

| Scope | Entry and feedback | Available actions |
|---|---|---|
| Insert · 07 | + or `/table` offers default 3×3, a 1–9 grid, labelled steppers, `/3x4` meaning three rows and four columns, and XLSX sheet selection. | Preview dimensions. Confirm once, focus the first cell. Cancel leaves no object or history. Preserve the existing importer for larger sources. |
| Ordinary cell | Tap for direct text input. Keep the caret, raw value and address visible. | Tab and Shift-Tab navigate horizontally. Enter moves down. Preserve existing end growth, Shift/Option-Enter for newline and Escape to leave. Never consume a composed character as a command. |
| Range · 08, 24 | Drag from a selection handle, Shift-select or use Select Cells. Label endpoints, custom membership and count. Tap cells in modify mode to add or remove individual members. | Quick fill, bold, alignment, Format, Calculate, Copy Values, Copy Formulas, Paste Cells and Clear Contents. Keep disjoint selection distinct from its bounding rectangle. Disable actions requiring a rectangular range when invalid. |
| Row or column · 14 | Tap a gutter number or letter. Show the full scope and count before a destructive action. | Insert on either side, move, delete one or several, reset one width, equalize all widths. Edge + appends. A divider drag redistributes only adjacent widths with one commit at lift. |
| Whole table | Leave editing, then select the table handle. Distinguish the move grip from column dividers. | Anchored or floating, Wrap, Break, In Front, placement, resize, lock, duplicate, convert and delete. Keep selection and placement separate. Retain existing lock and conversion eligibility checks. |

**Selection summary.** Present Count, Nonempty, Sum, Product, Average, Minimum, Maximum, Median and Mode. Show unavailable results distinctly from zero. Tap to copy a snapshot with brief accessible feedback and no history step. From Here requires one cell. Offer applicable Above, Below, Left and Right. Header exclusions affect corresponding directional calculations only. A sort uses evaluated unrounded values and carries whole rows, styles, identities and references together. Keep an enabled first-row header fixed. Warn that a totals row can move. Cancel if the user wants to leave it in place.

### Formula popup · 09, 10, 15, 25, 26

- **Enter.** Typing `=` into an empty cell or choosing ƒx for that cell starts a draft. Entering a formula cell opens its expression. Retapping reopens it. Existing literal equals text and external paste remain inert. For a range, offer Calculate or choose a destination explicitly. Screen 08 links to an existing D5 formula. Never silently choose the next occupied cell.
- **Compose.** Pin the address and editable source above the preview. Use monospaced type, argument hints, completion at the caret and named token chips with matching outlines. Keep the formula destination distinct from dependencies, including for color-blind users. In the example D5 holds `=SUM(D2:D4)`. The source amounts 140, 360 and 140 produce $640.00. Average is $213.33 at two decimals.
- **Pick references.** Tap a cell to insert its address. Switch between Scroll and Select Range. Offer Start here, End here and Cancel Range for keyboard and VoiceOver. The grid handles references exclusively during picking. Dragging cannot move a column, start a block swipe or edit the source cell. Preserve selection, scroll and draft through rotation. Provide the existing dedicated picker when the underlying grid is impractical.
- **Evaluate.** Show Calculating until the newest calculation for the note, pane, table revision and draft returns. Discard superseded results. Show raw source, formatted result and precise errors. Retain syntax, reference, circularity, unknown name, division, type, numeric, limit and unsupported errors. An error retains the draft. Never replace an error with an old result or zero.
- **Resolve.** Done or Return commits the current expression once through existing validation. Keep explicit error values supported by the engine. Cancel or Escape discards. Outside tap on a dirty draft asks whether to discard or keep editing. If locked, replaced or stale, disable Done and allow copying the draft before reopening. For unsupported XLSX formulas show worksheet, address, original expression, cached value and reason. Warn before replacing the source and cache. A cache is never trusted in arithmetic.

### Style and format popups · 11–13

| Tab | Fields | Guardrail |
|---|---|---|
| Cell | Scope count, text traits, alignment, text color, fill, custom swatch, Automatic and clear formatting. | Manual fill wins over header and alternating tint. Preserve formulas and contents. Only expose additional rich traits after storage and export support are confirmed. |
| Table | Separate header row and column, automatic or custom header tint, alternating bands, grid color, 1–4 pt weight in 0.25 pt increments, widths and resets. | Reset appearance leaves widths, header flags and direct cell styling. A dedicated width reset affects layout only. |
| Format | Automatic, Number, Currency or Percent. Currency search by code/name, 0–12 decimals, grouping, mixed-state warning and localized sample. | Show raw 0.875 as 87.50% in en_US with two decimals. Cancel changes nothing. Apply edits display metadata once. Sorting, references and arithmetic retain the original number. |

**Shared controls.** A check marks the active swatch. Automatic has a labelled empty state. Changes stay local while switching tabs. Always show the active target, lock status and explanation for disabled controls. Keep Clear Contents, Clear Cell Formatting, Reset Table Appearance and Delete Table visually and verbally separate. Confirm irreversible or multi-object removal with a count. A dismissal returns focus to the last valid cell. Never route a touch across the split divider.

## Other surfaces and recovery

| Screen or trigger | Behavior to preserve or introduce |
|---|---|
| 16 · Task | Tap the checkbox to complete, date chip for details. Offer separate schedule, deadline, reminder, priority and Convert to Text. Distinguish no permission, disabled alerts and saved reminders. Existing Daily Notes and Library Tasks own cross-note navigation. |
| 17 · Linked Collection | Show the saved view, a shared indicator, count and bounded preview. Open the existing record editor. Keep undo of shared records independent. Change target/view, move to caret, resize, manage offscreen instances and remove a placement. For missing, trashed or unavailable targets offer the appropriate restore, retry or relink action. Never duplicate the dataset inside a note. |
| 17, 27 · Whiteboard and images | Retain the local board ID, preview, return position, missing-target handling and Return to Text. Keep photo import, anchor, wrap, break, front, resize and delete. Moving a paragraph carries its attached objects. A resize never starts a block move. |
| 27 · Code, math and page breaks | Keep source editable, language selector, accessible Copy, preview and explicit removal. Retain the supported TeX subset and display unknown notation as source. Retain an explicit page break in PDF and a selectable divider in continuous layouts. |
| Empty or offline | Empty note offers Start typing, Template and Insert. Empty outline explains how to create headings. No matches offers Clear filter. Missing assets retain a recoverable placeholder. No online account, mandatory network or notification prompt on opening a note. |
| Overflow and export | Keep Search/Replace, actual size, theme, calculator, synchronized audio, templates, Daily Notes, imports, settings and existing share paths. Standard exports retain shared-data privacy. Preview exports identify scope before inclusion. Preserve native editable backups and explicitly describe PDF, RTF and Markdown differences. |

## Implementation boundary and verification plan

The current [editor](../App/Sources/Editor/TextDocumentEditorView.swift) hosts the toolbar, TextKit, slash list, anchors and mixed history. The [block browser](../App/Sources/Editor/TextBlockBrowser.swift) currently folds **inside the sheet only**. The proposed inline behavior requires independent layout testing. No feature from a mockup is considered implemented.

| Future slice | Keep and reuse | Verification before replacing any surface |
|---|---|---|
| 8B · Shell and page style | Existing text view, rich runs, saved offsets, selection, theme, single and split pane command routing, history and Recording | Compare legacy and new notes in Pageless, Pages, Reading and Focus. Rotate during composition, undo a typed edit after a table edit and verify the other pane stays put. |
| 8C · Blocks | [Block plan](../Packages/VeritasKit/Sources/DocumentModel/TextBlockPlan.swift), identity validation, wrapping, links, templates and outline | Fold across a table, page break and child. Jump via search, move and undo. Confirm original RTF, links, IDs and positions after reopen and export. Defer cross-note moves until recoverable. |
| 8D · Insert | Existing command dispatch and caret checks, one contextual list | Check every old command, keyboard navigation, emoji, marked text, cancellation, adjacent anchors, no mutation in Reading. Keep Ctrl-Command B/D/K/T/J for blocks, dates, backlinks, task and Focus. |
| 8E · Tables and cards | Docs-specific presentation over [selection commands](../App/Sources/Tools/TableSelectionMenu.swift), [formula editor](../App/Sources/Tools/TableFormulaEditor.swift), [format](../App/Sources/Tools/TableNumberFormatSheet.swift), [appearance](../App/Sources/Tools/TableAppearanceSheet.swift) and [cell navigation](../App/Sources/Editor/TableCellTextEditorView.swift) | Compare old and new menus capability by capability. Repeat 07–15 and 24–26 on a narrow pane, both split roles and both orientations. Test blank, sparse, locked, mixed-style and large grids, XLSX, clipboard, stale callbacks, export and restore. Canvas commands must be unchanged. |
| 8F · Acceptance | [Permanent catalogue](regression-tests.md) and [execution guide](../Regression/README.md) | Register new cases before each implementation. Run every relevant automated and physical test. Include real Pencil, keyboard, VoiceOver, large type, dark paper, offline provider recovery and release performance on dense notes. |

Baseline groups include TB-01–21, CL-01–95, BL-01–12, TK-01–18, AC-01–12, WD-01–10, IX-01–07, IT-01–06, KA-01–07, ST-01–07, UN-01–12, BK-01–12, EL-01–12 and navigation, arch, flicker and performance dependencies. Keep the first-keystroke cell snapshot, 250-step and 128 MiB limits, pane ownership and redo invalidation. No per-frame document writes, stale layout updates or silent content migrations.

**Rollback.** Keep the previous Docs presentation reachable during implementation. Put new interfaces behind a Docs-only switch until parity is recorded. Use the same command handlers, document and undo history. Disable a failing surface without resaving or converting a note. Before any schema extension, back up a mixed library and prove round trips with old fixtures. Never expose newer records to an older writer that would drop fields. This design-only milestone rolls back by reverting its documentation commit.

**Review priorities.** First decide whether the bottom bar and right inspector make the table easier to work with. Then evaluate swipe selection, page navigation and the compact keyboard path. The recommended first implementation is the 8B shell, retaining the current editor beneath it. Changes to data semantics and the research concepts require their own review.
