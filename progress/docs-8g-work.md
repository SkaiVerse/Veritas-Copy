# Docs implementation queue · proposed after 8F

[Start here](docs-8g.md) · [Locate a recording](docs-8g-recordings.md) · [Case definitions](regression-tests.md)

[8H.1 diagnostics and test instructions](docs-8h1.md) are available. [8H.2 repairs and evidence](docs-8h2.md) await Apple verification. [8I.1 command routing](docs-8i1.md) is implemented with Apple and device checks pending. [8I.2 text selection, gaps and chooser](docs-8i2.md) includes the build 275 search repair. Apple and device checks remain open. [8I.3 editing bars and lists](docs-8i3.md) is implemented with Apple and physical comparison pending. [8J.1 direct manipulation](docs-8j1.md) has implementation and test coverage awaiting Apple execution. [8J.2 pages, cards and toggles](docs-8j2.md) includes the build 278 repairs. Apple and iPad verification remain open. [8K.1 table insertion, editing and navigation](docs-8k1.md) awaits Apple and iPad verification. K2 and K3 are implemented. [K4 cell pages](docs-8k4.md) await Apple and iPad verification. L1 follows K4. The short keys identify planned work. Use permanent case IDs for regression reports. For each unit first reopen affected permanent IDs with evidence. Register new IDs for uncovered behavior, add executable failing tests where feasible and report the device gaps. Preserve independent passing cases. The named files below live in [Editor](../App/Sources/Editor), [DocumentModel](../Packages/VeritasKit/Sources/DocumentModel), [hosted tests](../Regression/iOS) or [package tests](../Packages/VeritasKit/Tests/VeritasKitTests) unless otherwise indicated. Recheck symbols at the current SHA.

### Visual and motion requirements for every remaining Docs unit

Copy the UI, interactions and animations from the supplied Craft recordings for each feature. Inspect the relevant clips before coding. Record the clip, time window, initial state, touch or pointer action, intermediate frames, final state, interruption and reversal. Include small controls, icons, spacing, material, tint, keyboard position and focus. Retain requested Veritas extensions and accessible alternatives. Check Reduce Motion. Document inferred timing separately from measured timing. Keep unobserved behavior open for clarification. Compare the same states on iPad before marking visual acceptance.

<a id="h1"></a>

## H1 · Reproduce before changing presentation

Reference clips [V30](docs-8g-recordings.md#v30) [V46](docs-8g-recordings.md#v46)

**Start here.** Owner of the live editor and hosted tests. DI-02–06, BL-01–03, DA-02–05, DT-01, AC-01 and AC-03. No dependency on a design decision. Keep PF-30 on a separate track.

1. Make disposable local notes in an empty library and a populated library. In Doc A enter a heading, two identical paragraphs, emoji, a blank line and a final sentinel word. Put the caret in the blank between the duplicates. In Doc B keep a different sentinel. Record both IDs, revision, pane role, UTF-16 selection, block order and current undo depth. Use a temporary store and a real writable binding. Do not log text, file paths or raw RTF from a real document.
2. Type `/page` character by character, activate the actual result, type a title, accept, type the first child, go back and reopen. Repeat twice. Test Return, touch, +, Classic, paste and a software keyboard losing first responder to a sheet. Exercise a new blank Doc, selection replacement, command at EOF, and an existing RTF note. Repeat with Toggle, Code, Formula, Table, Collection and Gallery. For the last two distinguish an unavailable creation path from a failed write.
3. Add a hosted test around the production view, coordinator and store. Instrument the real event path in test builds. If the host cannot synthesize a tap, use a UI test or device screen capture and record that limitation. [DocsInsertTests](../Regression/iOS/DocsInsertTests.swift) covers helpers. [DocsAcceptanceTests](../Regression/iOS/DocsAcceptanceTests.swift) includes synthetic transformations. Neither establishes the full keyboard → sheet → persisted result.
4. At each boundary capture a per-operation correlation ID, note/pane, revision, generation, selection, responder, command range, block IDs, target, object counts and undo delta. Compare live storage to the decoded candidate and a fresh disk read. Record only redacted differences. Run with save completion before and after dismissal, background/reopen, rotation, note change and a second editor active. Use explicit callbacks for completion.

| Inspect in order | Question that decides the next step |
|---|---|
| [DocsInsert](../App/Sources/Editor/DocsInsert.swift) detection, `DocsInsertion.check`, `prepared` and [picker](../App/Sources/Editor/DocsInsertPicker.swift) | Was there a valid selection and one accepted result? Did the prepared draft remove exactly the captured query? Check whitespace, 64 UTF-16 limit, marked input, dates and unrelated slashes. |
| [TextDocumentEditorView](../App/Sources/Editor/TextDocumentEditorView.swift) · `captureInsertion`, `chooseInsert`, `finishInsertion`, `TextBlockRTF.insert`, TextBlockTemplate and TextBlockIndex | Do resulting attributed text, decoded RTF, structure, anchors and target agree? Compare the structured path with the separate table path. Detect lost IDs, duplicated empty paragraphs and offsets that split a composed character. |
| `commitStructuredEdit`, `reloadStructuredText`, `updateUIView`, `loadInitialAttributedText` and `jump(to:)` | Did a UI pass consume the reload nonce without installing the matching candidate? Is the jump asking the previous index for a new ID? Did the focused child exist within the visible scope? |
| `textViewDidEndEditing`, pending saves, `saveGeneration`, store queue and note binding in NoteEditorView | Did an older body overwrite the published revision? Does the stored document contain the object while its text still contains the command? Does a failed operation leave an orphan? |

These are hypotheses. **Exit H1** with a failing workflow, the first observed divergence and a repeatable fixture for each distinct failure. If intermittent, attach ordering traces for a success and failure. Do not attribute everything to the same cause.

<a id="h2"></a>

## H2 · Make one insertion durable

Reference clips [V30](docs-8g-recordings.md#v30)

**After H1**, repair the proven boundaries in small commits. Same cases plus BL-05–10, BM-06, DI-07–08, DT-10 and CL-62–71. Reuse current validators and history.

- Model a single pending operation per receiving pane from capture → choose → prepare → revalidate → publish → acknowledge layout → focus. Cancel, reject stale state or report a recoverable failure before publication. Disable duplicate submit while pending. A note switch, IME composition, read-only transition, stale selection or missing target must never redirect an operation to another paragraph. Restore the prior query and selection on an unchanged cancelled slash request.
- Prepare one candidate from the latest validated rich text. Remove only the accepted token. Preserve neighboring styles, identifiers, local links and attachment offsets. A structured insert and an anchored insert must both commit matching text and metadata. Validate by decoding before publication. For external payloads use staged writes and explicit recovery per L1. No global reset, blind retry, delayed focus timer, or second writing surface.
- Publish once through the existing chronological undo path. Reject older callbacks by note, pane and generation. Only acknowledge a reload after installing its text and rebuilding the same index. Resolve selection against this revision when layout is ready. If a committed object cannot be revealed, report navigation failure separately and let the user locate it without inserting again.
- **Exit** when each H1 route has one visible result in the requested location, zero discarded adjacent characters, no literal token, correct focus and no spurious missing-paragraph message. Type more, undo typing, undo insertion to exact previous text, redo once, leave, reopen and repeat after a native archive restore. Inject stale callbacks and failed saves. Verify the other pane never changes. Keep the failing traces as regression fixtures.

<a id="i1"></a>

## I1 · Command catalogue and entry points

Reference clips [V01](docs-8g-recordings.md#v01) [V03](docs-8g-recordings.md#v03) [V09](docs-8g-recordings.md#v09) [V21](docs-8g-recordings.md#v21) [V30](docs-8g-recordings.md#v30) [V39](docs-8g-recordings.md#v39) [V47](docs-8g-recordings.md#v47) [V52](docs-8g-recordings.md#v52)

**After H2.** DI-01–08, DS-02, DA-05 and TB-01. Extend DocsInsert, DocsInsertPicker and the editor’s routing. First inventory every current TextDocSlashOption.Kind and entry point. Keep exact aliases, dimensions, disabled reasons, device capabilities and guarded recording/scan/excerpt actions. Do not bind a listed item to a no-op.

| Family | Expected result | Proof of completeness |
|---|---|---|
| Text, heading levels, lists, task, rule, focus, decoration, color and font | Modify the intended paragraph or selection in place. | Type the next line and verify continuation or exit. |
| New page, card, toggle, group and break | Create a structural target and move focus predictably. | Navigate in and back, fold or expand, persist, undo. |
| Table, custom dimensions and templates | Preview or choose then commit exactly at the insertion point. | Cancel with the original draft intact. Imported IDs are remapped where needed. |
| Collection, Gallery, Kanban and Manage | Create, place or manage local views, including from zero. | L1 must pass on an empty library. |
| Link, date, reminder, math, code, drawing and media | Route inline versus block content by the selected action. | Preserve the selected text and validate returned content before committing. |
| Existing Veritas utilities | Keep calculator, audio, linked excerpt, scan, file and template routes. | Check permissions, stop recording, failed provider and stale returns. |

Use a shared catalogue of stable action IDs, search aliases, section, context predicate, parameters, execution handler and focus result. Present a compact caret-relative menu with search, current highlight, category drill-down and Back. Fit it above or below the caret inside the active pane and visible keyboard area. Preserve query and scroll on return. Use the same actions from +, a selected block and New Cell Block with the appropriate target. Keep a typed slash literal on no match or cancellation. Test URLs, paths, unsupported multiword input, mixed case, dates, IME composition, dictation, undo, Escape, arrow navigation and Return. Do not broaden detection to ordinary prose without a dedicated test.

**Exit** via a data-driven test invoking every reachable leaf, verifying effect, target, cancellation, undo and reopening. Add real UI journeys for each distinct commit route. Record unavailable external services separately. A menu screenshot is only presentation evidence.

<a id="i2"></a>

## I2 · Text, gaps and the type chooser

Reference clips [V04](docs-8g-recordings.md#v04) [V10](docs-8g-recordings.md#v10) [V24](docs-8g-recordings.md#v24)

**After H2 and I1.** DS-01–03, BM-03–05, BL-01–02, BL-05, BL-10, DA-05. Inspect WordUndoTextView, TextDocRichTextView, TextBlockIndex and current selection delegates. Preserve one native writing surface. Before redesigning storage, capture the original UTF-16 selection and prove an attributed-text round trip across boundaries.

| First input | Owner and visible feedback | Transition to prove |
|---|---|---|
| Tap inside text, double tap a word, drag a handle | Native caret or character range and system menu. Show inline formatting above the keyboard. | Select a word, sentence, partial first and last paragraphs. Drag back past the fixed end. No reordering. |
| Double tap a real gap | Derive the boundary from visible layout fragments and adjacent block IDs in pane coordinates. | Insert into the exact gap once and start typing. A single tap, scroll, page turn or interrupted second tap cannot insert. |
| Select Block, gutter or horizontal block gesture | Show row highlight, edge circles and bottom block bar. | Extend, deselect or exit without modifying characters. Preserve native vertical scroll. |
| New Cell Block in that bar | Reserve the empty sibling below selection and open the type chooser anchored to it. | Type choices must populate this same slot. A page can enter its child editor. A table leaves no extra placeholder. Dismiss without selecting a type and keep a focused blank text block. Type on it immediately, then undo typing and insertion separately. |
| Drag grip, object handle or table divider | Lock only the appropriate manipulation. | Show one preview, release or cancel and clear all gesture ownership. No typing or unintended document drag. |

Use a visible-to-storage boundary map for folded subtrees, page scope, foreign attachments and print separators. Preserve contiguous native selection across ordinary paragraph boundaries. If a proposed edit would consume a hidden subtree or object, disclose the impact before commit and offer cancellation. Use composed-character-safe offsets and the current pane coordinate space. Do not put one editor in each paragraph. VoiceOver actions must expose Insert Below and a named type picker without requiring timed gestures.

**Exit** using the five exceptions in the restart guide. Include a drag from mid-word in paragraph one to mid-word in three, reverse drag, copy/format, cut, undo and reopen. Run the same sequence with a link, an emoji, RTL, a folded page, a floating photo and an anchored table. Keep the Doc scroll stable after chooser dismissal, rotation, background and pane switches.

<a id="i3"></a>

## I3 · Editing bars, lists and formatting

Reference clips [V02](docs-8g-recordings.md#v02) [V03](docs-8g-recordings.md#v03) [V04](docs-8g-recordings.md#v04) [V06](docs-8g-recordings.md#v06) [V24](docs-8g-recordings.md#v24) [V26](docs-8g-recordings.md#v26) [V34](docs-8g-recordings.md#v34) [V36](docs-8g-recordings.md#v36) [V39](docs-8g-recordings.md#v39)

**After I2.** DS-02, DS-05, DS-08, BM-07–08, BL-11–12 and TK-07–09. Keep [formatting](https://support.craft.do/en/write-and-edit/formatting) and [Markdown shortcuts](https://support.craft.do/en/write-and-edit/formatting/markdown-shortcuts) distinct from document-wide styles.

- With a caret, show lightweight insertion, style, indentation, separator and keyboard controls. With a character range, show emphasis, strike, code, link, highlight, formula and mention while keeping native Cut/Copy/Paste. With blocks, show Style, New Cell Block, Group or context-specific Layout/Configure, Actions, reminder when meaningful and a separated Delete. With hardware keyboard only, keep these reachable. Preserve the original target when popping nested menus.
- Separate semantic role (title, subtitle, heading, strong, body, caption, page), list kind (bullet, number, task, toggle), decoration (focus line, shaded Block), font (system, serif, mono, rounded), alignment, foreground and background. Mixed selections show mixed state. Copy Format copies compatible styling alone. Include custom colors and contrast feedback. Confirm what survives RTF and what needs optional Docs metadata before introducing fields.
- Restore the selected range after formatting. Return continues a list, an empty item exits one level, and indent/outdent updates numbering and hierarchy. Verify task and disclosure taps never replace selected text. Support slash aliases for Callout and Block. Keep dotted, regular and strong separators, patterned dividers and page breaks distinguishable. Check plain text, Markdown, HTML and RTF clipboard output against a known selection.
- **Exit** with a recording of all transitions in both keyboard modes. Change a list’s style, copy it onto different words, enter a heading and return to body, undo in chronological order and compare native reopen and formatted export.

<a id="j1"></a>

## J1 · Direct manipulation in the document

Reference clips [V05](docs-8g-recordings.md#v05) [V06](docs-8g-recordings.md#v06) [V13](docs-8g-recordings.md#v13) [V20](docs-8g-recordings.md#v20) [V24](docs-8g-recordings.md#v24) [V28](docs-8g-recordings.md#v28) [V32](docs-8g-recordings.md#v32) [V36](docs-8g-recordings.md#v36)

**After I2.** BM-01–08, BL-03–06, BL-10, DT-07–08 and CL-63. Reuse TextBlockPlan, TextBlockIndex and DocsBlockOrganizer actions. Inspect `syncAnchoredObjects`, `movableTableObjectView` and the text exclusion paths. Keep the organizer as an alternative for accessible precise movement.

1. Build one ordered snapshot of visible block IDs, parents, descendants, anchors, selection and frames. Select individual rows, sweep in either direction and support disjoint selection. Normalize ancestor plus descendant once. Show a lifted count, preserve source order and allow edge scroll. Position hit tests relative to the receiving pane after zoom, scrolling, insets and page gaps.
2. Before/after uses a horizontal rule. A valid inside target highlights its container. A side target requires supported side-by-side media semantics. Do not pretend a vertical marker creates columns until storage, export, keyboard order and narrow-width behavior are specified. Reject cycles, locked or stale content and drops into hidden ranges. An invalid drop preserves the original order.
3. Recompute the destination against the sequence after removing the sources. Change order, anchors, RTF and descendants once on release. Reflow the old and new gaps and update links, outline and task projections. No document writes per gesture tick. Cancel on rotation, interruption, disappearance or lost recognizer and clear resize flags on every exit. Confirm destructive actions with a correct count.
4. **Exit** by moving five mixed blocks including image and PDF into a page, moving a table between two paragraphs, folding, duplicating and deleting the group, then undoing and reopening. Compare the exact ordered IDs, new IDs for copies, parent paths, attachment digests, references and one-step history. Confirm no gap or duplicate remains. Stage cross-note moves separately with recovery and destination validation.

<a id="j2"></a>

## J2 · Pages, cards and toggles

Reference clips [V02](docs-8g-recordings.md#v02) [V05](docs-8g-recordings.md#v05) [V06](docs-8g-recordings.md#v06) [V09](docs-8g-recordings.md#v09) [V30](docs-8g-recordings.md#v30) [V31](docs-8g-recordings.md#v31) [V32](docs-8g-recordings.md#v32) [V33](docs-8g-recordings.md#v33) [V34](docs-8g-recordings.md#v34)

**After H2 for the basic page, I3 and J1 for full parity.** BL-03–12, BM-06–08 and DI-06. Use TextBlocks, TextBlockPlan, TextBlockBrowser, TextBlockBacklinks and TextContentRenderer. [Pages](https://support.craft.do/en/write-and-edit/blocks-and-pages), [toggles](https://support.craft.do/en/write-and-edit/blocks-and-pages/toggles) and [cards](https://support.craft.do/en/write-and-edit/styling/cards) inform distinct interactions.

- V30 is the target for creation. Show the new inline page row with title and preview placeholder, let the user enter the child, focus the title and advance to the first editable paragraph. Back returns to the original scroll, updates the preview and preserves parent selection. Test an empty title without auto-creating invalid persisted nodes. Keep a cancellable draft until required fields exist. Distinguish page creation from a print break and from visiting a link.
- Give each pane its own page path with breadcrumb and outline. Collapse a toggle in place. Hide child anchors and remove their layout space, preserve content and expose accessible expansion. Group selected siblings into a page with title and children, ungroup reversibly, and preserve explicit links. Resolve a deleted path at a surviving ancestor with explanation.
- Treat card as presentation of the same page ID. Provide row/card conversion, preview carousel, small and wide variants, background and image selection, reset, Cancel and Apply. Render previews from current descendants with bounded thumbnails. Changing a card does not clone the page. A deliberate duplicate remaps internal links and preserves external targets.
- **Exit** with three nesting levels, duplicate names, a table and photo, collapse and reopen, follow a backlink, move a child and undo. Check title, excerpt, cursor, history, backlinks, outline, exports and archive restore.

<a id="k1"></a>

## K1 · Table insertion, editing and navigation

Reference clips [V15](docs-8g-recordings.md#v15) [V16](docs-8g-recordings.md#v16) [V18](docs-8g-recordings.md#v18) [V20](docs-8g-recordings.md#v20)

**After H2, I1 and J1.** TB-01–04, TB-14–17, TB-20–21, DT-01–03 and DT-07–10. Inspect DocsTableBar, DocsCellTraits, TableCellTextEditorView, TableLayout, TableOperations and the Docs host. Preserve canvas rendering defaults. Use [Craft’s table guide](https://support.craft.do/en/write-and-edit/tables) for action semantics and the recordings for iPad placement.

- Offer direct dimensions and a visual grid chooser with exact row × column feedback. Verify 1×1, 3×4, limits, cancellation and overflow. Insert at the active boundary with a writing destination below. Select the grid via the grip for move, duplicate, wrap or deletion. A content tap selects a cell. Separate cell editing, divider drag, selection, whole-block move, row/column action and pan by hit target. Dismissing one level returns to its parent state.
- Show address rails from the same column widths, row heights and viewport transform as cell hit tests. Keep coordinates readable while scrolling both axes and resizing. In a narrow pane preserve the address menu and scroll the grid locally. Test Z → AA, 9 → 10, headers on/off, zoom, first and last dividers, multi-line height changes, and keyboard occlusion. No phantom row/column in print, copy, CSV, XLSX or formulas.
- Select Range sets anchor then extent by second tap or drag, including reverse directions and edge scroll. Select Cells toggles exact coordinates including nonadjacent cells. Show current mode, count, endpoints or list and an accessible Done/Clear path. Mode changes cannot silently widen the selection. Keep keyboard modifiers and pointer routes equivalent. Refuse rectangular paste into a sparse shape with explanation. Cancel drag restores the previous selection.
- **Exit** by recording a 22-column grid and an overflowing 28-column grid. Resize, select A1 and C3, style and clear, confirm B2 unchanged, switch to a rectangle, copy, paste, move a row, undo, redo, reopen. Tab, Shift+Tab, Return and Escape, soft keyboard, hardware undo, locked tables and Reading must retain previous protections.

<a id="k2"></a>

## K2 · Formula entry on the actual table

Reference clips [V15](docs-8g-recordings.md#v15) [V19](docs-8g-recordings.md#v19)

[8K.2 implementation, fixtures and open Apple checks](docs-8k2.md). Keep the separate reference grid until the comparison passes.

**After K1.** DT-03–05, DT-10, TB-04–09, TB-12–13, TB-18–21. Compare [TableFormulaEditor](../App/Sources/Tools/TableFormulaEditor.swift), FormulaInput.insert, TableFormulaDraft, TableReferences, TableFormula and TableCalculation. Check the actual path before assigning blame. The existing insertion helper can append if no text is selected. A draft picker must remember what it inserted.

1. Keep a destination ID, source revision, original expression, current draft, UTF-16 insertion span and transient reference selection. Preserve recognizers and cell content while in reference mode. Visually distinguish destination, selection and existing dependencies with labels as well as color. Keep a compact formula bar, suggestions, result/error, Cancel and Apply visible above the keyboard. Match the real table’s scroll and widths. Keep the current separate grid as a fallback until parity is proven.
2. At `=SUM(` tap A1. Extend to C1. Replace the **same provisional span** with `A1:C1` on every update. Reversing the drag normalizes the bounds. Never append `A1A1:C1`. Moving the caret or entering an operator explicitly finishes the span. Preserve trailing tokens, nested calls, quoted strings, absolute references, imported formula guards and existing manual edits.
3. Select Cells builds one ordered, deduplicated comma-separated argument sequence in a compatible function. Tapping again removes precisely that address and its delimiter. Empty membership restores the original span. Outside an argument list require an explicit operation or offer a function choice before accepting multiple references. Do not invent a comma operator. Validate balanced parentheses with the parser before offering completion. Preview must be nonmutating. Reject stale destinations, invalid dependencies and cycles via the engine.
4. **Exit fixture** in A1, B1, C1, D1 and V1 store 12, 14, 18, 7 and 3. With A2 as destination require `=SUM(A1:C1)` → 44 and `=SUM(A1,B1,D1,V1)` → 36. Remove B1 → 22, add it back → 36. Check source as well as value. Test replacing an interior argument, manual close, cancel, undo, redo, save, reopen, row insert, copy, sort and error recovery. Profile a large table against the current build before replacing its interaction path.

<a id="k3"></a>

## K3 · Table popovers, styles and operations

Reference clips [V16](docs-8g-recordings.md#v16) [V18](docs-8g-recordings.md#v18)

[8K.3 implementation, recording observations and verification](docs-8k3.md). Retain device checks for layout and transitions.

**After K1.** DT-01–10, TB-02–04, TB-08–21 and CL-72–77. Preserve DocsDraftDismissal, existing calculation actions and TableNumberFormat. Follow V15–19 and the prior 6613 and 6737 clips.

- Anchor the popover to the visible selection. Put Edit Table, Select Range, Select Cells and Format at the top with clear state. Below, offer Add Content, Insert Formula, clipboard actions, Sort, Header, Reset Column Size, Clear Cell Style and Clear Contents. Keep destructive actions visually and semantically distinct. On narrow panes use an in-place submenu with Back. Preserve the source cell on dismissal and never cover the current formula entry.
- Edit Table operates on row or column insertion, move, delete and dimensions. Show the affected axis and count. Test first, middle, last and sole row/column, locked grids and invalidating references. Keep current calculation, source versus value, conversion to Collection, imported workbook safeguards and structural formula rewriting.
- Separate cell text traits, font, alignment, plain/number/percent/currency, text and fill from table banding, borders and authored headers. Show current and mixed values. Preview only the captured grid and members, including empty coordinates. Revalidate before Apply. Cancel restores the prior appearance. Keep cell typing and style operations in chronological undo without recreating the editor.
- **Exit** by switching between tables while a draft is open, applying percentages to sparse cells, clearing style alone, applying custom banding on dark paper and toggling headers. Compare raw values, formula results, exported appearance and accessible announcements.

<a id="k4"></a>

## K4 · Pages in ordinary table cells

[Implementation, decisions and outstanding device checks](docs-8k4.md) · DT-20 through DT-23.

Reference clips [V15](docs-8g-recordings.md#v15) [V17](docs-8g-recordings.md#v17)

**After J2 and K1–K3.** V15 and V17. BL-05–10, TB-03, TB-08–13, DT-01 and DT-07. New persistence and recovery cases required. This is separate from both New Cell Block and a Collection record.

1. Use the owner’s copy policy. First document ownership and data representation. Investigate a Docs-only stable association between table, cell and page ID. A coordinate alone breaks on sorting and structural moves. Never store an executable formula as a page title or force a shared canvas renderer to understand new content. Require an explicit conflict rule for replacing an occupied cell.
2. Add Content → Page creates a child with title, preview and outline entry. Open in the receiving pane. Back returns to the same cell and viewport. Verify long titles, blank page, movement, sorting, deletion, clear, copy, cut, duplicate, search, links, native backup and export. Keep page contents recoverable when removing the last visible reference.
3. **Copy and Paste create an independent child page** with fresh page and descendant IDs, remapped internal links and independent editable state. Keep external targets and deduplicated immutable assets. **Link to Page** explicitly references the original. Cut and move preserve identity. Edit the copy’s title and body, undo, reopen and prove the original stayed unchanged. Edit a linked target and verify both views update. Remove the link without deleting its target. Confirm how formulas handle a page cell and the lossy export fallback before any writer ships. Legacy data and non-Docs tables must be unchanged.

<a id="l1"></a>

## L1 · Create or place a Collection from Docs

[8L.1 implementation, recovery, verification and rollback](docs-8l1.md) · CL-96 through CL-98. Apple execution and device comparison remain open.

Reference clips [V21](docs-8g-recordings.md#v21) [V22](docs-8g-recordings.md#v22) [V28](docs-8g-recordings.md#v28) [V52](docs-8g-recordings.md#v52)

**After H2 and I1.** DI-05, DT-08, CL-01–09, CL-16–24, CL-39–43, CL-62–71 and CL-94. Trace DocsInsertPicker’s savedViews path, CollectionPlacementSheet, CollectionPreviewView, CollectionStore, CollectionEditing and CollectionPlacement. Compare [Craft on iOS](https://support.craft.do/en/organize-and-find/collections/ios-guide).

- From /collection, /gallery, /kanban, + or a block slot offer **Create new** and **Use existing**. Preselect the requested layout. The empty state always supports creation. A missing saved view, loading error or damaged store has separate retry and recovery UI. Do not silently create a duplicate when lookup fails.
- Let the user name a new local Collection and set the minimum fields needed for a usable first row, gallery item or board column. Show the live placement at the exact captured boundary. For existing data choose the Collection and compatible view. Store stable IDs. A duplicate placement and an independent copy are different operations.
- Validate note revision and staged Collection independently. Record a recoverable relationship between creation and placement. If publication fails, retry linking the same ID. Only clean up a newly staged, unchanged, unreferenced payload. Never delete shared records when undoing or deleting a placement. Where the store cannot guarantee atomic cross-file writes, require an interruption test and recovery path before enabling creation.
- **Exit** on an empty library for each layout. Create, edit first item, open its detail, return to the same scroll, leave and reopen. Link the same view in a second Doc, change the shared record and observe both. Remove one placement, restore, invalidate its target, relink and repeat with an injected failure between writes. Verify no unintended duplicate or lost data.

<a id="l2"></a>

## L2 · Record pages and fields

[8L.2 record page implementation, storage, checks and rollback](docs-8l2.md) · CL-99 through CL-101. Apple execution and device comparison remain open.

Reference clips [V22](docs-8g-recordings.md#v22) [V25](docs-8g-recordings.md#v25) [V26](docs-8g-recordings.md#v26) [V42](docs-8g-recordings.md#v42)

**After L1 and J2.** CL-01–20, CL-39, CL-46–54, CL-78–90 and IT-03–06. Inspect [CollectionModel](../Packages/VeritasKit/Sources/DocumentModel/CollectionModel.swift), CollectionRelations, CollectionEditing, CollectionSearch and LibraryCollectionBackup. Use [Collection terminology](https://support.craft.do/en/organize-and-find/collections).

- The existing model has eight field kinds and optional record page text. Reuse text, number, date, checkbox, URL, single choice, multiple choice and relation. Open the same row as a page from a title cell, board or gallery card. Display title, editable properties, Add Field, cover and page content. Close back to the selected item even if filtered or moved, explaining when hidden.
- V22 also shows email, phone, block link, icon selection, colored options, and direction settings for relations. First prove which can use existing fields with optional presentation metadata. Preserve phone formatting and leading zeros. Never turn contact identifiers into floating-point numbers. Resolve block links by stable identity and provide a missing-target state. Test cyclic and self-relations and deletion of a field used in another view.
- Before writing richer bodies, covers, reciprocal links or new field kinds, specify compatibility, identity, authoritative storage and round-trip rules. A shared record cannot silently gain data available only in one placement or lose it after a Library edit. If shared readers would need behavioral changes, stop that feature for a scope decision. Keep the existing shared schema functional. Include archive, cleanup, search, external record edits and interrupted-write fixtures.
- **Exit** with a row containing every supported property, two fields with similar names, multiple selections, a record cover, an unresolved target and a cancelled field edit. Open the same row from each layout and a second placement. Check one saved record, its revision, undo, trash/recovery and search result.

<a id="l3"></a>

## L3 · Inline views and summaries

[8L.3 implementation, video evidence, tests, limitations and rollback](docs-8l3.md) · CL-102 through CL-105. Apple execution and device comparison remain open. `Move Out` remains gated.

Reference clips [V21](docs-8g-recordings.md#v21) [V23](docs-8g-recordings.md#v23) [V25](docs-8g-recordings.md#v25) [V26](docs-8g-recordings.md#v26) [V27](docs-8g-recordings.md#v27) [V35](docs-8g-recordings.md#v35)

**After L1, L2 for new field types.** CL-21–50, CL-55–71, CL-82–86 and CL-91–95. Use CollectionViewConfiguration, CollectionViewEvaluator, CollectionSummary, CollectionBoard and the existing view components through a Docs-specific presentation. [View controls](https://support.craft.do/en/organize-and-find/collections/views), [Gallery](https://support.craft.do/en/organize-and-find/collections/gallery-view) and [Kanban](https://support.craft.do/en/organize-and-find/collections/kanban-view).

| Slice | Implement | Verify before handing off |
|---|---|---|
| L3a | Title, view selector, search, add, settings, full screen and return. Create, rename, duplicate, favorite, switch and delete a view separately from configuring its Collection. | Duplicating a view shares records but isolates presentation. Protect last and referenced views. Restore scroll, selected item and filters. |
| L3b | Configure visible field order, filter combinations, grouping and sort. Footer offers counts, empty and distinct values, percentages, numeric statistics, date limits and None per supported type. | Use 12, 13, 14, 15, 16 and blank. Sum 70, mean and median 14, range 4. Filter, hide and reopen. Compare grouped and ungrouped scopes. |
| L3c | Gallery item covers, visible properties, size, add, duplicate, item actions and distinct placement styling. | Replace and remove a cover, switch layouts, reorder, rotate, open from both panes and check thumbnail memory. Gate Move Out on an agreed property and relation mapping. |
| L3d | Board grouping picker, named colored lanes, order, counts, hidden and empty lanes, per-lane +, drag indicator and accessible move. | Test manual and sorted order, no value, multiple memberships, new choice, same lane, stale drop and undo. Compare record membership and preserved unrelated fields. |

Run the scale fixtures in CL-38, CL-50, CL-61 and CL-71. Preserve selection through refresh by ID. Keep placement movement separate from moving a record within a board.

<a id="m1"></a>

## M1 · Page style, layout and Focus

[8M.1 implementation, V07/V08/V31/V35/V36/V51 evidence, IPA default.css check, tests and rollback](docs-8m1.md) · DS-13, DS-14. Apple execution and device comparison remain open.

Reference clips [V07](docs-8g-recordings.md#v07) [V08](docs-8g-recordings.md#v08) [V31](docs-8g-recordings.md#v31) [V35](docs-8g-recordings.md#v35) [V36](docs-8g-recordings.md#v36) [V51](docs-8g-recordings.md#v51)

**After I3.** DS-01–08, WD-01–03, AC-10–11. Use DocsPageStyle, TextPageStyle and the existing View menu. See [styling](https://support.craft.do/en/write-and-edit/styling), [backdrops and separators](https://support.craft.do/en/write-and-edit/styling/quick-guide) and [covers](https://support.craft.do/en/write-and-edit/styling/cover-images).

- Group backdrop, cover, paper, text, font, separator and preset gallery in a compact preview panel. Support custom values, fit/crop, blur where appropriate, removal and reset. Build local original presets and search. Separate title visibility and document style from app theme, zoom, Reading, Pages print layout, Pageless and Focus preferences. Preserve legacy fonts. Test a dated Doc and nested pages before deciding inheritance.
- Preserve the active anchor on preview, Cancel, Apply, rotation, entering Focus and returning. Check light and dark contrast, Dynamic Type, restored covers after cleanup, explicit page breaks in print and a leading or trailing rule. Do not infer premium preset behavior from a locked screen.

<a id="m2"></a>

## M2 · Document sidebar, search and links

[8M.2 implementation, V08/V09/V11/V14/V33/V35 evidence, tests and rollback](docs-8m2.md) · IX-08, BL-16. Apple execution and device comparison remain open.

Reference clips [V08](docs-8g-recordings.md#v08) [V09](docs-8g-recordings.md#v09) [V10](docs-8g-recordings.md#v10) [V11](docs-8g-recordings.md#v11) [V14](docs-8g-recordings.md#v14) [V33](docs-8g-recordings.md#v33) [V35](docs-8g-recordings.md#v35)

**After J2.** DS-03, DS-05, IX-01–07, BL-07–12 and ST-01–03. Inspect TextBlockBrowser, TextBlockBacklinks and TextBlockSearch. [In-document search](https://support.craft.do/en/organize-and-find/search/in-document) and [link navigation](https://support.craft.do/en/organize-and-find/linking).

- Use a docked inspector at wide widths and a dismissible panel when narrow. Include hierarchical outline, tasks, attachments and Find. Expose document information and statistics in View. Keep current spelling, reading and presentation controls. Display only backup information the app can verify. A version list requires a real recoverable source.
- Update outline on title edit, show the ancestor path, highlight the chosen block, and reveal collapsed content temporarily. Search styled text, code, math, attachment names and supported record references. Offer hit count and next/previous. Discard stale results. Group media, files and links. Opening a preview returns to the source.
- Resolve @ suggestions, recent destinations, direct block links and grouped backlinks by note and block ID. Verify repeated headings, moved and deleted targets, restore, missing links, unsaved text, Reading, Focus and second-pane navigation. Ensure opening a result never discards an edit.

<a id="m3"></a>

## M3 · Tasks, reminders and daily notes inside Docs

[8M.3 implementation, V11/V32/V34/V48–V51 evidence, tests and rollback](docs-8m3.md) · TK-19, WD-11. Apple execution and device comparison remain open.

Reference clips [V11](docs-8g-recordings.md#v11) [V32](docs-8g-recordings.md#v32) [V34](docs-8g-recordings.md#v34) [V48](docs-8g-recordings.md#v48) [V49](docs-8g-recordings.md#v49) [V50](docs-8g-recordings.md#v50) [V51](docs-8g-recordings.md#v51)

**After I3 and M2.** TK-07–18, WD-04–10, IT-01–04 and ST-02. Reuse TextTaskEditor, TextBlockTask, TextBlockReminder and TextBlockDay. Compare [tasks](https://support.craft.do/en/plan-and-do/tasks), [schedule and deadline](https://support.craft.do/en/plan-and-do/tasks/dates-deadlines-and-reminders), [reminders](https://support.craft.do/en/plan-and-do/reminders), [daily notes](https://support.craft.do/en/plan-and-do/daily-notes) and [calendar](https://support.craft.do/en/plan-and-do/calendar).

- Add quick task entry, title editing, checkbox, details, priority, schedule, deadline, reminder and source path in the active Doc. Keep planned day distinct from due day and alert time. Link the same task from the body and inspector. Preserve current indexing. Test completion, rescheduling, removal and undo during another pane’s stale edit.
- Provide previous, today, next and date picker for a dated Doc plus Move to Daily Note and create from template. Use local calendar identity and the existing conflict policy. Test boundary dates, daylight-saving changes, midnight, a trashed day, denied alerts, unavailable LiveContainer notifications and a reopened alert with a missing target. Keep the task saved when notifications are unavailable.
- V48–50 also show external lists, pinning, batch actions and an embedded desktop tutorial. Record these as interoperability checks for Docs changes, with no new global Calendar, Tasks or Library UI.

<a id="m4"></a>

## M4 · Media, files, rich links and markup

[8M.4 implementation, V12/V13/V37/V38/V44/V45/V47 evidence, tests and rollback](docs-8m4.md) · DS-15, DI-12. Apple execution and device comparison remain open.

Reference clips [V12](docs-8g-recordings.md#v12) [V13](docs-8g-recordings.md#v13) [V37](docs-8g-recordings.md#v37) [V38](docs-8g-recordings.md#v38) [V42](docs-8g-recordings.md#v42) [V44](docs-8g-recordings.md#v44) [V45](docs-8g-recordings.md#v45) [V47](docs-8g-recordings.md#v47)

**After H2 and J1.** DI-03, DI-07, DS-06, BL-05, DT-07, IT-03–06. Inspect the existing image and file routes, VeritasLibraryStore and [PDFAndExportManager](../App/Sources/DocumentIO/PDFAndExportManager.swift). [Media](https://support.craft.do/en/write-and-edit/media) and [files and links](https://support.craft.do/en/write-and-edit/files-and-links).

1. Capture the insertion slot before Photos, Camera, Files, Scan, Live Text or paste. Restore on denial, dismissal, provider failure, excessive size or stale return. Distinguish attaching a file, importing contents and setting a cover. Show type, name and size, inline preview or card and open with return.
2. Keep original assets immutable. Use the shared deduplicating importer for new persisted assets, bounded previews and existing 2048-pixel preparation for image imports. Preserve orientation and fit/fill transforms. Store markup independently where supported, in image coordinates. Verify annotation positions after resize, crop, duplicate, export, undo, cleanup and backup restore. Do not modify the PDF reader or global drawing tools.
3. Allow plain URL, compact, regular and card states. Keep the original link usable offline. Test explicit reload failure, missing preview, ambiguous clipboard, malformed URL, metadata arriving after deletion and duplicate cards. Remote stock search and automatic link fetching are separate privacy decisions.

<a id="m5"></a>

## M5 · Selection and page export

[8M.5 implementation, V28/V29/V43 evidence, tests and rollback](docs-8m5.md) · IT-07. Apple execution and device comparison remain open.

Reference clips [V28](docs-8g-recordings.md#v28) [V29](docs-8g-recordings.md#v29) [V43](docs-8g-recordings.md#v43)

**After J2, K3, L3 and M4 for final integration.** IT-03–06, CL-82–90, AC-05, AC-11, DS-07, TB-12–13 and ST-05. Inspect PDFAndExportManager, CollectionExportRenderer and CollectionExport. Stage one output type per commit.

- Select scope first (selected blocks, page, subtree or whole Doc), then format, cover/title, style, size and orientation where relevant. Show a preview of the actual output. Preserve native editable backups, current PDF, RTF, Markdown and Collection exports. Inventory missing image, print, Word, HTML and Markdown options individually. A Word attachment reader does not establish a Word writer.
- Use a fixture with a private unselected sibling, nested page, wide grid, hidden field, filtered view, file, annotation and broken link. Open output in an independent reader. Check text, order, pagination, legibility, references, omitted-data disclosure and absence of private neighbors. Keep ordinary share separate from explicit inclusion of Collection previews. Cancel must not write or share. Treat public links, collaboration and publishing as outside this delivery.

<a id="m6"></a>

## M6 · Source blocks, native drawing and templates

[8M.6 implementation, V40/V41/V46/V47/V52 evidence, Mermaid gate, tests and rollback](docs-8m6.md) · AC-13, TK-20. M6d Mermaid remains gated pending populated example. Apple execution and device comparison remain open.

Reference clips [V40](docs-8g-recordings.md#v40) [V41](docs-8g-recordings.md#v41) [V46](docs-8g-recordings.md#v46) [V47](docs-8g-recordings.md#v47) [V52](docs-8g-recordings.md#v52)

**After H2 and I1.** Take each row separately. Depend on J2 for child navigation, M4 for asset handling and L1 for Collection templates. Use TextBlockContent, AdvancedTextContent, TextContentRenderer, TextBoardViews, TextContentTemplates and TextBlockTemplate.

| Unit and cases | Interaction contract | Required proof |
|---|---|---|
| M6a · AC-01–06, DI-06 | [Code](https://support.craft.do/en/write-and-edit/code) and plain snippets use line numbers, language picker, exact source, copy, cancel and commit. [Math](https://support.craft.do/en/write-and-edit/math-formulas) has inline and block contexts with preview and recoverable errors. | Reproduce prior Code and equation failures. Confirm exact source, unsupported language, invalid TeX, focus, explicit save and reopen. Never substitute a table formula for math typesetting. |
| M6b · AC-07–09, AC-12 | [Whiteboard](https://support.craft.do/en/write-and-edit/whiteboards) opens Veritas’s own unbounded board. [Sketch](https://support.craft.do/en/write-and-edit/drawings) opens a single bounded Pages-style drawing inside Docs. Keep distinct commands and explicit Done, discard and return paths. | Draw, erase, undo, save, reopen, remove reference and restore. Verify PencilKit data, no resurrection, no accidental second page, thumbnail updates and untouched shared board defaults. Add dedicated sketch cases before editing. |
| M6c · TK-01–06, WD-07–08 | [Templates](https://support.craft.do/en/write-and-edit/templates) provide searchable categories, preview and Use Template at the current slot. Distinguish fresh sample records from intentional shared references. | Insert twice with nested toggles, records, media and links. Verify independent sample identities, deliberate shared IDs, remapped internal links, no orphan assets on failure and one undo. |
| M6d · AC-01, AC-04–06 plus new cases | V47 shows an empty [Mermaid diagram](https://support.craft.do/en/write-and-edit/mermaid-diagrams). The guide describes a live preview above source and zoom. | Before implementation obtain a populated example and approve local rendering, supported syntax and export behavior. Test errors, huge input, no external loads and safe copy. |

<a id="m7"></a>

## M7 · Explicit scope decisions

[8M.7 scope decision matrix & 8N.1 retrospective audit](docs-8m7-and-8n1.md).

Reference clips [V38](docs-8g-recordings.md#v38)

V03, V08, V28, V29, V38 and V43 show service or collaboration entry points. Preserve the observed distinction between reactions, comment thread, edit/delete, resolution, share, publish and transfer. A potential **local** annotation thread needs stable block IDs, permissions, undo, export privacy, trash and restore tests. Do not implement it as network collaboration. Assistant, online image providers, secret/public sharing, external publishing, paid presets and remote history need separate product approval. Keep the local interaction plan unblocked.

<a id="n1"></a>

## N1 · Integration and physical acceptance

[8N.1 retrospective 1:1 Craft Docs parity audit, IPA default.css findings, pinned gutter fix and release gates](docs-8m7-and-8n1.md) · DS-16. Apple execution and physical iPad acceptance remain open.

Use all 52 references and the earlier failures for final review. Before sign-off revisit every already completed Docs feature. Inventory omissions in the shell, blocks, Insert and slash menus, style and formatting, tables, formulas, cards and auxiliary popups. Include every earlier phase with a visible Docs interaction. For each missing UI state or animation, copy it from the corresponding reference, add regression coverage and repeat the comparison. Track clip and time, screen, gesture, remaining difference, fix SHA and device result. The retrospective includes work predating 8J.1.

**After the relevant units.** DA-01–05, KA-01–07, ST-01–07, PF-30 and the full current catalogue. Always run the PF-30 optimized launch check first on the affected iPad before using the private repro note. Keep diagnosis separate from feature work. If it fails, stop that device run, retain private evidence and prioritize the incident.

| Journey | Expected checkpoints | Negative control |
|---|---|---|
| Type /page twice, title and enter each, add a toggle, code and equation, back twice | Each command consumed once, correct child, preview, outline, caret and persisted body | Stale sheet, Escape, marked input and a deleted target |
| Select through three paragraphs, format, drag a group, insert into a gap and use New Cell Block | Native range, one drop, exact boundary, type chooser, blank focus on dismissal | Double tap a word, drag a handle, start a vertical scroll, Reading |
| Insert a 28-column grid, choose range and individual references, edit, format and move it | AA/AB rails aligned, correct membership, 44 versus 36, uninterrupted input and reflow | Locked or imported cell, sparse paste, stale formula commit |
| Put a page in a cell, copy it and also link it | Copy edits are isolated. Linked edits follow the original. Back restores the same grid location. | Delete only the link, undo, verify other pages and anchors |
| Create a Gallery from zero, edit a record page, switch views, add a board item and move it | One record identity, local view settings, recalculated totals and preserved cover | Store conflict, provider interruption, damaged reference, removed view |
| Add media, annotate, create a board and sketch, link, schedule a task, apply theme and template, export | Source and output agree, private neighbors absent, task date intact | Cancel, permission denial, unavailable provider, missing asset |
| Reopen, duplicate and restore disposable archives from before and after the change | Surviving IDs, independent duplicates, intended shared references and ordered undo | No accidental mutations to the other pane, existing notes or backup mirrors |

For each touched path capture before, during and after states, plus a fresh reopen. Compare screen position, first responder, selection, serialized data, file references, focus path and undo count. Test single Doc, both split roles, two Docs and mixed Doc/canvas, landscape, portrait, narrow widths, light and dark, large type, VoiceOver, Pencil, touch, pointer and both keyboards. Exercise Pageless, Pages print layout, Focus, Reading and Classic. Use non-Docs controls for the same shared operation in Pages, Single Page and Infinite Canvas. Check that PDF selection, ink, canvas tables, Library and standalone Collection interactions remain unchanged.

Preserve the 250-step and 128 MB history limits. Benchmark repeatable fixtures on the same device and build configuration. Record baseline and candidate latency distributions, peak memory, save counts, dropped frames, time to first input and cold reopen. Include ST-01’s 20,000 paragraphs, dense anchors, large grid, rapid horizontal scroll, keyboard swaps, 50,000-record stress, interruption and memory pressure. Investigate regressions before acceptance. Never mark an unmeasured result green.

**Close only with** a full-SHA evidence record, unskipped named suites, device outcomes per journey, explicit remaining deviations and owner decisions. Keep unresolved optional features identified separately. Do not advance to Phase 9 automatically.
