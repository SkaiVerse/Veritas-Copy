# R7 • Veritas Docs on iPad

**Planning record only.** R0–R6 are implemented locally. The next unit is **R7.1**, once the owner authorizes implementation. Nothing in this plan starts a development session. Eleven separately reviewable sub-phases replace the single “wider parity” ticket. Never mark a whole family passed from one successful command or from a commit.

## Where to resume

The implementation baseline on `codex/craft-tables` is R6 `ba3d19a8196b0613a29c0d9f65629ad9f4c25e88`. This was seven local phase commits beyond the tracking branch. Use the existing checkout. A new clone may miss them. Check current ancestry, changes and [handover](handover.md) before choosing a task. A later documentation commit or authorized sub-phase advances HEAD. Never reset to this snapshot.

| Step | Local commit | Behaviour to preserve and evidence still needed |
|---|---|---|
| [R0](docs-r0.md) | c4168d1 | Build 328 was 78321ec55842. Keep the first mismatch between intended position, saved state and mounted view observable. |
| [R1](docs-r1.md) | f4a5730 | Acknowledge only the matching installed body. A delayed picker or load cannot consume another owner's draft. Retest without reopening. |
| [R2](docs-r2.md) | 8e5ae55 | Preserve the chosen side of an object on first edit, including equal offsets. Focus alone creates no saved blank. Retain ranked aliases. |
| [R3](docs-r3.md) | dbf690b | One trailing grip inside the active row. Select before lift. Preserve native word/range selection, swipe eligibility, scrolling and Undo. |
| [R4](docs-r4.md) | c01a031 | New boards belong to the Doc. Protect private reads and deliberate links. Owner has no old embedded boards to migrate. No migration or cleanup. |
| [R5](docs-r5.md) | e791e2f | Preserve placement-local order, optional tabs and footer visibility, adaptive Gallery height and compact view setup. |
| [R6](docs-r6.md) | ba3d19a | Preserve next-sheet writing, coalesced empty breaks, explicit Markdown marker, HTML print rule and accessible Remove. |

R6 records 24 passing portable checks. Its inventory of 285 package and 362 hosted methods is a starting count only. Apple compilation, executed Apple results, physical interaction and visual comparisons are open. Log a regression under its original case, including any remaining Build 328 symptom. Do not restart R0 or assume R6 has device acceptance.

## Approval boundaries

The owner's latest scope overrides older plans and example prompts. Keep these four decisions independent and **on hold until explicit approval**.

1. No new export-integrity release requirement, recovery pipeline or archive redesign. R7.10 covers ordinary Docs format, import and presentation behaviour already in scope.
2. No live Craft Web exploration, account access or new desktop sessions. Use existing local evidence. No new downloads or tool installations without approval.
3. No R8 integrated acceptance, owner iPad walkthrough or R8 sign-off. Keep individual R7 regression obligations and unverified rows visible. Do not initiate a device campaign.
4. No post-R8 gap assessment, S-phase planning, commitment or work. After R7.11 stop.

Exclude widgets, Siri, stock image search and app locking. Leave cloud sync, accounts, billing, AI, team spaces, real-time collaboration, publishing, remote comments and cloud history outside the work. Independent windows remain an open question, separate from existing in-app Split. Keep local-only Docs behaviour. Do not bring in system permissions, services, extensions, dependencies or storage formats by inference.

## Contract for every future sub-phase

- Work in modern Docs. Handwritten Pages and Whiteboard, standalone boards, Pencil and canvas tools, shared Library, Home shortcuts, Subjects, Dividers, shared tags, indexing, shared Collection editors, backups, Classic and existing Split behaviour stay intact. Inspect shared dependencies read-only. If isolation fails, defer that item with the precise boundary and continue independent authorized items. The protected catalogue is a regression baseline. It grants no permission to edit protected features.
- Read [AGENTS](../AGENTS.md), the five briefs, newest and relevant earlier handovers, [regression catalogue](regression-tests.md), [execution guide](../Regression/README.md), relevant Q and R history and the entire external repair handoff. Review source and actual commits. In the local **Veritas Docs - iPad Repair Plan** folder use files 00–34 for evidence, 35 for this plan, 36 for live work items, 37 for source-row routing and 38 for the launch prompt. Original R0 starting instructions and old open rows are historical.
- Establish the capability baseline before editing. Record the observed mismatch or uncertainty, current command owner, related direct and indirect IDs, prior attempted fix, preservation rules and rollback. A matching label, static method or desktop behaviour is one lead. Verify an iPad interaction from its actual state and reference where available. Where no match exists record “unverified”. Never invent timing, rankings or absent features. Keep working implementations when already correct.
- Use file 24's F identifiers with file 11's permanent cases. File 37 routes the older files without rewriting their evidence. Secondary routes are regression dependencies. Results belong to the exact case, build and configuration. Never replace evidence from an earlier build. Test IDs below are anchors. Include the full impact set from the catalogue.
- Compare initial, engaged, changing, settled and cancelled states. Record cue, owner, bounds, keyboard clearance, focus, scroll, text or object identity and feedback. Preserve Reduce Motion and natural cancellation. A hand-coded delay, forced reload, duplicate overlay or silent fallback cannot resolve an ownership or layout defect.
- Use one disposable parent with two identically titled children A and B, a grandchild under A, a folded branch, Unicode, links, a private sentinel in B, and a different Doc in the other pane. Add each section's small fixture as needed. Test single, primary and secondary with an unchanged peer. Confirm one appropriate chronological Undo, Redo, next edit, save and cold read. Distinguish a cold read from an actual relaunch. Never run destructive fixtures against real notes.
- Run only the authorized sub-phase. A row identifies a user journey and its tests, not an instruction to rebuild every control. Observe first, repair confirmed Docs defects, add focused tests and record a specific outcome even if no change is required. Do not defer interaction work to a generic future polish pass.

## Order and reading key

Proceed in numerical order for handoff. Dependencies below identify which behaviours need to stay stable. A held feature is recorded separately and cannot block unrelated approved work. The editor folder is `App/Sources/Editor/`. Model names refer to `Packages/VeritasKit/Sources/DocumentModel/` for inspection. Hosted suites live in `Regression/iOS/`, package suites in `Packages/VeritasKit/Tests/VeritasKitTests/`. Names omit `.swift`. Recordings and images are private. Find their original paths and cue limits in files 02, 25, 26, 33 and 34.

| Start | Journey | Depends on |
|---|---|---|
| R7.1 | Navigate, search, find and tag | Q1–Q4, Q6, R1–R3 |
| R7.2 | Write, select, format and invoke commands | R7.1 focus and ownership, R1–R3 |
| R7.3 | Pages, cards, groups and toggles | R7.1–2, R6 |
| R7.4 | Styles, templates and viewing modes | R7.2–3 |
| R7.5 | Tables, page cells, formulas and calculations | R7.2–3, R1–R3 |
| R7.6 | Collections, record pages, layouts and summaries | R5, R7.3, R7.5 table boundary |
| R7.7 | Media, sketches and embedded boards | R4, R7.2–3 |
| R7.8 | Tasks, Calendar, Daily Notes and capture | Q5, R7.1–4 |
| R7.9 | Code and equations | Q6, R7.2–3 |
| R7.10 | Existing import and export behaviour | Q8, R6, content from R7.3–9 |
| R7.11 | Input, accessibility, pane isolation and performance | R7.1–10 feature results only |

## R7.1 • Navigation, search and tags

Start with the destination and the return path. The three-mode navigation rail, Split and ownership checks already exist. Check Q1–Q4 and Q6 before changing them. Home New Task, Search Notes and Today are documented differences in LibraryRootView. Leave all three untouched.

**Start in** DocsNavigationRail, DocsNavigationState, DocsSplitBridge, DocsFolders, DocsFolderBrowser, DocsFolderSheets, DocsInspectorModel, DocsInspectorSidebar, DocsQuickTap, DocsQuickOpen, DocsQuickIndex, DocsFind, DocsFindRecords, DocsInlineTags.

**Reference** F01–03, F19–20, A15. NAV stills at 4.60, 5.75, 16.10 and 21.00 s, R6481 at 8, 32 and 44 s, V08, V14, V33, L09. Stills establish layout only. Use Q-Work 04–08 for protected navigation and failure cases.

| Work item | Workflows | Starting case IDs | Action | Expected behaviour and boundary |
|---|---|---|---|---|
| R7.1-A | F01 F03 | IX-09 IX-10 IX-11 IX-12 IX-13 IX-15 | Open a cold secondary Doc. Switch Folders, Documents and Split with the rail expanded and collapsed. Resize the active pane through 779, 780 and 781 pt. Browse duplicate names, a missing folder, Unfiled and a deep Subject. | Retain the active child, scroll and draft. Count deduplicated active Docs under descendants. The last row clears the mode control. No second workspace, hierarchy rewrite or disappearing Split route. |
| R7.1-B | F01 | IX-14 IX-16 IX-17 IX-18 IX-19 | Open A, fold a branch, open a second Doc, swap, reopen the recent tab and focus a Doc already visible. Cancel New Tab. Inject failed read, draft flush, first and second save failure, then deliver a late success. | The intended pane alone changes. Failed switches leave the last valid bindings and history recoverable. No stale read overwrites newer text. Reopening by ID reaches the correct child. Do not persist sensitive Find queries. |
| R7.1-C | F02 | IX-20 IX-21 IX-19 | Invoke Quick Open from the visible menu, Command-O and an eligible four-finger single tap. Search a recent item and duplicate names, then Escape. Retry during composition and block selection. | Show scope and distinguishing paths. Restore the exact caret on cancel. Preserve two-finger Undo and three-finger Redo. Four fingers is the owner's deliberate override. |
| R7.1-D | F19 | IX-01 IX-02 IX-03 IX-04 IX-05 IX-06 IX-07 IX-08 IX-24 IX-25 BL-08 BL-09 BL-16 | Find text in a child, whole Doc, Collection record and table. Move or fold the match, follow a backlink and return. Try a stale link, literal Replace, locked cells and formula text. | The scope is visible. Reveal the intended match once, or explain why unavailable. No same-title fallback, protected replacement, duplicate return or writes to shared search. |
| R7.1-E | F20 | IX-22 IX-23 IX-15 | Type an inline tag shared by name with a handwritten note. Try Unicode, a heading, URL fragment, code, marked input and cancellation. Pin, visit and swap one occurrence. | Suggestions and the badge follow the current word. Cancel leaves literal text. Only the chosen Docs occurrence changes. Global spelling, ink tags and counts survive. |

**Test leads** DocsNavigationRailTests, DocsFoldersTests, DocsNavigationStateTests, DocsQuickOpenTests, DocsInspectorTests, DocsWritingRetrievalTests, DocsInsertionWorkflowTests. Add a stale-navigation test with identical titles and a same-name tag control.

**Rollback and handoff** Reverse only the affected Docs navigator, search or tag change. Preserve scene IDs and stored documents. Record R7.2 as next only after every row has a disposition.

## R7.2 • Writing, selection, formatting and contextual commands

Treat the mounted text, selected block and command origin as separate state. Reopen DI-04 or DI-05 on any recurrence. Never consume a query solely because a picker appeared.

**Start in** TextDocumentEditorView, DocsWritingBoundary, DocsWriting, DocsTextBoundaries, DocsInsert, DocsInsertPicker, DocsDraftDismissal, DocsStylePanel, DocsDirectBlocks, DocsBlockOrganizer.

**Reference** F04–10, F13, F15–16, A01–05. IMG_0718, R5880 around 73.35–76.80 s, R6104 around 47.60 s, R5381 at 2.683 s and file 26 entry/exit intervals. V01, V03, V04, V06, V10, V20, V24, V34, V36, V39, N00. Compare the 18 historical S01–S18 slash contexts in file 32. These identifiers are contexts only.

| Work item | Workflows | Starting case IDs | Action | Expected behaviour and boundary |
|---|---|---|---|---|
| R7.2-A | F04 F05 | DI-01 DI-02 DI-04 DI-05 DI-09 DI-11 DT-11 | In the gap below a 3×3 table, type /ga and select Gallery. Repeat above and between equal-offset siblings. Compare +, empty slash, /co, /coll, /code, /collapse, /tab, /page c, /brea, submenu Back and unknown input. | Query stays on the chosen side. Commit removes its exact range, displays one result immediately and leaves the next edit there. Check icon, browse visibility, global legal search, ranking, keyboard highlight and actual invocation independently. |
| R7.2-B | F06 | DI-03 DI-06 DI-07 DI-08 DI-13 | Cancel /calc before inserting, retry and accept once. Repeat with a picker failure, Escape, a double tap, changed focus, peer switch and obsolete completion. | Untouched cancellation restores the original token exactly once. An outdated result cannot alter another owner. One successful result is visible before leaving. Preserve suffix, rich runs and existing grouped history. |
| R7.2-C | F07 F08 F09 | BM-03 BM-04 BM-09 BM-10 BM-12 BM-15 DS-09 | Select a word, then extend handles across three ordinary paragraphs. Wrap a styled selection with brackets. Exercise dictation, spelling, symbols, IME, gap double tap, inactive-row swipe in both directions, hold and reverse sweep. | Text actions affect the range alone. A real gap inserts one row. The one trailing grip sits inside the active row. Keep active typing, scrolling, native word hold and selection marks distinct from lift. |
| R7.2-D | F10 F15 F16 | DI-10 DS-02 DS-05 DS-10 DS-11 BM-07 | Try mixed bold, highlight, alignment, caption, heading, callout, clear and copy formatting. Indent the middle of a linked numbered list. Press Return twice. Use New Cell Block on a selected subtree, then dismiss its chooser. | Inspector reflects mixed values, preserves links and unaffected text and returns focus. List exit is deterministic. New Cell Block leaves one empty focused paragraph after the subtree. |
| R7.2-E | F13 | DS-12 BM-13 DI-06 | Exercise all existing separator weights and patterns after a Collection and inside A. Compare with a hard page break in both layouts. | Each rule stays on its writing surface and admits the next caret. Keep R6's separate break semantics. File 31 label counts alone cannot justify adding or removing a style. |

**Test leads** DocsInsertTests, DocsInsertionWorkflowTests, DocsWritingTests, DocsWritingRetrievalTests, DocsBlockOrganizerTests, DocsParityTests. Extend the mounted handler test with a suffix, cancel and stale callback. Attach feature-specific execution to later owners in file 37.

**Rollback and handoff** Restore just the changed command, text or selection handler. Keep R1 installation acknowledgements, R2 virtual position and R3 gesture separation. No blanket reset of stored RTF.

## R7.3 • Pages, cards, groups and toggles

Guard the identity of a block through navigation and movement. The same title, appearance or attachment file cannot identify a block. Preserve R3's explicit selection step and R6 print break.

**Start in** DocsPageFlow, DocsPageCard, DocsBlockOrganizer, DocsDirectBlocks, DocsInspectorSidebar, TextDocumentEditorView. Model references include TextBlocks and TextBlockPlan.

**Reference** F10–12, F14–15. V02, V05, V09, V30–32, V34–36, E6267, E6522, E6896. Inspect the insertion line, nested target and count badge separately.

| Work item | Workflows | Starting case IDs | Action | Expected behaviour and boundary |
|---|---|---|---|---|
| R7.3-A | F14 | BL-01 BL-02 BL-03 BL-07 BL-12 BL-13 IX-16 | Create /page to three levels, use identical titles, blank titles and a legacy Doc. Open from Outline and breadcrumb, navigate Back, then focus the original block. | Route uses stable IDs, shows the correct ancestry and restores scroll and selection. Edits on one child do not appear in a sibling or root. |
| R7.3-B | F14 | BL-04 BL-08 BL-14 BM-07 DS-14 | Convert Page to Card and back. Swipe previews, change cover, size and alignment, cancel, then apply. Duplicate a subtree with internal and external links. | Page and card remain a single owner. Cancel restores preview. A duplicate has fresh identities with internal references remapped and deliberate external targets retained. |
| R7.3-C | F10 F11 | BM-01 BM-02 BM-05 BM-07 BM-13 BM-14 BL-05 BL-10 | Select several siblings containing an image and table. Move between siblings, nest, lift out, scroll near an edge, interrupt, and attempt self, descendant, locked and invalid folded drops. Cancel deletion. | Show a single lift preview and clear between/inside feedback. Reject illegal drops and restore IDs, scroll and order on cancel. Commit once on release. No saved updates for each drag tick. |
| R7.3-D | F12 F15 | BM-06 BM-08 BL-06 BL-11 BL-15 AC-10 | Fold nested toggles and headings with hidden attachments, a break and a Table placement. Group, ungroup, move and reopen in both Docs layouts. | Hidden descendants retain order and ownership. Unfold restores the right flow, links and selection. No leaked images, duplicate sheets or orphaned content. |

**Test leads** DocsPageTests, DocsBlockOrganizerTests, DocsInsertionWorkflowTests, DocsBreakR6Tests, TextBlockMoveTests, TextBlockIntegrationTests. Add a duplicate-title nested move with an interrupted lift.

**Rollback and handoff** Back out only the affected Docs routing or manipulation change. Preserve existing IDs, link targets and older readers. Do not reassign owners to mask a layout issue.

## R7.4 • Page styles, templates and viewing modes

Keep transient preview, saved local style, applied page design, reusable content template and reading preference separate. Preserve child overrides and explicit Daily creation. Do not change global Library appearance.

**Start in** DocsPageStyle, DocsPageStyleDock, DocsStyleGallery, DocsSavedStyles, DocsPageCard, DocsStylePanel, TextDocumentEditorView. Model references include TextPageStyle and TextBlockTemplate.

**Reference** F16–18, F35 for template handoff. V07, V35, V39, V51–52, L04–05. Read Q6 title boundary tests and the Q5 Daily default decision.

| Work item | Workflows | Starting case IDs | Action | Expected behaviour and boundary |
|---|---|---|---|---|
| R7.4-A | F16 F17 | DS-04 DS-05 DS-06 DS-13 DS-16 | Open Page Style from title and body. Preview paper, contrast, spacing, palette, cover crop and separator while content remains visible. Cancel by dismissal, reopen and Apply. Use 49, 50, 51, 99, 100 and 101 graphemes including emoji. | Preview causes no permanent write. Cancel restores the original, Apply changes one target and records appropriate history. Apply the tested title tiers through 50, through 100, then above 100. Check wrapping and readability in narrow panes. |
| R7.4-B | F17 | DS-17 DS-13 DS-06 | Save, rename, reject duplicate names, reset and delete a local style. Reapply to a page with a photo. Set the default, create a blank Doc in Folders, then a template and an explicit new Daily. | A named style cannot leak a photo, filename or crop into another Doc. Default affects only its approved creation route. No rewrite of existing Docs, Library creation or Daily defaults. |
| R7.4-C | F17 F35 | TK-01 TK-02 TK-03 TK-04 TK-05 TK-06 TK-20 WD-07 WD-08 | Find a template, preview and cancel, insert twice into empty and occupied bodies, then try a deleted source, missing image and stale destination. Include nested pages, formulas and external links. | Each instance owns independent blocks, remapped internal links and deliberate references. Preserve neighbouring anchors, template source and the draft on failure. Pass new-day application to R7.8. |
| R7.4-D | F18 | WD-01 WD-02 WD-03 DS-01 DS-03 DS-08 DS-14 | Toggle Focus, Reading, Pages, Pageless and zoom with selection, recording, outline and keyboard. Enter and leave a child in both panes. | Exactly the intended chrome changes. Reading permits copying without mutation. Restore scroll, selection, inspector and recording controls. No layout preference becomes document content. |

**Test leads** DocsPageStyleFocusTests, DocsParityTests, DocsPageTests, DocsTasksAndDailyTests, TextBlockTemplateTests, TextPageStyleTests. Cover cancel after preview in an inherited child and a pre-existing Daily.

**Rollback and handoff** Revert the specific draft, creation or display path. Keep existing style values, templates, cover assets and defaults readable.

## R7.5 • Ordinary tables, page cells, formulas and calculations

Work through the rows in sequence. Keep a plain grid distinct from a Collection view. Use only the Docs table surface. The model and canvas are dependencies to inspect. A suspected shared defect needs separate authorization before changing shared behaviour.

**Start in** DocsTableGrid, DocsTableBar, DocsTableFormat, DocsTableInspector, DocsTableTypography, DocsCellTraits, DocsCellSlash, DocsCellPage, DocsFormulaBar, DocsFormulaBuffer. Model references include TableFormula, TableFormulaDraft, TableOperations, TableReferences, TableCalculation.

**Reference** F21–27, A12. V15–19, V27 for Collections only, E6613, E6737, E7169, E7421. V16 at 13.00, 13.45 and 14.90 s shows adjacent menu changes. R6104 is an insertion regression. Retain separate test data for DT-15.

| Work item | Workflows | Starting case IDs | Action | Expected behaviour and boundary |
|---|---|---|---|---|
| R7.5-A | F21 | DT-01 DT-07 DT-09 DT-10 DT-11 DT-12 DI-04 | Use /table, /3x4, /1x1, /9x9, invalid sizes, chooser, Cancel and existing XLSX import. On a separate 28-column fixture reach Z9 and AA10. Try Tab, Shift-Tab, Return, Escape, resize and lock. | Grid stays in flow and aligned to margins. Show A1, row numbers and column letters. Local pan and editable cell stay clear of the keyboard. A cancelled import preserves the original input. |
| R7.5-B | F22 | DT-02 DT-03 DT-06 DT-13 DT-17 DT-18 DT-19 DT-21 | Compare single, reverse rectangle and sparse selections on first, last, blank and protected cells. Drill into styles, number formats, header, borders and colours. Move, sort, clear, undo and delete. | Keep the cell visible beside the anchored popover, flip at edges and step Back one level. Mixed values and locked boundaries remain accurate. Clear content, clear style and delete structure differ. |
| R7.5-C | F24 | DT-24 DT-10 DT-18 | Run all C01–C13 in editable and invalid contexts. C01–04 insert rows or columns, C05 opens Formula, C06–09 move rows or columns, C10–11 delete, C12 clears content, C13 clears styling. Try /ins, cancel C05 and change the target under an open menu. | Only legal cell commands execute against the captured grid and cell. Keep suffix and formula draft when cancelled. Reject stale actions. Never dispatch body slash commands or affect canvas tables. |
| R7.5-D | F25 | DT-04 DT-05 DT-14 DT-15 DT-16 | Start with = and with C05. Use A1=10, B1=20, C1=30, D1=14. Select Range for SUM(A1:C1) and Select Cells for SUM(A1,B1,D1). Reverse, toggle, clear and replace a token. Test V1 on a sufficiently wide grid. Check all 27 formula help tokens from files 19 and 31. | Expect 60 and 44 on this fixture. Keep the original DT-15 fixture unchanged. Keep operands, live input and suggestions visible. Distinguish constants and directions from functions. Check quotes, duplicates, cycles, bad references, imported expressions, row edits, cancellation and reopen. |
| R7.5-E | F23 | DT-20 DT-21 DT-22 DT-23 | Convert cell text into a page title. Copy twice, edit a copy, then link explicitly. Overwrite an occupied cell with Cancel and Confirm. Test blank, numeric and formula-like titles. | Copies are independent by default. Linking is explicit. Preserve displaced pages in Outline and support Undo. Titles are text. SUM ignores them and COUNTA counts nonempty titles. Use a title fallback in flat output. |
| R7.5-F | F26 F27 | DT-03 DT-24 DT-12 | Summarize, scroll both axes, resize and move a summarized column. Test blank and error values, insert a row and attempt an out-of-range reference. | Footer follows the column identity, stays aligned and never increases data dimensions or enters formula references. F27 extensions remain research-only. Do not implement charts, merging, conditional formatting, cross-table references, scientific extensions or ink cells here. |

**Test leads** DocsTableTests, DocsTableInspectorTests, DocsCellPageTests, DocsFormulaTests, DocsInsertionWorkflowTests, TableFormulaTests, TableCellPageTests, TableOperationsTests, TableLayoutTests. Retain each C code and token outcome, even when only its help or syntax is verifiable.

**Rollback and handoff** Revert only the affected Docs grid, menu or formula entry path. Preserve formula source, page IDs, summary identities and all shared table semantics.

## R7.6 • Collections, records, views and summaries

Start from R5's compact selector and placement preferences. A placement points to a shared source. Changing the visible view locally must not silently edit the other placement's preferences. Editing an actual record must reach all valid projections.

**Start in** DocsCollectionStart, DocsCollectionCard, DocsCollectionViewSetup, DocsCollectionInlineStore, DocsCollectionPlacement, DocsCollectionMenus, DocsCollectionTable, DocsCollectionGallery, DocsCollectionBoard, DocsRecordPage, DocsRecordDraft, DocsRecordCover, DocsRecordFields, DocsRecordProperty. Inspect CollectionViewEvaluator, CollectionSummary and CollectionRelations.

**Reference** F28–29, F32–33, A08–11. V21 at 10.40–12.30 s, V22–23, V25–28, V42, R5880, IMG_0718, L10, L12. Compare measured occupied rows and the New tile before inferring excess height.

| Work item | Workflows | Starting case IDs | Action | Expected behaviour and boundary |
|---|---|---|---|---|
| R7.6-A | F28 | DI-05 DT-08 CL-96 CL-97 CL-98 CL-102 CL-107 | From an empty state try +, slash and search for Table, Gallery and Kanban. Link the same view twice. Test suggested names, duplicate rejection, creation failure, reorder, hide tabs, delete a saved view, retry and relink. | Open compact setup near its source. No duplicate picker. Show one intended placement, proper icon and recovery on missing data. Reorder survives reopen without mutating shared Library view order. |
| R7.6-B | F29 | CL-40 CL-42 CL-43 CL-44 CL-45 CL-104 CL-105 | Try cover selection, empty groups, hidden lanes and multiple choice memberships. Change Gallery width, move a card, then cancel or reject a stale drop. Compare layout fullscreen and inline. | Show the actual target lane while dragging and roll back on rejection. No duplicate record or mistaken container lift. Resizing recomputes columns and the following caret. |
| R7.6-C | F32 | CL-46 CL-47 CL-51 CL-52 CL-53 CL-99 CL-100 CL-101 CL-106 | Open a record from each layout, set and cancel a cover via slash, edit title, plain body, field icons, choices, numbers, contacts, dates and relations. Inject a concurrent edit, invalid value, cyclic link and missing target. | Use the correct stable field and record. Cancel keeps the draft, a conflict never overwrites the newer value, and success returns to the original row. Rich nested record bodies and shared schema changes are held under Q7-01. |
| R7.6-D | F33 | CL-55 CL-56 CL-57 CL-58 CL-59 CL-60 CL-103 CL-107 DS-16 | Use values 12, 13, 14, 15, 16 and blank. Filter at least 14, then add live search. Compare Matching and All. Hide and show the calculation row, change grouping and move fields. | Before live search expect three matching values, sum 45 and all numeric sum 70. Check empty handling. Toggling the footer preserves its operations. Keep the number gutter, header and summary aligned across both axes. |
| R7.6-E | F28 F33 | CL-38 CL-50 CL-61 CL-71 CL-92 CL-103 CL-107 | Measure header, selector, optional tabs, body, Add, footer and next caret with 0, 1, 3, 4, 6 and 30 records. Check grouped, filtered, large type and after rotation. Preserve larger profiling fixtures for R7.11. | No unexplained reserved body, clipped Add tile or blocked next paragraph. Account separately for measured versus estimated size. A fixed small cap cannot substitute for adaptive layout. |

**Test leads** DocsCollectionR5Tests, DocsCollectionStartTests, DocsCollectionInlineTests, DocsRecordPageTests, DocsRowsAndMediaTests, CollectionViewTests, CollectionSummaryTests, CollectionRelationTests. Include two placements and an external revision in one check.

**Rollback and handoff** Roll back Docs presentation or routing alone. Retain R5 preferences, shared records, existing views and relation identities. Leave shared editor changes out of scope.

## R7.7 • Images, files, sketches and private Whiteboards

Distinguish the placement, its shared asset bytes and the page that owns it. One image can appear twice. A bounded sketch, private Doc board and deliberate link to a standalone Whiteboard have separate lifecycles.

**Start in** DocsMediaAndLinks, DocsPhotoRows, DocsSourceAndSketch, DocsPrivateBoardStore, DocsDirectBlocks, DocsPageFlow, TextDocumentEditorView. Inspect the R4 Docs path in NoteEditorView and DocsPrivateBoard rules.

**Reference** F30–31, F36–37, A07 and A16. V12–13, V37–38, V40 at 6.50–8.35 s, V41, V44–45, R6104 around 42 s. Use the page-specific sketch and selection complaints in file 32.

| Work item | Workflows | Starting case IDs | Action | Expected behaviour and boundary |
|---|---|---|---|---|
| R7.7-A | F30 | BM-11 BM-14 BM-16 DS-15 DI-07 | Insert the same photo twice, scroll over an unselected photo, select then move, pair, swap and split. Try Fit, Fill, caption, crop, markup, rotate, replace and cancel while narrowed. | New media stays inside margins in document order. Only the chosen placement moves. Selection precedes drag. Undo restores the original asset and caption. Preserve legacy wrapping on older items. |
| R7.7-B | F31 | DI-03 DI-07 DI-12 BM-17 | Try Files, PDF, multi-page scan, audio, video, link and excerpt via + and slash. Check denied access, oversized file, picker cancel, preview failure, write failure, offline playback and a late callback after leaving A. | Preserve the draft and captured bytes on failure. Confirm native playback or a clearly identified fallback. No automatic private URL fetch or focus theft. Distinguish a saved local attachment from a remote link. |
| R7.7-C | F37 | AC-13 BM-17 BL-05 | Create a sketch between two paragraphs of the grandchild. Edit, erase, undo and move it. Fold A, visit B and root during save, return, delete and undo. | Only its owning page shows the sketch. One bounded preview follows its paragraph without covering text. Preserve Pencil appearance, original bytes and movement without changing handwritten tools. |
| R7.7-D | F36 | AC-07 AC-08 AC-09 BM-17 IX-19 | Put a new private board and an explicit reference to a normal board beside each other using identical titles. Open, edit, return, cancel, duplicate and remove the private placement. Inspect stale preview and missing payload handling. | New board stays private to its Doc. No independent Home item, search hit or fallback to a standalone board. Return to Text clears tools and safe areas. Keep normal links and standalone contents untouched. No migration. |

**Test leads** DocsRowsAndMediaTests, DocsMediaAndLinksTests, DocsSourceAndSketchTests, DocsPrivateBoardHostedTests, DocsPrivateBoardTests. Include a stale callback from A after entering B and same-asset independent placement IDs.

**Rollback and handoff** Withdraw only the affected Docs action or preview. Preserve R4 reader, payload reachability and old links. Do not delete assets, adjust global indexing or change canvas code.

## R7.8 • Tasks, Calendar, Daily Notes and Quick Entry

Use file 32 H01–H24 as route leads. Record source, destination, available action, create policy, failure and return for each. Split protected Home paths from active Docs paths. Keep the Q5 civil-day decisions and local reminder behaviour.

**Start in** DocsPlanning, DocsTasksAndDaily, DocsCalendarView, DocsCapture, DocsQuickEntry, DocsFolderBrowser, DailyNoteSheet, DocsInspectorSidebar. Model references include TextBlockTask, TextBlockDay and TextBlockReminder.

**Reference** F34–35, A13. V11, V48–52, L05, L13. Existing Home New Task opens Calendar, Search Notes routes to All Notes and today's shortcut tries the first day match. Record these as protected differences. Do not change or advertise them as matched.

| Work item | Workflows | Starting case IDs | Action | Expected behaviour and boundary |
|---|---|---|---|---|
| R7.8-A | F34 F35 | TK-19 TK-21 DI-03 DI-11 | From a child, Docs sidebar and task inspector compare new task and Quick Entry. Use the current shortcut and visible menu. Capture text, link, task and photo to a child, another Doc or a date. Change or delete the destination before saving. | Show destination and return to the correct pane. No fallback to root, duplicate entry or lost draft on failure. Check shortcut conflicts before proposing any additional binding. No Home rewiring. |
| R7.8-B | F34 | TK-07 TK-08 TK-09 TK-10 TK-11 TK-12 TK-22 IT-01 IT-02 | Create one task with Monday scheduled, Tuesday reminder and Friday deadline. Give another task the same name. Inspect all three days, combine two dates, then complete, undo, move and reschedule while a refresh is pending. | One source identity, one row per applicable civil day and distinct badges. Preserve strict Today, Due Only and Reminder Only semantics. A stale scan never reverses a newer edit. |
| R7.8-C | F35 | WD-04 WD-05 WD-06 WD-09 WD-10 WD-11 WD-12 WD-13 | Try /date, /today, date badge, Calendar grid, day arrows, task result and Quick Entry across midnight, DST, leap day and timezone changes. Supply two same-day notes, an unreadable day and a missing target. | Browse never creates a duplicate. Offer explicit choice when ambiguous and retry on load failure. Preserve old prose, live day link, originating page and return route. |
| R7.8-D | F35 | TK-02 TK-20 WD-07 WD-08 IT-03 IT-04 | Set a Daily default, explicitly create a day, revisit an existing one, try blank override and a missing template. Move a nested task to the day and interrupt the destination write. | Apply a template only once on explicit creation. Preserve original content, surrounding paragraphs and task source on failure. Record partial cross-document outcomes honestly. |
| R7.8-E | F34 | TK-13 TK-14 TK-15 TK-16 TK-17 TK-18 | Exercise existing reminder status, denial, stale notification target, reschedule and completion with available test doubles. Separate available Docs routes from H23–24 external routes. | No false success or duplicate alerts. Inbox persistence, recurrence and completion series, new calendar or reminders access and new permissions remain outside R7.8. Keep H23–24 as boundary records. |

**Test leads** DocsPlanningTests, DocsTasksAndDailyTests, DocsProjectWorkflowTests, DocsInsertionWorkflowTests, TextBlockTaskTests, TextBlockDayTests, TextBlockReminderTests. Include two sources on one day and failed task capture.

**Rollback and handoff** Revert the affected Docs capture, projection or day navigation. Preserve stable task IDs, reminders and dated notes. No reassignment to an invented Inbox.

## R7.9 • Code blocks and mathematics

Preserve the editable source when highlighting or rendering fails. Q6 reported six code languages and block equations. Inventory the active list before treating a label as an available renderer.

**Start in** DocsSourceAndSketch, DocsInsertPicker, DocsWriting, TextDocumentEditorView, DocsExportPayload. Inspect model DocsSourceAndSketch and TextBlockContent.

**Reference** F38. V46–47, E7040, E7849, file 31 technical probes, prior D12–13. A native diagram string alone cannot establish interactive support.

| Work item | Workflows | Starting case IDs | Action | Expected behaviour and boundary |
|---|---|---|---|---|
| R7.9-A | F38 | AC-01 AC-02 AC-06 AC-14 | Insert code next to emoji and list items. Change language, paste spaces, tabs, comments, numbers and slash characters. Compare wide and narrow panes, copy, cancel, return to the following line and reopen. | Keep whitespace, literal content and source across highlight changes. Preserve keyboard focus and horizontal readability. Do not fire ordinary slash commands in literal code. |
| R7.9-B | F38 | AC-03 AC-04 AC-14 | Insert and edit a block equation with scripts, Greek symbols, nested fractions and a malformed expression. Cancel a second edit, duplicate into a child and change appearance. | A parse failure exposes recoverable source. Earlier valid content and neighbouring runs remain intact. Undo restores one edit. Verify actual output and accessibility separately. |
| R7.9-C | F38 | AC-05 AC-11 AC-12 IX-01 | Move technical content through a template and search. Compare supported local PDF, RTF and Markdown representations with the original. Record unsupported previews explicitly. | No source loss from fallback. Hand formatting differences to R7.10. Expanded language engines, inline math rendering, Mermaid and third-party renderers require a separate decision. |

**Test leads** DocsSourceAndSketchTests in hosted and package suites, DocsWritingRetrievalTests, DocsScopedExportTests, TextBlockContentTests. Test malformed source with a successful later edit.

**Rollback and handoff** Restore the prior Docs renderer or editor action while retaining all saved source and readable fallbacks.

## R7.10 • Existing import and export workflows

Limit this to the ordinary Docs operations in Q8, R6, F39 and IT cases. No export-integrity release policy, new archive or verification system, retention, restore campaign or changes to the shared backup machinery. Keep the distinction between document preview, complete Collection export and editable note clear.

**Start in** DocsExportSheet, DocsExportSource, DocsExportPayload, DocsExportAssets, TextContentRenderer, DocsCollectionCard. Read model DocsExport and CollectionExport, Library/CollectionExportSheet and DocumentIO import/export entry points as dependencies only.

**Reference** F12, F39–40, A14. V29, V43 and the local Craft Handbook PDF as a structural example of nested output. Use R6 tests and Q8 scopes. Keep recorded risk about optional asset reads and external Collection references open, with no new release rule.

| Work item | Workflows | Starting case IDs | Action | Expected behaviour and boundary |
|---|---|---|---|---|
| R7.10-A | F39 | IT-07 IT-08 DS-07 | Use the duplicate-title fixture with A, a grandchild, B, cover and a long table. Compare text selection, block, child, child with descendants, root alone and whole Doc. Change scope during loading, remove a target and cancel. | Preview and output agree about owner, order, child links and eligible attachments. The B sentinel never appears in an A-only export. Missing owner cannot broaden the selection. |
| R7.10-B | F12 F39 | IT-08 IT-10 AC-10 AC-11 DS-12 | Compare Letter and A4, portrait and landscape, hard breaks, child boundaries, image pair, captions, code, long tables and embedded files. Inspect ordinary PDF page order and link targets, supported print preview, HTML and Markdown markers. | Preserve R6 coalescing and opt-in child page starts. Report clipping, unavailable readers and unsupported interactivity separately. Keep the private board label policy in ordinary exports. |
| R7.10-C | F39 | IT-05 IT-06 IT-09 CL-82 CL-83 CL-84 CL-85 CL-86 | Test previews off, on and invalidated by a saved change. Compare a filtered Collection with 21 records, 9 fields and a 161-character value against its separate complete export option. | Disclose preview limits of 20 records, 8 fields and 160 characters, omitted content and saved-filter scope. The separate Complete Collection route has its own JSON/CSV behaviour. Never silently attach hidden data or change that shared route. |
| R7.10-D | F39 F40 | IT-04 IT-07 IT-10 BK-13 | Exercise existing Docs Markdown, HTML, RTF, text, image and TextBundle options, available import routes and picker cancellation on disposable files. Review unsupported output labels and scope disclosures. | Record supported output, flattened content, sidecar assets and unsupported routes per format. DOCX input does not imply a Word writer. F40 history, BK-13 recovery proposals and any new backup work remain held. |

**Test leads** DocsBreakR6Tests, DocsExportTests in both targets, DocsScopedExportTests, CollectionExportTests. Prefer small fixture assertions on existing formats, selected scope, cancellation and R6 breaks. Respect current privacy defaults.

**Rollback and handoff** Revert only the Docs presentation, formatting or importer handoff change. Preserve existing file formats, export options, consent and R6 markers. No release decision.

## R7.11 • Input, accessibility, Split isolation and performance

Review R7 feature interactions and local performance evidence only. This sub-phase does not open R8, initiate an integrated iPad review or request owner testing. Keep separate native windows unverified. Do not change deployment settings.

**Start in** DocsNavigationRail, DocsSplitBridge, DocsDirectBlocks, DocsQuickTap, DocsInsertPicker, DocsTableGrid, DocsCollectionCard, TextDocumentEditorView. Inspect existing input and accessibility hooks in each authorized feature.

**Reference** F41–42 and related cases. Use the prior Q1–Q9 capability records and file 27. File 21 is an integration inventory only. R8 retains its own untouched acceptance cases.

| Work item | Workflows | Starting case IDs | Action | Expected behaviour and boundary |
|---|---|---|---|---|
| R7.11-A | F41 | KA-01 KA-02 KA-03 KA-05 KA-07 DS-08 | Walk keyboard focus through active controls, marked input, Escape, shortcuts, menus and Reading. Interleave text, task, table and object actions with Undo and Redo. | Close the topmost eligible control, keep composition intact and return focus to its owner. Reading stays read-only. No swallowed keys, duplicate histories or unexpected edits. |
| R7.11-B | F41 | KA-04 IX-11 IX-12 DS-08 BM-08 | Check labels, focus order, accessible equivalents for drag, contrast, large type, RTL, pointer affordances, Reduce Motion and keyboard obstruction in affected views. | Each operation remains reachable. Cancel preserves the target. Reduced motion conveys the same selection and final state. Unavailable physical evidence stays open. |
| R7.11-C | F41 | KA-06 IX-19 DS-01 DT-09 | Swap or resize panes during lookup, drag, picker and dismissal. Include both mixed Docs/handwritten positions as regression controls. Compare owner, scroll, selection and last edit. | No cross-pane write, shared gesture theft, hidden grip or changed handwritten behaviour. Preserve original Split drawer, ratio and peer undo history. Leave system windows alone. |
| R7.11-D | F41 | ST-01 ST-02 ST-03 ST-04 ST-05 ST-06 CL-38 CL-50 CL-61 | Use disposable large text and Collection fixtures at 5k, 10k and 50k records where supported. Measure first view, filtering, scroll, save count, peak memory and cancellation against the same baseline and configuration. | Report the environment, units and measurements. No performance claim without comparable data. Keep existing bounds and no per-frame document writes. Record unavailable profiles without starting R8. |
| R7.11-E | F42 | KA-08 | Check existing in-app sharing, local drag/drop fallback and layout under resizing. Record capability limits separately from actual execution. | No new extensions, entitlements, external dispatch, widgets, Siri or window project. Finish with a factual R7 status and stop for the owner. |

**Test leads** DocsAcceptanceTests, DocsProjectWorkflowTests, DocsNavigationStateTests, DocsParityTests, DocsInsertionWorkflowTests, TextBlockStressTests as applicable. Keep mandatory automated regressions separate from the held integrated review.

**Rollback and handoff** Revert the isolated Docs control or performance change if it alters another surface. File the remaining per-feature evidence. Stop without opening another phase.

## Evidence and resumption

In the external folder, file 36 has one row per journey. Its fields distinguish activity, candidate commit, automated evidence, Apple evidence and physical verification. File 37 is an index into other ledgers, with one-based data row numbers excluding headers. Recheck by stable key if ordering changes. It is a routing aid only. An old F, GAP, command, context or proposed feature is never automatic authorization. Files 11, 12, 19, 24, 31 and 32 retain their original history.

1. At start, record owner authorization, base SHA, actual dirty paths, first pending row, affected case IDs, baseline behaviour and rollback. Choose a concrete reproduction with a reference. Check the same inputs and pane before and after each change. Keep sensitive material local.
2. In file 36 use Planned, In progress, Blocked, Deferred, No change needed or Implemented. Log separate test results with environment as Passed, Failed or Unverified. A no-change outcome still needs evidence. Record any held portion in the open evidence field. Do not convert tests to Passed simply because implementation is finished.
3. Append a row to file 09 for each session. Preserve all earlier evidence. In file 11 update only applicable cases with observed new results, recording superseded details in the session log before overwriting anything. Do not repurpose case IDs or modify protected outcomes. Missing hardware remains Unverified. Keep file 01 current at handoff.
4. Update affected repository briefs, newest handover entry with full IDs and the implementation note for that sub-phase. Record command, configuration, first failure, fix, actual outcome, pending evidence, rollback and next exact action. The shared plan stays stable. If the owner changes it, update both the repository and file 35 together. Keep the private ledgers outside Git.
5. Run the full applicable regression policy from the project root. Windows portable check is `& D:/Softwares/Python/python.exe -B Regression/check.py`. Run `git diff --check HEAD` and inspect untracked and staged files. On a configured Mac use `python3 Regression/check.py --full`, `python3 Regression/table_tests.py -c debug` and `python3 Regression/table_tests.py -c release -Xswiftc -enable-testing`. Inspect individual cases and skips in both configurations. Report missing tools explicitly. Local checks cannot certify native rendering. No pushes to trigger CI.
6. After authorized implementation and review, commit only completed work for the requested sub-phase locally, for example `[Phase: R7.1] Repair Docs navigation and search`. Verify with `git rev-parse HEAD`, `git show --stat -1` and `git status -sb`. Record the full SHA externally after committing. Never guess a forthcoming SHA or amend an unrelated commit. If no code change is needed, record the verified baseline honestly.
7. Stop at the requested sub-phase boundary. After R7.11 provide the R7 record only. The four approval holds remain in effect until the owner explicitly changes them.

A useful last line for every session is “Resume R7.x, row R7.x-Y, fixture, first unverified step, expected observation, evidence location and exact blocker.” This tells the next agent what to do even if the prior session stopped mid-row.
