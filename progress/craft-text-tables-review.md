# Craft 3.7.3 and Veritas text notes

## Phase 8F Docs acceptance

The [acceptance review](docs-8f.md) compares the implemented surfaces on this branch with the 8A designs and lists device checks in order. Start with the [two-page launch check](../Regression/README.md#docs-startup-on-device) on a copy. In Reading the table strip identifies the table. Choose Edit before moving it.

## Phase 8E Docs tables and cards

Tap a cell to type. Its address appears at the left of the table bar. The bar stays in your pane and scrolls horizontally. Use the checkmark to return to writing. Tap the move strip to select the whole table, or drag it to move. The bottom corner resizes and the small dividers redistribute neighboring column widths.

- Tap a row number or column letter to select it. On tight grids use the address menu instead. Drag the selection handle, Shift-select or choose Select Cells to add or remove individual cells. The address menu also selects all cells. Separate addresses indicate custom membership. Paste needs a rectangle.
- Choose **ƒx** on one cell or type `=` in an empty cell. The dashed outline marks the destination. Tap addresses, drag in Select Range, or use Start Range then choose both ends. Cancel Range abandons the pick. Formula references have labeled chips. Copy source before closing a stale draft. Replacing Excel source also replaces the cache.
- **Calculate** shows a snapshot. Tap an available value to copy. From Here starts outside one cell. Sorting moves whole rows, including totals, and keeps a header row fixed.
- **Style** opens Cell, Table and Format. Change text traits, alignment and colors, headers, bands, grid, column widths or numeric display. Switch tabs freely and Apply once. Cancel drops the draft. Clear Cell Formatting leaves the contents. Reset Table Appearance keeps direct styles, headers and widths. Clear Contents keeps styling.
- **Table** offers follow text or float, wrapping, lock, duplicate, conversion and deletion. Unlock from the strip. A duplicate has independent cells. Row and column commands remove complete axes, including cells outside the selection.
- Tap a shared card to open the saved Collection. Use the ellipsis for placement controls. Retry or relink a missing target, or restore it in the Library. The note contains a reference. Board cards open the original drawing. Code and equation cards keep editable source. A dashed rule marks page breaks. Select a photo for placement, alignment, wrap and linked excerpt actions.

See [device checks](../Regression/README.md#phase-8e-docs-tables-and-cards) before relying on placement, keyboard focus or accessibility on an iPad.

## Phase 8D Docs Insert

Tap **+** in a Text Note. Swipe the quick actions horizontally or tap **All** to search by name or alias. **Control-Command-I** opens the full list from the body. The Classic toolbar uses the same choices. On a new line type **/** and keep typing to filter. Arrow keys wrap through results, Return selects and Escape closes. Clear removes the filter. Dismissing a picker keeps the original slash text.

| Try | Result |
|---|---|
| `/h1` through `/h4`, `/text`, `/mono`, `/todo`, `/bullet`, `/number`, `/hr` | Body formatting, checklist, lists or divider |
| `/code`, `/equation`, `/whiteboard`, `/pagebreak` | Editable source, embedded board or print boundary |
| `/page`, `/toggle` | Named child page or collapsible section. Use the block organizer to enter or fold it. |
| `/task`, `/template` | Task details or content template chooser |
| `/table`, `/custom`, `/xlsx` | Start at 3 × 3. Use the grid, steppers or Import Excel Table to choose a worksheet. |
| `/3x4` | Preview three rows and four columns. Select to insert once. Each dimension accepts 1 through 9. |
| `/collection`, `/gallery`, `/kanban` | Choose a saved view. Gallery and Kanban filter by layout. Manage placements through + → All. |
| `/image`, `/file`, `/scan`, `/excerpt` | Place media or a copied linked excerpt. Scan requires camera support. |
| `/link`, `/audio`, `/calc` | Link editor, recording control or calculator |

Insert works in the receiving Text Note. If the note, text, caret or anchors changed while a picker was open, retry at the intended position. Reading keeps insertion unavailable. Existing direct toolbar shortcuts and the [block organizer](#phase-8c-docs-blocks) remain available in editing mode.

## Phase 8C Docs blocks

Use **More → Select Block**, the checkmark on a wide writing bar or Control-Command-O in the body. With the keyboard dismissed, swipe horizontally across an inactive paragraph in the new layout. A focused caret has a handle when the side margin is wide enough. In Reading use **Browse Blocks**. The existing Pages & Blocks sheet and Control-Command-B remain available.

The organizer opens in the same pane. Tap another circle to extend from the first block, or sweep the circle column in either direction. Select consecutive siblings. The count shows selected roots. Pages and sections carry all descendants, including folded rows, attached cards, tables, photos and Collection placements. The × clears the selection. A heading fold based only on font size changes visibility without creating a group.

Drag the first selected handle to the blue line on another visible row. Release outside to cancel. The arrows menu offers **Move To** for a distant destination, including inside a page or section. It also offers up, down, indent into a previous group and lift to parent. Group creates pages or sections and adds children. The ellipsis menu includes Duplicate, Copy Block Link and confirmed deletion. Unlock attached tables or photos before deleting. Shared boards and Collections remain in the library. Each accepted structure change returns to the body with one undo step.

Tap a chevron to fold, a child card to enter, or Back to return. Search finds paragraph titles and attachment labels across folded pages. Pick a result to reveal it and tap the row to go to the body. Done leaves the writing view in place. Folding only affects this pane’s organizer. Writing, body Find, links and export use the complete document. No cross-note moves, insert redesign or table UI changes.

## Phase 8B Docs shell and Page Style

In a Text Note use the sidebar button for the heading outline and the title for Pages & Blocks. The header keeps navigation and adds history, Find, Page Style and Export when room permits. On narrow panes use More. View retains layouts, zoom, Daily Notes, Focus, backlinks and the outline. More → Classic toolbars restores the previous two strips across Docs. The same TextKit view, split handlers and history remain mounted.

The bottom bar follows the writing area. Choose Insert for the complete menu, Aa for type, lists, alignment, quick colors, highlight and clear formatting. Select text to expose inline shortcuts. Tap the body to leave a selected photo or table. Object controls, slash commands and the Pages & Blocks sheet keep their previous behavior. No new drag, fold, nested-page, formula or Collection editor behavior in this phase.

Open the brush or More → Page Style. Try a cover, vertical crop, description, paper, title visibility, wide pageless layout, typeface and line spacing in the draft. Cancel leaves the note unchanged. Apply records one document edit. Body defaults apply to fresh body typing, Body style and returns from headings. To adjust existing default runs, opt into Update matching body text. Custom font runs, links and attachments are protected. Legacy notes start at Tight to preserve zero extra line spacing. The editor and PDF adjust the three highlight swatches for light or dark ink. An imported fill with the same RGB bytes as a swatch may also adapt. The note name remains available in navigation when the page title is hidden. Use the separate existing Paper Background & Theme entry for other settings.

The optional textPageStyle field stores presentation independently of Library coverSpec. Editor width does not change paper dimensions in PDF. PDF includes a resolved cover and respects title visibility. RTF and Markdown honor hidden titles and omit the decorative photo. Editable archives retain the image and settings. Test using [DS device procedures](../Regression/README.md#phase-8b-docs-shell-and-page-style) before acceptance. Keep the [mockups](docs-8a.html) as design references for later phases.

## Phase 8A Docs interface proposal

See the [design and evidence](docs-8a.md), [mockups](docs-8a.html) and [six extension studies](docs-8a-research.md). The original visual constraint is superseded for Docs design only. Historical implementation notes below remain the shipping baseline for this branch.

## Phase 7E.4 Performance and regression review

Large notes now reuse the byte estimate of each immutable text undo snapshot. Trimming finishes before history is exported. The editor looks up anchored objects by ID and applies changed positions together, rejecting retired layouts. Task and outline scans avoid copying irrelevant lines. Source export appends styled spans in document order.

Keep TextKit as the layout authority. Ignore nonfinite and sub-threshold changes. Preserve the 250-step and 128 MiB limits and the newest snapshot. Test structure, navigation, queue bounds, source order, CRLF, formatting and anchors under load. The full catalogue review is in the regression guide.

## Phase 7E.3 Keyboard, accessibility and pane history

With the Text Note body active, hold Control and Command and press B for Pages & Blocks, D for Daily Notes, K for Block Backlinks, T for task details or J for Focus. Escape exits Focus after the slash menu and text composition have finished. The existing menus remain available. Reading keeps Find and navigation and blocks insert, replace and undo actions.

Route shortcuts through the receiving UITextView. Give the toolbar and block controls accessible labels. Explain break and content cards even when their title is empty. New edits clear text and document redo together. Check note ownership before a deferred table history append. Keep the first-keystroke table snapshot and chronological hardware undo.

## Phase 7E.2 Tasks, restore and export

In Library → Tasks choose On Date. Open tasks from the selected Daily Note appear alongside tasks due, scheduled or set to remind you that day. The original Today filter and reminder eligibility stay unchanged. Restore rebuilds calendar and layout flags from the accepted document.

Keep notification settings local. Do not infer a deadline from a Daily Note. Resolve legacy tasks only on an unchanged note. In explicit Collection preview exports, work in live TextKit coordinates and shift block metadata and anchored objects in the temporary export copy. Keep standard exports private.

## Phase 7E.1 Text Note discovery

Use the typed filter in Library search for code, equation source or a Daily Note date. Matching a saved source or literal paragraph opens its first current block. In a Text Note, View → Block Backlinks finds referencing paragraphs in other active Text Notes. Select one to return to its source. Missing destination paragraphs are labeled.

Continue using the local typed FTS index and page signatures. Upgrade existing structured notes during background reconciliation. Identical source terms share a row. Legacy, fuzzy or unresolved results can open without a paragraph jump. A deleted result cannot restore a document. Backlinks scan saved RTF on demand and recheck the source on selection. Require stable paragraph IDs, ignore external links and keep excerpt backlinks separate.

## Phase 7D Writing and Daily Notes

In a Text Note choose View → Focus Mode to hide toolbars, outline and inactive audio controls. Exit Focus restores the previous layout. Undo, redo and active audio controls stay accessible. Open Daily Notes from the Library sidebar or the Text Note View menu. Pick a date, use Today or jump between existing dates. Open a match or create a blank note or a copy of a content template. Reading only opens existing days.

Focus is temporary and pane-local. Keep TextKit mounted. An optional Gregorian calendar date on a regular Text Note and its summary supports offline navigation without scanning bodies. Creation inherits the current subject or the normal Library destination. Renames preserve the date. Copies are undated, trash is excluded and restored conflicts remain selectable. Creation checks active dates again before saving. Reuse 7B templates and their existing copy and asset rules.

## Phase 7C.2 Whiteboards and explicit page breaks

Insert → Whiteboard embeds a new or existing Library drawing. Open the preview and use Return to Text on the native canvas to revisit the paragraph. Manage changes the reference. Insert → Page Break reserves the next sheet in Pages and shows a removable marker in continuous layouts. Each break starts a new PDF section. Markdown and RTF keep explicit markers.

Store a local board ID. Reuse the Library thumbnail and focus an already open board. Undoing insertion keeps the drawing in the Library. Ordinary exports identify the reference and omit drawing contents. Page boundaries use block metadata. Preserve live UTF-16 positions before expanding source or dividers. A separator-only join keeps attached source on the surviving paragraph and the editor blocks a backspace joining two cards.

## Phase 7C.1 Code and equations

In a Text Note use Insert → Code Snippet or Equation. A new title paragraph owns the content. Edit the source in its card, copy it or remove the content while retaining the paragraph. Reading allows inspection and copying. Use Pages & Blocks for movement or duplication. Reuse the note as a template for independent copies.

Keep source in optional TextBlock metadata and count it in the undo budget. Resolve full-width cards below live paragraphs through TextKit. The code editor disables smart punctuation. Highlight Swift, Python, JavaScript, JSON and SQL lexically up to 65,536 UTF-16 units, with plain monospace beyond that. No execution. The offline equation parser supports groups, scripts, fractions, square roots, common Greek letters, operators and functions. Unsupported or oversized notation displays source. PDF uses styled code and rendered equations. RTF retains source and Markdown uses adaptive fences and display math.

## Phase 7B.3 Local reminders

Set Remind Me in task details. Library → Tasks → Reminders shows all open reminder dates offline. Local Alerts on This Device is optional and off by default. Allow alerts on that installation to queue the next 48 future reminders. The queue refills when Veritas becomes active, on refresh and after relevant edits. Return to the Library after tapping an alert while editing. A supported tap opens the original paragraph after checking that the reminder still matches.

Follow [Apple permission guidance](https://developer.apple.com/documentation/usernotifications/asking-permission-to-use-notifications) and [local scheduling](https://developer.apple.com/documentation/usernotifications/scheduling-a-notification-locally-from-your-app). Request alert permission only on explicit opt-in. Store the preference locally and keep dates in the note. Generic alerts omit user text. Use whole-second UTC instants, the note and block IDs and a Veritas prefix. Remove only superseded Veritas task requests. Preserve an existing host delegate. The 48-request budget is a Veritas choice. [LiveContainer compatibility](https://github.com/LiveContainer/LiveContainer/blob/main/README.md) documents Fix Local Notifications in app-specific settings and excludes remote push. Alert display and tap routing depend on the host and OS. No remote service or entitlement added.

## Phase 7B.2 Offline Tasks

Place the caret in a paragraph and choose Insert → Create or Edit Task. Add a priority, schedule, deadline and reminder independently. Toggle the existing checkbox or use Completed. Convert to Text removes the marker and task details. In Library → Tasks, search across active Text Notes, choose a status or date filter and sort. Tap the row to edit in the source or its arrow to jump. Reading allows navigation only.

The rich checklist glyph owns completion. TextBlock stores optional dates and priority. Document undo restores formatting, details and anchors together. The task list projects saved notes off the main thread, with no separate persistent copy. Legacy checklist results require unchanged content before assigning IDs. A copied block retains its visible checklist and starts without scheduling details. Template sources and trash are excluded. Today includes schedules, deadlines or reminders on the local day. Overdue means an open task past its deadline.

## Phase 7B.1 Content Templates

Use Insert → Content Templates in a Text Note. Insert Lab Report, Revision Schedule or Expense Tracker. Choose Use This Note as a Template to make an editable source available in other Text Notes. Unmark it to stop future reuse. Insertions use the start of the selection and preserve selected text. In the middle of a paragraph the rest continues after the inserted blocks.

Template sources stay in the library with ordinary backup and trash rules. Copy rich paragraphs, sections, pages, dividers, internal links and anchored objects. Give objects, table cells and blocks fresh IDs. Keep the grid order and local formula references, asset contents and shared Collection targets. Anchor floating objects at the end. Leave audio, title and paper settings in the source. Read the last saved source when inserting from another pane. Use one document undo step.

## Phase 7A.2 Pages and Blocks

In a Text Note open View → Pages & Blocks. Tap a paragraph to jump, a page to enter, Back to return or a chevron to fold a heading or section. Use the row menu for a single block or choose Select From Here and use the last sibling’s menu. Group as Page or Section adds a title. Move up or down, move into the preceding group, lift out, duplicate, add a child page or ungroup while keeping title text. Use Copy Block Link, then View → Paste Block Link or paste the URL into Add Link. Open Link resolves the target in the existing pane or switches the requesting pane after saving.

TextBlockBrowser is a structured reading and command view of the single rich body. Folds are local to the sheet. Continuous editing, search and export retain the full contents. Pages are note-local and in-app URLs use `veritas://block/<note UUID>/<block UUID>`. No external URL handler. The first copy in editing mode saves legacy identities. Reading permits copying existing IDs only. TextKit changes and undo track block order, image, table and Collection offsets together. Structural commands validate the snapshot and serialize the transformed runs before a single document undo step. Whole-line checklist replacements keep identities.

## Phase 7A.1 Text block model

TextBlockIndex maps live UTF-16 paragraph offsets to optional ordered TextBlock identities on VeritasDocument. TextBlockPlan computes movement, duplication, wrapping, nesting and ungrouping. The Foundation tests in TextBlockTests exercise changes, rich runs, identity, invalid metadata and anchored copies.

The first paragraph of a page or section is its title. Depth determines the parent in document order. No secondary file or independent child note is created. Retain links by note and paragraph ID. Preserve shared targets when copying objects. Ignore malformed hierarchy without discarding the body.

## Phase 6 architecture review

The Library owns one file per Collection. Serialized compare-and-replace protects the writer, and each successful write invalidates affected previews. Saved views hold presentation and typed calculations. Records own plain page text and directed links. Search and export derive their results from those identities. A copied note keeps shared targets, while duplicating the Collection remaps internal identities. The shared editor remains the only writer for record edits from search and placements.

- **Conversion and history.** Validate the whole grid before creating the independent Collection. Recheck the pane and table before replacing it. Failure after creation leaves a recoverable Library item. Undo of the note restores the table. Undo of the Collection affects its records independently. The history limits remain 250 steps and 128 MiB.
- **Search and performance.** CL-93 covers a 2,000-record cold and warm search with zero, small and sufficient budgets. The estimated payload budget excludes source decoding, temporary work and displayed results. Search may decode one complete file at a time. Gallery and Table use lazy rows. Text Notes still evaluate every represented view. Large exports build the complete output in memory. Real device memory and frame timing remain open.
- **Sharing and recovery.** A saved-view export omits page bodies, hidden fields and all-record summaries. Complete JSON carries one editable Collection. Related records require their original library or full backup. The hosted recovery fixture covers shared Text Note and Infinite Canvas placements. CL-87 through CL-90 complement BK-01 through BK-12 and earlier provider corruption tests.
- **Regression boundary.** Run the [device procedures](../Regression/README.md) across all note types, split roles, PencilKit, export and reading. Keep the old MOBI and stationary-grid Linux compatibility results separate from native evidence. Historical prompts below describe earlier milestones. Stop before Phase 7.

## Phase 6F.5 Stabilization and review

Search builds and checks entries together, discards projections above budget and stops at the first match beyond the page. CollectionStore publishes the new revision. The shared editor offers Reload on external changes and Retry on a failed load. Close a draft before reloading. Use Command-R for recovery and Shift-Command-E for export.

Large accessibility sizes use a single flexible Gallery column and expanding search and conversion samples. Board headers announce counts and preview controls name the placement. Keep Collection history separate from note history. No changes to document schema, ink, gesture routing or backup formats.

## Phase 6F.4 Backup compatibility

LibraryCollectionBackupMatrixTests exercise converted choices, hidden and ordered fields, all three layouts, scoped summaries and page text across folder and legacy recovery. CollectionBackupIntegrationTests now restore two notes sharing a view plus a trashed relation target through Files, ZIP and legacy containers.

Retain the existing backup formats. Verify Keep Local, Keep Newer and Overwrite against edited data, old archives without Collections, interrupted staging, hash and missing-file failures, revision invalidation, search refresh and recovery of linked identities.

## Phase 6F.3 Scoped exports

Choose Export Collection in the editor menu. Save CSV, PDF, Markdown or RTF. Saved view includes visible fields in order, every matching row once including collapsed groups, and relation counts. Complete includes hidden fields, all rows, page text and relation IDs. Complete JSON preserves typed data, settings and identities. Use full library backup for restore. CSV prefixes formula-like text with an apostrophe.

Use Export Note with Previews from Manage Collections for a PDF or, in Text Notes, Markdown or RTF. An individual placement menu includes only that placement. The full manager includes all placements. Temporary copies render bounded excerpts as canvas tables or insert them at UTF-16 offsets. Standard exports and backups keep prior privacy behavior. Missing pages block this export.

## Phase 6F.2 Collection search

Use Collections in the global Library source filter. CollectionSearchSection searches titles, fields, choice labels, typed values and page text. Open a record by ID even when a saved view filters it out. Edit through the existing page, then use Collection undo. Results show 50 at a time.

CollectionSearchIndex keeps a transient 16 MiB estimated payload cache scoped to the search session. It compares file identity, size and modification time, searches each active file once per query and refreshes after store notifications. Relation IDs stay shallow. Search the target record directly for its text. No private copy enters the note index.

## Phase 6F.1 Table conversion

Use Convert Table to Collection from a selected cell or range in either editor. TableCollectionSheet previews the whole grid using TableCollectionConversion. A stored header wins. Otherwise distinct text labels above typed data suggest a header. Override it before mapping fields. Rename columns and choose text, number, date, checkbox, URL, single choice or multiple choice. Commas split multiple choices. Labels ignore surrounding spaces and case, keeping the first spelling. Empty cells stay blank.

Keeping the original is the default. Formulas copy as inert results and errors as text, excluding unsupported caches. Formulas, grouped or connected tables and floating Text Note tables cannot be replaced. Confirmed replacement removes styling and rotation, creates an ID-only placement and uses one note undo. The independent Collection survives undo or a stale replacement.

Feature research only · Pencil-Kit-switch · Historical review at eb358b1 · Documentation first tracked on this branch in f76014e · Source rechecked at 28e530e

## Phase 6E.2 Collections in notes

Choose **Insert Collection…** beside Insert Table in a Text Note or canvas pane. Select an active Collection and its saved Table, Gallery or Kanban view. Create Collections in Library first. On a canvas, the Table button in the long-press menu also offers Insert Collection in its context menu. That path uses the pressed point. The toolbar uses the current pane’s viewport.

Tap a preview to open the shared editor on that view. Edit records there and use Collection undo for shared changes. Each successful write refreshes the affected previews. Switching views inside the editor leaves both the placement and the Library’s saved selection alone. Use **Change Collection or View** to change the link itself.

The preview shows a unique matching count and samples up to three visible fields, four Table or Gallery memberships, or the first card in each of three Kanban columns. Long strings are shortened to 80 characters. A record in several groups can appear more than once. Open the Collection for full values and configured summaries. The preview size and text settings affect how much fits.

- Tap the ellipsis to manage that instance. **Manage Collections** lists every placement in the note, including overlapping or offscreen instances. Choose Compact, Standard or Large, move, relink, or confirm **Remove from Note**. Note undo reverses placement changes without reverting shared edits.
- Pages and Single Page follow the page ID. Drag the arrow handle to reposition or cross pages. Infinite Canvas retains negative and distant coordinates. **Move to Viewport Center** also recovers a placement whose page was removed. Clear Everything clears the note’s placements with its other objects. Handwriting-only erase and lasso leave placements alone.
- Text Notes reserve the full column below the caret line. Multiple anchors stack. Put the caret elsewhere and choose **Move to Caret**. Reading mode leaves the previews visible and disables interaction.
- Missing Collections, deleted saved views, trash and unreadable files have separate messages. Restore the original and use **Retry**, relink to another view, or remove the local placement. A copied note has fresh placement IDs and the same shared targets. A single-note archive carries the links and geometry only. Keep a full library backup to transfer the records. Preview contents stay out of static exports.

These are Veritas interaction choices. See the [iPad procedures](../Regression/README.md#collections-in-notes-on-ipad) for outstanding verification.

## Phase 6E.1 Relations and summaries

The [Craft findings](#collections-are-a-different-feature) establish the operation list. Scope, blank handling and storage below are Veritas decisions.

In Library → Collections add a **Relation** field. Rename it like other fields. On a record page use **Link Record**, choose the same or another Collection and pick an existing record. Repeat for several links. Minus removes just that link. Save commits the page in one step. Cancel discards draft edits. Tap a link to inspect the related page and follow its links. Back and Done return without overwriting the original draft. Returning to an ancestor shortens the path. Deleted, trashed and unreadable targets keep their identities. Restore the original target to reconnect it.

In **View Options → Summaries** pick a field, operation and scope. Apply saves one calculation per selected field. Matching uses all records passing the filters, including collapsed groups, counted once before grouping. All uses the complete Collection. Hiding a field hides and suspends its calculation. Remove a rule to stop saving it. Results appear in a horizontal strip in Table, Gallery and Kanban.

- Every field supports record, populated, empty and unique counts and populated and empty percentages. Only missing values are blank. Explicit empty text, false and zero are present. Unique excludes blanks and compares multi-choice and relation memberships independent of order.
- Number fields add sum, mean, median, minimum, maximum and spread. Sum over no numbers is zero. Missing statistics, zero denominators and results outside finite range show a dash.
- Dates add earliest, latest and spans in elapsed Gregorian days or complete months. A month completes on the same day number. February 28 to March 27 in 2024 spans 28 days and zero complete months.
- Checkboxes add checked and unchecked counts and percentages. All percentages use every record in scope as the denominator. An absent checkbox contributes to neither numerator.

Schema 4 stores only configured rules. Results are computed on demand. Removing the last rule returns the Collection to its lowest compatible schema. These calculations do not use the spreadsheet engine.

## Phase 6D Gallery, Kanban and record pages

These are Veritas implementation choices. In Library → Collections, open the saved views menu. **New View** starts with default options. **Duplicate View** copies the current settings. Choose Table, Gallery or Kanban and save under a distinct name. Use **View Options** to change the selected layout in place. Switching between saved views keeps each view’s fields, filters, sorts and groups. Every view reads the same records.

- **Gallery** lays out cards to fit the available width. Reorder or hide properties under Fields. The first visible property supplies the heading. Cards show up to 240 characters of page text and the other visible properties. URLs appear as text and relations as counts. Previews use local data only. Tap a group header to collapse it, change filters when there are no matches or use Record to add a page.
- **Kanban** requires a single or multiple choice field. Add one with Field if needed. Choose Columns and the direction in View Options. Each choice has a column, including unused choices, with Unassigned at the end. Reset View Options keeps the board valid by selecting the first eligible field. Use the plus button in a column to prefill a new draft. Change or clear the selection on the page before saving if needed.
- Drag a card to another column or use **Move**. Both actions change the grouping property and reapply sorting and filtering. A multiple choice record appears in each assigned column and counts once overall. Moving from A to B keeps other choices and removes A even when B was already present. Moving to Unassigned asks before clearing several choices. Undo and Redo apply to the shared data. Deleting the grouping field after confirmation converts affected boards to Table. Undo restores the field, values and views.
- **Record pages** open from a Table cell or any card. The arrows and Option-Command-Left/Right visit each filtered record once in group and sort order, including collapsed groups. The editor shows hidden fields too. Imported relations remain read only. Save or Command-S commits all property edits and multiline plain text together and returns to the current view. Cancel, Escape or changing pages with a dirty draft offers a discard prompt. When there are records and no fields, Table shows cards so pages remain accessible.
- A page belongs to its record. It shares the Collection’s revision checks, history, duplication, trash and full backups. It creates no separate note or asset. A single-note share keeps only the existing reference information. Gallery, Kanban and page bodies require Collection schema 3. Keep a complete backup before upgrading. Older readers cannot open these files.

The [device procedures](../Regression/README.md#gallery-kanban-and-record-pages-on-ipad) remain open. See the [handover](handover.md) for automated results. This phase ends at the Library editor.

## Phase 6C.2 saved Table views

In Library → Collections, open a Collection and tap the current view name. New View starts with all fields and records. Duplicate View copies the current options. Give each new view a distinct name. Rename keeps the view ID. Delete View requires confirmation and is disabled for the last view. Undo while the Collection is open restores the same ID. Notes referencing a removed view keep their IDs and resolve as missing until restored. If a remembered view is unavailable, the library identifies the fallback. The last library selection is local to this installation.

Open **View Options** to customize the selected Table.

1. Add filters. Pick the field and comparison, then enter the value. Use YYYY-MM-DD for dates. Choose All or Any. Tap a condition to revise it. Done changes the draft. Apply saves all options as one undo step. Cancel discards the draft. Clear Filters keeps the other options.
2. Add sorts in priority order. Tap the direction to reverse it and use the arrows to change priority. Clear Sorting returns to stored order within groups.
3. Choose a field under Grouping or select None. Toggle the group direction. Tap a section header to collapse it. Expand All and Collapse All affect the open Table. For several choices, each group links to the same editable record.
4. Use the eye and arrow buttons under Fields. Restore Default Fields preserves filters, sorts and groups. Reset View Options clears all settings on this view. Tap any visible cell to edit the entire record. A confirmation appears when a saved record no longer passes the filters.

Use Option-Command-Left/Right to cycle views and Option-Command-V to open options. Command-S confirms the current sheet and Escape cancels. Command-N, Command-Z and Shift-Command-Z retain the Collection editor actions. Native keyboard and assistive technology verification is outstanding. Gallery, Kanban, record pages and note placements are separate work.

## Phase 6C.1 view model

The [Craft labels](#collections-are-a-different-feature) support the broad feature set. The rules here are Veritas decisions.

- Keep configurations on each saved Table. Unconfigured files retain schema 1 and have no settings key. Nondefault configurations require schema 2. A configuration stores All or Any, typed filter operands, ordered field/direction pairs, an optional grouping pair and ordered and hidden field IDs. No record payloads enter a view or note. Folder and legacy backup containers keep their existing versions.
- Match text and URL strings in lowercase. Blank means a missing key. Empty text, zero and unchecked remain values. Negative comparisons require a present value. An empty list of rules accepts every record in either mode. Compare Gregorian days, raw finite numbers and checkbox values directly. Single and multiple choices use IDs. Relation links support presence checks only.
- Equal keys retain stored order. Missing keys sort last either way. Choice keys use the field’s option order, with multi-choice ranks sorted lexicographically. Groups use exact typed identities. Missing values and empty choice lists go to Unassigned. Multi-choice records participate once per selected choice. The total is unique. All newly added fields appear after explicitly ordered fields.
- Removing a field prunes affected view rules and keeps one visible field when possible. Undo restores every setting. Removing a choice still used in a view is blocked. Copying a Collection remaps field and option IDs in configurations. View duplication within the Collection retains those targets.

## Veritas Phase 6B on codex/craft-tables

Open **Collections** in the Library sidebar, choose **New Collection** and enter a name. The new Table starts with a text field named Title. Use the Collection menu to rename or reload. The library row menu duplicates a Collection or moves it to Trash. Restore from the Trash section to reconnect its original identities. There is no automatic purge.

- Choose **Field** to add text, number, date, checkbox, URL, single choice or multiple choice. Tap a header to rename it, manage options or confirm deletion of the field and its values. A used option can be renamed. Clear it from records before removing it. Add a new field to change types.
- Choose **Record** or press Command-N. Tap a cell to edit the whole row. Clear a value to leave it blank. Zero, false and empty text are distinct values. Numbers accept decimal input without grouping separators. Text starting with an equals sign stays literal. Existing relations show their count and survive unrelated edits.
- Save with Command-S or cancel with Escape. Undo and redo committed changes using the arrows, Command-Z and Shift-Command-Z while the Collection is open. If another writer wins, copy any needed input before cancelling and reloading. Reloading a different revision starts a new history.
- Use a full library backup to transfer records. Files and ZIP store a version 3 manifest with a map from library filenames to SHA-256 payloads under `Collections/`. The legacy archive stores the original bytes by filename. Both include trash. A backup without Collections keeps the version 2 format. Sharing a single note transfers its references only.
- Restore **Keep Newer** compares Collection modification times, including trash. Equal timestamps keep the local file. **Keep Local** only adds missing IDs. **Overwrite Local** can replace readable Collections. An invalid payload or unreadable local copy produces a failure count. Keep the original files and try recovery in a separate library. An older backup cannot remove existing Collections.

These are Veritas workflows. Ordinary tables and their formulas remain independent. Phase 6B ends at a single Table presentation. Saved-view controls, filtering, sorting, grouping, Gallery, Kanban, record pages, relation selection, embedding, summaries, table conversion, Collection search and readable exports remain outside this milestone. See [CL-11 through CL-20](regression-tests.md#cl-library-collections) and the [handover](handover.md).

## Veritas Phase 6A on codex/craft-tables

The [Collections research](#collections-are-a-different-feature) informed this foundation. The following storage and lifecycle rules are Veritas decisions. Phase 6A has no new UI, automatic table conversion, production backup integration or cross-note editor.

- The first creation writes `Collections/<UUID>.collection.json` in the library. Schema 1 uses Foundation JSON with numeric Date timestamps relative to the Foundation reference date. Calendar fields use explicit Gregorian year, month and day. Values include text, finite Double, date, checkbox, absolute URL text, single and multiple choice IDs and lists of Collection/record pairs. A missing field is blank. Formulas are never inferred. A default Table view has its own UUID.
- Edit a value copy returned by create, load or save. Await save and use its result for the next edit. A stale revision requires reloading and reconciling the draft. No-op saves keep the same revision. The store validates identity, type, option membership and metadata before atomic replacement. Unsupported schemas need a newer reader. Damaged files appear as unavailable. Neither is overwritten by a normal save.
- A note encodes only placement, Collection and view IDs, omitting the key when empty. Duplicating a note or importing it with a fresh identity creates fresh placements. Copying a Collection remaps all owned IDs, including choice selections, cycles and forward links. External links stay external. A missing local record keeps its record ID in the copy's namespace. Missing records and views remain distinct from missing or trashed Collections. Trash and restore change only the Collection file. No automatic purge or deletion cascade.
- For a future full-library backup, await pending commands and stream forEachBackupFile to staging. This includes unreferenced, trashed, damaged and future-version files byte for byte. Abort and discard an incomplete stage on error. The snapshot orders only Collection operations within this app process. Coordinate it with note flushing and any restore separately. A missing Collections section in an old backup must preserve existing files. Validate incoming files and apply Keep Local, Keep Newer or explicit Overwrite Local per identity before resolving note references. Never silently replace an unreadable local file. Single-note archives currently carry only references. Opening in a library without the target leaves them unresolved.

See [regression cases](regression-tests.md#cl-library-collections) and [verification](handover.md).

## Veritas Phase 5 on codex/craft-tables

Import an XLSX through the library to create a paged workbook note. In Text Notes, Pages, Single Page or Infinite Canvas choose **Custom Table… → Import Excel Table… → Choose XLSX File…**. Choose one worksheet or section to insert at the original location. Each section repeats the first row and includes up to 28 more rows. Cancel leaves the existing note intact. The first row retains the existing bold treatment. Semantic header switches remain under user control.

A worksheet formula such as B2*C2 is imported with its original source and any cached value. Veritas recalculates supported formulas using the local engine. In the second section A30 becomes A2. Open the formula editor to inspect the original sheet, address, source and cache. Editing the translated expression replaces the import metadata. Moving a supported formula keeps the original workbook reference for inspection. Copy Values and normal output use the display value. Editable archives preserve the metadata.

Cross-page and cross-sheet references, absolute references, shared or array formulas, unsupported functions and invalid expressions remain marked **#UNSUPPORTED!**. A cache is labelled separately. Dependents receive an error. Veritas uses its own arithmetic and function semantics. Excel styling and full formula parity remain outside this change. Shared and inline text beginning with an equals sign stays literal. Oversized data beyond row 4,000 or column 128 produces a visible size error. Previously imported value-only notes require the original XLSX to recover formulas.

VoiceOver announces addresses, dimensions, header context, formatted values, errors and lock state. Use the cell actions to select a row or column, toggle cells or extend a range. In the formula reference grid choose **Start range here** and activate the final cell. Column dividers have adjustable actions. Table moves and resizes now preview before one history commit. See [TB-18 through TB-21](regression-tests.md) and [the handover](handover.md) for verification boundaries.

## Veritas Phase 4 on codex/craft-tables

**Custom Table…** opens a 1×1 through 9×9 picker in Text Notes, Pages, Single Page and Infinite Canvas. Tap or drag the grid, or use the row and column steppers. Insert uses the original pane and location. The canvas Table shortcut also has a context menu for custom insertion at the pressed point. **Insert Table** still creates 3×3. Text shortcuts such as /3x4 continue to work. Use the existing add controls to grow a table further.

Select a table and drag the small handles along the top of the grid. A guide shows the new divider position. Lift to adjust the two neighbours while keeping the table's outer bounds. For precision, open the cell or range badge and choose **Table Appearance**. Tap a preview column or use the picker, adjust in points, reset that column to the mean width or equalize all columns. Column proportions follow whole-table scaling, column moves and PDF rendering.

The same sheet offers text and fill colors for the selection, alternating row tints, header tint when a header is enabled, grid color and weight. A cell fill takes priority over headers and bands. Bands start on the second body row after a header and stay in position through sorting. **Reset Table Appearance** restores grid and tint defaults. **Clear Formatting** still acts on selected cells. Cancel discards the draft and Apply records one edit.

These interaction and sizing rules are Veritas choices. See [TB-14 through TB-17](regression-tests.md) for acceptance procedures and [handover](handover.md) for remaining Apple checks.

## Veritas Phase 3 on codex/craft-tables

Select a cell or range and open its badge. Choose **Number Format** to preview Number, Currency or Percentage, select a currency by name or code, toggle grouping and choose 0–12 decimal places. Apply commits the selection once. Automatic removes the numeric style. Clear Formatting also resets other cell styles. Clear Contents keeps formatting. The editor shows raw input. In an en_US display, 1250 with INR and two places appears as ₹1,250.00, and 0.875 appears as 87.50%. Currency selection does not perform conversion. Sorting and formulas use unrounded source values.

Choose **Headers** to toggle Header Row and Header Column independently. The leading positions receive emphasis without replacing stored fills or font settings. Row sorting keeps an enabled header row in place. Above skips the header row, Left skips the header column, and neither includes its own cell. Ordinary ranges can still include headers. Manually inserting or moving data changes the leading cells. These switches do not freeze scrolling.

See [TB-10 through TB-13](regression-tests.md) for cross-layout acceptance. Copy Values, search, exports and excerpts use displayed strings. Copy Formula and editable archives keep source and formats. Standard Markdown already treats the first row as a heading. Veritas emphasizes first-column labels in the remaining rows when enabled.

## Veritas Phase 2 on codex/craft-tables

Enter `=` in an empty cell or open the badge and choose Insert Formula. Existing literal text is preserved until explicitly converted. The shared sheet shows the source, function hints, a result preview and reference highlights. Tap an address in the sheet or choose Select Range and drag across its grid. Return or Done commits. Escape or Cancel discards the draft. Remove the leading equals sign to store plain text. An invalid formula remains editable.

Copy Values produces plain TSV. Copy Formula or Copy Formulas retains the original source and styling within this session. Select the destination and choose Paste Cells for relative references. An external paste is literal. Use Find to locate a source or result. Replace skips formula cells. Exports show values, while editable archives preserve the expression. XLSX formula recovery remains out of scope.

This implementation uses the 13 numeric functions, directional ranges, constants and operators listed below. Numbers use Double arithmetic with 15 significant display digits. ROUND uses nearest with ties away from zero and accepts up to 15 places either side of zero. INT floors, MODE requires repeats, and directional variables exclude the current cell. Phase 2 originally offered a per-sort fixed top row. Phase 3 adds persistent headers. These are Veritas decisions. The Craft evidence below remains historical.

Formula limits include 4096 UTF-8 bytes, 512 tokens, 32 expression levels, 20,000 addresses per range and a 250,000 step and address budget per table. Very fragmented sorted ranges can become long expressions. Review #LIMIT! before continuing. See [TB-05 through TB-09](regression-tests.md) and the [handover](handover.md) for evidence and open Apple checks.

## Phase 1 implementation follow-up

The research below is the original baseline. The subsequent codex/craft-tables branch from bf08b05 adds [TB-01 through TB-04](regression-tests.md). Tap the selected cell or range badge to calculate, sort, move or reset formatting. Results are copied as values. Live formulas, persistent headers, number formats, column sizing, XLSX changes, Collections and block editing remain proposals. See [handover](handover.md) for verification.

## Scope and decisions

The user wanted feature ideas for Text Notes and a deeper assessment of how Craft's tables, including formulas and functions, could work across Veritas. Keep Veritas's visual design. The subsequent knowledge sync was limited to this study. No implementation, design replacement, dependency, task assignment or delivery schedule was approved. The earlier review SHA describes when the analysis happened. Use the current branch when continuing.

The review compared packaged commands and calculation logic with the existing Veritas editors. It separated ordinary calculations from record management because a budget should work in a single note without a library database. The sequence below is a recommendation, not a committed roadmap.

| Suggested priority | Work |
|---|---|
| Highest | Shared ordinary tables and formulas first. For text navigation, prioritize paragraph links and nested pages. |
| High | Collections after table behavior is stable. Add block movement and grouping, collapsible sections for revision, templates at the cursor, scheduled tasks, editable equations and embedded whiteboards. |
| Medium | Language-aware snippets, explicit page breaks, focus mode and daily notes that gather dated entries and tasks. |

Collapsible sections are a proposed text-note improvement. Moving content to a daily note has command-label evidence. Neither establishes the complete iPad interaction. Preserve the existing heading outline, reading and print modes, links, slash menu, calculator and audio recording.

## Veritas baseline and open questions

| Where to start | Current behavior to preserve | Missing capability or risk |
|---|---|---|
| [Document model](../Packages/VeritasKit/Sources/DocumentModel/VeritasDocument.swift) | VeritasTableObject and VeritasTableCell have identities, coordinates, editable text, styling, placement, row and column insertion and removal. | The inspected model has no calculation engine, header semantics, per-column widths or typed numeric display settings. |
| [Text editor](../App/Sources/Editor/TextDocumentEditorView.swift) and [cell input](../App/Sources/Editor/TableCellTextEditorView.swift) | Floating or anchored tables, wrapping, text search and replacement, keyboard navigation and chronological text/object undo. | Keep formula drafts separate from visible results and preserve cancellation. Do not turn a derived result into editable source during replace. |
| [Canvas tables](../App/Sources/Tools/CanvasTablesAndMindMapViews.swift) | VeritasTableOverlayLayer, VeritasTableCellRange, custom selections, copyTSV and pasteTSV. | Share addressing and formatting across editors. Keep transforms, clipboard semantics and pane-local selection intact. |
| [Export](../App/Sources/DocumentIO/PDFAndExportManager.swift) | Existing drawing and text output paths consume cell.text. | If formulas become editable, render the calculated value in ordinary output and retain the expression in editable documents. |
| [Excel reader](../Packages/VeritasKit/Sources/FileParsers/XLSXParser.swift) | Existing spreadsheet import produces a grid of strings. | Cached values can obscure formulas. The exact evidence and a proposed check follow. |

**XLSX fidelity risk.** In the inspected parser, a numeric cell with formula B2*C2 and cached value 30 returns the text 30. With no cached value, the default numeric path can yield an empty string. Only the string-result and error branches explicitly recover the formula when the cached value is empty. A cached result cannot reconstruct the original expression. This is a source observation, with no reported data-loss incident or device reproduction in this study.

Before changing import, use a disposable workbook with those two numeric cases, an uncached string formula, a literal beginning with = and an unsupported expression. Compare source and display after import, editing a dependency, saving, reopening and export. Keep external expressions inert until explicitly supported. No fix was attempted. Register feature-specific cases at implementation. Existing [catalogue](regression-tests.md) checks EL-08, UN-07, UN-08, UN-09, UN-12 and BK-05 cover related transforms, history and backup only.

## Recommendation

Keep ordinary tables lightweight and make formulas available in every existing Veritas table. Use the same editor commands, calculations and formatted results in text notes, page notes and whiteboards. Build Collections as a second capability for users who need to organize records across notes. A reader recording pages per day needs only a table. A reader filtering hundreds of books by author, status and topic needs a Collection.

## Evidence and boundaries

Read the supplied Craft iOS IPA as an archive without installing or running it. Info.plist identifies Craft 3.7.3, build 2834. The following paths are relative to Payload/Craft.app.

- Craft.Data.API_CraftDataAPI.bundle/table-formula.js contains the calculation, syntax and repair logic. I traced the app's registered functions and parser dispatch. The bundle also contains unrelated mathematical library routines. Their presence alone does not make them user functions.
- Localization/translations-en.json provides names for table commands, formula suggestions, Collection operations and editor actions. Labels establish intent, not availability in every subscription or on every device.
- DocumentTemplates contains 86 JSON templates. Reading Tracker.json includes row and column identities and real examples of direct references, running totals and aggregates.
- Current [Craft table documentation](https://support.craft.do/en/write-and-edit/tables), [Collections documentation](https://support.craft.do/en/organize-and-find/collections) and [block documentation](https://support.craft.do/en/introduction/documents) supplement the package. Current documentation may differ from build 2834. Exact iPad interactions, performance, hidden feature flags, limits and all edge cases require runtime comparison.

## Ordinary tables

| Capability | Evidence | Implementation in Veritas |
|---|---|---|
| Create | Craft documents an insert menu, /table and dimension shortcuts through 9 by 9. This is a shortcut limit. | Extend the existing slash menu with /3x4 for three rows and four columns. Offer a size picker on canvas. Keep the existing default insertion action. |
| Structure | Package labels cover insertion on either side, removal, movement of rows and columns, resetting column size and separate header row and column switches. | Move content, formatting and identities together. Support individual column widths. Reuse range selection to insert or remove several rows. Preserve anchored, wrapped, rotated and locked tables. |
| Selection | Package has cell, range, row and column actions. Documentation describes selecting the table as a block. | Separate editing a value, selecting cells and moving the table. Let the first tap select, a further edit action enter text, and formula mode pick references. Preserve existing noncontiguous selections. |
| Formatting | Plain text, number, percentage, currency, currency identifier and decimal precision are in the formatter. Package labels include alternating rows, fill, text color, text style, clearing contents and resetting styling. | Apply options to a selection. Keep computed values numeric. Recalculate alternating bands by visible position after sorting. Reset appearance without deleting data, and clear contents without deleting format. |
| Sorting | Craft documents ascending and descending whole-row sorts, fixed top headers, numeric order, alphabetical text, blanks last and preserved references. | Use typed evaluated values and a stable tie break. Apply one row permutation and one undo entry. Preview mixed data and protect totals explicitly. A fixed header during sorting does not prove sticky scrolling. |
| Navigation | Craft documents Tab, Shift-Tab, Enter, edge jumps and boundary growth for desktop. Exact iPad hardware-keyboard behavior is unverified. | Preserve Veritas navigation, add Command-arrow and optional growth at the edge. Guard against growth in locked tables and overflow on bounded paper. |
| Interchange | Craft describes spreadsheet clipboard use. | Support TSV for other apps, plus an internal typed selection carrying formulas and formatting. Offer Copy Values. Reuse existing range and clipboard operations. |

I did not establish merged cells, frozen panes, arbitrary Excel functions, named ranges, cross-note calculations or pivot tables in the supplied ordinary table implementation. Independent row heights and fit-to-content would be useful Veritas additions. Do not infer a numeric maximum from translated row and column limit placeholders.

## Formula behavior

The package exposes evaluateTable, parseSyntax and fixExpression. The evaluator consumes cells, a separate format grid and header flags. Each cell returns a raw result, formatted result and error state. Formula input begins with an equals sign. Craft documents live recalculation after dependencies change. The bundled logic caches intermediate results within a calculation pass.

| Family | Verified names | Example |
|---|---|---|
| Totals | SUM, PRODUCT | =SUM(B2:B8) or =PRODUCT(B2,C2) |
| Counts | COUNT, COUNTA | =COUNT(B2:B8) counts numbers. =COUNTA(A2:A8) includes nonempty text. |
| Distribution | MIN, MAX, AVERAGE, MEDIAN, MODE | =MEDIAN(B2:B8) |
| Numeric | ABS, SIGN, INT, ROUND | =ROUND(AVERAGE(B2:B8),2) |
| Directional range variables | ABOVE, BELOW, LEFT, RIGHT | =SUM(ABOVE) or =AVERAGE(LEFT) |
| Constant accessors | E, PI, LN2, LN10, LOG2E, LOG10E, SQRT1_2, SQRT2 | =PI()*B2^2 |
| Boolean literals | TRUE, FALSE | =B2>0 |

ABOVE and LEFT exclude the current cell and skip the leading header on their respective axes when enabled. BELOW and RIGHT continue to the last row or column. Directional variables are used inside functions without extra parentheses. They are especially useful in tables that grow.

The registered operators cover addition, subtraction, multiplication, division, exponentiation, string joining with &, equality, inequality using <>, and ordered comparisons. The engine recognizes individual A1 addresses and rectangular ranges. Absolute row or column markers are rejected on the inspected paths. There is no evidence for IF, SUMIF, VLOOKUP or cross-table syntax in the exposed list. TeX equation blocks are a separate text feature.

Important compatibility details from static inspection

- Arithmetic converts blank strings to zero. Numeric aggregates accept plain signed decimal strings and skip nonnumeric text. COUNTA excludes nulls and empty strings. Do not parse displayed currency symbols as the source value.
- The registered INT implementation uses floor, so INT(-1.2) should yield -2. The current documentation describes truncation. Compare on device before promising exact parity. MODE selects the lowest tied mode. Test a sample with no repeats separately.
- The evaluator rounds numeric results to five decimal places before separate display formatting and guards recursive dependency depth at 100. These are implementation choices, distinct from the user-facing precision. For Veritas I recommend keeping full internal precision unless exact compatibility is required. For example, test one third multiplied by three across cells.
- Syntax analysis identifies functions and references, including unfinished ranges. The repair helper can close parentheses, add missing parentheses and simplify unfinished or redundant ranges. Show an explicit proposed correction before changing the user's expression. Preserve invalid input so it can be corrected.
- Guard cycles, invalid addresses, divide by zero, unknown names, invalid operands and malformed syntax. Show a short explanation with the failing cell. Verify the exact mapping of error labels in a live comparison.

### Proposed editing sequence

Typing `=` or choosing Insert Formula starts a draft. Suggest functions with argument help, let a tap insert a cell address or a drag select a range, highlight referenced cells and preview the result. Enter or Done commits one edit. Escape restores the previous source. Selecting a result for editing reveals its expression again. Show a correctable error without erasing the draft.

The reviewed set comprises 13 numeric functions, four directional variables and eight constant accessors. The parser also recognizes Boolean literals. COUNTIF was not established alongside the other unsupported examples above. A display check should show 1250 as 1,250.00 with two decimals or ₹1,250.00 with INR selected, and 0.875 as 87.50%. Reformatting must leave operands unchanged.

### First acceptance example

Use the Reading Tracker pattern. Create columns Date, Book, Pages and Running total. In D2 enter =C2 and in D3 enter =C3+D2. Copy down. Put =SUM(ABOVE) below Pages, and place =AVERAGE(C2:C4) outside that column. With 12, 18 and 30 pages, expect running totals 12, 30 and 60, sum 60 and mean 20. Change 18 to 24. Expect 12, 36 and 66, sum 66 and mean 22. Undo once, reopen, and verify both the numbers and editable expressions. Repeat in a canvas table and both split panes.

## Collections are a different feature

Craft ships labels for single and multiple choices, dates, relations, links, filtering, grouping, multiple sorts, hidden fields, saved views and calculation rows. Its documentation describes opening a record as a page and using Table, Gallery and Kanban views. Table conversion is documented for Web and Windows only. Do not assume iPad conversion or automatic conversion of arbitrary formulas.

Summary options in the package include total, populated, unique and empty counts, empty and nonempty percentages, sum, mean, median, minimum, maximum, spread, earliest and latest dates, spans in days or months, and checked or unchecked counts and percentages.

For Veritas, start with a library-local record set and references from notes to saved views. An assignment can appear in a course note and the weekly planner without copying it. Save sort, filters, grouping, field order and visibility per view. Keep record identities stable. Let users choose whether summaries cover visible or all records. Convert a table by previewing inferred field types and offering to keep the original. Preserve formulas in the original if a Collection cannot represent them. Define backup, duplicate-note, deletion and broken-link behavior before sharing records across notes.

## Text-note features worth adding

1. Paragraph links and nested pages. Link a question to one paragraph in lecture notes. Keep the link valid when moving the paragraph. Support grouping a section into a child page and returning to the original reading position.
2. Block commands. Move several paragraphs together, duplicate, group, ungroup, move to another note or send to a dated note. Use stable paragraph identities alongside existing rich text. Editing one character must not invalidate a link.
3. Templates inserted at the cursor. Insert a lab report, expense tracker or revision schedule inside an existing note. Generate fresh object IDs and remap internal formula references.
4. Task scheduling. Extend checklists with reminders, due dates and a cross-note task list that opens the original paragraph. Use local reminders with consent. Keep the task usable when notifications are disabled.
5. Code snippets and TeX equations. Preserve editable source, add language selection and copy for code, and render equations for reading and PDF export. Keep the existing calculator separate.
6. Embedded whiteboards. Open a drawing from a paragraph using the existing Veritas canvas and return to the insertion point. Prefer a local reference and a preview over duplicating the drawing.
7. Explicit page breaks and focus mode. Preserve print boundaries in PDF and allow a distraction-free editing session without changing the saved content.

## Optional Veritas extensions

The original review also suggested handwriting inside cells, explicit handwriting-to-number conversion, references across tables and notes, scientific functions such as trigonometry, logarithms and square roots, conditional formatting, charts, merged cells, frozen headers and formula locking. These are independent proposals. Do not count them as verified Craft parity or add them to the initial scope without approval. For handwriting, keep the original mark until the user accepts the recognized number.

## Implementation order and safeguards

1. Extend VeritasTableCell and VeritasTableObject in Packages/VeritasKit/Sources/DocumentModel/VeritasDocument.swift. Keep cell.text as the original source. Add optional formula intent, format, precision, currency, column widths, header flags and stable row and column identities. Old cells beginning with = must remain literal until explicitly enabled. Never write recalculated values back over formulas. Decode older files with defaults and preserve existing cell UUIDs.
2. Build one UIKit-free Swift calculation module in VeritasKit. Parse a restricted grammar into expressions. Never execute cell text as code. Resolve cells by identity, cache a coordinate index instead of scanning all cells per lookup, derive dependencies and recalculate only changed dependents. Bound expression length, reference expansion and work. Evaluate immutable snapshots off the main thread. Discard stale results by document, table and revision. Never recalculate on every pan or zoom frame.
3. Centralize structural commands. For a move or sort follow existing referenced cells. For a copied formula offset relative references. On insertion inside a range expand it. On deletion shrink ranges or show a reference error when the target disappears. Recompute directional references from their new positions. Test moving part of a range and running totals before enabling arbitrary sorts. Record changes in the existing undo timelines, including reference updates.
4. Share the editor and layout calculations across App/Sources/Editor/TextDocumentEditorView.swift, TableCellTextEditorView.swift and App/Sources/Tools/CanvasTablesAndMindMapViews.swift. Use cumulative column edges for placement, selection, hit testing, resizing, rotated canvas input and export. Show source during editing and results otherwise. Add function suggestions with argument help, tap or drag to insert references, highlighted dependencies, a live result preview, cancel and commit. Keep each pane's draft selection independent.
5. Update PDFAndExportManager, previews, reading, search, copy and accessibility together. PDF and Markdown should show formatted values by default. Include an explicit source-copy option. Find can search source and values, but replace must never overwrite derived results. Keep formulas editable in backups. XLSXParser currently prefers cached values when present. Retain both source and cached value for import, mark unsupported formulas explicitly and never silently substitute zero. Importing external text should not implicitly activate formulas.
6. Test legacy notes, restore, clipboard round trips, negative rounding, headers, sparse selections, pasted formulas, cycles, large dependency chains, sorting, deleted references, font scaling and page boundaries. Verify Tab and Enter with hardware keyboards, pencil and finger selection, text wrapping, split-pane undo chronology, whiteboard zoom, and portrait and landscape reading and PDF output. Add Collections only after these checks pass.

No code was edited, no app was executed, and no device or build tests were performed. Implement independently in Swift. The supplied bundle is evidence for behavior, not a dependency.
