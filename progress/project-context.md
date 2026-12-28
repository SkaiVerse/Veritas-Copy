# Veritas project context

## Docs Phase 06 · 2026-12-28

`DocsCollectionPlacement` adds `inspectPending` and `createDirect`, powering form-free starter creation for modern Docs `/collection`, `/gallery`, `/kanban` in `TextDocumentEditorView.startDirectCollection` (while Classic keeps `DocsCollectionStart`, and `CollectionPlacementSheet.manager` adds `Link Existing Collection…` and inline `Pending Recovery`). `DocsCollectionCard` and `DocsCollectionExpanded` guard post-save placement-switch failures in `commit(..., switchToNewView: true)` to surface `uiState.returnBanner` without duplicating saved views, and align expanded tabs/menu with placement-local `viewOrder`. `DocsCollectionInlineStore` adds `DocsRecordOrigin` (placement, view, record, group occurrence, row, horizontal offset, search, collapsed groups, pane) propagated across all record entry/return paths with pane-checked saves and filtered-out `returnBanner` feedback. Rich nested record bodies stay disabled (`CollectionModel.currentSchemaVersion = 5`) per [docs-record-body-contract.md](docs-record-body-contract.md). `DocsCollectionTable` pins the `#`/`1..N`/`+` gutter horizontally inside one `ScrollView(.horizontal)` (`DocsTableHScrollOffsetKey`, `DS-16`) and shows `MATCH`/`ALL` scope next to summary values. Table/Gallery/Board distinguish zero-search vs filter-empty vs truly-empty vs all-hidden lanes with `Clear Search` preserving saved filters; Kanban clears drag state in `.onDisappear`; `DocsCollectionSizing.height` accounts for empty tables, Gallery `Add` tile, preview modes, hidden-lane notices, and banners. See [Phase 06 checks](../Regression/README.md#docs-phase-06).

## Docs Phase 05 · 2026-12-28

DocsTableGrid adds adaptive light/dark/custom paper selection tint and rules (`selectionTint`, `ruleColor`), `visibleContentRect` clipping below the sticky column rail, `DocsGridOrigin` re-registration on `updateUIView`, and `finishDrag()` on keyboard change. DocsTableInspector dims disabled rows/tiles (`DocsInspectorDimming`) under `.buttonStyle(.plain)`. DocsTableBar routes axis insert/move through `DocsTableEdit.run` to preserve selection identities. `VeritasTableObject.applyGrid(from:)` now preserves `docsColumnIDs` and `docsColumnSummaries` (fixing silent summary-footer drops from `DocsTableBar`). DocsFormulaBar becomes draggable over the active pane using the shared `DocsStyleScope.clamp` grip pattern with zero reflow and adds bounds checks on `buffer.pick` highlighting. DocsTableFormat syncs `effectiveFontName` with `docsCode` and clears `docsCode` when choosing a font face. DocsCellSlash preserves all 13 `C01–C13` codes while adding `DocsCellSlashEntry` / `filteredEntries` / `acceptsPage` for `/page` routed to `applyCellPageSlash` -> explicit-open `createCellPage`; `createCellPage`, `copyPageCells`, and `replaceCells` clear `editingTableCell`, `isFormula`, and `spreadsheetFormula` on page-cell assignment. See [Phase 05 checks](../Regression/README.md#docs-phase-05).

## Docs Phase 04 · 2026-12-28

DocsPageFlow adds `DocsPinnedJump` (pinned Find/Outline target preserved across width reflow) and `DocsPageEntryRoute` (unified child/card/cell/record entry & return contract, adapted from `DocsCellOrigin.entryRoute` with zero schema change). TextBlockJump adds optional `highlightRange`. DocsInspectorModel/Sidebar show `"Empty Toggle"` fallback, active-route highlight (`activePath`), distinct `"BODY & ATTACHMENTS"` / `"COLLECTION RECORDS"` scopes, contextual occurrence snippets, and `"Match k of n"` labels. DocsPageStyle adds `restoreInitial()` and preserves legacy `.tight` spacing on `resetToOriginal()`. TextDocumentEditorView pins jumps before rail close (including Reading reflow), preserves exact occurrence selection in `Coordinator.jump`, removes implicit `route.reveal(..., enter: true)` from inline `/page`, `/card`, and `createCellPage` (explicit-open decision), resolves `showHeading` by block ID first, and clears `pageDraft`/`pinnedJump` on document swap. See [Phase 04 checks](../Regression/README.md#docs-phase-04).

## Docs Phase 03 · 2026-12-28

DocsPageFlow models toggle states (`DocsToggleState`), depth-derived vertical guides (`DocsSectionGuide`), atomic placeholder detection, branch/nested-fold helpers and interruptible `DocsFoldMotion`. DocsInsertPicker allows blank inline toggle titles without persisting placeholders while preserving non-empty validation for pages, cards, groups and classic toggles. DocsPhotoRows adds explicit `pair(dragged:beside:trailing:images:visible:)` reuse. DocsDirectBlocks adds gap-bridging `sweepRow`, entry fade, empty-exit cleanup, indented horizontal guides with hollow anchor ring, gated photo-beside vertical bar targets, `paperBackground` dimming, clamped edge-scroll `dt`, `route` ownership, `holdsResizeLock`, `willResignActive` and `deinit` cleanup. TextDocumentEditorView wires scoped `toggleSection`, `sectionFold` `CATransition`, suppressed-highlight filtering, continuous `blockSwipe`, `.page` tile hold pickup, `pairDirectPhoto`, closed-target move routing (`revealFocus`/`focusOverride`), `invalidDestination` no-op handling and `hadDirectLift` disappear cleanup. See [Phase 03 checks](../Regression/README.md#docs-phase-03).

## Docs Phase 02 · 2026-12-28

TextDocumentEditorView owns sheet layout, break delivery and rich paste. DocsPageFlow resolves block-relative viewport anchors. DocsStylePanel checks the captured selection. DocsInsert and DocsCellSlash keep body and grid commands separate. See [Phase 02 checks](../Regression/README.md#docs-phase-02).

**[Docs Phase 01](handover.md) · 2026-12-28.** File presentation and keyboard return are pane-local in TextDocumentEditorView, DocsInsert and TableCellTextEditorView. DocsHistoryWindow bounds the shared text and object timeline. DocsExportSource, DocsExportSheet and DocsExportPayload pin each export to its captured selection, note and saved views.

[Docs R7.11](docs-r7.11.md) completes the R7 sub-phase series (`R7.1`–`R7.11`, all local, not pushed), audits `DocsNavigationRail`, `DocsQuickTap`, `DocsSplitBridge`, keyboard/undo/stress suites, and all 15 `withAnimation` calls in `App/Sources/Editor/Docs*.swift`, gates `DocsDailyTasksCard` on `accessibilityReduceMotion` (`R7.11-B`), and adds 3 regression tests (`DocsAccessibilityAndSplitR711Tests`). Protected surfaces and all four owner holds stay untouched.

[Docs R7.10](docs-r7.10.md) audits `DocsExportSource`, `DocsExportAssets`, `DocsExportPayload`, `DocsExportSheet`, and `DocsExport` (`R7.10-A`–`D`), adds the missing `160 characters per value` disclosure in `DocsExportSheet`, and adds 3 regression tests (`DocsExportR710Tests`). Shared backups, `CollectionExportSheet`, Handwritten Notes, Standalone Whiteboards, Library, Home Quick Actions (`GAP-10`), and shared tags remain untouched.

[Docs R7.9](docs-r7.9.md) audits `TextBlockContent`, `DocsSourceAndSketch`, `AdvancedTextContent`, `TextContentRenderer`, `DocsExportPayload`, and `DocsExportSheet` (`R7.9-A`–`C`), resets stale `copied` badge on `source`/`language` change in `DocsCodeEditorSheet`, updates Markdown export in `DocsExportPayload` to reuse `TextBlockContent.code`/`equation` `.markdown`, and adds 3 regression tests (`DocsSourceAndMathR79Tests`). Handwritten Notes, Standalone Whiteboards, Library, Home Quick Actions (`GAP-10`), and shared tags remain untouched.

[Docs R7.8](docs-r7.8.md) audits `DocsPlanning`, `DocsCapture`, `DocsQuickEntry`, `DocsCalendarView`, `DailyNoteSheet`, `DocsTasksAndDaily`, `TextTaskEditor`, `TextTaskAlerts`, `TextTaskList`, and model task/day/reminder types (`R7.8-A`–`E`), clears stale page-load errors on `owner` switch in `DocsQuickEntry`, adds deterministic `DocsPlannedTask.ordered(on:rows:zone:)` for `DocsCalendarView.plannedWork`, rejects blank titles on non-remove saves in `DocsTaskDetailsSheet`, and adds 3 regression tests (`DocsPlanningR78Tests`). Handwritten Notes, Standalone Whiteboards, Library, Home Quick Actions (`GAP-10`), and shared tags remain untouched.

[Docs R7.7](docs-r7.7.md) audits `DocsPhotoRows`, `DocsPrivateBoard`, `DocsPrivateBoardStore`, `DocsMediaAndLinks`, and `DocsSourceAndSketch` (`R7.7-A`–`D`), adds a `Task.isCancelled` guard in `DocsTemplateGallerySheet`, and adds 3 regression tests (`DocsMediaR77Tests`). Handwritten Notes, Standalone Whiteboards, Library, Home, and shared tags remain untouched.

[Docs R7.6](docs-r7.6.md) audits inline Collections, Gallery, Board, records, covers, and caches (`R7.6-A`–`E`), adds `accessibilitySize` single-column Gallery height sizing in `DocsCollectionSizing.height` / `DocsCollectionCard`, and adds 3 regression tests (`DocsCollectionsR76Tests`). Shared Library Collections, Handwritten Notes, Home, and shared tags remain untouched.

[Docs R7.5](docs-r7.5.md) audits Docs tables, cell slash (`C01–C13`), page cells, formulas, and summary footers (`R7.5-A`–`F`), fixes sparse-selection mixed-state detection in `DocsCellTraits`, hardens `DocsFormulaBuffer.insert(_:completing:)`, and adds 4 regression tests (`DocsTablesR75Tests`). `F27` extensions remain research-only. Handwritten Notes, Canvas tables, Library, Home, and shared tags remain untouched.

[Docs R7.4](docs-r7.4.md) audits `DocsPageStyle`, `DocsPageStyleDock`, `DocsStyleGallery`, `DocsSavedStyles`, `TextPageStyle`, and `TextBlockTemplate` (`R7.4-A`–`D`), releases stale cover bitmap state in `DocsCover` on removal, and adds 3 regression tests (`DocsStylesR74Tests`). `R7.4-B`, `C`, and `D` required no code change. Handwritten Notes, Library, Home, and shared tags remain untouched.

[Docs R7.3](docs-r7.3.md) audits `DocsPageFlow`, `DocsPageCard`, `TextBlockPlan`, and `DocsDirectBlocks` (`R7.3-A`–`D`), adds zero-height/invalid-zoom drop guards in `DocsDirectLayout.drop`, and adds 3 regression tests (`DocsStructureR73Tests`). `R7.3-A`, `B`, and `D` required no code change. Handwritten Notes, Library, Home, and shared tags remain untouched.

[Docs R7.2](docs-r7.2.md) audits all 7 core Docs writing, insert, boundary, and style-panel files (`R7.2-A`–`E`) and fixes mixed-selection Outdent/Indent disabling, stale contrast warnings in `DocsStylePanel`, and extended-sRGB `NaN` clamping in `DocsFormat.contrast`. `R7.2-A`, `B`, `C`, and `E` required no code change. Handwritten Notes, Library, Home, and shared tags remain untouched.

[Docs R7.1](docs-r7.1.md) audits all 14 modern Docs navigation, search, Quick Open, and inline-tag files (`R7.1-A`–`E`) and applies surgical fixes for `railNotes` tie-break sorting, empty-title VoiceOver labels, blank-query `find.match` reset, `findBodyLimit` reset on query change, `DocsFindRecords` / `TextBlockBacklinks` title/link/whitespace guards, and `inlineTagBar` Unicode ordering. `R7.1-C` required no code change. Handwritten Notes, Library, Home (`GAP-10`), and shared tags remain untouched.

[R7 feature plan](docs-r7.md) maps 50 Docs journeys to eleven separately authorized sub-phases, source entry points and regression cases. R6 at ba3d19a is the implementation baseline. The external repair handoff adds files 35–38 for the plan, active checklist, source-row index and launch prompt. R7.1 starts with the modern Docs navigation rail, search and tags. No implementation in this planning update.

[Docs R6](docs-r6.md) adds pure `DocsPageBreakLayout` for phantom-free Pages-mode sheet snapping, coalesces empty `.pageBreak` sections in `TextContentRenderer.pdfSections`, aligns HTML `.break` print CSS and Markdown `"<!-- pagebreak -->"` output in `DocsExportPayload`, and adds accessibility labels/`minHeight: 32` on `TextBreakCard`. Handwritten Notes, Standalone Whiteboards, Library, and R0–R5 remain untouched.

[Docs R5](docs-r5.md) adds placement-local `viewOrder`, `showCalculationRow`, and `showViewTabs` on `DocsPlacementStyle`, `DocsCollectionViewNaming`, compact `DocsNewViewPanel`, `DocsReorderViewsSheet`, and adaptive Gallery column-count height sizing in `DocsCollectionSizing`. Shared Library Collections, `CollectionViewDraft`, Handwritten Notes, and Standalone Whiteboards remain untouched.

[Docs R4](docs-r4.md) adds pure-Foundation `DocsPrivateBoard` / `DocsPrivateBoardRules`, optional `VeritasDocument.docsPrivateBoards` and `isPrivateDocBoard`, fail-closed `VeritasLibraryStore` / `VisionOCRIndexer` guards, `DocsPrivateBoardStore` / `DocsPrivateBoardCard`, single-commit private board creation inside Docs, and `NoteEditorView` `privateBoard: true` canvas hosting. Standalone Whiteboards, legacy links, Handwritten Notes, and Library remain untouched.

[Docs R3](docs-r3.md) adds pure `DocsActiveRowGeometry` shared by the active editing row band, trailing in-row grip (`DocsActiveRowGripButton`), reserved trailing text inset, selection-mode circle centers/sweep hit-zones, and swipe hit bands. `DocsDirectSurface` now separates hold-to-select from deliberate drag/lift and permits object-chrome hold while the keyboard is open. Table drags require prior selection on modern Docs. No shared model or handwritten changes.

[Docs R2](docs-r2.md) adds a transient DocsWritingBoundary between TextKit layout and the next edit. The coordinator supplies a visible object order and live offsets. DocsInsertion carries a reserved destination through a picker. DocsInsert owns command ordering. The stored model is unchanged.

[Docs R1](docs-r1.md) keeps the insertion operation through the existing TextKit bridge. DocsInsertionOrigin identifies a mounted edit, DocsBodyInstallation validates publication, DocsInsertionReveal targets the owning layout, and DocsMediaTicket separates attachment presentations. All are transient.

[Docs R0](docs-r0.md) extends the optional insertion observer with validation, explicit write, mounted load source, anchors, layout and gesture checkpoints. Only the disposable hosted workflows install the observer. DocsInsertionProbe lives in the regression target.

[Build 327](docs-q9.md#build-327) separates TextDocumentEditorView lifecycle work into editorDidAppear, editorDidDisappear and resetForDocumentChange. Keep the existing modifier order and one mounted editor.

[Q9 integrated review](docs-q9.md) links DocsProjectWorkflowTests to capture, persisted tags, task scans, record editing, scoped exports and both pane roles. The simulator inventory includes inline @MainActor test declarations. No Q9 production changes.

[Q8](docs-q8.md) captures DocsExportSource per pane. DocsExportPlan scopes descendants and media. DocsExportRows evaluates saved views on explicit consent. DocsExportPayload feeds the sheet and DocsExportAssets writes scoped TextBundles. No shared store changes.

[Q7](docs-q7.md) connects DocsViewTabs, DocsRecordPage, DocsCellSlashSession and DocsPhotoRows to checked placements and live paragraph geometry. BM-16 and BM-17 cover the photo lanes and media owners.

[Q6 writing, appearance and retrieval](docs-q6.md) connects DocsFindOptions, placed records and history to the modern inspector and editor. DocsSavedStyles stores device preferences. Only blank Folders Docs consume the default.

[Q5 Docs planning](docs-q5.md) adds Quick Entry, civil-day links, Daily defaults and a Calendar projection over saved and live task owners. TK-21, TK-22, WD-12, WD-13 and DI-13 cover these routes.

[Q4 Quick Open and inline tags](docs-q4.md) adds Docs destination search, local tag badges and checked occurrence navigation. IX-20 through IX-23 cover gestures, keyboard, tag swaps and rebuilds.

[Q3 Documents and Split](docs-q3.md) adds a per-window inspector cache, checked link navigation, pane ownership and explicit return handling. IX-16 through IX-19 cover these changes.

[Docs Q2](docs-q2.md) adds a read-only folder projection, scene tab references, confirmed Doc creation and sidebar preferences to the modern Docs rail. IX-13 through IX-15 cover these paths.

[Docs Q1](docs-q1.md) introduces a pane-local sidebar, inspector memory and checked note switching. The neutral shared drawer remains available to Classic and canvas. IX-09 through IX-12 cover the new paths.

**Docs 8O.1** · [Backup integrity & export correctness](docs-8o1.md) pack/remap `markupFilename`, `docsFiles`, `docsSketches`, and `docsLinkCards.thumbnailFilename` in `.veritas` archives (`G1`), add fail-closed `DocsExportScopedContent` (`G2`), children-only `activePageBody` (`G26`), paginated PDF/table/untruncated PNG rendering (`G3`), honest `includeCollectionPreviews` (`G4`), and Craft V29 image aspect/font controls (`G25`).

**Docs 8M.7 & 8N.1** · [Scope matrix & retrospective Craft parity audit](docs-8m7-and-8n1.md) complete the Phase 8 Docs audit against Craft 3.7.3 IPA (`default.css`, bundles), `V01`–`V52`, and official docs. Fixed dynamic page-title scaling (`DocsPageLayout.dynamicTitleFontSize` / `dynamicTitleWeight`) and genuinely pinned `#`/`1..N`/`+` left gutter in `DocsCollectionTable` (`DS-16`). Release sign-off remains gated on CircleCI and physical iPad matrix (`PF-30`, `DA-01–05`, `ST-01–07`).

**Docs 8M.6** · [Source blocks, native drawing and templates](docs-8m6.md) add pure-Foundation `DocsSourceAndSketch.swift` (`DocsSketchBackground`, `DocsSketchObject`, `DocsTemplateCategory`, `DocsTemplateCardDescriptor`), optional `VeritasDocument.docsSketches`, Craft V46 `DocsCodeEditorSheet` + `DocsEquationEditorSheet`, V41 bounded single-page `DocsSketchSheet` + `DocsSketchCardView`, and V52 searchable `DocsTemplateGallerySheet`. Native `Whiteboard` stays intact; M6d Mermaid stays gated; Classic retains `AdvancedTextSheet` and `TextTemplateSheet`.

**Docs 8M.5** · [Selection and page export](docs-8m5.md) add pure-Foundation `DocsExport.swift` (`DocsExportScope`, `DocsExportFormat`, `DocsExportPaperSize`, `DocsExportOrientation`, `DocsExportOptions`, `DocsExportBuilder`) and two-pane `DocsExportSheet.swift` (`DocsExportRenderer` with PDF + markup compositing, PNG, RTF, Markdown/HTML/plain text preview, unlocked `Print`, truthful omission disclosures, zero write on Cancel). Wired strictly under `!classicToolbars` via `Export & Preview…`.

**Docs 8M.4** · [Media, files, rich links and markup](docs-8m4.md) add pure-Foundation `DocsMediaAndLinks.swift` (`DocsImageFit`, `DocsImageSize`, `DocsLinkDisplayStyle`, `DocsFileAttachment`, `DocsRichLinkCard`, `DocsMediaValidation`), optional default-`nil` fields on `VeritasImageObject` / `VeritasDocument`, Craft V38 `DocsImageStylePopover`, V37 non-destructive `DocsImageMarkupSheet` (SHA-256 `.pkdrawing`), V12/V44 `DocsFileAttachmentCard` + `DocsQuickLookSheet`, V45 offline-first `DocsRichLinkCardView` + explicit-only `DocsMetadataFetcher`, and Inspector `.file`/`.link` indexing.

**Docs 8M.3** · [Tasks, reminders and daily notes inside Docs](docs-8m3.md) add `DocsTasksAndDaily.swift` (`DocsTaskMutation`, `DocsDailyNoteHeaderBar`, `DocsDailyTasksCard`, `DocsTaskDetailsSheet`, `DocsQuickTaskComposer`, `DocsMoveToDailyNoteSheet`), optional `TextTaskDraft.editedTitle`, native `"○ "`/`"☑ "` recognition and inline checkbox toggling in `DocsInspectorModel`/`DocsInspectorSidebar`, and DST/leap-day safe `DocsTasksAndDailyTests`. Classic retains `TextTaskSheet`; zero schema changes; no new global Calendar/Tasks/Library UI.

**Docs 8M.2** · [Document sidebar, search and links](docs-8m2.md) add `DocsInspectorProjection`, `DocsInspectorSidebar` (4-tab Table of Contents / Tasks / Attachments / Find, docked `>= 780 pt` / overlay `< 780 pt` without remounting TextKit), `DocsPageInfoSheet` (real local stats), and `DocsRecentMentionCache` (`Recently Used` in `@` mentions). Classic toolbars keep `outlineDockPanel` and `inNoteSearchStrip`.

**Docs 8M.1** · [Page style, layout and Focus](docs-8m1.md) add optional `TextPageStyle` fields (`Face.rounded`, text/document hex colors, backdrop kind/colors/asset/blur/effect, 8 vector `SeparatorStyle`s, `presetID`), `DocsStyleGallerySheet` (16 original searchable presets), `DocsPageStyleDock` (Craft V07 floating Bento Dock for modern Docs), `DocsBackdropView`, Craft V35 minimal Focus chrome (`modernFocusBar` + transient banner), and V51 overflow menu ordering. Classic toolbars retain `DocsPageInspector` and `focusBar`.

**Docs 8L.3** · [Inline Collection views and summaries](docs-8l3.md) replace the truncated modern Docs `CollectionPreview.Sample` with `DocsCollectionInlineProjection`, `DocsCollectionInlineCache`, `DocsCollectionMenus`, `DocsCollectionTable`, `DocsCollectionGallery` and `DocsCollectionBoard`. Schema 5 gains optional Docs view metadata (`docsFavorite`, card/preview/column/lane options) and `CollectionPlacement` gains note-owned `DocsPlacementStyle`. Classic, canvas previews and exports stay bounded.

**Docs 8L.2** · [Record pages](docs-8l2.md) use DocsRecordDraft, DocsRecordPage, DocsRecordProperty, DocsFieldEditor and DocsCoverImage from DocsCollectionCard and the opt-in expanded editor. CollectionModel owns optional presentation metadata. CollectionEditingSession commits one page with its field changes.

**Docs 8L.1** · [Create or place Collections](docs-8l1.md) maps DocsInsertPicker, DocsCollectionStart, DocsCollectionPlacement, TextDocumentEditorView and DocsCollectionCard. Only modern Docs ask CollectionPreview for inline targets. Library, canvas and export callers retain ordinary samples.

**Docs 8K.4** · [Ordinary cell pages](docs-8k4.md) use optional cell and block metadata, DocsCellPages, DocsCellPageEdit, DocsPageFlow, the Docs table controls and existing text history. The body owns each page and the cell caches its literal title.

[Docs 8K.3](docs-8k3.md) routes modern table menus through DocsTableInspector and DocsTableFormat. DocsTableEdit returns a grid and selection for one pane history operation. DocsTableTypography uses optional Docs cell overrides in layout, editing and Docs PDF export.

[Docs 8K.2](docs-8k2.md) connects TextDocumentEditorView and DocsTableGrid to DocsFormulaSession, DocsFormulaBuffer and DocsFormulaBar. TableFormulaHost defaults to the prior modal path. The new route is opt-in for modern Docs.

[Docs 8K.1](docs-8k1.md) adds DocsGridLayout, DocsTableGrid, DocsPickMode and DocsGridStep. TextDocumentEditorView hosts the modern grid, shares measured heights with the text stage and retains Classic. DocsTableBar provides cell and table commands. DocsInsert exposes square presets. TableSizeSheet opts into host-owned confirmation for Docs.

[Build 279 follow-up](docs-8j2.md#build-279-follow-up) connects DocsInsertPanel.InputField to inline titles and search. DocsTextBoundaries and WordUndoTextView now share Pageless terminal geometry.

[Docs 8J.2](docs-8j2.md) uses DocsPageFlow and DocsFlowManager for pane-local routing, disclosure and TextKit layout. DocsPageCard renders descendant previews and configures optional TextBlock.card. See TextBlockPlan for copy link remapping and TextPageStyle for native asset remapping.

Docs 8J.1 adds a pane-local selection and drag surface over the live text stage and a disjoint selection initializer for TextBlockPlan. [Ownership, sources and tests](docs-8j1.md). No storage schema changes.

Docs 8I.3 connects the editing strip, Style panel, block actions, list markers, clipboard representations and divider rendering. [Implementation and persistence map](docs-8i3.md). Only the optional focusRule flag extends the saved paragraph model.

Docs 8I.2 adds [visible gap checks, selection safeguards and photo drafts](docs-8i2.md) to the pane-local TextKit coordinator. TextBlockPlan.emptyBefore preserves the right neighbor’s depth. The prior emptySibling route keeps its subtree behavior.

Docs 8I.1 connects the catalogue, caret-relative panel, picker, organizer and table shortcuts. TextBlockPlan reserves an empty sibling and TextBlockTemplate can fill that explicit ID. [Entry points and ownership](docs-8i1.md).

Docs 8H.2 follow-up retains the normalized inserted body until the first history snapshot. The existing coordinator owns both the normal pre-edit route and recovery for a first storage mutation. See [build 273](docs-8h2.md#build-273-follow-up).

Docs 8H.2 uses one pane-local request, checked RTF and block index, an explicit store write for confirmed compound edits, then the existing history, publication and layout path. Ordinary typing stays debounced. See [implementation and verification](docs-8h2.md).

Docs 8H.1 adds a pane-local insertion observer and [hosted workflows](../Regression/iOS/DocsInsertionWorkflowTests.swift) with writable document and jump bindings. Only the synthetic tests install the observer. See [trace interpretation](docs-8h1.md).

Docs planning checkpoint 8G on codex/craft-tables. [Restart guide](docs-8g.md), [52 reference recordings](docs-8g-recordings.md) and [implementation queue](docs-8g-work.md). H1 starts at DocsInsert, DocsInsertPicker, the live TextDocumentEditorView and persisted revision. No app, model or test changes.

Phase 8F — [Docs acceptance tests](../Regression/iOS/DocsAcceptanceTests.swift) exercise mounted panes, Reading, large type, input composition, a dense note, formula and style views and a mixed document round trip. The [simulator runner](../Regression/simulator.py) verifies named tests in both configurations and exports synthetic Release attachments.

Phase 8E — [DocsTableBar](../App/Sources/Editor/DocsTableBar.swift) routes scopes and commands to TextDocumentEditorView. [Cell traits](../App/Sources/Editor/DocsCellTraits.swift), the shared format and appearance forms and the Docs branch of TableFormulaEditor use local drafts. CollectionPreviewCard opts in from Docs. See the [table and card guide](craft-text-tables-review.md#phase-8e-docs-tables-and-cards).

Phase 8D — [Docs Insert](../App/Sources/Editor/DocsInsert.swift) provides one option list and prefix validation. [The picker](../App/Sources/Editor/DocsInsertPicker.swift) uses the existing editors, grid and media providers. TextDocumentEditorView owns the receiving pane, TextKit commands, captured insertion, undo and final save. See the [walkthrough](craft-text-tables-review.md#phase-8d-docs-insert).

Phase 8C — [Docs organizer](../App/Sources/Editor/DocsBlockOrganizer.swift) projects one immutable TextBlockSnapshot into pane-local pages, folds, selection and destinations. TextDocumentEditorView routes to the existing serializer and document history. TextBlockPlan also supports explicit destinations and removal. [Using blocks](craft-text-tables-review.md#phase-8c-docs-blocks).

Phase 8B — [Docs shell and Page Style](craft-text-tables-review.md#phase-8b-docs-shell-and-page-style). TextDocumentEditorView owns the new default header, context bar, Aa and existing Classic toolbars. DocsPageStyle.swift handles preview, cover, text defaults and pane keyboard overlap. TextPageStyle.swift stores optional note settings. No 8C changes.

Phase 8A adds the [Docs design specification](docs-8a.md), [offline review screens](docs-8a.html) and [optional table research](docs-8a-research.md). The live editor remains at 7E.4. Open the local HTML file in a browser to compare screens and themes.

Phase 7E.4 Performance and regression review — Large notes now reuse the byte estimate of each immutable text undo snapshot. Trimming finishes before history is exported. The editor looks up anchored objects by ID and applies changed positions together, rejecting retired layouts. Task and outline scans avoid copying irrelevant lines. Source export appends styled spans in document order.

Phase 7E.3 Keyboard, accessibility and pane history — With the Text Note body active, hold Control and Command and press B for Pages & Blocks, D for Daily Notes, K for Block Backlinks, T for task details or J for Focus. Escape exits Focus after the slash menu and text composition have finished. The existing menus remain available. Reading keeps Find and navigation and blocks insert, replace and undo actions.

Phase 7E.2 Tasks, restore and export — In Library → Tasks choose On Date. Open tasks from the selected Daily Note appear alongside tasks due, scheduled or set to remind you that day. The original Today filter and reminder eligibility stay unchanged. Restore rebuilds calendar and layout flags from the accepted document.

Phase 7E.1 Text Note discovery — Use the typed filter in Library search for code, equation source or a Daily Note date. Matching a saved source or literal paragraph opens its first current block. In a Text Note, View → Block Backlinks finds referencing paragraphs in other active Text Notes. Select one to return to its source. Missing destination paragraphs are labeled.

Phase 7D Writing and Daily Notes — In a Text Note choose View → Focus Mode to hide toolbars, outline and inactive audio controls. Exit Focus restores the previous layout. Undo, redo and active audio controls stay accessible. Open Daily Notes from the Library sidebar or the Text Note View menu. Pick a date, use Today or jump between existing dates. Open a match or create a blank note or a copy of a content template. Reading only opens existing days.

Phase 7C.2 Whiteboards and explicit page breaks — Insert → Whiteboard embeds a new or existing Library drawing. Open the preview and use Return to Text on the native canvas to revisit the paragraph. Manage changes the reference. Insert → Page Break reserves the next sheet in Pages and shows a removable marker in continuous layouts. Each break starts a new PDF section. Markdown and RTF keep explicit markers.

Phase 7C.1 Code and equations — In a Text Note use Insert → Code Snippet or Equation. A new title paragraph owns the content. Edit the source in its card, copy it or remove the content while retaining the paragraph. Reading allows inspection and copying. Use Pages & Blocks for movement or duplication. Reuse the note as a template for independent copies.

Phase 7B.3 Local reminders — Set Remind Me in task details. Library → Tasks → Reminders shows all open reminder dates offline. Local Alerts on This Device is optional and off by default. Allow alerts on that installation to queue the next 48 future reminders. The queue refills when Veritas becomes active, on refresh and after relevant edits. Return to the Library after tapping an alert while editing. A supported tap opens the original paragraph after checking that the reminder still matches.

Phase 7B.2 Offline Tasks — Place the caret in a paragraph and choose Insert → Create or Edit Task. Add a priority, schedule, deadline and reminder independently. Toggle the existing checkbox or use Completed. Convert to Text removes the marker and task details. In Library → Tasks, search across active Text Notes, choose a status or date filter and sort. Tap the row to edit in the source or its arrow to jump. Reading allows navigation only.

Phase 7B.1 Content Templates — Use Insert → Content Templates in a Text Note. Insert Lab Report, Revision Schedule or Expense Tracker. Choose Use This Note as a Template to make an editable source available in other Text Notes. Unmark it to stop future reuse. Insertions use the start of the selection and preserve selected text. In the middle of a paragraph the rest continues after the inserted blocks.

Phase 7A.2 Pages and Blocks — In a Text Note open View → Pages & Blocks. Tap a paragraph to jump, a page to enter, Back to return or a chevron to fold a heading or section. Use the row menu for a single block or choose Select From Here and use the last sibling’s menu. Group as Page or Section adds a title. Move up or down, move into the preceding group, lift out, duplicate, add a child page or ungroup while keeping title text. Use Copy Block Link, then View → Paste Block Link or paste the URL into Add Link. Open Link resolves the target in the existing pane or switches the requesting pane after saving.

Phase 7A.1 Text block model — TextBlockIndex maps live UTF-16 paragraph offsets to optional ordered TextBlock identities on VeritasDocument. TextBlockPlan computes movement, duplication, wrapping, nesting and ungrouping. The Foundation tests in TextBlockTests exercise changes, rich runs, identity, invalid metadata and anchored copies.

Phase 6F.5 — Search builds and checks entries together, discards projections above budget and stops at the first match beyond the page. CollectionStore publishes the new revision. The shared editor offers Reload on external changes and Retry on a failed load. Close a draft before reloading. Use Command-R for recovery and Shift-Command-E for export.

Phase 6F.4 — LibraryCollectionBackupMatrixTests exercise converted choices, hidden and ordered fields, all three layouts, scoped summaries and page text across folder and legacy recovery. CollectionBackupIntegrationTests now restore two notes sharing a view plus a trashed relation target through Files, ZIP and legacy containers.

Phase 6F.3 — Choose Export Collection in the editor menu. Save CSV, PDF, Markdown or RTF. Saved view includes visible fields in order, every matching row once including collapsed groups, and relation counts. Complete includes hidden fields, all rows, page text and relation IDs. Complete JSON preserves typed data, settings and identities. Use full library backup for restore. CSV prefixes formula-like text with an apostrophe.

Phase 6F.2 — Use Collections in the global Library source filter. CollectionSearchSection searches titles, fields, choice labels, typed values and page text. Open a record by ID even when a saved view filters it out. Edit through the existing page, then use Collection undo. Results show 50 at a time.

Phase 6F.1 — Use Convert Table to Collection from a selected cell or range in either editor. TableCollectionSheet previews the whole grid using TableCollectionConversion. A stored header wins. Otherwise distinct text labels above typed data suggest a header. Override it before mapping fields. Rename columns and choose text, number, date, checkbox, URL, single choice or multiple choice. Commas split multiple choices. Labels ignore surrounding spaces and case, keeping the first spelling. Empty cells stay blank.

Phase 6E.2 places saved Collection views in notes. [Placement geometry and changes](../Packages/VeritasKit/Sources/DocumentModel/CollectionPlacement.swift) keep local IDs and anchors in VeritasDocument. [The picker and manager](../App/Sources/Editor/CollectionPlacementSheet.swift) open the existing Collection editor. [Preview cards](../App/Sources/Editor/CollectionPreviewView.swift) use the shared evaluator and CollectionStore notifications. [The canvas layer](../App/Sources/Editor/CanvasCollectionLayer.swift) culls by pane viewport. TextDocumentEditorView resolves line exclusions and records offset changes with text history. See [workflows](craft-text-tables-review.md#phase-6e2-collections-in-notes) and [CL-62 through CL-71](../Regression/README.md#collections-in-notes-on-ipad).

Phase 6E.1 connects the [record picker and linked page inspector](../App/Sources/Library/CollectionLinks.swift) to [relation navigation](../Packages/VeritasKit/Sources/DocumentModel/CollectionRelations.swift) and CollectionStore. [Summary controls](../App/Sources/Library/CollectionSummaryViews.swift) configure [typed summaries](../Packages/VeritasKit/Sources/DocumentModel/CollectionSummary.swift) in the existing saved view. See [workflows](craft-text-tables-review.md#phase-6e1-relations-and-summaries) and [CL-51 through CL-61](regression-tests.md#cl-library-collections).

Phase 6D adds [Gallery, Kanban and record pages](craft-text-tables-review.md#phase-6d-gallery-kanban-and-record-pages) to Library Collections. [Card views](../App/Sources/Library/CollectionCards.swift) and the existing Table consume one immutable [presentation](../App/Sources/Library/CollectionTablePresentation.swift) at a time. [Board operations](../Packages/VeritasKit/Sources/DocumentModel/CollectionBoard.swift) create typed drafts and validate moves through the existing history and store. [Record pages](../App/Sources/Library/CollectionDraftView.swift) edit properties and an optional plain text body. The [Collection model](../Packages/VeritasKit/Sources/DocumentModel/CollectionModel.swift) derives schema 1, 2 or 3 at file boundaries. See [board tests](../Packages/VeritasKit/Tests/VeritasKitTests/CollectionBoardTests.swift) and [CL-39 through CL-50](regression-tests.md#cl-library-collections).

Phase 6C.2 connects the [Library Collection editor](../App/Sources/Library/CollectionLibraryView.swift) to [Table presentation](../App/Sources/Library/CollectionTablePresentation.swift), [Table controls](../App/Sources/Library/CollectionTableView.swift), [View Options](../App/Sources/Library/CollectionViewOptionsSheet.swift) and [filter drafts](../App/Sources/Library/CollectionFilterSheet.swift). See [saved view workflows](craft-text-tables-review.md#phase-6c2-saved-table-views) and [CL-21 through CL-38](regression-tests.md#cl-library-collections). Records, options and fields share one CollectionEditingSession. Both the focused runner and hosted test target include [presentation tests](../Regression/iOS/CollectionPresentationTests.swift).

Phase 6C.1 extends CollectionSavedView with [view configuration](../Packages/VeritasKit/Sources/DocumentModel/CollectionViewConfiguration.swift). [CollectionViewEvaluator](../Packages/VeritasKit/Sources/DocumentModel/CollectionViewEvaluator.swift) evaluates a validated immutable Collection. Row indices belong only to the input revision. Use the stable record ID for edits. [View tests](../Packages/VeritasKit/Tests/VeritasKitTests/CollectionViewTests.swift) cover CL-21 through CL-36 and CL-38 model behavior. See [the saved view contract](craft-text-tables-review.md#phase-6c1-view-model). UI follows in 6C.2.

Phase 6B adds [Collections in the library](../App/Sources/Library/CollectionLibraryView.swift), [typed drafts](../App/Sources/Library/CollectionDraftView.swift) and a [shared Table view](../App/Sources/Library/CollectionTableView.swift). [CollectionEditingSession](../Packages/VeritasKit/Sources/DocumentModel/CollectionEditing.swift) commits through CollectionStore and owns the open editor's history. [FilesFolderBackupManager](../App/Sources/BackupManager/FilesFolderBackupManager.swift) uses [LibraryCollectionBackup](../Packages/VeritasKit/Sources/DocumentModel/LibraryCollectionBackup.swift) for folders and ZIPs, and [CollectionBackup](../Packages/VeritasKit/Sources/DocumentModel/CollectionBackup.swift) for legacy archives and restore reporting. Settings includes file counts and bytes. See [workflow and recovery](craft-text-tables-review.md#veritas-phase-6b-on-codexcraft-tables) and [CL-11 through CL-20](regression-tests.md#cl-library-collections).

Phase 6A adds the [Collection model](../Packages/VeritasKit/Sources/DocumentModel/CollectionModel.swift) and [CollectionStore](../Packages/VeritasKit/Sources/DocumentModel/CollectionStore.swift) under DocumentModel. Use VeritasLibraryStore.collections for asynchronous access. Each Collection owns fields, choices, records and views. A [document](../Packages/VeritasKit/Sources/DocumentModel/VeritasDocument.swift) carries optional placements only. Use setCollectionReferences to validate a replacement and renewIdentityForCopy when copying a note. Tables and TableCalculation do not depend on these records. There is no creation UI or production backup integration in 6A. See [storage and compatibility](craft-text-tables-review.md#veritas-phase-6a-on-codexcraft-tables) and [CL-01 through CL-10](regression-tests.md).

Phase 5 shares [SpreadsheetTableImporter](../App/Sources/DocumentIO/SpreadsheetTableImporter.swift) between workbook notes and [in-note import](../App/Sources/Tools/SpreadsheetTablePicker.swift). ParsedSheet stores explicit formula elements separately from the string grid. [TableSpreadsheetFormula](../Packages/VeritasKit/Sources/DocumentModel/TableSpreadsheetFormula.swift) tracks source, worksheet address, optional cache and unsupported reason. [TableCellAccessibility](../App/Sources/Tools/TableCellAccessibility.swift) supplies VoiceOver actions. [TableTransformDraft](../Packages/VeritasKit/Sources/DocumentModel/TableTransformDraft.swift) keeps previews outside the document. See [the workflow and limits](craft-text-tables-review.md).

Phase 4 shares [column layout and row styling](../Packages/VeritasKit/Sources/DocumentModel/TableLayout.swift) between canvas, Text Notes and PDF. The [handles](../App/Sources/Tools/TableColumnHandles.swift) use table-local coordinates inside the rotation. [Table Appearance](../App/Sources/Tools/TableAppearanceSheet.swift) edits a draft from the range badge. [Custom Table](../App/Sources/Tools/TableSizeSheet.swift) returns TableDimensions to the existing pane or anchored insertion path. Split View routes through PaneCommandHandlers.chooseTableSize. See [TB-14 through TB-17](regression-tests.md).

Phase 3 stores optional [TableNumberFormat](../Packages/VeritasKit/Sources/DocumentModel/TableNumberFormat.swift) on each cell and independent header flags on the table. TableCalculation.value(at:) is raw. Use display(at:) for user-visible output. [TableNumberFormatSheet](../App/Sources/Tools/TableNumberFormatSheet.swift) and TableSelectionMenu are shared by both editors. Grid commits preserve the live rect and placement.

Phase 2C puts reference updates and local relative copies in [TableReferences](../Packages/VeritasKit/Sources/DocumentModel/TableReferences.swift). TableCalculation supplies display values to the editors, selection commands, PDF, Markdown, RTF, excerpts and search. The editable document and archive keep source and optional isFormula. User-facing workflows and limits are in the [table review](craft-text-tables-review.md).

[TableFormulaEditor](../App/Sources/Tools/TableFormulaEditor.swift) hosts one sheet per presenting pane. Type = in an empty cell or use the badge. Tap addresses or enable Select Range and drag. The grid reads immutable background results. TableFormulaDraft checks the document, table contents, dimensions and lock before committing.

Phase 2A adds [TableFormula](../Packages/VeritasKit/Sources/DocumentModel/TableFormula.swift) and [TableCalculation](../Packages/VeritasKit/Sources/DocumentModel/TableCalculation.swift). Cell text remains source. Optional isFormula enables evaluation. Derived snapshots stay outside document history.

Table selection commands live in [TableSelectionMenu](../App/Sources/Tools/TableSelectionMenu.swift) for both TextDocumentEditorView and VeritasTableOverlayLayer. [TableOperations](../Packages/VeritasKit/Sources/DocumentModel/TableOperations.swift) holds transient calculations and coordinate edits. There is no new stored format.

For page moves the drawer supplies the destination with the reordered snapshot. After rebuilding the spatial index the drawer pane and observing panes call InkCanvasView.applyPageReorder with the new pages and their own viewport. NativeNoteCanvas refreshes its visible window on the existing surface. PDF background jobs notify all requesting panes. Insert Space captures source rectangles. The reader uses SnappedInkRenderer for solid editable graphite outlines.

Build 211. PagesReaderPDFCache paints native ink for on-demand native sheet PDFs as well as imported PDF overlays. PageManagerDrawer sends the reordered document directly to its save handler. CanvasInkGeometry classifies intact held connectors for the shared arrow editor.

Build 210 follow-up. PagesReaderOverlay supplies a visible PencilKit renderer to PDFAndExportManager. CanvasInkGeometry owns the shared cloud and speech bubble paths, snap contour promotion and persisted transverse scaling. CanvasSelectionTransforms resolves Insert Space membership.


Veritas is an offline-first iPadOS 17+ notebook and document reader. A user should be able to annotate a PDF, write on a page or infinite board, organize material in a library, and restore it on another installation. Handwriting should keep its appearance through lift, edits, navigation, export and reload.

Start with [agent instructions](../AGENTS.md). Check [team activity](team-activity.md) for the integration point, [known issues](known-issues.md) for open verification, [decisions](decisions.md) for constraints and [chat history](chat-history.md) for intent. The [handover](handover.md) is the detailed engineering record.

## Follow an edit through the app

On PencilKit-Native-Canvas, start with [NativeNoteCanvas](../App/Sources/InkEngine/NativeNoteCanvas.swift) and InkCanvasView.updateWritingSurface. PF-16 keeps the pane canvas attached. PencilKitMotionPreview handles only selected strokes in native mode. PencilKitWritingSurface captures ruler and compass contacts separately. VeritasInkBridge records holds, NativeInkPayload stores optional identity, and CanvasInkGeometry maps an intact selection to an editable node for Chain or text.

| Area | Start here | Check downstream |
|---|---|---|
| Library and launch | VeritasApp, LibraryRootView, SettingsSheetView | Library index, thumbnails, tags, OCR, subjects and recovery on startup |
| Editor | NoteEditorView, SplitPaneCommandBus, VeritasCanvasPaneView and VeritasCanvasPaneActions | Focused pane, toolbar, Arch, document coordinates and undo snapshots |
| Ink | [Writing surface](../App/Sources/InkEngine/PencilKitWritingSurface.swift), [stroke bridge](../App/Sources/InkEngine/PencilKitStrokeBridge.swift) | Input tool, native archive, masks, transform, appearance and stroke ID |
| Presentation | [Display entries](../App/Sources/InkEngine/PencilKitDisplay.swift), [motion preview](../App/Sources/InkEngine/PencilKitMotionPreview.swift), [layout](../Packages/VeritasKit/Sources/InkEngineMath/NativeInkPreviewLayout.swift) | Separate document pixels, selected ink, live input and native tile handoff. Never persist a preview as the document |
| Objects and guides | CanvasSelectionTransforms, ShapeEraseSplitter, PaperCanvasUnderlayView | Hit testing, partial erase, connectors, text, locks, gesture cancellation and transforms |
| Documents and assets | VeritasDocument, VeritasLibraryStore, FilesFolderBackupManager | Backward-compatible decoding, asset references, portable backup, folder restore and search |
| Reading and export | PagesReaderOverlay, TextDocumentEditorView, PDFAndExportManager | Rotated PDF coordinates, both reading orientations, image memory and text history |

The app lives in `App/`. Shared Swift modules and package tests live in `Packages/VeritasKit/`. Keep FileParsers independent of UIKit. XcodeGen uses [project.yml](../project.yml). On this branch [VeritasPageLayout](../Packages/VeritasKit/Sources/DocumentModel/VeritasPageLayout.swift) joins Pages and Single Page at zero gap and reserves 16 points for legacy migration. Whiteboard is unbounded. Text Document has its own editing and undo timeline.

## Starting in a fresh checkout

1. Confirm the task branch, base SHA, local changes and available tools. A cloud checkout cannot rely on another user's Downloads folder or unpushed commits.
2. Trace the requested interaction from input to model, display, history and persistence. Identify applicable [regression cases](regression-tests.md) before editing.
3. Follow the [execution guide](../Regression/README.md). Run `python3 Regression/check.py` at the repository root. Use `--full` on a Mac with Swift, XcodeGen, Xcode and an iPad simulator. Record any missing tools explicitly.
4. Verify CI against the exact SHA. The [CircleCI workflow](../.circleci/config.yml) and [GitHub workflow](../.github/workflows/build-ipa.yml) gate packaging. A successful simulator run cannot establish on-device flicker, hover or Pencil feel.
