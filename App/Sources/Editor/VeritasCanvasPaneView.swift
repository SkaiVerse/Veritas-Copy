import SwiftUI
import UIKit
import Vision
import PDFKit
#if canImport(VisionKit)
import VisionKit
#endif
import DocumentModel
import InkEngineMath
import SearchCore

struct PDFDictionaryLookupItem: Identifiable {
    let id = UUID()
    let term: String
}

struct PDFDictionaryLookupSheet: UIViewControllerRepresentable {
    let term: String

    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController {
        UIReferenceLibraryViewController(term: term)
    }

    func updateUIViewController(_ uiViewController: UIReferenceLibraryViewController, context: Context) {}
}

/// Unified, reusable Canvas Editor Pane used identically for Single-Pane,
/// Left Split (`.primary`), and Right Split (`.secondary`) canvas editing.
struct VeritasCanvasPaneView: View {
    @Binding var document: VeritasDocument
    @Binding var settings: VeritasSettings
    @Binding var calibrationPreset: InkCalibrationPreset
    @Binding var activeTool: ActiveEditorTool
    @Binding var previousInkTool: ActiveEditorTool
    @Binding var eraserMode: EraserMode
    @Binding var eraserRadius: Double
    @Binding var eraserTiltToSize: Bool
    /// Row/column axis for the Infinite-Canvas Insert Space tool. Shared app-wide like
    /// `eraserMode`, so both split panes and the unified toolbar stay in step.
    @Binding var insertSpaceAxis: InsertSpaceAxis
    @Binding var styleState: ToolbarToolStyleState
    @Binding var showRulerPersistent: Bool
    @Binding var rulerCenter: CGPoint
    @Binding var rulerAngleDegrees: Double
    @Binding var rulerUnit: RulerUnit
    @Binding var showCompassOverlay: Bool
    @Binding var compassCenterCanvas: Vec2
    @Binding var compassRadiusCanvas: Double

    let store: VeritasLibraryStore
    let ocrIndexer: VisionOCRIndexer
    @ObservedObject var audioManager: AudioSyncManager
    @ObservedObject var commandBus: SplitPaneCommandBus
    @ObservedObject var modifierTracker = VeritasFingerModifierTracker.shared
    let palette: VeritasThemePalette

    let paneRole: SplitPaneRole
    let isSplitOpen: Bool
    let isDualCanvasSplit: Bool
    let isFocusedPane: Bool
    let hostsOwnChrome: Bool
    /// D02.1: Shows the native Back chevron even in `.secondary` Split View when an
    /// embedded Doc whiteboard (private or explicitly linked) is open in this pane.
    var showBackForEmbeddedBoard: Bool = false
    let chromeInsets: PaneChromeInsets
    let initialSearchJump: (pageIndex: Int, normRect: RectD)?
    let splitHighlightJump: (nonce: UUID, noteID: UUID, pageIndex: Int, normRect: RectD)?
    /// Page this note was last scrolled to (tracked by `NoteEditorView` per note id).
    /// Used as a fallback when no saved viewport exists, so swapping split sides or
    /// reopening a note never drops back to page 1.
    let restorePageOnAppear: Int?

    let onFocusPane: () -> Void
    let onSaveDocument: (VeritasDocument) -> Void
    let onDismissPrimary: () -> Void
    let onToggleSwitcher: () -> Void
    let onOpenSettings: () -> Void
    let onOpenTemplates: () -> Void
    let onOpenPDFImport: () -> Void
    let onOpenInsertDialog: () -> Void
    let onOpenAudioSheet: () -> Void
    let onToggleCalculator: () -> Void
    let onOpenWebArticle: (MediaEmbedObject) -> Void
    let onOpenVideoEmbed: (MediaEmbedObject, URL) -> Void
    let onOpenDeepLink: (VeritasDeepLinkSource) -> Void
    let onJumpToBacklink: (VeritasLibraryStore.VeritasBacklinkReference) -> Void
    let onSendExcerptToOtherPane: ((VeritasEditorClipboard.LinkedExcerptPayload, Vec2?) -> Bool)?
    let onOpenSendExcerptToPageSheet: (
        _ kind: VeritasExcerptPullKind,
        _ pageIndex: Int,
        _ canvasRect: RectD,
        _ selectedBoxes: Set<UUID>,
        _ explicitText: String?,
        _ explicitImageFilename: String?,
        _ clipPolygon: [Vec2]
    ) -> Void
    let onRequestPagesViewMode: (PagesViewMode) -> Void
    let onExportPDF: () -> Void
    let onExportVeritas: () -> Void
    let onPencilDoubleTap: () -> Void
    let onPencilSqueezePalette: (CGPoint?, CGSize) -> Void
    let onDismissSqueezeArchMenu: () -> Void
    let onOpenBacklinksPopover: () -> Void
    let onShowToast: (String) -> Void
    let onSwapSplit: (() -> Void)?
    let onCloseSplit: (() -> Void)?

    // MARK: - Per-Pane Isolated Canvas State

    /// The document this pane instance was created for. A split-pane swap changes the
    /// binding's document while the old view is still tearing down, so teardown must not
    /// persist this pane's stale viewport onto the incoming note.
    @State var paneDocID: UUID?
    @State var hasAppliedRestoredPage = false
    @State var zoomLocked = false
    @State var viewport = CanvasViewportTransform(offset: CGPoint(x: 80, y: 92), zoom: 1.0)
    @State var currentPageIndex: Int = 0
    @State var spatialIndex = SpatialStrokeIndex()
    @State var inkHistoryLink = PaneInkHistoryLink()
    @State var shapeInkRevision = UUID()
    @State var canvasStructureNonce = 0
    @State private var drawerIndexedOrder: [UUID]?
    @State var commandBusRegistrationID = UUID()
    @State var containerSize: CGSize = CGSize(width: 768, height: 768)

    typealias InkDelta = CanvasInkDelta
    typealias EditorUndoSnapshot = CanvasEditorUndoSnapshot

    @State var undoStack: [CanvasUndoEntry] = []
    @State var redoStack: [CanvasUndoEntry] = []

    @State var showPageManager = false
    @State var isScrubbingPages = false
    @State var showJumpToPage = false
    @State var jumpToPageText = ""
    @FocusState var jumpToPageFieldFocused: Bool

    @State var selectedImageID: UUID?
    @State var selectedStickerID: UUID?
    @State var selectedMediaEmbedID: UUID?
    @State var selectedWhiteboardPDFPageID: UUID?
    @State var liveWhiteboardPDFRect: (id: UUID, rect: RectD, rotation: Double)?
    @State var committedWhiteboardPDFOverrides: [UUID: RectD] = [:]
    @State var pdfDragStartRect: RectD?
    @State var pdfRotateStartAngle: Double? = nil
    @State var liveMediaTransform: (id: UUID, rect: RectD, rotation: Double)? = nil
    @State var committedMediaOverrides: [UUID: RectD] = [:]
    @State var mediaRotateStartAngle: Double? = nil
    @State var liveImageTransform: (id: UUID, rect: RectD, rotation: Double)? = nil
    @State var imageRotateStartAngle: Double? = nil
    @State var liveTextBoxTransform: (id: UUID, rect: RectD, rotation: Double)? = nil
    @State var liveStickerTransform: (id: UUID, rect: RectD, rotation: Double)?
    @State var stickerRotateStartAngle: Double? = nil
    /// The most recent live rotation angle of the sticker knob. Committed even when
    /// `liveStickerTransform` has already been cleared, so the sticker's own rotation
    /// and its attached children never fall out of sync.
    @State var stickerRotateLiveAngle: Double? = nil
    /// Base copies of attached child shapes & text boxes captured when a Notes/Tape sticker
    /// rotation begins, so rotating a sticker with mixed ink + shape + text children previews
    /// via lightweight local overrides (`lassoCommittedShapeOverrides` / `liveChildTextBoxTransforms`)
    /// without cloning or assigning `VeritasDocument` every frame.
    @State var stickerRotateBaseShapes: [ShapeObject] = []
    @State var stickerRotateBaseTextBoxes: [NoteTextBox] = []
    @State var liveChildTextBoxTransforms: [UUID: (rect: RectD, rotation: Double)] = [:]
    /// Pane-local staged document used during active multi-element lasso resize/rotate or
    /// Insert Space drags so 120Hz gesture frames avoid triggering parent `@Binding` /
    /// `.onChange(of: document.*)` cascades until `.onEnded` commits once.
    @State var stagedLiveDocument: VeritasDocument? = nil
    /// Base copies of a paper sticker's attached ink, captured once when a rotate gesture begins.
    /// The live rotation re-derives every frame from these (so it never drifts) and mirrors the
    /// result straight into `spatialIndex`, letting Metal redraw the rotating handwriting without
    /// copying or re-rendering the whole document every frame — which is what made rotating a
    /// Notes sticker sluggish on large multi-page notes.
    @State var stickerRotateAttachedStrokes: [InkStroke] = []
    /// Bumped every frame of that ink-only live rotation to force the Metal canvas to redraw
    /// (its change detection is otherwise keyed on `document.modifiedAt`, which that path leaves
    /// untouched until the gesture commits).
    @State var liveInkRotationNonce: Int = 0
    @State var committedStickerOverrides: [UUID: RectD] = [:]
    @State var committedTextBoxOverrides: [UUID: RectD] = [:]
    @State var committedImageOverrides: [UUID: RectD] = [:]
    @State var committedTableOverrides: [UUID: RectD] = [:]
    @State var directDraggedStickerID: UUID?
    @State var directStickerDragDelta: Vec2 = .zero
    /// Live image move. Like the sticker/shape paths, a directly dragged photo renders from this
    /// local delta and the document rect is written once, on release. Writing it every frame
    /// invalidated the page raster mid-drag, which is what read as flicker.
    @State var directDraggedImageID: UUID?
    @State var directImageDragDelta: Vec2 = .zero
    @State var imageDragStartRect: RectD?
    @State var hasPushedImageMoveUndo = false
    /// Extra bottom padding (screen pts) needed to keep the rich-text formatting bar clear of a
    /// docked iPadOS keyboard. Zero while no keyboard is up or while a floating keyboard is
    /// positioned mid-screen (we only lift for full-width, bottom-anchored keyboards).
    @State var keyboardDockedOverlap: CGFloat = 0

    @State var showInNoteSearch = false
    @State var searchQuery = ""
    @State var searchHits: [HandwritingSearchHit] = []
    @State var selectedSearchHitIndex: Int = 0
    @State var highlightedHitRect: (pageIndex: Int, normRect: RectD)?
    @State var lassoPDFRegion: (pageIndex: Int, canvasRect: RectD)? = nil
    @State var pendingTextBoxWordSelect: (boxID: UUID, trigger: RichTextWordSelectionTrigger)? = nil
    @State var pdfWordSelection: PDFAndExportManager.PDFWordSelectionMatch? = nil
    @State var pdfWordExpandedToLine: Bool = false
    @State var pdfSelectionStartAnchor: Vec2? = nil
    @State var pdfSelectionEndAnchor: Vec2? = nil
    @State var pdfHandleDragBaseAnchor: Vec2? = nil
    @State var isDraggingSelectionAnchor: Bool = false
    @GestureState var isPDFAnchorGestureActive: Bool = false
    @GestureState var isElementResizeDragActive: Bool = false
    @State var lookupDictionaryItem: PDFDictionaryLookupItem? = nil
    @State var backlinksByPage: [Int: [VeritasLibraryStore.VeritasBacklinkReference]] = [:]
    @State var inNoteImportProgress: (filename: String, progress: Double)? = nil
    @State var activeInNoteImportTask: Task<Void, Never>? = nil
    @State var inNoteImportCancelFlag: VeritasCancellationFlag? = nil
    @State var showLocalBacklinksPopover = false
    @State var hideNewNoteQuickBar = false

    @State var selectedShapeID: UUID?
    @State var editingShapeLabelID: UUID?
    @State var shapeDragStartRect: RectD?
    @State var shapeDragStartVertices: [Vec2]?
    @State var liveShapeCustomVertices: (id: UUID, vertices: [Vec2]?)? = nil
    @State var shapeRotateStartAngle: Double?
    @State var liveShapeTransform: (id: UUID, rect: RectD, rotation: Double)?
    @State var liveArrowTransform: (id: UUID, start: Vec2, end: Vec2, control: Vec2?)?
    @State var liveOrthogonalRoute: (id: UUID, points: [Vec2])?
    @State var orthogonalSegmentDragStart: (shapeID: UUID, route: [Vec2], index: Int)?
    @State var arrowDragStart: (start: Vec2, end: Vec2, control: Vec2?)?
    @State var arrowPendingAttachments: (shapeID: UUID, start: ArrowEndpointAttachment?, end: ArrowEndpointAttachment?)? = nil
    @State var arrowSnapIndicator: UniversalConnectorHelper.SnapCandidate? = nil

    @State var hasPushedUndoInEraseGesture = false
    @State var didEraseMutateDocument = false
    @State var activePartialEraseMaskIndexByShape: [UUID: Int] = [:]
    // Each touched shape records the actual sampled radii in its live masks.
    @State var eraseGesturePartialShapeIDs: Set<UUID> = []
    @State var eraseGestureInitialMaskCountByShape: [UUID: Int] = [:]

    enum LassoCombineMode {
        case replace, add, subtract
    }
    @State var lassoCombineMode: LassoCombineMode = .replace
    @State var lassoSelectedStrokeIDs: [UUID] = []
    @State var lassoSelectedShapeIDs: [UUID] = []
    @State var lassoSelectedTextBoxIDs: [UUID] = []
    @State var lassoSelectedImageIDs: [UUID] = []
    @State var lassoSelectedStickerIDs: [UUID] = []
    @State var lassoSelectedMediaIDs: [UUID] = []
    @State var lassoSelectedTapeIDs: [UUID] = []
    @State var lassoSelectedPDFPageIDs: [UUID] = []
    @State var lassoSelectedMindMapIDs: [UUID] = []
    @State var lassoSelectedPinIDs: [UUID] = []
    @State var lassoSelectedTableIDs: [UUID] = []
    @State var lassoSelectionPolygon: [Vec2] = []
    @State var liveLassoDrawingPolygon: [Vec2] = []
    @State var liveLassoDrawingClosed: Bool = false
    @State var lassoSelectionRect: RectD = .zero
    @State var lassoDragTranslationCanvas: Vec2 = .zero
    @State var dragBaselinePageCount: Int? = nil
    @State var alignmentKeyObjectID: UUID? = nil
    @State var isKeyObjectAlignmentMode: Bool = false
    @State var stickerResizeBaseSnapshot: CanvasSelectionTransforms.ScaleSnapshot?
    @State var lassoResizeStartRect: RectD?
    @State var lassoResizeLiveRect: RectD?
    // One document-space transform while the original ink and index remain fixed.
    private var transformingInkIDs: Set<UUID>? {
        guard let snapshot = lassoRotateSnapshot ?? lassoResizeSnapshot else { return nil }
        // A paper sticker can bring along strokes outside the original marquee.
        return Set(snapshot.strokes.map(\.id))
    }

    var liveInkAffine: CGAffineTransform? {
        if let base = lassoResizeStartRect, let rect = lassoResizeLiveRect,
           lassoResizeSnapshot?.strokes.isEmpty == false, base.width > 0, base.height > 0 {
            let sx = CGFloat(rect.width / base.width)
            let sy = CGFloat(rect.height / base.height)
            let angle = CGFloat(lassoResizeBaseAngle)
            if abs(angle) > 1e-4 {
                return CGAffineTransform(translationX: CGFloat(rect.midX), y: CGFloat(rect.midY))
                    .rotated(by: angle)
                    .scaledBy(x: sx, y: sy)
                    .rotated(by: -angle)
                    .translatedBy(x: CGFloat(-base.midX), y: CGFloat(-base.midY))
            }
            return CGAffineTransform(translationX: CGFloat(rect.x), y: CGFloat(rect.y))
                .scaledBy(x: sx, y: sy)
                .translatedBy(x: CGFloat(-base.x), y: CGFloat(-base.y))
        }
        if let pivot = lassoRotatePivot, lassoRotateSnapshot?.strokes.isEmpty == false {
            return CGAffineTransform(translationX: pivot.x, y: pivot.y)
                .rotated(by: lassoRotateLiveDelta).translatedBy(x: -pivot.x, y: -pivot.y)
        }
        return nil
    }
    /// Retained oriented selection box for strokes and multi-item selections so
    /// rotating/resizing/moving never snaps the anchor back to 0 degrees.
    @State var lassoSelectionPose: (selection: CanvasSelectionSets, rect: RectD, angle: Double)? = nil
    @State var lassoResizeBaseAngle = 0.0
    @State var lassoResizeBasePolygon: [Vec2] = []
    @State var lassoResizeSnapshot: CanvasSelectionTransforms.ScaleSnapshot?
    @State var lassoResizeCorner: (CGFloat, CGFloat)?
    @State var lassoRotateAnchorPointerAngle: Double?
    @State var lassoRotatePivot: Vec2?
    @State var lassoRotateBaseRect: RectD?
    @State var lassoRotateBaseBoxRect: RectD?
    @State var lassoRotateBaseBoxAngle: Double = 0.0
    @State var lassoRotateLiveDelta: Double = 0.0
    @State var lassoRotateBasePolygon: [Vec2] = []
    @State var lassoRotateSnapshot: CanvasSelectionTransforms.ScaleSnapshot?
    var copiedLassoPayload: VeritasEditorClipboard.LassoBundle? {
        get { VeritasEditorClipboard.shared.lassoPayload }
        nonmutating set { VeritasEditorClipboard.shared.lassoPayload = newValue }
    }
    @State var pendingPasteCanvasPoint: Vec2? = nil
    /// Measured size of the floating paste pill, used to keep it fully inside the pane.
    @State var floatingPastePillSize: CGSize = .zero
    @State var showLassoStylePopover = false
    @State var lassoStrokeWidthSlider: Double = 3.1875
    @State var lassoCustomColor: Color = .blue
    @State var hasPushedLassoStyleUndo = false
    @State var lassoFillOpacity: Double = 1.0
    @State var lassoCustomFillColor: Color = .blue
    @State var hasPushedLassoFillUndo = false
    @State var lassoTapeWidthSlider: Double = 24.0
    @State var hasPushedLassoTapeWidthUndo = false
    @State var lassoCommittedShapeOverrides: [UUID: ShapeObject] = [:]
    @State var committedLassoBoundsOverride: (rect: RectD, selection: CanvasSelectionSets, expectedModifiedAt: Date)? = nil

    @State var showShapeActionFillPopover = false
    @State var showShapeActionStrokePopover = false
    @State var hasPushedShapeStrokeUndo = false
    @State var actionCustomFillColor: Color = .blue
    @State var actionShapeFillOpacity: Double = 1.0
    @State var hasPushedShapeFillUndo = false
    @State var actionCustomStrokeColor: Color = .black
    @State var actionShapeStrokeOpacity: Double = 1.0
    @State var hasPushedShapeStrokeOpacityUndo = false
    @State var showTextActionColorPopover = false
    @State var actionCustomTextColor: Color = .black
    @State var actionTextOpacity: Double = 1.0
    @State var hasPushedTextOpacityUndo = false
    @State var lassoStrokeOpacitySlider: Double = 1.0
    @State var hasPushedLassoOpacityUndo = false

    enum LongPressTagTarget: Equatable {
        case page(UUID)
        case image(UUID)
        case sticker(UUID)
        case media(UUID)
    }
    @State var longPressTagTarget: LongPressTagTarget? = nil
    @State var longPressCustomTagDraft = ""
    @State var isConvertingHandwriting = false
    @State var hasAppliedInitialCentering = false
    @State var hasAppliedInitialSearchJump = false
    @State var userHasManuallyNavigated = false
    @State var viewportSyncTick: Int = 0
    /// Priority 2 frame coalescer: set while a deferred `publishToolbarState` is already queued
    /// for the next runloop turn, so several `.onChange` handlers in one update collapse to one.
    @State var toolbarPublishScheduled = false
    @State var isNoteOCRIndexing = false
    @State var isLocalAlignmentBarOpen = false
    @State var localToolbarDockDropTarget: ToolbarDockEdge? = nil

    static let allSystemFontFamilies: [String] = {
        var fams = UIFont.familyNames
        if !fams.contains("Inter") { fams.append("Inter") }
        return fams.sorted()
    }()

    @State var selectedTextBoxID: UUID?
    @State var editingTextBoxID: UUID?
    /// One-shot list-format command (checklist / bullet / numbered) dispatched from the
    /// full-width text formatting bar into the active `RichTextBoxHostView` so the prefix is
    /// toggled at the caret's line instead of blindly appended to the end of the text.
    @State var textBoxListCommand: RichTextListCommand?
    var copiedTextBoxPayload: NoteTextBox? {
        get { VeritasEditorClipboard.shared.textBoxPayload }
        nonmutating set { VeritasEditorClipboard.shared.textBoxPayload = newValue }
    }
    @State var showTextFontPopover = false
    @State var fontSearchQuery = ""
    @State var textBoxWidthDragStart: (id: UUID, width: Double)?

    @State var showPinsPanel = false
    @State var editingPinID: UUID?
    @State var tableInsertion: TableInsertionPoint<Vec2>?
    @State var collectionRequest: CollectionPlacementRequest?
    @State var selectedTableID: UUID?
    @State var editingTableCell: VeritasTableCellSelection?
    @State var selectedMindMapNodeRef: VeritasMindMapNodeSelection?
    @State var longPressCanvasMenuPoint: Vec2?
    /// Measured size of the long-press canvas action bar, used to keep it fully inside the pane.
    @State var longPressMenuBarSize: CGSize = .zero

    // MARK: Insert Space tool state
    /// Axis the currently placed rail belongs to. Lets an axis switch re-seed the rail
    /// while a press-and-hold placement (which forces `.row`) never disturbs its point.
    @State var insertSpaceRailAxis: InsertSpaceAxis?
    /// Position of the insertion rail **along the active axis**, in canvas coordinates
    /// (canvas Y for `.row`, canvas X for `.column`; nil = none placed).
    @State var insertSpaceLinePos: Double?
    /// One-shot placement supplied by the press-and-hold capsule so the tool's
    /// activation handler honors the pressed point instead of the viewport center.
    @State var insertSpacePendingPlacePos: Double?
    /// Axis coordinate of the finger when the current drag began (used to derive travel).
    @State var insertSpaceDragAnchorPos: Double?
    /// Axis coordinate of the insertion rail when the current drag began.
    @State var insertSpaceDragStartLinePos: Double?
    /// Axis the in-flight drag was started on, so a late binding change can never make the
    /// commit pass read the wrong component of the live delta.
    @State var insertSpaceDragAxis: InsertSpaceAxis?
    /// Document captured before the drag so each frame recomputes from a clean base
    /// (no accumulated translation drift) and cancellation can roll back exactly.
    // Capture the source layout once. During rail motion only the destination
    // changes, so the same local object render can follow the rail.
    @State var railSourceRects: [UUID: RectD] = [:]
    @State var railContentBottom: Double?
    @State var insertSpaceDragBaseDocument: VeritasDocument?
    @State var insertSpaceIsDragging = false
    @State var insertSpaceDidPushUndo = false
    @State var insertSpaceDidMutate = false
    /// Index in `undoStack` of the snapshot pushed for the in-flight Insert Space drag. Used to
    /// discard exactly that entry (never a newer one) when the drag is cancelled or ends unmoved.
    @State var insertSpaceUndoMarker: Int?
    @State var insertSpaceHasDraggedOnce = false
    /// Ink strokes on the far side of the insertion rail (below it for `.row`, to its
    /// right for `.column`), offset live through the Metal renderer (instead of
    /// per-frame document/spatial-index churn) while the rail is dragged.
    @State var insertSpaceObjectIDs: Set<UUID>?
    @State var insertSpaceShiftedStrokeIDs: Set<UUID>?
    @State var insertSpaceLiveStrokeDelta: Vec2?
    @GestureState var insertSpaceGestureActive = false

    @Environment(\.scenePhase) var scenePhase

    var assetDirectory: URL {
        store.assetDirectory(for: document.id)
    }

    var isPagedCanvas: Bool {
        document.layoutMode != .whiteboard && document.layoutMode != .textDocument
    }

    var activeInkColor: ColorRGBA {
        switch activeTool {
        case .pencil: return styleState.pencilColor
        case .highlighter: return styleState.highlighterColor
        case .eraser, .shapes, .lasso, .textBox, .tape, .pointer, .pan, .ruler, .insertSpace:
            return styleState.penColor
        case .pen, .fountain, .applePen:
            return styleState.penColor
        }
    }

    var activeInkColorMode: InkColorMode {
        switch activeTool {
        case .pencil: return styleState.pencilColorMode
        case .highlighter: return .adaptive
        default: return styleState.penColorMode
        }
    }

    var activeInkWidth: Double {
        switch activeTool {
        case .pen: return styleState.ballpointWidth
        case .fountain: return styleState.fountainWidth
        case .highlighter: return styleState.highlighterWidth
        case .pencil: return styleState.pencilWidth
        default: return styleState.penWidth
        }
    }

    var currentRulerGeometry: ActiveRulerGeometry? {
        guard showRulerAlongsideTools, (!isSplitOpen || isFocusedPane) else { return nil }
        return RulerOverlayView.edgeGeometry(
            center: rulerCenter,
            angleDegrees: rulerAngleDegrees,
            unit: rulerUnit,
            viewport: viewport,
            containerSize: containerSize
        )
    }

    var currentCompassGeometry: ActiveCompassGeometry? {
        guard showCompassOverlay, (!isSplitOpen || isFocusedPane) else { return nil }
        return ActiveCompassGeometry(
            center: compassCenterCanvas,
            radius: compassRadiusCanvas,
            snapThresholdCanvas: 24.0 / max(Double(viewport.zoom), 0.25)
        )
    }

    var showRulerAlongsideTools: Bool { showRulerPersistent }

    var shiftedLassoRect: RectD? {
        guard hasLassoSelection else { return nil }
        if lassoResizeSnapshot != nil, let base = lassoResizeStartRect {
            return (lassoResizeLiveRect ?? base).rotatedBounds(by: lassoResizeBaseAngle)
        }
        if lassoRotateSnapshot == nil, lassoResizeSnapshot == nil,
           let ov = committedLassoBoundsOverride,
           ov.selection == currentLassoSelectionSets {
            return RectD(
                x: ov.rect.x + lassoDragTranslationCanvas.x,
                y: ov.rect.y + lassoDragTranslationCanvas.y,
                width: ov.rect.width,
                height: ov.rect.height
            )
        }
        let textOverrides: [UUID: RectD] = {
            guard !lassoSelectedTextBoxIDs.isEmpty else { return [:] }
            var map: [UUID: RectD] = [:]
            for box in document.textBoxes where lassoSelectedTextBoxIDs.contains(box.id) {
                var effBox = box
                if let ovRect = committedTextBoxOverrides[box.id] {
                    effBox.rect = ovRect
                }
                map[box.id] = effectiveTextHitRect(for: effBox)
            }
            return map
        }()
        var union = CanvasSelectionTransforms.liveSelectionBounds(
            of: document,
            selection: currentLassoSelectionSets,
            translation: lassoDragTranslationCanvas,
            overrides: activeConnectorOverrides,
            liveOrthogonalRoute: liveOrthogonalRoute,
            liveArrowOverride: liveArrowTransform,
            rectOverrides: textOverrides
        )
        if let pdfReg = lassoPDFRegion {
            let r = RectD(
                x: pdfReg.canvasRect.x + lassoDragTranslationCanvas.x,
                y: pdfReg.canvasRect.y + lassoDragTranslationCanvas.y,
                width: pdfReg.canvasRect.width,
                height: pdfReg.canvasRect.height
            )
            union = union.map { $0.union(r) } ?? r
        }
        guard let rect = union, rect.width > 0, rect.height > 0 else { return nil }
        return rect
    }

    var shiftedLassoPolygon: [Vec2] {
        guard hasLassoSelection, lassoSelectionPolygon.count >= 3 else { return [] }
        return lassoSelectionPolygon.map { $0 + lassoDragTranslationCanvas }
    }

    var hasActiveToolbarSubTray: Bool {
        switch activeTool {
        case .pen, .fountain, .applePen, .pencil, .highlighter, .eraser, .shapes, .lasso, .tape, .pointer:
            return true
        default:
            return false
        }
    }

    /// Computes final edge clearances for drawers/search/scrubber:
    /// - In unified mode (`hostsOwnChrome == false`), honors `chromeInsets` computed by `NoteEditorView`.
    /// - In mixed Split mode (`hostsOwnChrome == true`), clears the pane's own top header + docked toolbar.
    var effectiveChromeInsets: PaneChromeInsets {
        guard hostsOwnChrome else { return chromeInsets }
        let subTrayVisible = hasActiveToolbarSubTray || isLocalAlignmentBarOpen
        let topTwoRow = (settings.toolbarDock == .top && containerSize.width < 680)
        let topClearance: CGFloat = {
            if settings.toolbarDock == .top {
                return topTwoRow ? (subTrayVisible ? 174 : 124) : (subTrayVisible ? 124 : 72)
            }
            return 66
        }()
        let bottomClearance: CGFloat = settings.toolbarDock == .bottom ? (subTrayVisible ? 116 : 68) : 0
        let leadingClearance: CGFloat = settings.toolbarDock == .left ? (subTrayVisible ? 132 : 76) : 0
        let trailingClearance: CGFloat = settings.toolbarDock == .right ? (subTrayVisible ? 132 : 76) : 0
        return PaneChromeInsets(
            top: max(chromeInsets.top, topClearance),
            bottom: max(chromeInsets.bottom, bottomClearance),
            leading: max(chromeInsets.leading, leadingClearance),
            trailing: max(chromeInsets.trailing, trailingClearance)
        )
    }

    private struct PaneToolbarSyncSignature: Equatable {
        let docID: UUID
        let isFocused: Bool
        let undoCount: Int
        let redoCount: Int
        let selCount: Int
        let keyID: UUID?
        let isKeyMode: Bool
        let shapeID: UUID?
        let textBoxID: UUID?
        let imageID: UUID?
        let stickerID: UUID?
        let mediaEmbedID: UUID?
        let tableID: UUID?
        let whiteboardPDFID: UUID?
        let pageIndex: Int
        let showDrawer: Bool
        let showSearch: Bool
        let showPins: Bool
        let backlinkCount: Int
        let paneSize: CGSize
    }

    private var toolbarSyncSignature: PaneToolbarSyncSignature {
        PaneToolbarSyncSignature(
            docID: document.id,
            isFocused: isFocusedPane,
            undoCount: undoStack.count,
            redoCount: redoStack.count,
            selCount: lassoSelectionElementCount,
            keyID: alignmentKeyObjectID,
            isKeyMode: isKeyObjectAlignmentMode,
            shapeID: selectedShapeID,
            textBoxID: selectedTextBoxID,
            imageID: selectedImageID,
            stickerID: selectedStickerID,
            mediaEmbedID: selectedMediaEmbedID,
            tableID: selectedTableID,
            whiteboardPDFID: selectedWhiteboardPDFPageID,
            pageIndex: currentPageIndex,
            showDrawer: showPageManager,
            showSearch: showInNoteSearch,
            showPins: showPinsPanel,
            backlinkCount: backlinksByPage.values.reduce(0) { $0 + $1.count },
            paneSize: containerSize
        )
    }

    var body: some View {
        let _ = EditorOpenBreadcrumbs.recordCanvasEntry(
            docID: document.id,
            mode: document.layoutMode,
            paneRole: paneRole,
            diagnostics: paneRenderDiagnostics
        )
        let geoContent = GeometryReader { geo in
            attachPaneGeometryModifiers(
                to: ZStack {
                // 1. Opaque Paper Sheet Backing
                IsolatedEditorNode {
                    PaperBackgroundFillLayer(
                        document: displayDocument,
                        palette: palette,
                        viewport: viewport
                    )
                }

                // 2. Paper dots/lines/grid pattern
                IsolatedEditorNode {
                    PaperPatternUnderlayView(
                        document: displayDocument,
                        viewport: viewport
                    )
                }

                // 3. Imported PDF Vector Pages
                IsolatedEditorNode {
                    PDFBackgroundCanvasLayer(
                        document: displayDocument,
                        viewport: viewport,
                        assetDirectory: assetDirectory,
                        liveWhiteboardPDFTransform: liveWhiteboardPDFRect,
                        committedWhiteboardPDFOverrides: committedWhiteboardPDFOverrides,
                        lassoShiftedPDFPageIDs: Set(lassoSelectedPDFPageIDs),
                        lassoDragTranslation: lassoDragTranslationCanvas
                    )
                }

                // 3.1 Page outline + subtly highlighted seam between pages, above
                // imported PDFs so the page change stays visible on full-bleed PDFs.
                IsolatedEditorNode {
                    PageBoundaryOverlay(
                        document: displayDocument,
                        palette: palette,
                        viewport: viewport
                    )
                }

                // 3a. Search / Excerpt Highlights
                if highlightedHitRect != nil {
                    IsolatedEditorNode {
                        PaperCanvasUnderlayView(
                            document: displayDocument,
                            palette: palette,
                            viewport: viewport,
                            contentMatchesTheme: settings.contentMatchesTheme,
                            highlightedHitRect: highlightedHitRect,
                            assetDirectory: assetDirectory,
                            stickersDirectory: store.stickersDirectory,
                            filterElementsAboveInk: false,
                            includePattern: false,
                            includeElements: false,
                            includeSearchHighlight: true
                        )
                        .equatable()
                    }
                }

                // 3b. Elements ordered BELOW Ink
                IsolatedEditorNode {
                    belowInkElementsLayer
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                IsolatedEditorNode {
                    if spatialIndex.hasFilledInk { closedInkFills }
                }

                // 4. 240Hz Raw UIKit Touch + Metal Vector Ink Layer
                IsolatedEditorNode {
                    inkCanvasLayerView(containerWidth: geo.size.width)
                }

                // Double-tap PDF word/line selection highlight + draggable start/end handles
                if let pdfSel = pdfWordSelection {
                    IsolatedEditorNode {
                        pdfWordHighlightOverlay(selection: pdfSel, expandedToLine: pdfWordExpandedToLine)
                    }
                    .zIndex(34)
                }

                // Floating 1-finger Tap-to-Paste menu pill at canvas tap location
                if let pastePt = pendingPasteCanvasPoint,
                   canPasteClipboardContent {
                    IsolatedEditorNode {
                        floatingPastePillView(pastePt: pastePt, containerSize: geo.size)
                    }
                }

                // 5. Above-Ink Elements + Selection Handles
                IsolatedEditorNode {
                    interactiveOverlaysLayer
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)

                // 5a. Tables, Mind Maps & Pins
                IsolatedEditorNode {
                    CanvasRichObjectsOverlayLayer(
                        document: displayDocumentBinding,
                        viewport: viewport,
                        palette: palette,
                        isDarkPaper: displayDocument.paperColor.isDarkPaper,
                        contentMatchesTheme: settings.contentMatchesTheme,
                        selectedTableID: $selectedTableID,
                        editingCell: $editingTableCell,
                        selectedNodeRef: $selectedMindMapNodeRef,
                        editingPinID: $editingPinID,
                        containerSize: geo.size,
                        lassoShiftedMindMapIDs: Set(lassoSelectedMindMapIDs),
                        lassoShiftedPinIDs: Set(lassoSelectedPinIDs),
                        lassoShiftedTableIDs: Set(lassoSelectedTableIDs),
                        lassoDragTranslation: lassoDragTranslationCanvas,
                        clampTableRect: { rect in clampedLiveCrossPageRect(rect) },
                        coordinateSpaceName: paneRole.coordinateSpaceName,
                        onInteraction: { focusPane() },
                        onDuplicatePin: { pinID in
                            focusPane()
                            guard let src = document.pins.first(where: { $0.id == pinID }) else { return }
                            pushUndoSnapshot()
                            var copy = src
                            copy.id = UUID()
                            copy.title = src.title.isEmpty ? "Pin" : "\(src.title) Copy"
                            copy.position = Vec2(src.position.x + 28, src.position.y + 28)
                            document.pins.append(copy)
                            editingPinID = copy.id
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        },
                        onPushUndo: {
                            focusPane()
                            pushUndoSnapshot()
                        },
                        onSave: {
                            UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
                            let bottomY = richestPinOrMindMapOrTableBottomY(in: document)
                            finalizeAutoPagesAfterMove(touchedMaxY: bottomY)
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                            ocrIndexer.syncTypedContentImmediately(document: document)
                        }
                    )
                    .modifier(TableCollectionHost(document: $document, store: store, palette: palette,
                                                  prepare: focusPane, replace: replaceWithCollection))
                }

                IsolatedEditorNode {
                    if !document.collectionReferences.isEmpty {
                        CanvasCollectionLayer(note: document, viewport: viewport, size: geo.size,
                                              space: paneRole.coordinateSpaceName, store: store.collections,
                                              palette: palette, focus: focusPane,
                                              present: { presentCollection($0) }, commit: { change in
                            do { try commitCollection(change) }
                            catch { onShowToast(error.localizedDescription) }
                        })
                        .id(document.id)
                    }
                }

                if let snapCand = arrowSnapIndicator {
                    connectorSnapIndicatorOverlay(candidate: snapCand)
                        .allowsHitTesting(false)
                        .zIndex(39)
                }

                // 5b. Masking Tape
                IsolatedEditorNode {
                    TapeCanvasOverlayView(
                        document: displayDocument,
                        viewport: viewport,
                        lassoShiftedTapeIDs: Set(lassoSelectedTapeIDs),
                        lassoDragTranslation: lassoDragTranslationCanvas
                    )
                    .allowsHitTesting(false)
                }

                // Selection chrome sits ABOVE the canvas content but BELOW every piece of
                // interactive chrome, so its dashed bounds, full-rect transparent drag layer,
                // "Move" pill and corner handles can never cover the floating toolbar, the page
                // scrubber, the zoom pill, the page/media drawer, the in-note search bar, or the
                // PDF word-selection "Excerpt" pill.
                //
                // Outer-ZStack z-order bands (keep in sync when adding overlays):
                //    0              canvas content, element overlays & element action pills
                //    20 / 21 / 22   lasso marquee → lasso selection box → lone shape handles
                //    34             PDF word-selection highlight + action pill
                //    39 / 41        snap indicator & compass; Insert-Space rail
                //    42             per-pane chrome (toolbar, zoom pill, scrubber, drawer, search)
                //    48             pins panel / long-press canvas menu
                IsolatedEditorNode {
                    liveLassoDrawingOverlay
                }
                .zIndex(20)
                IsolatedEditorNode {
                    lassoSelectionOverlay.allowsHitTesting(activeTool != .pan)
                }
                .zIndex(21)
                IsolatedEditorNode {
                    loneUnifiedShapeHandlesOverlay.allowsHitTesting(activeTool != .pan)
                }
                .zIndex(22)

                // Apple-Notes-style Insert Space insertion line. Only present while the
                // Insert Space tool is active, and it sits above every element overlay so
                // its gesture captures the touch instead of selecting/moving elements.
                if activeTool == .insertSpace && (!isSplitOpen || isFocusedPane) {
                    IsolatedEditorNode {
                        insertSpaceOverlayLayer(containerSize: geo.size)
                    }
                    .zIndex(41)
                }

                // 6. Full-Viewport Compass Ruler Overlay (focused pane only)
                if showRulerAlongsideTools && (!isSplitOpen || isFocusedPane) {
                    LazyTypeErasedNode {
                        RulerOverlayView(
                            isPresented: Binding(
                                get: { showRulerAlongsideTools },
                                set: { show in
                                    showRulerPersistent = show
                                    if !show && activeTool == .ruler {
                                        activeTool = previousInkTool
                                    }
                                }
                            ),
                            center: $rulerCenter,
                            angleDegrees: $rulerAngleDegrees,
                            unit: $rulerUnit,
                            viewport: viewport,
                            containerSize: geo.size,
                            palette: palette,
                            coordinateSpaceName: paneRole.coordinateSpaceName,
                            onInteraction: { focusPane() }
                        )
                    }
                }

                // 6b. Interactive Drafting Compass (focused pane only)
                if showCompassOverlay && (!isSplitOpen || isFocusedPane) {
                    LazyTypeErasedNode {
                        compassOverlayLayer
                    }
                    .zIndex(39)
                }

                if showPinsPanel || longPressCanvasMenuPoint != nil {
                    LazyTypeErasedNode {
                        ZStack {
                            auxiliaryOverlaysLayer(containerSize: geo.size)
                        }
                    }
                    .zIndex(48)
                }

                // 7. Per-Pane Chrome, Action Pills, Search, Audio Bar, Zoom Pill, Scrubber, Jump & Page Drawer
                LazyTypeErasedNode {
                    paneChromeLayer(containerSize: geo.size)
                }
                .zIndex(42)

                if let prog = inNoteImportProgress {
                    ZStack {
                        Color.black.opacity(0.30)
                        VStack(spacing: 12) {
                            Text("Uploading File...")
                                .font(.headline)
                                .foregroundStyle(palette.primaryText)
                            ProgressView(value: prog.progress, total: 1.0)
                                .progressViewStyle(.linear)
                                .tint(palette.accentBlue)
                                .frame(width: 220)
                            Text(prog.filename)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.secondaryText)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .frame(maxWidth: 220)
                            Button("Cancel", role: .cancel) {
                                inNoteImportCancelFlag?.cancel()
                                activeInNoteImportTask?.cancel()
                                inNoteImportProgress = nil
                                inNoteImportCancelFlag = nil
                                activeInNoteImportTask = nil
                                onShowToast("Import cancelled")
                            }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                        .padding(.horizontal, 24)
                        .padding(.vertical, 20)
                        .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(palette.cardBorder, lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.22), radius: 16, y: 6)
                    }
                    .transition(.opacity)
                    .zIndex(60)
                }
            }
            .coordinateSpace(name: paneRole.coordinateSpaceName)
            .clipped(),
                geo: geo
            )
        }
        return attachPaneSyncAndBacklinkModifiers(to: attachPaneOverrideReconciliationModifiers(to: geoContent))
            .ignoresSafeArea(.keyboard, edges: .bottom)
            .sheet(item: $collectionRequest) { request in
                CollectionPlacementSheet(request: request, note: $document, store: store,
                                         palette: palette, matchTheme: settings.contentMatchesTheme, commit: commitCollection)
            }
            .sheet(item: $tableInsertion) { request in
                TableSizeSheet { template in
                    guard document.id == request.id else { return }
                    focusPane()
                    insertTableAtViewportCenter(at: request.point, template: template)
                }
                .tint(palette.accentBlue)
            }
            .sheet(item: $lookupDictionaryItem) { item in
                PDFDictionaryLookupSheet(term: item.term)
            }
    }

    // Give each modifier group its own type-checking boundary in Release builds.
    private func attachPaneGeometryModifiers<Content: View>(to content: Content, geo: GeometryProxy) -> some View {
        let lifecycle = attachPaneLifecycle(to: content, geo: geo)
        let events = attachPaneInputEvents(to: lifecycle, geo: geo)
        let selection = attachPaneSelectionChanges(to: events)
        return attachPaneResizeAndAppearanceChanges(to: selection, geo: geo)
    }

    private func attachPaneLifecycle<Content: View>(to content: Content, geo: GeometryProxy) -> some View {
        content
            .onAppear {
                containerSize = geo.size
                let rootFrame = geo.frame(in: .named(SplitPaneCommandBus.rootCoordinateSpaceName))
                commandBus.setPaneFrame(rootFrame, for: paneRole)
                if !isSplitOpen || isFocusedPane {
                    rulerCenter = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
                }
                handlePaneAppear(size: geo.size)
            }
            .onDisappear {
                handlePaneDisappear()
            }
            .onChange(of: geo.size) { _, newSize in
                containerSize = newSize
                let rootFrame = geo.frame(in: .named(SplitPaneCommandBus.rootCoordinateSpaceName))
                commandBus.setPaneFrame(rootFrame, for: paneRole)
                handlePaneSizeChanged(newSize)
            }
            .onChange(of: isSplitOpen) { _, _ in
                let rootFrame = geo.frame(in: .named(SplitPaneCommandBus.rootCoordinateSpaceName))
                commandBus.setPaneFrame(rootFrame, for: paneRole)
                registerCommandBusHandlers()
                scheduleToolbarPublish()
            }
            .onChange(of: paneRole) { _, _ in
                let rootFrame = geo.frame(in: .named(SplitPaneCommandBus.rootCoordinateSpaceName))
                commandBus.setPaneFrame(rootFrame, for: paneRole)
                registerCommandBusHandlers()
                scheduleToolbarPublish()
            }
            .onChange(of: isFocusedPane) { _, _ in
                registerCommandBusHandlers()
                scheduleToolbarPublish()
            }
    }

    private func attachPaneInputEvents<Content: View>(to content: Content, geo: GeometryProxy) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                updateKeyboardDockedOverlap(note: note, geo: geo)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                resetKeyboardDockOverlapIfNeeded()
            }
            .onChange(of: toolbarSyncSignature) { _, _ in
                scheduleToolbarPublish()
            }
            .onChange(of: activeTool) { _, newTool in
                handleActiveToolChanged(newTool)
            }
    }

    private func attachPaneSelectionChanges<Content: View>(to content: Content) -> some View {
        content
            .onChange(of: selectedShapeID) { _, _ in
                showShapeActionFillPopover = false
                showShapeActionStrokePopover = false
                shapeDragStartRect = nil
                shapeRotateStartAngle = nil
                arrowDragStart = nil
                VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
            }
            .onChange(of: selectedImageID) { _, _ in
                VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                imageDragStartRect = nil
                hasPushedImageMoveUndo = false
                directDraggedImageID = nil
                directImageDragDelta = .zero
            }
            .onChange(of: selectedStickerID) { _, _ in
                VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                imageDragStartRect = nil
                hasPushedImageMoveUndo = false
            }
            .onChange(of: selectedMediaEmbedID) { _, _ in
                VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                imageDragStartRect = nil
                hasPushedImageMoveUndo = false
            }
            .onChange(of: activeBoxIDs) { previous, current in
                removeReleasedEmptyBoxes(previous: previous, current: current)
            }
            .onChange(of: selectedTextBoxID) { _, _ in
                VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                imageDragStartRect = nil
                hasPushedImageMoveUndo = false
            }
            .onChange(of: selectedWhiteboardPDFPageID) { _, _ in
                VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
            }
    }

    private func removeReleasedEmptyBoxes(previous: Set<UUID>, current: Set<UUID>) {
        let released = previous.subtracting(current)
        guard !released.isEmpty else { return }
        let count = document.textBoxes.count
        document.textBoxes.removeAll { box in
            released.contains(box.id) && !box.isLocked &&
            box.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        if count != document.textBoxes.count {
            UniversalConnectorHelper.removeConnectorsWithMissingTargets(in: &document)
            highlightedHitRect = nil
            document.modifiedAt = Date()
            onSaveDocument(document)
        }
    }

    private func attachPaneResizeAndAppearanceChanges<Content: View>(to content: Content, geo: GeometryProxy) -> some View {
        content
            .onChange(of: isElementResizeDragActive) { _, active in
                if !active {
                    VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                    DispatchQueue.main.async {
                        guard !isElementResizeDragActive else { return }
                        if (shapeRotateStartAngle != nil || shapeDragStartRect != nil), selectedShapeID == nil,
                                  let pending = liveShapeTransform, lassoSelectedShapeIDs.contains(pending.id) {
                            finishReselectedShapeTransform(pending.id)
                        } else if shapeRotateStartAngle != nil, let pending = liveShapeTransform {
                            commitDirectShapeTransform(shapeID: pending.id)
                        }
                        if arrowDragStart != nil, let pending = liveArrowTransform {
                            commitDirectArrowTransform(shapeID: pending.id)
                        }
                        if lassoResizeStartRect != nil { finishLassoResize() }
                        if lassoRotateSnapshot != nil { finishLassoRotate() }
                        if stagedLiveDocument != nil && !insertSpaceIsDragging {
                            stagedLiveDocument = nil
                        }
                        if !liveChildTextBoxTransforms.isEmpty && stickerRotateStartAngle == nil && stickerResizeBaseSnapshot == nil {
                            liveChildTextBoxTransforms.removeAll()
                        }
                        if liveShapeCustomVertices != nil && shapeDragStartRect == nil {
                            liveShapeCustomVertices = nil
                        }
                    }
                }
            }
            .onChange(of: settings.contentMatchesTheme) { oldVal, newVal in
                if oldVal != newVal { flipSelectionColorsForPaperChange() }
            }
            .onChange(of: document.paperColor) { oldVal, newVal in
                if oldVal.isDarkPaper != newVal.isDarkPaper { flipSelectionColorsForPaperChange() }
            }
            .onChange(of: splitHighlightJump?.nonce) { _, _ in
                guard let jump = splitHighlightJump,
                      jump.noteID == document.id,
                      geo.size.width > 120,
                      geo.size.height > 120 else { return }
                focusPane()
                highlightedHitRect = (pageIndex: jump.pageIndex, normRect: jump.normRect)
                jumpToSearchTarget(
                    pageIndex: jump.pageIndex,
                    normRect: jump.normRect,
                    containerSize: geo.size,
                    animated: true
                )
            }
    }

    /// Clears the keyboard dock overlap when the keyboard goes away. Kept as a method rather
    /// than inline so the pane's modifier chain stays within the type checker's budget.
    private func resetKeyboardDockOverlapIfNeeded() {
        guard keyboardDockedOverlap != 0 else { return }
        withAnimation(.easeOut(duration: 0.22)) { keyboardDockedOverlap = 0 }
    }

    /// Lifts the rich-text formatting bar above a docked iPadOS keyboard.
    /// Only full-width, bottom-anchored keyboards count as "docked"; floating keyboards placed
    /// mid-screen are ignored. The editor already ignores the bottom safe area
    /// (`NoteEditorView.ignoresSafeArea(.all, edges: .bottom)`) and this pane ignores the keyboard
    /// safe area, so `geo.frame(in: .global).maxY` is the physical window bottom. The keyboard's
    /// end frame (which includes the shortcut/predictive bar) is therefore measured against it
    /// directly, plus a few points of breathing room so the bar never clips the shortcut bar.
    private func updateKeyboardDockedOverlap(note: Notification, geo: GeometryProxy) {
        guard let frameValue = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue else {
            if keyboardDockedOverlap != 0 {
                withAnimation(.easeOut(duration: 0.22)) { keyboardDockedOverlap = 0 }
            }
            return
        }
        let endFrame = frameValue.cgRectValue
        let window = Self.activeKeyWindow()
        let windowBounds = window?.bounds ?? CGRect(origin: .zero, size: geo.size)
        let isDocked = (window != nil)
            && endFrame.width >= windowBounds.width - 1
            && endFrame.maxY >= windowBounds.height - 1
        let newOverlap: CGFloat
        if isDocked {
            let paneFrame = geo.frame(in: .global)
            let breathingRoom: CGFloat = 8
            newOverlap = max(0, (paneFrame.maxY - endFrame.minY) + breathingRoom)
        } else {
            newOverlap = 0
        }
        guard abs(newOverlap - keyboardDockedOverlap) > 0.5 else { return }
        withAnimation(.easeOut(duration: 0.22)) { keyboardDockedOverlap = newOverlap }
    }

    private static func activeKeyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }
    }

    var displayDocument: VeritasDocument {
        stagedLiveDocument ?? document
    }

    var displayDocumentBinding: Binding<VeritasDocument> {
        Binding(
            get: { stagedLiveDocument ?? document },
            set: { document = $0 }
        )
    }

    /// Bottom clearance for the text/shape formatting bars: normally the docked-toolbar
    /// clearance, but lifted above a docked keyboard while typing. Uses `max` so a short
    /// keyboard (or a floating one near the bottom) can never pull the bar downward.
    private func formatterBottomPadding(insets: PaneChromeInsets) -> CGFloat {
        let base = (!hostsOwnChrome && insets.bottom > 0) ? insets.bottom + 4 : 0
        return max(base, keyboardDockedOverlap)
    }

    private func attachPaneOverrideReconciliationModifiers<Content: View>(to content: Content) -> some View {
        content
            .onChange(of: document.shapes) { _, latestShapes in
                guard !lassoCommittedShapeOverrides.isEmpty else { return }
                let shapeByID = Dictionary(latestShapes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for (id, ov) in lassoCommittedShapeOverrides {
                    if let cur = shapeByID[id] {
                        if abs(cur.rect.x - ov.rect.x) < 1e-4 && abs(cur.rect.y - ov.rect.y) < 1e-4 &&
                           abs(cur.rotation - ov.rotation) < 1e-4 &&
                           cur.lineStart == ov.lineStart && cur.lineEnd == ov.lineEnd &&
                           cur.controlPoint == ov.controlPoint && cur.orthogonalWaypoints == ov.orthogonalWaypoints {
                            lassoCommittedShapeOverrides.removeValue(forKey: id)
                        }
                    } else {
                        lassoCommittedShapeOverrides.removeValue(forKey: id)
                    }
                }
            }
            .onChange(of: document.stickers) { _, latestStickers in
                guard !committedStickerOverrides.isEmpty else { return }
                let byID = Dictionary(latestStickers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for (id, ov) in committedStickerOverrides {
                    if let cur = byID[id] {
                        if abs(cur.rect.x - ov.x) < 1e-4 && abs(cur.rect.y - ov.y) < 1e-4 && abs(cur.rect.width - ov.width) < 1e-4 {
                            committedStickerOverrides.removeValue(forKey: id)
                        }
                    } else {
                        committedStickerOverrides.removeValue(forKey: id)
                    }
                }
            }
            .onChange(of: document.textBoxes) { _, latestBoxes in
                guard !committedTextBoxOverrides.isEmpty else { return }
                let byID = Dictionary(latestBoxes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for (id, ov) in committedTextBoxOverrides {
                    if let cur = byID[id] {
                        if abs(cur.rect.x - ov.x) < 1e-4 && abs(cur.rect.y - ov.y) < 1e-4 {
                            committedTextBoxOverrides.removeValue(forKey: id)
                        }
                    } else {
                        committedTextBoxOverrides.removeValue(forKey: id)
                    }
                }
            }
            .onChange(of: document.pages) { previous, latestPages in
                let order = latestPages.map(\.id)
                if previous.count == latestPages.count, previous.map(\.id) != order,
                   drawerIndexedOrder != order {
                    // Sibling panes and history restores do not receive the drawer callback.
                    spatialIndex.rebuild(from: document.strokes)
                    inkHistoryLink.canvas?.applyPageReorder(pages: latestPages, index: spatialIndex,
                                                            viewport: viewport)
                    canvasStructureNonce += 1
                }
                if drawerIndexedOrder != nil { drawerIndexedOrder = nil }
                guard !committedWhiteboardPDFOverrides.isEmpty else { return }
                let byID = Dictionary(latestPages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for (id, ov) in committedWhiteboardPDFOverrides {
                    if let cur = byID[id] {
                        if abs((cur.originX ?? 0.0) - ov.x) < 1e-4 && abs((cur.originY ?? 0.0) - ov.y) < 1e-4 && abs(cur.width - ov.width) < 1e-4 {
                            committedWhiteboardPDFOverrides.removeValue(forKey: id)
                        }
                    } else {
                        committedWhiteboardPDFOverrides.removeValue(forKey: id)
                    }
                }
            }
            .onChange(of: document.mediaEmbeds) { _, latestMedia in
                guard !committedMediaOverrides.isEmpty else { return }
                let byID = Dictionary(latestMedia.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for (id, ov) in committedMediaOverrides {
                    if let cur = byID[id] {
                        if abs(cur.rect.x - ov.x) < 1e-4 && abs(cur.rect.y - ov.y) < 1e-4 && abs(cur.rect.width - ov.width) < 1e-4 {
                            committedMediaOverrides.removeValue(forKey: id)
                        }
                    } else {
                        committedMediaOverrides.removeValue(forKey: id)
                    }
                }
            }
            .onChange(of: document.images) { _, latestImages in
                guard !committedImageOverrides.isEmpty else { return }
                let byID = Dictionary(latestImages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for (id, ov) in committedImageOverrides {
                    if let cur = byID[id] {
                        if abs(cur.rect.x - ov.x) < 1e-4 && abs(cur.rect.y - ov.y) < 1e-4 && abs(cur.rect.width - ov.width) < 1e-4 {
                            committedImageOverrides.removeValue(forKey: id)
                        }
                    } else {
                        committedImageOverrides.removeValue(forKey: id)
                    }
                }
            }
            .onChange(of: document.tables) { _, latestTables in
                guard !committedTableOverrides.isEmpty else { return }
                let byID = Dictionary(latestTables.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for (id, ov) in committedTableOverrides {
                    if let cur = byID[id] {
                        if abs(cur.rect.x - ov.x) < 1e-4 && abs(cur.rect.y - ov.y) < 1e-4 && abs(cur.rect.width - ov.width) < 1e-4 {
                            committedTableOverrides.removeValue(forKey: id)
                        }
                    } else {
                        committedTableOverrides.removeValue(forKey: id)
                    }
                }
            }
            .onChange(of: document.modifiedAt) { _, latestDate in
                if let ov = committedLassoBoundsOverride, latestDate >= ov.expectedModifiedAt {
                    committedLassoBoundsOverride = nil
                }
            }
    }

    private func attachPaneSyncAndBacklinkModifiers<Content: View>(to content: Content) -> some View {
        content
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    syncAndFlushSave()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: .veritasBacklinksDidChange)) { notification in
                if let affected = notification.object as? Set<UUID>, !affected.contains(document.id) {
                    return
                }
                refreshBacklinks()
            }
            .onChange(of: backlinksByPage) { _, _ in
                scheduleToolbarPublish()
            }
            .task(id: viewportSyncTick) {
                guard viewportSyncTick > 0 else { return }
                try? await Task.sleep(nanoseconds: 850_000_000)
                guard !Task.isCancelled else { return }
                syncLastViewportToDocument(size: containerSize)
                store.scheduleSaveDocument(document, debounce: 0.15)
            }
    }

    // MARK: - Pane Chrome & Overlays (Drawer, Search, Scrubber, Mixed-Mode Own Chrome)

    @ViewBuilder
    private func paneChromeLayer(containerSize: CGSize) -> some View {
        let isEditingRichText = (editingTextBoxID != nil || editingShapeLabelID != nil)
        let insets = effectiveChromeInsets
        let isBottomOverlapZoom = (
            settings.toolbarDock == .bottom &&
            (hostsOwnChrome || isSplitOpen || containerSize.width < 1040 || (document.layoutMode == .singlePage && containerSize.width < 1120))
        )
        let pillLeading: CGFloat = max(14, insets.leading + (insets.leading > 0 ? 8 : 0))
        let pillTrailing: CGFloat = max(14, insets.trailing + (insets.trailing > 0 ? 8 : 0))
        let topDockNeedsSecondRow = (hostsOwnChrome && settings.toolbarDock == .top && containerSize.width < 680)

        ZStack {
            if hostsOwnChrome, let dropTarget = localToolbarDockDropTarget {
                paneOwnDockDropZonesOverlay(highlighted: dropTarget)
                    .allowsHitTesting(false)
                    .zIndex(5)
            }

            VStack(spacing: 8) {
                if hostsOwnChrome {
                    HStack(alignment: .top, spacing: 8) {
                        paneOwnTopLeftCluster
                        Spacer(minLength: 4)
                        if settings.toolbarDock == .top && !topDockNeedsSecondRow {
                            paneOwnFloatingToolbar(containerSize: containerSize)
                        }
                        Spacer(minLength: 4)
                        paneOwnTopRightCluster
                    }
                    .padding(.horizontal, 12)
                    .padding(.top, 12)

                    if topDockNeedsSecondRow {
                        paneOwnFloatingToolbar(containerSize: containerSize)
                            .padding(.horizontal, 12)
                    }
                } else {
                    Color.clear
                        .frame(height: max(12, insets.top))
                        .allowsHitTesting(false)
                }

                if showInNoteSearch {
                    inNoteSearchPanel
                        .padding(.leading, pillLeading)
                        .padding(.trailing, pillTrailing)
                }

                if audioManager.records(in: assetDirectory) || !document.audioTracks.isEmpty {
                    if !isSplitOpen || isFocusedPane || !document.audioTracks.isEmpty {
                        audioBarPill
                            .padding(.leading, pillLeading)
                            .padding(.trailing, pillTrailing)
                    }
                }

                Spacer()

                if let pdfWord = pdfWordSelection {
                    pdfWordSelectionActionPill(selection: pdfWord)
                        .veritasFloatingPillContainer(maxWidth: VeritasFloatingPillMetrics.maxPillWidth(paneWidth: containerSize.width))
                        .padding(.horizontal, 12)
                } else if hasLassoSelection, editingShapeLabelID == nil, editingTextBoxID == nil {
                    // Unified selection pill — it already folds in the per-type actions
                    // (edit text, shape kind, open, lock, detach, layer order, rotate,
                    // style …) for a lone element. It must win over the legacy per-type
                    // pills so a single, combined menu is the only one ever shown,
                    // however the element was selected (tap or lasso).
                    lassoActionPill
                        .padding(.horizontal, 12)
                } else if let imgSelID = selectedImageID, document.images.contains(where: { $0.id == imgSelID }) {
                    imageSelectedActionPill(imageID: imgSelID)
                        .veritasFloatingPillContainer(maxWidth: VeritasFloatingPillMetrics.maxPillWidth(paneWidth: containerSize.width))
                        .padding(.horizontal, 12)
                } else if let stSelID = selectedStickerID, document.stickers.contains(where: { $0.id == stSelID }) {
                    stickerSelectedActionPill(stickerID: stSelID)
                        .veritasFloatingPillContainer(maxWidth: VeritasFloatingPillMetrics.maxPillWidth(paneWidth: containerSize.width))
                        .padding(.horizontal, 12)
                } else if let embSelID = selectedMediaEmbedID, document.mediaEmbeds.contains(where: { $0.id == embSelID }) {
                    mediaEmbedSelectedActionPill(embedID: embSelID)
                        .veritasFloatingPillContainer(maxWidth: VeritasFloatingPillMetrics.maxPillWidth(paneWidth: containerSize.width))
                        .padding(.horizontal, 12)
                } else if let pdfSelID = selectedWhiteboardPDFPageID,
                          document.layoutMode == .whiteboard,
                          document.pages.contains(where: { $0.id == pdfSelID && $0.pdfAssetFilename != nil }) {
                    whiteboardPDFSelectedActionPill(pageID: pdfSelID)
                        .veritasFloatingPillContainer(maxWidth: VeritasFloatingPillMetrics.maxPillWidth(paneWidth: containerSize.width))
                        .padding(.horizontal, 12)
                } else if let selID = selectedShapeID, document.shapes.contains(where: { $0.id == selID }), editingShapeLabelID == nil {
                    shapeSelectedActionPill(shapeID: selID)
                        .veritasFloatingPillContainer(maxWidth: VeritasFloatingPillMetrics.maxPillWidth(paneWidth: containerSize.width))
                        .padding(.horizontal, 12)
                } else if let boxSelID = selectedTextBoxID, document.textBoxes.contains(where: { $0.id == boxSelID }), editingTextBoxID == nil {
                    textBoxSelectedActionPill(boxID: boxSelID)
                        .veritasFloatingPillContainer(maxWidth: VeritasFloatingPillMetrics.maxPillWidth(paneWidth: containerSize.width))
                        .padding(.horizontal, 12)
                } else if shouldShowNewNoteQuickBar && (!isSplitOpen || isFocusedPane) {
                    newNoteQuickBar
                }

                ZStack(alignment: .bottom) {
                    let bottomShift: CGFloat = {
                        if !hostsOwnChrome && insets.bottom > 0 {
                            return insets.bottom + 4
                        }
                        if isBottomOverlapZoom {
                            return (hasActiveToolbarSubTray || isLocalAlignmentBarOpen) ? 108 : 60
                        }
                        return 0
                    }()

                    HStack {
                        if document.layoutMode == .singlePage {
                            HStack(spacing: 8) {
                                Button {
                                    focusPane()
                                    jumpToPage(index: max(0, currentPageIndex - 1))
                                } label: {
                                    Image(systemName: "chevron.left").frame(width: 28, height: 28)
                                }
                                .disabled(currentPageIndex <= 0)

                                Text("Page \(currentPageIndex + 1) of \(document.pages.count)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.primaryText)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        focusPane()
                                        openJumpToPageInput()
                                    }
                                    .accessibilityLabel("Jump to page")

                                Button {
                                    focusPane()
                                    jumpToPage(index: min(document.pages.count - 1, currentPageIndex + 1))
                                } label: {
                                    Image(systemName: "chevron.right").frame(width: 28, height: 28)
                                }
                                .disabled(currentPageIndex >= document.pages.count - 1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(palette.pillBackground, in: Capsule())
                            .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
                            .padding(.bottom, bottomShift)
                        }

                        Spacer()
                        zoomPillControl
                            .padding(.bottom, bottomShift)
                    }
                    .padding(.horizontal, 16)

                    if hostsOwnChrome && settings.toolbarDock == .bottom {
                        paneOwnFloatingToolbar(containerSize: containerSize)
                    }
                }
                .padding(.bottom, isEditingRichText ? 6 : 8)

                if let editID = editingTextBoxID, document.textBoxes.contains(where: { $0.id == editID }) {
                    fullWidthTextFormattingBar(boxID: editID)
                        .padding(.bottom, formatterBottomPadding(insets: insets))
                } else if let shapeEditID = editingShapeLabelID, document.shapes.contains(where: { $0.id == shapeEditID }) {
                    shapeTextFormattingBar(shapeID: shapeEditID)
                        .padding(.bottom, formatterBottomPadding(insets: insets))
                }
            }

            if hostsOwnChrome {
                if settings.toolbarDock == .left {
                    HStack {
                        paneOwnFloatingToolbar(containerSize: containerSize)
                            .padding(.leading, 12)
                            .padding(.top, 64)
                            .padding(.bottom, 58)
                        Spacer()
                    }
                } else if settings.toolbarDock == .right {
                    HStack {
                        Spacer()
                        paneOwnFloatingToolbar(containerSize: containerSize)
                            .padding(.trailing, 12)
                            .padding(.top, 64)
                            .padding(.bottom, 58)
                    }
                }
            }

            // Prodrafts-style fast page scrubber (enabled in BOTH Single & Split View for any paged note!)
            if isPagedCanvas,
               document.pages.count > 1,
               !showPageManager,
               !showInNoteSearch {
                HStack {
                    Spacer()
                    pageScrubberOverlay
                }
                .padding(.top, max(84, insets.top + 12))
                .padding(.bottom, max(84, insets.bottom + 12))
                .padding(.trailing, insets.trailing > 0 ? insets.trailing + 4 : 2)
                .transition(.opacity)
                .zIndex(4)
            }

            if showJumpToPage {
                jumpToPagePopover
                    .zIndex(60)
            }

            // Right-edge Slide-out Page & Media Manager Drawer (respects top/bottom/side toolbar clearance!)
            if showPageManager {
                HStack {
                    Spacer()
                    PageManagerDrawer(
                        document: $document,
                        currentPageIndex: $currentPageIndex,
                        isPresented: $showPageManager,
                        palette: palette,
                        assetDirectory: assetDirectory,
                        stickersDirectory: store.stickersDirectory,
                        onSelectPage: { idx in
                            focusPane()
                            jumpToPage(index: idx)
                        },
                        onJumpToCanvasRect: { rect in
                            focusPane()
                            if document.layoutMode != .whiteboard {
                                currentPageIndex = pageIndex(at: Vec2(rect.midX, rect.midY))
                            }
                            jumpToCanvasRect(rect)
                        },
                        onSelectItemID: { itemID, kind in
                            focusPane()
                            clearLassoSelection()
                            selectedShapeID = nil
                            editingShapeLabelID = nil
                            selectedTextBoxID = nil
                            editingTextBoxID = nil
                            selectedImageID = nil
                            selectedStickerID = nil
                            selectedMediaEmbedID = nil
                            selectedWhiteboardPDFPageID = nil
                            selectedTableID = nil
                            editingTableCell = nil
                            selectedMindMapNodeRef = nil
                            editingPinID = nil
                            switch kind {
                            case "image": selectedImageID = document.images.first { $0.id == itemID && !$0.isLocked }?.id
                            case "sticker": selectedStickerID = itemID
                            case "media": selectedMediaEmbedID = document.mediaEmbeds.first { $0.id == itemID && !$0.isLocked }?.id
                            case "pdf": selectedWhiteboardPDFPageID = itemID
                            case "textbox": selectedTextBoxID = itemID
                            default: break
                            }
                        },
                        onSelectMediaItems: { imageIDs, stickerIDs, mediaEmbedIDs, pdfPageIDs in
                            focusPane()
                            clearLassoSelection()
                            selectedShapeID = nil
                            editingShapeLabelID = nil
                            selectedTextBoxID = nil
                            editingTextBoxID = nil
                            selectedImageID = nil
                            selectedStickerID = nil
                            selectedMediaEmbedID = nil
                            selectedWhiteboardPDFPageID = nil
                            selectedTableID = nil
                            editingTableCell = nil
                            selectedMindMapNodeRef = nil
                            editingPinID = nil
                            lassoSelectedImageIDs = imageIDs.filter { id in document.images.contains { $0.id == id && !$0.isLocked } }
                            lassoSelectedStickerIDs = stickerIDs
                            lassoSelectedMediaIDs = mediaEmbedIDs.filter { id in document.mediaEmbeds.contains { $0.id == id && !$0.isLocked } }
                            lassoSelectedPDFPageIDs = pdfPageIDs
                            recomputeLassoSelectionBounds()
                        },
                        onClearItemSelection: {
                            focusPane()
                            highlightedHitRect = nil
                            clearLassoSelection()
                            selectedTextBoxID = nil
                            editingTextBoxID = nil
                            selectedImageID = nil
                            selectedStickerID = nil
                            selectedMediaEmbedID = nil
                            selectedWhiteboardPDFPageID = nil
                        },
                        selectedCanvasItemKey: selectedCanvasItemKey,
                        selectedCanvasMediaKeys: selectedCanvasMediaKeys,
                        onSaveDocument: onSaveDocument,
                        onPushUndo: {
                            focusPane()
                            pushUndoSnapshot()
                        },
                        onPagesRemovedFrom: { fromIdx in
                            ocrIndexer.removeNotePagesFrom(noteID: document.id, startingAt: fromIdx)
                        },
                        onStructureChanged: { document, movedIndex in
                            stagedLiveDocument = nil
                            highlightedHitRect = nil
                            if let id = selectedImageID, !document.images.contains(where: { $0.id == id }) {
                                selectedImageID = nil
                            }
                            if let id = selectedTextBoxID, !document.textBoxes.contains(where: { $0.id == id }) {
                                selectedTextBoxID = nil
                                editingTextBoxID = nil
                            }
                            if let id = selectedStickerID, !document.stickers.contains(where: { $0.id == id }) {
                                selectedStickerID = nil
                            }
                            if let id = selectedMediaEmbedID, !document.mediaEmbeds.contains(where: { $0.id == id }) {
                                selectedMediaEmbedID = nil
                            }
                            if let id = selectedWhiteboardPDFPageID, !document.pages.contains(where: { $0.id == id }) {
                                selectedWhiteboardPDFPageID = nil
                            }
                            let validImageIDs = Set(document.images.map(\.id))
                            lassoSelectedImageIDs.removeAll { !validImageIDs.contains($0) }
                            let validBoxIDs = Set(document.textBoxes.map(\.id))
                            lassoSelectedTextBoxIDs.removeAll { !validBoxIDs.contains($0) }
                            let validStickerIDs = Set(document.stickers.map(\.id))
                            lassoSelectedStickerIDs.removeAll { !validStickerIDs.contains($0) }
                            let validMediaIDs = Set(document.mediaEmbeds.map(\.id))
                            lassoSelectedMediaIDs.removeAll { !validMediaIDs.contains($0) }
                            let validPageIDs = Set(document.pages.map(\.id))
                            lassoSelectedPDFPageIDs.removeAll { !validPageIDs.contains($0) }
                            spatialIndex.rebuild(from: document.strokes)
                            lassoSelectionPose = nil
                            committedLassoBoundsOverride = nil
                            recomputeLassoSelectionBounds(in: document)
                            canvasStructureNonce += 1
                            if let index = movedIndex {
                                drawerIndexedOrder = document.pages.map(\.id)
                                var destination = viewport
                                if let offset = PageManagerDrawer.destinationOffset(
                                    pages: document.pages, index: index, zoom: Double(viewport.zoom),
                                    height: Double(containerSize.height)) {
                                    destination.offset.y = CGFloat(offset)
                                    viewport = destination
                                    viewportSyncTick &+= 1
                                }
                                inkHistoryLink.canvas?.applyPageReorder(pages: document.pages,
                                    index: spatialIndex, viewport: destination)
                            } else {
                                inkHistoryLink.canvas?.refreshNativeHistory()
                            }
                            refreshBacklinks()
                            ocrIndexer.syncImagesImmediately(document: document)
                        },
                        backlinksByPage: backlinksByPage,
                        onJumpToBacklink: { ref in
                            focusPane()
                            onJumpToBacklink(ref)
                        },
                        onOpenDeepLink: { link in
                            focusPane()
                            onOpenDeepLink(link)
                        },
                        onSelectExcerptTextBoxes: { textBoxIDs in
                            lassoSelectedTextBoxIDs = textBoxIDs
                            recomputeLassoSelectionBounds()
                        },
                        drawerWidth: min(260, max(140, containerSize.width - 16 - insets.leading - insets.trailing)),
                        showTopHairline: insets.top > 0,
                        showBottomHairline: insets.bottom > 0,
                        onInteraction: { focusPane() }
                    )
                }
                .padding(.top, insets.top)
                .padding(.bottom, insets.bottom)
                .padding(.leading, insets.leading)
                .padding(.trailing, insets.trailing)
                .transition(.move(edge: .trailing))
                .zIndex(40)
            }
        }
        .zIndex(60)
    }

    // MARK: - Mixed-Mode Own Chrome (Canvas <-> TextDocument Split Only)

    @ViewBuilder
    private var paneOwnTopLeftCluster: some View {
        HStack(spacing: 6) {
            if paneRole == .primary || showBackForEmbeddedBoard {
                Button(action: onDismissPrimary) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(palette.pillIcon)
                        .frame(width: 44, height: 44)
                        .background(palette.pillBackground, in: Circle())
                        .overlay(Circle().stroke(palette.pillBorder, lineWidth: 1))
                        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showBackForEmbeddedBoard ? "Back to Doc" : "Back")
                .accessibilityHint(showBackForEmbeddedBoard ? "Saves changes and returns to the invoking text block" : "")
            }

            if paneRole == .primary {
                Button {
                    focusPane()
                    onToggleSwitcher()
                } label: {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(palette.pillIcon)
                        .frame(width: 40, height: 40)
                        .background(palette.pillBackground, in: Circle())
                        .overlay(Circle().stroke(palette.pillBorder, lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)

                Button {
                    focusPane()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showPageManager.toggle()
                    }
                } label: {
                    Image(systemName: showPageManager ? "sidebar.left" : "rectangle.stack")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(showPageManager ? palette.accentBlue : palette.pillIcon)
                        .frame(width: 40, height: 40)
                        .background(palette.pillBackground, in: Circle())
                        .overlay(Circle().stroke(palette.pillBorder, lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
            } else {
                Button {
                    focusPane()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showPageManager.toggle()
                    }
                } label: {
                    Image(systemName: showPageManager ? "sidebar.right" : "rectangle.stack")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(showPageManager ? palette.accentBlue : palette.pillIcon)
                        .frame(width: 40, height: 40)
                        .background(palette.pillBackground, in: Circle())
                        .overlay(Circle().stroke(palette.pillBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }

            let currentLinks = currentPageBacklinks
            let totalBacklinkCount = backlinksByPage.values.reduce(0) { $0 + $1.count }
            VeritasBacklinksToolbarButton(
                currentCount: currentLinks.count,
                totalCount: totalBacklinkCount,
                palette: palette
            ) {
                focusPane()
                showLocalBacklinksPopover.toggle()
            }
            .popover(isPresented: $showLocalBacklinksPopover) {
                VeritasBacklinksPopoverView(
                    backlinksByPage: backlinksByPage,
                    currentPageIndex: currentPageIndex,
                    isWhiteboard: document.layoutMode == .whiteboard,
                    palette: palette
                ) { ref in
                    showLocalBacklinksPopover = false
                    onJumpToBacklink(ref)
                }
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var paneOwnTopRightCluster: some View {
        HStack(spacing: 4) {
            Button {
                focusPane()
                performUndo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(undoStack.isEmpty ? palette.secondaryText.opacity(0.45) : palette.pillIcon)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(undoStack.isEmpty)

            Button {
                focusPane()
                performRedo()
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(redoStack.isEmpty ? palette.secondaryText.opacity(0.45) : palette.pillIcon)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(redoStack.isEmpty)

            Divider().frame(height: 18).overlay(palette.pillBorder)

            if isPagedCanvas {
                Menu {
                    Button {
                        focusPane()
                        onRequestPagesViewMode(.editing)
                    } label: {
                        Label("Editing", systemImage: "pencil.and.outline")
                    }
                    Button {
                        focusPane()
                        onRequestPagesViewMode(.presentation)
                    } label: {
                        Label("Presentation", systemImage: "play.rectangle")
                    }
                    Button {
                        focusPane()
                        onRequestPagesViewMode(.reading)
                    } label: {
                        Label("Reading Mode", systemImage: "book")
                    }
                } label: {
                    Image(systemName: "rectangle.on.rectangle.angled")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.pillIcon)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
            }

            Menu {
                Button {
                    focusPane()
                    onExportPDF()
                } label: {
                    Label("Export Vector PDF", systemImage: "doc.richtext")
                }
                Button {
                    focusPane()
                    onExportVeritas()
                } label: {
                    Label("Export Veritas Note (.veritas)", systemImage: "archivebox")
                }
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(palette.pillIcon)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }

            Menu {
                Button {
                    focusPane()
                    withAnimation(.easeInOut(duration: 0.2)) { showInNoteSearch.toggle() }
                } label: {
                    Label("Search in Note", systemImage: "magnifyingglass")
                }
                Button {
                    focusPane()
                    onToggleCalculator()
                } label: {
                    Label("Calculator", systemImage: "plus.forwardslash.minus")
                }
                Divider()
                Button {
                    focusPane()
                    insertTableAtViewportCenter()
                } label: {
                    Label("Insert Table", systemImage: "tablecells")
                }
                Button { chooseTableSize() } label: {
                    Label("Custom Table…", systemImage: "tablecells.badge.ellipsis")
                }
                CollectionPlacementCommands(count: document.collectionReferences.count) { presentCollection($0) }
                Button {
                    focusPane()
                    insertMindMapAtViewportCenter()
                } label: {
                    Label("Insert Mind Map", systemImage: "point.3.connected.trianglepath.dotted")
                }
                Button {
                    focusPane()
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        showPinsPanel.toggle()
                    }
                } label: {
                    Label("Pins (\(document.pins.count))", systemImage: "pin")
                }
                Divider()
                Button {
                    focusPane()
                    onOpenTemplates()
                } label: {
                    Label("Templates & Paper", systemImage: "doc.richtext")
                }
                if paneRole == .primary {
                    Button {
                        focusPane()
                        onToggleSwitcher()
                    } label: {
                        Label("Multi-Note Split View", systemImage: "rectangle.split.2x1")
                    }
                }
                Divider()
                Menu("View Mode") {
                    if document.layoutMode == .whiteboard {
                        Label("Infinite Whiteboard (Locked)", systemImage: "lock.fill")
                    } else {
                        Button {
                            focusPane()
                            document.layoutMode = .seamless
                            onSaveDocument(document)
                        } label: {
                            Label("Seamless Vertical Scroll", systemImage: document.layoutMode == .seamless ? "checkmark" : "arrow.up.and.down")
                        }
                        Button {
                            focusPane()
                            document.layoutMode = .singlePage
                            onSaveDocument(document)
                        } label: {
                            Label("Single Page Swipe", systemImage: document.layoutMode == .singlePage ? "checkmark" : "arrow.left.and.right")
                        }
                    }
                }
                Button {
                    focusPane()
                    document.isHighlighterBehindText.toggle()
                    onSaveDocument(document)
                } label: {
                    Label(
                        document.isHighlighterBehindText ? "Highlighter: Behind Ink" : "Highlighter: Over Ink",
                        systemImage: "highlighter"
                    )
                }
                Divider()
                Button { onOpenSettings() } label: {
                    Label("App Settings", systemImage: "gearshape")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(palette.pillIcon)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }

            if paneRole == .secondary {
                if let onSwapSplit {
                    Divider().frame(height: 18).overlay(palette.pillBorder)
                    Button { onSwapSplit() } label: {
                        Image(systemName: "arrow.left.arrow.right")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(palette.accentBlue)
                            .frame(width: 34, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Swap split panes")
                }
                if let onCloseSplit {
                    Button { onCloseSplit() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(palette.secondaryText)
                            .frame(width: 34, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Close split pane")
                }
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 40)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .fixedSize()
    }

    private func paneOwnFloatingToolbar(containerSize: CGSize) -> some View {
        FloatingToolbarView(
            activeTool: $activeTool,
            previousInkTool: $previousInkTool,
            isRulerVisible: $showRulerPersistent,
            isCompassVisible: $showCompassOverlay,
            eraserMode: $eraserMode,
            eraserRadius: $eraserRadius,
            eraserTiltToSize: $eraserTiltToSize,
            insertSpaceAxis: $insertSpaceAxis,
            styleState: $styleState,
            dockEdge: $settings.toolbarDock,
            palette: palette,
            isDarkPaper: document.paperColor.isDarkPaper,
            contentMatchesTheme: settings.contentMatchesTheme,
            containerSize: containerSize,
            isRecordingAudio: audioManager.records(in: assetDirectory),
            onTogglePageManager: {
                focusPane()
                withAnimation(.easeInOut(duration: 0.2)) {
                    showPageManager.toggle()
                }
            },
            onInsertAction: {
                focusPane()
                onOpenInsertDialog()
            },
            onToggleAudioRecording: {
                focusPane()
                guard !audioManager.isRecording || audioManager.records(in: assetDirectory) else {
                    onShowToast("Stop recording in the original pane.")
                    return
                }
                if let newTrack = audioManager.toggleRecording(in: assetDirectory) {
                    pushUndoSnapshot()
                    document.audioTracks.append(newTrack)
                    onSaveDocument(document)
                    onShowToast("Audio saved (\(Int(newTrack.durationSeconds))s)")
                } else if audioManager.isRecording {
                    onShowToast("Recording audio synced to ink...")
                }
            },
            onOpenEditorSettings: { onOpenSettings() },
            onColorPickCustom: { pickedColor in
                let uiColor = UIColor(pickedColor)
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
                let picked = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: Double(a))
                switch activeTool {
                case .pencil:
                    styleState.pencilColor = picked
                    styleState.pencilColorMode = InkColorMode.adaptive
                case .highlighter:
                    let preservedAlpha = Double(a) < 0.999 ? Double(a) : max(0.05, styleState.highlighterColor.a)
                    styleState.highlighterColor = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: preservedAlpha)
                case .shapes: styleState.shapeStrokeColor = picked
                default:
                    styleState.penColor = picked
                    styleState.penColorMode = InkColorMode.adaptive
                }
            },
            onClearAllTapes: {
                focusPane()
                clearAllTapes()
            },
            onClearHandwritingOnly: {
                focusPane()
                clearHandwritingOnly()
            },
            onClearCanvasEverything: {
                focusPane()
                clearAllCanvas()
            },
            onDragDockStateChanged: { hovered in
                if localToolbarDockDropTarget != hovered {
                    localToolbarDockDropTarget = hovered
                }
            },
            isInfiniteCanvas: document.layoutMode == .whiteboard,
            selectedElementCount: lassoSelectionElementCount,
            keyObjectAnchorID: $alignmentKeyObjectID,
            isKeyObjectAnchorActive: $isKeyObjectAlignmentMode,
            onAlignSelection: { cmd in
                focusPane()
                applySelectionAlignment(cmd)
            },
            onDistributeSelection: { horiz, spacingPts in
                focusPane()
                applySelectionAlignment(horiz ? .distributeHorizontally : .distributeVertically, spacing: spacingPts)
            },
            onAlignmentBarVisibilityChanged: { isOpen in
                isLocalAlignmentBarOpen = isOpen
            }
        )
    }

    @ViewBuilder
    private func paneOwnDockDropZonesOverlay(highlighted: ToolbarDockEdge) -> some View {
        ZStack {
            VStack {
                paneOwnDockDropZoneCapsule(edge: .top, highlighted: highlighted == .top)
                    .frame(width: 240, height: 38)
                    .padding(.top, 14)
                Spacer()
                paneOwnDockDropZoneCapsule(edge: .bottom, highlighted: highlighted == .bottom)
                    .frame(width: 240, height: 38)
                    .padding(.bottom, 14)
            }
            HStack {
                paneOwnDockDropZoneCapsule(edge: .left, highlighted: highlighted == .left)
                    .frame(width: 42, height: 260)
                    .padding(.leading, 12)
                Spacer()
                paneOwnDockDropZoneCapsule(edge: .right, highlighted: highlighted == .right)
                    .frame(width: 42, height: 260)
                    .padding(.trailing, 12)
            }
        }
    }

    private func paneOwnDockDropZoneCapsule(edge: ToolbarDockEdge, highlighted: Bool) -> some View {
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(highlighted ? palette.accentBlue.opacity(0.28) : Color.secondary.opacity(0.14))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(
                        highlighted ? palette.accentBlue : Color.secondary.opacity(0.45),
                        style: StrokeStyle(lineWidth: highlighted ? 2.5 : 1.5, dash: [6, 5])
                    )
            )
    }


    func inkCanvasLayerView(containerWidth: CGFloat) -> some View {
        InkCanvasViewRepresentable(
            document: displayDocumentBinding,
            spatialIndex: spatialIndex,
            historyLink: inkHistoryLink,
            shapeInkRevision: shapeInkRevision,
            activeTool: activeTool,
            eraserMode: eraserMode,
            eraserRadius: eraserRadius,
            eraserTiltToSize: eraserTiltToSize,
            activeColor: activeTool == .shapes ? styleState.shapeStrokeColor : activeInkColor,
            activeColorMode: activeInkColorMode,
            activeBaseWidth: activeTool == .shapes ? styleState.shapeStrokeWidth : activeInkWidth,
            zoomLocked: zoomLocked,
            brushResponse: styleState.brushResponses[activeTool.rawValue] ?? BrushResponse(),
            activeDashPattern: styleState.dashPattern,
            activeShapeKind: styleState.activeShapeKind,
            activeShapeHasStroke: styleState.shapeHasStroke,
            activeShapeFillColor: styleState.shapeFillColor,
            activeTapeColor: styleState.tapeColor,
            activeTapeThickness: styleState.tapeThickness,
            activePointerColor: styleState.pointerColor,
            activePointerHasTail: styleState.pointerHasTail,
            lassoBoxMode: styleState.lassoBoxMode,
            lassoCombineModeIsReplace: lassoCombineMode == .replace,
            movableSelection: lassoPDFRegion == nil && allowsDirectLassoSelectionDrag && activeTool != .lasso &&
                !lassoSelectionIsSingleSticker && !lassoSelectionIsSingleMediaEmbed ? lassoOrientedDisplayBox : nil,
            lassoSelectionRect: lassoPDFRegion != nil && currentLassoSelectionSets.isEmpty ? nil : shiftedLassoRect,
            lassoSelectionPolygon: shiftedLassoPolygon,
            selectedStrokeIDs: {
                if let transformingInkIDs { return transformingInkIDs }
                var ids = Set(lassoSelectedStrokeIDs)
                if let dragStID = directDraggedStickerID {
                    ids.formUnion(attachedStrokeIDs(for: [dragStID]))
                }
                if let insertSpaceStrokeIDs = insertSpaceShiftedStrokeIDs {
                    ids.formUnion(insertSpaceStrokeIDs)
                }
                return ids
            }(),
            selectedStrokeAffine: liveInkAffine,
            selectedStrokeTranslation: insertSpaceLiveStrokeDelta
                ?? (directDraggedStickerID != nil
                    ? directStickerDragDelta
                    : (lassoSelectedStrokeIDs.isEmpty ? .zero : lassoDragTranslationCanvas)),
            existingTapes: displayDocument.tapes,
            layoutMode: displayDocument.layoutMode,
            basePageWidth: displayDocument.pages.first?.width ?? displayDocument.paperSize.pointSize.width,
            activeRulerGeometry: currentRulerGeometry,
            activeCompassGeometry: currentCompassGeometry,
            calibrationPreset: calibrationPreset,
            settings: settings,
            palette: palette,
            audioClock: audioManager.clock,
            isAudioPlaying: audioManager.ownsPlayback(document.id) && audioManager.isPlaying,
            activeAudioTimeProvider: { [audioManager, directory = assetDirectory] in
                audioManager.records(in: directory) ? audioManager.activeSyncTimestamp : nil
            },
            pageIndexForPoint: { pageIndex(at: $0) },
            pageBoundsForPoint: document.layoutMode == .whiteboard ? nil : { pageBounds(at: $0) },
            isActiveSplitPane: !isSplitOpen || isFocusedPane,
            shouldResignFirstResponderOnTouch: (
                editingTextBoxID != nil ||
                editingShapeLabelID != nil ||
                showInNoteSearch ||
                editingPinID != nil ||
                editingTableCell != nil
            ),
            structureNonce: canvasStructureNonce,
            liveInkNonce: liveInkRotationNonce,
            onViewportChange: { newViewport in
                focusPane()
                pendingPasteCanvasPoint = nil
                userHasManuallyNavigated = true
                viewport = clampedViewport(newViewport, containerWidth: containerWidth)
                if document.layoutMode != .whiteboard {
                    let midCanvas = viewport.viewToCanvas(CGPoint(x: containerSize.width * 0.5, y: containerSize.height * 0.45))
                    let visibleIdx = pageIndex(at: midCanvas)
                    if visibleIdx != currentPageIndex {
                        currentPageIndex = visibleIdx
                    }
                }
                viewportSyncTick &+= 1
            },
            onCommitStroke: { strokes in
                // Priority 1: stroke finished — let background OCR resume after the idle window.
                ocrIndexer.endWritingActivity()
                focusPane()
                highlightedHitRect = nil
                guard !strokes.isEmpty, strokes.allSatisfy({ $0.isRenderableInk }) else {
                    AppLogManager.shared.log(.error, category: "INK", "Non-renderable stroke batch rejected")
                    return
                }
                var committed = strokes
                for i in committed.indices {
                    StickerMiniCanvasAttachmentHelper.attachStrokeIfEligible(
                        &committed[i], in: document.stickers, inkZOrder: document.inkZOrder,
                        layoutMode: document.layoutMode)
                    committed[i].colorMode = nil
                    committed[i].authoredPaperDark = document.paperColor.isDarkPaper
                }
                pendingPasteCanvasPoint = nil
                selectedShapeID = nil
                liveArrowTransform = nil
                liveOrthogonalRoute = nil
                // One ink step per gesture, including multi-stroke arrows. The trailing page is
                // carried inside the delta (`pagesBefore`/`pagesAfter`) rather than forcing a full
                // document snapshot, so page structure and ink always unwind in the same order.
                hideNewNoteQuickBar = true
                let strokesBefore = document.strokes.count
                let pagesBefore = document.pages.count
                document.strokes.append(contentsOf: committed)
                for stroke in committed { appendPageIfTouchedLastPage(pageIndex: stroke.pageIndex) }
                pushInkDelta(InkDelta(
                    addedStrokes: committed,
                    insertionIndex: strokesBefore,
                    pagesBefore: pagesBefore,
                    pagesAfter: document.pages.count
                ))
                document.modifiedAt = Date()
                var touchedPages = Set<Int>()
                for stroke in committed {
                    spatialIndex.insert(stroke)
                    let pages = pagesIntersecting(bounds: stroke.bounds)
                    if pages.isEmpty { touchedPages.insert(stroke.pageIndex) }
                    else { touchedPages.formUnion(pages) }
                }
                scheduleOCRAndSave(pageIndices: touchedPages.sorted())
            },
            onHoldShapeSnap: { rawStroke in
                ocrIndexer.endWritingActivity()
                focusPane()
                pendingPasteCanvasPoint = nil
                handleHoldShapeSnap(rawStroke: rawStroke)
            },
            onCommitHoldSnappedLine: { start, end, color, width, dashPattern, pageIdx in
                ocrIndexer.endWritingActivity()
                focusPane()
                commitHoldSnappedLine(
                    start: start,
                    end: end,
                    color: color,
                    width: width,
                    dashPattern: dashPattern,
                    pageIndex: pageIdx
                )
            },
            onStartDrawingInteraction: {
                ocrIndexer.noteWritingActivity()
                focusPane()
                if activeTool != .lasso && activeTool != .pan {
                    if hasLassoSelection { clearLassoSelection() }
                    selectedTextBoxID = nil
                    editingTextBoxID = nil
                }
                highlightedHitRect = nil
                pendingPasteCanvasPoint = nil
                selectedShapeID = nil
                selectedWhiteboardPDFPageID = nil
                editingShapeLabelID = nil
                liveShapeTransform = nil
                liveArrowTransform = nil
                liveOrthogonalRoute = nil
                liveMediaTransform = nil
                liveImageTransform = nil
                liveTextBoxTransform = nil
                arrowDragStart = nil
                onDismissSqueezeArchMenu()
            },
            onCreateInteractiveShape: { kind, rect, lineStart, lineEnd in
                focusPane()
                highlightedHitRect = nil
                pendingPasteCanvasPoint = nil
                hideNewNoteQuickBar = true
                let effStart = lineStart
                let effEnd = lineEnd
                var effRect = rect
                var orthoWaypoints: [Vec2]? = nil
                if kind == .connector || kind == .arrow || kind == .orthogonalArrow,
                   let s = lineStart, let e = lineEnd {
                    if kind == .orthogonalArrow {
                        let route = OrthogonalConnectorRouter.freeRoute(start: s, end: e)
                        orthoWaypoints = OrthogonalConnectorRouter.interiorPoints(from: route)
                        effRect = UniversalConnectorHelper.arrowBoundingRect(points: route)
                    } else {
                        effRect = UniversalConnectorHelper.arrowBoundingRect(start: s, end: e, control: nil)
                    }
                }
                let pIdx = pageIndex(at: Vec2(effRect.midX, effRect.midY))
                var shape = ShapeObject(
                    kind: kind,
                    rect: effRect,
                    strokeColor: canonicalColorForStorage(styleState.shapeStrokeColor),
                    fillColor: styleState.shapeFillColor,
                    strokeWidth: styleState.shapeHasStroke ? styleState.shapeStrokeWidth : 0.0,
                    dashPattern: styleState.dashPattern,
                    pageIndex: pIdx,
                    polygonSides: kind == .hexagon ? 6 : nil,
                    cornerRadius: kind == .orthogonalArrow ? OrthogonalConnectorRouter.defaultCornerRadius : 0,
                    lineStart: effStart,
                    lineEnd: effEnd,
                    orthogonalWaypoints: orthoWaypoints,
                    toolKind: .pen,
                    zOrder: -10.0,
                    authoredPaperDark: document.paperColor.isDarkPaper
                )
                StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                    &shape,
                    in: document.stickers,
                    layoutMode: document.layoutMode
                )
                guard shape.isRenderableShape else { return }
                pushUndoSnapshot()
                inkHistoryLink.canvas?.handOffShapePreview(revision: shape.id)
                shapeInkRevision = shape.id
                document.shapes.append(shape)
                appendPageIfTouchedLastPage(pageIndex: pIdx)
                document.modifiedAt = Date()
                selectedTextBoxID = nil
                selectedImageID = nil
                selectedStickerID = nil
                selectedMediaEmbedID = nil
                clearLassoSelection()
                showShapeActionFillPopover = false
                showShapeActionStrokePopover = false
                shapeDragStartRect = nil
                shapeRotateStartAngle = nil
                arrowDragStart = nil
                selectedShapeID = shape.id
                AppLogManager.shared.logSync(.info, category: "SHAPE", "Created interactive shape \(kind.rawValue) on page \(shape.pageIndex + 1) strokes=\(document.strokes.count) shapes=\(document.shapes.count)")
                onSaveDocument(document)
            },
            onBeginEraseGesture: {
                ocrIndexer.noteWritingActivity()
                focusPane()
                highlightedHitRect = nil
                pendingPasteCanvasPoint = nil
                if hasLassoSelection { clearLassoSelection() }
                selectedShapeID = nil
                liveArrowTransform = nil
                liveOrthogonalRoute = nil
                hasPushedUndoInEraseGesture = false
                didEraseMutateDocument = false
                activePartialEraseMaskIndexByShape.removeAll()
                eraseGesturePartialShapeIDs.removeAll()
                eraseGestureInitialMaskCountByShape.removeAll()
            },
            onEraseWhole: { ids in
                if !hasPushedUndoInEraseGesture {
                    pushUndoSnapshot()
                    hasPushedUndoInEraseGesture = true
                }
                let idSet = Set(ids)
                document.strokes.removeAll { idSet.contains($0.id) }
                for id in ids { spatialIndex.remove(id: id) }
                didEraseMutateDocument = true
            },
            onPartialErase: { removedIDs, replacements in
                if !hasPushedUndoInEraseGesture {
                    pushUndoSnapshot()
                    hasPushedUndoInEraseGesture = true
                }
                let removedSet = Set(removedIDs)
                document.strokes.removeAll { removedSet.contains($0.id) }
                for id in removedIDs { spatialIndex.remove(id: id) }
                for rep in replacements {
                    document.strokes.append(rep)
                    spatialIndex.insert(rep)
                }
                didEraseMutateDocument = true
            },
            onFlushEraseBatch: { removedIDs, addedStrokes in
                guard !removedIDs.isEmpty || !addedStrokes.isEmpty else { return }
                if !hasPushedUndoInEraseGesture {
                    pushUndoSnapshot()
                    hasPushedUndoInEraseGesture = true
                }
                let removedSet = Set(removedIDs)
                document.strokes.removeAll { removedSet.contains($0.id) }
                let syncedAdded: [InkStroke] = addedStrokes.compactMap { rep in
                    guard rep.isRenderableInk else { return nil }
                    var copy = rep
                    copy.pageIndex = pageIndex(at: Vec2(copy.bounds.midX, copy.bounds.midY))
                    return copy
                }
                document.strokes.append(contentsOf: syncedAdded)
                document.modifiedAt = Date()
                didEraseMutateDocument = true
            },
            onEraseShapesAndTapes: { a, b, radius, mode in
                eraseShapesAndTapes(from: a, to: b, radius: radius, mode: mode)
            },
            onEndEraseGesture: {
                ocrIndexer.endWritingActivity()
                finalizeEraseGestureShapeSplit()
                activePartialEraseMaskIndexByShape.removeAll()
                if didEraseMutateDocument {
                    document.modifiedAt = Date()
                    let activePage = document.layoutMode == .whiteboard
                        ? 0
                        : pageIndex(at: viewport.viewToCanvas(CGPoint(x: containerSize.width * 0.5, y: containerSize.height * 0.45)))
                    scheduleOCRAndSave(pageIndex: activePage)
                    if activePage + 1 < document.pages.count {
                        ocrIndexer.scheduleIncrementalIndex(document: document, pageIndex: activePage + 1)
                    }
                    didEraseMutateDocument = false
                }
                AppLogManager.shared.log(.info, category: "ERASE", "Erase gesture end mode=\(eraserMode.rawValue) shapes=\(document.shapes.count) strokes=\(document.strokes.count)")
                hasPushedUndoInEraseGesture = false
            },
            onCancelEraseGesture: {
                revertInFlightEraseGesture()
            },
            onCompleteLasso: { polygon, selectedStrokeIDs in
                focusPane()
                highlightedHitRect = nil
                pendingPasteCanvasPoint = nil
                liveLassoDrawingPolygon = []
                liveLassoDrawingClosed = false
                handleLassoCompleted(polygon: polygon, strokeIDs: selectedStrokeIDs)
            },
            onUpdateLassoDrag: { translation, ended in
                focusPane()
                pendingPasteCanvasPoint = nil
                let clamped = clampedLassoDragTranslation(translation)
                if ended {
                    lassoDragTranslationCanvas = clamped
                    commitLassoTranslation()
                } else {
                    lassoDragTranslationCanvas = clamped
                }
            },
            onClearLassoSelection: {
                clearLassoSelection()
            },
            onTapStrokeAudio: { offsetSeconds in
                focusPane()
                playFirstAudioTrack(seekTo: offsetSeconds)
            },
            onCreateTapeStrip: { points in
                focusPane()
                pendingPasteCanvasPoint = nil
                guard let first = points.first, let last = points.last, points.count >= 2 else { return }
                pushUndoSnapshot()
                hideNewNoteQuickBar = true
                let pIdx = pageIndex(at: first)
                let tape = TapeStrip(
                    start: first,
                    end: last,
                    points: points,
                    thickness: styleState.tapeThickness,
                    color: styleState.tapeColor,
                    pattern: styleState.tapePattern,
                    isRevealed: false,
                    pageIndex: pIdx
                )
                document.tapes.append(tape)
                appendPageIfTouchedLastPage(pageIndex: pIdx)
                document.modifiedAt = Date()
                onSaveDocument(document)
            },
            onTapTapeStrip: { tapeID in
                focusPane()
                if let idx = document.tapes.firstIndex(where: { $0.id == tapeID }) {
                    document.tapes[idx].isRevealed.toggle()
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
            },
            onTapTextCanvas: { canvasPt in
                focusPane()
                highlightedHitRect = nil
                pendingPasteCanvasPoint = nil
                handleTapTextCanvas(at: canvasPt)
            },
            onSingleFingerTapCanvas: { canvasPt in
                focusPane()
                if !isKeyObjectAlignmentMode, let shape = selectedNativeSnap(measured: true),
                   inkHistoryLink.canvas?.selectionContains(viewport.canvasToView(canvasPt)) == true {
                    pushUndoSnapshot()
                    promoteNativeSnap(shape)
                    clearLassoSelection()
                    selectedShapeID = shape.id
                    editingShapeLabelID = shape.id
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                    return
                }
                if currentLassoSelectionSets.count == 1, let id = lassoSelectedShapeIDs.first,
                   let shape = document.shapes.first(where: { $0.id == id }),
                   shape.canHoldShapeLabelText, !isKeyObjectAlignmentMode,
                   inkHistoryLink.canvas?.selectionContains(viewport.canvasToView(canvasPt)) == true {
                    selectedTextBoxID = nil
                    editingShapeLabelID = id
                } else {
                    handleFingerSingleTapOnCanvas(at: canvasPt)
                }
            },
            onTapFillShape: { canvasPoint in
                focusPane()
                fillClosedShapeOrStroke(at: canvasPoint)
            },
            onTwoFingerUndo: {
                focusPane()
                performUndo()
            },
            onThreeFingerRedo: {
                focusPane()
                performRedo()
            },
            onPencilDoubleTap: {
                focusPane()
                onPencilDoubleTap()
            },
            onPencilSqueezePalette: { viewPt in
                focusPane()
                onPencilSqueezePalette(viewPt, containerSize)
            },
            onMultiNoteSwitcher: {
                focusPane()
                onToggleSwitcher()
            },
            onLongPressBlankCanvas: { canvasPt in
                focusPane()
                pendingPasteCanvasPoint = nil
                withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                    longPressCanvasMenuPoint = canvasPt
                }
            },
            onDoubleTapCanvas: { canvasPt in
                focusPane()
                handleFingerDoubleTapOnCanvas(at: canvasPt)
            },
            onLiveLassoPointsChanged: { points, isClosed in
                if !liveLassoDrawingPolygon.isEmpty || !points.isEmpty {
                    liveLassoDrawingPolygon = points
                    liveLassoDrawingClosed = isClosed
                    if !points.isEmpty {
                        focusPane()
                        highlightedHitRect = nil
                    }
                }
            },
            onAnyTouchInteraction: {
                focusPane()
            },
            viewportExternal: viewport
        )
    }

    func floatingPastePillView(pastePt: Vec2, containerSize: CGSize) -> some View {
        let screenPt = viewport.canvasToView(pastePt)
        // Clamp against the pill's measured size so it always stays fully inside the pane (the old
        // fixed 70pt half-width was smaller than the real pill and had no bottom bound).
        let edge: CGFloat = 10
        let halfW = floatingPastePillSize.width > 0 ? floatingPastePillSize.width * 0.5 : 70
        let halfH = floatingPastePillSize.height > 0 ? floatingPastePillSize.height * 0.5 : 18
        let cappedHalfW = min(max(0, (containerSize.width - 2 * edge) * 0.5), halfW)
        let cappedHalfH = min(max(0, (containerSize.height - 2 * edge) * 0.5), halfH)
        let minCenterX = edge + cappedHalfW
        let maxCenterX = max(minCenterX, containerSize.width - edge - cappedHalfW)
        let minCenterY = edge + cappedHalfH
        let maxCenterY = max(minCenterY, containerSize.height - edge - cappedHalfH)
        let aboveY = screenPt.y - 24
        let belowY = screenPt.y + 24 + cappedHalfH
        let pillY = aboveY >= minCenterY ? min(aboveY, maxCenterY) : min(max(minCenterY, belowY), maxCenterY)
        return HStack(spacing: 8) {
            Button {
                pasteClipboardAtCanvasPoint(pastePt)
            } label: {
                Label("Paste", systemImage: "doc.on.clipboard")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
            }
            .buttonStyle(.plain)

            Button {
                pendingPasteCanvasPoint = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.bold())
                    .padding(6)
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.white)
        .background(palette.accentBlue, in: Capsule())
        .shadow(radius: 8)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(key: VeritasFloatingMenuSizeKey.self, value: proxy.size)
            }
        )
        .position(
            x: min(max(minCenterX, screenPt.x), maxCenterX),
            y: pillY
        )
        .onPreferenceChange(VeritasFloatingMenuSizeKey.self) { size in
            if abs(size.width - floatingPastePillSize.width) > 0.5 || abs(size.height - floatingPastePillSize.height) > 0.5 {
                floatingPastePillSize = size
            }
        }
        .zIndex(45)
    }

    /// Apple-Notes-style insertion line for the Insert Space tool. The line is placed on
    /// activation (or by the press-and-hold capsule), then dragged vertically: dragging
    /// down pushes the content below it away to open a gap, dragging up closes the gap.
    ///
    /// The gesture stays attached to the full-pane overlay so `value.location` remains in
    /// pane coordinates, but the overlay's hit region is narrowed to a thin band along the
    /// rail plus the leading-edge grip. Everything else falls through to `InkCanvasView`,
    /// whose recognizers provide two-finger pan/pinch, two-finger undo and three-finger
    /// redo — all of which were previously swallowed by a full-frame `contentShape`.
    func insertSpaceOverlayLayer(containerSize: CGSize) -> some View {
        let isColumn = insertSpaceAxis.isVertical
        // View-space position of the rail. Row rails sit at a canvas Y, column rails at a
        // canvas X; with no rail placed yet it defaults to the centre of the visible pane.
        func railViewPos() -> CGFloat {
            guard let linePos = insertSpaceLinePos else {
                return isColumn ? containerSize.width * 0.5 : containerSize.height * 0.5
            }
            let canvasPt = isColumn ? Vec2(linePos, 0) : Vec2(0, linePos)
            let viewPt = viewport.canvasToView(canvasPt)
            return isColumn ? viewPt.x : viewPt.y
        }
        let viewPos = railViewPos()
        let lineColor = Color(rgba: styleState.tapeColor)
        let showHint = !insertSpaceIsDragging && !insertSpaceHasDraggedOnce

        // Thickness of the grabbable band, and the pane extent it has to stay inside.
        let bandThickness: CGFloat = 34
        let paneExtent = isColumn ? containerSize.width : containerSize.height
        let clampedMid = min(
            max(viewPos, bandThickness * 0.5),
            max(bandThickness * 0.5, paneExtent - bandThickness * 0.5)
        )
        let bandStart = clampedMid - bandThickness * 0.5

        // Pre-resolved geometry: keeping the ternaries out of the view builder keeps this
        // layer cheap for the Swift type checker.
        let railWidth: CGFloat = isColumn ? 2 : containerSize.width
        let railHeight: CGFloat = isColumn ? containerSize.height : 2
        let railOffsetX: CGFloat = isColumn ? viewPos - 1 : 0
        let railOffsetY: CGFloat = isColumn ? 0 : viewPos - 1
        let gripWidth: CGFloat = isColumn ? 18 : 13
        let gripHeight: CGFloat = isColumn ? 13 : 18
        let gripOffsetX: CGFloat = isColumn ? viewPos - 9 : 0
        let gripOffsetY: CGFloat = isColumn ? 0 : viewPos - 9
        let hintOffsetX: CGFloat = isColumn ? max(4, viewPos + 14) : 20
        let hintOffsetY: CGFloat = isColumn ? 14 : max(4, viewPos - 36)

        return ZStack(alignment: .topLeading) {
            // Full-length insertion rail (clamped so it stays on screen at extreme zoom)
            Rectangle()
                .fill(lineColor)
                .frame(width: railWidth, height: railHeight)
                .offset(x: railOffsetX, y: railOffsetY)
                .allowsHitTesting(false)

            // Leading grip: points right on a column rail, down on a row rail.
            Path { p in
                p.move(to: CGPoint(x: 0, y: 0))
                if isColumn {
                    p.addLine(to: CGPoint(x: 9, y: 13))
                    p.addLine(to: CGPoint(x: 18, y: 0))
                } else {
                    p.addLine(to: CGPoint(x: 13, y: 9))
                    p.addLine(to: CGPoint(x: 0, y: 18))
                }
                p.closeSubpath()
            }
            .fill(lineColor)
            .frame(width: gripWidth, height: gripHeight)
            .offset(x: gripOffsetX, y: gripOffsetY)
            .allowsHitTesting(false)

            if showHint {
                Text("Drag to insert space")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(palette.primaryText)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(palette.pillBackground, in: Capsule())
                    .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
                    .fixedSize()
                    .offset(x: hintOffsetX, y: hintOffsetY)
                    .allowsHitTesting(false)
            }
        }
        .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
        .contentShape(InsertSpaceHitShape(
            bandStart: bandStart,
            bandThickness: bandThickness,
            vertical: isColumn
        ))
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(paneRole.coordinateSpaceName))
                .updating($insertSpaceGestureActive) { _, state, _ in state = true }
                .onChanged { value in
                    var tx = Transaction(animation: nil)
                    tx.disablesAnimations = true
                    withTransaction(tx) { handleInsertSpaceDragChanged(value) }
                }
                .onEnded { _ in
                    handleInsertSpaceDragEnded()
                }
        )
        .onChange(of: insertSpaceGestureActive) { _, active in
            // `@GestureState` resets on both a completed drag and a cancelled one; a
            // completion callback may fire before or after it, so route both through the
            // same idempotent commit (it no-ops once the drag state has been cleared).
            if !active { handleInsertSpaceDragEnded() }
        }
        // Axis switching is observed here rather than in the pane body: the body's
        // modifier chain is already at the type checker's limit, and this layer only
        // exists while the tool is live — which is exactly when the axis can change.
        .onChange(of: insertSpaceAxis) { _, _ in
            handleInsertSpaceAxisChanged()
        }
        .zIndex(41)
    }

    // MARK: - Insert Space Hit Shape

    /// Hit region for the Insert Space tool: a thin band along the insertion rail plus a
    /// slightly taller grip pad at the leading edge. Used as a `contentShape` so the drag
    /// gesture still reports pane coordinates while every other touch falls through to the
    /// canvas, keeping two-finger pan/pinch & undo and three-finger redo alive.
    ///
    /// `vertical` swaps the band and the grip pad to the column axis, so both axes keep the
    /// same thin-footprint guarantee.
    private struct InsertSpaceHitShape: Shape {
        let bandStart: CGFloat
        let bandThickness: CGFloat
        let vertical: Bool

        func path(in rect: CGRect) -> Path {
            let gripSize: CGFloat = 44
            var path = Path()
            if vertical {
                path.addRect(CGRect(x: bandStart, y: 0, width: bandThickness, height: rect.height))
                path.addRect(CGRect(
                    x: bandStart + bandThickness * 0.5 - gripSize * 0.5,
                    y: 0,
                    width: gripSize,
                    height: gripSize
                ))
            } else {
                path.addRect(CGRect(x: 0, y: bandStart, width: rect.width, height: bandThickness))
                path.addRect(CGRect(
                    x: 0,
                    y: bandStart + bandThickness * 0.5 - gripSize * 0.5,
                    width: gripSize,
                    height: gripSize
                ))
            }
            return path
        }
    }

    // MARK: - Interactive Overlays: Shapes (No-Vibration), Lasso Move, Word-Style Type Tool

    var activeConnectorOverrides: CanvasConnectorLiveOverrides {
        CanvasConnectorLiveOverrides(
            shapeOverride: liveShapeTransform,
            committedShapeOverrides: lassoCommittedShapeOverrides,
            liveTextBoxOverride: liveTextBoxTransform.map { ($0.id, $0.rect) },
            committedTextBoxOverrides: committedTextBoxOverrides,
            liveImageOverride: liveImageTransform.map { ($0.id, $0.rect) },
            committedImageOverrides: committedImageOverrides,
            liveStickerOverride: liveStickerTransform,
            committedStickerOverrides: committedStickerOverrides,
            liveMediaOverride: liveMediaTransform,
            committedMediaOverrides: committedMediaOverrides,
            committedTableOverrides: committedTableOverrides,
            liveWhiteboardPDFOverride: liveWhiteboardPDFRect,
            committedWhiteboardPDFOverrides: committedWhiteboardPDFOverrides,
            directDraggedStickerID: directDraggedStickerID,
            directStickerDragDelta: directStickerDragDelta,
            lassoSelection: currentLassoSelectionSets,
            lassoTranslation: lassoDragTranslationCanvas
        )
    }

    @ViewBuilder
    func connectorSnapIndicatorOverlay(candidate: UniversalConnectorHelper.SnapCandidate) -> some View {
        let r = candidate.targetRect
        let tl = viewport.canvasToView(Vec2(r.x, r.y))
        let w = max(12, CGFloat(r.width) * viewport.zoom)
        let h = max(12, CGFloat(r.height) * viewport.zoom)
        let activeNormalized = candidate.attachment.normalizedAnchor
        ZStack {
            if candidate.attachment.targetKind != .shape {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(Color.orange.opacity(0.90), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
                    .frame(width: w + 6, height: h + 6)
                    .rotationEffect(.radians(candidate.targetRotation))
                    .position(x: tl.x + w * 0.5, y: tl.y + h * 0.5)
            }

            ForEach(0..<candidate.anchorEdgePoints.count, id: \.self) { idx in
                let item = candidate.anchorEdgePoints[idx]
                let pt = viewport.canvasToView(item.point)
                let isActive = (activeNormalized == nil && candidate.attachment.anchor == item.edge)
                    || (candidate.attachment.anchor == .auto && item.point.distance(to: candidate.snappedPoint) < 1e-2)
                Circle()
                    .fill(isActive ? Color.orange : Color.white)
                    .overlay(Circle().stroke(isActive ? Color.white : Color.orange, lineWidth: 2))
                    .frame(width: isActive ? 14 : 9, height: isActive ? 14 : 9)
                    .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                    .position(pt)
            }

            ForEach(0..<candidate.cornerPoints.count, id: \.self) { idx in
                let item = candidate.cornerPoints[idx]
                let pt = viewport.canvasToView(item.point)
                let isActive = activeNormalized.map { $0.distance(to: item.normalized) < 1e-2 } ?? false
                Circle()
                    .fill(isActive ? Color.orange : Color.white)
                    .overlay(Circle().stroke(isActive ? Color.white : Color.orange, lineWidth: 2))
                    .frame(width: isActive ? 15 : 8, height: isActive ? 15 : 8)
                    .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                    .position(pt)
            }
        }
    }

    /// Live drag delta shared by the element layers: a direct sticker or photo drag renders from
    /// local state, while lasso moves use the lasso translation.
    var elementDragDelta: Vec2 {
        if directDraggedStickerID != nil { return directStickerDragDelta }
        if directDraggedImageID != nil { return directImageDragDelta }
        return lassoDragTranslationCanvas
    }

    /// Lasso-selected photos plus any directly dragged photo, so both render paths shift it.
    var shiftedImageIDsForLayers: Set<UUID> {
        guard let directDraggedImageID else { return Set(lassoSelectedImageIDs) }
        return Set(lassoSelectedImageIDs).union([directDraggedImageID])
    }

    var visibleElementCanvasRect: RectD {
        viewport.visibleCanvasRect(viewSize: containerSize).insetBy(dx: -240, dy: -240)
    }

    // Keep the source independent of the pointer. Draw ink, fill, label and
    // eraser cuts together in local coordinates, including offscreen edges.
    // Only the outer matrix changes while a single shape is manipulated.
    private func shapePresentation(_ shape: ShapeObject) -> (
        source: (id: UUID, rect: RectD, rotation: Double)?,
        viewport: CanvasViewportTransform, size: CGSize?, transform: CGAffineTransform
    ) {
        let live = liveShapeTransform.flatMap { $0.id == shape.id ? $0 : nil }
        let base = railSourceRects[shape.id] ?? shape.rect
        guard !shape.isConnectorLike, base.width > 0, base.height > 0 else {
            return (live, viewport, nil, .identity)
        }
        let target = live?.rect ?? shape.rect
        let angle = live?.rotation ?? shape.rotation
        return itemPresentation(id: shape.id, base: base, target: target, angle: angle,
                                strokeWidth: shape.strokeWidth, fallback: live)
    }

    private typealias ItemPose = (id: UUID, rect: RectD, rotation: Double)
    private typealias ItemPresentation = (source: ItemPose?, viewport: CanvasViewportTransform,
                                          size: CGSize?, transform: CGAffineTransform)

    private func assetPresentation(id: UUID, original: RectD?, target: RectD, angle: Double,
                                   live: ItemPose?) -> ItemPresentation {
        guard let base = original, base.width > 0, base.height > 0 else {
            return (live, viewport, nil, .identity)
        }
        return itemPresentation(id: id, base: base, target: target, angle: angle,
                                strokeWidth: 0, fallback: live)
    }

    private func itemPresentation(id: UUID, base: RectD, target: RectD, angle: Double,
                                  strokeWidth: Double, fallback: ItemPose?) -> ItemPresentation {
        let zoom = viewport.zoom
        let pad = ceil(max(0, CGFloat(strokeWidth)) * zoom * 2) + 2
        let size = CGSize(width: ceil(CGFloat(base.width) * zoom) + pad * 2,
                          height: ceil(CGFloat(base.height) * zoom) + pad * 2)
        // Never allocate a document-sized layer for a huge whiteboard shape.
        guard size.width <= 4096, size.height <= 4096, size.width * size.height <= 4_000_000 else {
            return (fallback, viewport, nil, .identity)
        }
        var local = viewport
        local.offset = CGPoint(x: pad - CGFloat(base.x) * zoom, y: pad - CGFloat(base.y) * zoom)
        let center = viewport.canvasToView(Vec2(target.midX, target.midY))
        let pivot = local.canvasToView(Vec2(base.midX, base.midY))
        let matrix = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: CGFloat(angle))
            .scaledBy(x: CGFloat(target.width / base.width), y: CGFloat(target.height / base.height))
            .translatedBy(x: -pivot.x, y: -pivot.y)
        return ((id, base, 0), local, size, matrix)
    }

    // Metal renders the perimeter. Keep closed ink fills in the same pane
    // and translation as the stroke without adding a selectable shape.
    @ViewBuilder
    private var closedInkFills: some View {
        let doc = displayDocument
        let visible = visibleElementCanvasRect
        let selected = transformingInkIDs ?? Set(lassoSelectedStrokeIDs)
        let transform = liveInkAffine ?? .identity
        let strokes = doc.strokes.filter { $0.fillColor != nil && ($0.bounds.intersects(visible) || selected.contains($0.id)) }
        if !strokes.isEmpty {
            let attached = directDraggedStickerID.map { attachedStrokeIDs(for: [$0]) } ?? []
            Canvas { context, _ in
                for ink in strokes {
                    guard let fill = ink.fillColor else { continue }
                    let pdf = doc.pages.indices.contains(ink.pageIndex) && doc.pages[ink.pageIndex].pdfAssetFilename != nil
                    let color = fill.resolvedForPaper(isDarkPaper: doc.paperColor.isDarkPaper,
                        contentMatchesTheme: settings.contentMatchesTheme && !pdf && ink.tool != .highlighter,
                        authoredPaperDark: ink.authoredPaperDark)
                    let shift: Vec2
                    if insertSpaceShiftedStrokeIDs?.contains(ink.id) == true { shift = insertSpaceLiveStrokeDelta ?? .zero }
                    else if attached.contains(ink.id) { shift = directStickerDragDelta }
                    else { shift = lassoSelectedStrokeIDs.contains(ink.id) ? lassoDragTranslationCanvas : .zero }
                    let origin = viewport.canvasToView(shift)
                    let matrix = selected.contains(ink.id) ? transform : .identity
                    let path = Path(CanvasInkGeometry.inkPath(ink)).applying(matrix).applying(
                        CGAffineTransform(a: viewport.zoom, b: 0, c: 0, d: viewport.zoom, tx: origin.x, ty: origin.y))
                    context.fill(path, with: .color(Color(rgba: color)), style: FillStyle(eoFill: true))
                }
            }
            .allowsHitTesting(false)
            .transaction { $0.animation = nil }
        }
    }

    var belowInkElementsLayer: some View {
        let renderDoc = displayDocument
        let inkZ = renderDoc.inkZOrder
        let visRect = visibleElementCanvasRect
        let directChildShapes = directDraggedStickerID.map { attachedShapeIDs(for: [$0]) } ?? []
        let lassoShiftedShapes = directDraggedStickerID != nil ? directChildShapes : Set(lassoSelectedShapeIDs)
        let lassoShiftedBoxes = Set(lassoSelectedTextBoxIDs)
        let shiftedStickers = Set(lassoSelectedStickerIDs)
        let shiftedTapes = Set(lassoSelectedTapeIDs)
        let shiftedImages = shiftedImageIDsForLayers
        let activeElementDelta = elementDragDelta
        let visibleShapes = renderDoc.shapes.filter { sh in
            guard sh.zOrder <= inkZ else { return false }
            if sh.id == selectedShapeID || sh.id == editingShapeLabelID || sh.id == liveShapeTransform?.id ||
                sh.id == liveArrowTransform?.id || sh.id == liveOrthogonalRoute?.id || lassoShiftedShapes.contains(sh.id) || sh.isConnectorLike {
                return true
            }
            return visRect.intersects(CanvasSelectionTransforms.tightBoundingRect(for: sh))
        }
        let visibleImages = renderDoc.images.filter { img in
            guard img.zOrder < inkZ else { return false }
            if img.id == selectedImageID || img.id == directDraggedImageID || img.id == liveImageTransform?.id || shiftedImages.contains(img.id) {
                return true
            }
            return visRect.intersects(img.rect.rotatedBounds(by: img.rotation))
        }
        let visibleStickers = renderDoc.stickers.filter { st in
            guard st.zOrder < inkZ else { return false }
            if st.id == selectedStickerID || st.id == directDraggedStickerID || st.id == liveStickerTransform?.id || shiftedStickers.contains(st.id) {
                return true
            }
            return visRect.intersects(st.rect.rotatedBounds(by: st.rotation))
        }
        let hasExactInkZItems = renderDoc.images.contains { abs($0.zOrder - inkZ) <= 0.001 }
            || renderDoc.stickers.contains { abs($0.zOrder - inkZ) <= 0.001 }

        return ZStack(alignment: .topLeading) {
            ForEach(visibleShapes, id: \.id) { sh in
                let committedSh = lassoCommittedShapeOverrides[sh.id] ?? sh
                let presentation = shapePresentation(committedSh)
                let isPureLassoMove = !sh.isConnectorLike && liveShapeTransform?.id != sh.id
                    && lassoCommittedShapeOverrides[sh.id] == nil && lassoShiftedShapes.contains(sh.id) && !sh.isLocked
                let gpuDelta = isPureLassoMove ? activeElementDelta : Vec2.zero
                PaperCanvasUnderlayView(
                    document: presentation.size == nil ? renderDoc : (insertSpaceDragBaseDocument ?? renderDoc),
                    palette: palette,
                    viewport: presentation.viewport,
                    contentMatchesTheme: settings.contentMatchesTheme,
                    highlightedHitRect: nil,
                    assetDirectory: assetDirectory,
                    stickersDirectory: store.stickersDirectory,
                    liveShapeOverride: presentation.source,
                    liveArrowOverride: (liveArrowTransform?.id == sh.id) ? liveArrowTransform : nil,
                    liveOrthogonalRoute: (liveOrthogonalRoute?.id == sh.id) ? liveOrthogonalRoute : nil,
                    lassoShiftedShapeIDs: sh.isConnectorLike ? lassoShiftedShapes : [],
                    lassoShiftedStickerIDs: sh.isConnectorLike ? shiftedStickers : [],
                    lassoShiftedTapeIDs: [],
                    lassoShiftedImageIDs: sh.isConnectorLike ? shiftedImages : [],
                    lassoDragTranslation: sh.isConnectorLike ? activeElementDelta : .zero,
                    committedShapeOverrides: lassoCommittedShapeOverrides,
                    filterElementsAboveInk: nil,
                    includePattern: false,
                    includeElements: true,
                    onlyItemID: sh.id,
                    editingShapeLabelID: editingShapeLabelID,
                    connectorOverrides: sh.isConnectorLike ? activeConnectorOverrides : nil
                )
                .equatable()
                .frame(width: presentation.size?.width, height: presentation.size?.height)
                .transformEffect(presentation.transform)
                .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
                .offset(x: CGFloat(gpuDelta.x) * viewport.zoom, y: CGFloat(gpuDelta.y) * viewport.zoom)
                .transaction { $0.disablesAnimations = true; $0.animation = nil }
                .zIndex(sh.zOrder)
            }

            ForEach(visibleImages, id: \.id) { img in
                let committedImg = committedImageOverrides[img.id] ?? img.rect
                let isPureLiveMove = liveImageTransform?.id == img.id
                    && abs((liveImageTransform?.rect.width ?? 0) - committedImg.width) < 1e-4
                    && abs((liveImageTransform?.rect.height ?? 0) - committedImg.height) < 1e-4
                    && abs((liveImageTransform?.rotation ?? 0) - img.rotation) < 1e-4
                let isPureLassoMove = !isPureLiveMove && committedImageOverrides[img.id] == nil && shiftedImages.contains(img.id)
                let gpuDelta: Vec2 = {
                    if isPureLiveMove, let ov = liveImageTransform {
                        return Vec2(ov.rect.x - committedImg.x, ov.rect.y - committedImg.y)
                    }
                    if isPureLassoMove { return activeElementDelta }
                    return .zero
                }()
                let original = (lassoResizeSnapshot ?? lassoRotateSnapshot)?.images.first { $0.id == img.id }
                let presentation = assetPresentation(id: img.id, original: railSourceRects[img.id] ?? original?.rect,
                    target: img.rect, angle: img.rotation,
                    live: (!isPureLiveMove && liveImageTransform?.id == img.id) ? liveImageTransform : nil)
                PaperCanvasUnderlayView(
                    document: presentation.size == nil ? renderDoc : document,
                    palette: palette,
                    viewport: presentation.viewport,
                    contentMatchesTheme: settings.contentMatchesTheme,
                    highlightedHitRect: nil,
                    assetDirectory: assetDirectory,
                    stickersDirectory: store.stickersDirectory,
                    liveImageOverride: presentation.source,
                    lassoShiftedShapeIDs: [],
                    lassoShiftedStickerIDs: [],
                    lassoShiftedTapeIDs: [],
                    lassoShiftedImageIDs: [],
                    lassoDragTranslation: .zero,
                    committedImageOverrides: committedImageOverrides,
                    filterElementsAboveInk: nil,
                    includePattern: false,
                    includeElements: true,
                    onlyItemID: img.id
                )
                .equatable()
                .frame(width: presentation.size?.width, height: presentation.size?.height)
                .transformEffect(presentation.transform)
                .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
                .offset(x: CGFloat(gpuDelta.x) * viewport.zoom, y: CGFloat(gpuDelta.y) * viewport.zoom)
                .transaction { $0.disablesAnimations = true; $0.animation = nil }
                .zIndex(img.zOrder)
            }

            ForEach(visibleStickers, id: \.id) { st in
                let committedSt = committedStickerOverrides[st.id] ?? st.rect
                let isPureLiveMove = liveStickerTransform?.id == st.id
                    && abs((liveStickerTransform?.rect.width ?? 0) - committedSt.width) < 1e-4
                    && abs((liveStickerTransform?.rect.height ?? 0) - committedSt.height) < 1e-4
                    && abs((liveStickerTransform?.rotation ?? 0) - st.rotation) < 1e-4
                let isPureLassoMove = !isPureLiveMove && committedStickerOverrides[st.id] == nil && shiftedStickers.contains(st.id) && !st.isLocked
                let gpuDelta: Vec2 = {
                    if isPureLiveMove, let ov = liveStickerTransform {
                        return Vec2(ov.rect.x - committedSt.x, ov.rect.y - committedSt.y)
                    }
                    if isPureLassoMove { return activeElementDelta }
                    return .zero
                }()
                let original = (lassoResizeSnapshot ?? lassoRotateSnapshot)?.stickers.first { $0.id == st.id }
                let presentation = assetPresentation(id: st.id, original: railSourceRects[st.id] ?? original?.rect,
                    target: st.rect, angle: st.rotation,
                    live: (!isPureLiveMove && liveStickerTransform?.id == st.id) ? liveStickerTransform : nil)
                PaperCanvasUnderlayView(
                    document: presentation.size == nil ? renderDoc : document,
                    palette: palette,
                    viewport: presentation.viewport,
                    contentMatchesTheme: settings.contentMatchesTheme,
                    highlightedHitRect: nil,
                    assetDirectory: assetDirectory,
                    stickersDirectory: store.stickersDirectory,
                    liveStickerOverride: presentation.source,
                    lassoShiftedShapeIDs: [],
                    lassoShiftedStickerIDs: [],
                    lassoShiftedTapeIDs: [],
                    lassoShiftedImageIDs: [],
                    lassoDragTranslation: .zero,
                    committedStickerOverrides: committedStickerOverrides,
                    filterElementsAboveInk: nil,
                    includePattern: false,
                    includeElements: true,
                    onlyItemID: st.id
                )
                .equatable()
                .frame(width: presentation.size?.width, height: presentation.size?.height)
                .transformEffect(presentation.transform)
                .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
                .offset(x: CGFloat(gpuDelta.x) * viewport.zoom, y: CGFloat(gpuDelta.y) * viewport.zoom)
                .transaction { $0.disablesAnimations = true; $0.animation = nil }
                .zIndex(st.zOrder)
            }

            if hasExactInkZItems {
                PaperCanvasUnderlayView(
                    document: renderDoc,
                    palette: palette,
                    viewport: viewport,
                    contentMatchesTheme: settings.contentMatchesTheme,
                    highlightedHitRect: nil,
                    assetDirectory: assetDirectory,
                    stickersDirectory: store.stickersDirectory,
                    liveShapeOverride: liveShapeTransform,
                    liveArrowOverride: liveArrowTransform,
                    liveOrthogonalRoute: liveOrthogonalRoute,
                    liveStickerOverride: liveStickerTransform,
                    liveImageOverride: liveImageTransform,
                    lassoShiftedShapeIDs: lassoShiftedShapes,
                    lassoShiftedStickerIDs: shiftedStickers,
                    lassoShiftedTapeIDs: shiftedTapes,
                    lassoShiftedImageIDs: shiftedImages,
                    lassoDragTranslation: activeElementDelta,
                    committedShapeOverrides: lassoCommittedShapeOverrides,
                    committedStickerOverrides: committedStickerOverrides,
                    committedImageOverrides: committedImageOverrides,
                    filterElementsAboveInk: false,
                    includePattern: false,
                    includeElements: true,
                    filterExactZOrder: inkZ,
                    includeShapes: false,
                    editingShapeLabelID: editingShapeLabelID,
                    connectorOverrides: activeConnectorOverrides
                )
                .equatable()
                .zIndex(inkZ)
            }

            textBoxOverlaysLayer(lassoShiftedBoxes: lassoShiftedBoxes, zFilterBelowInk: true)
            mediaEmbedOverlaysLayer(zFilterBelowInk: true)
        }
        .transaction { $0.animation = nil }
    }

    var interactiveOverlaysLayer: some View {
        let renderDoc = displayDocument
        let inkZ = renderDoc.inkZOrder
        let visRect = visibleElementCanvasRect
        let directChildShapes = directDraggedStickerID.map { attachedShapeIDs(for: [$0]) } ?? []
        let lassoShiftedShapes = directDraggedStickerID != nil ? directChildShapes : Set(lassoSelectedShapeIDs)
        let lassoShiftedBoxes = Set(lassoSelectedTextBoxIDs)
        let shiftedStickers = Set(lassoSelectedStickerIDs)
        let shiftedImages = shiftedImageIDsForLayers
        let activeElementDelta = elementDragDelta
        let visibleShapes = renderDoc.shapes.filter { sh in
            guard sh.zOrder > inkZ else { return false }
            if sh.id == selectedShapeID || sh.id == editingShapeLabelID || sh.id == liveShapeTransform?.id ||
                sh.id == liveArrowTransform?.id || sh.id == liveOrthogonalRoute?.id || lassoShiftedShapes.contains(sh.id) || sh.isConnectorLike {
                return true
            }
            return visRect.intersects(CanvasSelectionTransforms.tightBoundingRect(for: sh))
        }
        let visibleImages = renderDoc.images.filter { img in
            guard img.zOrder > inkZ else { return false }
            if img.id == selectedImageID || img.id == directDraggedImageID || img.id == liveImageTransform?.id || shiftedImages.contains(img.id) {
                return true
            }
            return visRect.intersects(img.rect.rotatedBounds(by: img.rotation))
        }
        let visibleStickers = renderDoc.stickers.filter { st in
            guard st.zOrder > inkZ else { return false }
            if st.id == selectedStickerID || st.id == directDraggedStickerID || st.id == liveStickerTransform?.id || shiftedStickers.contains(st.id) {
                return true
            }
            return visRect.intersects(st.rect.rotatedBounds(by: st.rotation))
        }

        return ZStack(alignment: .topLeading) {
            ForEach(visibleShapes, id: \.id) { sh in
                let committedSh = lassoCommittedShapeOverrides[sh.id] ?? sh
                let presentation = shapePresentation(committedSh)
                let isPureLassoMove = !sh.isConnectorLike && liveShapeTransform?.id != sh.id
                    && lassoCommittedShapeOverrides[sh.id] == nil && lassoShiftedShapes.contains(sh.id) && !sh.isLocked
                let gpuDelta = isPureLassoMove ? activeElementDelta : Vec2.zero
                PaperCanvasUnderlayView(
                    document: presentation.size == nil ? renderDoc : (insertSpaceDragBaseDocument ?? renderDoc),
                    palette: palette,
                    viewport: presentation.viewport,
                    contentMatchesTheme: settings.contentMatchesTheme,
                    highlightedHitRect: nil,
                    assetDirectory: assetDirectory,
                    stickersDirectory: store.stickersDirectory,
                    liveShapeOverride: presentation.source,
                    liveArrowOverride: (liveArrowTransform?.id == sh.id) ? liveArrowTransform : nil,
                    liveOrthogonalRoute: (liveOrthogonalRoute?.id == sh.id) ? liveOrthogonalRoute : nil,
                    lassoShiftedShapeIDs: sh.isConnectorLike ? lassoShiftedShapes : [],
                    lassoShiftedStickerIDs: sh.isConnectorLike ? shiftedStickers : [],
                    lassoShiftedTapeIDs: [],
                    lassoShiftedImageIDs: sh.isConnectorLike ? shiftedImages : [],
                    lassoDragTranslation: sh.isConnectorLike ? activeElementDelta : .zero,
                    committedShapeOverrides: lassoCommittedShapeOverrides,
                    filterElementsAboveInk: true,
                    includePattern: false,
                    includeElements: true,
                    onlyItemID: sh.id,
                    editingShapeLabelID: editingShapeLabelID,
                    connectorOverrides: sh.isConnectorLike ? activeConnectorOverrides : nil
                )
                .equatable()
                .frame(width: presentation.size?.width, height: presentation.size?.height)
                .transformEffect(presentation.transform)
                .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
                .offset(x: CGFloat(gpuDelta.x) * viewport.zoom, y: CGFloat(gpuDelta.y) * viewport.zoom)
                .transaction { $0.disablesAnimations = true; $0.animation = nil }
                .zIndex(sh.zOrder)
            }

            ForEach(visibleImages, id: \.id) { img in
                let committedImg = committedImageOverrides[img.id] ?? img.rect
                let isPureLiveMove = liveImageTransform?.id == img.id
                    && abs((liveImageTransform?.rect.width ?? 0) - committedImg.width) < 1e-4
                    && abs((liveImageTransform?.rect.height ?? 0) - committedImg.height) < 1e-4
                    && abs((liveImageTransform?.rotation ?? 0) - img.rotation) < 1e-4
                let isPureLassoMove = !isPureLiveMove && committedImageOverrides[img.id] == nil && shiftedImages.contains(img.id)
                let gpuDelta: Vec2 = {
                    if isPureLiveMove, let ov = liveImageTransform {
                        return Vec2(ov.rect.x - committedImg.x, ov.rect.y - committedImg.y)
                    }
                    if isPureLassoMove { return activeElementDelta }
                    return .zero
                }()
                let original = (lassoResizeSnapshot ?? lassoRotateSnapshot)?.images.first { $0.id == img.id }
                let presentation = assetPresentation(id: img.id, original: railSourceRects[img.id] ?? original?.rect,
                    target: img.rect, angle: img.rotation,
                    live: (!isPureLiveMove && liveImageTransform?.id == img.id) ? liveImageTransform : nil)
                PaperCanvasUnderlayView(
                    document: presentation.size == nil ? renderDoc : document,
                    palette: palette,
                    viewport: presentation.viewport,
                    contentMatchesTheme: settings.contentMatchesTheme,
                    highlightedHitRect: nil,
                    assetDirectory: assetDirectory,
                    stickersDirectory: store.stickersDirectory,
                    liveImageOverride: presentation.source,
                    lassoShiftedShapeIDs: [],
                    lassoShiftedStickerIDs: [],
                    lassoShiftedTapeIDs: [],
                    lassoShiftedImageIDs: [],
                    lassoDragTranslation: .zero,
                    committedImageOverrides: committedImageOverrides,
                    filterElementsAboveInk: true,
                    includePattern: false,
                    includeElements: true,
                    onlyItemID: img.id
                )
                .equatable()
                .frame(width: presentation.size?.width, height: presentation.size?.height)
                .transformEffect(presentation.transform)
                .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
                .offset(x: CGFloat(gpuDelta.x) * viewport.zoom, y: CGFloat(gpuDelta.y) * viewport.zoom)
                .transaction { $0.disablesAnimations = true; $0.animation = nil }
                .zIndex(img.zOrder)
            }

            ForEach(visibleStickers, id: \.id) { st in
                let committedSt = committedStickerOverrides[st.id] ?? st.rect
                let isPureLiveMove = liveStickerTransform?.id == st.id
                    && abs((liveStickerTransform?.rect.width ?? 0) - committedSt.width) < 1e-4
                    && abs((liveStickerTransform?.rect.height ?? 0) - committedSt.height) < 1e-4
                    && abs((liveStickerTransform?.rotation ?? 0) - st.rotation) < 1e-4
                let isPureLassoMove = !isPureLiveMove && committedStickerOverrides[st.id] == nil && shiftedStickers.contains(st.id) && !st.isLocked
                let gpuDelta: Vec2 = {
                    if isPureLiveMove, let ov = liveStickerTransform {
                        return Vec2(ov.rect.x - committedSt.x, ov.rect.y - committedSt.y)
                    }
                    if isPureLassoMove { return activeElementDelta }
                    return .zero
                }()
                let original = (lassoResizeSnapshot ?? lassoRotateSnapshot)?.stickers.first { $0.id == st.id }
                let presentation = assetPresentation(id: st.id, original: railSourceRects[st.id] ?? original?.rect,
                    target: st.rect, angle: st.rotation,
                    live: (!isPureLiveMove && liveStickerTransform?.id == st.id) ? liveStickerTransform : nil)
                PaperCanvasUnderlayView(
                    document: presentation.size == nil ? renderDoc : document,
                    palette: palette,
                    viewport: presentation.viewport,
                    contentMatchesTheme: settings.contentMatchesTheme,
                    highlightedHitRect: nil,
                    assetDirectory: assetDirectory,
                    stickersDirectory: store.stickersDirectory,
                    liveStickerOverride: presentation.source,
                    lassoShiftedShapeIDs: [],
                    lassoShiftedStickerIDs: [],
                    lassoShiftedTapeIDs: [],
                    lassoShiftedImageIDs: [],
                    lassoDragTranslation: .zero,
                    committedStickerOverrides: committedStickerOverrides,
                    filterElementsAboveInk: true,
                    includePattern: false,
                    includeElements: true,
                    onlyItemID: st.id
                )
                .equatable()
                .frame(width: presentation.size?.width, height: presentation.size?.height)
                .transformEffect(presentation.transform)
                .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
                .offset(x: CGFloat(gpuDelta.x) * viewport.zoom, y: CGFloat(gpuDelta.y) * viewport.zoom)
                .transaction { $0.disablesAnimations = true; $0.animation = nil }
                .zIndex(st.zOrder)
            }

            mediaEmbedOverlaysLayer(zFilterBelowInk: false)
            textBoxOverlaysLayer(lassoShiftedBoxes: lassoShiftedBoxes, zFilterBelowInk: false)
            whiteboardPDFOverlaysLayer.zIndex(99_999)
            stickerOverlaysLayer.zIndex(100_000)
            shapeOverlaysLayer(lassoShiftedShapes: lassoShiftedShapes).zIndex(100_001)
            embeddedImageOverlaysLayer.zIndex(100_003)
            IsolatedEditorNode { mediaLockBadges }.zIndex(100_005)
            deepLinkJumpBadgesOverlay(
                shiftedImages: shiftedImages,
                shiftedBoxes: lassoShiftedBoxes,
                dragDelta: activeElementDelta
            )
            .zIndex(100_004)
        }
        .transaction { $0.animation = nil }
    }

    @ViewBuilder
    var stickerOverlaysLayer: some View {
        // Resolve the lone-sticker unit once per render (not per sticker) — it scans the
        // whole lasso selection, so recomputing it inside the ForEach would be O(n·m).
        let loneStickerID = lassoSelectionSingleStickerID
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(displayDocument.stickers, id: \.id) { st in
            let isLassoOnlySticker = selectedStickerID == nil
                && loneStickerID == st.id
            let isSel = (selectedStickerID == st.id) || isLassoOnlySticker
            if isSel {
                let committed = committedStickerOverrides[st.id]
                let committedRect = committed ?? st.rect
                let liveOv = (liveStickerTransform?.id == st.id) ? liveStickerTransform : nil
                let isPureLiveMove = liveOv != nil
                    && abs((liveOv?.rect.width ?? 0) - committedRect.width) < 1e-4
                    && abs((liveOv?.rect.height ?? 0) - committedRect.height) < 1e-4
                    && abs((liveOv?.rotation ?? 0) - st.rotation) < 1e-4
                let baseRect = (!isPureLiveMove ? liveOv?.rect : nil) ?? committedRect
                let activeRot = liveOv?.rotation ?? st.rotation
                let isLassoMoving = committed == nil && Set(lassoSelectedStickerIDs).contains(st.id) && !st.isLocked
                let gpuDelta: Vec2 = {
                    if isPureLiveMove, let ov = liveOv {
                        return Vec2(ov.rect.x - committedRect.x, ov.rect.y - committedRect.y)
                    }
                    if isLassoMoving { return lassoDragTranslationCanvas }
                    return .zero
                }()
                let tl = viewport.canvasToView(Vec2(baseRect.x, baseRect.y))
                let w = CGFloat(baseRect.width) * viewport.zoom
                let h = CGFloat(baseRect.height) * viewport.zoom
                let offsetPt = CGSize(
                    width: CGFloat(gpuDelta.x) * viewport.zoom,
                    height: CGFloat(gpuDelta.y) * viewport.zoom
                )
                ZStack {
                    Color.white.opacity(0.001)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 4, coordinateSpace: .named(paneRole.coordinateSpaceName))
                                .onChanged { val in
                                    focusPane()
                                    guard !st.isLocked else { return }
                                    if imageDragStartRect == nil {
                                        // Keep the unified lasso selection as the single source
                                        // of truth so the combined pill (not the legacy
                                        // "Paper Sticker" pill) stays visible while dragging.
                                        if selectedStickerID == nil && !Set(lassoSelectedStickerIDs).contains(st.id) {
                                            selectElementAsLasso(stickerID: st.id)
                                        }
                                        pushUndoSnapshot()
                                        if isPaperCanvasSticker(st) {
                                            // Clean up stale attachments *before* the children are
                                            // dragged along, so something that is not actually on the
                                            // sticker stays put instead of travelling with it.
                                            _ = detachElementsNoLongerOnSticker(stickerID: st.id)
                                        }
                                        imageDragStartRect = st.rect
                                    }
                                    if let base = imageDragStartRect {
                                        let delta = Vec2(
                                            Double(val.translation.width / viewport.zoom),
                                            Double(val.translation.height / viewport.zoom)
                                        )
                                        let candidate = RectD(x: base.x + delta.x, y: base.y + delta.y, width: base.width, height: base.height)
                                        let clamped = clampedLiveCrossPageRect(candidate)
                                        let effectiveDelta = Vec2(clamped.x - base.x, clamped.y - base.y)
                                        // Use the latest committed rotation (not the possibly
                                        // stale ForEach snapshot) so a rotated sticker never
                                        // snaps upright mid-drag.
                                        let latestRot = document.stickers.first(where: { $0.id == st.id })?.rotation ?? st.rotation
                                        liveStickerTransform = (id: st.id, rect: clamped, rotation: latestRot)
                                        if isPaperCanvasSticker(st) {
                                            directDraggedStickerID = st.id
                                            directStickerDragDelta = effectiveDelta
                                        }
                                    }
                                }
                                .onEnded { _ in
                                    var tx = Transaction()
                                    tx.disablesAnimations = true
                                    withTransaction(tx) {
                                        if let fin = liveStickerTransform, fin.id == st.id,
                                           let idx = document.stickers.firstIndex(where: { $0.id == st.id }) {
                                            let finClamped = clampedEmbedRect(fin.rect)
                                            committedStickerOverrides[st.id] = finClamped.rect
                                            document.stickers[idx].rect = finClamped.rect
                                            document.stickers[idx].pageIndex = finClamped.pageIndex
                                            if let base = imageDragStartRect, directDraggedStickerID == st.id {
                                                directStickerDragDelta = Vec2(finClamped.rect.x - base.x, finClamped.rect.y - base.y)
                                            }
                                        }
                                        if let draggedID = directDraggedStickerID {
                                            commitDirectStickerChildDrag(stickerID: draggedID, delta: directStickerDragDelta)
                                            if let movedSticker = document.stickers.first(where: { $0.id == draggedID }),
                                               isPaperCanvasSticker(movedSticker) {
                                                // Attach what the sticker now rests on, and detach
                                                // anything it has pulled clear of, so an element
                                                // visibly off the sticker stops travelling with it.
                                                reconcileStickerAttachments(stickerID: draggedID)
                                            }
                                        }
                                        directDraggedStickerID = nil
                                        directStickerDragDelta = .zero
                                        imageDragStartRect = nil
                                        liveStickerTransform = nil
                                        UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
                                        let movedStickerMaxY = document.stickers.first(where: { $0.id == st.id })?.rect.maxY
                                        finalizeAutoPagesAfterMove(touchedMaxY: movedStickerMaxY)
                                        document.modifiedAt = Date()
                                    }
                                    onSaveDocument(document)
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                        committedStickerOverrides.removeValue(forKey: st.id)
                                    }
                                }
                        )
                        .simultaneousGesture(
                            LongPressGesture(minimumDuration: 0.48, maximumDistance: 14)
                                .onEnded { _ in
                                    if selectedStickerID == nil && !Set(lassoSelectedStickerIDs).contains(st.id) {
                                        selectElementAsLasso(stickerID: st.id)
                                    }
                                    longPressCanvasMenuPoint = Vec2(
                                        baseRect.midX,
                                        max(baseRect.y + 32, baseRect.midY - min(baseRect.height * 0.2, 60))
                                    )
                                }
                        )
                        .onTapGesture {
                            focusPane()
                            if selectedStickerID == st.id {
                                // Migrate a legacy tap selection into the unified state on
                                // the next interaction; a tap clears it.
                                selectedStickerID = nil
                                clearLassoSelection()
                            } else if !isLassoOnlySticker {
                                selectElementAsLasso(stickerID: st.id)
                            }
                            // A lone lasso-selected sticker stays selected on tap; tapping
                            // empty canvas clears it.
                        }

                    if isSel {
                        Rectangle()
                            .stroke(st.isLocked ? Color.orange : palette.accentBlue, lineWidth: 1.6)
                            .allowsHitTesting(false)
                        if !st.isLocked {
                            stickerResizeHandles(sticker: st, width: w, height: h)
                            stickerRotateKnob(
                                sticker: st,
                                width: w,
                                height: h,
                                centerScreen: CGPoint(x: tl.x + w * 0.5 + offsetPt.width, y: tl.y + h * 0.5 + offsetPt.height)
                            )
                        }
                    }
                }
                .rotationEffect(.radians(activeRot))
                .frame(width: w, height: h)
                .offset(x: tl.x + offsetPt.width, y: tl.y + offsetPt.height)
                .transaction { $0.animation = nil }
            }
        }
        }
    }

    @ViewBuilder
    func stickerRotateKnob(sticker: StickerObject, width: CGFloat, height: CGFloat, centerScreen: CGPoint) -> some View {
        let stickerID = sticker.id
        ZStack {
            Rectangle()
                .fill(palette.accentBlue.opacity(0.65))
                .frame(width: 1.5, height: 14)
                .position(x: width * 0.5, y: height + 36)
                .allowsHitTesting(false)

            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(palette.accentBlue)
                .frame(width: 24, height: 24)
                .background(Color.white, in: Circle())
                .overlay(Circle().stroke(palette.accentBlue, lineWidth: 1.8))
                .shadow(radius: 3)
                .contentShape(Circle().inset(by: -10))
                .highPriorityGesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named(paneRole.coordinateSpaceName))
                        .updating($isElementResizeDragActive) { _, state, _ in
                            state = true
                        }
                        .onChanged { val in
                            focusPane()
                            VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                            let currentSticker = document.stickers.first(where: { $0.id == stickerID }) ?? sticker
                            if stickerRotateStartAngle == nil {
                                pushUndoSnapshot()
                                stickerRotateStartAngle = currentSticker.rotation
                                // Drop any attached element that is no longer actually on the
                                // sticker before previewing, so ink/shapes tucked just off its
                                // edge never swing around the sticker when it spins.
                                _ = detachElementsNoLongerOnSticker(stickerID: stickerID)
                                if isPaperCanvasSticker(currentSticker) {
                                    stickerRotateAttachedStrokes = document.strokes.filter { $0.parentStickerID == stickerID }
                                    stickerRotateBaseShapes = document.shapes.filter { $0.parentStickerID == stickerID && !$0.isLocked }
                                    stickerRotateBaseTextBoxes = document.textBoxes.filter { $0.parentStickerID == stickerID && !$0.isLocked }
                                } else {
                                    stickerRotateAttachedStrokes = []
                                    stickerRotateBaseShapes = []
                                    stickerRotateBaseTextBoxes = []
                                }
                            }
                            let dx = Double(val.location.x - centerScreen.x)
                            let dy = Double(val.location.y - centerScreen.y)
                            var rawAngle = atan2(dy, dx) - (.pi * 0.5)
                            let step = Double.pi / 4.0
                            let snapped = (rawAngle / step).rounded() * step
                            if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.14) || abs(rawAngle - snapped) < 0.055 {
                                rawAngle = snapped
                            }
                            let baseRect = (liveStickerTransform?.id == stickerID) ? liveStickerTransform!.rect : currentSticker.rect
                            // Track the live angle so `commitDirectStickerRotate` can always
                            // persist it, even if `liveStickerTransform` is cleared first.
                            stickerRotateLiveAngle = rawAngle
                            liveStickerTransform = (id: stickerID, rect: baseRect, rotation: rawAngle)

                            // Live-rotate attached children via lightweight local overrides
                            // (`spatialIndex`, `lassoCommittedShapeOverrides`, `liveChildTextBoxTransforms`)
                            // so `document` is never cloned or written mid-drag.
                            let startRot = stickerRotateStartAngle ?? currentSticker.rotation
                            let center = Vec2(currentSticker.rect.midX, currentSticker.rect.midY)
                            let delta = rawAngle - startRot
                            if !stickerRotateAttachedStrokes.isEmpty {
                                for base in stickerRotateAttachedStrokes {
                                    spatialIndex.updatePreservingOrder(
                                        rotatedCopy(of: base, deltaAngle: delta, center: center)
                                    )
                                }
                                liveInkRotationNonce &+= 1
                            }
                            if !stickerRotateBaseShapes.isEmpty || !stickerRotateBaseTextBoxes.isEmpty {
                                var miniDoc = VeritasDocument(title: "")
                                miniDoc.stickers = [currentSticker]
                                miniDoc.shapes = stickerRotateBaseShapes
                                miniDoc.textBoxes = stickerRotateBaseTextBoxes
                                _ = rotateStickerAttachedChildren(
                                    in: &miniDoc,
                                    stickerID: stickerID,
                                    deltaAngle: delta,
                                    center: center
                                )
                                for sh in miniDoc.shapes {
                                    lassoCommittedShapeOverrides[sh.id] = sh
                                }
                                for tb in miniDoc.textBoxes {
                                    liveChildTextBoxTransforms[tb.id] = (tb.rect, tb.rotation)
                                }
                            }
                        }
                        .onEnded { _ in
                            commitDirectStickerRotate(stickerID: stickerID)
                        }
                )
                .position(x: width * 0.5, y: height + 49)
        }
    }

    @ViewBuilder
    func stickerResizeHandles(sticker: StickerObject, width: CGFloat, height: CGFloat) -> some View {
        ForEach(Self.resizeSpecs.indices, id: \.self) { i in
            let corner = Self.resizeSpecs[i]
            resizeGrip
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(paneRole.coordinateSpaceName))
                    .updating($isElementResizeDragActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { val in
                        focusPane()
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                        if imageDragStartRect == nil {
                            pushUndoSnapshot()
                            imageDragStartRect = sticker.rect
                            if isPaperCanvasSticker(sticker) {
                                var childSets = CanvasSelectionSets()
                                childSets.strokes = attachedStrokeIDs(for: [sticker.id])
                                childSets.shapes = attachedShapeIDs(for: [sticker.id])
                                childSets.textBoxes = attachedTextBoxIDs(for: [sticker.id])
                                stickerResizeBaseSnapshot = childSets.isEmpty
                                    ? nil
                                    : CanvasSelectionTransforms.captureScaleSnapshot(of: document, selection: childSets)
                            } else {
                                stickerResizeBaseSnapshot = nil
                            }
                        }
                        guard let base = imageDragStartRect else { return }
                        let dx = Double(val.translation.width / viewport.zoom)
                        let dy = Double(val.translation.height / viewport.zoom)
                        let angle = sticker.rotation
                        let candidate = resizedSelection(base, grip: (corner.0, corner.1),
                            dx: dx*cos(angle) + dy*sin(angle), dy: dy*cos(angle) - dx*sin(angle),
                            angle: angle, lockAspect: true, minimum: CGSize(width: 28, height: 28))
                        let page = pageIndex(at: Vec2(base.midX, base.midY))
                        let limits = clampedEmbedResizeRect(candidate, pageIndex: page, minWidth: 28, minHeight: 28)
                        let factor = min(1, limits.width/candidate.width, limits.height/candidate.height)
                        let fitted = RectD(x: candidate.midX - candidate.width*factor/2,
                                           y: candidate.midY - candidate.height*factor/2,
                                           width: candidate.width*factor, height: candidate.height*factor)
                        let bounded = clampedEmbedResizeRect(fitted, pageIndex: page, minWidth: 28, minHeight: 28)
                        liveStickerTransform = (id: sticker.id, rect: bounded, rotation: sticker.rotation)
                        if let snap = stickerResizeBaseSnapshot, !snap.isEmpty {
                            var miniDoc = VeritasDocument(title: "")
                            miniDoc.strokes = snap.strokes
                            miniDoc.shapes = snap.shapes
                            miniDoc.textBoxes = snap.textBoxes
                            CanvasSelectionTransforms.applyStickerLocalScale(
                                snap,
                                fromRect: base,
                                toRect: bounded,
                                rotation: sticker.rotation,
                                anchorCornerX: Double(corner.0),
                                anchorCornerY: Double(corner.1),
                                into: &miniDoc,
                                pageIndexForPoint: { pageIndex(at: $0) }
                            )
                            if !miniDoc.strokes.isEmpty {
                                for s in miniDoc.strokes {
                                    spatialIndex.updatePreservingOrder(s)
                                }
                                liveInkRotationNonce &+= 1
                            }
                            for sh in miniDoc.shapes {
                                lassoCommittedShapeOverrides[sh.id] = sh
                            }
                            for tb in miniDoc.textBoxes {
                                liveChildTextBoxTransforms[tb.id] = (tb.rect, tb.rotation)
                            }
                        }
                    }
                    .onEnded { _ in
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                        let childSnap = stickerResizeBaseSnapshot
                        let baseRect = imageDragStartRect
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            if let fin = liveStickerTransform, fin.id == sticker.id,
                               let idx = document.stickers.firstIndex(where: { $0.id == sticker.id }) {
                                committedStickerOverrides[sticker.id] = fin.rect
                                document.stickers[idx].rect = fin.rect
                                if let childSnap, !childSnap.isEmpty, let baseRect {
                                    CanvasSelectionTransforms.applyStickerLocalScale(
                                        childSnap,
                                        fromRect: baseRect,
                                        toRect: fin.rect,
                                        rotation: document.stickers[idx].rotation,
                                        anchorCornerX: Double(corner.0),
                                        anchorCornerY: Double(corner.1),
                                        into: &document,
                                        pageIndexForPoint: { pageIndex(at: $0) }
                                    )
                                    for sh in childSnap.shapes {
                                        if let cur = document.shapes.first(where: { $0.id == sh.id }) {
                                            lassoCommittedShapeOverrides[sh.id] = cur
                                        }
                                    }
                                    spatialIndex.rebuild(from: document.strokes)
                                }
                                // Re-sync attachments so newly overlapped items attach and shifted items detach.
                                if isPaperCanvasSticker(document.stickers[idx]) {
                                    reconcileStickerAttachments(stickerID: sticker.id)
                                }
                            }
                            liveChildTextBoxTransforms.removeAll()
                            stickerResizeBaseSnapshot = nil
                            imageDragStartRect = nil
                            liveStickerTransform = nil
                            UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
                            document.modifiedAt = Date()
                        }
                        onSaveDocument(document)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            committedStickerOverrides.removeValue(forKey: sticker.id)
                        }
                    }
            )
            .position(x: corner.0 * width, y: corner.1 * height)
        }
    }

    @ViewBuilder
    func mediaEmbedOverlaysLayer(zFilterBelowInk: Bool) -> some View {
        let renderDoc = displayDocument
        let inkZ = renderDoc.inkZOrder
        let visRect = visibleElementCanvasRect
        let visibleEmbeds = renderDoc.mediaEmbeds.filter { embed in
            guard zFilterBelowInk ? (embed.zOrder < inkZ) : (embed.zOrder >= inkZ) else { return false }
            if embed.id == selectedMediaEmbedID || embed.id == liveMediaTransform?.id || lassoSelectedMediaIDs.contains(embed.id) {
                return true
            }
            return visRect.intersects(embed.rect.rotatedBounds(by: embed.rotation))
        }
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(visibleEmbeds, id: \.id) { embed in
            let committed = committedMediaOverrides[embed.id]
            let committedRect = committed ?? embed.rect
            let liveOv = (liveMediaTransform?.id == embed.id) ? liveMediaTransform : nil
            let isPureLiveMove = liveOv != nil
                && abs(liveOv!.rect.width - committedRect.width) < 1e-4
                && abs(liveOv!.rect.height - committedRect.height) < 1e-4
                && abs(liveOv!.rotation - embed.rotation) < 1e-4
            let isLassoMoving = committed == nil && liveOv == nil && Set(lassoSelectedMediaIDs).contains(embed.id) && !embed.isLocked
            let dxCanvas: Double = isPureLiveMove ? (liveOv!.rect.x - committedRect.x) : (isLassoMoving ? lassoDragTranslationCanvas.x : 0)
            let dyCanvas: Double = isPureLiveMove ? (liveOv!.rect.y - committedRect.y) : (isLassoMoving ? lassoDragTranslationCanvas.y : 0)
            let baseRect = (!isPureLiveMove ? liveOv?.rect : nil) ?? committedRect
            let activeRot = (!isPureLiveMove ? liveOv?.rotation : nil) ?? embed.rotation
            let tl = viewport.canvasToView(Vec2(baseRect.x, baseRect.y))
            let w = CGFloat(baseRect.width) * viewport.zoom
            let h = CGFloat(baseRect.height) * viewport.zoom
            let isSel = (selectedMediaEmbedID == embed.id) || Set(lassoSelectedMediaIDs).contains(embed.id)
            let handlePad: CGFloat = 18
            let rotatePad: CGFloat = 56
            let cardCenterScreen = CGPoint(x: tl.x + w * 0.5 + CGFloat(dxCanvas) * viewport.zoom, y: tl.y + h * 0.5 + CGFloat(dyCanvas) * viewport.zoom)

            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    // Dedicated header drag bar — padded clear of corner resize handles so dragging never conflicts
                    HStack(spacing: 6 * viewport.zoom) {
                        Image(systemName: embed.kind == .webArticle ? "globe" : "play.rectangle.fill")
                            .font(.system(size: max(0.5, 13 * viewport.zoom)))
                            .foregroundStyle(palette.accentBlue)
                        Text(embed.title)
                            .font(.system(size: max(0.5, 12 * viewport.zoom), weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if !embed.isLocked {
                            Capsule()
                                .fill(palette.secondaryText.opacity(0.35))
                                .frame(width: 26 * viewport.zoom, height: 4 * viewport.zoom)
                        }
                        if isSel {
                            Button {
                                openMediaEmbed(embed)
                            } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: max(0.5, 11 * viewport.zoom), weight: .semibold))
                                    .foregroundStyle(palette.accentBlue)
                                    .frame(width: 26 * viewport.zoom, height: 24 * viewport.zoom)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.leading, CGFloat(isSel ? 20 : 10) * viewport.zoom)
                    .padding(.trailing, CGFloat(isSel ? 20 : 10) * viewport.zoom)
                    .padding(.vertical, 9 * viewport.zoom)
                    .frame(minHeight: 34 * viewport.zoom)
                    .background(palette.cardBackground)
                    .contentShape(Rectangle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 2, coordinateSpace: .named(paneRole.coordinateSpaceName))
                            .onChanged { val in
                                focusPane()
                                // The header only moves the embed once it is explicitly selected
                                // (tap the header, or Lasso-select it). Panning, writing, erasing
                                // and other tools never drag the embed.
                                guard isSel, !embed.isLocked else { return }
                                if imageDragStartRect == nil {
                                    pushUndoSnapshot()
                                    imageDragStartRect = document.mediaEmbeds.first(where: { $0.id == embed.id })?.rect ?? embed.rect
                                }
                                if let base = imageDragStartRect {
                                    let candidate = RectD(
                                        x: base.x + Double(val.translation.width / viewport.zoom),
                                        y: base.y + Double(val.translation.height / viewport.zoom),
                                        width: base.width,
                                        height: base.height
                                    )
                                    let bounded = clampedLiveCrossPageRect(candidate)
                                    let latestRot = document.mediaEmbeds.first(where: { $0.id == embed.id })?.rotation ?? embed.rotation
                                    liveMediaTransform = (embed.id, bounded, latestRot)
                                }
                            }
                            .onEnded { _ in
                                var tx = Transaction()
                                tx.disablesAnimations = true
                                withTransaction(tx) {
                                    if let fin = liveMediaTransform, fin.id == embed.id,
                                       let idx = document.mediaEmbeds.firstIndex(where: { $0.id == embed.id }) {
                                        let snapped = clampedEmbedRect(fin.rect)
                                        committedMediaOverrides[embed.id] = snapped.rect
                                        document.mediaEmbeds[idx].rect = snapped.rect
                                        document.mediaEmbeds[idx].pageIndex = snapped.pageIndex
                                    }
                                    imageDragStartRect = nil
                                    liveMediaTransform = nil
                                }
                                UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
                                let movedMediaMaxY = document.mediaEmbeds.first(where: { $0.id == embed.id })?.rect.maxY
                                finalizeAutoPagesAfterMove(touchedMaxY: movedMediaMaxY)
                                document.modifiedAt = Date()
                                onSaveDocument(document)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                    committedMediaOverrides.removeValue(forKey: embed.id)
                                }
                            }
                    )
                    .onTapGesture {
                        focusPane()
                        selectElementAsLasso(mediaID: embed.id)
                    }
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.48, maximumDistance: 14)
                            .onEnded { _ in
                                selectElementAsLasso(mediaID: embed.id)
                                longPressCanvasMenuPoint = Vec2(
                                    baseRect.midX,
                                    max(baseRect.y + 32, baseRect.midY - min(baseRect.height * 0.2, 60))
                                )
                            }
                    )
                    // The header only intercepts touches once the embed is selected. When it
                    // isn't, taps/drags fall through to the canvas so panning, writing and
                    // erasing behave normally and never drag the embed. A canvas tap still
                    // selects the embed (so you can then drag it by the header), exactly like
                    // Lasso-selecting it.
                    .allowsHitTesting(isSel)

                    Divider().overlay(palette.cardBorder)

                    // Inline Web Reader OR Inline Video Player with auto-hiding media controls
                    Group {
                        if embed.kind == .webArticle {
                            if let urlStr = embed.urlString, let url = URL(string: urlStr), baseRect.height >= 120 {
                                // Render the article at a fixed logical size (matching the unzoomed
                                // card's canvas width) and let the canvas transform scale it. This
                                // keeps responsive CSS from reflowing on every pinch-zoom tick.
                                GeometryReader { bodyGeo in
                                    let safeZoom = max(viewport.zoom, 0.1)
                                    let logicalW = max(1, bodyGeo.size.width / safeZoom)
                                    let logicalH = max(1, bodyGeo.size.height / safeZoom)
                                    VeritasInlineWebView(
                                        url: url,
                                        embedID: embed.id,
                                        pageZoom: 1.0
                                    )
                                    .frame(width: logicalW, height: logicalH, alignment: .topLeading)
                                    .scaleEffect(viewport.zoom, anchor: .topLeading)
                                    .frame(width: bodyGeo.size.width, height: bodyGeo.size.height, alignment: .topLeading)
                                }
                            } else {
                                HStack {
                                    Text(embed.urlString ?? "Web Article")
                                        .font(.caption)
                                        .foregroundStyle(palette.secondaryText)
                                        .lineLimit(2)
                                    Spacer()
                                }
                                .padding(10)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .background(palette.cardBackground)
                            }
                        } else if embed.kind == .videoFile, let assetName = embed.assetFilename {
                            let vURL = PDFAndExportManager.resolveAssetURL(filename: assetName, assetDirectory: assetDirectory)
                            VeritasInlineVideoView(videoURL: vURL, embedID: embed.id, onRequestFullscreen: { openMediaEmbed(embed) })
                        } else if let urlStr = embed.urlString, let url = URL(string: urlStr) {
                            VeritasInlineWebView(
                                url: url,
                                embedID: embed.id,
                                enableInlineVideoControls: true,
                                onRequestFullscreen: { openMediaEmbed(embed) }
                            )
                        } else {
                            Color.black.opacity(0.85)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                }
                .frame(width: w, height: h)
                .clipShape(RoundedRectangle(cornerRadius: 12 * viewport.zoom, style: .continuous))
                .background(
                    RoundedRectangle(cornerRadius: 12 * viewport.zoom, style: .continuous)
                        .fill(palette.cardBackground)
                        .allowsHitTesting(false)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12 * viewport.zoom, style: .continuous)
                        .stroke(
                            isSel ? (embed.isLocked ? Color.orange : palette.accentBlue) : palette.cardBorder,
                            lineWidth: isSel ? 1.6 : 1
                        )
                        .allowsHitTesting(false)
                )
                .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
                .position(x: handlePad + w * 0.5, y: handlePad + h * 0.5)

                if isSel && !embed.isLocked {
                    mediaEmbedResizeHandles(embedID: embed.id, width: w, height: h, insetPad: handlePad)
                        .zIndex(30)
                    mediaEmbedRotateKnob(embed: embed, width: w, height: h, insetPad: handlePad, centerScreen: cardCenterScreen)
                        .zIndex(31)
                }
            }
            .frame(width: w + handlePad * 2, height: h + handlePad + rotatePad)
            .rotationEffect(.radians(activeRot), anchor: UnitPoint(
                x: 0.5, y: (handlePad + h / 2) / (h + handlePad + rotatePad)))
            // Anchor at top-leading `(0, 0)` and translate monotonically via GPU `.offset`
            // so WKWebView / AVPlayer never re-layout mid-drag or flash at release.
            .offset(
                x: tl.x - handlePad + CGFloat(dxCanvas) * viewport.zoom,
                y: tl.y - handlePad + CGFloat(dyCanvas) * viewport.zoom
            )
            .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
            .transaction { $0.disablesAnimations = true; $0.animation = nil }
            .allowsHitTesting(!embed.isLocked)
            .zIndex(embed.zOrder)
        }
        }
    }

    @ViewBuilder
    func mediaEmbedResizeHandles(embedID: UUID, width: CGFloat, height: CGFloat, insetPad: CGFloat) -> some View {
        ForEach(Self.resizeSpecs.indices, id: \.self) { i in
            let spec = Self.resizeSpecs[i]
            resizeGrip
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(paneRole.coordinateSpaceName))
                    .updating($isElementResizeDragActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { val in
                        focusPane()
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                        guard let currentEmbed = document.mediaEmbeds.first(where: { $0.id == embedID }) else { return }
                        if imageDragStartRect == nil {
                            pushUndoSnapshot()
                            imageDragStartRect = currentEmbed.rect
                        }
                        guard let base = imageDragStartRect else { return }
                        let worldDx = Double(val.translation.width / viewport.zoom)
                        let worldDy = Double(val.translation.height / viewport.zoom)
                        let rot = currentEmbed.rotation
                        let dx: Double
                        let dy: Double
                        if abs(rot) > 1e-4 {
                            let cosR = cos(-rot)
                            let sinR = sin(-rot)
                            dx = worldDx * cosR - worldDy * sinR
                            dy = worldDx * sinR + worldDy * cosR
                        } else {
                            dx = worldDx
                            dy = worldDy
                        }
                        let isShift = VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.14)
                        let candidate = resizedSelection(base, grip: (spec.0, spec.1), dx: dx, dy: dy, angle: rot,
                            minimum: CGSize(width: 140, height: 96))
                        let pIdx = pageIndex(at: Vec2(base.midX, base.midY))
                        let clamped: RectD
                        if document.layoutMode != .whiteboard {
                            clamped = isShift && spec.0 != 0.5 && spec.1 != 0.5 && abs(rot) < 1e-4
                                ? clampedAspectResizeRect(
                                    candidate,
                                    base: base,
                                    movesMinX: spec.2,
                                    movesMinY: spec.3,
                                    pageIndex: pIdx,
                                    minWidth: 140,
                                    minHeight: 96
                                )
                                : clampedEmbedResizeRect(
                                    candidate,
                                    pageIndex: pIdx,
                                    minWidth: 140,
                                    minHeight: 96
                                )
                        } else {
                            clamped = candidate
                        }
                        liveMediaTransform = (embedID, clamped, rot)
                    }
                    .onEnded { _ in
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                        if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.3) {
                            VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
                        }
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            if let fin = liveMediaTransform, fin.id == embedID,
                               let idx = document.mediaEmbeds.firstIndex(where: { $0.id == embedID }) {
                                committedMediaOverrides[embedID] = fin.rect
                                document.mediaEmbeds[idx].rect = fin.rect
                                document.mediaEmbeds[idx].pageIndex = pageIndex(at: Vec2(fin.rect.midX, fin.rect.midY))
                            }
                            imageDragStartRect = nil
                            liveMediaTransform = nil
                        }
                        UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
                        document.modifiedAt = Date()
                        onSaveDocument(document)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            committedMediaOverrides.removeValue(forKey: embedID)
                        }
                    }
            )
            .position(x: insetPad + spec.0 * width, y: insetPad + spec.1 * height)
        }
    }

    @ViewBuilder
    func mediaEmbedRotateKnob(
        embed: MediaEmbedObject,
        width: CGFloat,
        height: CGFloat,
        insetPad: CGFloat,
        centerScreen: CGPoint
    ) -> some View {
        let embedID = embed.id
        ZStack {
            Rectangle()
                .fill(palette.accentBlue.opacity(0.65))
                .frame(width: 1.5, height: 14)
                .position(x: insetPad + width * 0.5, y: insetPad + height + 36)
                .allowsHitTesting(false)

            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(palette.accentBlue)
                .frame(width: 24, height: 24)
                .background(Color.white, in: Circle())
                .overlay(Circle().stroke(palette.accentBlue, lineWidth: 1.8))
                .shadow(radius: 3)
                .contentShape(Circle().inset(by: -10))
                .position(x: insetPad + width * 0.5, y: insetPad + height + 49)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named(paneRole.coordinateSpaceName))
                        .updating($isElementResizeDragActive) { _, state, _ in
                            state = true
                        }
                        .onChanged { val in
                            focusPane()
                            VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                            let current = document.mediaEmbeds.first(where: { $0.id == embedID }) ?? embed
                            if mediaRotateStartAngle == nil {
                                pushUndoSnapshot()
                                mediaRotateStartAngle = current.rotation
                            }
                            let dx = Double(val.location.x - centerScreen.x)
                            let dy = Double(val.location.y - centerScreen.y)
                            var rawAngle = atan2(dy, dx) - (.pi * 0.5)
                            let step = Double.pi / 4.0
                            let snapped = (rawAngle / step).rounded() * step
                            if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.14) || abs(rawAngle - snapped) < 0.055 {
                                rawAngle = snapped
                            }
                            let baseRect = (liveMediaTransform?.id == embedID) ? liveMediaTransform!.rect : current.rect
                            liveMediaTransform = (embedID, baseRect, rawAngle)
                        }
                        .onEnded { _ in
                            VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                            if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.3) {
                                VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
                            }
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) {
                                if let fin = liveMediaTransform, fin.id == embedID,
                                   let idx = document.mediaEmbeds.firstIndex(where: { $0.id == embedID }) {
                                    document.mediaEmbeds[idx].rotation = fin.rotation
                                }
                                mediaRotateStartAngle = nil
                                liveMediaTransform = nil
                            }
                            UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        }
                )
        }
    }

    @ViewBuilder
    func shapeOverlaysLayer(lassoShiftedShapes: Set<UUID>) -> some View {
        // A. Interactive Shapes (UUID-safe single-shape lookup: avoids ForEach($document.shapes) index bindings!)
        // Use this exact creation anchor for both freshly created and reselected unlocked non-connector shapes.
        let directShape = reselectedTransformShape
        let activeIDs: [UUID] = {
            var ids: [UUID] = []
            if let selID = selectedShapeID { ids.append(selID) }
            if let directID = directShape?.id, !ids.contains(directID) { ids.append(directID) }
            if let editID = editingShapeLabelID, !ids.contains(editID) { ids.append(editID) }
            return ids
        }()
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            if !activeIDs.isEmpty {
            ForEach(activeIDs, id: \.self) { shapeID in
                if let shape = displayDocument.shapes.first(where: { $0.id == shapeID }) {
                    let committedShape = lassoCommittedShapeOverrides[shape.id] ?? shape
                    let isReselected = (directShape?.id == shape.id)
                    let isLassoMoving = !isReselected && lassoCommittedShapeOverrides[shape.id] == nil && lassoShiftedShapes.contains(shape.id) && !shape.isLocked
                    let isSel = (selectedShapeID == shape.id) || isReselected
                    let isEditingLabel = (editingShapeLabelID == shape.id)
                    if !shape.isConnectorLike {
                        let liveOv = (liveShapeTransform?.id == shape.id) ? liveShapeTransform : nil
                        let isPureLiveMove = liveOv != nil
                            && abs((liveOv?.rect.width ?? 0) - committedShape.rect.width) < 1e-4
                            && abs((liveOv?.rect.height ?? 0) - committedShape.rect.height) < 1e-4
                            && abs((liveOv?.rotation ?? 0) - committedShape.rotation) < 1e-4
                        let baseRect = (!isPureLiveMove ? liveOv?.rect : nil) ?? committedShape.rect
                        let activeRot = liveOv?.rotation ?? committedShape.rotation
                        let gpuDelta: Vec2 = {
                            if isPureLiveMove, let ov = liveOv {
                                return Vec2(ov.rect.x - committedShape.rect.x, ov.rect.y - committedShape.rect.y)
                            }
                            if isLassoMoving { return lassoDragTranslationCanvas }
                            return .zero
                        }()
                        let tl = viewport.canvasToView(Vec2(baseRect.x, baseRect.y))
                        let w = CGFloat(baseRect.width) * viewport.zoom
                        let h = CGFloat(baseRect.height) * viewport.zoom
                        let offsetPt = CGSize(
                            width: CGFloat(gpuDelta.x) * viewport.zoom,
                            height: CGFloat(gpuDelta.y) * viewport.zoom
                        )

                        ZStack {
                            Color.white.opacity(0.001)
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 4, coordinateSpace: .named(paneRole.coordinateSpaceName))
                                        .onChanged { value in
                                            focusPane()
                                            guard let latest = document.shapes.first(where: { $0.id == shapeID }),
                                                  (activeTool == .shapes || selectedShapeID == shapeID || isReselected),
                                                  !latest.isLocked else { return }
                                            if !isReselected && selectedShapeID != shapeID { selectedShapeID = shapeID }
                                            if selectedTextBoxID != nil { selectedTextBoxID = nil }
                                            if shapeDragStartRect == nil {
                                                guard value.translation.width != 0 || value.translation.height != 0 else { return }
                                                pushUndoSnapshot()
                                                if isReselected {
                                                    lassoCommittedShapeOverrides.removeValue(forKey: shapeID)
                                                    committedLassoBoundsOverride = nil
                                                }
                                                shapeDragStartRect = latest.rect
                                            }
                                            if let base = shapeDragStartRect {
                                                var moved = RectD(
                                                    x: base.x + Double(value.translation.width / viewport.zoom),
                                                    y: base.y + Double(value.translation.height / viewport.zoom),
                                                    width: base.width,
                                                    height: base.height
                                                )
                                                if document.layoutMode != .whiteboard {
                                                    moved = clampedLiveCrossPageRect(moved)
                                                }
                                                let cur = liveShapeTransform
                                                if cur?.id != shapeID ||
                                                    abs((cur?.rect.x ?? 0) - moved.x) > 0.05 ||
                                                    abs((cur?.rect.y ?? 0) - moved.y) > 0.05 ||
                                                    abs((cur?.rotation ?? 0) - latest.rotation) > 1e-4 {
                                                    liveShapeTransform = (shapeID, moved, latest.rotation)
                                                }
                                            }
                                        }
                                        .onEnded { _ in
                                            if isReselected {
                                                finishReselectedShapeTransform(shapeID)
                                            } else {
                                                commitDirectShapeTransform(shapeID: shapeID)
                                            }
                                        }
                                )
                                .onTapGesture(count: 2) {
                                    focusPane()
                                    selectedShapeID = shapeID
                                    selectedTextBoxID = nil
                                    if shape.canHoldShapeLabelText {
                                        editingShapeLabelID = shapeID
                                    }
                                }
                                .onTapGesture {
                                    focusPane()
                                    if editingShapeLabelID != nil && editingShapeLabelID != shapeID {
                                        editingShapeLabelID = nil
                                        onSaveDocument(document)
                                    }
                                    selectedTextBoxID = nil
                                    selectedShapeID = shapeID
                                }

                            if isEditingLabel {
                                let fillContrast: ColorRGBA = {
                                    if let fill = shape.fillColor {
                                        let lum = 0.2126 * fill.r + 0.7152 * fill.g + 0.0722 * fill.b
                                        return lum > 0.52 ? .black : .white
                                    }
                                    return (isPageBackgroundDark(atPageIndex: shape.pageIndex) && settings.contentMatchesTheme) ? .white : .black
                                }()
                                RichTextBoxHostView(
                                    text: Binding(
                                        get: { document.shapes.first(where: { $0.id == shapeID })?.labelText ?? "" },
                                        set: { newVal in
                                            if let idx = document.shapes.firstIndex(where: { $0.id == shapeID }) {
                                                document.shapes[idx].labelText = newVal
                                            }
                                        }
                                    ),
                                    fontFamily: $document.defaultFontFamily,
                                    fontSize: .constant(14.0),
                                    isBold: .constant(false),
                                    isItalic: .constant(false),
                                    isUnderline: .constant(false),
                                    textAlignmentRaw: .constant(1),
                                    isRTL: .constant(false),
                                    narrowMargins: .constant(true),
                                    color: .constant(fillContrast),
                                    isEditing: true,
                                    isCentered: true,
                                    zoom: viewport.zoom,
                                    canvasWidth: max(60, baseRect.width - 12),
                                    displayTextColor: fillContrast,
                                    onCommit: {
                                        document.modifiedAt = Date()
                                        onSaveDocument(document)
                                    },
                                    onEndEditing: {
                                        if editingShapeLabelID == shapeID {
                                            editingShapeLabelID = nil
                                        }
                                        document.modifiedAt = Date()
                                        onSaveDocument(document)
                                    }
                                )
                                .frame(width: max(36, w - 16))
                                .clipped()
                            } else if isSel && shape.canHoldShapeLabelText && !shape.hasShapeLabelText {
                                Text("Add text")
                                    .font(.system(size: max(0.5, 13 * viewport.zoom)))
                                    .foregroundStyle(palette.secondaryText)
                                    .onTapGesture {
                                        editingShapeLabelID = shapeID
                                    }
                            }

                            if isSel {
                                Rectangle()
                                    .stroke(shape.isLocked ? Color.orange : palette.accentBlue, lineWidth: 1.6)
                                    .allowsHitTesting(false)

                                if shape.isLocked {
                                    Image(systemName: "lock.fill")
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(.white)
                                        .padding(5)
                                        .background(Color.orange, in: Circle())
                                        .position(x: w - 6, y: 6)
                                        .allowsHitTesting(false)
                                } else {
                                    shapeResizeHandles(shape: shape, width: w, height: h, reselected: isReselected)
                                    if editingShapeLabelID != shapeID {
                                        shapeChainDirectionalHandles(shape: shape, width: w, height: h)
                                            .allowsHitTesting(!isElementResizeDragActive && shapeDragStartRect == nil && shapeRotateStartAngle == nil)
                                    }
                                    shapeRotateKnob(
                                        shape: shape,
                                        width: w,
                                        height: h,
                                        centerScreen: CGPoint(x: tl.x + w * 0.5 + offsetPt.width, y: tl.y + h * 0.5 + offsetPt.height),
                                        reselected: isReselected
                                    )
                                }
                            }
                        }
                        .frame(width: w, height: h)
                        .rotationEffect(.radians(activeRot))
                        .offset(x: tl.x + offsetPt.width, y: tl.y + offsetPt.height)
                        .transaction { $0.disablesAnimations = true; $0.animation = nil }
                    } else {
                        arrowShapeOverlay(shape: shape, lassoShifted: isLassoMoving)
                    }
                }
            }
        }
        }
    }

    func textBoxBinding<Value>(id: UUID, keyPath: WritableKeyPath<NoteTextBox, Value>, fallback: Value) -> Binding<Value> {
        Binding(
            get: {
                document.textBoxes.first(where: { $0.id == id })?[keyPath: keyPath] ?? fallback
            },
            set: { newValue in
                guard let idx = document.textBoxes.firstIndex(where: { $0.id == id }) else { return }
                document.textBoxes[idx][keyPath: keyPath] = newValue
            }
        )
    }

    @ViewBuilder
    func textBoxOverlaysLayer(lassoShiftedBoxes: Set<UUID>, zFilterBelowInk: Bool) -> some View {
        let renderDoc = displayDocument
        let inkZ = renderDoc.inkZOrder
        let visRect = visibleElementCanvasRect
        let attachedDragBoxes = directDraggedStickerID.map { attachedTextBoxIDs(for: [$0]) } ?? []
        let boxes = renderDoc.textBoxes.filter { box in
            guard zFilterBelowInk ? (box.zOrder < inkZ) : (box.zOrder >= inkZ) else { return false }
            if editingTextBoxID == box.id || selectedTextBoxID == box.id || lassoShiftedBoxes.contains(box.id) ||
                attachedDragBoxes.contains(box.id) || liveTextBoxTransform?.id == box.id {
                return true
            }
            return visRect.intersects(box.rect.rotatedBounds(by: box.rotation))
        }
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(boxes, id: \.id) { box in
                textBoxOverlayItem(
                    box: box,
                    attachedDragBoxes: attachedDragBoxes,
                    lassoShiftedBoxes: lassoShiftedBoxes
                )
            }
        }
    }

    @ViewBuilder
    func textBoxOverlayItem(
        box: NoteTextBox,
        attachedDragBoxes: Set<UUID>,
        lassoShiftedBoxes: Set<UUID>
    ) -> some View {
        let committedBoxRect = stagedLiveDocument == nil ? committedTextBoxOverrides[box.id] : nil
        let liveBoxOv = (liveTextBoxTransform?.id == box.id) ? liveTextBoxTransform : nil
        let childBoxOv = liveChildTextBoxTransforms[box.id]
        let baseBoxRect = liveBoxOv?.rect ?? childBoxOv?.rect ?? (committedBoxRect ?? box.rect)
        let activeBoxRot = liveBoxOv?.rotation ?? childBoxOv?.rotation ?? box.rotation
        let isDirectStickerChildMoving = committedBoxRect == nil && liveBoxOv == nil && childBoxOv == nil && attachedDragBoxes.contains(box.id)
        let isLassoMoving = committedBoxRect == nil && liveBoxOv == nil && childBoxOv == nil && lassoShiftedBoxes.contains(box.id) && !box.isLocked
        let dxCanvas = isDirectStickerChildMoving ? directStickerDragDelta.x : (isLassoMoving ? lassoDragTranslationCanvas.x : 0)
        let dyCanvas = isDirectStickerChildMoving ? directStickerDragDelta.y : (isLassoMoving ? lassoDragTranslationCanvas.y : 0)
        let tl = viewport.canvasToView(Vec2(baseBoxRect.x, baseBoxRect.y))
        let canonicalW = max(48.0, CGFloat(baseBoxRect.width))
        let canonicalH = max(32.0, CGFloat(baseBoxRect.height))
        let w = canonicalW * viewport.zoom
        let h = canonicalH * viewport.zoom
        let isEditing = (editingTextBoxID == box.id)
        let isSelectedBox = (selectedTextBoxID == box.id)
        let displayCol = displayTextColor(for: box)
        let activeWordTrigger = (isEditing && pendingTextBoxWordSelect?.boxID == box.id) ? pendingTextBoxWordSelect?.trigger : nil

        ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                if box.deepLinkSource != nil {
                    let isDarkCard = isPageBackgroundDark(atPageIndex: box.pageIndex)
                    let cardFill = isDarkCard ? Color(hex: "#162033").opacity(0.95) : Color(hex: "#F4F7FC").opacity(0.97)
                    let cardStroke = isDarkCard ? Color.white.opacity(0.24) : palette.accentBadgeBackground.opacity(0.35)
                    let cardRadius = max(6.0, CGFloat(box.cornerRadius))
                    RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                        .fill(cardFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                                .stroke(cardStroke, lineWidth: 1)
                        )
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(palette.accentBadgeBackground)
                                .frame(width: 3.0)
                                .padding(.vertical, 4)
                                .padding(.leading, 2)
                        }
                        .allowsHitTesting(false)
                } else if box.cornerRadius > 0.5 {
                    RoundedRectangle(cornerRadius: CGFloat(box.cornerRadius), style: .continuous)
                        .fill(isPageBackgroundDark(atPageIndex: box.pageIndex) ? Color.white.opacity(0.06) : Color.black.opacity(0.035))
                        .overlay(
                            RoundedRectangle(cornerRadius: CGFloat(box.cornerRadius), style: .continuous)
                                .stroke(palette.cardBorder, lineWidth: 1)
                        )
                        .allowsHitTesting(false)
                }

                if isEditing {
                    RichTextBoxHostView(
                        text: textBoxBinding(id: box.id, keyPath: \.text, fallback: ""),
                        fontFamily: textBoxBinding(id: box.id, keyPath: \.fontFamily, fallback: "Inter"),
                        fontSize: textBoxBinding(id: box.id, keyPath: \.fontSize, fallback: 14.0),
                        isBold: textBoxBinding(id: box.id, keyPath: \.isBold, fallback: false),
                        isItalic: textBoxBinding(id: box.id, keyPath: \.isItalic, fallback: false),
                        isUnderline: textBoxBinding(id: box.id, keyPath: \.isUnderline, fallback: false),
                        textAlignmentRaw: textBoxBinding(id: box.id, keyPath: \.textAlignmentRaw, fallback: 0),
                        isRTL: textBoxBinding(id: box.id, keyPath: \.isRTL, fallback: false),
                        narrowMargins: textBoxBinding(id: box.id, keyPath: \.narrowMargins, fallback: true),
                        color: textBoxBinding(id: box.id, keyPath: \.color, fallback: .black),
                        isEditing: true,
                        isCentered: false,
                        zoom: 1.0,
                        canvasWidth: baseBoxRect.width,
                        displayTextColor: displayCol,
                        showInputAccessoryToolbar: false,
                        wordSelectionTrigger: activeWordTrigger,
                        listCommand: (textBoxListCommand?.boxID == box.id) ? textBoxListCommand : nil,
                        onMeasuredCanvasHeight: { measuredH in
                            guard editingTextBoxID == box.id,
                                  let idx = document.textBoxes.firstIndex(where: { $0.id == box.id }),
                                  abs(document.textBoxes[idx].rect.height - measuredH) > 4.0 else { return }
                            document.textBoxes[idx].rect.height = measuredH
                        },
                        onCommit: {
                            guard document.textBoxes.contains(where: { $0.id == box.id }) else { return }
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        },
                        onEndEditing: {
                            let closedID = box.id
                            DispatchQueue.main.async {
                                if editingTextBoxID == closedID {
                                    editingTextBoxID = nil
                                }
                                if pendingTextBoxWordSelect?.boxID == closedID {
                                    pendingTextBoxWordSelect = nil
                                }
                                // Selection and editor focus can end in either order.
                                // activeBoxIDs owns deletion once both have released the box.
                                if let idx = document.textBoxes.firstIndex(where: { $0.id == closedID }),
                                   !document.textBoxes[idx].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    scheduleOCRAndSave(pageIndex: document.textBoxes[idx].pageIndex)
                                }
                            }
                        }
                    )
                    .frame(width: canonicalW, height: canonicalH, alignment: .topLeading)
                    .allowsHitTesting(true)
                } else {
                    let swiftFont: Font = (box.fontFamily == "Inter" || box.fontFamily == "System")
                        ? .system(size: CGFloat(box.fontSize))
                        : .custom(box.fontFamily, size: CGFloat(box.fontSize))
                    let textAlign: TextAlignment = box.isRTL ? .trailing : (box.textAlignmentRaw == 1 ? .center : (box.textAlignmentRaw == 2 ? .trailing : .leading))
                    let frameAlign: Alignment = box.isRTL ? .topTrailing : (box.textAlignmentRaw == 1 ? .top : (box.textAlignmentRaw == 2 ? .topTrailing : .topLeading))
                    let pad: CGFloat = box.narrowMargins ? 2 : 6
                    Text(box.text)
                        .font(swiftFont)
                        .bold(box.isBold)
                        .italic(box.isItalic)
                        .underline(box.isUnderline)
                        .foregroundStyle(Color(rgba: displayCol))
                        .multilineTextAlignment(textAlign)
                        .environment(\.layoutDirection, box.isRTL ? .rightToLeft : .leftToRight)
                        .padding(pad)
                        .frame(width: canonicalW, height: canonicalH, alignment: frameAlign)
                        .clipped()
                        .allowsHitTesting(false)
                }

                if !isEditing {
                    Color.white.opacity(0.001)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 5, coordinateSpace: .named(SplitPaneCommandBus.rootCoordinateSpaceName))
                                .onChanged { val in
                                    focusPane()
                                    if oppositePaneFrameForRootPoint(val.location) != nil, isSelectedBox, !box.isLocked {
                                        if imageDragStartRect == nil {
                                            imageDragStartRect = box.rect
                                        }
                                        if let base = imageDragStartRect,
                                           let idx = document.textBoxes.firstIndex(where: { $0.id == box.id }) {
                                            document.textBoxes[idx].rect = base
                                        }
                                        commandBus.crossPaneDragTarget = paneRole.opposite
                                        commandBus.crossPaneDragKindLabel = "Drop to Pull Linked Text"
                                        return
                                    }
                                    if commandBus.crossPaneDragTarget == paneRole.opposite {
                                        commandBus.crossPaneDragTarget = nil
                                    }
                                    handleTextBoxDragChanged(
                                        box: box,
                                        isSelectedBox: isSelectedBox,
                                        isEditing: false,
                                        translation: val.translation
                                    )
                                }
                                .onEnded { val in
                                    if let oppFrame = oppositePaneFrameForRootPoint(val.location),
                                       commandBus.crossPaneDragTarget == paneRole.opposite {
                                        commandBus.crossPaneDragTarget = nil
                                        if let base = imageDragStartRect,
                                           let idx = document.textBoxes.firstIndex(where: { $0.id == box.id }) {
                                            document.textBoxes[idx].rect = base
                                        }
                                        imageDragStartRect = nil
                                        let localOpp = CGPoint(x: val.location.x - oppFrame.minX, y: val.location.y - oppFrame.minY)
                                        let dropCanvasPt = commandBus.state(for: paneRole.opposite).viewport.viewToCanvas(localOpp)
                                        pullExcerptToOppositePane(
                                            kind: .extractedText,
                                            explicitRect: box.rect,
                                            explicitPageIndex: box.pageIndex,
                                            explicitText: box.text,
                                            explicitDropPoint: dropCanvasPt
                                        )
                                        return
                                    }
                                    if commandBus.crossPaneDragTarget == paneRole.opposite {
                                        commandBus.crossPaneDragTarget = nil
                                    }
                                    handleTextBoxDragEnded(boxID: box.id)
                                }
                        )
                        .simultaneousGesture(
                            SpatialTapGesture(count: 2, coordinateSpace: .local)
                                .onEnded { val in
                                    focusPane()
                                    if activeTool == .textBox || isSelectedBox {
                                        let localCanvasPt = CGPoint(
                                            x: max(0, min(canonicalW, val.location.x)),
                                            y: max(0, min(canonicalH, val.location.y))
                                        )
                                        pendingTextBoxWordSelect = (box.id, RichTextWordSelectionTrigger(localPoint: localCanvasPt))
                                        selectedShapeID = nil
                                        selectedTextBoxID = box.id
                                        editingTextBoxID = box.id
                                    }
                                }
                        )
                        .onTapGesture {
                            if activeTool == .textBox {
                                selectedShapeID = nil
                                if isSelectedBox {
                                    editingTextBoxID = box.id
                                } else {
                                    selectedTextBoxID = box.id
                                }
                            }
                        }
                }
            }
            .frame(width: canonicalW, height: canonicalH, alignment: .topLeading)
            .scaleEffect(viewport.zoom, anchor: .topLeading)

            if isSelectedBox && !isEditing {
                RoundedRectangle(cornerRadius: max(4, CGFloat(box.cornerRadius) * viewport.zoom), style: .continuous)
                    .stroke(box.isLocked ? Color.orange : palette.accentBlue, style: StrokeStyle(lineWidth: 1.5, dash: [5, 3]))
                    .allowsHitTesting(false)

                if box.isLocked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(Color.orange, in: Circle())
                        .position(x: w - 6, y: 6)
                        .allowsHitTesting(false)
                } else {
                    Circle()
                        .fill(Color.white)
                        .overlay(Circle().stroke(palette.accentBlue, lineWidth: 2))
                        .frame(width: 14, height: 14)
                        .frame(width: 40, height: 40)
                        .contentShape(Rectangle())
                        .highPriorityGesture(
                            DragGesture(minimumDistance: 2, coordinateSpace: .named(paneRole.coordinateSpaceName))
                                .updating($isElementResizeDragActive) { _, state, _ in
                                    state = true
                                }
                                .onChanged { val in
                                    focusPane()
                                    VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                                    handleTextBoxWidthDragChanged(box: box, translationWidth: val.translation.width)
                                }
                                .onEnded { _ in
                                    VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                                    var tx = Transaction()
                                    tx.disablesAnimations = true
                                    withTransaction(tx) {
                                        textBoxWidthDragStart = nil
                                        UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
                                        if let fin = liveTextBoxTransform, fin.id == box.id,
                                           let idx = document.textBoxes.firstIndex(where: { $0.id == box.id }) {
                                            committedTextBoxOverrides[box.id] = fin.rect
                                            document.textBoxes[idx].rect = fin.rect
                                            liveTextBoxTransform = nil
                                        }
                                        document.modifiedAt = Date()
                                    }
                                    onSaveDocument(document)
                                }
                        )
                        .position(x: w, y: h * 0.5)
                }
            }
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .rotationEffect(.radians(activeBoxRot))
        .allowsHitTesting(isEditing || isSelectedBox)
        .offset(x: tl.x + CGFloat(dxCanvas) * viewport.zoom, y: tl.y + CGFloat(dyCanvas) * viewport.zoom)
        .transaction { $0.animation = nil }
        .zIndex(box.zOrder)
    }

    func handleTextBoxWidthDragChanged(box: NoteTextBox, translationWidth: CGFloat) {
        if textBoxWidthDragStart == nil {
            pushUndoSnapshot()
            textBoxWidthDragStart = (box.id, box.rect.width)
        }
        guard let start = textBoxWidthDragStart,
              start.id == box.id,
              let current = document.textBoxes.first(where: { $0.id == box.id }) else { return }
        let dx = Double(translationWidth) / Double(viewport.zoom)
        var nextRect = current.rect
        nextRect.width = max(90.0, start.width + dx)
        liveTextBoxTransform = (box.id, nextRect, current.rotation)
    }

    func handleTextBoxDragChanged(
        box: NoteTextBox,
        isSelectedBox: Bool,
        isEditing: Bool,
        translation: CGSize
    ) {
        guard isSelectedBox, !isEditing, !box.isLocked else { return }
        if imageDragStartRect == nil {
            pushUndoSnapshot()
            imageDragStartRect = document.textBoxes.first(where: { $0.id == box.id })?.rect ?? box.rect
        }
        guard let base = imageDragStartRect,
              let current = document.textBoxes.first(where: { $0.id == box.id }) else { return }
        let zoom = Double(viewport.zoom)
        let dx = Double(translation.width) / zoom
        let dy = Double(translation.height) / zoom
        let candidate = RectD(x: base.x + dx, y: base.y + dy, width: base.width, height: base.height)
        let bounded = clampedLiveCrossPageRect(candidate)
        liveTextBoxTransform = (box.id, bounded, current.rotation)
    }

    func handleTextBoxDragEnded(boxID: UUID) {
        guard imageDragStartRect != nil else { return }
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            if let idx = document.textBoxes.firstIndex(where: { $0.id == boxID }) {
                let rawRect = (liveTextBoxTransform?.id == boxID) ? liveTextBoxTransform!.rect : document.textBoxes[idx].rect
                let snapped = clampedEmbedRect(rawRect)
                committedTextBoxOverrides[boxID] = snapped.rect
                document.textBoxes[idx].rect = snapped.rect
                document.textBoxes[idx].pageIndex = snapped.pageIndex
                StickerMiniCanvasAttachmentHelper.attachTextBoxIfEligible(
                    &document.textBoxes[idx],
                    in: document.stickers,
                    inkZOrder: document.inkZOrder,
                    layoutMode: document.layoutMode
                )
            }
            imageDragStartRect = nil
            liveTextBoxTransform = nil
        }
        UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
        let movedBoxMaxY = document.textBoxes.first(where: { $0.id == boxID })?.rect.maxY
        finalizeAutoPagesAfterMove(touchedMaxY: movedBoxMaxY)
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    @ViewBuilder
    var liveLassoDrawingOverlay: some View {
        if liveLassoDrawingPolygon.count >= 2 {
            Canvas { context, _ in
                var path = Path()
                path.move(to: viewport.canvasToView(liveLassoDrawingPolygon[0]))
                for pt in liveLassoDrawingPolygon.dropFirst() {
                    path.addLine(to: viewport.canvasToView(pt))
                }
                if liveLassoDrawingClosed {
                    path.closeSubpath()
                }
                context.fill(path, with: .color(palette.accentBlue.opacity(0.08)))
                context.stroke(
                    path,
                    with: .color(palette.accentBlue),
                    style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: [6, 4])
                )
            }
            .allowsHitTesting(false)
        }
    }

    /// Direct-drag on the selection body is enabled only for the Lasso tool. Every other tool (ink,
    /// shape/tape creation, eraser, laser pointer, ruler, pan, text-box placement) must receive the
    /// drag itself, so its gesture is never intercepted; the `[Move]` handle remains the drag
    /// affordance there. Tap-to-select itself still works under every tool via the canvas tap recognizer.
    private var activeBoxIDs: Set<UUID> {
        Set(lassoSelectedTextBoxIDs + [selectedTextBoxID, editingTextBoxID].compactMap { $0 })
    }

    var allowsDirectLassoSelectionDrag: Bool {
        guard activeTool != .pan && activeTool != .insertSpace else { return false }
        // While a text box / shape label is being edited, touches must reach the editor instead.
        return editingTextBoxID == nil && editingShapeLabelID == nil
    }

    /// Shared drag gesture for moving the current lasso selection, used by both the `[Move]` grab
    /// handle and direct finger/Pencil drags anywhere inside the selection bounding rect.
    var lassoSelectionMoveGesture: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .named(SplitPaneCommandBus.rootCoordinateSpaceName))
            .onChanged { val in
                focusPane()
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            if oppositePaneFrameForRootPoint(val.location) != nil {
                lassoDragTranslationCanvas = .zero
                commandBus.crossPaneDragTarget = paneRole.opposite
                commandBus.crossPaneDragKindLabel = "Drop to Pull Linked Excerpt"
                return
            }
            if commandBus.crossPaneDragTarget == paneRole.opposite {
                commandBus.crossPaneDragTarget = nil
            }
            lassoDragTranslationCanvas = clampedLassoDragTranslation(Vec2(
                Double(val.translation.width / viewport.zoom),
                Double(val.translation.height / viewport.zoom)
            ))
        }
            }
            .onEnded { val in
                if let oppFrame = oppositePaneFrameForRootPoint(val.location),
                   commandBus.crossPaneDragTarget == paneRole.opposite {
                    commandBus.crossPaneDragTarget = nil
                    lassoDragTranslationCanvas = .zero
                    let localOpp = CGPoint(x: val.location.x - oppFrame.minX, y: val.location.y - oppFrame.minY)
                    let dropCanvasPt = commandBus.state(for: paneRole.opposite).viewport.viewToCanvas(localOpp)
                    pullExcerptToOppositePane(
                        kind: .visualSnapshot,
                        explicitDropPoint: dropCanvasPt
                    )
                    return
                }
                if commandBus.crossPaneDragTarget == paneRole.opposite {
                    commandBus.crossPaneDragTarget = nil
                }
                commitLassoTranslation()
            }
    }

    var lassoOrientedDisplayBox: (rect: RectD, angle: Double)? {
        guard hasLassoSelection else { return nil }
        if lassoResizeSnapshot != nil, let base = lassoResizeStartRect {
            return (lassoResizeLiveRect ?? base, lassoResizeBaseAngle)
        }
        if lassoRotateSnapshot != nil, let baseBox = lassoRotateBaseBoxRect {
            let shifted = RectD(
                x: baseBox.x + lassoDragTranslationCanvas.x,
                y: baseBox.y + lassoDragTranslationCanvas.y,
                width: baseBox.width,
                height: baseBox.height
            )
            return (shifted, lassoRotateBaseBoxAngle + lassoRotateLiveDelta)
        }
        // Keep the oriented coordinate system throughout a corner drag. Falling
        // back to an axis-aligned box mid-gesture changes the resize algorithm.
        if let single = singleSelectedElement {
            let renderDoc = displayDocument
            let dx = lassoDragTranslationCanvas.x
            let dy = lassoDragTranslationCanvas.y
            switch single.kind {
            case .shape:
                if let sh = lassoCommittedShapeOverrides[single.id] ?? renderDoc.shapes.first(where: { $0.id == single.id }),
                   !sh.isConnectorLike {
                    let base = (liveShapeTransform?.id == sh.id) ? liveShapeTransform!.rect : sh.rect
                    let rot = (liveShapeTransform?.id == sh.id) ? liveShapeTransform!.rotation : sh.rotation
                    return (RectD(x: base.x + dx, y: base.y + dy, width: base.width, height: base.height), rot)
                }
            case .textBox:
                if let box = renderDoc.textBoxes.first(where: { $0.id == single.id }) {
                    let ov = (liveTextBoxTransform?.id == box.id) ? liveTextBoxTransform : nil
                    let childOv = liveChildTextBoxTransforms[box.id]
                    let r = ov?.rect ?? childOv?.rect ?? (committedTextBoxOverrides[box.id] ?? box.rect)
                    let rot = ov?.rotation ?? childOv?.rotation ?? box.rotation
                    let boxDx = (ov == nil && childOv == nil && committedTextBoxOverrides[box.id] == nil) ? dx : 0
                    let boxDy = (ov == nil && childOv == nil && committedTextBoxOverrides[box.id] == nil) ? dy : 0
                    return (RectD(x: r.x + boxDx, y: r.y + boxDy, width: r.width, height: r.height), rot)
                }
            case .image:
                if let img = renderDoc.images.first(where: { $0.id == single.id }) {
                    let ov = (liveImageTransform?.id == img.id) ? liveImageTransform : nil
                    let committed = committedImageOverrides[img.id]
                    let r = ov?.rect ?? (committed ?? img.rect)
                    let rot = ov?.rotation ?? img.rotation
                    let imgDx = (ov == nil && committed == nil) ? dx : 0
                    let imgDy = (ov == nil && committed == nil) ? dy : 0
                    return (RectD(x: r.x + imgDx, y: r.y + imgDy, width: r.width, height: r.height), rot)
                }
            case .table:
                if let tbl = renderDoc.tables.first(where: { $0.id == single.id }) {
                    let committed = committedTableOverrides[tbl.id]
                    let r = committed ?? tbl.rect
                    let tblDx = committed == nil ? dx : 0
                    let tblDy = committed == nil ? dy : 0
                    return (RectD(x: r.x + tblDx, y: r.y + tblDy, width: r.width, height: r.height), tbl.rotation)
                }
            case .pdfPage:
                if renderDoc.layoutMode == .whiteboard,
                   let pg = renderDoc.pages.first(where: { $0.id == single.id && $0.pdfAssetFilename != nil }) {
                    let ov = (liveWhiteboardPDFRect?.id == pg.id) ? liveWhiteboardPDFRect : nil
                    let r = ov?.rect ?? (committedWhiteboardPDFOverrides[pg.id] ?? whiteboardPDFRect(for: pg))
                    let rot = ov?.rotation ?? pg.rotation
                    return (RectD(x: r.x + dx, y: r.y + dy, width: r.width, height: r.height), rot)
                }
            default:
                break
            }
        }
        if let pose = lassoSelectionPose, pose.selection == currentLassoSelectionSets {
            let dx = lassoDragTranslationCanvas.x
            let dy = lassoDragTranslationCanvas.y
            return (RectD(x: pose.rect.x + dx, y: pose.rect.y + dy, width: pose.rect.width, height: pose.rect.height), pose.angle)
        }
        guard let sRect = shiftedLassoRect else { return nil }
        return (sRect, 0.0)
    }

    private var reselectedTransformShape: ShapeObject? {
        guard lassoPDFRegion == nil, selectedShapeID == nil, editingShapeLabelID == nil,
              let single = singleSelectedElement, case .shape = single.kind,
              let shape = displayDocument.shapes.first(where: { $0.id == single.id }),
              !shape.isLocked, !shape.isConnectorLike else { return nil }
        return shape
    }

    @ViewBuilder
    var lassoSelectionOverlay: some View {
        // C. Lasso Visual Selection Outline (snug rectangular bounding/transform box around selected elements).
        // A lone unlocked non-connector shape uses the exact creation anchor inside `shapeOverlaysLayer`.
        // A lone paper/sticker or media embed already draws its own box; the inline
        // article/video must also stay touch-interactive, so the generic lasso rectangle
        // (and its transparent drag layer) is suppressed for those cases.
        if reselectedTransformShape == nil,
           let displayBox = lassoOrientedDisplayBox,
           !lassoSelectionIsSingleSticker,
           !lassoSelectionIsSingleMediaEmbed,
           !lassoSelectionIsSingleConnector, selectedNativeConnector == nil {
            let excerptOnly = lassoPDFRegion != nil && currentLassoSelectionSets.isEmpty
            let boxRect = displayBox.rect
            let boxAngle = displayBox.angle
            let tl = viewport.canvasToView(Vec2(boxRect.x, boxRect.y))
            // Keep the pivot on the actual shape even when zoomed far out.
            let w = CGFloat(boxRect.width) * viewport.zoom
            let h = CGFloat(boxRect.height) * viewport.zoom
            let liveCenterScreen = CGPoint(x: tl.x + w * 0.5, y: tl.y + h * 0.5)
            let isSinglePDF = document.layoutMode == .whiteboard
                && currentLassoSelectionSets.count == 1
                && currentLassoSelectionSets.whiteboardPDFPages.count == 1

            ZStack(alignment: .topLeading) {
                Color.clear.allowsHitTesting(false)

                if excerptOnly {
                    // Draw the dashed selection outline inside a stationary full-screen Canvas
                    // (identical to `PaperCanvasUnderlayView` & `liveLassoDrawingOverlay`), so
                    // releasing a drag can never split a frame transform from SwiftUI layout.
                    Canvas { ctx, _ in
                        let localRect = CGRect(x: -w * 0.5, y: -h * 0.5, width: w, height: h)
                        let boxPath = Path(roundedRect: localRect, cornerRadius: 6, style: .continuous)
                        ctx.translateBy(x: liveCenterScreen.x, y: liveCenterScreen.y)
                        if abs(boxAngle) > 1e-4 {
                            ctx.rotate(by: .radians(boxAngle))
                        }
                        if lassoSelectionPolygon.count >= 3 {
                            let contour = Path(CanvasInkGeometry.line(lassoSelectionPolygon, closed: true).normalized(using: .evenOdd))
                                .applying(CGAffineTransform(a: viewport.zoom, b: 0, c: 0, d: viewport.zoom,
                                    tx: viewport.offset.x - liveCenterScreen.x,
                                    ty: viewport.offset.y - liveCenterScreen.y))
                            ctx.clip(to: Path(localRect))
                            ctx.fill(contour, with: .color(palette.accentBlue.opacity(0.12)), style: FillStyle(eoFill: true))
                            ctx.stroke(contour, with: .color(palette.accentBlue), lineWidth: 2)
                        } else {
                            ctx.fill(boxPath, with: .color(palette.accentBlue.opacity(0.06)))
                        }
                        ctx.stroke(
                            boxPath,
                            with: .color(palette.accentBlue),
                            style: StrokeStyle(lineWidth: 2, dash: [6, 4])
                        )
                    }
                    .allowsHitTesting(false)
                    .transaction { $0.animation = nil }
                }

                ZStack(alignment: .topLeading) {
                // Direct finger/Pencil drag anywhere inside the selection moves the whole selection, so the
                // user no longer has to grab the tiny [Move] handle. A plain tap is forwarded to the normal
                // tap-to-select path (Key Object locking, re-selection, …). Corner handles sit above this.
                if !excerptOnly && allowsDirectLassoSelectionDrag && activeTool == .lasso {
                    Color.clear
                        .contentShape(Rectangle())
                        .frame(width: w, height: h)
                        .onTapGesture(count: 2, coordinateSpace: .named(paneRole.coordinateSpaceName)) { point in
                            focusPane()
                            handleFingerDoubleTapOnCanvas(at: viewport.viewToCanvas(point))
                        }
                        .onTapGesture(coordinateSpace: .named(paneRole.coordinateSpaceName)) { point in
                            focusPane()
                            if !isKeyObjectAlignmentMode, let node = selectedNativeSnap(measured: true) {
                                pushUndoSnapshot()
                                promoteNativeSnap(node)
                                clearLassoSelection()
                                selectedShapeID = node.id
                                editingShapeLabelID = node.id
                                document.modifiedAt = Date()
                                onSaveDocument(document)
                            } else if currentLassoSelectionSets.count == 1, let id = lassoSelectedShapeIDs.first,
                               let shape = document.shapes.first(where: { $0.id == id }),
                               shape.canHoldShapeLabelText, !isKeyObjectAlignmentMode {
                                selectedTextBoxID = nil
                                editingShapeLabelID = id
                            } else {
                                handleFingerSingleTapOnCanvas(at: viewport.viewToCanvas(point))
                            }
                        }
                        .simultaneousGesture(
                            LongPressGesture(minimumDuration: 0.48, maximumDistance: 14)
                                .onEnded { _ in
                                    guard isSinglePDF, !VeritasFingerModifierTracker.shared.isShiftHeld else { return }
                                    focusPane()
                                    longPressCanvasMenuPoint = Vec2(
                                        displayBox.rect.midX,
                                        max(displayBox.rect.y + 32, displayBox.rect.midY - min(displayBox.rect.height * 0.2, 60))
                                    )
                                }
                        )
                        .gesture(lassoSelectionMoveGesture)
                }

                // Direct dragging already covers the selection. Reserve the
                // external handle for tools that cannot drag inside the box.
                if !allowsDirectLassoSelectionDrag && activeTool != .pan {
                    Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(palette.accentBadgeForeground)
                        .frame(width: 30, height: 30)
                        .background(palette.accentBadgeBackground, in: Circle())
                        .contentShape(Circle())
                        .gesture(lassoSelectionMoveGesture)
                        .position(x: w * 0.5, y: -38)
                }

                // One pose drives the outline, all eight grips and knob, matching
                // the shape creation anchor. Keep lasso taps and moves underneath.
                if !excerptOnly {
                    if selectedNativeSnap() != nil, editingShapeLabelID == nil {
                        Text("Add text")
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .position(x: w / 2, y: h / 2)
                            .allowsHitTesting(false)
                    }
                    Rectangle()
                        .stroke(palette.accentBlue, lineWidth: 1.6)
                        .frame(width: w, height: h)
                        .allowsHitTesting(false)
                    ForEach(Self.resizeSpecs.indices, id: \.self) { index in
                        lassoResizeHandle(index: index, w: w, h: h, boxAngle: boxAngle)
                    }
                    lassoGroupRotateHandle(w: w, h: h, centerScreen: liveCenterScreen)
                }
            }
            // Keep the gesture's layout space stationary while grips move.
            .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
            .transformEffect(CGAffineTransform(translationX: liveCenterScreen.x, y: liveCenterScreen.y)
                .rotated(by: CGFloat(boxAngle))
                .translatedBy(x: -w / 2, y: -h / 2))
            .transaction { $0.disablesAnimations = true; $0.animation = nil }

            if isKeyObjectAlignmentMode, let sRect = shiftedLassoRect {
                let selSets = currentLassoSelectionSets
                if selSets.count >= 2 {
                    let sTL = viewport.canvasToView(Vec2(sRect.x, sRect.y))
                    let sW = max(14, CGFloat(sRect.width) * viewport.zoom)
                    keyObjectSelectionOverlay(
                        selection: selSets,
                        lassoTopLeft: sTL,
                        lassoWidth: sW,
                        selectionRect: sRect
                    )
                }
            }
            }
            .frame(width: containerSize.width, height: containerSize.height, alignment: .topLeading)
            .transaction { $0.disablesAnimations = true; $0.animation = nil }
        }
    }

    @ViewBuilder
    func keyObjectSelectionOverlay(
        selection: CanvasSelectionSets,
        lassoTopLeft tl: CGPoint,
        lassoWidth w: CGFloat,
        selectionRect: RectD
    ) -> some View {
        let elementsByAreaDesc = CanvasSelectionTransforms
            .selectedElementRects(of: document, selection: selection)
            .sorted { ($0.rect.width * $0.rect.height) > ($1.rect.width * $1.rect.height) }

        // Transparent tap targets over each selected object (smaller nested items sit above larger containers).
        ForEach(elementsByAreaDesc, id: \.id) { item in
            let shifted = RectD(
                x: item.rect.x + lassoDragTranslationCanvas.x,
                y: item.rect.y + lassoDragTranslationCanvas.y,
                width: item.rect.width,
                height: item.rect.height
            )
            let itemTL = viewport.canvasToView(Vec2(shifted.x, shifted.y))
            let itemW = max(24, CGFloat(shifted.width) * viewport.zoom)
            let itemH = max(24, CGFloat(shifted.height) * viewport.zoom)
            Color.white.opacity(0.001)
                .frame(width: itemW, height: itemH)
                .contentShape(Rectangle())
                .position(x: itemTL.x + itemW * 0.5, y: itemTL.y + itemH * 0.5)
                .onTapGesture {
                    focusPane()
                    alignmentKeyObjectID = item.id
                    onShowToast("Key Object locked — choose an Align option")
                }
        }

        if let keyID = alignmentKeyObjectID,
           let rawKeyRect = CanvasSelectionTransforms.rectForSelectedElement(id: keyID, in: document, selection: selection) {
            let kTL = viewport.canvasToView(Vec2(rawKeyRect.x + lassoDragTranslationCanvas.x, rawKeyRect.y + lassoDragTranslationCanvas.y))
            let kW = max(18, CGFloat(rawKeyRect.width) * viewport.zoom)
            let kH = max(18, CGFloat(rawKeyRect.height) * viewport.zoom)

            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(Color.orange.opacity(0.09))
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.white.opacity(0.9), lineWidth: 5)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .stroke(Color.orange, lineWidth: 3)
                )
                .frame(width: kW, height: kH)
                .allowsHitTesting(false)
                .position(x: kTL.x + kW * 0.5, y: kTL.y + kH * 0.5)

            HStack(spacing: 3) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 9, weight: .bold))
                Text("Key")
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Color.orange, in: Capsule())
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            .allowsHitTesting(false)
            .position(x: kTL.x + kW * 0.5, y: max(18, kTL.y - 14))
        } else {
            Text("Tap any selected object to lock as Key Object")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.orange, in: Capsule())
                .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
                .allowsHitTesting(false)
                .position(x: tl.x + w * 0.5, y: max(20, tl.y - 36))
        }
    }

    static let resizeSpecs: [(CGFloat, CGFloat, Bool, Bool, Bool, Bool)] = [
        // (nx, ny, movesMinX, movesMinY, movesMaxX, movesMaxY)
        (0, 0, true, true, false, false),
        (0.5, 0, false, true, false, false),
        (1, 0, false, true, true, false),
        (0, 0.5, true, false, false, false),
        (1, 0.5, false, false, true, false),
        (0, 1, true, false, false, true),
        (0.5, 1, false, false, false, true),
        (1, 1, false, false, true, true)
    ]

    var resizeGrip: some View {
        ZStack {
            Color.clear
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
            Circle()
                .fill(Color.white)
                .overlay(Circle().stroke(palette.accentBlue, lineWidth: 2))
                .frame(width: 14, height: 14)
                .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
        }
    }

    private func lassoResizeHandle(index: Int, w: CGFloat, h: CGFloat, boxAngle: Double) -> some View {
        let item = Self.resizeSpecs[index]
        let spec = (item.0, item.1)
        return resizeGrip
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(paneRole.coordinateSpaceName))
                    .updating($isElementResizeDragActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { val in
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            startOrContinueLassoResize(corner: spec, translation: val.translation, boxAngle: boxAngle)
                        }
                    }
                    .onEnded { _ in
                        finishLassoResize()
                    }
            )
            .position(x: spec.0 * w, y: spec.1 * h)
    }

    // Never stage a complete document for a single shape. The same live
    // geometry drives the selection box, connected arrows and the ink layer.
    private func isolatedLassoShape(_ snapshot: CanvasSelectionTransforms.ScaleSnapshot) -> ShapeObject? {
        guard snapshot.shapes.count == 1, let shape = snapshot.shapes.first,
              !shape.isLocked, !shape.isConnectorLike,
              currentLassoSelectionSets.count == 1, lassoSelectedShapeIDs.contains(shape.id)
        else { return nil }
        return shape
    }

    @discardableResult
    private func finishLassoGeometry(_ snapshot: CanvasSelectionTransforms.ScaleSnapshot?) -> VeritasDocument? {
        if let snapshot, !snapshot.strokes.isEmpty {
            var ink = CanvasSelectionTransforms.ScaleSnapshot()
            ink.strokes = snapshot.strokes
            var updated = stagedLiveDocument ?? document
            if let pivot = lassoRotatePivot, lassoRotateSnapshot != nil {
                CanvasSelectionTransforms.applyRotation(ink, radians: lassoRotateLiveDelta, pivot: pivot,
                    into: &updated, pageIndexForPoint: { pageIndex(at: $0) })
            } else if let base = lassoResizeStartRect, let rect = lassoResizeLiveRect,
                      let matrix = liveInkAffine, base.width > 0, base.height > 0 {
                if abs(lassoResizeBaseAngle) > 1e-4 {
                    func map(_ p: Vec2) -> Vec2 {
                        let q = CGPoint(x: p.x, y: p.y).applying(matrix)
                        return Vec2(Double(q.x), Double(q.y))
                    }
                    let ids = Set(ink.strokes.map(\.id))
                    for i in updated.strokes.indices where ids.contains(updated.strokes[i].id) {
                        for j in updated.strokes[i].segments.indices {
                            updated.strokes[i].segments[j].p0 = map(updated.strokes[i].segments[j].p0)
                            updated.strokes[i].segments[j].cp1 = map(updated.strokes[i].segments[j].cp1)
                            updated.strokes[i].segments[j].cp2 = map(updated.strokes[i].segments[j].cp2)
                            updated.strokes[i].segments[j].p1 = map(updated.strokes[i].segments[j].p1)
                        }
                        updated.strokes[i].recomputeBounds()
                        let b = updated.strokes[i].bounds
                        updated.strokes[i].pageIndex = pageIndex(at: Vec2(b.midX, b.midY))
                    }
                } else if let grip = lassoResizeCorner {
                    let anchor = Vec2(base.x + (1 - Double(grip.0)) * base.width,
                                      base.y + (1 - Double(grip.1)) * base.height)
                    CanvasSelectionTransforms.applyScale(ink, scaleX: rect.width / base.width, scaleY: rect.height / base.height,
                        anchor: anchor, into: &updated, pageIndexForPoint: { pageIndex(at: $0) })
                } else { return nil }
                let snaps = Dictionary(ink.strokes.filter { $0.nativeInk?.snapID != nil }
                    .map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                if !snaps.isEmpty {
                    for i in updated.strokes.indices {
                        guard let original = snaps[updated.strokes[i].id],
                              let payload = CanvasInkGeometry.resizedSnap(original, segments: updated.strokes[i].segments,
                                                                          by: matrix) else { continue }
                        updated.strokes[i].nativeInk = payload
                    }
                }
            } else { return nil }
            UniversalConnectorHelper.syncAttachedArrows(in: &updated, pageIndexForPoint: { pageIndex(at: $0) })
            updated.modifiedAt = Date()
            document = updated
            stagedLiveDocument = nil
            return updated
        }
        if var staged = stagedLiveDocument {
            staged.modifiedAt = Date()
            document = staged
            stagedLiveDocument = nil
            return staged
        }
        guard let live = liveShapeTransform,
              snapshot?.shapes.first?.id == live.id else { return nil }
        defer { liveShapeTransform = nil }
        var updated = document
        guard let index = updated.shapes.firstIndex(where: { $0.id == live.id }),
              !updated.shapes[index].isLocked else { return nil }
        var shape = updated.shapes[index]
        // Use the current masks, never a cached pre-erase shape.
        shape.erasedPaths = PaperCanvasUnderlayView.transformErasedPaths(
            shape.erasedPaths, fromRect: shape.rect, fromRotation: shape.rotation,
            toRect: live.rect, toRotation: live.rotation)
        shape.rect = live.rect
        shape.rotation = live.rotation
        shape.pageIndex = pageIndex(at: Vec2(live.rect.midX, live.rect.midY))
        updated.shapes[index] = shape
        UniversalConnectorHelper.syncAttachedArrows(in: &updated, pageIndexForPoint: { pageIndex(at: $0) })
        updated.modifiedAt = Date()
        lassoCommittedShapeOverrides[shape.id] = shape
        document = updated
        return updated
    }

    // A midpoint keeps its perpendicular dimension unchanged. Shift grows
    // that dimension symmetrically about the stationary edge midpoint.
    func resizedSelection(_ base: RectD, grip: (CGFloat, CGFloat), dx: Double, dy: Double,
                                  angle: Double, clampPage: Bool = false, lockAspect: Bool = false,
                                  minimum: CGSize? = nil) -> RectD {
        let x = Double(grip.0), y = Double(grip.1)
        let minW = minimum.map { Double($0.width) } ?? min(base.width, min(24, max(8, base.width / 2)))
        let minH = minimum.map { Double($0.height) } ?? min(base.height, min(24, max(8, base.height / 2)))
        var w = max(minW, base.width + (2*x - 1)*dx)
        var h = max(minH, base.height + (2*y - 1)*dy)
        let shift = lockAspect || VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.14)
        if shift, base.width > 0, base.height > 0 {
            let useX = y == 0.5 || (x != 0.5 && abs(dx) >= abs(dy))
            let factor = max(useX ? w/base.width : h/base.height, minW/base.width, minH/base.height)
            w = base.width * factor
            h = base.height * factor
        }
        if clampPage, document.layoutMode != .whiteboard, !document.pages.isEmpty {
            let page = pageColumnBounds(forPageIndex: pageIndex(at: Vec2(base.midX, base.midY)))
            func limit(_ t: Double, _ lo: Double, _ hi: Double, _ start: Double, _ end: Double) -> Double {
                if t == 0 { return hi - start - 8 }
                if t == 1 { return end - lo - 8 }
                return min(lo + hi - 2*start, 2*end - lo - hi) - 16
            }
            let maxW = max(minW, limit(x, base.x, base.maxX, page.x, page.maxX))
            let maxH = max(minH, limit(y, base.y, base.maxY, page.y, page.maxY))
            if shift {
                let factor = min(1, maxW/max(w, 0.0001), maxH/max(h, 0.0001))
                w = max(minW, w * factor)
                h = max(minH, h * factor)
            } else {
                if x != 0.5 { w = min(w, maxW) }
                if y != 0.5 { h = min(h, maxH) }
            }
        }
        let u = (x - 0.5)*(w - base.width), v = (y - 0.5)*(h - base.height)
        return RectD(x: base.midX + u*cos(angle) - v*sin(angle) - w/2,
                     y: base.midY + u*sin(angle) + v*cos(angle) - h/2, width: w, height: h)
    }

    func startOrContinueLassoResize(
        corner spec: (CGFloat, CGFloat),
        translation: CGSize,
        boxAngle: Double = 0.0
    ) {
        VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
        if lassoResizeStartRect == nil {
            focusPane()
            // Ignore the zero-translation first tick so a bare tap on a handle
            // never pushes an undo entry.
            guard translation.width != 0 || translation.height != 0 else { return }
            let selection = currentLassoSelectionSets
            guard !selection.isEmpty else { return }
            let snapshot = CanvasSelectionTransforms.captureScaleSnapshot(of: document, selection: selection)
            guard !snapshot.isEmpty else { return }
            pushUndoSnapshot()
            if let shape = isolatedLassoShape(snapshot) {
                lassoCommittedShapeOverrides.removeValue(forKey: shape.id)
            }
            committedLassoBoundsOverride = nil
            let orientedBase = lassoOrientedDisplayBox
            lassoResizeStartRect = orientedBase?.rect ?? lassoSelectionRect
            lassoResizeBaseAngle = boxAngle
            lassoResizeBasePolygon = lassoSelectionPolygon
            lassoResizeSnapshot = snapshot
            lassoResizeCorner = spec
        }
        guard let base = lassoResizeStartRect,
              let snapshot = lassoResizeSnapshot,
              let corner = lassoResizeCorner else { return }

        let worldDx = Double(translation.width / viewport.zoom)
        let worldDy = Double(translation.height / viewport.zoom)
        let isSingleRotatedStroke = snapshot.strokes.count == 1 &&
            snapshot.shapes.isEmpty && snapshot.textBoxes.isEmpty &&
            snapshot.images.isEmpty && snapshot.stickers.isEmpty &&
            snapshot.mediaEmbeds.isEmpty && snapshot.tapes.isEmpty &&
            snapshot.tables.isEmpty && snapshot.pages.isEmpty &&
            snapshot.mindMaps.isEmpty && snapshot.pins.isEmpty
        let isSingleRotatedElement = abs(boxAngle) > 1e-4 && (
            isSingleRotatedStroke || (
                snapshot.shapes.count + snapshot.textBoxes.count + snapshot.images.count + snapshot.tables.count + snapshot.pages.count == 1 &&
                snapshot.strokes.isEmpty && snapshot.stickers.isEmpty && snapshot.mediaEmbeds.isEmpty &&
                snapshot.tapes.isEmpty && snapshot.mindMaps.isEmpty && snapshot.pins.isEmpty
            )
        )

        if isSingleRotatedElement {
            let cosNeg = cos(-boxAngle), sinNeg = sin(-boxAngle)
            let dx = worldDx * cosNeg - worldDy * sinNeg
            let dy = worldDx * sinNeg + worldDy * cosNeg
            var nextRect = resizedSelection(base, grip: corner, dx: dx, dy: dy, angle: boxAngle)
            if document.layoutMode != .whiteboard {
                nextRect = clampedShapeRect(nextRect, within: pageColumnBounds(forPageIndex: pageIndex(at: Vec2(base.midX, base.midY))))
            }
            lassoResizeLiveRect = nextRect
            if isSingleRotatedStroke {
                lassoSelectionPolygon.removeAll()
                return
            }
            if let shape = isolatedLassoShape(snapshot) {
                liveShapeTransform = (shape.id, nextRect, shape.rotation)
                lassoSelectionRect = nextRect.rotatedBounds(by: shape.rotation)
                lassoSelectionPolygon.removeAll()
                return
            }
            var doc = stagedLiveDocument ?? document
            if let sh = snapshot.shapes.first, let idx = doc.shapes.firstIndex(where: { $0.id == sh.id }) {
                var updated = sh
                if !sh.erasedPaths.isEmpty {
                    updated.erasedPaths = PaperCanvasUnderlayView.transformErasedPaths(
                        sh.erasedPaths,
                        fromRect: base,
                        fromRotation: sh.rotation,
                        toRect: nextRect,
                        toRotation: sh.rotation
                    )
                }
                updated.rect = nextRect
                doc.shapes[idx] = updated
            } else if let bx = snapshot.textBoxes.first, let idx = doc.textBoxes.firstIndex(where: { $0.id == bx.id }) {
                doc.textBoxes[idx].rect = nextRect
                doc.textBoxes[idx].fontSize = CanvasSelectionTransforms.scaledFontSize(bx, to: nextRect)
            } else if let im = snapshot.images.first, let idx = doc.images.firstIndex(where: { $0.id == im.id }) {
                doc.images[idx].rect = nextRect
            } else if let tb = snapshot.tables.first, let idx = doc.tables.firstIndex(where: { $0.id == tb.id }) {
                doc.tables[idx].rect = nextRect
            } else if let pg = snapshot.pages.first, let idx = doc.pages.firstIndex(where: { $0.id == pg.id }) {
                doc.pages[idx].originX = nextRect.x
                doc.pages[idx].originY = nextRect.y
                doc.pages[idx].width = nextRect.width
                doc.pages[idx].height = nextRect.height
            }
            UniversalConnectorHelper.syncAttachedArrows(in: &doc, pageIndexForPoint: { pageIndex(at: $0) })
            stagedLiveDocument = doc
            lassoSelectionRect = nextRect.rotatedBounds(by: boxAngle)
            lassoSelectionPolygon.removeAll()
            return
        }

        let anchor = Vec2(base.x + (1 - Double(corner.0)) * base.width,
                          base.y + (1 - Double(corner.1)) * base.height)
        lassoResizeBaseAngle = 0
        let newRect = resizedSelection(base, grip: corner, dx: worldDx, dy: worldDy, angle: 0, clampPage: true)
        let sx = newRect.width / max(base.width, 0.0001)
        let sy = newRect.height / max(base.height, 0.0001)
        guard sx > 0.02, sy > 0.02 else { return }
        lassoResizeLiveRect = newRect
        if let shape = isolatedLassoShape(snapshot) {
            let rect = newRect
            liveShapeTransform = (shape.id, rect, shape.rotation)
            lassoSelectionRect = rect
            lassoSelectionPolygon.removeAll()
            return
        }

        lassoSelectionRect = newRect
        lassoSelectionPolygon.removeAll()
        var objects = snapshot
        objects.strokes = []
        guard !objects.isEmpty else { return }
        var doc = stagedLiveDocument ?? document
        CanvasSelectionTransforms.applyScale(
            objects,
            scaleX: sx,
            scaleY: sy,
            anchor: anchor,
            into: &doc,
            pageIndexForPoint: { pageIndex(at: $0) }
        )
        UniversalConnectorHelper.syncAttachedArrows(in: &doc, pageIndexForPoint: { pageIndex(at: $0) })
        stagedLiveDocument = doc

    }

    func finishLassoResize() {
        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
        guard lassoResizeStartRect != nil else { return }
        // A Shift-locked resize just committed: the modifier fingers will lift
        // next, and that lift must not fire a two-finger-tap Undo.
        if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.3) {
            VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
        }
        let committedPose: (selection: CanvasSelectionSets, rect: RectD, angle: Double)? = {
            guard let finalRect = lassoResizeLiveRect,
                  singleSelectedElement?.kind != .shape else { return nil }
            return (currentLassoSelectionSets, finalRect, lassoResizeBaseAngle)
        }()
        var savedDoc: VeritasDocument?
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            let finalDoc = finishLassoGeometry(lassoResizeSnapshot)
            let resizedInk = lassoResizeSnapshot?.strokes.isEmpty == false
            lassoResizeStartRect = nil
            lassoResizeLiveRect = nil
            lassoResizeBaseAngle = 0
            lassoResizeSnapshot = nil
            lassoResizeCorner = nil
            lassoResizeBasePolygon = []
            let activeDoc = finalDoc ?? document
            if resizedInk { spatialIndex.rebuild(from: activeDoc.strokes) }
            recomputeLassoSelectionBounds(in: activeDoc)
            if let finalDoc {
                committedLassoBoundsOverride = (
                    rect: lassoSelectionRect,
                    selection: currentLassoSelectionSets,
                    expectedModifiedAt: finalDoc.modifiedAt
                )
            }
            lassoSelectionPose = committedPose
            savedDoc = activeDoc
        }
        if let savedDoc { onSaveDocument(savedDoc) }
    }

    /// Free-rotation stem + knob displayed below group / lasso selections.
    @ViewBuilder
    func lassoGroupRotateHandle(w: CGFloat, h: CGFloat, centerScreen: CGPoint) -> some View {
        // Leave a full touch target below the chain button at +24.
        let node = selectedNativeSnap()
        let hasChain = node != nil || (currentLassoSelectionSets.count == 1 && lassoSelectedShapeIDs.count == 1 &&
            document.shapes.contains { lassoSelectedShapeIDs.contains($0.id) && $0.canStartChain })
        let offset: CGFloat = hasChain ? 74 : 49
        ZStack {
            if let node, lassoResizeSnapshot == nil, lassoRotateSnapshot == nil,
               lassoDragTranslationCanvas == .zero {
                shapeChainDirectionalHandles(shape: node, width: w, height: h)
            }
            Rectangle()
                .fill(palette.accentBlue.opacity(0.65))
                .frame(width: 1.5, height: hasChain ? 36 : 14)
                .position(x: w * 0.5, y: h + (hasChain ? 46 : 36))
                .allowsHitTesting(false)

            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(palette.accentBlue)
                .frame(width: 24, height: 24)
                .background(Color.white, in: Circle())
                .overlay(Circle().stroke(palette.accentBlue, lineWidth: 1.8))
                .shadow(radius: 3)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .highPriorityGesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named(paneRole.coordinateSpaceName))
                        .updating($isElementResizeDragActive) { _, state, _ in
                            state = true
                        }
                        .onChanged { val in
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) {
                                startOrContinueLassoRotate(location: val.location, centerScreen: centerScreen)
                            }
                        }
                        .onEnded { _ in
                            finishLassoRotate()
                        }
                )
                .position(x: w * 0.5, y: h + offset)
        }
    }

    func startOrContinueLassoRotate(location: CGPoint, centerScreen: CGPoint) {
        if lassoRotateSnapshot == nil {
            focusPane()
            var selection = currentLassoSelectionSets
            guard !selection.isEmpty else { return }
            // Pull in any attached children of selected paper stickers so they rotate in lockstep.
            let paperStickerIDs = selection.stickers.filter { stID in
                document.stickers.first(where: { $0.id == stID }).map { isPaperCanvasSticker($0) } ?? false
            }
            if !paperStickerIDs.isEmpty {
                selection.strokes.formUnion(attachedStrokeIDs(for: paperStickerIDs))
                selection.shapes.formUnion(attachedShapeIDs(for: paperStickerIDs))
                selection.textBoxes.formUnion(attachedTextBoxIDs(for: paperStickerIDs))
            }
            let snap = CanvasSelectionTransforms.captureScaleSnapshot(of: document, selection: selection)
            guard !snap.isEmpty else { return }
            if let shape = isolatedLassoShape(snap) {
                lassoCommittedShapeOverrides.removeValue(forKey: shape.id)
            }
            committedLassoBoundsOverride = nil
            let initialBox = lassoOrientedDisplayBox ?? (rect: (shiftedLassoRect ?? lassoSelectionRect), angle: 0.0)
            let pivot = Vec2(initialBox.rect.midX, initialBox.rect.midY)
            let pivotScreen = viewport.canvasToView(pivot)
            let pointerAngle = atan2(Double(location.y - pivotScreen.y), Double(location.x - pivotScreen.x))
            pushUndoSnapshot()
            lassoRotatePivot = pivot
            lassoRotateAnchorPointerAngle = pointerAngle
            lassoRotateBaseRect = lassoSelectionRect
            lassoRotateBaseBoxRect = initialBox.rect
            lassoRotateBaseBoxAngle = initialBox.angle
            lassoRotateLiveDelta = 0.0
            lassoRotateBasePolygon = lassoSelectionPolygon
            lassoRotateSnapshot = snap
        }
        guard let pivot = lassoRotatePivot,
              let startPointer = lassoRotateAnchorPointerAngle,
              let snap = lassoRotateSnapshot else { return }

        VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
        let pivotScreen = viewport.canvasToView(pivot)
        let curPointer = atan2(Double(location.y - pivotScreen.y), Double(location.x - pivotScreen.x))
        var delta = curPointer - startPointer
        let step = Double.pi / 4.0
        let snapped = (delta / step).rounded() * step
        if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.14) || abs(delta - snapped) < 0.055 {
            delta = snapped
        }
        lassoRotateLiveDelta = delta
        if let shape = isolatedLassoShape(snap) {
            liveShapeTransform = (shape.id, shape.rect, shape.rotation + delta)
            return
        }

        var objects = snap
        objects.strokes = []
        guard !objects.isEmpty else { return }
        var doc = stagedLiveDocument ?? document
        CanvasSelectionTransforms.applyRotation(
            objects,
            radians: delta,
            pivot: pivot,
            into: &doc,
            pageIndexForPoint: { pageIndex(at: $0) }
        )
        stagedLiveDocument = doc
    }

    func finishLassoRotate() {
        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
        guard lassoRotateSnapshot != nil else { return }
        if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.3) {
            VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
        }
        let committedPose: (selection: CanvasSelectionSets, rect: RectD, angle: Double)? = {
            guard let baseBox = lassoRotateBaseBoxRect,
                  singleSelectedElement?.kind != .shape else { return nil }
            let shifted = RectD(
                x: baseBox.x + lassoDragTranslationCanvas.x,
                y: baseBox.y + lassoDragTranslationCanvas.y,
                width: baseBox.width,
                height: baseBox.height
            )
            return (currentLassoSelectionSets, shifted, lassoRotateBaseBoxAngle + lassoRotateLiveDelta)
        }()
        var savedDoc: VeritasDocument?
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            let finalDoc = finishLassoGeometry(lassoRotateSnapshot)
            lassoRotateAnchorPointerAngle = nil
            lassoRotatePivot = nil
            lassoRotateBaseRect = nil
            lassoRotateBaseBoxRect = nil
            lassoRotateBaseBoxAngle = 0.0
            lassoRotateLiveDelta = 0.0
            lassoRotateBasePolygon = []
            let rotatedInk = lassoRotateSnapshot?.strokes.isEmpty == false
            lassoRotateSnapshot = nil
            let activeDoc = finalDoc ?? document
            if rotatedInk { spatialIndex.rebuild(from: activeDoc.strokes) }
            recomputeLassoSelectionBounds(in: activeDoc)
            if let finalDoc {
                committedLassoBoundsOverride = (
                    rect: lassoSelectionRect,
                    selection: currentLassoSelectionSets,
                    expectedModifiedAt: finalDoc.modifiedAt
                )
            }
            lassoSelectionPose = committedPose
            savedDoc = activeDoc
        }
        if let savedDoc { onSaveDocument(savedDoc) }
    }

    var currentLassoSelectionSets: CanvasSelectionSets {
        CanvasSelectionSets(
            strokes: Set(lassoSelectedStrokeIDs),
            shapes: Set(lassoSelectedShapeIDs),
            textBoxes: Set(lassoSelectedTextBoxIDs),
            images: Set(lassoSelectedImageIDs),
            stickers: Set(lassoSelectedStickerIDs),
            mediaEmbeds: Set(lassoSelectedMediaIDs),
            tapes: Set(lassoSelectedTapeIDs),
            mindMaps: Set(lassoSelectedMindMapIDs),
            pins: Set(lassoSelectedPinIDs),
            tables: Set(lassoSelectedTableIDs),
            whiteboardPDFPages: document.layoutMode == .whiteboard ? Set(lassoSelectedPDFPageIDs) : []
        )
    }

    @ViewBuilder
    var embeddedImageOverlaysLayer: some View {
        // D. Embedded Photos & Scanned Document Images (UUID-safe direct lookup: avoids ForEach($document.images) index bindings!)
        if let imgID = selectedImageID,
           let imgObj = displayDocument.images.first(where: { $0.id == imgID && !$0.isLocked }) {
            let committedImg = committedImageOverrides[imgObj.id] ?? imgObj.rect
            let liveOv = (liveImageTransform?.id == imgObj.id) ? liveImageTransform : nil
            let isPureLiveMove = liveOv != nil
                && abs((liveOv?.rect.width ?? 0) - committedImg.width) < 1e-4
                && abs((liveOv?.rect.height ?? 0) - committedImg.height) < 1e-4
                && abs((liveOv?.rotation ?? 0) - imgObj.rotation) < 1e-4
            let baseRect = (!isPureLiveMove ? liveOv?.rect : nil) ?? committedImg
            let activeRot = liveOv?.rotation ?? imgObj.rotation
            let isLassoMoving = committedImageOverrides[imgObj.id] == nil && liveOv == nil && Set(lassoSelectedImageIDs).contains(imgObj.id)
            let isDirectlyDragging = directDraggedImageID == imgObj.id
            let gpuDelta: Vec2 = {
                if isDirectlyDragging { return directImageDragDelta }
                if isPureLiveMove, let ov = liveOv {
                    return Vec2(ov.rect.x - committedImg.x, ov.rect.y - committedImg.y)
                }
                if isLassoMoving { return lassoDragTranslationCanvas }
                return .zero
            }()
            let tl = viewport.canvasToView(Vec2(baseRect.x, baseRect.y))
            let w = CGFloat(baseRect.width) * viewport.zoom
            let h = CGFloat(baseRect.height) * viewport.zoom
            let offsetPt = CGSize(
                width: CGFloat(gpuDelta.x) * viewport.zoom,
                height: CGFloat(gpuDelta.y) * viewport.zoom
            )
            let centerScreen = CGPoint(x: tl.x + w * 0.5, y: tl.y + h * 0.5)

            ZStack(alignment: .topLeading) {
                Color.clear.allowsHitTesting(false)
                ZStack {
                Color.white.opacity(0.001)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 4, coordinateSpace: .named(SplitPaneCommandBus.rootCoordinateSpaceName))
                            .onChanged { val in
                                focusPane()
                                selectedImageID = imgID
                                if imageDragStartRect == nil {
                                    imageDragStartRect = document.images.first(where: { $0.id == imgID })?.rect
                                }
                                if oppositePaneFrameForRootPoint(val.location) != nil,
                                   let base = imageDragStartRect {
                                    // Heading for the other pane: drop the live transform and put the
                                    // committed rect back so the pulled excerpt carries it.
                                    directDraggedImageID = nil
                                    directImageDragDelta = .zero
                                    if let idx = document.images.firstIndex(where: { $0.id == imgID }) {
                                        document.images[idx].rect = base
                                    }
                                    if commandBus.crossPaneDragTarget != paneRole.opposite {
                                        commandBus.crossPaneDragTarget = paneRole.opposite
                                        commandBus.crossPaneDragKindLabel = "Drop to Pull Linked Image"
                                    }
                                    return
                                }
                                if commandBus.crossPaneDragTarget == paneRole.opposite {
                                    commandBus.crossPaneDragTarget = nil
                                }
                                if !hasPushedImageMoveUndo {
                                    pushUndoSnapshot()
                                    hasPushedImageMoveUndo = true
                                }
                                if let base = imageDragStartRect {
                                    let candidate = RectD(
                                        x: base.x + Double(val.translation.width / viewport.zoom),
                                        y: base.y + Double(val.translation.height / viewport.zoom),
                                        width: base.width,
                                        height: base.height
                                    )
                                    let bounded = clampedLiveCrossPageRect(candidate)
                                    // Live transform only. The document is written once, on release,
                                    // so the page raster is never invalidated mid-drag.
                                    directDraggedImageID = imgID
                                    directImageDragDelta = Vec2(bounded.x - base.x, bounded.y - base.y)
                                }
                            }
                            .onEnded { val in
                                let liveDelta = directImageDragDelta
                                if let oppFrame = oppositePaneFrameForRootPoint(val.location),
                                   commandBus.crossPaneDragTarget == paneRole.opposite {
                                    commandBus.crossPaneDragTarget = nil
                                    let base = imageDragStartRect ?? imgObj.rect
                                    if let idx = document.images.firstIndex(where: { $0.id == imgID }) {
                                        document.images[idx].rect = base
                                    }
                                    directDraggedImageID = nil
                                    directImageDragDelta = .zero
                                    imageDragStartRect = nil
                                    hasPushedImageMoveUndo = false
                                    let localOpp = CGPoint(x: val.location.x - oppFrame.minX, y: val.location.y - oppFrame.minY)
                                    let dropCanvasPt = commandBus.state(for: paneRole.opposite).viewport.viewToCanvas(localOpp)
                                    pullExcerptToOppositePane(
                                        kind: .visualSnapshot,
                                        explicitRect: base,
                                        explicitPageIndex: imgObj.pageIndex,
                                        explicitImageFilename: imgObj.assetFilename,
                                        explicitDropPoint: dropCanvasPt
                                    )
                                    return
                                }
                                // Commit the live delta into the document exactly once.
                                var tx = Transaction()
                                tx.disablesAnimations = true
                                withTransaction(tx) {
                                    if let idx = document.images.firstIndex(where: { $0.id == imgID }) {
                                        let base = imageDragStartRect ?? document.images[idx].rect
                                        let target = RectD(
                                            x: base.x + liveDelta.x,
                                            y: base.y + liveDelta.y,
                                            width: base.width,
                                            height: base.height
                                        )
                                        let snapped = clampedEmbedRect(target)
                                        committedImageOverrides[imgID] = snapped.rect
                                        document.images[idx].rect = snapped.rect
                                        document.images[idx].pageIndex = snapped.pageIndex
                                    }
                                    directDraggedImageID = nil
                                    directImageDragDelta = .zero
                                    if commandBus.crossPaneDragTarget == paneRole.opposite {
                                        commandBus.crossPaneDragTarget = nil
                                    }
                                    imageDragStartRect = nil
                                    hasPushedImageMoveUndo = false
                                    UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
                                    let movedImgMaxY = document.images.first(where: { $0.id == imgID })?.rect.maxY
                                    finalizeAutoPagesAfterMove(touchedMaxY: movedImgMaxY)
                                    document.modifiedAt = Date()
                                }
                                onSaveDocument(document)
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                    if let ov = committedImageOverrides[imgID],
                                       let cur = document.images.first(where: { $0.id == imgID }),
                                       abs(cur.rect.x - ov.x) < 1e-4 && abs(cur.rect.y - ov.y) < 1e-4 {
                                        committedImageOverrides.removeValue(forKey: imgID)
                                    }
                                }
                            }
                    )
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.48, maximumDistance: 14)
                            .onEnded { _ in
                                focusPane()
                                selectedImageID = imgID
                                longPressCanvasMenuPoint = Vec2(
                                    baseRect.midX,
                                    max(baseRect.y + 32, baseRect.midY - min(baseRect.height * 0.2, 60))
                                )
                            }
                    )
                    .onTapGesture {
                        focusPane()
                        selectedImageID = nil
                    }

                Rectangle()
                    .stroke(palette.accentBlue, lineWidth: 1.6)
                    .allowsHitTesting(false)
                imageResizeHandles(imageID: imgID, width: w, height: h)
                imageRotateKnob(
                    image: imgObj,
                    width: w,
                    height: h,
                    centerScreen: CGPoint(x: centerScreen.x + offsetPt.width, y: centerScreen.y + offsetPt.height)
                )
            }
            .frame(width: w, height: h)
            .rotationEffect(.radians(activeRot))
            .offset(x: tl.x + offsetPt.width, y: tl.y + offsetPt.height)
            .transaction { $0.animation = nil }
            }
        }
    }

    @ViewBuilder
    func imageRotateKnob(image: VeritasImageObject, width: CGFloat, height: CGFloat, centerScreen: CGPoint) -> some View {
        let imageID = image.id
        ZStack {
            Rectangle()
                .fill(palette.accentBlue.opacity(0.65))
                .frame(width: 1.5, height: 14)
                .position(x: width * 0.5, y: height + 36)
                .allowsHitTesting(false)

            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(palette.accentBlue)
                .frame(width: 24, height: 24)
                .background(Color.white, in: Circle())
                .overlay(Circle().stroke(palette.accentBlue, lineWidth: 1.8))
                .shadow(radius: 3)
                .contentShape(Circle().inset(by: -10))
                .position(x: width * 0.5, y: height + 49)
                .highPriorityGesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .named(paneRole.coordinateSpaceName))
                        .updating($isElementResizeDragActive) { _, state, _ in
                            state = true
                        }
                        .onChanged { val in
                            focusPane()
                            VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                            let current = document.images.first(where: { $0.id == imageID }) ?? image
                            if imageRotateStartAngle == nil {
                                pushUndoSnapshot()
                                imageRotateStartAngle = current.rotation
                            }
                            let dx = Double(val.location.x - centerScreen.x)
                            let dy = Double(val.location.y - centerScreen.y)
                            var rawAngle = atan2(dy, dx) - (.pi * 0.5)
                            let step = Double.pi / 4.0
                            let snapped = (rawAngle / step).rounded() * step
                            if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.14) || abs(rawAngle - snapped) < 0.055 {
                                rawAngle = snapped
                            }
                            let baseRect = (liveImageTransform?.id == imageID) ? liveImageTransform!.rect : current.rect
                            liveImageTransform = (imageID, baseRect, rawAngle)
                        }
                        .onEnded { _ in
                            VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                            if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.3) {
                                VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
                            }
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) {
                                if let fin = liveImageTransform, fin.id == imageID,
                                   let idx = document.images.firstIndex(where: { $0.id == imageID }) {
                                    document.images[idx].rotation = fin.rotation
                                }
                                imageRotateStartAngle = nil
                                liveImageTransform = nil
                            }
                            UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        }
                )
        }
    }

    @ViewBuilder
    func imageResizeHandles(imageID: UUID, width: CGFloat, height: CGFloat) -> some View {
        ForEach(Self.resizeSpecs.indices, id: \.self) { i in
            let spec = Self.resizeSpecs[i]
            resizeGrip
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(paneRole.coordinateSpaceName))
                    .updating($isElementResizeDragActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { val in
                        focusPane()
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                        guard let currentImage = document.images.first(where: { $0.id == imageID }) else { return }
                        if imageDragStartRect == nil {
                            pushUndoSnapshot()
                            imageDragStartRect = currentImage.rect
                        }
                        guard let base = imageDragStartRect else { return }
                        let worldDx = Double(val.translation.width / viewport.zoom)
                        let worldDy = Double(val.translation.height / viewport.zoom)
                        let rot = currentImage.rotation
                        let dx: Double
                        let dy: Double
                        if abs(rot) > 1e-4 {
                            let cosR = cos(-rot)
                            let sinR = sin(-rot)
                            dx = worldDx * cosR - worldDy * sinR
                            dy = worldDx * sinR + worldDy * cosR
                        } else {
                            dx = worldDx
                            dy = worldDy
                        }
                        let isShift = VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.14)
                        let candidate = resizedSelection(base, grip: (spec.0, spec.1), dx: dx, dy: dy, angle: rot,
                            minimum: CGSize(width: 36, height: 36))
                        let pIdx = pageIndex(at: Vec2(base.midX, base.midY))
                        let clamped: RectD
                        if document.layoutMode != .whiteboard {
                            clamped = isShift && spec.0 != 0.5 && spec.1 != 0.5 && abs(rot) < 1e-4
                                ? clampedAspectResizeRect(
                                    candidate,
                                    base: base,
                                    movesMinX: spec.2,
                                    movesMinY: spec.3,
                                    pageIndex: pIdx,
                                    minWidth: 36,
                                    minHeight: 36
                                )
                                : clampedEmbedResizeRect(
                                    candidate,
                                    pageIndex: pIdx,
                                    minWidth: 36,
                                    minHeight: 36
                                )
                        } else {
                            clamped = candidate
                        }
                        liveImageTransform = (imageID, clamped, rot)
                    }
                    .onEnded { _ in
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                        // A Shift-locked image resize just committed: the
                        // modifier fingers lift next — never read as Undo.
                        if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.3) {
                            VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
                        }
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            if let fin = liveImageTransform, fin.id == imageID,
                               let idx = document.images.firstIndex(where: { $0.id == imageID }) {
                                document.images[idx].rect = fin.rect
                            }
                            imageDragStartRect = nil
                            liveImageTransform = nil
                        }
                        UniversalConnectorHelper.syncAttachedArrows(in: &document, pageIndexForPoint: { pageIndex(at: $0) })
                        document.modifiedAt = Date()
                        onSaveDocument(document)
                    }
            )
            .position(x: spec.0 * width, y: spec.1 * height)
        }
    }

    static func constrainedShapeAspectAndVertices(
        for shape: ShapeObject,
        base: RectD
    ) -> (aspect: Double, snappedVertices: [Vec2]?) {
        guard shape.kind == .triangle, shape.isOpenOutline != true else {
            return (1.0, nil)
        }
        let eqAspect = sqrt(3.0) * 0.5
        guard let verts = shape.customVertices, verts.count == 3 else {
            return (eqAspect, nil)
        }
        let pts = verts.map { Vec2($0.x * max(base.width, 1.0), $0.y * max(base.height, 1.0)) }
        var bestIdx = 0
        var bestAngle = 0.0
        for i in 0..<3 {
            let prev = pts[(i + 2) % 3]
            let cur = pts[i]
            let next = pts[(i + 1) % 3]
            let u = prev - cur
            let v = next - cur
            let lu = hypot(u.x, u.y)
            let lv = hypot(v.x, v.y)
            if lu > 1e-4 && lv > 1e-4 {
                let cosA = min(max((u.x * v.x + u.y * v.y) / (lu * lv), -1.0), 1.0)
                let ang = acos(cosA)
                if ang > bestAngle {
                    bestAngle = ang
                    bestIdx = i
                }
            }
        }
        // >= 75 deg -> snap to perfect 45-45-90 right-angled triangle
        if bestAngle >= (75.0 * .pi / 180.0) {
            let rx = verts[bestIdx].x < 0.5 ? 0.0 : 1.0
            let ry = verts[bestIdx].y < 0.5 ? 0.0 : 1.0
            let iA = (bestIdx + 1) % 3
            let iB = (bestIdx + 2) % 3
            var out = verts
            out[bestIdx] = Vec2(rx, ry)
            let dAx = abs(verts[iA].x - rx)
            let dBx = abs(verts[iB].x - rx)
            if dAx >= dBx {
                out[iA] = Vec2(1.0 - rx, ry)
                out[iB] = Vec2(rx, 1.0 - ry)
            } else {
                out[iA] = Vec2(rx, 1.0 - ry)
                out[iB] = Vec2(1.0 - rx, ry)
            }
            return (1.0, out)
        }
        // Otherwise snap to upright or inverted equilateral triangle
        let sortedY = verts.sorted { $0.y < $1.y }
        let pointsUp = (sortedY[1].y - sortedY[0].y) >= (sortedY[2].y - sortedY[1].y)
        let eqVerts = pointsUp
            ? [Vec2(0.5, 0.0), Vec2(1.0, 1.0), Vec2(0.0, 1.0)]
            : [Vec2(0.0, 0.0), Vec2(1.0, 0.0), Vec2(0.5, 1.0)]
        return (eqAspect, eqVerts)
    }

    private func finishReselectedShapeTransform(_ id: UUID) {
        guard liveShapeTransform?.id == id else {
            VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
            return
        }
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            commitDirectShapeTransform(shapeID: id)
            committedLassoBoundsOverride = nil
            lassoSelectionPolygon.removeAll()
            recomputeLassoSelectionBounds()
        }
    }

    @ViewBuilder
    func shapeResizeHandles(shape: ShapeObject, width: CGFloat, height: CGFloat, reselected: Bool = false) -> some View {
        let shapeID = shape.id
        let handleOffsets = Self.resizeSpecs
        ForEach(handleOffsets.indices, id: \.self) { i in
            let spec = handleOffsets[i]
            resizeGrip
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(paneRole.coordinateSpaceName))
                        .updating($isElementResizeDragActive) { _, state, _ in
                            state = true
                        }
                        .onChanged { val in
                            focusPane()
                            VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                            let currentShape = document.shapes.first(where: { $0.id == shapeID }) ?? shape
                            if shapeDragStartRect == nil {
                                pushUndoSnapshot()
                                if reselected {
                                    lassoCommittedShapeOverrides.removeValue(forKey: shapeID)
                                    committedLassoBoundsOverride = nil
                                }
                                shapeDragStartRect = currentShape.rect
                                shapeDragStartVertices = currentShape.customVertices
                            }
                            guard let base = shapeDragStartRect else { return }
                            let worldDx = Double(val.translation.width / viewport.zoom)
                            let worldDy = Double(val.translation.height / viewport.zoom)
                            let rot = currentShape.rotation
                            let dx: Double
                            let dy: Double
                            if abs(rot) > 1e-4 {
                                let cosR = cos(-rot)
                                let sinR = sin(-rot)
                                dx = worldDx * cosR - worldDy * sinR
                                dy = worldDx * sinR + worldDy * cosR
                            } else {
                                dx = worldDx
                                dy = worldDy
                            }
                            var newX = base.x
                            var newY = base.y
                            var newW = base.width
                            var newH = base.height
                            if spec.2 { let d = min(dx, base.width - 20); newX += d; newW -= d }
                            if spec.3 { let d = min(dy, base.height - 20); newY += d; newH -= d }
                            if spec.4 { newW = max(20, base.width + dx) }
                            if spec.5 { newH = max(20, base.height + dy) }

                            let isShift = VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.14)
                            if isShift {
                                let specResult = Self.constrainedShapeAspectAndVertices(for: currentShape, base: base)
                                let aspect = specResult.aspect
                                let movesX = spec.2 || spec.4
                                let movesY = spec.3 || spec.5
                                if movesX && movesY {
                                    let drivenW = max(20.0, max(newW, newH / aspect))
                                    let drivenH = drivenW * aspect
                                    newX = spec.2 ? (base.maxX - drivenW) : base.x
                                    newY = spec.3 ? (base.maxY - drivenH) : base.y
                                    newW = drivenW
                                    newH = drivenH
                                } else if movesY {
                                    let drivenH = max(20.0, newH)
                                    let drivenW = max(20.0, drivenH / aspect)
                                    newX = base.midX - drivenW * 0.5
                                    newY = spec.3 ? (base.maxY - drivenH) : base.y
                                    newW = drivenW
                                    newH = drivenH
                                } else {
                                    let drivenW = max(20.0, newW)
                                    let drivenH = max(20.0, drivenW * aspect)
                                    newX = spec.2 ? (base.maxX - drivenW) : base.x
                                    newY = base.midY - drivenH * 0.5
                                    newW = drivenW
                                    newH = drivenH
                                }
                                if let snappedVerts = specResult.snappedVertices {
                                    liveShapeCustomVertices = (shapeID, snappedVerts)
                                    var ov = lassoCommittedShapeOverrides[shapeID] ?? currentShape
                                    if ov.customVertices != snappedVerts {
                                        ov.customVertices = snappedVerts
                                        lassoCommittedShapeOverrides[shapeID] = ov
                                    }
                                }
                            } else {
                                let baseVerts = shapeDragStartVertices
                                if (lassoCommittedShapeOverrides[shapeID]?.customVertices ?? currentShape.customVertices) != baseVerts {
                                    liveShapeCustomVertices = (shapeID, baseVerts)
                                    var ov = lassoCommittedShapeOverrides[shapeID] ?? currentShape
                                    ov.customVertices = baseVerts
                                    lassoCommittedShapeOverrides[shapeID] = ov
                                }
                            }

                            var nextRect = RectD(x: newX, y: newY, width: newW, height: newH)
                            if abs(rot) > 1e-4 {
                                // Keep the opposite handle edge fixed in rotated world space.
                                let localCenterDeltaX = (nextRect.midX - base.midX)
                                let localCenterDeltaY = (nextRect.midY - base.midY)
                                let cosR = cos(rot)
                                let sinR = sin(rot)
                                let worldCenterX = base.midX + localCenterDeltaX * cosR - localCenterDeltaY * sinR
                                let worldCenterY = base.midY + localCenterDeltaX * sinR + localCenterDeltaY * cosR
                                nextRect = RectD(
                                    x: worldCenterX - newW * 0.5,
                                    y: worldCenterY - newH * 0.5,
                                    width: newW,
                                    height: newH
                                )
                            }
                            if document.layoutMode != .whiteboard {
                                if isShift {
                                    nextRect = clampedAspectResizeRect(
                                        nextRect,
                                        base: base,
                                        movesMinX: spec.2,
                                        movesMinY: spec.3,
                                        pageIndex: currentShape.pageIndex,
                                        minWidth: 20,
                                        minHeight: 20,
                                        boundsOverride: pageColumnBounds(forPageIndex: currentShape.pageIndex)
                                    )
                                } else {
                                    nextRect = clampedShapeRect(nextRect, within: pageColumnBounds(forPageIndex: currentShape.pageIndex))
                                }
                            }
                            liveShapeTransform = (shapeID, nextRect, currentShape.rotation)
                        }
                        .onEnded { _ in
                            if reselected {
                                finishReselectedShapeTransform(shapeID)
                            } else {
                                commitDirectShapeTransform(shapeID: shapeID)
                            }
                        }
                )
                .position(x: spec.0 * width, y: spec.1 * height)
        }
    }

    @ViewBuilder
    func shapeChainDirectionalHandles(shape: ShapeObject, width: CGFloat, height: CGFloat) -> some View {
        let shapeID = shape.id
        if shape.canStartChain {
            let specs: [(ShapeChainDirection, CGFloat, CGFloat)] = [
                (.up, width * 0.5, -24),
                (.right, width + 24, height * 0.5),
                (.down, width * 0.5, height + 24),
                (.left, -24, height * 0.5)
            ]
            let bottomScreenY = viewport.canvasToView(Vec2(shape.rect.midX, shape.rect.maxY)).y
            let hideDown = bottomScreenY > containerSize.height - 132
            ForEach(Array(specs.enumerated()), id: \.offset) { _, spec in
                if chainDirectionFits(shape: shape, direction: spec.0),
                   !(spec.0 == .down && hideDown) {
                    Button {
                        chainNewShapeFrom(shapeID: shapeID, direction: spec.0)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(Color.orange, in: Circle())
                            .overlay(Circle().stroke(Color.white, lineWidth: 1.6))
                            .shadow(color: .black.opacity(0.24), radius: 3, y: 1)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Circle().inset(by: -10))
                    .position(x: spec.1, y: spec.2)
                }
            }
        }
    }

    var selectedNativeConnector: ShapeObject? {
        guard !lassoSelectedStrokeIDs.isEmpty,
              currentLassoSelectionSets.count == lassoSelectedStrokeIDs.count else { return nil }
        let strokes = lassoSelectedStrokeIDs.compactMap { spatialIndex.stroke(for: $0) }
        guard strokes.count == lassoSelectedStrokeIDs.count else { return nil }
        return CanvasInkGeometry.snapConnector(strokes)
    }

    private var unifiedHandleShape: ShapeObject? {
        if let single = singleSelectedElement, case .shape = single.kind {
            return displayDocument.shapes.first(where: { $0.id == single.id })
        }
        return selectedNativeConnector
    }

    private func beginConnectorEdit(_ id: UUID) {
        pushUndoSnapshot()
        guard !lassoSelectedStrokeIDs.isEmpty, lassoSelectedStrokeIDs.contains(id),
              let node = CanvasInkGeometry.snapConnector(
                lassoSelectedStrokeIDs.compactMap { spatialIndex.stroke(for: $0) }, measured: true),
              node.id == id else { return }
        let ids = Set(lassoSelectedStrokeIDs)
        var edited = document
        edited.strokes.removeAll { ids.contains($0.id) }
        edited.shapes.append(node)
        for pathID in ids { spatialIndex.remove(id: pathID) }
        document = edited
        lassoSelectedStrokeIDs = []
        lassoSelectedShapeIDs = [id]
    }

    @ViewBuilder
    var loneUnifiedShapeHandlesOverlay: some View {
        if selectedShapeID == nil,
           editingShapeLabelID == nil,
           let shape = unifiedHandleShape {
            if shape.isConnectorLike {
                arrowShapeOverlay(shape: shape, lassoShifted: true, forceHandles: true)
            } else if !shape.isLocked, reselectedTransformShape?.id != shape.id {
                loneShapeChainHandlesOverlay(shape: shape)
            }
        }
    }

    @ViewBuilder
    func loneShapeChainHandlesOverlay(shape: ShapeObject) -> some View {
        let baseShape = lassoCommittedShapeOverrides[shape.id] ?? shape
        let presented = liveShapeTransform.flatMap { $0.id == shape.id ? $0 : nil }
        let rect = presented?.rect ?? baseShape.rect
        let angle = presented?.rotation ?? baseShape.rotation
        let shift = lassoCommittedShapeOverrides[shape.id] == nil ? lassoDragTranslationCanvas : .zero
        let tl = viewport.canvasToView(Vec2(rect.x, rect.y))
        let w = CGFloat(rect.width) * viewport.zoom
        let h = CGFloat(rect.height) * viewport.zoom
        if presented != nil || !VeritasFingerModifierTracker.shared.isActivelyResizingElement {
            ZStack(alignment: .topLeading) {
                Color.clear.allowsHitTesting(false)
                ZStack {
                // The selection surface owns taps and drags under this hint.
                if baseShape.canHoldShapeLabelText, !baseShape.hasShapeLabelText, editingShapeLabelID != baseShape.id {
                    Text("Add text")
                        .font(.system(size: max(0.5, 13 * viewport.zoom)))
                        .foregroundStyle(palette.secondaryText)
                        .allowsHitTesting(false)
                }
                if abs(shift.x) < 1e-4 && abs(shift.y) < 1e-4 {
                    shapeChainDirectionalHandles(shape: baseShape, width: w, height: h)
                        .allowsHitTesting(lassoRotateSnapshot == nil && lassoResizeSnapshot == nil && shapeDragStartRect == nil && shapeRotateStartAngle == nil)
                }
            }
            .rotationEffect(.radians(angle))
            .frame(width: w, height: h)
            .offset(x: tl.x + CGFloat(shift.x) * viewport.zoom, y: tl.y + CGFloat(shift.y) * viewport.zoom)
            .transaction { $0.animation = nil }
            }
        }
    }

    @ViewBuilder
    func shapeRotateKnob(shape: ShapeObject, width: CGFloat, height: CGFloat, centerScreen: CGPoint, reselected: Bool = false) -> some View {
        let shapeID = shape.id
        ZStack {
            Rectangle()
                .fill(palette.accentBlue.opacity(0.65))
                .frame(width: 1.5, height: shape.canStartChain ? 36 : 14)
                .position(x: width * 0.5, y: height + (shape.canStartChain ? 46 : 36))
                .allowsHitTesting(false)

            Image(systemName: "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(palette.accentBlue)
                .frame(width: 24, height: 24)
                .background(Color.white, in: Circle())
                .overlay(Circle().stroke(palette.accentBlue, lineWidth: 1.8))
                .shadow(radius: 3)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .named(paneRole.coordinateSpaceName))
                        .updating($isElementResizeDragActive) { _, state, _ in
                            state = true
                        }
                        .onChanged { val in
                            focusPane()
                            VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                            let currentShape = document.shapes.first(where: { $0.id == shapeID }) ?? shape
                            if shapeRotateStartAngle == nil {
                                pushUndoSnapshot()
                                if reselected {
                                    lassoCommittedShapeOverrides.removeValue(forKey: shapeID)
                                    committedLassoBoundsOverride = nil
                                }
                                shapeRotateStartAngle = currentShape.rotation
                            }
                            let dx = Double(val.location.x - centerScreen.x)
                            let dy = Double(val.location.y - centerScreen.y)
                            let initial = atan2(Double(val.startLocation.y - centerScreen.y),
                                                Double(val.startLocation.x - centerScreen.x))
                            var rawAngle = (shapeRotateStartAngle ?? currentShape.rotation) + atan2(dy, dx) - initial
                            // Snap strictly to 45 deg when Shift finger held, or lightly near 45 deg otherwise
                            let step = Double.pi / 4.0
                            let snapped = (rawAngle / step).rounded() * step
                            if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.14) || abs(rawAngle - snapped) < 0.055 {
                                rawAngle = snapped
                            }
                            let baseRect = (liveShapeTransform?.id == shapeID) ? liveShapeTransform!.rect : currentShape.rect
                            liveShapeTransform = (shapeID, baseRect, rawAngle)
                        }
                        .onEnded { _ in
                            if reselected {
                                finishReselectedShapeTransform(shapeID)
                            } else {
                                commitDirectShapeTransform(shapeID: shapeID)
                            }
                        }
                )
                .position(x: width * 0.5, y: height + (shape.canStartChain ? 74 : 49))
        }
    }

    enum ShapeChainDirection: Equatable {
        case up, right, down, left
    }

    /// Pages mode only: a chain handle is shown only when the chained shape
    /// would land fully inside the current page. Chaining in a direction that
    /// would overflow the page boundary is hidden/disabled.
    func chainDirectionFits(shape: ShapeObject, direction: ShapeChainDirection) -> Bool {
        guard document.layoutMode != .whiteboard else { return true }
        let localDir: Vec2
        let halfExtent: Double
        switch direction {
        case .up:
            localDir = Vec2(0, -1)
            halfExtent = shape.rect.height * 0.5
        case .right:
            localDir = Vec2(1, 0)
            halfExtent = shape.rect.width * 0.5
        case .down:
            localDir = Vec2(0, 1)
            halfExtent = shape.rect.height * 0.5
        case .left:
            localDir = Vec2(-1, 0)
            halfExtent = shape.rect.width * 0.5
        }
        let cosR = cos(shape.rotation)
        let sinR = sin(shape.rotation)
        let dir = Vec2(
            localDir.x * cosR - localDir.y * sinR,
            localDir.x * sinR + localDir.y * cosR
        )
        let center = Vec2(
            shape.rect.x + shape.rect.width * 0.5,
            shape.rect.y + shape.rect.height * 0.5
        )
        let gap = 64.0
        let nextCenter = center + Vec2(
            dir.x * (halfExtent * 2.0 + gap),
            dir.y * (halfExtent * 2.0 + gap)
        )
        // Rotation-invariant bounding radius of the would-be shape.
        let radius = 0.5 * (shape.rect.width * shape.rect.width
            + shape.rect.height * shape.rect.height).squareRoot() + 2.0
        let bounds = pageBoundsRect(forPageIndex: shape.pageIndex)
        let inset = bounds.insetBy(dx: radius, dy: radius)
        guard inset.width > 0, inset.height > 0 else { return false }
        return nextCenter.x >= inset.minX && nextCenter.x <= inset.maxX
            && nextCenter.y >= inset.minY && nextCenter.y <= inset.maxY
    }

    private func selectedNativeSnap(measured: Bool = false) -> ShapeObject? {
        guard currentLassoSelectionSets.count == 1, let id = lassoSelectedStrokeIDs.first,
              let stroke = spatialIndex.stroke(for: id) else { return nil }
        return CanvasInkGeometry.snapNode(stroke, measured: measured)
    }

    // Promote only when an operation needs a shape. Keep its ID so connector
    // anchors, sticker ownership and the undo snapshot refer to one element.
    private func promoteNativeSnap(_ node: ShapeObject) {
        document.strokes.removeAll { $0.id == node.id }
        spatialIndex.remove(id: node.id)
        document.shapes.append(node)
    }

    func chainNewShapeFrom(shapeID: UUID, direction: ShapeChainDirection) {
        focusPane()
        let native = selectedNativeSnap(measured: true)
        guard let source = document.shapes.first(where: { $0.id == shapeID }) ?? native,
              source.id == shapeID,
              source.canStartChain,
              !source.isLocked,
              chainDirectionFits(shape: source, direction: direction) else { return }
        pushUndoSnapshot()
        if native?.id == shapeID { promoteNativeSnap(source) }

        let localDir: Vec2
        let halfExtent: Double
        let sourceEdge: ConnectorAnchorEdge
        let targetEdge: ConnectorAnchorEdge
        let horizontalFirst: Bool
        switch direction {
        case .up:
            localDir = Vec2(0, -1)
            halfExtent = source.rect.height * 0.5
            sourceEdge = .top; targetEdge = .bottom; horizontalFirst = false
        case .right:
            localDir = Vec2(1, 0)
            halfExtent = source.rect.width * 0.5
            sourceEdge = .right; targetEdge = .left; horizontalFirst = true
        case .down:
            localDir = Vec2(0, 1)
            halfExtent = source.rect.height * 0.5
            sourceEdge = .bottom; targetEdge = .top; horizontalFirst = false
        case .left:
            localDir = Vec2(-1, 0)
            halfExtent = source.rect.width * 0.5
            sourceEdge = .left; targetEdge = .right; horizontalFirst = true
        }

        let cosR = cos(source.rotation)
        let sinR = sin(source.rotation)
        let dir = Vec2(
            localDir.x * cosR - localDir.y * sinR,
            localDir.x * sinR + localDir.y * cosR
        )
        let gap = 64.0
        let sourceCenter = Vec2(shapeMidX(source.rect), shapeMidY(source.rect))
        let arrowStart = sourceCenter + Vec2(dir.x * halfExtent, dir.y * halfExtent)
        let arrowEnd = arrowStart + Vec2(dir.x * gap, dir.y * gap)
        let newCenter = arrowEnd + Vec2(dir.x * halfExtent, dir.y * halfExtent)

        let newRect = RectD(
            x: newCenter.x - source.rect.width * 0.5,
            y: newCenter.y - source.rect.height * 0.5,
            width: source.rect.width,
            height: source.rect.height
        )
        var nextShape = ShapeObject(
            kind: source.kind,
            rect: newRect,
            rotation: source.rotation,
            strokeColor: source.strokeColor,
            fillColor: source.fillColor,
            strokeWidth: source.strokeWidth,
            dashPattern: source.dashPattern,
            pageIndex: source.pageIndex,
            labelText: nil,
            customVertices: source.customVertices,
            customHoles: source.customHoles,
            isOpenOutline: source.isOpenOutline,
            isPartiallyErased: source.isPartiallyErased,
            polygonSides: source.polygonSides,
            cornerRadius: source.cornerRadius,
            isLocked: false,
            toolKind: source.toolKind,
            zOrder: source.zOrder,
            parentStickerID: source.parentStickerID,
            authoredPaperDark: source.authoredPaperDark
        )
        nextShape.snappedInk = source.snappedInk
        StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
            &nextShape,
            in: document.stickers,
            layoutMode: document.layoutMode
        )

        // Project the initial "+" endpoints too. On a triangle or a star the
        // midpoint of the bounding box side can be outside the visible edge.
        func attachment(_ target: ShapeObject, edge: ConnectorAnchorEdge) -> (Vec2, ArrowEndpointAttachment) {
            let local = UniversalConnectorHelper.anchorPoint(on: target.rect, anchor: edge)
            if let match = UniversalConnectorHelper.outlineCandidate(target, at: local,
                    tolerance: 0.25 / Double(max(0.25, viewport.zoom))) {
                return (match.snappedPoint, match.attachment)
            }
            return (UniversalConnectorHelper.anchorPoint(on: target.rect, rotation: target.rotation, anchor: edge),
                    ArrowEndpointAttachment(targetID: target.id, targetKind: .shape, anchor: edge))
        }
        let (startPt, startAttachment) = attachment(source, edge: sourceEdge)
        let (endPt, endAttachment) = attachment(nextShape, edge: targetEdge)
        let route = OrthogonalConnectorRouter.anchoredRoute(
            start: startPt,
            end: endPt,
            horizontalFirst: horizontalFirst
        )
        var connector = ShapeObject(
            kind: .orthogonalArrow,
            rect: UniversalConnectorHelper.arrowBoundingRect(points: route),
            rotation: 0,
            strokeColor: source.strokeColor,
            fillColor: nil,
            strokeWidth: source.strokeWidth,
            dashPattern: source.dashPattern,
            pageIndex: source.pageIndex,
            cornerRadius: OrthogonalConnectorRouter.defaultCornerRadius,
            lineStart: route.first,
            lineEnd: route.last,
            orthogonalWaypoints: OrthogonalConnectorRouter.interiorPoints(from: route),
            toolKind: source.toolKind,
            zOrder: source.zOrder - 0.1,
            startAttachment: startAttachment,
            endAttachment: endAttachment,
            authoredPaperDark: source.authoredPaperDark
        )
        connector.snappedInk = source.snappedInk
        StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
            &connector,
            in: document.stickers,
            layoutMode: document.layoutMode
        )

        document.shapes.append(connector)
        document.shapes.append(nextShape)
        clearLassoSelection()
        lassoSelectedShapeIDs = [nextShape.id]
        recomputeLassoSelectionBounds()
        selectedShapeID = nextShape.id
        editingShapeLabelID = nil
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func shapeMidX(_ rect: RectD) -> Double { rect.x + rect.width * 0.5 }
    private func shapeMidY(_ rect: RectD) -> Double { rect.y + rect.height * 0.5 }

    func arrowBoundingRect(start: Vec2, end: Vec2, control: Vec2?) -> RectD {
        let pts = control.map { [start, end, $0] } ?? [start, end]
        let b = RectD.bounding(points: pts, padding: 6.0)
        return RectD(x: b.x, y: b.y, width: max(16.0, b.width), height: max(16.0, b.height))
    }

    func arrowCurveHitPath(p1: CGPoint, p2: CGPoint, pCtrl: CGPoint?) -> Path {
        var path = Path()
        path.move(to: p1)
        if let cp = pCtrl {
            path.addQuadCurve(to: p2, control: cp)
        } else {
            path.addLine(to: p2)
        }
        return path
    }

    @ViewBuilder
    func arrowShapeOverlay(shape inputShape: ShapeObject, lassoShifted: Bool, forceHandles: Bool = false) -> some View {
        let shape = lassoCommittedShapeOverrides[inputShape.id] ?? inputShape
        let shapeID = shape.id
        let shift = (lassoShifted && !shape.isLocked) ? lassoDragTranslationCanvas : .zero
        let liveOv = (liveArrowTransform?.id == shapeID) ? liveArrowTransform : nil
        let hasAttach = (shape.startAttachment != nil || shape.endAttachment != nil)
        let resolvedPts = (liveOv == nil && hasAttach)
            ? UniversalConnectorHelper.resolvedEndpoints(for: shape, in: document, overrides: activeConnectorOverrides)
            : nil
        let effShift = (resolvedPts != nil) ? Vec2.zero : shift
        let isOrtho = (shape.kind == .orthogonalArrow)

        let orthoRoute: [Vec2] = {
            guard isOrtho else { return [] }
            if let lor = liveOrthogonalRoute, lor.id == shapeID, lor.points.count >= 2 {
                return lor.points
            }
            let storedStart = shape.lineStart ?? Vec2(shape.rect.x, shape.rect.y)
            let storedEnd = shape.lineEnd ?? Vec2(shape.rect.maxX, shape.rect.maxY)
            let horizontalFirst = shape.startAttachment.map { OrthogonalConnectorRouter.horizontalFirst(for: $0.anchor) } ?? true
            let usesAnchored = shape.startAttachment != nil || shape.endAttachment != nil
            // Old route drives the preserved bend pattern for the re-orthogonalized route below.
            let oldRoute = OrthogonalConnectorRouter.route(
                start: storedStart,
                end: storedEnd,
                manualInterior: shape.orthogonalWaypoints,
                horizontalFirst: horizontalFirst,
                usesAnchoredRoute: usesAnchored
            )
            let start: Vec2
            let end: Vec2
            if let resolvedPts {
                start = resolvedPts.start
                end = resolvedPts.end
            } else if let liveOv {
                start = liveOv.start
                end = liveOv.end
            } else {
                start = storedStart + effShift
                end = storedEnd + effShift
            }
            if let reortho = OrthogonalConnectorRouter.reorthogonalizedRoute(
                oldRoute: oldRoute,
                newStart: start,
                newEnd: end
            ) {
                return reortho
            }
            return OrthogonalConnectorRouter.route(
                start: start,
                end: end,
                manualInterior: nil,
                horizontalFirst: horizontalFirst,
                usesAnchoredRoute: usesAnchored
            )
        }()

        let baseStart = orthoRoute.first ?? liveOv?.start ?? resolvedPts?.start ?? shape.lineStart ?? Vec2(shape.rect.x, shape.rect.y)
        let baseEnd = orthoRoute.last ?? liveOv?.end ?? resolvedPts?.end ?? shape.lineEnd ?? Vec2(shape.rect.maxX, shape.rect.maxY)
        let baseCtrl = (liveOv != nil) ? liveOv?.control : (resolvedPts != nil ? resolvedPts?.control : shape.controlPoint)
        let sPt = isOrtho ? baseStart : baseStart + effShift
        let ePt = isOrtho ? baseEnd : baseEnd + effShift
        let cPt = isOrtho ? nil : baseCtrl.map { $0 + effShift }
        let midCanvas = cPt.map { ($0 * 2.0 + sPt + ePt) * 0.25 } ?? (sPt + ePt) * 0.5

        let p1 = viewport.canvasToView(sPt)
        let p2 = viewport.canvasToView(ePt)
        let pCtrl = cPt.map { viewport.canvasToView($0) }
        let pMid = viewport.canvasToView(midCanvas)
        let isSel = (selectedShapeID == shapeID) || forceHandles
        // Keep the line body draggable while it is selected (the lasso rectangle, which
        // used to provide this drag surface, is hidden for arrows and lines).
        let hitEnabled = isSel
        let baseHitPath: Path = isOrtho
            ? OrthogonalConnectorRouter.polylinePath(orthoRoute, transform: { viewport.canvasToView($0) })
            : arrowCurveHitPath(p1: p1, p2: p2, pCtrl: pCtrl)
        let hitPath = baseHitPath.strokedPath(StrokeStyle(lineWidth: 28, lineCap: .round, lineJoin: .round))
        let cornerRadius = CGFloat(max(0, shape.cornerRadius)) * viewport.zoom

        ZStack(alignment: .topLeading) {
            hitPath
                .fill(Color.white.opacity(0.001))
                .contentShape(hitPath)
                .allowsHitTesting(hitEnabled)
                .onTapGesture {
                    focusPane()
                    selectedTextBoxID = nil
                    editingShapeLabelID = nil
                    selectedShapeID = shapeID
                }
                .gesture(
                    DragGesture(minimumDistance: 4, coordinateSpace: .named(paneRole.coordinateSpaceName))
                        .onChanged { value in
                            focusPane()
                            let currentShape = document.shapes.first(where: { $0.id == shapeID }) ?? shape
                            guard (activeTool == .shapes || isSel), !currentShape.isLocked else { return }
                            selectedShapeID = shapeID
                            selectedTextBoxID = nil
                            if isOrtho {
                                arrowPendingAttachments = (shapeID, shape.startAttachment, shape.endAttachment)
                            } else {
                                arrowPendingAttachments = (shapeID, nil, nil)
                            }
                            arrowSnapIndicator = nil
                            if arrowDragStart == nil {
                                beginConnectorEdit(shapeID)
                                lassoCommittedShapeOverrides.removeValue(forKey: shapeID)
                                arrowDragStart = (baseStart, baseEnd, baseCtrl)
                            }
                            if let base = arrowDragStart {
                                var tx = Transaction()
                                tx.disablesAnimations = true
                                withTransaction(tx) {
                                    let delta = Vec2(Double(value.translation.width / viewport.zoom), Double(value.translation.height / viewport.zoom))
                                    var nextStart = base.start + delta
                                    var nextEnd = base.end + delta
                                    var nextControl = base.control.map { $0 + delta }
                                    if document.layoutMode != .whiteboard {
                                        let bounds = pageColumnBounds(forPageIndex: currentShape.pageIndex)
                                        nextStart = clampedShapePoint(nextStart, within: bounds)
                                        nextEnd = clampedShapePoint(nextEnd, within: bounds)
                                        nextControl = nextControl.map { clampedShapePoint($0, within: bounds) }
                                    }
                                    liveArrowTransform = (shapeID, nextStart, nextEnd, nextControl)
                                }
                            }
                        }
                        .onEnded { _ in
                            commitDirectArrowTransform(shapeID: shapeID)
                        }
                )

            if isSel {
                if shape.isLocked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(5)
                        .background(Color.orange, in: Circle())
                        .position(x: pMid.x, y: pMid.y)
                        .allowsHitTesting(false)
                } else if isOrtho {
                    orthogonalConnectorHandles(
                        shapeID: shapeID,
                        shape: shape,
                        route: orthoRoute,
                        p1: p1,
                        p2: p2,
                        cornerRadius: cornerRadius
                    )
                } else {
                    Path { guide in
                        guide.move(to: p1)
                        guide.addLine(to: pMid)
                        guide.addLine(to: p2)
                    }
                    .stroke(palette.accentBlue.opacity(0.45), style: StrokeStyle(lineWidth: 1.2, dash: [4, 4]))
                    .allowsHitTesting(false)

                    arrowEndpointKnob(shapeID: shapeID, isStart: true, position: p1, curStart: baseStart, curEnd: baseEnd, curCtrl: baseCtrl)
                    arrowEndpointKnob(shapeID: shapeID, isStart: false, position: p2, curStart: baseStart, curEnd: baseEnd, curCtrl: baseCtrl)
                    arrowBendKnob(shapeID: shapeID, position: pMid, curStart: baseStart, curEnd: baseEnd, curCtrl: baseCtrl)
                }
            }
        }
        .transaction { $0.disablesAnimations = true; $0.animation = nil }
    }

    @ViewBuilder
    func arrowEndpointKnob(
        shapeID: UUID,
        isStart: Bool,
        position: CGPoint,
        curStart: Vec2,
        curEnd: Vec2,
        curCtrl: Vec2?
    ) -> some View {
        let existingShape = document.shapes.first(where: { $0.id == shapeID })
        let isEndpointLinked = isStart ? (existingShape?.startAttachment != nil) : (existingShape?.endAttachment != nil)
        Circle()
            .fill(isEndpointLinked ? palette.accentBlue : Color.white)
            .overlay(Circle().stroke(isEndpointLinked ? Color.white : palette.accentBlue, lineWidth: 2.2))
            .shadow(radius: 2)
            .frame(width: 14, height: 14)
            .contentShape(Circle().inset(by: -12))
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named(paneRole.coordinateSpaceName))
                    .updating($isElementResizeDragActive) { _, state, _ in
                        state = true
                    }
                    .onChanged { val in
                        focusPane()
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            if arrowDragStart == nil {
                                beginConnectorEdit(shapeID)
                                lassoCommittedShapeOverrides.removeValue(forKey: shapeID)
                                arrowDragStart = (curStart, curEnd, curCtrl)
                            }
                            guard let base = arrowDragStart else { return }
                            let delta = Vec2(Double(val.translation.width / viewport.zoom), Double(val.translation.height / viewport.zoom))
                            var rawTarget = isStart ? (base.start + delta) : (base.end + delta)
                            let oppositePt = isStart ? base.end : base.start
                            if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.14) {
                                rawTarget = VeritasShapeConstraintHelper.snapEndpoint45(from: oppositePt, to: rawTarget)
                            }
                            let snapTol = (existingShape?.arrowOutlineWidth ?? 0) / 2
                            let snapCand = UniversalConnectorHelper.findSnapCandidate(
                                at: rawTarget,
                                in: document,
                                excludingShapeID: shapeID,
                                edgeSnapRadius: snapTol
                            )
                            arrowSnapIndicator = snapCand
                            let curPending = (arrowPendingAttachments?.shapeID == shapeID) ? arrowPendingAttachments : nil
                            let prevStartAtt = curPending?.start ?? existingShape?.startAttachment
                            let prevEndAtt = curPending?.end ?? existingShape?.endAttachment
                            arrowPendingAttachments = isStart
                                ? (shapeID, snapCand?.attachment, prevEndAtt)
                                : (shapeID, prevStartAtt, snapCand?.attachment)

                            var nextS = isStart ? (snapCand?.snappedPoint ?? rawTarget) : base.start
                            var nextE = isStart ? base.end : (snapCand?.snappedPoint ?? rawTarget)
                            var nextCtrl = base.control
                            if snapCand == nil,
                               document.layoutMode != .whiteboard,
                               let pageIdx = existingShape?.pageIndex {
                                let bounds = pageColumnBounds(forPageIndex: pageIdx)
                                if isStart { nextS = clampedShapePoint(nextS, within: bounds) }
                                else { nextE = clampedShapePoint(nextE, within: bounds) }
                                nextCtrl = nextCtrl.map { clampedShapePoint($0, within: bounds) }
                            }
                            liveArrowTransform = (shapeID, nextS, nextE, nextCtrl)
                        }
                    }
                    .onEnded { _ in
                        commitDirectArrowTransform(shapeID: shapeID)
                    }
            )
            .position(x: position.x, y: position.y)
    }

    @ViewBuilder
    func arrowBendKnob(
        shapeID: UUID,
        position: CGPoint,
        curStart: Vec2,
        curEnd: Vec2,
        curCtrl: Vec2?
    ) -> some View {
        ZStack {
            Circle()
                .fill(palette.accentBlue)
                .frame(width: 16, height: 16)
            Circle()
                .fill(Color.white)
                .frame(width: 6, height: 6)
        }
        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
        .shadow(color: Color.black.opacity(0.22), radius: 3, y: 1)
        .contentShape(Circle().inset(by: -14))
        .onTapGesture(count: 2) {
            guard let idx = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
            pushUndoSnapshot()
            lassoCommittedShapeOverrides.removeValue(forKey: shapeID)
            let previous = document.shapes[idx]
            document.shapes[idx].erasedPaths = ConnectorBend.masks(
                of: previous, start: previous.lineStart ?? curStart, end: previous.lineEnd ?? curEnd, control: nil)
            document.shapes[idx].controlPoint = nil
            let s = document.shapes[idx].lineStart ?? curStart
            let e = document.shapes[idx].lineEnd ?? curEnd
            document.shapes[idx].rect = arrowBoundingRect(start: s, end: e, control: nil)
            document.modifiedAt = Date()
            onSaveDocument(document)
        }
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .named(paneRole.coordinateSpaceName))
                .updating($isElementResizeDragActive) { _, active, transaction in
                    active = true
                    transaction.disablesAnimations = true
                }
                .onChanged { val in
                    focusPane()
                    VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                    var tx = Transaction()
                    tx.disablesAnimations = true
                    withTransaction(tx) {
                        if arrowDragStart == nil {
                            beginConnectorEdit(shapeID)
                            lassoCommittedShapeOverrides.removeValue(forKey: shapeID)
                            arrowDragStart = (curStart, curEnd, curCtrl)
                        }
                        guard let base = arrowDragStart else { return }
                        let delta = Vec2(Double(val.translation.width / viewport.zoom), Double(val.translation.height / viewport.zoom))
                        let chordMid = (base.start + base.end) * 0.5
                        let baseMid = base.control.map { ($0 * 2.0 + base.start + base.end) * 0.25 } ?? chordMid
                        let targetMid = baseMid + delta
                        let snapTol = 6.0 / max(Double(viewport.zoom), 0.25)
                        var control: Vec2? = targetMid.distance(to: chordMid) <= snapTol
                            ? nil : targetMid * 2.0 - chordMid
                        if document.layoutMode != .whiteboard,
                           let pageIdx = document.shapes.first(where: { $0.id == shapeID })?.pageIndex {
                            let bounds = pageColumnBounds(forPageIndex: pageIdx)
                            control = control.map {
                                ConnectorBend.constrained($0, start: base.start, end: base.end, bounds: bounds)
                            }
                        }
                        liveArrowTransform = (shapeID, base.start, base.end, control)
                    }
                }
                .onEnded { _ in
                    commitDirectArrowTransform(shapeID: shapeID)
                }
        )
        .position(x: position.x, y: position.y)
    }

    @ViewBuilder
    func orthogonalConnectorHandles(
        shapeID: UUID,
        shape: ShapeObject,
        route: [Vec2],
        p1: CGPoint,
        p2: CGPoint,
        cornerRadius: CGFloat
    ) -> some View {
        OrthogonalConnectorRouter.roundedPath(route, radius: cornerRadius, transform: { viewport.canvasToView($0) })
            .stroke(Color.orange.opacity(0.30), style: StrokeStyle(lineWidth: 1.4, dash: [5, 4]))
            .allowsHitTesting(false)

        ForEach(Array(OrthogonalConnectorRouter.segmentMidpoints(route).enumerated()), id: \.offset) { index, pt in
            orthogonalMidpointKnob(
                shapeID: shapeID,
                index: index,
                position: viewport.canvasToView(pt),
                shape: shape,
                route: route
            )
        }
        orthogonalEndpointKnob(shapeID: shapeID, isStart: true, position: p1, shape: shape, route: route)
        orthogonalEndpointKnob(shapeID: shapeID, isStart: false, position: p2, shape: shape, route: route)
    }

    @ViewBuilder
    func orthogonalEndpointKnob(
        shapeID: UUID,
        isStart: Bool,
        position: CGPoint,
        shape: ShapeObject,
        route: [Vec2]
    ) -> some View {
        let existing = document.shapes.first(where: { $0.id == shapeID })
        ZStack {
            Circle()
                .fill(Color.orange)
                .frame(width: 16, height: 16)
            Circle()
                .fill(Color.white)
                .frame(width: 6, height: 6)
        }
        .overlay(Circle().stroke(Color.white, lineWidth: 1.8))
        .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
        .contentShape(Circle().inset(by: -14))
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .named(paneRole.coordinateSpaceName))
                .updating($isElementResizeDragActive) { _, state, _ in
                    state = true
                }
                .onChanged { val in
                    focusPane()
                    VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                    if arrowDragStart == nil {
                        pushUndoSnapshot()
                        lassoCommittedShapeOverrides.removeValue(forKey: shapeID)
                        arrowDragStart = (
                            route.first ?? shape.lineStart ?? Vec2(shape.rect.x, shape.rect.y),
                            route.last ?? shape.lineEnd ?? Vec2(shape.rect.maxX, shape.rect.maxY),
                            nil
                        )
                    }
                    guard let base = arrowDragStart else { return }
                    let delta = Vec2(Double(val.translation.width / viewport.zoom), Double(val.translation.height / viewport.zoom))
                    let rawTarget = isStart ? (base.start + delta) : (base.end + delta)
                    let snapTol = (existing?.arrowOutlineWidth ?? 0) / 2
                    let snapCand = UniversalConnectorHelper.findSnapCandidate(
                        at: rawTarget,
                        in: document,
                        excludingShapeID: shapeID,
                        edgeSnapRadius: snapTol
                    )
                    arrowSnapIndicator = snapCand
                    let curPending = (arrowPendingAttachments?.shapeID == shapeID) ? arrowPendingAttachments : nil
                    let prevStartAtt = curPending?.start ?? existing?.startAttachment
                    let prevEndAtt = curPending?.end ?? existing?.endAttachment
                    arrowPendingAttachments = isStart
                        ? (shapeID, snapCand?.attachment, prevEndAtt)
                        : (shapeID, prevStartAtt, snapCand?.attachment)

                    var nextS = isStart ? (snapCand?.snappedPoint ?? rawTarget) : base.start
                    var nextE = isStart ? base.end : (snapCand?.snappedPoint ?? rawTarget)
                    if snapCand == nil, document.layoutMode != .whiteboard {
                        let bounds = pageColumnBounds(forPageIndex: existing?.pageIndex ?? shape.pageIndex)
                        if isStart { nextS = clampedShapePoint(nextS, within: bounds) }
                        else { nextE = clampedShapePoint(nextE, within: bounds) }
                    }
                    let startAtt = isStart ? snapCand?.attachment : prevStartAtt
                    let hf = startAtt.map { OrthogonalConnectorRouter.horizontalFirst(for: $0.anchor) } ?? true
                    let nextRoute = OrthogonalConnectorRouter.anchoredRoute(start: nextS, end: nextE, horizontalFirst: hf)
                    liveArrowTransform = (shapeID, nextRoute.first ?? nextS, nextRoute.last ?? nextE, nil)
                    liveOrthogonalRoute = (shapeID, nextRoute)
                }
                .onEnded { _ in
                    commitDirectArrowTransform(shapeID: shapeID)
                }
        )
        .position(x: position.x, y: position.y)
    }

    @ViewBuilder
    func orthogonalMidpointKnob(
        shapeID: UUID,
        index: Int,
        position: CGPoint,
        shape: ShapeObject,
        route: [Vec2]
    ) -> some View {
        ZStack {
            Circle()
                .fill(Color.orange)
                .frame(width: 14, height: 14)
            Circle()
                .fill(Color.white)
                .frame(width: 5, height: 5)
        }
        .overlay(Circle().stroke(Color.white, lineWidth: 1.6))
        .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
        .contentShape(Circle().inset(by: -14))
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .named(paneRole.coordinateSpaceName))
                .updating($isElementResizeDragActive) { _, state, _ in
                    state = true
                }
                .onChanged { val in
                    focusPane()
                    VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                    if orthogonalSegmentDragStart == nil {
                        pushUndoSnapshot()
                        lassoCommittedShapeOverrides.removeValue(forKey: shapeID)
                        orthogonalSegmentDragStart = (shapeID, route, index)
                    }
                    guard let base = orthogonalSegmentDragStart else { return }
                    let delta = Vec2(Double(val.translation.width / viewport.zoom), Double(val.translation.height / viewport.zoom))
                    let next = OrthogonalConnectorRouter.slideSegment(base.route, index: base.index, delta: delta)
                    liveOrthogonalRoute = (shapeID, next)
                }
                .onEnded { _ in
                    commitOrthogonalSegmentSlide(shapeID: shapeID)
                }
        )
        .position(x: position.x, y: position.y)
    }

    var pageScrubberOverlay: some View {
        let count = document.pages.count
        let railHeight: CGFloat = min(320, max(170, containerSize.height * 0.44))
        let knobHeight: CGFloat = 24
        let trackHeight = max(1, railHeight - knobHeight)
        let safeIndex = count > 1 ? max(0, min(currentPageIndex, count - 1)) : 0
        let progress = count > 1 ? CGFloat(safeIndex) / CGFloat(count - 1) : 0

        return VStack {
            Spacer(minLength: 0)
            ZStack(alignment: .top) {
                Capsule()
                    .fill(palette.primaryText.opacity(0.24))
                    .frame(width: 5, height: trackHeight)
                    .padding(.top, knobHeight / 2)

                Capsule()
                    .fill(palette.accentBlue.opacity(0.85))
                    .frame(width: 5, height: max(2, progress * trackHeight))
                    .padding(.top, knobHeight / 2)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)

                if count <= 40 {
                    ForEach(0..<count, id: \.self) { tick in
                        let p = count > 1 ? CGFloat(tick) / CGFloat(count - 1) : 0
                        Capsule()
                            .fill(palette.primaryText.opacity(tick == safeIndex ? 0.92 : 0.45))
                            .frame(width: tick == safeIndex ? 13 : 7, height: tick == safeIndex ? 1.5 : 1)
                            .offset(
                                x: tick == safeIndex ? 0 : 4,
                                y: knobHeight / 2 + p * trackHeight
                            )
                            .allowsHitTesting(false)
                    }
                }

                Text("\(safeIndex + 1)")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(palette.accentBadgeForeground)
                    .frame(width: 32, height: knobHeight)
                    .background(palette.accentBadgeBackground, in: Capsule())
                    .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1.2))
                    .shadow(color: .black.opacity(0.28), radius: 3, y: 1)
                    .offset(y: progress * trackHeight)
                    .allowsHitTesting(false)
            }
            .frame(width: 34, height: railHeight)
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .background(palette.pillBackground.opacity(0.92), in: Capsule())
            .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
            .shadow(color: .black.opacity(0.22), radius: 8, y: 3)
            .contentShape(Rectangle())
            // Double-tap the rail (or the floating page badge on it) to type a
            // page number and jump straight to it.
            .onTapGesture(count: 2) {
                focusPane()
                openJumpToPageInput()
            }
            .gesture(
                // A small movement threshold keeps stray Pencil taps near the
                // right edge from jumping pages; a deliberate scrub still
                // tracks live.
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        focusPane()
                        guard count > 1 else { return }
                        isScrubbingPages = true
                        let raw = (value.location.y - knobHeight / 2) / trackHeight
                        let idx = Int((min(max(raw, 0), 1) * CGFloat(count - 1)).rounded())
                        if idx != currentPageIndex {
                            jumpToPage(index: idx, animated: false)
                        }
                    }
                    .onEnded { _ in
                        isScrubbingPages = false
                        jumpToPage(index: currentPageIndex, animated: true)
                    }
            )
            .overlay(alignment: .leading) {
                if isScrubbingPages {
                    Text("\(safeIndex + 1) / \(count)")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(palette.accentBlue, in: Capsule())
                        .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
                        .fixedSize()
                        .offset(x: -56)
                        .transition(.opacity)
                }
            }
            .opacity(isScrubbingPages ? 1.0 : 0.88)
            Spacer(minLength: 0)
        }
        .animation(.easeOut(duration: 0.12), value: isScrubbingPages)
    }

    // MARK: - Jump to Page (typed)

    /// Opens the typed page-number input (from the "Page X of Y" pill or a
    /// double-tap on the scrollbar page badge) and focuses the field.
    func openJumpToPageInput() {
        jumpToPageText = ""
        showJumpToPage = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            jumpToPageFieldFocused = true
        }
    }

    func submitJumpToPage() {
        let trimmed = jumpToPageText.trimmingCharacters(in: .whitespaces)
        guard let page = Int(trimmed), page >= 1, !document.pages.isEmpty else {
            showJumpToPage = false
            return
        }
        let target = min(page, document.pages.count) - 1
        showJumpToPage = false
        jumpToPage(index: target)
    }

    /// Compact centered popover for typing a page number and jumping to it.
    var jumpToPagePopover: some View {
        let pageCount = max(document.pages.count, 1)
        return ZStack {
            Color.black.opacity(0.001)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { showJumpToPage = false }

            VStack(spacing: 12) {
                Text("Jump to Page")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(palette.primaryText)

                TextField("Page #", text: $jumpToPageText)
                    .keyboardType(.numberPad)
                    .submitLabel(.go)
                    .onSubmit(submitJumpToPage)
                    .focused($jumpToPageFieldFocused)
                    .multilineTextAlignment(.center)
                    .font(.title3.weight(.semibold).monospacedDigit())
                    .frame(width: 128, height: 40)
                    .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .stroke(jumpToPageFieldFocused ? palette.accentBlue : palette.pillBorder, lineWidth: 1.2)
                    )

                Text("1 – \(pageCount)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(palette.secondaryText)

                HStack(spacing: 10) {
                    Button {
                        showJumpToPage = false
                    } label: {
                        Text("Cancel")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(palette.cardBackground, in: Capsule())
                            .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)

                    Button {
                        submitJumpToPage()
                    } label: {
                        Text("Go")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 22)
                            .padding(.vertical, 8)
                            .background(palette.accentBlue, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(18)
            .frame(width: 248)
            .background(palette.pillBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(palette.pillBorder, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.2), radius: 12, y: 5)
        }
    }


    var selectedCanvasItemKey: String? {
        if let id = selectedImageID { return "image:\(id.uuidString)" }
        if let id = selectedTextBoxID,
           document.textBoxes.first(where: { $0.id == id })?.deepLinkSource != nil {
            return "textbox:\(id.uuidString)"
        }
        if let id = selectedStickerID { return "sticker:\(id.uuidString)" }
        if let id = selectedMediaEmbedID { return "media:\(id.uuidString)" }
        if let id = selectedWhiteboardPDFPageID { return "pdf:\(id.uuidString)" }
        return nil
    }

    var selectedCanvasMediaKeys: Set<String> {
        var keys = Set<String>()
        if let single = selectedCanvasItemKey { keys.insert(single) }
        keys.formUnion(lassoSelectedImageIDs.map { "image:\($0.uuidString)" })
        let excerptBoxIDs = Set(document.textBoxes.filter { $0.deepLinkSource != nil }.map(\.id))
        keys.formUnion(lassoSelectedTextBoxIDs.filter { excerptBoxIDs.contains($0) }.map { "textbox:\($0.uuidString)" })
        keys.formUnion(lassoSelectedStickerIDs.map { "sticker:\($0.uuidString)" })
        keys.formUnion(lassoSelectedMediaIDs.map { "media:\($0.uuidString)" })
        if document.layoutMode == .whiteboard {
            keys.formUnion(lassoSelectedPDFPageIDs.map { "pdf:\($0.uuidString)" })
        }
        return keys
    }

    private var tableInsertionCenter: Vec2 {
        viewport.viewToCanvas(CGPoint(x: containerSize.width * 0.5, y: containerSize.height * 0.45))
    }

    func chooseTableSize(at point: Vec2? = nil) {
        focusPane()
        tableInsertion = TableInsertionPoint(id: document.id, point: point ?? tableInsertionCenter)
    }

    func presentCollection(_ action: CollectionPlacementRequest.Action, at point: Vec2? = nil) {
        focusPane()
        let placement = CollectionPlacement.at(point ?? tableInsertionCenter, in: document)
        collectionRequest = .init(noteID: document.id, anchor: placement.anchor, action: action)
    }

    private func replaceWithCollection(_ source: TableCollectionSource, item: VeritasCollection) throws {
        let updated = try source.replacingTable(in: document, with: item)
        focusPane()
        pushUndoSnapshot()
        document = updated
        selectedTableID = nil
        editingTableCell = nil
        lassoSelectedTableIDs.removeAll { $0 == source.table.id }
        onSaveDocument(document)
        ocrIndexer.syncTypedContentImmediately(document: document)
    }

    private func commitCollection(_ change: CollectionPlacementChange) throws {
        guard let links = try change.updatedReferences(in: document) else { return }
        focusPane()
        pushUndoSnapshot()
        try document.setCollectionReferences(links)
        hideNewNoteQuickBar = true
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    func insertTableAtViewportCenter(at optionalCanvasPoint: Vec2? = nil, template: VeritasTableObject? = nil) {
        let center = optionalCanvasPoint ?? tableInsertionCenter
        let width = template?.rect.width ?? 320
        let height = template?.rect.height ?? 120
        let rawRect = RectD(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
        let clamped = clampedEmbedRect(rawRect)
        pushUndoSnapshot()
        hideNewNoteQuickBar = true
        let tbl = VeritasTableObject(
            rect: clamped.rect,
            rows: template?.rows ?? 3,
            columns: template?.columns ?? 3,
            cells: template?.cells,
            pageIndex: clamped.pageIndex
        )
        document.tables.append(tbl)
        selectedTableID = tbl.id
        editingTableCell = tbl.cells.first?.isFormula == true ? nil : VeritasTableCellSelection(tableID: tbl.id, row: 0, col: 0)
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    var activeCompassStrokeTool: InkToolKind {
        switch activeTool {
        case .pencil: return .pencil
        case .highlighter: return .highlighter
        case .fountain: return .fountain
        case .applePen: return .applePen
        default: return .pen
        }
    }

    var compassOverlayLayer: some View {
        CompassOverlayView(
            isPresented: $showCompassOverlay,
            centerCanvas: $compassCenterCanvas,
            radiusCanvas: $compassRadiusCanvas,
            viewport: viewport,
            strokeTool: activeCompassStrokeTool,
            strokeColor: activeInkColor,
            strokeWidth: activeInkWidth,
            dashPattern: styleState.dashPattern,
            isDarkPaper: document.paperColor.isDarkPaper,
            contentMatchesTheme: settings.contentMatchesTheme,
            pageIndex: pageIndex(at: compassCenterCanvas),
            palette: palette,
            coordinateSpaceName: paneRole.coordinateSpaceName,
            onInteraction: { focusPane() },
            onCommitArcStroke: { stroke in
                pushUndoSnapshot()
                hideNewNoteQuickBar = true
                document.strokes.append(stroke)
                spatialIndex.insert(stroke)
                document.modifiedAt = Date()
                scheduleOCRAndSave(pageIndex: stroke.pageIndex)
            }
        )
    }

    @ViewBuilder
    func auxiliaryOverlaysLayer(containerSize: CGSize) -> some View {
        if let lpPt = longPressCanvasMenuPoint {
            longPressCanvasActionBar(at: lpPt, containerSize: containerSize)
        }

        if showPinsPanel {
            VStack {
                HStack {
                    Spacer()
                    PinsFloatingPanel(
                        isPresented: $showPinsPanel,
                        pins: document.pins,
                        palette: palette,
                        onAddPinAtCenter: {
                            let center = viewport.viewToCanvas(CGPoint(x: containerSize.width * 0.5, y: containerSize.height * 0.45))
                            createAndEditPin(at: center)
                        },
                        onJumpToPin: { pin in
                            jumpToCanvasPin(pin, containerSize: containerSize)
                        },
                        onEditPin: { id in
                            if let pin = document.pins.first(where: { $0.id == id }) {
                                jumpToCanvasPin(pin, containerSize: containerSize)
                            }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                                editingPinID = id
                            }
                        }
                    )
                    .padding(.top, max(58, effectiveChromeInsets.top))
                    .padding(.trailing, max(18, effectiveChromeInsets.trailing))
                }
                Spacer()
            }
            .zIndex(47)
        }


    }

    @ViewBuilder
    func deepLinkJumpBadgesOverlay(
        shiftedImages: Set<UUID>,
        shiftedBoxes: Set<UUID>,
        dragDelta: Vec2
    ) -> some View {
        let renderDoc = displayDocument
        ZStack(alignment: .topLeading) {
            ForEach(renderDoc.images.filter { !$0.isLocked && $0.deepLinkSource != nil }, id: \.id) { img in
            if let link = img.deepLinkSource {
                let moving = shiftedImages.contains(img.id)
                let dx = moving ? dragDelta.x : 0
                let dy = moving ? dragDelta.y : 0
                let tl = viewport.canvasToView(Vec2(img.rect.x + dx, img.rect.y + dy))
                let w = max(24, CGFloat(img.rect.width) * viewport.zoom)
                Button {
                    onOpenDeepLink(link)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.right.square.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text("p.\(link.sourcePageIndex + 1)")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(palette.accentBadgeBackground, in: Capsule())
                    .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
                .position(x: tl.x + max(18, w - 26), y: tl.y + 14)
                .zIndex(img.zOrder + 0.2)
            }
        }
        ForEach(renderDoc.textBoxes.filter { $0.deepLinkSource != nil }, id: \.id) { box in
            if let link = box.deepLinkSource {
                let moving = shiftedBoxes.contains(box.id)
                let dx = moving ? dragDelta.x : 0
                let dy = moving ? dragDelta.y : 0
                let r = effectiveTextHitRect(for: box)
                let tl = viewport.canvasToView(Vec2(r.x + dx, r.y + dy))
                let w = max(32, CGFloat(r.width) * viewport.zoom)
                Button {
                    onOpenDeepLink(link)
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.right.square.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text("p.\(link.sourcePageIndex + 1)")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .background(palette.accentBadgeBackground, in: Capsule())
                    .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
                .position(x: tl.x + max(18, w - 26), y: tl.y - 10)
                .zIndex(box.zOrder + 0.2)
            }
        }
        }
    }


}
