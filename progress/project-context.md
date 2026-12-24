# Veritas project context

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

The app lives in `App/`. Shared Swift modules and package tests live in `Packages/VeritasKit/`. Keep FileParsers independent of UIKit. XcodeGen uses [project.yml](../project.yml). Pages and Single Page use a 16-point gap. Whiteboard is unbounded. Text Document has its own editing and undo timeline.

## Starting in a fresh checkout

1. Confirm the task branch, base SHA, local changes and available tools. A cloud checkout cannot rely on another user's Downloads folder or unpushed commits.
2. Trace the requested interaction from input to model, display, history and persistence. Identify applicable [regression cases](regression-tests.md) before editing.
3. Follow the [execution guide](../Regression/README.md). Run `python3 Regression/check.py` at the repository root. Use `--full` on a Mac with Swift, XcodeGen, Xcode and an iPad simulator. Record any missing tools explicitly.
4. Verify CI against the exact SHA. The [CircleCI workflow](../.circleci/config.yml) and [GitHub workflow](../.github/workflows/build-ipa.yml) gate packaging. A successful simulator run cannot establish on-device flicker, hover or Pencil feel.
