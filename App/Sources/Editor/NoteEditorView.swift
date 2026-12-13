import SwiftUI
import UIKit
import PhotosUI
import Vision
import PDFKit
#if canImport(VisionKit)
import VisionKit
#endif
import UniformTypeIdentifiers
import DocumentModel
import InkEngineMath
import SearchCore

// Apple Notes / Notability-class history depth. Snapshots are copy-on-write
// value types, so keeping 200 steps mostly retains element pointer tables
// rather than duplicating stroke/PDF payloads. A byte budget trims the oldest
// entries on very large documents so iPad RAM stays bounded.
private let veritasUndoHistoryLimit = 200
private let veritasUndoMemoryBudgetBytes = 128 * 1024 * 1024

private func veritasEstimatedUndoBytes(_ document: VeritasDocument) -> Int {
    let elementCount = document.pages.count
        + document.strokes.count
        + document.shapes.count
        + document.tapes.count
        + document.textBoxes.count
        + document.images.count
        + document.stickers.count
        + document.mediaEmbeds.count
        + document.tables.count
        + document.mindMaps.count
        + document.pins.count
    return 8_192 + elementCount * 8 + (document.richBodyRTFData?.count ?? 0)
}

private func trimUndoHistory<T>(_ stack: inout [T], estimatedBytes: (T) -> Int) {
    while stack.count > veritasUndoHistoryLimit {
        stack.removeFirst()
    }
    guard stack.count > 1 else { return }
    var total = stack.reduce(0) { $0 + estimatedBytes($1) }
    while stack.count > 1 && total > veritasUndoMemoryBudgetBytes {
        total -= estimatedBytes(stack.removeFirst())
    }
}

/// Isolates each editor layer into its own tiny SwiftUI view body so Release `-O`
/// builds never overflow the 1 MB main-thread stack constructing `primaryEditorCanvas`.
private struct IsolatedEditorNode<Content: View>: View {
    let build: () -> Content
    init(@ViewBuilder _ build: @escaping () -> Content) {
        self.build = build
    }
    var body: some View { build() }
}

private struct LazyTypeErasedNode: View {
    let build: () -> AnyView
    init<V: View>(@ViewBuilder _ build: @escaping () -> V) {
        self.build = { AnyView(build()) }
    }
    var body: some View { build() }
}

@MainActor
private enum EditorOpenBreadcrumbs {
    private static var lastDocID: UUID?
    static func recordCanvasEntry(docID: UUID, mode: CanvasLayoutMode) {
        guard lastDocID != docID else { return }
        lastDocID = docID
        AppLogManager.shared.logSync(.info, category: "CANVAS", "Entered primaryEditorCanvas (mode=\(mode.rawValue))")
    }
}

/// Cross-note clipboard for Lasso and Text Box copy/cut payloads.
/// Each opened note instantiates a fresh `NoteEditorView`, so the payload is kept here (and
/// mirrored to `UIPasteboard.general` via custom UTIs) to survive note switches.
@MainActor
public final class VeritasEditorClipboard {
    public static let shared = VeritasEditorClipboard()

    static let lassoBundlePasteboardType = "com.skaiverse.veritas.lasso-bundle"
    static let textBoxPasteboardType = "com.skaiverse.veritas.textbox"
    static let linkedExcerptPasteboardType = "com.skaiverse.veritas.linked-excerpt"

    public enum LinkedExcerptKind: String, Codable, Sendable {
        case visualSnapshot
        case extractedText
        case image
    }

    public struct LinkedExcerptPayload: Codable, Sendable {
        public var kind: LinkedExcerptKind
        public var source: VeritasDeepLinkSource
        public var text: String?
        public var imageAssetFilename: String?
        public var imageData: Data?
        public var preferredSize: Vec2

        public init(
            kind: LinkedExcerptKind,
            source: VeritasDeepLinkSource,
            text: String? = nil,
            imageAssetFilename: String? = nil,
            imageData: Data? = nil,
            preferredSize: Vec2
        ) {
            self.kind = kind
            self.source = source
            self.text = text
            self.imageAssetFilename = imageAssetFilename
            self.imageData = imageData
            self.preferredSize = preferredSize
        }
    }

    struct LassoBundle: Codable {
        var strokes: [InkStroke]
        var shapes: [ShapeObject]
        var textBoxes: [NoteTextBox]
        var images: [VeritasImageObject]
        var stickers: [StickerObject]
        var mediaEmbeds: [MediaEmbedObject]
        var tapes: [TapeStrip]
        var mindMaps: [VeritasMindMapObject]
        var pins: [VeritasPinObject]
    }

    private var cachedLasso: LassoBundle?
    private var cachedTextBox: NoteTextBox?
    private var cachedLinkedExcerpt: LinkedExcerptPayload?
    private var didAttemptLassoRestore = false
    private var didAttemptTextBoxRestore = false
    private var didAttemptExcerptRestore = false
    var lastTextDocCursorYByDocID: [UUID: Double] = [:]

    var linkedExcerptPayload: LinkedExcerptPayload? {
        get {
            if let cachedLinkedExcerpt { return cachedLinkedExcerpt }
            guard !didAttemptExcerptRestore else { return nil }
            didAttemptExcerptRestore = true
            guard UIPasteboard.general.contains(pasteboardTypes: [Self.linkedExcerptPasteboardType]),
                  let data = UIPasteboard.general.data(forPasteboardType: Self.linkedExcerptPasteboardType),
                  let decoded = try? JSONDecoder().decode(LinkedExcerptPayload.self, from: data) else {
                return nil
            }
            cachedLinkedExcerpt = decoded
            return decoded
        }
        set {
            cachedLinkedExcerpt = newValue
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                UIPasteboard.general.setData(data, forPasteboardType: Self.linkedExcerptPasteboardType)
            } else if newValue == nil {
                UIPasteboard.general.items = UIPasteboard.general.items.compactMap { item in
                    var item = item
                    item.removeValue(forKey: Self.linkedExcerptPasteboardType)
                    return item
                }
            }
        }
    }

    var lassoPayload: LassoBundle? {
        get {
            if let cachedLasso { return cachedLasso }
            guard !didAttemptLassoRestore else { return nil }
            didAttemptLassoRestore = true
            guard UIPasteboard.general.contains(pasteboardTypes: [Self.lassoBundlePasteboardType]),
                  let data = UIPasteboard.general.data(forPasteboardType: Self.lassoBundlePasteboardType),
                  let decoded = try? JSONDecoder().decode(LassoBundle.self, from: data) else {
                return nil
            }
            cachedLasso = decoded
            return decoded
        }
        set {
            cachedLasso = newValue
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                UIPasteboard.general.setData(data, forPasteboardType: Self.lassoBundlePasteboardType)
            } else if newValue == nil {
                UIPasteboard.general.items = UIPasteboard.general.items.compactMap { item in
                    var item = item
                    item.removeValue(forKey: Self.lassoBundlePasteboardType)
                    return item
                }
            }
        }
    }

    var textBoxPayload: NoteTextBox? {
        get {
            if let cachedTextBox { return cachedTextBox }
            guard !didAttemptTextBoxRestore else { return nil }
            didAttemptTextBoxRestore = true
            guard UIPasteboard.general.contains(pasteboardTypes: [Self.textBoxPasteboardType]),
                  let data = UIPasteboard.general.data(forPasteboardType: Self.textBoxPasteboardType),
                  let decoded = try? JSONDecoder().decode(NoteTextBox.self, from: data) else {
                return nil
            }
            cachedTextBox = decoded
            return decoded
        }
        set {
            cachedTextBox = newValue
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                UIPasteboard.general.setData(data, forPasteboardType: Self.textBoxPasteboardType)
            } else if newValue == nil {
                UIPasteboard.general.items = UIPasteboard.general.items.compactMap { item in
                    var item = item
                    item.removeValue(forKey: Self.textBoxPasteboardType)
                    return item
                }
            }
        }
    }
}

/// Insert-space divider direction shown by the Add Space tool.
enum SpaceDividerDirection: String, CaseIterable, Identifiable {
    case down = "Down"
    case up = "Up"
    case right = "Right"
    case left = "Left"

    var id: String { rawValue }
    var isHorizontal: Bool { self == .down || self == .up }
    var systemImage: String {
        switch self {
        case .down: return "arrow.down.to.line"
        case .up: return "arrow.up.to.line"
        case .right: return "arrow.right.to.line"
        case .left: return "arrow.left.to.line"
        }
    }
}

/// Primary Veritas note editor hosting the 240Hz UIKit+Metal vector ink engine,
/// layered Paper Fill -> Vector PDF -> Procedural Patterns/Shapes/Tape -> Metal Ink,
/// 4-edge dockable dual-tier toolbar, live Shape/Lasso manipulation, interactive full-screen Ruler
/// with straight-edge snapping, UIKit UITextView Type tool, multi-note split view, and Vision OCR search.
public struct NoteEditorView: View {
    @Binding public var document: VeritasDocument
    @Binding public var settings: VeritasSettings
    @Binding public var calibrationPreset: InkCalibrationPreset
    public let store: VeritasLibraryStore
    public let ocrIndexer: VisionOCRIndexer
    @ObservedObject public var audioManager: AudioSyncManager
    public let allSummaries: [NoteCardSummary]
    public let onSaveDocument: (VeritasDocument) -> Void
    public let onDismissWithDocument: (VeritasDocument) -> Void
    public let onOpenSettings: () -> Void
    public let initialSearchJump: (pageIndex: Int, normRect: RectD)?

    // Tool & canvas state
    @State private var activeTool: ActiveEditorTool = .fountain
    @State private var previousInkTool: ActiveEditorTool = .fountain
    @State private var spaceDividerDirection: SpaceDividerDirection = .down
    @State private var spaceDividerCanvasPoint: Vec2?
    @State private var spaceDividerDragDelta: Double = 0
    @State private var isDraggingSpaceDivider = false
    @State private var eraserMode: EraserMode = ToolbarToolStyleState.loadPersistedEraserMode()
    @State private var eraserRadius: Double = ToolbarToolStyleState.loadPersistedEraserRadius()
    // Last-used tool settings are loaded from UserDefaults so pen/pencil/
    // highlighter/shape/tape/pointer choices survive canvas switches and app
    // relaunches (saved on change in attachLifecycleHooks).
    @State private var styleState = ToolbarToolStyleState.loadPersisted()
    @State private var viewport = CanvasViewportTransform(offset: CGPoint(x: 80, y: 92), zoom: 1.0)
    @State private var currentPageIndex: Int = 0
    @State private var spatialIndex = SpatialStrokeIndex()
    /// Bumped whenever the Page Drawer structurally edits the document
    /// (reorder/delete/clear/paste). The Metal ink layer watches this nonce and
    /// forces a redraw even if the `modifiedAt` diff were ever missed, so the
    /// live canvas can never keep showing pre-edit ink positions.
    @State private var canvasStructureNonce = 0

    // Ruler state
    @State private var rulerCenter: CGPoint = CGPoint(x: 512, y: 384)
    @State private var rulerAngleDegrees: Double = 0.0
    @State private var rulerUnit: RulerUnit = .cm
    @State private var containerSize: CGSize = CGSize(width: 1024, height: 768)

    private struct EditorUndoSnapshot {
        let document: VeritasDocument
        let lassoStrokeIDs: [UUID]
        let lassoShapeIDs: [UUID]
        let lassoTextBoxIDs: [UUID]
        let lassoImageIDs: [UUID]
        let lassoStickerIDs: [UUID]
        let lassoMediaIDs: [UUID]
        let lassoTapeIDs: [UUID]
        let lassoPolygon: [Vec2]
        let lassoRect: RectD
        let estimatedBytes: Int
    }

    // History stacks (2-finger Undo / 3-finger Redo — syncs Lasso selection bounds too!)
    @State private var undoStack: [EditorUndoSnapshot] = []
    @State private var redoStack: [EditorUndoSnapshot] = []
    @State private var didExplicitlyDismiss = false

    // Drawers, popovers & overlays
    @State private var showPageManager = false
    /// Page & Media Drawer for the RIGHT split pane (presented inside SecondarySplitPaneView).
    @State private var showSplitPageManager = false
    @State private var showNoteSwitcher = false
    @State private var isScrubbingPages = false
    // Jump-to-page typing input (opened from the "Page X of Y" pill or a
    // double-tap on the scrollbar page badge).
    @State private var showJumpToPage = false
    @State private var jumpToPageText = ""
    @FocusState private var jumpToPageFieldFocused: Bool
    @State private var pagesViewMode: PagesViewMode = .editing
    @State private var pagesReaderAnnotating = false
    @State private var secondaryDocument: VeritasDocument?
    @State private var showCalibrationHUD = false
    @State private var showPaperTemplateSheet = false
    @State private var showPDFImportPicker = false
    @State private var showInsertActionDialog = false
    @State private var showPhotoPicker = false
    @State private var showImageFilePicker = false
    @State private var showDocumentScanner = false
    @State private var showStickerDrawer = false
    @State private var showEmbedArticleAlert = false
    @State private var showEmbedVideoSheet = false
    @State private var embedArticleTitleInput = ""
    @State private var embedArticleURLInput = ""
    @State private var embedVideoURLInput = ""
    @State private var embedVideoTitleInput = ""
    @State private var showVideoFilePicker = false
    @State private var activeWebArticleEmbed: MediaEmbedObject?
    @State private var activeVideoEmbed: MediaEmbedObject?
    @State private var selectedImageID: UUID?
    @State private var selectedStickerID: UUID?
    @State private var selectedMediaEmbedID: UUID?
    @State private var selectedWhiteboardPDFPageID: UUID?
    @State private var liveWhiteboardPDFRect: (id: UUID, rect: RectD)?
    @State private var committedWhiteboardPDFOverrides: [UUID: RectD] = [:]
    @State private var pdfDragStartRect: RectD?
    @State private var liveStickerTransform: (id: UUID, rect: RectD)?
    @State private var committedStickerOverrides: [UUID: RectD] = [:]
    @State private var committedTextBoxOverrides: [UUID: RectD] = [:]
    @State private var directDraggedStickerID: UUID?
    @State private var directStickerDragDelta: Vec2 = .zero
    @State private var imageDragStartRect: RectD?
    @State private var showInNoteSearch = false
    @State private var searchQuery = ""
    @State private var searchHits: [HandwritingSearchHit] = []
    @State private var selectedSearchHitIndex: Int = 0
    @State private var highlightedHitRect: (pageIndex: Int, normRect: RectD)?
    @State private var lassoPDFRegion: (pageIndex: Int, canvasRect: RectD)? = nil
    @State private var pendingTextBoxWordSelect: (boxID: UUID, trigger: RichTextWordSelectionTrigger)? = nil
    @State private var pdfWordSelection: PDFAndExportManager.PDFWordSelectionMatch? = nil
    @State private var pdfWordExpandedToLine: Bool = false
    @State private var backlinksByPage: [Int: [VeritasLibraryStore.VeritasBacklinkReference]] = [:]
    @State private var showBacklinksPopover = false
    @State private var splitHighlightJump: (nonce: UUID, noteID: UUID, pageIndex: Int, normRect: RectD)? = nil
    @State private var pendingDeepLinkJump: (noteID: UUID, pageIndex: Int, normRect: RectD)? = nil
    @State private var sharePDFURL: URL?
    @State private var hideNewNoteQuickBar = false

    // Interactive Shape selection & editing (`Tools.mp4` + `23-32-08_1.mp4`)
    @State private var selectedShapeID: UUID?
    @State private var editingShapeLabelID: UUID?
    @State private var shapeDragStartRect: RectD?
    @State private var shapeDragStartVertices: [Vec2]?
    @State private var shapeRotateStartAngle: Double?
    @State private var liveShapeTransform: (id: UUID, rect: RectD, rotation: Double)?
    @State private var liveArrowTransform: (id: UUID, start: Vec2, end: Vec2, control: Vec2?)?
    @State private var arrowDragStart: (start: Vec2, end: Vec2, control: Vec2?)?

    // Eraser gesture batching (1 undo + 1 async save per swipe -> zero lag)
    @State private var hasPushedUndoInEraseGesture = false
    @State private var didEraseMutateDocument = false
    @State private var activePartialEraseMaskIndexByShape: [UUID: Int] = [:]

    // Lasso selection box & translation (`Tools.mp4` + `23-45-43_1.mp4`)
    enum LassoCombineMode {
        case replace, add, subtract
    }
    @State private var lassoCombineMode: LassoCombineMode = .replace
    @State private var lassoSelectedStrokeIDs: [UUID] = []
    @State private var lassoSelectedShapeIDs: [UUID] = []
    @State private var lassoSelectedTextBoxIDs: [UUID] = []
    @State private var lassoSelectedImageIDs: [UUID] = []
    @State private var lassoSelectedStickerIDs: [UUID] = []
    @State private var lassoSelectedMediaIDs: [UUID] = []
    @State private var lassoSelectedTapeIDs: [UUID] = []
    @State private var lassoSelectedPDFPageIDs: [UUID] = []
    @State private var lassoSelectedMindMapIDs: [UUID] = []
    @State private var lassoSelectedPinIDs: [UUID] = []
    @State private var lassoSelectedTableIDs: [UUID] = []
    @State private var lassoSelectionPolygon: [Vec2] = []
    @State private var lassoSelectionRect: RectD = .zero
    @State private var lassoDragTranslationCanvas: Vec2 = .zero
    @State private var alignmentKeyObjectID: UUID? = nil
    @State private var isKeyObjectAlignmentMode: Bool = false
    // Lasso resize anchors: drag a selection corner to scale the whole
    // selection about the opposite corner (same handles as element transforms).
    @State private var lassoResizeStartRect: RectD?
    @State private var lassoResizeBasePolygon: [Vec2] = []
    @State private var lassoResizeSnapshot: CanvasSelectionTransforms.ScaleSnapshot?
    @State private var lassoResizeCorner: (CGFloat, CGFloat)?
    private var copiedLassoPayload: VeritasEditorClipboard.LassoBundle? {
        get { VeritasEditorClipboard.shared.lassoPayload }
        nonmutating set { VeritasEditorClipboard.shared.lassoPayload = newValue }
    }
    @State private var pendingPasteCanvasPoint: Vec2? = nil
    @State private var showLassoStylePopover = false
    @State private var lassoStrokeWidthSlider: Double = 3.1875
    @State private var lassoCustomColor: Color = .blue
    @State private var hasPushedLassoStyleUndo = false
    @State private var lassoFillOpacity: Double = 1.0
    @State private var lassoCustomFillColor: Color = .blue
    @State private var hasPushedLassoFillUndo = false
    @State private var lassoTapeWidthSlider: Double = 24.0
    @State private var hasPushedLassoTapeWidthUndo = false
    @State private var lassoCommittedShapeOverrides: [UUID: ShapeObject] = [:]
    @State private var focusedSplitPaneIsSecondary = false
    @State private var splitActionTargetsSecondary = false
    @State private var canSplitUndo = false
    @State private var canSplitRedo = false
    @State private var splitUndoNonce = 0
    @State private var splitRedoNonce = 0
    @State private var showShapeActionFillPopover = false
    @State private var showShapeActionStrokePopover = false
    @State private var hasPushedShapeStrokeUndo = false
    @State private var actionCustomFillColor: Color = .blue
    @State private var actionShapeFillOpacity: Double = 1.0
    @State private var hasPushedShapeFillUndo = false
    @State private var actionCustomStrokeColor: Color = .black
    @State private var actionShapeStrokeOpacity: Double = 1.0
    @State private var hasPushedShapeStrokeOpacityUndo = false
    @State private var showTextActionColorPopover = false
    @State private var actionCustomTextColor: Color = .black
    @State private var actionTextOpacity: Double = 1.0
    @State private var hasPushedTextOpacityUndo = false
    @State private var lassoStrokeOpacitySlider: Double = 1.0
    @State private var hasPushedLassoOpacityUndo = false
    @State private var showSendExcerptToPageSheet = false
    @State private var pendingExcerptSourceForPageSheet: (
        sourceDoc: VeritasDocument,
        sourceAssetDir: URL,
        kind: VeritasExcerptPullKind,
        pageIndex: Int,
        canvasRect: RectD,
        selectedBoxes: Set<UUID>,
        explicitText: String?,
        explicitImageFilename: String?,
        fromSecondary: Bool
    )? = nil
    @State private var sendExcerptTargetPageSelection: Int = 0
    enum LongPressTagTarget: Equatable {
        case page(UUID)
        case image(UUID)
        case sticker(UUID)
        case media(UUID)
    }
    @State private var longPressTagTarget: LongPressTagTarget? = nil
    @State private var longPressCustomTagDraft = ""
    @State private var splitSecondaryVisibleCenter: Vec2 = Vec2(300, 200)
    @State private var splitSecondaryPaneSize: CGSize = .zero
    @State private var splitSecondaryViewport: CanvasViewportTransform = CanvasViewportTransform(offset: CGPoint(x: 40, y: 70), zoom: 0.72)
    @State private var crossPaneDragActiveTargetIsSecondary: Bool? = nil
    @State private var crossPaneDragLabel: String = "Drop to Pull Linked Excerpt"
    @State private var isConvertingHandwriting = false
    @State private var hasAppliedInitialCentering = false
    @State private var hasAppliedInitialSearchJump = false
    @State private var userHasManuallyNavigated = false
    @State private var viewportSyncTick: Int = 0
    @ObservedObject private var modifierTracker = VeritasFingerModifierTracker.shared

    private static let allSystemFontFamilies: [String] = {
        var fams = UIFont.familyNames
        if !fams.contains("Inter") { fams.append("Inter") }
        return fams.sorted()
    }()

    // Native UITextView Text Box editor state & clipboard
    @State private var selectedTextBoxID: UUID?
    @State private var editingTextBoxID: UUID?
    private var copiedTextBoxPayload: NoteTextBox? {
        get { VeritasEditorClipboard.shared.textBoxPayload }
        nonmutating set { VeritasEditorClipboard.shared.textBoxPayload = newValue }
    }
    @State private var showTextFontPopover = false
    @State private var fontSearchQuery = ""
    @State private var textBoxWidthDragStart: (id: UUID, width: Double)?

    // Audio playback / transcript sheet
    @State private var showAudioSheet = false
    @State private var toastMessage: String?
    @State private var toolbarDockDropTarget: ToolbarDockEdge? = nil

    // Apple Pencil Pro Squeeze Arch Menu
    @State private var showSqueezeArchMenu = false
    @State private var squeezeArchAnchorPoint: CGPoint = .zero
    @State private var lastPencilSqueezeAt: Date = .distantPast

    // Floating Calculator, Compass, Tables, Mind Maps & Pins
    @State private var showCalculator = false
    @State private var showCompassOverlay = false
    @State private var compassCenterCanvas: Vec2 = Vec2(306, 360)
    @State private var compassRadiusCanvas: Double = RulerUnit.cm.pointsPerUnit * 3.0
    @State private var showPinsPanel = false
    @State private var editingPinID: UUID?
    @State private var selectedTableID: UUID?
    @State private var editingTableCell: VeritasTableCellSelection?
    @State private var selectedMindMapNodeRef: VeritasMindMapNodeSelection?
    @State private var longPressCanvasMenuPoint: Vec2?

    @Environment(\.colorScheme) private var systemColorScheme
    @Environment(\.scenePhase) private var scenePhase

    public init(
        document: Binding<VeritasDocument>,
        settings: Binding<VeritasSettings>,
        calibrationPreset: Binding<InkCalibrationPreset>,
        store: VeritasLibraryStore,
        ocrIndexer: VisionOCRIndexer,
        audioManager: AudioSyncManager,
        allSummaries: [NoteCardSummary],
        onSaveDocument: @escaping (VeritasDocument) -> Void,
        onDismissWithDocument: @escaping (VeritasDocument) -> Void,
        onOpenSettings: @escaping () -> Void,
        initialSearchJump: (pageIndex: Int, normRect: RectD)? = nil
    ) {
        self._document = document
        self._settings = settings
        self._calibrationPreset = calibrationPreset
        self.store = store
        self.ocrIndexer = ocrIndexer
        self.audioManager = audioManager
        self.allSummaries = allSummaries
        self.onSaveDocument = onSaveDocument
        self.onDismissWithDocument = onDismissWithDocument
        self.onOpenSettings = onOpenSettings
        self.initialSearchJump = initialSearchJump
    }

    private var palette: VeritasThemePalette {
        let effectiveTheme: VeritasThemeID
        if settings.matchSystemAppearance {
            effectiveTheme = (systemColorScheme == .dark) ? .coreDark : .coreLight
        } else {
            effectiveTheme = settings.theme
        }
        return VeritasThemePalette.palette(for: effectiveTheme)
    }

    private var assetDirectory: URL {
        store.assetDirectory(for: document.id)
    }

    private var activeStrokeColor: ColorRGBA {
        switch activeTool {
        case .pencil: return styleState.pencilColor
        case .highlighter: return styleState.highlighterColor
        case .shapes: return styleState.shapeStrokeColor
        default: return styleState.penColor
        }
    }

    private var activeStrokeWidth: Double {
        switch activeTool {
        case .pencil: return styleState.pencilWidth
        case .highlighter: return styleState.highlighterWidth
        case .shapes: return styleState.shapeStrokeWidth
        case .pointer: return styleState.pointerWidth
        default: return styleState.penWidth
        }
    }

    private var currentRulerGeometry: ActiveRulerGeometry? {
        guard activeTool == .ruler || showRulerAlongsideTools else { return nil }
        return RulerOverlayView.edgeGeometry(
            center: rulerCenter,
            angleDegrees: rulerAngleDegrees,
            viewport: viewport,
            containerSize: containerSize
        )
    }

    private var currentCompassGeometry: ActiveCompassGeometry? {
        guard showCompassOverlay else { return nil }
        return ActiveCompassGeometry(
            center: compassCenterCanvas,
            radius: compassRadiusCanvas,
            snapThresholdCanvas: 24.0 / max(Double(viewport.zoom), 0.25)
        )
    }

    @State private var showRulerPersistent = false
    private var showRulerAlongsideTools: Bool { showRulerPersistent }

    private var shiftedLassoRect: RectD? {
        guard hasLassoSelection, lassoSelectionRect.width > 0, lassoSelectionRect.height > 0 else { return nil }
        return RectD(
            x: lassoSelectionRect.x + lassoDragTranslationCanvas.x,
            y: lassoSelectionRect.y + lassoDragTranslationCanvas.y,
            width: lassoSelectionRect.width,
            height: lassoSelectionRect.height
        )
    }

    private var shiftedLassoPolygon: [Vec2] {
        guard hasLassoSelection, lassoSelectionPolygon.count >= 3 else { return [] }
        return lassoSelectionPolygon.map { $0 + lassoDragTranslationCanvas }
    }

    public var body: some View {
        let base = GeometryReader { rootGeo in
            ZStack {
                splitPaneContainerView
                    .frame(width: rootGeo.size.width, height: rootGeo.size.height)
                if isDualCanvasSplit {
                    unifiedSplitChromeOverlay(rootSize: rootGeo.size)
                        .frame(width: rootGeo.size.width, height: rootGeo.size.height)
                }
                if let targetIsSec = crossPaneDragActiveTargetIsSecondary {
                    HStack(spacing: 0) {
                        if targetIsSec {
                            Spacer()
                                .frame(width: rootGeo.size.width * 0.5)
                        }
                        ZStack {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(palette.accentBadgeBackground, style: StrokeStyle(lineWidth: 2.5, dash: [8, 5]))
                                .background(palette.accentBadgeBackground.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .padding(10)
                            Label(crossPaneDragLabel, systemImage: "arrow.down.doc.fill")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(palette.accentBadgeForeground)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(palette.accentBadgeBackground, in: Capsule())
                                .shadow(color: .black.opacity(0.24), radius: 8, y: 3)
                        }
                        .frame(width: rootGeo.size.width * 0.5, height: rootGeo.size.height)
                        if !targetIsSec {
                            Spacer()
                                .frame(width: rootGeo.size.width * 0.5)
                        }
                    }
                    .allowsHitTesting(false)
                    .zIndex(2800)
                }
                if pagesViewMode != .editing,
                   isPagedCanvas,
                   !document.pages.isEmpty,
                   !pagesReaderAnnotating {
                    PagesReaderOverlay(
                        document: document,
                        assetDirectory: assetDirectory,
                        palette: palette,
                        mode: pagesViewMode,
                        currentPage: $currentPageIndex,
                        onClose: { exitPagesViewMode() },
                        onAnnotate: {
                            pagesReaderAnnotating = true
                            jumpToPage(index: currentPageIndex)
                        }
                    )
                    .zIndex(3000)
                    .transition(.opacity)
                }
                if pagesViewMode != .editing && pagesReaderAnnotating {
                    VStack {
                        Spacer()
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                pagesReaderAnnotating = false
                            }
                        } label: {
                            Label(
                                pagesViewMode == .presentation ? "Resume Presentation" : "Resume Reading",
                                systemImage: "play.fill"
                            )
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(palette.accentBlue, in: Capsule())
                            .shadow(color: .black.opacity(0.2), radius: 6, y: 2)
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 92)
                    }
                    .zIndex(2500)
                }
            }
            .coordinateSpace(name: "RootSplitEditorSpace")
        }
        .ignoresSafeArea(.all, edges: .bottom)
        .background(palette.libraryBackground.ignoresSafeArea())
        .preferredColorScheme(palette.isDark ? .dark : .light)
        .statusBarHidden(!settings.showStatusBarInEditor)
        .sheet(isPresented: $showSendExcerptToPageSheet) {
            sendExcerptToPageSheetContent
        }
        return attachSecondarySheets(to: attachMediaSheets(to: attachLifecycleHooks(to: base)))
    }

    private var isDualCanvasSplit: Bool {
        guard let sec = secondaryDocument else { return false }
        return document.layoutMode != .textDocument && sec.layoutMode != .textDocument
    }

    /// True for every page-based canvas (single-page swipe and seamless
    /// vertical scroll). Infinite whiteboards and text notes are excluded, so
    /// page navigation/presentation chrome never appears there.
    private var isPagedCanvas: Bool {
        document.layoutMode != .whiteboard && document.layoutMode != .textDocument
    }

    @ViewBuilder
    private var splitPaneContainerView: some View {
        HStack(spacing: 2) {
            Group {
                if document.layoutMode == .textDocument {
                    LazyTypeErasedNode {
                        TextDocumentEditorView(
                            document: $document,
                            settings: $settings,
                            store: store,
                            ocrIndexer: ocrIndexer,
                            audioManager: audioManager,
                            palette: palette,
                            assetDirectory: assetDirectory,
                            hasNoteSwitcherTarget: !allSummaries.isEmpty,
                            onBack: { dismissPrimaryEditor() },
                            onToggleSwitcher: {
                                withAnimation(.spring(response: 0.28)) { showNoteSwitcher.toggle() }
                            },
                            onSaveDocument: { updated in onSaveDocument(updated) },
                            onOpenSettings: { onOpenSettings() },
                            onOpenTemplates: {
                                splitActionTargetsSecondary = false
                                showPaperTemplateSheet = true
                            },
                            onOpenAudioSheet: {
                                splitActionTargetsSecondary = false
                                showAudioSheet = true
                            },
                            onInsertPhotoLibrary: {
                                splitActionTargetsSecondary = false
                                showPhotoPicker = true
                            },
                            onInsertImageFile: {
                                splitActionTargetsSecondary = false
                                showImageFilePicker = true
                            },
                            onScanDocument: {
                                #if canImport(VisionKit) && !targetEnvironment(macCatalyst)
                                if VNDocumentCameraViewController.isSupported {
                                    splitActionTargetsSecondary = false
                                    showDocumentScanner = true
                                }
                                #endif
                            },
                            onExportPDF: { exportVectorPDFToShareSheet(fromSecondary: false) },
                            onExportVeritas: { exportVeritasNoteToShareSheet(fromSecondary: false) },
                            onOpenDeepLink: { link in navigateToDeepLink(link) },
                            onSendLinkedExcerptToOtherPane: secondaryDocument == nil ? nil : { payload in
                                insertLinkedExcerptPayloadFromPrimaryToSplit(payload)
                            }
                        )
                        .overlay {
                            if showNoteSwitcher {
                                noteSwitcherDrawerOverlay
                            }
                        }
                    }
                } else {
                    LazyTypeErasedNode {
                        primaryEditorCanvas
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(
                RoundedRectangle(cornerRadius: 2)
                    .stroke(secondaryDocument != nil && !focusedSplitPaneIsSecondary ? palette.accentBlue.opacity(0.45) : Color.clear, lineWidth: 2)
                    .allowsHitTesting(false)
            )
            if let secondaryBinding = secondaryDocumentBinding {
                Divider().overlay(palette.accentBlue)
                LazyTypeErasedNode {
                    SecondarySplitPaneView(
                        document: secondaryBinding,
                        settingsBinding: $settings,
                        store: store,
                        ocrIndexer: ocrIndexer,
                        audioManager: audioManager,
                        palette: palette,
                        contentMatchesTheme: settings.contentMatchesTheme,
                        assetDirectory: store.assetDirectory(for: secondaryBinding.wrappedValue.id),
                        stickersDirectory: store.stickersDirectory,
                        activeTool: activeTool,
                        eraserMode: eraserMode,
                        eraserRadius: eraserRadius,
                        activeColor: activeStrokeColor,
                        activeBaseWidth: activeStrokeWidth,
                        activeDashPattern: styleState.dashPattern,
                        activeNibAngle: styleState.calligraphyAngleDegrees * .pi / 180.0,
                        activeShapeKind: styleState.activeShapeKind,
                        activeShapeHasStroke: styleState.shapeHasStroke,
                        activeShapeFillColor: styleState.shapeFillColor,
                        activeTapeColor: styleState.tapeColor,
                        activeTapeThickness: styleState.tapeThickness,
                        activePointerColor: styleState.pointerColor,
                        activePointerHasTail: styleState.pointerHasTail,
                        lassoBoxMode: styleState.lassoBoxMode,
                        calibrationPreset: calibrationPreset,
                        settings: settings,
                        isPrimaryTextDoc: document.layoutMode == .textDocument,
                        isDualCanvasSplit: isDualCanvasSplit,
                        activeToolBinding: $activeTool,
                        isRulerVisibleBinding: $showRulerPersistent,
                        isCompassVisibleBinding: $showCompassOverlay,
                        eraserModeBinding: $eraserMode,
                        eraserRadiusBinding: $eraserRadius,
                        styleStateBinding: $styleState,
                        calibrationPresetBinding: $calibrationPreset,
                        isFocusedPane: focusedSplitPaneIsSecondary,
                        canUndoExternal: $canSplitUndo,
                        canRedoExternal: $canSplitRedo,
                        isPageDrawerPresented: $showSplitPageManager,
                        externalUndoTrigger: splitUndoNonce,
                        externalRedoTrigger: splitRedoNonce,
                        onFocusPane: {
                            focusedSplitPaneIsSecondary = true
                        },
                        onSaveDebounced: { updated in
                            ThumbnailMemoryCache.shared.invalidate(noteID: updated.id)
                            store.removeThumbnails(for: updated.id)
                            store.scheduleSaveDocument(updated, debounce: 0.35)
                        },
                        onOpenSettings: {
                            onOpenSettings()
                        },
                        onOpenTemplates: {
                            splitActionTargetsSecondary = true
                            showPaperTemplateSheet = true
                        },
                        onOpenAudioSheet: {
                            splitActionTargetsSecondary = true
                            showAudioSheet = true
                        },
                        onInsertPhotoLibrary: {
                            splitActionTargetsSecondary = true
                            showPhotoPicker = true
                        },
                        onInsertImageFile: {
                            splitActionTargetsSecondary = true
                            showImageFilePicker = true
                        },
                        onScanDocument: {
                            #if canImport(VisionKit) && !targetEnvironment(macCatalyst)
                            if VNDocumentCameraViewController.isSupported {
                                splitActionTargetsSecondary = true
                                showDocumentScanner = true
                            }
                            #endif
                        },
                        onExportPDF: {
                            exportVectorPDFToShareSheet(fromSecondary: true)
                        },
                        onExportVeritas: {
                            exportVeritasNoteToShareSheet(fromSecondary: true)
                        },
                        onPencilDoubleTap: {
                            focusedSplitPaneIsSecondary = true
                            togglePencilEraser()
                        },
                        onPencilSqueezePalette: { localPt, paneSize in
                            focusedSplitPaneIsSecondary = true
                            let pt = localPt ?? CGPoint(x: paneSize.width * 0.5, y: paneSize.height * 0.45)
                            togglePencilSqueezeArchMenu(at: CGPoint(x: pt.x + paneSize.width + 2, y: pt.y))
                        },
                        onSwapWithPrimary: {
                            swapPrimaryAndSecondaryDocuments()
                        },
                        onClose: {
                            closeSecondaryDocument()
                        },
                        onTapSyncedAudio: { offsetSeconds in
                            if audioManager.isRecording {
                                showToast("Recording active — stop recording to play synced audio")
                            } else {
                                showToast("Audio at \(Int(offsetSeconds))s")
                            }
                        },
                        onToast: { msg in
                            showToast(msg)
                        },
                        onOpenInsertActionDialog: {
                            // The press-and-hold menu's Media button on the right pane:
                            // route the shared insert dialog (and its pickers) to this pane.
                            splitActionTargetsSecondary = true
                            showInsertActionDialog = true
                        },
                        externalHighlightJump: (splitHighlightJump?.noteID == secondaryBinding.wrappedValue.id)
                            ? splitHighlightJump.map { ($0.nonce, $0.pageIndex, $0.normRect) }
                            : nil,
                        onOpenDeepLink: { link in
                            navigateToDeepLink(link)
                        },
                        onPullExcerptToOtherPane: { kind, pageIndex, canvasRect in
                            pullExcerptFromSplitToPrimary(kind: kind, pageIndex: pageIndex, canvasRect: canvasRect)
                        },
                        onJumpToBacklink: { ref in
                            navigateToBacklink(ref)
                        },
                        onBacklinksChanged: {
                            refreshBacklinks()
                        },
                        visibleCanvasCenterBinding: $splitSecondaryVisibleCenter,
                        paneSizeBinding: $splitSecondaryPaneSize,
                        viewportSnapshotBinding: $splitSecondaryViewport,
                        onCrossPaneDragUpdate: { rootPt, kindLabel in
                            let dividerX = max(120, containerSize.width)
                            if rootPt.x < dividerX {
                                crossPaneDragActiveTargetIsSecondary = false
                                crossPaneDragLabel = kindLabel
                            } else {
                                crossPaneDragActiveTargetIsSecondary = nil
                            }
                        },
                        onCrossPaneDropPayload: { payload, rootPt in
                            crossPaneDragActiveTargetIsSecondary = nil
                            let dividerX = max(120, containerSize.width)
                            guard rootPt == .zero || rootPt.x < dividerX else { return false }
                            let targetCanvasPt: Vec2? = (rootPt == .zero) ? nil : viewport.viewToCanvas(rootPt)
                            return insertLinkedExcerptPayloadFromSplitToPrimary(payload, canvasDropPoint: targetCanvasPt)
                        },
                        onCrossPaneCancel: {
                            crossPaneDragActiveTargetIsSecondary = nil
                        }
                    )
                }
                .id(secondaryBinding.wrappedValue.id)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func attachLifecycleHooks<V: View>(to content: V) -> some View {
        content
            .onAppear { handleEditorAppear() }
            .onDisappear { handleEditorDisappear() }
            .onChange(of: settings.keepScreenAwake) { _, awake in
                UIApplication.shared.isIdleTimerDisabled = awake
            }
            .onChange(of: document.paperColor) { _, _ in
                syncDefaultColorsToThemeIfNeeded()
                document.modifiedAt = Date()
                onSaveDocument(document)
            }
            .onChange(of: settings.contentMatchesTheme) { _, _ in
                syncDefaultColorsToThemeIfNeeded()
            }
            .onChange(of: document.id) { _, _ in
                handleDocumentIDChanged()
            }
            .onChange(of: showRulerPersistent) { _, shown in
                if shown {
                    rulerCenter = CGPoint(x: containerSize.width * 0.5, y: containerSize.height * 0.5)
                }
            }
            .onChange(of: showCompassOverlay) { _, shown in
                if shown && containerSize.width > 120 && containerSize.height > 120 {
                    compassCenterCanvas = viewport.viewToCanvas(CGPoint(x: containerSize.width * 0.5, y: containerSize.height * 0.45))
                    compassRadiusCanvas = max(RulerUnit.cm.pointsPerUnit, compassRadiusCanvas)
                }
            }
            .onChange(of: activeTool) { _, newTool in
                handleActiveToolChanged(newTool)
            }
            // Persist last-used tool settings across canvases & app sessions.
            .onChange(of: styleState) { _, newState in
                newState.persistToDefaults()
            }
            .onChange(of: eraserMode) { _, newMode in
                ToolbarToolStyleState.persistEraserMode(newMode)
            }
            .onChange(of: eraserRadius) { _, newRadius in
                ToolbarToolStyleState.persistEraserRadius(newRadius)
            }
            .onChange(of: selectedShapeID) { _, _ in
                showShapeActionFillPopover = false
                showShapeActionStrokePopover = false
                shapeDragStartRect = nil
                shapeRotateStartAngle = nil
                arrowDragStart = nil
            }
            .onChange(of: scenePhase) { _, phase in
                if phase != .active {
                    syncLastViewportToDocument(size: containerSize)
                    onSaveDocument(document)
                }
            }
            .task(id: viewportSyncTick) {
                guard viewportSyncTick > 0 else { return }
                try? await Task.sleep(nanoseconds: 850_000_000)
                guard !Task.isCancelled else { return }
                syncLastViewportToDocument(size: containerSize)
                store.scheduleSaveDocument(document, debounce: 0.15)
            }
    }

    private func attachMediaSheets<V: View>(to content: V) -> some View {
        content
            .confirmationDialog("Insert into Note", isPresented: $showInsertActionDialog, titleVisibility: .visible) {
                insertActionButtons
            }
            .sheet(isPresented: $showStickerDrawer) {
                VeritasStickerDrawerSheet(
                    stickersDirectory: store.stickersDirectory,
                    palette: palette,
                    onPickBuiltIn: { insertBuiltInSticker($0) },
                    onPickCustom: { insertCustomSticker($0) }
                )
            }
            .sheet(isPresented: $showEmbedArticleAlert) {
                EmbedWebArticleSheet(palette: palette) { urlStr, title in
                    insertMediaEmbed(kind: .webArticle, title: title, urlString: urlStr, assetFilename: nil, thumbFilename: nil)
                }
            }
            .sheet(isPresented: $showEmbedVideoSheet) {
                EmbedVideoSheet(
                    palette: palette,
                    onEmbedURL: { urlStr, title in
                        insertMediaEmbed(kind: .videoURL, title: title, urlString: urlStr, assetFilename: nil, thumbFilename: nil)
                    },
                    onPickPhotoVideo: { tempURL, title in
                        importLocalVideoIntoCurrentNote(url: tempURL, customTitle: title)
                    },
                    onBrowseFilesVideo: {
                        showVideoFilePicker = true
                    }
                )
            }
            .sheet(isPresented: $showVideoFilePicker) {
                VideoFileDocumentPicker { url in
                    importLocalVideoIntoCurrentNote(url: url, customTitle: url.deletingPathExtension().lastPathComponent)
                }
            }
            .sheet(item: $activeWebArticleEmbed) { embed in
                if let urlStr = embed.urlString, let url = URL(string: urlStr) {
                    EmbeddedWebViewerSheet(title: embed.title, url: url)
                } else {
                    Text("Invalid Article URL")
                }
            }
            .sheet(item: $activeVideoEmbed) { embed in
                if embed.kind == .videoFile, let assetName = embed.assetFilename {
                    EmbeddedAVPlayerSheet(title: embed.title, videoURL: PDFAndExportManager.resolveAssetURL(filename: assetName, assetDirectory: assetDirectory))
                } else if let urlStr = embed.urlString, let url = URL(string: urlStr) {
                    EmbeddedWebViewerSheet(title: embed.title, url: url)
                } else {
                    Text("Video unavailable")
                }
            }
    }

    private func attachSecondarySheets<V: View>(to content: V) -> some View {
        let useSecondary = splitActionTargetsSecondary && secondaryDocument != nil
        let targetDocBinding = useSecondary ? (secondaryDocumentBinding ?? $document) : $document
        let targetAssetDir = useSecondary ? store.assetDirectory(for: targetDocBinding.wrappedValue.id) : assetDirectory

        return content
            .sheet(isPresented: $showPaperTemplateSheet) {
                PaperTemplateConfigSheet(document: targetDocBinding, palette: palette)
                    .onDisappear {
                        if useSecondary {
                            if var sec = secondaryDocument {
                                sec.modifiedAt = Date()
                                secondaryDocument = sec
                                store.scheduleSaveDocument(sec, debounce: 0.15)
                            }
                            splitActionTargetsSecondary = false
                        } else {
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        }
                    }
            }
            .sheet(isPresented: $showAudioSheet) {
                AudioRecordingsSheet(
                    document: targetDocBinding,
                    assetDirectory: targetAssetDir,
                    audioManager: audioManager,
                    palette: palette,
                    onSave: {
                        if useSecondary {
                            if var sec = secondaryDocument {
                                sec.modifiedAt = Date()
                                secondaryDocument = sec
                                store.scheduleSaveDocument(sec, debounce: 0.15)
                            }
                        } else {
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        }
                    }
                )
                .onDisappear { splitActionTargetsSecondary = false }
            }
            .sheet(isPresented: $showPDFImportPicker) {
                PDFImportDocumentPicker { importPDFIntoCurrentNote(url: $0) }
            }
            .sheet(isPresented: $showPhotoPicker) {
                PhotoLibraryPickerView { images in
                    let toSec = splitActionTargetsSecondary && secondaryDocument != nil
                    for img in images { insertImageIntoCurrentNote(img, intoSecondary: toSec) }
                    splitActionTargetsSecondary = false
                }
            }
            .sheet(isPresented: $showImageFilePicker) {
                ImageFileDocumentPicker { url in
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    let toSec = splitActionTargetsSecondary && secondaryDocument != nil
                    if let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
                        insertImageIntoCurrentNote(img, intoSecondary: toSec)
                    }
                    splitActionTargetsSecondary = false
                    PDFAndExportManager.cleanupInboxDuplicateIfNeeded(url: url)
                }
            }
            #if canImport(VisionKit) && !targetEnvironment(macCatalyst)
            .fullScreenCover(isPresented: $showDocumentScanner) {
                DocumentCameraScannerView { scannedImages in
                    let toSec = splitActionTargetsSecondary && secondaryDocument != nil
                    for img in scannedImages { insertImageIntoCurrentNote(img, intoSecondary: toSec) }
                    splitActionTargetsSecondary = false
                }
            }
            #endif
            .sheet(item: Binding(
                get: { sharePDFURL.map { ShareURLItem(url: $0) } },
                set: { item in
                    if item == nil { sharePDFURL = nil }
                }
            )) { item in
                ActivityShareSheet(activityItems: [item.url])
            }
    }

    private func handleEditorAppear() {
        didExplicitlyDismiss = false
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenAwake
        spatialIndex.rebuild(from: document.strokes)
        syncDefaultColorsToThemeIfNeeded()
        let pdfPageCount = document.pages.filter { $0.pdfAssetFilename != nil }.count
        AppLogManager.shared.log(
            .info,
            category: "NOTE",
            "Opened note '\(document.title)' (pages=\(document.pages.count), pdfPages=\(pdfPageCount), strokes=\(document.strokes.count), shapes=\(document.shapes.count))"
        )
        if pdfPageCount > 0 {
            ocrIndexer.indexEntireDocument(document)
        }
        refreshBacklinks()
        hasAppliedInitialSearchJump = false
        if let jump = initialSearchJump {
            highlightedHitRect = jump
            if containerSize.width > 120 && containerSize.height > 120 {
                applyInitialSearchJumpIfNeeded(size: containerSize)
            }
        }
    }

    private func applyInitialSearchJumpIfNeeded(size: CGSize) {
        guard !hasAppliedInitialSearchJump,
              let jump = initialSearchJump,
              size.width > 120,
              size.height > 120 else { return }
        hasAppliedInitialSearchJump = true
        hasAppliedInitialCentering = true
        userHasManuallyNavigated = true
        highlightedHitRect = jump
        jumpToSearchTarget(
            pageIndex: jump.pageIndex,
            normRect: jump.normRect,
            containerSize: size,
            animated: false
        )
    }

    private func handleEditorDisappear() {
        syncLastViewportToDocument(size: containerSize)
        if !settings.keepScreenAwake {
            UIApplication.shared.isIdleTimerDisabled = false
        }
        if !didExplicitlyDismiss {
            onSaveDocument(document)
            ocrIndexer.indexEntireDocument(document)
        }
    }

    private func syncLastViewportToDocument(size: CGSize) {
        guard size.width > 120, size.height > 120 else { return }
        guard hasAppliedInitialCentering || hasAppliedInitialSearchJump || userHasManuallyNavigated else { return }
        let mid = viewport.viewToCanvas(CGPoint(x: size.width * 0.5, y: size.height * 0.45))
        document.lastViewportX = mid.x
        document.lastViewportY = mid.y
        document.lastViewportZoom = Double(viewport.zoom)
    }

    private func restoreSavedViewportIfAvailable(size: CGSize) -> Bool {
        guard size.width > 120, size.height > 120,
              let cx = document.lastViewportX,
              let cy = document.lastViewportY,
              let savedZoom = document.lastViewportZoom,
              savedZoom > 0.05 else {
            return false
        }
        let z = CGFloat(min(max(savedZoom, 0.10), 10.0))
        let ox = size.width * 0.5 - CGFloat(cx) * z
        let oy = size.height * 0.45 - CGFloat(cy) * z
        viewport = clampedViewport(
            CanvasViewportTransform(offset: CGPoint(x: ox, y: oy), zoom: z),
            containerWidth: size.width
        )
        if document.layoutMode != .whiteboard {
            currentPageIndex = pageIndex(at: Vec2(cx, cy))
        }
        return true
    }

    private func handleDocumentIDChanged() {
        viewportSyncTick = 0
        undoStack.removeAll()
        redoStack.removeAll()
        selectedShapeID = nil
        editingShapeLabelID = nil
        liveShapeTransform = nil
        liveArrowTransform = nil
        arrowDragStart = nil
        selectedTextBoxID = nil
        editingTextBoxID = nil
        clearLassoSelection()
        refreshBacklinks()
        spatialIndex.rebuild(from: document.strokes)
        hasAppliedInitialCentering = false
        hasAppliedInitialSearchJump = false
        userHasManuallyNavigated = false
        if let pending = pendingDeepLinkJump, pending.noteID == document.id, containerSize.width > 120, containerSize.height > 120 {
            pendingDeepLinkJump = nil
            hasAppliedInitialSearchJump = true
            hasAppliedInitialCentering = true
            userHasManuallyNavigated = true
            jumpToSearchTarget(pageIndex: pending.pageIndex, normRect: pending.normRect, containerSize: containerSize, animated: false)
        } else if initialSearchJump != nil, containerSize.width > 120, containerSize.height > 120 {
            applyInitialSearchJumpIfNeeded(size: containerSize)
        } else if restoreSavedViewportIfAvailable(size: containerSize) {
            hasAppliedInitialCentering = true
            userHasManuallyNavigated = true
        } else {
            centerDocumentInViewport(size: containerSize)
            hasAppliedInitialCentering = true
        }
    }

    private func handleActiveToolChanged(_ newTool: ActiveEditorTool) {
        if newTool == .addSpace {
            resetSpaceDividerPosition()
        } else {
            spaceDividerCanvasPoint = nil
            spaceDividerDragDelta = 0
            isDraggingSpaceDivider = false
        }
        if [.pen, .fountain, .pencil, .calligraphy, .highlighter].contains(newTool) {
            previousInkTool = newTool
        }
        if newTool != .shapes {
            selectedShapeID = nil
            editingShapeLabelID = nil
            liveShapeTransform = nil
            liveArrowTransform = nil
            arrowDragStart = nil
        }
        if newTool != .textBox {
            editingTextBoxID = nil
            selectedTextBoxID = nil
        }
        if newTool != .lasso {
            clearLassoSelection()
        }
        if newTool != .lasso && newTool != .shapes {
            selectedImageID = nil
        }
    }

    private func resetSpaceDividerPosition() {
        if document.layoutMode == .whiteboard, containerSize.width > 1, containerSize.height > 1 {
            let center = viewport.viewToCanvas(
                CGPoint(x: containerSize.width * 0.5, y: containerSize.height * 0.5)
            )
            spaceDividerCanvasPoint = center
        } else {
            let rect = pageBoundsRect(forPageIndex: currentPageIndex)
            spaceDividerCanvasPoint = Vec2(rect.x + rect.width * 0.5, rect.y + rect.height * 0.5)
        }
        spaceDividerDragDelta = 0
        isDraggingSpaceDivider = false
    }

    private func commitSpaceDividerDrag() {
        guard activeTool == .addSpace,
              let base = spaceDividerCanvasPoint else { return }
        let delta = spaceDividerDragDelta
        spaceDividerDragDelta = 0
        isDraggingSpaceDivider = false
        guard abs(delta) >= 2.0 else { return }

        pushUndoSnapshot()
        var updated = document
        let targetPage: Int? = updated.layoutMode == .whiteboard ? nil : currentPageIndex
        let horizontal = spaceDividerDirection.isHorizontal
        let dividerCoord = horizontal ? base.y : base.x

        func shouldShift(_ rect: RectD, pageIndex: Int) -> Bool {
            if let targetPage, pageIndex != targetPage { return false }
            switch spaceDividerDirection {
            case .down: return rect.minY >= dividerCoord
            case .up: return rect.maxY <= dividerCoord
            case .right: return rect.minX >= dividerCoord
            case .left: return rect.maxX <= dividerCoord
            }
        }

        for i in updated.strokes.indices where shouldShift(updated.strokes[i].bounds, pageIndex: updated.strokes[i].pageIndex) {
            for s in updated.strokes[i].segments.indices {
                if horizontal {
                    updated.strokes[i].segments[s].p0.y += delta
                    updated.strokes[i].segments[s].cp1.y += delta
                    updated.strokes[i].segments[s].cp2.y += delta
                    updated.strokes[i].segments[s].p1.y += delta
                } else {
                    updated.strokes[i].segments[s].p0.x += delta
                    updated.strokes[i].segments[s].cp1.x += delta
                    updated.strokes[i].segments[s].cp2.x += delta
                    updated.strokes[i].segments[s].p1.x += delta
                }
            }
            updated.strokes[i].recomputeBounds()
        }
        for i in updated.shapes.indices where shouldShift(updated.shapes[i].rect, pageIndex: updated.shapes[i].pageIndex) {
            if horizontal {
                updated.shapes[i].rect.y += delta
                if let p = updated.shapes[i].lineStart { updated.shapes[i].lineStart = Vec2(p.x, p.y + delta) }
                if let p = updated.shapes[i].lineEnd { updated.shapes[i].lineEnd = Vec2(p.x, p.y + delta) }
                if let p = updated.shapes[i].controlPoint { updated.shapes[i].controlPoint = Vec2(p.x, p.y + delta) }
            } else {
                updated.shapes[i].rect.x += delta
                if let p = updated.shapes[i].lineStart { updated.shapes[i].lineStart = Vec2(p.x + delta, p.y) }
                if let p = updated.shapes[i].lineEnd { updated.shapes[i].lineEnd = Vec2(p.x + delta, p.y) }
                if let p = updated.shapes[i].controlPoint { updated.shapes[i].controlPoint = Vec2(p.x + delta, p.y) }
            }
            for eIdx in updated.shapes[i].erasedPaths.indices {
                if horizontal {
                    updated.shapes[i].erasedPaths[eIdx].points = updated.shapes[i].erasedPaths[eIdx].points.map { Vec2($0.x, $0.y + delta) }
                } else {
                    updated.shapes[i].erasedPaths[eIdx].points = updated.shapes[i].erasedPaths[eIdx].points.map { Vec2($0.x + delta, $0.y) }
                }
            }
        }
        for i in updated.textBoxes.indices where shouldShift(updated.textBoxes[i].rect, pageIndex: updated.textBoxes[i].pageIndex) {
            if horizontal { updated.textBoxes[i].rect.y += delta } else { updated.textBoxes[i].rect.x += delta }
        }
        for i in updated.images.indices where shouldShift(updated.images[i].rect, pageIndex: updated.images[i].pageIndex) {
            if horizontal { updated.images[i].rect.y += delta } else { updated.images[i].rect.x += delta }
        }
        for i in updated.stickers.indices where shouldShift(updated.stickers[i].rect, pageIndex: updated.stickers[i].pageIndex) {
            if horizontal { updated.stickers[i].rect.y += delta } else { updated.stickers[i].rect.x += delta }
        }
        for i in updated.mediaEmbeds.indices where shouldShift(updated.mediaEmbeds[i].rect, pageIndex: updated.mediaEmbeds[i].pageIndex) {
            if horizontal { updated.mediaEmbeds[i].rect.y += delta } else { updated.mediaEmbeds[i].rect.x += delta }
        }
        for i in updated.tables.indices where shouldShift(updated.tables[i].rect, pageIndex: updated.tables[i].pageIndex) {
            if horizontal { updated.tables[i].rect.y += delta } else { updated.tables[i].rect.x += delta }
        }
        for i in updated.tapes.indices {
            let rect = tapeBounds(updated.tapes[i])
            guard shouldShift(rect, pageIndex: updated.tapes[i].pageIndex) else { continue }
            if horizontal {
                updated.tapes[i].start.y += delta
                updated.tapes[i].end.y += delta
                updated.tapes[i].points = updated.tapes[i].points.map { Vec2($0.x, $0.y + delta) }
            } else {
                updated.tapes[i].start.x += delta
                updated.tapes[i].end.x += delta
                updated.tapes[i].points = updated.tapes[i].points.map { Vec2($0.x + delta, $0.y) }
            }
        }
        for i in updated.mindMaps.indices {
            guard targetPage == nil || updated.mindMaps[i].pageIndex == targetPage else { continue }
            let xs = updated.mindMaps[i].nodes.map(\.position.x)
            let ys = updated.mindMaps[i].nodes.map(\.position.y)
            guard let minX = xs.min(), let maxX = xs.max(),
                  let minY = ys.min(), let maxY = ys.max() else { continue }
            let mapRect = RectD(
                x: minX - 58,
                y: minY - 18,
                width: max(1, maxX - minX + 116),
                height: max(1, maxY - minY + 36)
            )
            guard shouldShift(mapRect, pageIndex: updated.mindMaps[i].pageIndex) else { continue }
            for n in updated.mindMaps[i].nodes.indices {
                if horizontal { updated.mindMaps[i].nodes[n].position.y += delta }
                else { updated.mindMaps[i].nodes[n].position.x += delta }
            }
        }
        for i in updated.pins.indices where shouldShift(RectD(x: updated.pins[i].position.x, y: updated.pins[i].position.y, width: 1, height: 1), pageIndex: updated.pins[i].pageIndex) {
            if horizontal { updated.pins[i].position.y += delta } else { updated.pins[i].position.x += delta }
        }
        if updated.layoutMode == .whiteboard {
            for i in updated.pages.indices where updated.pages[i].pdfAssetFilename != nil {
                let pageRect = RectD(
                    x: updated.pages[i].originX ?? 0,
                    y: updated.pages[i].originY ?? 0,
                    width: updated.pages[i].width,
                    height: updated.pages[i].height
                )
                guard shouldShift(pageRect, pageIndex: updated.pages[i].index) else { continue }
                if horizontal { updated.pages[i].originY = (updated.pages[i].originY ?? 0) + delta }
                else { updated.pages[i].originX = (updated.pages[i].originX ?? 0) + delta }
            }
        }

        if updated.layoutMode != .whiteboard, !updated.pages.isEmpty {
            cascadePagesSpaceOverflow(in: &updated, startPage: currentPageIndex, horizontal: horizontal, delta: delta)
        }

        updated.modifiedAt = Date()
        document = updated
        spatialIndex.rebuild(from: updated.strokes)
        onSaveDocument(updated)
        spaceDividerCanvasPoint = Vec2(
            horizontal ? base.x : base.x + delta,
            horizontal ? base.y + delta : base.y
        )
        showToast("Added \(spaceDividerDirection.rawValue.lowercased()) space")
    }

    /// Ensures space-divider shifts on Pages canvases never leave strokes,
    /// text boxes, shapes, images, stickers, media, tables, tapes, mind maps,
    /// or pins straddling the 16pt inter-page gap or outside page bounds.
    private func cascadePagesSpaceOverflow(
        in doc: inout VeritasDocument,
        startPage: Int,
        horizontal: Bool,
        delta: Double
    ) {
        guard doc.layoutMode != .whiteboard, !doc.pages.isEmpty else { return }
        let margin = 8.0
        let topPad = 18.0

        func boundsForPage(_ idx: Int) -> RectD {
            var y = 0.0
            let safeIdx = max(0, min(idx, doc.pages.count - 1))
            for i in 0..<safeIdx {
                y += doc.pages[i].height + 16.0
            }
            let p = doc.pages[safeIdx]
            return RectD(x: 0, y: y, width: p.width, height: p.height)
        }

        func mapRect(for map: VeritasMindMapObject) -> RectD? {
            let xs = map.nodes.map(\.position.x)
            let ys = map.nodes.map(\.position.y)
            guard let minX = xs.min(), let maxX = xs.max(),
                  let minY = ys.min(), let maxY = ys.max() else { return nil }
            return RectD(x: minX - 58, y: minY - 18, width: max(1, maxX - minX + 116), height: max(1, maxY - minY + 36))
        }

        func shiftStroke(_ idx: Int, dx: Double, dy: Double, newPage: Int) {
            if dx != 0 || dy != 0 {
                for s in doc.strokes[idx].segments.indices {
                    doc.strokes[idx].segments[s].p0.x += dx
                    doc.strokes[idx].segments[s].p0.y += dy
                    doc.strokes[idx].segments[s].cp1.x += dx
                    doc.strokes[idx].segments[s].cp1.y += dy
                    doc.strokes[idx].segments[s].cp2.x += dx
                    doc.strokes[idx].segments[s].cp2.y += dy
                    doc.strokes[idx].segments[s].p1.x += dx
                    doc.strokes[idx].segments[s].p1.y += dy
                }
                doc.strokes[idx].recomputeBounds()
            }
            doc.strokes[idx].pageIndex = newPage
        }

        func shiftShape(_ idx: Int, dx: Double, dy: Double, newPage: Int) {
            if dx != 0 || dy != 0 {
                doc.shapes[idx].rect.x += dx
                doc.shapes[idx].rect.y += dy
                if let p = doc.shapes[idx].lineStart { doc.shapes[idx].lineStart = Vec2(p.x + dx, p.y + dy) }
                if let p = doc.shapes[idx].lineEnd { doc.shapes[idx].lineEnd = Vec2(p.x + dx, p.y + dy) }
                if let p = doc.shapes[idx].controlPoint { doc.shapes[idx].controlPoint = Vec2(p.x + dx, p.y + dy) }
                for e in doc.shapes[idx].erasedPaths.indices {
                    doc.shapes[idx].erasedPaths[e].points = doc.shapes[idx].erasedPaths[e].points.map { Vec2($0.x + dx, $0.y + dy) }
                }
            }
            doc.shapes[idx].pageIndex = newPage
        }

        func shiftTape(_ idx: Int, dx: Double, dy: Double, newPage: Int) {
            if dx != 0 || dy != 0 {
                doc.tapes[idx].start.x += dx
                doc.tapes[idx].start.y += dy
                doc.tapes[idx].end.x += dx
                doc.tapes[idx].end.y += dy
                doc.tapes[idx].points = doc.tapes[idx].points.map { Vec2($0.x + dx, $0.y + dy) }
            }
            doc.tapes[idx].pageIndex = newPage
        }

        // If upward or horizontal drag clamped past top/side margin, clamp back onto current page cleanly.
        if !horizontal || delta < 0 {
            let b = boundsForPage(startPage)
            for i in doc.strokes.indices where doc.strokes[i].pageIndex == startPage {
                let r = doc.strokes[i].bounds
                var dx = 0.0, dy = 0.0
                if r.x < b.x + margin { dx = (b.x + margin) - r.x }
                else if r.maxX > b.maxX - margin && r.width <= b.width - margin * 2 { dx = (b.maxX - margin) - r.maxX }
                if r.y < b.y + margin { dy = (b.y + margin) - r.y }
                if dx != 0 || dy != 0 { shiftStroke(i, dx: dx, dy: dy, newPage: startPage) }
            }
            for i in doc.shapes.indices where doc.shapes[i].pageIndex == startPage {
                let c = clampedShapeRect(doc.shapes[i].rect, within: RectD(x: b.x + margin, y: b.y + margin, width: max(20, b.width - margin * 2), height: max(20, b.height - margin * 2)))
                shiftShape(i, dx: c.x - doc.shapes[i].rect.x, dy: c.y - doc.shapes[i].rect.y, newPage: startPage)
            }
            for i in doc.textBoxes.indices where doc.textBoxes[i].pageIndex == startPage {
                let c = clampedEmbedResizeRect(doc.textBoxes[i].rect, pageIndex: startPage, minWidth: 24, minHeight: 20, margin: margin)
                doc.textBoxes[i].rect.x = c.x
                doc.textBoxes[i].rect.y = min(max(b.y + margin, doc.textBoxes[i].rect.y), max(b.y + margin, b.maxY - margin - doc.textBoxes[i].rect.height))
            }
            for i in doc.images.indices where doc.images[i].pageIndex == startPage {
                let c = clampedShapeRect(doc.images[i].rect, within: RectD(x: b.x + margin, y: b.y + margin, width: max(20, b.width - margin * 2), height: max(20, b.height - margin * 2)))
                doc.images[i].rect = c
            }
            for i in doc.stickers.indices where doc.stickers[i].pageIndex == startPage {
                let c = clampedShapeRect(doc.stickers[i].rect, within: RectD(x: b.x + margin, y: b.y + margin, width: max(20, b.width - margin * 2), height: max(20, b.height - margin * 2)))
                doc.stickers[i].rect = c
            }
            for i in doc.mediaEmbeds.indices where doc.mediaEmbeds[i].pageIndex == startPage {
                let c = clampedShapeRect(doc.mediaEmbeds[i].rect, within: RectD(x: b.x + margin, y: b.y + margin, width: max(20, b.width - margin * 2), height: max(20, b.height - margin * 2)))
                doc.mediaEmbeds[i].rect = c
            }
            for i in doc.tables.indices where doc.tables[i].pageIndex == startPage {
                let c = clampedShapeRect(doc.tables[i].rect, within: RectD(x: b.x + margin, y: b.y + margin, width: max(20, b.width - margin * 2), height: max(20, b.height - margin * 2)))
                doc.tables[i].rect = c
            }
            for i in doc.pins.indices where doc.pins[i].pageIndex == startPage {
                doc.pins[i].position.x = min(max(b.x + margin, doc.pins[i].position.x), b.maxX - margin)
                doc.pins[i].position.y = min(max(b.y + margin, doc.pins[i].position.y), b.maxY - margin)
            }
        }

        guard horizontal && delta > 0 else { return }

        var p = max(0, startPage)
        var safetyPasses = 0
        while p < doc.pages.count && safetyPasses < 64 {
            safetyPasses += 1
            let pBounds = boundsForPage(p)
            let limitY = pBounds.maxY - margin

            var overflowMinY: Double? = nil
            func consider(_ r: RectD) {
                if r.maxY > limitY {
                    overflowMinY = overflowMinY.map { min($0, r.minY) } ?? r.minY
                }
            }

            for s in doc.strokes where s.pageIndex == p { consider(s.bounds) }
            for sh in doc.shapes where sh.pageIndex == p { consider(sh.rect) }
            for tb in doc.textBoxes where tb.pageIndex == p { consider(tb.rect) }
            for im in doc.images where im.pageIndex == p { consider(im.rect) }
            for st in doc.stickers where st.pageIndex == p { consider(st.rect) }
            for me in doc.mediaEmbeds where me.pageIndex == p { consider(me.rect) }
            for tb in doc.tables where tb.pageIndex == p { consider(tb.rect) }
            for tp in doc.tapes where tp.pageIndex == p { consider(tapeBounds(tp)) }
            for mm in doc.mindMaps where mm.pageIndex == p { if let mr = mapRect(for: mm) { consider(mr) } }
            for pn in doc.pins where pn.pageIndex == p { consider(RectD(x: pn.position.x - 10, y: pn.position.y - 10, width: 20, height: 20)) }

            guard let anchorMinY = overflowMinY else { break }

            // Keep same-line handwritten words / elements together when any
            // descender on that baseline crosses the bottom page limit.
            let lineGroupMinY = anchorMinY - 12.0
            func shouldMoveToNextPage(_ r: RectD) -> Bool {
                r.maxY > limitY || (r.minY >= lineGroupMinY && r.maxY > limitY - 16.0)
            }

            var sMove: [Int] = [], shMove: [Int] = [], tbMove: [Int] = []
            var imMove: [Int] = [], stMove: [Int] = [], meMove: [Int] = []
            var tblMove: [Int] = [], tpMove: [Int] = [], mmMove: [Int] = [], pnMove: [Int] = []
            var moveTop = Double.infinity
            var moveBottom = -Double.infinity

            func collect(_ r: RectD) {
                moveTop = min(moveTop, r.minY)
                moveBottom = max(moveBottom, r.maxY)
            }

            for i in doc.strokes.indices where doc.strokes[i].pageIndex == p && shouldMoveToNextPage(doc.strokes[i].bounds) {
                sMove.append(i); collect(doc.strokes[i].bounds)
            }
            for i in doc.shapes.indices where doc.shapes[i].pageIndex == p && shouldMoveToNextPage(doc.shapes[i].rect) {
                shMove.append(i); collect(doc.shapes[i].rect)
            }
            for i in doc.textBoxes.indices where doc.textBoxes[i].pageIndex == p && shouldMoveToNextPage(doc.textBoxes[i].rect) {
                tbMove.append(i); collect(doc.textBoxes[i].rect)
            }
            for i in doc.images.indices where doc.images[i].pageIndex == p && shouldMoveToNextPage(doc.images[i].rect) {
                imMove.append(i); collect(doc.images[i].rect)
            }
            for i in doc.stickers.indices where doc.stickers[i].pageIndex == p && shouldMoveToNextPage(doc.stickers[i].rect) {
                stMove.append(i); collect(doc.stickers[i].rect)
            }
            for i in doc.mediaEmbeds.indices where doc.mediaEmbeds[i].pageIndex == p && shouldMoveToNextPage(doc.mediaEmbeds[i].rect) {
                meMove.append(i); collect(doc.mediaEmbeds[i].rect)
            }
            for i in doc.tables.indices where doc.tables[i].pageIndex == p && shouldMoveToNextPage(doc.tables[i].rect) {
                tblMove.append(i); collect(doc.tables[i].rect)
            }
            for i in doc.tapes.indices where doc.tapes[i].pageIndex == p && shouldMoveToNextPage(tapeBounds(doc.tapes[i])) {
                tpMove.append(i); collect(tapeBounds(doc.tapes[i]))
            }
            for i in doc.mindMaps.indices where doc.mindMaps[i].pageIndex == p {
                if let mr = mapRect(for: doc.mindMaps[i]), shouldMoveToNextPage(mr) {
                    mmMove.append(i); collect(mr)
                }
            }
            for i in doc.pins.indices where doc.pins[i].pageIndex == p {
                let pr = RectD(x: doc.pins[i].position.x - 10, y: doc.pins[i].position.y - 10, width: 20, height: 20)
                if shouldMoveToNextPage(pr) { pnMove.append(i); collect(pr) }
            }

            guard moveTop.isFinite else { break }

            let nextPage = p + 1
            if nextPage >= doc.pages.count {
                let basePage = doc.pages[p]
                doc.pages.append(VeritasPage(index: doc.pages.count, width: basePage.width, height: basePage.height))
            }

            let nextBounds = boundsForPage(nextPage)
            let nextStartY = nextBounds.y + topPad
            let blockHeight = max(0, moveBottom - moveTop)

            // Shift existing content on nextPage downward if incoming block would collide with it.
            var existingNextMinY = Double.infinity
            for s in doc.strokes where s.pageIndex == nextPage { existingNextMinY = min(existingNextMinY, s.bounds.minY) }
            for sh in doc.shapes where sh.pageIndex == nextPage { existingNextMinY = min(existingNextMinY, sh.rect.minY) }
            for tb in doc.textBoxes where tb.pageIndex == nextPage { existingNextMinY = min(existingNextMinY, tb.rect.minY) }
            for im in doc.images where im.pageIndex == nextPage { existingNextMinY = min(existingNextMinY, im.rect.minY) }
            for st in doc.stickers where st.pageIndex == nextPage { existingNextMinY = min(existingNextMinY, st.rect.minY) }
            for me in doc.mediaEmbeds where me.pageIndex == nextPage { existingNextMinY = min(existingNextMinY, me.rect.minY) }
            for tbl in doc.tables where tbl.pageIndex == nextPage { existingNextMinY = min(existingNextMinY, tbl.rect.minY) }
            for tp in doc.tapes where tp.pageIndex == nextPage { existingNextMinY = min(existingNextMinY, tapeBounds(tp).minY) }
            for mm in doc.mindMaps where mm.pageIndex == nextPage { if let mr = mapRect(for: mm) { existingNextMinY = min(existingNextMinY, mr.minY) } }
            for pn in doc.pins where pn.pageIndex == nextPage { existingNextMinY = min(existingNextMinY, pn.position.y - 10) }

            let requiredClearY = nextStartY + blockHeight + 12.0
            if existingNextMinY.isFinite && existingNextMinY < requiredClearY {
                let pushDY = requiredClearY - existingNextMinY
                for i in doc.strokes.indices where doc.strokes[i].pageIndex == nextPage { shiftStroke(i, dx: 0, dy: pushDY, newPage: nextPage) }
                for i in doc.shapes.indices where doc.shapes[i].pageIndex == nextPage { shiftShape(i, dx: 0, dy: pushDY, newPage: nextPage) }
                for i in doc.textBoxes.indices where doc.textBoxes[i].pageIndex == nextPage { doc.textBoxes[i].rect.y += pushDY }
                for i in doc.images.indices where doc.images[i].pageIndex == nextPage { doc.images[i].rect.y += pushDY }
                for i in doc.stickers.indices where doc.stickers[i].pageIndex == nextPage { doc.stickers[i].rect.y += pushDY }
                for i in doc.mediaEmbeds.indices where doc.mediaEmbeds[i].pageIndex == nextPage { doc.mediaEmbeds[i].rect.y += pushDY }
                for i in doc.tables.indices where doc.tables[i].pageIndex == nextPage { doc.tables[i].rect.y += pushDY }
                for i in doc.tapes.indices where doc.tapes[i].pageIndex == nextPage { shiftTape(i, dx: 0, dy: pushDY, newPage: nextPage) }
                for i in doc.mindMaps.indices where doc.mindMaps[i].pageIndex == nextPage {
                    for n in doc.mindMaps[i].nodes.indices { doc.mindMaps[i].nodes[n].position.y += pushDY }
                }
                for i in doc.pins.indices where doc.pins[i].pageIndex == nextPage { doc.pins[i].position.y += pushDY }
            }

            // Move the overflowing elements cleanly onto nextPage (skipping the 16pt gap).
            let moveDY = nextStartY - moveTop
            for i in sMove { shiftStroke(i, dx: 0, dy: moveDY, newPage: nextPage) }
            for i in shMove { shiftShape(i, dx: 0, dy: moveDY, newPage: nextPage) }
            for i in tbMove {
                doc.textBoxes[i].rect.y += moveDY
                doc.textBoxes[i].pageIndex = nextPage
            }
            for i in imMove {
                doc.images[i].rect.y += moveDY
                doc.images[i].pageIndex = nextPage
            }
            for i in stMove {
                doc.stickers[i].rect.y += moveDY
                doc.stickers[i].pageIndex = nextPage
            }
            for i in meMove {
                doc.mediaEmbeds[i].rect.y += moveDY
                doc.mediaEmbeds[i].pageIndex = nextPage
            }
            for i in tblMove {
                doc.tables[i].rect.y += moveDY
                doc.tables[i].pageIndex = nextPage
            }
            for i in tpMove { shiftTape(i, dx: 0, dy: moveDY, newPage: nextPage) }
            for i in mmMove {
                for n in doc.mindMaps[i].nodes.indices { doc.mindMaps[i].nodes[n].position.y += moveDY }
                doc.mindMaps[i].pageIndex = nextPage
            }
            for i in pnMove {
                doc.pins[i].position.y += moveDY
                doc.pins[i].pageIndex = nextPage
            }

            p = nextPage
        }
    }

    private func tapeBounds(_ tape: TapeStrip) -> RectD {
        let pts = tape.pathPoints
        let xs = pts.map { $0.x }
        let ys = pts.map { $0.y }
        let minX = xs.min() ?? tape.start.x
        let maxX = xs.max() ?? tape.end.x
        let minY = ys.min() ?? tape.start.y
        let maxY = ys.max() ?? tape.end.y
        return RectD(x: minX, y: minY, width: max(1, maxX - minX), height: max(1, maxY - minY))
    }

    @ViewBuilder
    private func spaceDividerOverlay(containerSize: CGSize) -> some View {
        if activeTool == .addSpace, let base = spaceDividerCanvasPoint {
            let horizontal = spaceDividerDirection.isHorizontal
            let pageRect = pageBoundsRect(forPageIndex: currentPageIndex)
            let liveY = base.y + (horizontal ? spaceDividerDragDelta : 0)
            let liveX = base.x + (horizontal ? 0 : spaceDividerDragDelta)
            let isWhiteboard = document.layoutMode == .whiteboard
            let viewCenter = viewport.viewToCanvas(
                CGPoint(x: containerSize.width * 0.5, y: containerSize.height * 0.5)
            )
            let centerCanvas = Vec2(
                horizontal ? (isWhiteboard ? viewCenter.x : pageRect.x + pageRect.width * 0.5) : liveX,
                horizontal ? liveY : (isWhiteboard ? viewCenter.y : pageRect.y + pageRect.height * 0.5)
            )
            let centerView = viewport.canvasToView(centerCanvas)
            let lineLength = isWhiteboard
                ? (horizontal ? containerSize.width : containerSize.height)
                : CGFloat(horizontal ? pageRect.width : pageRect.height) * viewport.zoom

            ZStack {
                Capsule()
                    .fill(palette.accentBlue.opacity(isDraggingSpaceDivider ? 0.95 : 0.72))
                    .frame(width: horizontal ? max(60, lineLength) : 3, height: horizontal ? 3 : max(60, lineLength))
                    .shadow(color: palette.accentBlue.opacity(0.35), radius: 4, y: horizontal ? 2 : 0)
                Circle()
                    .fill(palette.accentBlue)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().stroke(.white.opacity(0.9), lineWidth: 2))
            }
            .frame(width: horizontal ? max(60, lineLength) : 44, height: horizontal ? 44 : max(60, lineLength))
            .contentShape(Rectangle())
            .position(centerView)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("EditorCanvasSpace"))
                    .onChanged { value in
                        isDraggingSpaceDivider = true
                        let raw = horizontal ? Double(value.translation.height) : Double(value.translation.width)
                        spaceDividerDragDelta = raw / Double(max(viewport.zoom, 0.05))
                    }
                    .onEnded { _ in
                        commitSpaceDividerDrag()
                    }
            )
            .zIndex(36)

            HStack(spacing: 2) {
                ForEach(SpaceDividerDirection.allCases) { dir in
                    Button {
                        spaceDividerDirection = dir
                        resetSpaceDividerPosition()
                    } label: {
                        Image(systemName: dir.systemImage)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(spaceDividerDirection == dir ? .white : palette.primaryText)
                            .frame(width: 26, height: 24)
                            .background(
                                spaceDividerDirection == dir ? palette.accentBlue : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(.ultraThickMaterial, in: Capsule())
            .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
            .position(
                x: centerView.x,
                y: centerView.y - (horizontal ? 38 : 0) + (horizontal ? 0 : 48)
            )
            .zIndex(37)
        }
    }

    private func triggerInsertAfterDialogDismissal(_ action: @escaping () -> Void) {
        showInsertActionDialog = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
            action()
        }
    }

    @ViewBuilder
    private var insertActionButtons: some View {
        Button("Stickers") { triggerInsertAfterDialogDismissal { showStickerDrawer = true } }
        Button("Embed Web Article") {
            triggerInsertAfterDialogDismissal {
                embedArticleURLInput = ""
                embedArticleTitleInput = ""
                showEmbedArticleAlert = true
            }
        }
        Button("Embed Video") { triggerInsertAfterDialogDismissal { showEmbedVideoSheet = true } }
        Button("Import PDF Document") { triggerInsertAfterDialogDismissal { showPDFImportPicker = true } }
        Button("Choose Photo from Library") { triggerInsertAfterDialogDismissal { showPhotoPicker = true } }
        Button("Insert Image File") { triggerInsertAfterDialogDismissal { showImageFilePicker = true } }
        #if canImport(VisionKit) && !targetEnvironment(macCatalyst)
        if VNDocumentCameraViewController.isSupported {
            Button("Scan Document (Camera)") { triggerInsertAfterDialogDismissal { showDocumentScanner = true } }
        }
        #endif
        Button("Cancel", role: .cancel) {}
    }

    private var secondaryDocumentBinding: Binding<VeritasDocument>? {
        guard secondaryDocument != nil else { return nil }
        return Binding(
            get: { secondaryDocument ?? document },
            set: { updated in
                secondaryDocument = updated
                store.scheduleSaveDocument(updated, debounce: 0.35)
            }
        )
    }

    // MARK: - Primary Editor Canvas & Chrome

    private var primaryEditorCanvas: some View {
        let _ = EditorOpenBreadcrumbs.recordCanvasEntry(docID: document.id, mode: document.layoutMode)
        return GeometryReader { geo in
            ZStack {
                // 1. Opaque Paper Sheet Backing (BELOW patterns & PDFs)
                LazyTypeErasedNode {
                    PaperBackgroundFillLayer(
                        document: document,
                        palette: palette,
                        viewport: viewport
                    )
                }

                // 2. Paper dots/lines/grid pattern (strictly BELOW imported PDFs so black/white PDFs are never transparent!)
                LazyTypeErasedNode {
                    PaperCanvasUnderlayView(
                        document: document,
                        palette: palette,
                        viewport: viewport,
                        contentMatchesTheme: settings.contentMatchesTheme,
                        highlightedHitRect: nil,
                        assetDirectory: assetDirectory,
                        stickersDirectory: store.stickersDirectory,
                        filterElementsAboveInk: false,
                        includePattern: true,
                        includeElements: false,
                        includeSearchHighlight: false
                    )
                }

                // 3. Imported PDF Vector Pages (opaque over paper & dots, below Search Highlights, Ink & Annotations)
                LazyTypeErasedNode {
                    PDFBackgroundCanvasLayer(
                        document: document,
                        viewport: viewport,
                        assetDirectory: assetDirectory,
                        liveWhiteboardPDFTransform: liveWhiteboardPDFRect,
                        committedWhiteboardPDFOverrides: committedWhiteboardPDFOverrides,
                        lassoShiftedPDFPageIDs: Set(lassoSelectedPDFPageIDs),
                        lassoDragTranslation: lassoDragTranslationCanvas
                    )
                }

                // 3a. Search / Excerpt Highlights (drawn above PDF pages)
                if highlightedHitRect != nil {
                    LazyTypeErasedNode {
                        PaperCanvasUnderlayView(
                            document: document,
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
                    }
                }

                // 3b. Elements ordered BELOW Ink (custom zOrder < inkZOrder + batched zOrder == inkZOrder shapes/images/stickers)
                LazyTypeErasedNode {
                    belowInkElementsLayer
                }

                // 4. 240Hz Raw UIKit Touch + Metal Vector Ink Layer (concrete IsolatedEditorNode keeps UIViewRepresentable identity)
                IsolatedEditorNode {
                    inkCanvasLayerView(containerWidth: geo.size.width)
                }

                // Double-tap PDF word/line selection highlight
                if let pdfSel = pdfWordSelection {
                    pdfWordHighlightOverlay(selection: pdfSel, expandedToLine: pdfWordExpandedToLine)
                        .allowsHitTesting(false)
                }

                // Floating 1-finger Tap-to-Paste menu pill at canvas tap location
                if let pastePt = pendingPasteCanvasPoint,
                   (copiedLassoPayload != nil || copiedTextBoxPayload != nil) {
                    LazyTypeErasedNode {
                        floatingPastePillView(pastePt: pastePt, containerSize: geo.size)
                    }
                }

                // 5. Above-Ink Elements (Shapes/Images/Stickers with zOrder > inkZOrder, TextBoxes/Media >= inkZOrder) + Selection Handles
                LazyTypeErasedNode {
                    interactiveOverlaysLayer
                }

                // 5a. Tables, Mind Maps & Pins
                LazyTypeErasedNode {
                    CanvasRichObjectsOverlayLayer(
                        document: $document,
                        viewport: viewport,
                        palette: palette,
                        isDarkPaper: document.paperColor.isDarkPaper,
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
                        clampTableRect: { rect in clampedEmbedRect(rect).rect },
                        onDuplicatePin: { pinID in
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
                        onPushUndo: { pushUndoSnapshot() },
                        onSave: {
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        }
                    )
                }

                // 5b. Masking Tape ALWAYS stays at the very front above Text, Shapes, Images, Stickers, Ink, and Media
                LazyTypeErasedNode {
                    TapeCanvasOverlayView(
                        document: document,
                        viewport: viewport,
                        lassoShiftedTapeIDs: Set(lassoSelectedTapeIDs),
                        lassoDragTranslation: lassoDragTranslationCanvas
                    )
                    .allowsHitTesting(false)
                }

                // 6. Full-Viewport Compass Ruler Overlay (`Tools.mp4` 0:29–1:05)
                if showRulerAlongsideTools {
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
                            palette: palette
                        )
                    }
                }

                // 6b. Interactive Drafting Compass, Long-Press Action Pill, Pins & Calculator Overlays
                if showCompassOverlay {
                    LazyTypeErasedNode {
                        compassOverlayLayer
                    }
                    .zIndex(39)
                }
                if showPinsPanel || showCalculator || longPressCanvasMenuPoint != nil {
                    LazyTypeErasedNode {
                        ZStack {
                            auxiliaryOverlaysLayer(containerSize: geo.size)
                        }
                    }
                    .zIndex(48)
                }

                // 7. Dockable 4-Edge Toolbar, Top Controls, Zoom Pill, Search, Text Bar & Drawers
                LazyTypeErasedNode {
                    editorChromeLayer(containerSize: geo.size)
                }
                .zIndex(42)

                // 7b. Apple Pencil Pro Squeeze Arch Menu anchored near hover pose (single / mixed mode)
                if !isDualCanvasSplit && showSqueezeArchMenu {
                    squeezeArchMenuOverlay(containerSize: geo.size)
                }

                // 8. Live Ink Calibration HUD overlay for Split View tuning
                if !isDualCanvasSplit && showCalibrationHUD {
                    InkCalibrationHUD(preset: $calibrationPreset, isPresented: $showCalibrationHUD)
                        .zIndex(50)
                }

                // 9. One-Finger Shift Constrain indicator pill + Transient Toast Notification
                if !isDualCanvasSplit && modifierTracker.isShiftHeldPublished && (activeTool == .shapes || selectedShapeID != nil) {
                    VStack {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 11, weight: .bold))
                            Text("1:1 Shift Lock")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(palette.accentBlue.opacity(0.90), in: Capsule())
                        .shadow(color: .black.opacity(0.20), radius: 4, y: 2)
                        .padding(.top, 64)
                        Spacer()
                    }
                    .allowsHitTesting(false)
                    .zIndex(51)
                }

                if !isDualCanvasSplit, activeTool == .addSpace {
                    spaceDividerOverlay(containerSize: geo.size)
                }

                if !isDualCanvasSplit, let toastMessage {
                    VStack {
                        Spacer()
                        Text(toastMessage)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(.ultraThickMaterial, in: Capsule())
                            .shadow(radius: 6)
                            .padding(.bottom, 76)
                    }
                    .transition(.opacity)
                    .allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: "EditorCanvasSpace")
            .onAppear {
                containerSize = geo.size
                rulerCenter = CGPoint(x: geo.size.width * 0.5, y: geo.size.height * 0.5)
                if initialSearchJump != nil && !hasAppliedInitialSearchJump && geo.size.width > 120 && geo.size.height > 120 {
                    applyInitialSearchJumpIfNeeded(size: geo.size)
                } else if !hasAppliedInitialCentering && geo.size.width > 120 && geo.size.height > 120 {
                    if restoreSavedViewportIfAvailable(size: geo.size) {
                        hasAppliedInitialCentering = true
                        userHasManuallyNavigated = true
                    } else {
                        centerDocumentInViewport(size: geo.size)
                        hasAppliedInitialCentering = true
                    }
                }
            }
            .onChange(of: document.shapes) { _, latestShapes in
                guard !lassoCommittedShapeOverrides.isEmpty else { return }
                let shapeByID = Dictionary(uniqueKeysWithValues: latestShapes.map { ($0.id, $0) })
                for (id, ov) in lassoCommittedShapeOverrides {
                    if let cur = shapeByID[id] {
                        if abs(cur.rect.x - ov.rect.x) < 1e-4 && abs(cur.rect.y - ov.rect.y) < 1e-4 {
                            lassoCommittedShapeOverrides.removeValue(forKey: id)
                        }
                    } else {
                        lassoCommittedShapeOverrides.removeValue(forKey: id)
                    }
                }
            }
            .onChange(of: document.stickers) { _, latestStickers in
                guard !committedStickerOverrides.isEmpty else { return }
                let byID = Dictionary(uniqueKeysWithValues: latestStickers.map { ($0.id, $0) })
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
                let byID = Dictionary(uniqueKeysWithValues: latestBoxes.map { ($0.id, $0) })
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
            .onChange(of: document.pages) { _, latestPages in
                guard !committedWhiteboardPDFOverrides.isEmpty else { return }
                let byID = Dictionary(uniqueKeysWithValues: latestPages.map { ($0.id, $0) })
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
            .onChange(of: geo.size) { _, newSize in
                containerSize = newSize
                if newSize.width > 120 && newSize.height > 120 {
                    if initialSearchJump != nil && !hasAppliedInitialSearchJump {
                        applyInitialSearchJumpIfNeeded(size: newSize)
                    } else if !hasAppliedInitialCentering {
                        if restoreSavedViewportIfAvailable(size: newSize) {
                            hasAppliedInitialCentering = true
                            userHasManuallyNavigated = true
                        } else {
                            centerDocumentInViewport(size: newSize)
                            hasAppliedInitialCentering = true
                        }
                    } else if !userHasManuallyNavigated {
                        centerDocumentInViewport(size: newSize)
                        hasAppliedInitialCentering = true
                    } else {
                        viewport = clampedViewport(viewport, containerWidth: newSize.width)
                    }
                }
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    // MARK: - Split Canvas Subviews for Fast Swift Type-Checking

    private func inkCanvasLayerView(containerWidth: CGFloat) -> some View {
        InkCanvasViewRepresentable(
            document: $document,
            spatialIndex: spatialIndex,
            activeTool: activeTool,
            eraserMode: eraserMode,
            eraserRadius: eraserRadius,
            activeColor: activeStrokeColor,
            activeBaseWidth: activeStrokeWidth,
            activeDashPattern: styleState.dashPattern,
            activeNibAngle: styleState.calligraphyAngleDegrees * .pi / 180.0,
            activeShapeKind: styleState.activeShapeKind,
            activeShapeHasStroke: styleState.shapeHasStroke,
            activeShapeFillColor: styleState.shapeFillColor,
            activeTapeColor: styleState.tapeColor,
            activeTapeThickness: styleState.tapeThickness,
            activePointerColor: styleState.pointerColor,
            activePointerHasTail: styleState.pointerHasTail,
            lassoBoxMode: styleState.lassoBoxMode,
            lassoCombineModeIsReplace: lassoCombineMode == .replace,
            lassoSelectionRect: shiftedLassoRect,
            lassoSelectionPolygon: shiftedLassoPolygon,
            selectedStrokeIDs: {
                var ids = Set(lassoSelectedStrokeIDs)
                if let dragStID = directDraggedStickerID {
                    ids.formUnion(attachedStrokeIDs(for: [dragStID]))
                }
                return ids
            }(),
            selectedStrokeTranslation: directDraggedStickerID != nil ? directStickerDragDelta : lassoDragTranslationCanvas,
            existingTapes: document.tapes,
            layoutMode: document.layoutMode,
            basePageWidth: document.pages.first?.width ?? document.paperSize.pointSize.width,
            activeRulerGeometry: currentRulerGeometry,
            activeCompassGeometry: currentCompassGeometry,
            calibrationPreset: calibrationPreset,
            settings: settings,
            palette: palette,
            audioPlaybackHighlightTime: audioManager.isPlaying ? audioManager.currentTimeSeconds : nil,
            activeAudioTimeProvider: { audioManager.activeSyncTimestamp },
            pageIndexForPoint: { pageIndex(at: $0) },
            pageBoundsForPoint: document.layoutMode == .whiteboard ? nil : { pageBounds(at: $0) },
            isActiveSplitPane: secondaryDocument == nil || !focusedSplitPaneIsSecondary,
            shouldResignFirstResponderOnTouch: (
                editingTextBoxID != nil ||
                editingShapeLabelID != nil ||
                showInNoteSearch ||
                editingPinID != nil ||
                editingTableCell != nil
            ),
            structureNonce: canvasStructureNonce,
            onViewportChange: { newViewport in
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
            onCommitStroke: { stroke in
                var committedStroke = stroke
                StickerMiniCanvasAttachmentHelper.attachStrokeIfEligible(
                    &committedStroke,
                    in: document.stickers,
                    layoutMode: document.layoutMode
                )
                guard committedStroke.isRenderableInk else { return }
                pendingPasteCanvasPoint = nil
                selectedShapeID = nil
                liveArrowTransform = nil
                pushUndoSnapshot()
                hideNewNoteQuickBar = true
                document.strokes.append(committedStroke)
                appendPageIfTouchedLastPage(pageIndex: committedStroke.pageIndex)
                document.modifiedAt = Date()
                spatialIndex.insert(committedStroke)
                scheduleOCRAndSave(pageIndex: committedStroke.pageIndex)
            },
            onHoldShapeSnap: { rawStroke in
                pendingPasteCanvasPoint = nil
                handleHoldShapeSnap(rawStroke: rawStroke)
            },
            onCommitHoldSnappedLine: { start, end, color, width, dashPattern, pageIdx in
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
                focusedSplitPaneIsSecondary = false
                pendingPasteCanvasPoint = nil
                selectedShapeID = nil
                selectedWhiteboardPDFPageID = nil
                editingShapeLabelID = nil
                liveShapeTransform = nil
                liveArrowTransform = nil
                arrowDragStart = nil
                if showSqueezeArchMenu {
                    showSqueezeArchMenu = false
                }
            },
            onCreateInteractiveShape: { kind, rect, lineStart, lineEnd in
                pendingPasteCanvasPoint = nil
                pushUndoSnapshot()
                hideNewNoteQuickBar = true
                let pIdx = pageIndex(at: Vec2(rect.x, rect.y))
                var shape = ShapeObject(
                    kind: kind,
                    rect: rect,
                    strokeColor: canonicalColorForStorage(styleState.shapeStrokeColor),
                    fillColor: styleState.shapeFillColor,
                    strokeWidth: styleState.shapeHasStroke ? styleState.shapeStrokeWidth : 0.0,
                    dashPattern: styleState.dashPattern,
                    pageIndex: pIdx,
                    polygonSides: kind == .hexagon ? 6 : nil,
                    lineStart: lineStart,
                    lineEnd: lineEnd,
                    toolKind: .pen,
                    zOrder: -10.0
                )
                StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                    &shape,
                    in: document.stickers,
                    layoutMode: document.layoutMode
                )
                guard shape.isRenderableShape else { return }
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
                AppLogManager.shared.logSync(.info, category: "SHAPE", "Created interactive shape \(kind.rawValue) on page \(shape.pageIndex + 1)")
                onSaveDocument(document)
            },
            onBeginEraseGesture: {
                focusedSplitPaneIsSecondary = false
                pendingPasteCanvasPoint = nil
                selectedShapeID = nil
                liveArrowTransform = nil
                hasPushedUndoInEraseGesture = false
                didEraseMutateDocument = false
                activePartialEraseMaskIndexByShape.removeAll()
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
                hasPushedUndoInEraseGesture = false
            },
            onCancelEraseGesture: {
                revertInFlightEraseGesture()
            },
            onCompleteLasso: { polygon, selectedStrokeIDs in
                focusedSplitPaneIsSecondary = false
                pendingPasteCanvasPoint = nil
                handleLassoCompleted(polygon: polygon, strokeIDs: selectedStrokeIDs)
            },
            onUpdateLassoDrag: { translation, ended in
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
                focusedSplitPaneIsSecondary = false
                playFirstAudioTrack(seekTo: offsetSeconds)
            },
            onCreateTapeStrip: { points in
                focusedSplitPaneIsSecondary = false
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
                focusedSplitPaneIsSecondary = false
                if let idx = document.tapes.firstIndex(where: { $0.id == tapeID }) {
                    document.tapes[idx].isRevealed.toggle()
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
            },
            onTapTextCanvas: { canvasPt in
                focusedSplitPaneIsSecondary = false
                pendingPasteCanvasPoint = nil
                handleTapTextCanvas(at: canvasPt)
            },
            onSingleFingerTapCanvas: { canvasPt in
                focusedSplitPaneIsSecondary = false
                handleFingerSingleTapOnCanvas(at: canvasPt)
            },
            onTapFillShape: { canvasPoint in
                focusedSplitPaneIsSecondary = false
                fillClosedShapeOrStroke(at: canvasPoint)
            },
            onTwoFingerUndo: {
                focusedSplitPaneIsSecondary = false
                performUndo()
            },
            onThreeFingerRedo: {
                focusedSplitPaneIsSecondary = false
                performRedo()
            },
            onPencilDoubleTap: {
                focusedSplitPaneIsSecondary = false
                togglePencilEraser()
            },
            onPencilSqueezePalette: { viewPt in
                focusedSplitPaneIsSecondary = false
                togglePencilSqueezeArchMenu(at: viewPt)
            },
            onMultiNoteSwitcher: {
                withAnimation(.spring(response: 0.28)) { showNoteSwitcher = true }
            },
            onLongPressBlankCanvas: { canvasPt in
                pendingPasteCanvasPoint = nil
                withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                    longPressCanvasMenuPoint = canvasPt
                }
            },
            onDoubleTapCanvas: { canvasPt in
                focusedSplitPaneIsSecondary = false
                handleFingerDoubleTapOnCanvas(at: canvasPt)
            },
            viewportExternal: viewport
        )
    }

    private func floatingPastePillView(pastePt: Vec2, containerSize: CGSize) -> some View {
        let screenPt = viewport.canvasToView(pastePt)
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
        .position(
            x: min(max(70, screenPt.x), max(70, containerSize.width - 70)),
            y: max(54, screenPt.y - 24)
        )
        .zIndex(45)
    }

    // MARK: - Interactive Overlays: Shapes (No-Vibration), Lasso Move, Word-Style Type Tool

    private var belowInkElementsLayer: some View {
        let inkZ = document.inkZOrder
        let directChildShapes = directDraggedStickerID.map { attachedShapeIDs(for: [$0]) } ?? []
        let lassoShiftedShapes = directDraggedStickerID != nil ? directChildShapes : Set(lassoSelectedShapeIDs)
        let lassoShiftedBoxes = Set(lassoSelectedTextBoxIDs)
        let shiftedStickers = Set(lassoSelectedStickerIDs)
        let shiftedTapes = Set(lassoSelectedTapeIDs)
        let shiftedImages = Set(lassoSelectedImageIDs)
        let activeElementDelta = directDraggedStickerID != nil ? directStickerDragDelta : lassoDragTranslationCanvas
        return ZStack(alignment: .topLeading) {
            ForEach(document.shapes.filter { $0.zOrder < inkZ }, id: \.id) { sh in
                PaperCanvasUnderlayView(
                    document: document,
                    palette: palette,
                    viewport: viewport,
                    contentMatchesTheme: settings.contentMatchesTheme,
                    highlightedHitRect: nil,
                    assetDirectory: assetDirectory,
                    stickersDirectory: store.stickersDirectory,
                    liveShapeOverride: liveShapeTransform,
                    liveArrowOverride: liveArrowTransform,
                    lassoShiftedShapeIDs: lassoShiftedShapes,
                    lassoShiftedStickerIDs: shiftedStickers,
                    lassoShiftedTapeIDs: shiftedTapes,
                    lassoShiftedImageIDs: shiftedImages,
                    lassoDragTranslation: activeElementDelta,
                    committedShapeOverrides: lassoCommittedShapeOverrides,
                    filterElementsAboveInk: nil,
                    includePattern: false,
                    includeElements: true,
                    onlyItemID: sh.id,
                    editingShapeLabelID: editingShapeLabelID
                )
                .zIndex(sh.zOrder)
            }

            ForEach(document.images.filter { $0.zOrder < inkZ }, id: \.id) { img in
                PaperCanvasUnderlayView(
                    document: document,
                    palette: palette,
                    viewport: viewport,
                    contentMatchesTheme: settings.contentMatchesTheme,
                    highlightedHitRect: nil,
                    assetDirectory: assetDirectory,
                    stickersDirectory: store.stickersDirectory,
                    lassoShiftedShapeIDs: lassoShiftedShapes,
                    lassoShiftedStickerIDs: shiftedStickers,
                    lassoShiftedTapeIDs: shiftedTapes,
                    lassoShiftedImageIDs: shiftedImages,
                    lassoDragTranslation: activeElementDelta,
                    filterElementsAboveInk: nil,
                    includePattern: false,
                    includeElements: true,
                    onlyItemID: img.id
                )
                .zIndex(img.zOrder)
            }

            ForEach(document.stickers.filter { $0.zOrder < inkZ }, id: \.id) { st in
                PaperCanvasUnderlayView(
                    document: document,
                    palette: palette,
                    viewport: viewport,
                    contentMatchesTheme: settings.contentMatchesTheme,
                    highlightedHitRect: nil,
                    assetDirectory: assetDirectory,
                    stickersDirectory: store.stickersDirectory,
                    liveStickerOverride: liveStickerTransform,
                    lassoShiftedShapeIDs: lassoShiftedShapes,
                    lassoShiftedStickerIDs: shiftedStickers,
                    lassoShiftedTapeIDs: shiftedTapes,
                    lassoShiftedImageIDs: shiftedImages,
                    lassoDragTranslation: activeElementDelta,
                    committedStickerOverrides: committedStickerOverrides,
                    filterElementsAboveInk: nil,
                    includePattern: false,
                    includeElements: true,
                    onlyItemID: st.id
                )
                .zIndex(st.zOrder)
            }

            PaperCanvasUnderlayView(
                document: document,
                palette: palette,
                viewport: viewport,
                contentMatchesTheme: settings.contentMatchesTheme,
                highlightedHitRect: nil,
                assetDirectory: assetDirectory,
                stickersDirectory: store.stickersDirectory,
                liveShapeOverride: liveShapeTransform,
                liveArrowOverride: liveArrowTransform,
                liveStickerOverride: liveStickerTransform,
                lassoShiftedShapeIDs: lassoShiftedShapes,
                lassoShiftedStickerIDs: shiftedStickers,
                lassoShiftedTapeIDs: shiftedTapes,
                lassoShiftedImageIDs: shiftedImages,
                lassoDragTranslation: activeElementDelta,
                committedShapeOverrides: lassoCommittedShapeOverrides,
                committedStickerOverrides: committedStickerOverrides,
                filterElementsAboveInk: false,
                includePattern: false,
                includeElements: true,
                filterExactZOrder: inkZ,
                editingShapeLabelID: editingShapeLabelID
            )
            .zIndex(inkZ)

            textBoxOverlaysLayer(lassoShiftedBoxes: lassoShiftedBoxes, zFilterBelowInk: true)
            mediaEmbedOverlaysLayer(zFilterBelowInk: true)
        }
        .transaction { $0.animation = nil }
    }

    private var interactiveOverlaysLayer: some View {
        let inkZ = document.inkZOrder
        let directChildShapes = directDraggedStickerID.map { attachedShapeIDs(for: [$0]) } ?? []
        let lassoShiftedShapes = directDraggedStickerID != nil ? directChildShapes : Set(lassoSelectedShapeIDs)
        let lassoShiftedBoxes = Set(lassoSelectedTextBoxIDs)
        let shiftedStickers = Set(lassoSelectedStickerIDs)
        let shiftedTapes = Set(lassoSelectedTapeIDs)
        let shiftedImages = Set(lassoSelectedImageIDs)
        let activeElementDelta = directDraggedStickerID != nil ? directStickerDragDelta : lassoDragTranslationCanvas

        return ZStack(alignment: .topLeading) {
            ForEach(document.shapes.filter { $0.zOrder > inkZ }, id: \.id) { sh in
                PaperCanvasUnderlayView(
                    document: document,
                    palette: palette,
                    viewport: viewport,
                    contentMatchesTheme: settings.contentMatchesTheme,
                    highlightedHitRect: nil,
                    assetDirectory: assetDirectory,
                    stickersDirectory: store.stickersDirectory,
                    liveShapeOverride: liveShapeTransform,
                    liveArrowOverride: liveArrowTransform,
                    lassoShiftedShapeIDs: lassoShiftedShapes,
                    lassoShiftedStickerIDs: shiftedStickers,
                    lassoShiftedTapeIDs: shiftedTapes,
                    lassoShiftedImageIDs: shiftedImages,
                    lassoDragTranslation: activeElementDelta,
                    committedShapeOverrides: lassoCommittedShapeOverrides,
                    filterElementsAboveInk: true,
                    includePattern: false,
                    includeElements: true,
                    onlyItemID: sh.id,
                    editingShapeLabelID: editingShapeLabelID
                )
                .zIndex(sh.zOrder)
            }

            ForEach(document.images.filter { $0.zOrder > inkZ }, id: \.id) { img in
                PaperCanvasUnderlayView(
                    document: document,
                    palette: palette,
                    viewport: viewport,
                    contentMatchesTheme: settings.contentMatchesTheme,
                    highlightedHitRect: nil,
                    assetDirectory: assetDirectory,
                    stickersDirectory: store.stickersDirectory,
                    lassoShiftedShapeIDs: lassoShiftedShapes,
                    lassoShiftedStickerIDs: shiftedStickers,
                    lassoShiftedTapeIDs: shiftedTapes,
                    lassoShiftedImageIDs: shiftedImages,
                    lassoDragTranslation: activeElementDelta,
                    filterElementsAboveInk: true,
                    includePattern: false,
                    includeElements: true,
                    onlyItemID: img.id
                )
                .zIndex(img.zOrder)
            }

            ForEach(document.stickers.filter { $0.zOrder > inkZ }, id: \.id) { st in
                PaperCanvasUnderlayView(
                    document: document,
                    palette: palette,
                    viewport: viewport,
                    contentMatchesTheme: settings.contentMatchesTheme,
                    highlightedHitRect: nil,
                    assetDirectory: assetDirectory,
                    stickersDirectory: store.stickersDirectory,
                    liveStickerOverride: liveStickerTransform,
                    lassoShiftedShapeIDs: lassoShiftedShapes,
                    lassoShiftedStickerIDs: shiftedStickers,
                    lassoShiftedTapeIDs: shiftedTapes,
                    lassoShiftedImageIDs: shiftedImages,
                    lassoDragTranslation: activeElementDelta,
                    committedStickerOverrides: committedStickerOverrides,
                    filterElementsAboveInk: true,
                    includePattern: false,
                    includeElements: true,
                    onlyItemID: st.id
                )
                .zIndex(st.zOrder)
            }

            mediaEmbedOverlaysLayer(zFilterBelowInk: false)
            textBoxOverlaysLayer(lassoShiftedBoxes: lassoShiftedBoxes, zFilterBelowInk: false)
            whiteboardPDFOverlaysLayer.zIndex(99_999)
            stickerOverlaysLayer.zIndex(100_000)
            shapeOverlaysLayer(lassoShiftedShapes: lassoShiftedShapes).zIndex(100_001)
            lassoSelectionOverlay.zIndex(100_002)
            embeddedImageOverlaysLayer.zIndex(100_003)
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
    private var stickerOverlaysLayer: some View {
        ForEach(document.stickers, id: \.id) { st in
            let committed = committedStickerOverrides[st.id]
            let baseRect = (liveStickerTransform?.id == st.id) ? liveStickerTransform!.rect : (committed ?? st.rect)
            let isLassoMoving = committed == nil && Set(lassoSelectedStickerIDs).contains(st.id) && !st.isLocked
            let dxCanvas = isLassoMoving ? lassoDragTranslationCanvas.x : 0
            let dyCanvas = isLassoMoving ? lassoDragTranslationCanvas.y : 0
            let tl = viewport.canvasToView(Vec2(baseRect.x + dxCanvas, baseRect.y + dyCanvas))
            let w = max(28, CGFloat(baseRect.width) * viewport.zoom)
            let h = max(28, CGFloat(baseRect.height) * viewport.zoom)
            let isSel = (selectedStickerID == st.id)

            if isSel {
                ZStack {
                    Color.white.opacity(0.001)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 4, coordinateSpace: .named("EditorCanvasSpace"))
                                .onChanged { val in
                                    guard !st.isLocked else { return }
                                    selectedStickerID = st.id
                                    selectedMediaEmbedID = nil
                                    selectedImageID = nil
                                    if imageDragStartRect == nil {
                                        pushUndoSnapshot()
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
                                        liveStickerTransform = (id: st.id, rect: clamped)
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
                                        }
                                        directDraggedStickerID = nil
                                        directStickerDragDelta = .zero
                                        imageDragStartRect = nil
                                        liveStickerTransform = nil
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
                                    selectedStickerID = st.id
                                    longPressCanvasMenuPoint = Vec2(
                                        baseRect.midX,
                                        max(baseRect.y + 32, baseRect.midY - min(baseRect.height * 0.2, 60))
                                    )
                                }
                        )
                        .onTapGesture {
                            selectedImageID = nil
                            selectedMediaEmbedID = nil
                            selectedShapeID = nil
                            selectedStickerID = isSel ? nil : st.id
                        }

                    if isSel {
                        Rectangle()
                            .stroke(palette.accentBlue, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                            .allowsHitTesting(false)
                        stickerResizeHandles(sticker: st, width: w, height: h)
                    }
                }
                .frame(width: w, height: h)
                .position(x: tl.x + w * 0.5, y: tl.y + h * 0.5)
            }
        }
    }

    @ViewBuilder
    private func stickerResizeHandles(sticker: StickerObject, width: CGFloat, height: CGFloat) -> some View {
        let corners: [(CGFloat, CGFloat)] = [(0, 0), (1, 0), (0, 1), (1, 1)]
        ForEach(0..<corners.count, id: \.self) { i in
            let corner = corners[i]
            ZStack {
                Color.clear
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(palette.accentBlue, lineWidth: 2.2))
                    .frame(width: 18, height: 18)
                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("EditorCanvasSpace"))
                    .onChanged { val in
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                        if imageDragStartRect == nil {
                            pushUndoSnapshot()
                            imageDragStartRect = sticker.rect
                        }
                        guard let base = imageDragStartRect else { return }
                        let dx = Double(val.translation.width / viewport.zoom)
                        let aspect = base.height / max(base.width, 1.0)
                        let signedDx = corner.0 == 0 ? -dx : dx
                        let newW = max(28.0, base.width + signedDx)
                        let newH = max(28.0, newW * aspect)
                        let newX = corner.0 == 0 ? (base.maxX - newW) : base.x
                        let newY = corner.1 == 0 ? (base.maxY - newH) : base.y
                        let candidate = RectD(x: newX, y: newY, width: newW, height: newH)
                        let bounded = clampedEmbedResizeRect(candidate, pageIndex: pageIndex(at: Vec2(base.midX, base.midY)))
                        liveStickerTransform = (id: sticker.id, rect: bounded)
                    }
                    .onEnded { _ in
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            if let fin = liveStickerTransform, fin.id == sticker.id,
                               let idx = document.stickers.firstIndex(where: { $0.id == sticker.id }) {
                                committedStickerOverrides[sticker.id] = fin.rect
                                document.stickers[idx].rect = fin.rect
                            }
                            imageDragStartRect = nil
                            liveStickerTransform = nil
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
    private func mediaEmbedOverlaysLayer(zFilterBelowInk: Bool) -> some View {
        let inkZ = document.inkZOrder
        ForEach(document.mediaEmbeds.filter { zFilterBelowInk ? ($0.zOrder < inkZ) : ($0.zOrder >= inkZ) }, id: \.id) { embed in
            let isLassoMoving = Set(lassoSelectedMediaIDs).contains(embed.id)
            let dxCanvas = isLassoMoving ? lassoDragTranslationCanvas.x : 0
            let dyCanvas = isLassoMoving ? lassoDragTranslationCanvas.y : 0
            let tl = viewport.canvasToView(Vec2(embed.rect.x + dxCanvas, embed.rect.y + dyCanvas))
            let w = max(140, CGFloat(embed.rect.width) * viewport.zoom)
            let h = max(92, CGFloat(embed.rect.height) * viewport.zoom)
            let isSel = (selectedMediaEmbedID == embed.id)
            let handlePad: CGFloat = 18

            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    // Dedicated header drag bar — padded clear of corner resize handles so dragging never conflicts
                    HStack(spacing: 6) {
                        Image(systemName: embed.kind == .webArticle ? "globe" : "play.rectangle.fill")
                            .font(.system(size: max(11, 13 * min(1.2, viewport.zoom))))
                            .foregroundStyle(palette.accentBlue)
                        Text(embed.title)
                            .font(.system(size: max(10, 12 * min(1.2, viewport.zoom)), weight: .semibold))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        if !embed.isLocked {
                            Capsule()
                                .fill(palette.secondaryText.opacity(0.35))
                                .frame(width: 26, height: 4)
                        }
                        if isSel {
                            Button {
                                openMediaEmbed(embed)
                            } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(palette.accentBlue)
                                    .frame(width: 26, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.leading, isSel ? 20 : 10)
                    .padding(.trailing, isSel ? 20 : 10)
                    .padding(.vertical, 9)
                    .frame(minHeight: 34)
                    .background(palette.cardBackground)
                    .contentShape(Rectangle())
                    .highPriorityGesture(
                        DragGesture(minimumDistance: 2, coordinateSpace: .named("EditorCanvasSpace"))
                            .onChanged { val in
                                guard isSel, !embed.isLocked else { return }
                                if imageDragStartRect == nil {
                                    pushUndoSnapshot()
                                    imageDragStartRect = embed.rect
                                }
                                if let base = imageDragStartRect,
                                   let idx = document.mediaEmbeds.firstIndex(where: { $0.id == embed.id }) {
                                    let candidate = RectD(
                                        x: base.x + Double(val.translation.width / viewport.zoom),
                                        y: base.y + Double(val.translation.height / viewport.zoom),
                                        width: base.width,
                                        height: base.height
                                    )
                                    let bounded = clampedLiveCrossPageRect(candidate)
                                    document.mediaEmbeds[idx].rect = bounded
                                    document.mediaEmbeds[idx].pageIndex = pageIndex(at: Vec2(bounded.midX, bounded.midY))
                                }
                            }
                            .onEnded { _ in
                                if let idx = document.mediaEmbeds.firstIndex(where: { $0.id == embed.id }) {
                                    let snapped = clampedEmbedRect(document.mediaEmbeds[idx].rect)
                                    document.mediaEmbeds[idx].rect = snapped.rect
                                    document.mediaEmbeds[idx].pageIndex = snapped.pageIndex
                                }
                                imageDragStartRect = nil
                                document.modifiedAt = Date()
                                onSaveDocument(document)
                            }
                    )

                    Divider().overlay(palette.cardBorder)

                    // Inline Web Reader OR Inline Video Player with auto-hiding media controls
                    Group {
                        if embed.kind == .webArticle {
                            if let urlStr = embed.urlString, let url = URL(string: urlStr), h >= 120 {
                                VeritasInlineWebView(
                                    url: url,
                                    embedID: embed.id,
                                    pageZoom: max(0.35, min(3.0, viewport.zoom))
                                )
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
                .clipShape(RoundedRectangle(cornerRadius: 12 * min(1.3, viewport.zoom), style: .continuous))
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.48, maximumDistance: 14)
                        .onEnded { _ in
                            guard isSel else { return }
                            longPressCanvasMenuPoint = Vec2(
                                embed.rect.midX,
                                max(embed.rect.y + 32, embed.rect.midY - min(embed.rect.height * 0.2, 60))
                            )
                        }
                )
                .background(
                    RoundedRectangle(cornerRadius: 12 * min(1.3, viewport.zoom), style: .continuous)
                        .fill(palette.cardBackground)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12 * min(1.3, viewport.zoom), style: .continuous)
                        .stroke(
                            isSel ? (embed.isLocked ? Color.orange : palette.accentBlue) : palette.cardBorder,
                            lineWidth: isSel ? 2.2 : 1
                        )
                )
                .shadow(color: .black.opacity(0.14), radius: 5, y: 2)
                .position(x: handlePad + w * 0.5, y: handlePad + h * 0.5)

                if isSel && !embed.isLocked {
                    mediaEmbedResizeHandles(embedID: embed.id, width: w, height: h, insetPad: handlePad)
                        .zIndex(30)
                }
            }
            .frame(width: w + handlePad * 2, height: h + handlePad * 2)
            .allowsHitTesting(isSel)
            .position(x: tl.x + w * 0.5, y: tl.y + h * 0.5)
            .zIndex(embed.zOrder)
        }
    }

    @ViewBuilder
    private func mediaEmbedResizeHandles(embedID: UUID, width: CGFloat, height: CGFloat, insetPad: CGFloat) -> some View {
        let corners: [(CGFloat, CGFloat, Bool, Bool)] = [
            (0, 0, true, true),
            (1, 0, false, true),
            (0, 1, true, false),
            (1, 1, false, false)
        ]
        ForEach(0..<corners.count, id: \.self) { i in
            let spec = corners[i]
            ZStack {
                Color.clear
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(palette.accentBlue, lineWidth: 2.5))
                    .frame(width: 22, height: 22)
                    .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("EditorCanvasSpace"))
                    .onChanged { val in
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                        guard let idx = document.mediaEmbeds.firstIndex(where: { $0.id == embedID }) else { return }
                        if imageDragStartRect == nil {
                            pushUndoSnapshot()
                            imageDragStartRect = document.mediaEmbeds[idx].rect
                        }
                        guard let base = imageDragStartRect else { return }
                        let dx = Double(val.translation.width / viewport.zoom)
                        let dy = Double(val.translation.height / viewport.zoom)
                        var nx = base.x
                        var ny = base.y
                        var nw = base.width
                        var nh = base.height
                        if spec.2 {
                            let shift = min(dx, base.width - 140)
                            nx += shift
                            nw -= shift
                        } else {
                            nw = max(140, base.width + dx)
                        }
                        if spec.3 {
                            let shift = min(dy, base.height - 96)
                            ny += shift
                            nh -= shift
                        } else {
                            nh = max(96, base.height + dy)
                        }
                        if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.14) {
                            let aspect = base.height / max(base.width, 1.0)
                            let drivenW = max(140.0, max(nw, nh / max(aspect, 0.1)))
                            let drivenH = max(96.0, drivenW * aspect)
                            nx = spec.2 ? (base.maxX - drivenW) : base.x
                            ny = spec.3 ? (base.maxY - drivenH) : base.y
                            nw = drivenW
                            nh = drivenH
                        }
                        let candidate = RectD(x: nx, y: ny, width: nw, height: nh)
                        let pIdx = pageIndex(at: Vec2(base.midX, base.midY))
                        document.mediaEmbeds[idx].rect = clampedEmbedResizeRect(
                            candidate,
                            pageIndex: pIdx,
                            minWidth: 140,
                            minHeight: 96
                        )
                    }
                    .onEnded { _ in
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                        imageDragStartRect = nil
                        document.modifiedAt = Date()
                        onSaveDocument(document)
                    }
            )
            .position(x: insetPad + spec.0 * width, y: insetPad + spec.1 * height)
        }
    }

    @ViewBuilder
    private func shapeOverlaysLayer(lassoShiftedShapes: Set<UUID>) -> some View {
        // A. Interactive Shapes (UUID-safe single-shape lookup: avoids ForEach($document.shapes) index bindings!)
        let activeIDs: [UUID] = {
            var ids: [UUID] = []
            if let selID = selectedShapeID { ids.append(selID) }
            if let editID = editingShapeLabelID, editID != selectedShapeID { ids.append(editID) }
            return ids
        }()
        if !activeIDs.isEmpty {
            ForEach(activeIDs, id: \.self) { shapeID in
                if let shape = document.shapes.first(where: { $0.id == shapeID }) {
                    let isLassoMoving = lassoShiftedShapes.contains(shape.id) && !shape.isLocked
                    let isSel = (selectedShapeID == shape.id)
                    let isEditingLabel = (editingShapeLabelID == shape.id)
                    if shape.kind != .connector && shape.kind != .arrow {
                        let dxCanvas = isLassoMoving ? lassoDragTranslationCanvas.x : 0
                        let dyCanvas = isLassoMoving ? lassoDragTranslationCanvas.y : 0
                        let liveOv = (liveShapeTransform?.id == shape.id) ? liveShapeTransform : nil
                        let activeRect = liveOv?.rect ?? shape.rect
                        let activeRot = liveOv?.rotation ?? shape.rotation
                        let tl = viewport.canvasToView(Vec2(activeRect.x + dxCanvas, activeRect.y + dyCanvas))
                        let w = max(24, CGFloat(activeRect.width) * viewport.zoom)
                        let h = max(24, CGFloat(activeRect.height) * viewport.zoom)

                        ZStack {
                            Color.white.opacity(0.001)
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 4, coordinateSpace: .named("EditorCanvasSpace"))
                                        .onChanged { value in
                                            guard let latest = document.shapes.first(where: { $0.id == shapeID }),
                                                  (activeTool == .shapes || selectedShapeID == shapeID),
                                                  !latest.isLocked else { return }
                                            selectedShapeID = shapeID
                                            selectedTextBoxID = nil
                                            if shapeDragStartRect == nil {
                                                pushUndoSnapshot()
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
                                                liveShapeTransform = (shapeID, moved, latest.rotation)
                                            }
                                        }
                                        .onEnded { _ in
                                            commitDirectShapeTransform(shapeID: shapeID)
                                        }
                                )
                                .onTapGesture(count: 2) {
                                    selectedShapeID = shapeID
                                    selectedTextBoxID = nil
                                    editingShapeLabelID = shapeID
                                }
                                .onTapGesture {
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
                                    canvasWidth: max(60, activeRect.width - 12),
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
                            } else if isSel && (shape.labelText ?? "").isEmpty {
                                Text("Add text")
                                    .font(.system(size: max(10, 13 * viewport.zoom)))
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
                                    shapeResizeHandles(shape: shape, width: w, height: h)
                                    if editingShapeLabelID != shapeID {
                                        shapeChainDirectionalHandles(shape: shape, width: w, height: h)
                                    }
                                    shapeRotateKnob(shape: shape, width: w, height: h, centerScreen: CGPoint(x: tl.x + w * 0.5, y: tl.y + h * 0.5))
                                }
                            }
                        }
                        .rotationEffect(.radians(activeRot))
                        .frame(width: w, height: h)
                        .position(x: tl.x + w * 0.5, y: tl.y + h * 0.5)
                    } else {
                        arrowShapeOverlay(shape: shape, lassoShifted: isLassoMoving)
                    }
                }
            }
        }
    }

    private func textBoxBinding<Value>(id: UUID, keyPath: WritableKeyPath<NoteTextBox, Value>, fallback: Value) -> Binding<Value> {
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
    private func textBoxOverlaysLayer(lassoShiftedBoxes: Set<UUID>, zFilterBelowInk: Bool) -> some View {
        let inkZ = document.inkZOrder
        let attachedDragBoxes = directDraggedStickerID.map { attachedTextBoxIDs(for: [$0]) } ?? []
        let boxes = document.textBoxes.filter { zFilterBelowInk ? ($0.zOrder < inkZ) : ($0.zOrder >= inkZ) }
        ForEach(boxes, id: \.id) { box in
            textBoxOverlayItem(
                box: box,
                attachedDragBoxes: attachedDragBoxes,
                lassoShiftedBoxes: lassoShiftedBoxes
            )
        }
    }

    @ViewBuilder
    private func textBoxOverlayItem(
        box: NoteTextBox,
        attachedDragBoxes: Set<UUID>,
        lassoShiftedBoxes: Set<UUID>
    ) -> some View {
        let committedBoxRect = committedTextBoxOverrides[box.id]
        let baseBoxRect = committedBoxRect ?? box.rect
        let isDirectStickerChildMoving = committedBoxRect == nil && attachedDragBoxes.contains(box.id)
        let isLassoMoving = committedBoxRect == nil && lassoShiftedBoxes.contains(box.id) && !box.isLocked
        let dxCanvas = isDirectStickerChildMoving ? directStickerDragDelta.x : (isLassoMoving ? lassoDragTranslationCanvas.x : 0)
        let dyCanvas = isDirectStickerChildMoving ? directStickerDragDelta.y : (isLassoMoving ? lassoDragTranslationCanvas.y : 0)
        let tl = viewport.canvasToView(Vec2(baseBoxRect.x + dxCanvas, baseBoxRect.y + dyCanvas))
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
                    isEditing: isEditing,
                    isCentered: false,
                    zoom: 1.0,
                    canvasWidth: baseBoxRect.width,
                    displayTextColor: displayCol,
                    showInputAccessoryToolbar: false,
                    wordSelectionTrigger: activeWordTrigger,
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
                            let latestText = document.textBoxes.first(where: { $0.id == closedID })?.text ?? ""
                            let isEmptyText = latestText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            if isEmptyText {
                                document.textBoxes.removeAll { $0.id == closedID }
                                if selectedTextBoxID == closedID { selectedTextBoxID = nil }
                                highlightedHitRect = nil
                            } else if let idx = document.textBoxes.firstIndex(where: { $0.id == closedID }) {
                                scheduleOCRAndSave(pageIndex: document.textBoxes[idx].pageIndex)
                            }
                        }
                    }
                )
                .frame(width: canonicalW, height: canonicalH, alignment: .topLeading)
                .allowsHitTesting(isEditing)

                if !isEditing {
                    Color.white.opacity(0.001)
                        .contentShape(Rectangle())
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
                        .contentShape(Circle().inset(by: -12))
                        .gesture(
                            DragGesture(minimumDistance: 2, coordinateSpace: .named("EditorCanvasSpace"))
                                .onChanged { val in
                                    VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                                    handleTextBoxWidthDragChanged(box: box, translationWidth: val.translation.width)
                                }
                                .onEnded { _ in
                                    VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                                    textBoxWidthDragStart = nil
                                    document.modifiedAt = Date()
                                    onSaveDocument(document)
                                }
                        )
                        .position(x: w, y: h * 0.5)
                }
            }
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 5, coordinateSpace: .named("RootSplitEditorSpace"))
                .onChanged { val in
                    let dividerX = max(120, containerSize.width) + 2
                    if secondaryDocument != nil, isSelectedBox, !isEditing, !box.isLocked, val.location.x > dividerX {
                        if imageDragStartRect == nil {
                            imageDragStartRect = box.rect
                        }
                        if let base = imageDragStartRect,
                           let idx = document.textBoxes.firstIndex(where: { $0.id == box.id }) {
                            document.textBoxes[idx].rect = base
                        }
                        crossPaneDragActiveTargetIsSecondary = true
                        crossPaneDragLabel = "Drop to Pull Linked Text"
                        return
                    }
                    if crossPaneDragActiveTargetIsSecondary != nil {
                        crossPaneDragActiveTargetIsSecondary = nil
                    }
                    handleTextBoxDragChanged(
                        box: box,
                        isSelectedBox: isSelectedBox,
                        isEditing: isEditing,
                        translation: val.translation
                    )
                }
                .onEnded { val in
                    let dividerX = max(120, containerSize.width) + 2
                    if secondaryDocument != nil,
                       crossPaneDragActiveTargetIsSecondary == true,
                       val.location.x > dividerX {
                        crossPaneDragActiveTargetIsSecondary = nil
                        if let base = imageDragStartRect,
                           let idx = document.textBoxes.firstIndex(where: { $0.id == box.id }) {
                            document.textBoxes[idx].rect = base
                        }
                        imageDragStartRect = nil
                        let localRight = CGPoint(x: val.location.x - dividerX, y: val.location.y)
                        let dropCanvasPt = splitSecondaryViewport.viewToCanvas(localRight)
                        pullExcerptFromPrimaryToSplit(
                            kind: .extractedText,
                            explicitRect: box.rect,
                            explicitPageIndex: box.pageIndex,
                            explicitText: box.text,
                            explicitDropPoint: dropCanvasPt
                        )
                        return
                    }
                    crossPaneDragActiveTargetIsSecondary = nil
                    handleTextBoxDragEnded(boxID: box.id)
                }
        )
        .simultaneousGesture(
            SpatialTapGesture(count: 2, coordinateSpace: .local)
                .onEnded { val in
                    if activeTool == .textBox || isSelectedBox || isEditing {
                        let localCanvasPt = CGPoint(
                            x: max(0, min(canonicalW, val.location.x / max(0.1, viewport.zoom))),
                            y: max(0, min(canonicalH, val.location.y / max(0.1, viewport.zoom)))
                        )
                        pendingTextBoxWordSelect = (box.id, RichTextWordSelectionTrigger(localPoint: localCanvasPt))
                        selectedShapeID = nil
                        selectedTextBoxID = box.id
                        editingTextBoxID = box.id
                    }
                }
        )
        .onTapGesture {
            if activeTool == .textBox || isEditing {
                selectedShapeID = nil
                if isSelectedBox {
                    editingTextBoxID = box.id
                } else {
                    selectedTextBoxID = box.id
                }
            }
        }
        .allowsHitTesting(isEditing || isSelectedBox)
        .position(x: tl.x + w * 0.5, y: tl.y + h * 0.5)
        .zIndex(box.zOrder)
    }

    private func handleTextBoxWidthDragChanged(box: NoteTextBox, translationWidth: CGFloat) {
        if textBoxWidthDragStart == nil {
            pushUndoSnapshot()
            textBoxWidthDragStart = (box.id, box.rect.width)
        }
        guard let start = textBoxWidthDragStart,
              start.id == box.id,
              let idx = document.textBoxes.firstIndex(where: { $0.id == box.id }) else { return }
        let dx = Double(translationWidth) / Double(viewport.zoom)
        document.textBoxes[idx].rect.width = max(90.0, start.width + dx)
    }

    private func handleTextBoxDragChanged(
        box: NoteTextBox,
        isSelectedBox: Bool,
        isEditing: Bool,
        translation: CGSize
    ) {
        guard isSelectedBox, !isEditing, !box.isLocked else { return }
        if imageDragStartRect == nil {
            pushUndoSnapshot()
            imageDragStartRect = box.rect
        }
        guard let base = imageDragStartRect,
              let idx = document.textBoxes.firstIndex(where: { $0.id == box.id }) else { return }
        let zoom = Double(viewport.zoom)
        let dx = Double(translation.width) / zoom
        let dy = Double(translation.height) / zoom
        let candidate = RectD(x: base.x + dx, y: base.y + dy, width: base.width, height: base.height)
        let bounded = clampedLiveCrossPageRect(candidate)
        document.textBoxes[idx].rect.x = bounded.x
        document.textBoxes[idx].rect.y = bounded.y
        document.textBoxes[idx].pageIndex = pageIndex(at: Vec2(bounded.midX, bounded.midY))
    }

    private func handleTextBoxDragEnded(boxID: UUID) {
        guard imageDragStartRect != nil else { return }
        if let idx = document.textBoxes.firstIndex(where: { $0.id == boxID }) {
            let snapped = clampedEmbedRect(document.textBoxes[idx].rect)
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
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    @ViewBuilder
    private var lassoSelectionOverlay: some View {
        // C. Lasso Visual Selection Outline (Freeform keeps true freeform contour; Box keeps clean rect)
        if let sRect = shiftedLassoRect {
            let tl = viewport.canvasToView(Vec2(sRect.x, sRect.y))
            let w = max(44, CGFloat(sRect.width) * viewport.zoom)
            let h = max(44, CGFloat(sRect.height) * viewport.zoom)

            if !styleState.lassoBoxMode && shiftedLassoPolygon.count >= 3 {
                Path { p in
                    let vPts = shiftedLassoPolygon.map { viewport.canvasToView($0) }
                    p.move(to: vPts[0])
                    for pt in vPts.dropFirst() {
                        p.addLine(to: pt)
                    }
                    p.closeSubpath()
                }
                .fill(palette.accentBlue.opacity(0.06))
                .overlay(
                    Path { p in
                        let vPts = shiftedLassoPolygon.map { viewport.canvasToView($0) }
                        p.move(to: vPts[0])
                        for pt in vPts.dropFirst() {
                            p.addLine(to: pt)
                        }
                        p.closeSubpath()
                    }
                    .stroke(palette.accentBlue, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                )
                .allowsHitTesting(false)
            } else {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(palette.accentBlue.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .stroke(palette.accentBlue, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    )
                    .frame(width: w, height: h)
                    .allowsHitTesting(false)
                    .position(x: tl.x + w * 0.5, y: tl.y + h * 0.5)
            }

            // Compact bounded grab handle at top-left edge so touch OR Pencil can also drag cleanly
            HStack(spacing: 4) {
                Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                    .font(.system(size: 11, weight: .bold))
                Text("Move")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(palette.accentBadgeForeground)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(palette.accentBadgeBackground, in: Capsule())
            .shadow(radius: 4)
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("RootSplitEditorSpace"))
                    .onChanged { val in
                        let dividerX = max(120, containerSize.width) + 2
                        if secondaryDocument != nil, val.location.x > dividerX {
                            lassoDragTranslationCanvas = .zero
                            crossPaneDragActiveTargetIsSecondary = true
                            crossPaneDragLabel = "Drop to Pull Linked Excerpt"
                            return
                        }
                        if crossPaneDragActiveTargetIsSecondary != nil {
                            crossPaneDragActiveTargetIsSecondary = nil
                        }
                        lassoDragTranslationCanvas = clampedLassoDragTranslation(Vec2(
                            Double(val.translation.width / viewport.zoom),
                            Double(val.translation.height / viewport.zoom)
                        ))
                    }
                    .onEnded { val in
                        let dividerX = max(120, containerSize.width) + 2
                        if secondaryDocument != nil,
                           crossPaneDragActiveTargetIsSecondary == true,
                           val.location.x > dividerX {
                            crossPaneDragActiveTargetIsSecondary = nil
                            lassoDragTranslationCanvas = .zero
                            let localRight = CGPoint(x: val.location.x - dividerX, y: val.location.y)
                            let dropCanvasPt = splitSecondaryViewport.viewToCanvas(localRight)
                            pullExcerptFromPrimaryToSplit(
                                kind: .visualSnapshot,
                                explicitDropPoint: dropCanvasPt
                            )
                            return
                        }
                        crossPaneDragActiveTargetIsSecondary = nil
                        commitLassoTranslation()
                    }
            )
            .position(x: tl.x + 36, y: max(26, tl.y - 16))

            // Corner resize anchors (same handle visuals as element transforms):
            // drag a corner to scale the whole selection about the opposite corner.
            ForEach(0..<4, id: \.self) { cornerIdx in
                lassoResizeCornerHandle(
                    cornerIndex: cornerIdx,
                    tl: tl,
                    w: w,
                    h: h
                )
            }

            if isKeyObjectAlignmentMode {
                let selSets = currentLassoSelectionSets
                if selSets.count >= 2 {
                    keyObjectSelectionOverlay(
                        selection: selSets,
                        lassoTopLeft: tl,
                        lassoWidth: w,
                        selectionRect: sRect
                    )
                }
            }
        }
    }

    @ViewBuilder
    private func keyObjectSelectionOverlay(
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
                    alignmentKeyObjectID = item.id
                    showToast("Key Object locked — choose an Align option")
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

    /// One corner resize anchor for the lasso selection. Mirrors the white
    /// circle + accent ring look of the shape/image/text transform handles.
    @ViewBuilder
    private func lassoResizeCornerHandle(
        cornerIndex: Int,
        tl: CGPoint,
        w: CGFloat,
        h: CGFloat
    ) -> some View {
        // (nx, ny) selects which corner of the selection rect this is.
        let specs: [(CGFloat, CGFloat)] = [(0, 0), (1, 0), (0, 1), (1, 1)]
        let spec = specs[cornerIndex]
        Circle()
            .fill(Color.white)
            .overlay(Circle().stroke(palette.accentBlue, lineWidth: 2))
            .frame(width: 14, height: 14)
            .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            .overlay(
                Circle()
                    .fill(palette.accentBlue)
                    .frame(width: 4, height: 4)
                    .allowsHitTesting(false)
            )
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .position(x: tl.x + spec.0 * w, y: tl.y + spec.1 * h)
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("EditorCanvasSpace"))
                    .onChanged { val in
                        startOrContinueLassoResize(corner: spec, translation: val.translation)
                    }
                    .onEnded { _ in
                        finishLassoResize()
                    }
            )
    }

    private func startOrContinueLassoResize(
        corner spec: (CGFloat, CGFloat),
        translation: CGSize
    ) {
        VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
        if lassoResizeStartRect == nil {
            // Ignore the zero-translation first tick so a bare tap on a handle
            // never pushes an undo entry.
            guard translation.width != 0 || translation.height != 0 else { return }
            let selection = currentLassoSelectionSets
            guard !selection.isEmpty else { return }
            let snapshot = CanvasSelectionTransforms.captureScaleSnapshot(of: document, selection: selection)
            guard !snapshot.isEmpty else { return }
            pushUndoSnapshot()
            lassoResizeStartRect = lassoSelectionRect
            lassoResizeBasePolygon = lassoSelectionPolygon
            lassoResizeSnapshot = snapshot
            lassoResizeCorner = spec
        }
        guard let base = lassoResizeStartRect,
              let snapshot = lassoResizeSnapshot,
              let corner = lassoResizeCorner else { return }

        let dx = Double(translation.width / viewport.zoom)
        let dy = Double(translation.height / viewport.zoom)
        // Anchor = the corner opposite the dragged one.
        let anchor = Vec2(
            corner.0 == 0 ? base.maxX : base.x,
            corner.1 == 0 ? base.maxY : base.y
        )
        let minSide = 24.0
        var newW = max(minSide, corner.0 == 0 ? base.width - dx : base.width + dx)
        var newH = max(minSide, corner.1 == 0 ? base.height - dy : base.height + dy)
        // Two-finger Shift hold: lock the resize to the selection's existing
        // aspect ratio so strokes/images scale uniformly in their own shape.
        if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.14) {
            if abs(dx) >= abs(dy) {
                newH = max(minSide, newW * base.height / max(base.width, 1.0))
            } else {
                newW = max(minSide, newH * base.width / max(base.height, 1.0))
            }
        }
        // Pages mode: keep the scaled selection inside the current page so the
        // lasso resize can never push elements past the page boundary.
        if document.layoutMode != .whiteboard, !document.pages.isEmpty {
            let bounds = pageBoundsRect(forPageIndex: pageIndex(at: Vec2(base.midX, base.midY)))
            let margin = 8.0
            if corner.0 == 0 {
                newW = min(newW, max(minSide, anchor.x - (bounds.x + margin)))
            } else {
                newW = min(newW, max(minSide, (bounds.maxX - margin) - anchor.x))
            }
            if corner.1 == 0 {
                newH = min(newH, max(minSide, anchor.y - (bounds.y + margin)))
            } else {
                newH = min(newH, max(minSide, (bounds.maxY - margin) - anchor.y))
            }
        }
        let sx = newW / max(base.width, 1.0)
        let sy = newH / max(base.height, 1.0)
        guard sx > 0.02, sy > 0.02, (sx != 1.0 || sy != 1.0) else { return }

        var doc = document
        CanvasSelectionTransforms.applyScale(
            snapshot,
            scaleX: sx,
            scaleY: sy,
            anchor: anchor,
            into: &doc,
            pageIndexForPoint: { pageIndex(at: $0) }
        )
        doc.modifiedAt = Date()
        document = doc

        // Track the selection outline live so the handles stay under the finger.
        let newRect = RectD(
            x: corner.0 == 1 ? anchor.x : anchor.x - newW,
            y: corner.1 == 1 ? anchor.y : anchor.y - newH,
            width: newW,
            height: newH
        )
        lassoSelectionRect = newRect
        if !lassoResizeBasePolygon.isEmpty {
            lassoSelectionPolygon = lassoResizeBasePolygon.map { p in
                Vec2(anchor.x + (p.x - anchor.x) * sx, anchor.y + (p.y - anchor.y) * sy)
            }
        }
        // Keep the Metal ink layer live: selected strokes move in the spatial
        // index as they scale (same incremental pattern as the eraser gesture).
        let sSet = Set(lassoSelectedStrokeIDs)
        if !sSet.isEmpty {
            for stroke in doc.strokes where sSet.contains(stroke.id) {
                spatialIndex.remove(id: stroke.id)
                spatialIndex.insert(stroke)
            }
            canvasStructureNonce += 1
        }
    }

    private func finishLassoResize() {
        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
        guard lassoResizeStartRect != nil else { return }
        // A Shift-locked resize just committed: the modifier fingers will lift
        // next, and that lift must not fire a two-finger-tap Undo.
        if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.3) {
            VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
        }
        lassoResizeStartRect = nil
        lassoResizeSnapshot = nil
        lassoResizeCorner = nil
        lassoResizeBasePolygon = []
        spatialIndex.rebuild(from: document.strokes)
        recomputeLassoSelectionBounds()
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private var currentLassoSelectionSets: CanvasSelectionSets {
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
    private var embeddedImageOverlaysLayer: some View {
        // D. Embedded Photos & Scanned Document Images (UUID-safe direct lookup: avoids ForEach($document.images) index bindings!)
        if let imgID = selectedImageID,
           let imgObj = document.images.first(where: { $0.id == imgID }) {
            let isLassoMoving = Set(lassoSelectedImageIDs).contains(imgObj.id)
            let dxCanvas = isLassoMoving ? lassoDragTranslationCanvas.x : 0
            let dyCanvas = isLassoMoving ? lassoDragTranslationCanvas.y : 0
            let tl = viewport.canvasToView(Vec2(imgObj.rect.x + dxCanvas, imgObj.rect.y + dyCanvas))
            let w = max(32, CGFloat(imgObj.rect.width) * viewport.zoom)
            let h = max(32, CGFloat(imgObj.rect.height) * viewport.zoom)

            ZStack {
                Color.white.opacity(0.001)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 4, coordinateSpace: .named("RootSplitEditorSpace"))
                            .onChanged { val in
                                selectedImageID = imgID
                                if imageDragStartRect == nil {
                                    pushUndoSnapshot()
                                    imageDragStartRect = document.images.first(where: { $0.id == imgID })?.rect
                                }
                                let dividerX = max(120, containerSize.width) + 2
                                if secondaryDocument != nil, val.location.x > dividerX,
                                   let base = imageDragStartRect,
                                   let idx = document.images.firstIndex(where: { $0.id == imgID }) {
                                    document.images[idx].rect = base
                                    crossPaneDragActiveTargetIsSecondary = true
                                    crossPaneDragLabel = "Drop to Pull Linked Image"
                                    return
                                }
                                if crossPaneDragActiveTargetIsSecondary != nil {
                                    crossPaneDragActiveTargetIsSecondary = nil
                                }
                                if let base = imageDragStartRect,
                                   let idx = document.images.firstIndex(where: { $0.id == imgID }) {
                                    let candidate = RectD(
                                        x: base.x + Double(val.translation.width / viewport.zoom),
                                        y: base.y + Double(val.translation.height / viewport.zoom),
                                        width: base.width,
                                        height: base.height
                                    )
                                    let bounded = clampedLiveCrossPageRect(candidate)
                                    document.images[idx].rect = bounded
                                    document.images[idx].pageIndex = pageIndex(at: Vec2(bounded.midX, bounded.midY))
                                }
                            }
                            .onEnded { val in
                                let dividerX = max(120, containerSize.width) + 2
                                if secondaryDocument != nil,
                                   crossPaneDragActiveTargetIsSecondary == true,
                                   val.location.x > dividerX,
                                   let base = imageDragStartRect {
                                    crossPaneDragActiveTargetIsSecondary = nil
                                    if let idx = document.images.firstIndex(where: { $0.id == imgID }) {
                                        document.images[idx].rect = base
                                    }
                                    imageDragStartRect = nil
                                    let localRight = CGPoint(x: val.location.x - dividerX, y: val.location.y)
                                    let dropCanvasPt = splitSecondaryViewport.viewToCanvas(localRight)
                                    pullExcerptFromPrimaryToSplit(
                                        kind: .visualSnapshot,
                                        explicitRect: imgObj.rect,
                                        explicitPageIndex: imgObj.pageIndex,
                                        explicitImageFilename: imgObj.assetFilename,
                                        explicitDropPoint: dropCanvasPt
                                    )
                                    return
                                }
                                if let idx = document.images.firstIndex(where: { $0.id == imgID }) {
                                    let snapped = clampedEmbedRect(document.images[idx].rect)
                                    document.images[idx].rect = snapped.rect
                                    document.images[idx].pageIndex = snapped.pageIndex
                                }
                                crossPaneDragActiveTargetIsSecondary = nil
                                imageDragStartRect = nil
                                document.modifiedAt = Date()
                                onSaveDocument(document)
                            }
                    )
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.48, maximumDistance: 14)
                            .onEnded { _ in
                                selectedImageID = imgID
                                longPressCanvasMenuPoint = Vec2(
                                    imgObj.rect.midX,
                                    max(imgObj.rect.y + 32, imgObj.rect.midY - min(imgObj.rect.height * 0.2, 60))
                                )
                            }
                    )
                    .onTapGesture {
                        selectedImageID = nil
                    }

                Rectangle()
                    .stroke(palette.accentBlue, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                    .allowsHitTesting(false)
                imageResizeHandles(imageID: imgID, width: w, height: h)
            }
            .frame(width: w, height: h)
            .position(x: tl.x + w * 0.5, y: tl.y + h * 0.5)
        }
    }

    @ViewBuilder
    private func imageResizeHandles(imageID: UUID, width: CGFloat, height: CGFloat) -> some View {
        let corners: [(CGFloat, CGFloat, Bool, Bool)] = [
            (0, 0, true, true),
            (1, 0, false, true),
            (0, 1, true, false),
            (1, 1, false, false)
        ]
        ForEach(0..<corners.count, id: \.self) { i in
            let spec = corners[i]
            ZStack {
                Color.clear
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(palette.accentBlue, lineWidth: 2.2))
                    .frame(width: 18, height: 18)
                    .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("EditorCanvasSpace"))
                    .onChanged { val in
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                        if imageDragStartRect == nil {
                            pushUndoSnapshot()
                            imageDragStartRect = document.images.first(where: { $0.id == imageID })?.rect
                        }
                        guard let base = imageDragStartRect,
                              let idx = document.images.firstIndex(where: { $0.id == imageID }) else { return }
                        let dx = Double(val.translation.width / viewport.zoom)
                        let dy = Double(val.translation.height / viewport.zoom)
                        var nx = base.x
                        var ny = base.y
                        var nw = base.width
                        var nh = base.height
                        if spec.2 {
                            let shift = min(dx, base.width - 36)
                            nx += shift
                            nw -= shift
                        } else {
                            nw = max(36, base.width + dx)
                        }
                        if spec.3 {
                            let shift = min(dy, base.height - 36)
                            ny += shift
                            nh -= shift
                        } else {
                            nh = max(36, base.height + dy)
                        }
                        // Two-finger Shift hold: lock to the image's existing
                        // aspect ratio so it scales uniformly.
                        if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.14) {
                            if abs(dx) >= abs(dy) {
                                nh = max(36, nw * base.height / max(base.width, 1.0))
                                if spec.3 { ny = base.maxY - nh } // top edge dragged: keep bottom anchored
                            } else {
                                nw = max(36, nh * base.width / max(base.height, 1.0))
                                if spec.2 { nx = base.maxX - nw } // left edge dragged: keep right anchored
                            }
                        }
                        let candidate = RectD(x: nx, y: ny, width: nw, height: nh)
                        let pIdx = pageIndex(at: Vec2(base.midX, base.midY))
                        document.images[idx].rect = clampedEmbedResizeRect(
                            candidate,
                            pageIndex: pIdx,
                            minWidth: 36,
                            minHeight: 36
                        )
                    }
                    .onEnded { _ in
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                        // A Shift-locked image resize just committed: the
                        // modifier fingers lift next — never read as Undo.
                        if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.3) {
                            VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
                        }
                        imageDragStartRect = nil
                        document.modifiedAt = Date()
                        onSaveDocument(document)
                    }
            )
            .position(x: spec.0 * width, y: spec.1 * height)
        }
    }

    private static func constrainedShapeAspectAndVertices(
        for shape: ShapeObject,
        base: RectD
    ) -> (aspect: Double, snappedVertices: [Vec2]?) {
        guard shape.kind == .triangle else {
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

    @ViewBuilder
    private func shapeResizeHandles(shape: ShapeObject, width: CGFloat, height: CGFloat) -> some View {
        let shapeID = shape.id
        let handleOffsets: [(CGFloat, CGFloat, Bool, Bool, Bool, Bool)] = [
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

        ForEach(0..<handleOffsets.count, id: \.self) { i in
            let spec = handleOffsets[i]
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
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("EditorCanvasSpace"))
                        .onChanged { val in
                            VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                            let currentShape = document.shapes.first(where: { $0.id == shapeID }) ?? shape
                            if shapeDragStartRect == nil {
                                pushUndoSnapshot()
                                shapeDragStartRect = currentShape.rect
                                shapeDragStartVertices = currentShape.customVertices
                            }
                            guard let base = shapeDragStartRect else { return }
                            let dx = Double(val.translation.width / viewport.zoom)
                            let dy = Double(val.translation.height / viewport.zoom)
                            var newX = base.x
                            var newY = base.y
                            var newW = base.width
                            var newH = base.height
                            if spec.2 { let d = min(dx, base.width - 20); newX += d; newW -= d }
                            if spec.3 { let d = min(dy, base.height - 20); newY += d; newH -= d }
                            if spec.4 { newW = max(20, base.width + dx) }
                            if spec.5 { newH = max(20, base.height + dy) }

                            if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.14) {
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
                                if let snappedVerts = specResult.snappedVertices,
                                   let idx = document.shapes.firstIndex(where: { $0.id == shapeID }) {
                                    document.shapes[idx].customVertices = snappedVerts
                                }
                            } else if let idx = document.shapes.firstIndex(where: { $0.id == shapeID }),
                                      document.shapes[idx].customVertices != shapeDragStartVertices {
                                document.shapes[idx].customVertices = shapeDragStartVertices
                            }

                            var nextRect = RectD(x: newX, y: newY, width: newW, height: newH)
                            if document.layoutMode != .whiteboard {
                                nextRect = clampedShapeRect(nextRect, within: pageBoundsRect(forPageIndex: currentShape.pageIndex))
                            }
                            liveShapeTransform = (shapeID, nextRect, currentShape.rotation)
                        }
                        .onEnded { _ in
                            commitDirectShapeTransform(shapeID: shapeID)
                        }
                )
                .position(x: spec.0 * width, y: spec.1 * height)
        }
    }

    @ViewBuilder
    private func shapeChainDirectionalHandles(shape: ShapeObject, width: CGFloat, height: CGFloat) -> some View {
        let shapeID = shape.id
        let isRotatableClosed = shape.kind != .arrow && shape.kind != .connector
        if isRotatableClosed {
            let specs: [(ShapeChainDirection, String, CGFloat, CGFloat)] = [
                (.up, "arrow.up", width * 0.5, -20),
                (.right, "arrow.right", width + 20, height * 0.5),
                (.down, "arrow.down", width * 0.5, height + 20),
                (.left, "arrow.left", -20, height * 0.5)
            ]
            ForEach(Array(specs.enumerated()), id: \.offset) { _, spec in
                if chainDirectionFits(shape: shape, direction: spec.0) {
                    Button {
                        chainNewShapeFrom(shapeID: shapeID, direction: spec.0)
                    } label: {
                        Image(systemName: spec.1)
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(palette.accentBlue, in: Circle())
                            .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                            .shadow(color: .black.opacity(0.24), radius: 3, y: 1)
                    }
                    .buttonStyle(.plain)
                    .contentShape(Circle().inset(by: -8))
                    .position(x: spec.2, y: spec.3)
                }
            }
        }
    }

    @ViewBuilder
    private func shapeRotateKnob(shape: ShapeObject, width: CGFloat, height: CGFloat, centerScreen: CGPoint) -> some View {
        let shapeID = shape.id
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
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .named("EditorCanvasSpace"))
                        .onChanged { val in
                            let currentShape = document.shapes.first(where: { $0.id == shapeID }) ?? shape
                            if shapeRotateStartAngle == nil {
                                pushUndoSnapshot()
                                shapeRotateStartAngle = currentShape.rotation
                            }
                            let dx = Double(val.location.x - centerScreen.x)
                            let dy = Double(val.location.y - centerScreen.y)
                            var rawAngle = atan2(dy, dx) - (.pi * 0.5)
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
                            commitDirectShapeTransform(shapeID: shapeID)
                        }
                )
                .position(x: width * 0.5, y: height + 49)
        }
    }

    private enum ShapeChainDirection {
        case up, right, down, left
    }

    /// Pages mode only: a chain handle is shown only when the chained shape
    /// would land fully inside the current page. Chaining in a direction that
    /// would overflow the page boundary is hidden/disabled.
    private func chainDirectionFits(shape: ShapeObject, direction: ShapeChainDirection) -> Bool {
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

    private func chainNewShapeFrom(shapeID: UUID, direction: ShapeChainDirection) {
        guard let source = document.shapes.first(where: { $0.id == shapeID }),
              source.kind != .arrow && source.kind != .connector,
              chainDirectionFits(shape: source, direction: direction) else { return }
        pushUndoSnapshot()

        let localDir: Vec2
        let halfExtent: Double
        switch direction {
        case .up:
            localDir = Vec2(0, -1)
            halfExtent = source.rect.height * 0.5
        case .right:
            localDir = Vec2(1, 0)
            halfExtent = source.rect.width * 0.5
        case .down:
            localDir = Vec2(0, 1)
            halfExtent = source.rect.height * 0.5
        case .left:
            localDir = Vec2(-1, 0)
            halfExtent = source.rect.width * 0.5
        }

        let cosR = cos(source.rotation)
        let sinR = sin(source.rotation)
        let dir = Vec2(
            localDir.x * cosR - localDir.y * sinR,
            localDir.x * sinR + localDir.y * cosR
        )
        let gap = 64.0
        let sourceCenter = Vec2(
            source.rect.x + source.rect.width * 0.5,
            source.rect.y + source.rect.height * 0.5
        )
        let arrowStart = sourceCenter + Vec2(dir.x * halfExtent, dir.y * halfExtent)
        let arrowEnd = arrowStart + Vec2(dir.x * gap, dir.y * gap)
        let newCenter = arrowEnd + Vec2(dir.x * halfExtent, dir.y * halfExtent)

        let connector = ShapeObject(
            kind: .arrow,
            rect: arrowBoundingRect(start: arrowStart, end: arrowEnd, control: nil),
            strokeColor: source.strokeColor,
            fillColor: nil,
            strokeWidth: max(2.0, source.strokeWidth),
            dashPattern: source.dashPattern,
            pageIndex: source.pageIndex,
            lineStart: arrowStart,
            lineEnd: arrowEnd,
            toolKind: source.toolKind,
            zOrder: source.zOrder - 0.1
        )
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
            polygonSides: source.polygonSides,
            cornerRadius: source.cornerRadius,
            isLocked: false,
            toolKind: source.toolKind,
            zOrder: source.zOrder,
            parentStickerID: source.parentStickerID
        )
        StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
            &nextShape,
            in: document.stickers,
            layoutMode: document.layoutMode
        )

        document.shapes.append(connector)
        document.shapes.append(nextShape)
        selectedShapeID = nextShape.id
        editingShapeLabelID = nil
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func arrowBoundingRect(start: Vec2, end: Vec2, control: Vec2?) -> RectD {
        let pts = control.map { [start, end, $0] } ?? [start, end]
        let b = RectD.bounding(points: pts, padding: 6.0)
        return RectD(x: b.x, y: b.y, width: max(16.0, b.width), height: max(16.0, b.height))
    }

    private func arrowCurveHitPath(p1: CGPoint, p2: CGPoint, pCtrl: CGPoint?) -> Path {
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
    private func arrowShapeOverlay(shape: ShapeObject, lassoShifted: Bool) -> some View {
        let shapeID = shape.id
        let shift = (lassoShifted && !shape.isLocked) ? lassoDragTranslationCanvas : .zero
        let liveOv = (liveArrowTransform?.id == shapeID) ? liveArrowTransform : nil
        let baseStart = liveOv?.start ?? shape.lineStart ?? Vec2(shape.rect.x, shape.rect.y)
        let baseEnd = liveOv?.end ?? shape.lineEnd ?? Vec2(shape.rect.maxX, shape.rect.maxY)
        let baseCtrl = (liveOv != nil) ? liveOv?.control : shape.controlPoint
        let sPt = baseStart + shift
        let ePt = baseEnd + shift
        let cPt = baseCtrl.map { $0 + shift }
        let midCanvas = cPt.map { ($0 * 2.0 + sPt + ePt) * 0.25 } ?? (sPt + ePt) * 0.5

        let p1 = viewport.canvasToView(sPt)
        let p2 = viewport.canvasToView(ePt)
        let pCtrl = cPt.map { viewport.canvasToView($0) }
        let pMid = viewport.canvasToView(midCanvas)
        let isSel = (selectedShapeID == shapeID)
        let hitEnabled = isSel
        let hitPath = arrowCurveHitPath(p1: p1, p2: p2, pCtrl: pCtrl)
            .strokedPath(StrokeStyle(lineWidth: 28, lineCap: .round, lineJoin: .round))

        ZStack(alignment: .topLeading) {
            hitPath
                .fill(Color.white.opacity(0.001))
                .contentShape(hitPath)
                .allowsHitTesting(hitEnabled)
                .onTapGesture {
                    selectedTextBoxID = nil
                    editingShapeLabelID = nil
                    selectedShapeID = shapeID
                }
                .gesture(
                    DragGesture(minimumDistance: 4, coordinateSpace: .named("EditorCanvasSpace"))
                        .onChanged { value in
                            let currentShape = document.shapes.first(where: { $0.id == shapeID }) ?? shape
                            guard (activeTool == .shapes || isSel), !currentShape.isLocked else { return }
                            selectedShapeID = shapeID
                            selectedTextBoxID = nil
                            if arrowDragStart == nil {
                                pushUndoSnapshot()
                                arrowDragStart = (baseStart, baseEnd, baseCtrl)
                            }
                            if let base = arrowDragStart {
                                let delta = Vec2(Double(value.translation.width / viewport.zoom), Double(value.translation.height / viewport.zoom))
                                var nextStart = base.start + delta
                                var nextEnd = base.end + delta
                                var nextControl = base.control.map { $0 + delta }
                                if document.layoutMode != .whiteboard {
                                    let bounds = pageBoundsRect(forPageIndex: currentShape.pageIndex)
                                    nextStart = clampedShapePoint(nextStart, within: bounds)
                                    nextEnd = clampedShapePoint(nextEnd, within: bounds)
                                    nextControl = nextControl.map { clampedShapePoint($0, within: bounds) }
                                }
                                liveArrowTransform = (shapeID, nextStart, nextEnd, nextControl)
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
    }

    @ViewBuilder
    private func arrowEndpointKnob(
        shapeID: UUID,
        isStart: Bool,
        position: CGPoint,
        curStart: Vec2,
        curEnd: Vec2,
        curCtrl: Vec2?
    ) -> some View {
        Circle()
            .fill(Color.white)
            .overlay(Circle().stroke(palette.accentBlue, lineWidth: 2.2))
            .shadow(radius: 2)
            .frame(width: 14, height: 14)
            .contentShape(Circle().inset(by: -12))
            .gesture(
                DragGesture(minimumDistance: 2, coordinateSpace: .named("EditorCanvasSpace"))
                    .onChanged { val in
                        if arrowDragStart == nil {
                            pushUndoSnapshot()
                            arrowDragStart = (curStart, curEnd, curCtrl)
                        }
                        guard let base = arrowDragStart else { return }
                        let delta = Vec2(Double(val.translation.width / viewport.zoom), Double(val.translation.height / viewport.zoom))
                        var nextS = isStart ? (base.start + delta) : base.start
                        var nextE = isStart ? base.end : (base.end + delta)
                        if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.14) {
                            if isStart {
                                nextS = VeritasShapeConstraintHelper.snapEndpoint45(from: nextE, to: nextS)
                            } else {
                                nextE = VeritasShapeConstraintHelper.snapEndpoint45(from: nextS, to: nextE)
                            }
                        }
                        var nextCtrl = base.control
                        if document.layoutMode != .whiteboard,
                           let pageIdx = document.shapes.first(where: { $0.id == shapeID })?.pageIndex {
                            let bounds = pageBoundsRect(forPageIndex: pageIdx)
                            nextS = clampedShapePoint(nextS, within: bounds)
                            nextE = clampedShapePoint(nextE, within: bounds)
                            nextCtrl = nextCtrl.map { clampedShapePoint($0, within: bounds) }
                        }
                        liveArrowTransform = (shapeID, nextS, nextE, nextCtrl)
                    }
                    .onEnded { _ in
                        commitDirectArrowTransform(shapeID: shapeID)
                    }
            )
            .position(x: position.x, y: position.y)
    }

    @ViewBuilder
    private func arrowBendKnob(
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
            document.shapes[idx].controlPoint = nil
            let s = document.shapes[idx].lineStart ?? curStart
            let e = document.shapes[idx].lineEnd ?? curEnd
            document.shapes[idx].rect = arrowBoundingRect(start: s, end: e, control: nil)
            document.modifiedAt = Date()
            onSaveDocument(document)
        }
        .gesture(
            DragGesture(minimumDistance: 2, coordinateSpace: .named("EditorCanvasSpace"))
                .onChanged { val in
                    if arrowDragStart == nil {
                        pushUndoSnapshot()
                        arrowDragStart = (curStart, curEnd, curCtrl)
                    }
                    guard let base = arrowDragStart else { return }
                    let delta = Vec2(Double(val.translation.width / viewport.zoom), Double(val.translation.height / viewport.zoom))
                    let chordMid = (base.start + base.end) * 0.5
                    let baseMid = base.control.map { ($0 * 2.0 + base.start + base.end) * 0.25 } ?? chordMid
                    let targetMid = baseMid + delta
                    let snapTol = 6.0 / max(Double(viewport.zoom), 0.25)
                    var nextCtrl: Vec2? = targetMid.distance(to: chordMid) <= snapTol
                        ? nil
                        : Vec2(targetMid.x * 2.0 - chordMid.x, targetMid.y * 2.0 - chordMid.y)
                    if document.layoutMode != .whiteboard,
                       let pageIdx = document.shapes.first(where: { $0.id == shapeID })?.pageIndex {
                        nextCtrl = nextCtrl.map { clampedShapePoint($0, within: pageBoundsRect(forPageIndex: pageIdx)) }
                    }
                    liveArrowTransform = (shapeID, base.start, base.end, nextCtrl)
                }
                .onEnded { _ in
                    commitDirectArrowTransform(shapeID: shapeID)
                }
        )
        .position(x: position.x, y: position.y)
    }

    // MARK: - Top / Bottom / Left / Right Floating Toolbar & Chrome

    private var hasActiveToolbarSubTray: Bool {
        switch activeTool {
        case .pen, .fountain, .calligraphy, .pencil, .highlighter, .eraser, .shapes, .lasso, .tape, .pointer:
            return true
        default:
            return false
        }
    }

    @ViewBuilder
    private var topNavLeftCluster: some View {
        HStack(spacing: 6) {
            Button(action: dismissPrimaryEditor) {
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

            Button {
                withAnimation(.spring(response: 0.28)) { showNoteSwitcher.toggle() }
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

            if !backlinksBadgeLinks.isEmpty {
                Button {
                    showBacklinksPopover.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.uturn.backward.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text("\(backlinksBadgeLinks.count)")
                            .font(.system(size: 12, weight: .bold))
                    }
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 10)
                    .frame(height: 36)
                    .background(palette.accentBadgeBackground, in: Capsule())
                    .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                }
                .buttonStyle(.plain)
                .help("Pages citing this note")
                .popover(isPresented: $showBacklinksPopover) {
                    backlinksPopoverContent
                }
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var topNavRightCluster: some View {
        let targetsSecondary = (isDualCanvasSplit && focusedSplitPaneIsSecondary && secondaryDocument != nil)
        let activeCanUndo = (focusedSplitPaneIsSecondary && secondaryDocument != nil) ? canSplitUndo : !undoStack.isEmpty
        let activeCanRedo = (focusedSplitPaneIsSecondary && secondaryDocument != nil) ? canSplitRedo : !redoStack.isEmpty

        HStack(spacing: 4) {
            Button {
                if focusedSplitPaneIsSecondary && secondaryDocument != nil {
                    splitUndoNonce += 1
                } else {
                    performUndo()
                }
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(!activeCanUndo ? palette.secondaryText.opacity(0.45) : palette.pillIcon)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!activeCanUndo)

            Button {
                if focusedSplitPaneIsSecondary && secondaryDocument != nil {
                    splitRedoNonce += 1
                } else {
                    performRedo()
                }
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(!activeCanRedo ? palette.secondaryText.opacity(0.45) : palette.pillIcon)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!activeCanRedo)

            Divider().frame(height: 18).overlay(palette.pillBorder)

            if isPagedCanvas && !isDualCanvasSplit {
                Menu {
                    Button {
                        exitPagesViewMode()
                    } label: {
                        Label(
                            "Editing",
                            systemImage: pagesViewMode == .editing ? "checkmark" : "pencil.and.outline"
                        )
                    }
                    Button {
                        startPagesViewMode(.presentation)
                    } label: {
                        Label(
                            "Presentation",
                            systemImage: pagesViewMode == .presentation ? "checkmark" : "play.rectangle"
                        )
                    }
                    Button {
                        startPagesViewMode(.reading)
                    } label: {
                        Label(
                            "Reading Mode",
                            systemImage: pagesViewMode == .reading ? "checkmark" : "book"
                        )
                    }
                } label: {
                    Image(systemName: pagesViewMode == .editing
                          ? "rectangle.on.rectangle.angled"
                          : (pagesViewMode == .presentation ? "play.rectangle.fill" : "book.fill"))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(pagesViewMode == .editing ? palette.pillIcon : palette.accentBlue)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Editing, Presentation, Reading Mode")
            }

            Menu {
                Button { exportVectorPDFToShareSheet(fromSecondary: targetsSecondary) } label: {
                    Label("Export Vector PDF", systemImage: "doc.richtext")
                }
                Button { exportVeritasNoteToShareSheet(fromSecondary: targetsSecondary) } label: {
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
                    withAnimation(.easeInOut(duration: 0.2)) { showInNoteSearch.toggle() }
                } label: {
                    Label("Search in Note", systemImage: "magnifyingglass")
                }
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        showCalculator.toggle()
                    }
                } label: {
                    Label(showCalculator ? "Hide Calculator" : "Calculator", systemImage: "plus.forwardslash.minus")
                }
                Divider()
                Button { insertTableAtViewportCenter() } label: {
                    Label("Insert Table", systemImage: "tablecells")
                }
                Button { insertMindMapAtViewportCenter() } label: {
                    Label("Insert Mind Map", systemImage: "point.3.connected.trianglepath.dotted")
                }
                Button {
                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                        showPinsPanel.toggle()
                    }
                } label: {
                    Label("Pins (\(document.pins.count))", systemImage: "pin")
                }
                Divider()
                Button {
                    splitActionTargetsSecondary = targetsSecondary
                    showPaperTemplateSheet = true
                } label: {
                    Label("Templates & Paper", systemImage: "doc.richtext")
                }
                Button { showCalibrationHUD.toggle() } label: {
                    Label("Ink Calibration HUD", systemImage: "slider.horizontal.3")
                }
                Button {
                    withAnimation(.spring(response: 0.28)) { showNoteSwitcher.toggle() }
                } label: {
                    Label("Multi-Note Split View", systemImage: "rectangle.split.2x1")
                }
                Divider()
                Menu("View Mode") {
                    if document.layoutMode == .whiteboard {
                        Label("Infinite Whiteboard (Locked)", systemImage: "lock.fill")
                    } else {
                        Button {
                            document.layoutMode = .seamless
                            onSaveDocument(document)
                        } label: {
                            Label("Seamless Vertical Scroll", systemImage: document.layoutMode == .seamless ? "checkmark" : "arrow.up.and.down")
                        }
                        Button {
                            document.layoutMode = .singlePage
                            onSaveDocument(document)
                        } label: {
                            Label("Single Page Swipe", systemImage: document.layoutMode == .singlePage ? "checkmark" : "arrow.left.and.right")
                        }
                    }
                }
                Button {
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

            if isDualCanvasSplit {
                Divider().frame(height: 18).overlay(palette.pillBorder)

                Button { swapPrimaryAndSecondaryDocuments() } label: {
                    Image(systemName: "arrow.left.arrow.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(palette.accentBlue)
                        .frame(width: 34, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Swap split panes")

                Button { closeSecondaryDocument() } label: {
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
        .padding(.horizontal, 6)
        .frame(height: 40)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
        .fixedSize()
    }

    private func swapPrimaryAndSecondaryDocuments() {
        guard let currentSec = secondaryDocument else { return }
        let currentPri = document
        onSaveDocument(currentPri)
        try? store.saveDocument(currentSec)
        undoStack.removeAll()
        redoStack.removeAll()
        canSplitUndo = false
        canSplitRedo = false
        clearLassoSelection()
        selectedShapeID = nil
        selectedTextBoxID = nil
        selectedImageID = nil
        selectedStickerID = nil
        selectedMediaEmbedID = nil
        selectedWhiteboardPDFPageID = nil
        document = currentSec
        secondaryDocument = currentPri
        focusedSplitPaneIsSecondary = false
        showSplitPageManager = false
        spatialIndex.rebuild(from: document.strokes)
        ocrIndexer.indexEntireDocument(document)
        showToast("Swapped split panes")
    }

    private func closeSecondaryDocument() {
        if let sec = secondaryDocument {
            try? store.saveDocument(sec)
        }
        focusedSplitPaneIsSecondary = false
        showSplitPageManager = false
        canSplitUndo = false
        canSplitRedo = false
        secondaryDocument = nil
    }

    @ViewBuilder
    private func squeezeArchMenuOverlay(containerSize: CGSize) -> some View {
        let activeDoc = (isDualCanvasSplit && focusedSplitPaneIsSecondary ? secondaryDocument : nil) ?? document
        let activeCanUndo = (isDualCanvasSplit && focusedSplitPaneIsSecondary && secondaryDocument != nil) ? canSplitUndo : !undoStack.isEmpty
        LazyTypeErasedNode {
            PencilSqueezeArchMenu(
                activeTool: $activeTool,
                styleState: $styleState,
                eraserMode: $eraserMode,
                eraserRadius: $eraserRadius,
                palette: palette,
                isDarkPaper: activeDoc.paperColor.isDarkPaper,
                contentMatchesTheme: settings.contentMatchesTheme,
                anchorPoint: squeezeArchAnchorPoint,
                containerSize: containerSize,
                canUndo: activeCanUndo,
                onUndo: {
                    if isDualCanvasSplit && focusedSplitPaneIsSecondary && secondaryDocument != nil {
                        splitUndoNonce += 1
                    } else {
                        performUndo()
                    }
                },
                onColorPickCustom: { swiftUIColor in
                    let uiColor = UIColor(swiftUIColor)
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                    uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
                    let picked = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: Double(a))
                    switch activeTool {
                    case .pencil: styleState.pencilColor = picked
                    case .highlighter:
                        let preservedAlpha = Double(a) < 0.999 ? Double(a) : max(0.05, styleState.highlighterColor.a)
                        styleState.highlighterColor = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: preservedAlpha)
                    case .shapes: styleState.shapeStrokeColor = picked
                    default: styleState.penColor = picked
                    }
                },
                onSqueezeToggle: {
                    togglePencilSqueezeArchMenu(at: nil)
                },
                onDismiss: {
                    withAnimation(.spring(response: 0.20, dampingFraction: 0.86)) {
                        showSqueezeArchMenu = false
                    }
                }
            )
        }
        .zIndex(46)
        .transition(.scale(scale: 0.90).combined(with: .opacity))
    }

    private func unifiedSplitChromeOverlay(rootSize: CGSize) -> some View {
        let topDockNeedsSecondRow = (settings.toolbarDock == .top && rootSize.width < 680)
        return ZStack {
            if let dropTarget = toolbarDockDropTarget {
                toolbarDockDropZonesOverlay(highlighted: dropTarget)
                    .allowsHitTesting(false)
                    .zIndex(5)
            }

            VStack(spacing: 8) {
                HStack(alignment: .top, spacing: 12) {
                    topNavLeftCluster
                    Spacer(minLength: 4)
                    if settings.toolbarDock == .top && !topDockNeedsSecondRow {
                        floatingToolbar(containerSize: rootSize)
                    }
                    Spacer(minLength: 4)
                    topNavRightCluster
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)

                if topDockNeedsSecondRow {
                    floatingToolbar(containerSize: rootSize)
                        .padding(.horizontal, 12)
                }

                Spacer()

                if settings.toolbarDock == .bottom {
                    floatingToolbar(containerSize: rootSize)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }
            }

            if settings.toolbarDock == .left {
                HStack {
                    floatingToolbar(containerSize: rootSize)
                        .padding(.leading, 12)
                        .padding(.top, 64)
                        .padding(.bottom, 58)
                    Spacer()
                }
            } else if settings.toolbarDock == .right {
                HStack {
                    Spacer()
                    floatingToolbar(containerSize: rootSize)
                        .padding(.trailing, 12)
                        .padding(.top, 64)
                        .padding(.bottom, 58)
                }
            }

            if showNoteSwitcher {
                noteSwitcherDrawerOverlay
            }

            if showSqueezeArchMenu {
                squeezeArchMenuOverlay(containerSize: rootSize)
            }

            if showCalibrationHUD {
                InkCalibrationHUD(preset: $calibrationPreset, isPresented: $showCalibrationHUD)
                    .zIndex(50)
            }

            if modifierTracker.isShiftHeldPublished && (activeTool == .shapes || selectedShapeID != nil) {
                VStack {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 11, weight: .bold))
                        Text("1:1 Shift Lock")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(palette.accentBlue.opacity(0.90), in: Capsule())
                    .shadow(color: .black.opacity(0.20), radius: 4, y: 2)
                    .padding(.top, 64)
                    Spacer()
                }
                .allowsHitTesting(false)
                .zIndex(51)
            }

            if let toastMessage {
                VStack {
                    Spacer()
                    Text(toastMessage)
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(.ultraThickMaterial, in: Capsule())
                        .shadow(radius: 6)
                        .padding(.bottom, 76)
                }
                .transition(.opacity)
                .allowsHitTesting(false)
            }
        }
        .zIndex(60)
    }

    /// Prodrafts-inspired vertical page scrubber: drag anywhere on the rail to
    /// scrub pages with a live page-number knob, then land instantly on release.
    /// Pages Canvas (`.singlePage`) only — never on Infinite/whiteboard/text notes.
    private var pageScrubberOverlay: some View {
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
                    .fill(palette.pillBorder.opacity(0.65))
                    .frame(width: 5, height: trackHeight)
                    .padding(.top, knobHeight / 2)

                Capsule()
                    .fill(palette.accentBlue.opacity(0.55))
                    .frame(width: 5, height: max(2, progress * trackHeight))
                    .padding(.top, knobHeight / 2)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)

                if count <= 40 {
                    ForEach(0..<count, id: \.self) { tick in
                        let p = count > 1 ? CGFloat(tick) / CGFloat(count - 1) : 0
                        Capsule()
                            .fill(palette.secondaryText.opacity(tick == safeIndex ? 0.7 : 0.32))
                            .frame(width: tick == safeIndex ? 12 : 7, height: 1)
                            .offset(
                                x: tick == safeIndex ? 0 : 4,
                                y: knobHeight / 2 + p * trackHeight
                            )
                            .allowsHitTesting(false)
                    }
                }

                Text("\(safeIndex + 1)")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .frame(width: 32, height: knobHeight)
                    .background(palette.accentBlue, in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.9), lineWidth: 1))
                    .shadow(color: .black.opacity(0.22), radius: 3, y: 1)
                    .offset(y: progress * trackHeight)
                    .allowsHitTesting(false)
            }
            .frame(width: 30, height: railHeight)
            .contentShape(Rectangle())
            // Double-tap the rail (or the floating page badge on it) to type a
            // page number and jump straight to it.
            .onTapGesture(count: 2) {
                openJumpToPageInput()
            }
            .gesture(
                // A small movement threshold keeps stray Pencil taps near the
                // right edge from jumping pages; a deliberate scrub still
                // tracks live.
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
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
    private func openJumpToPageInput() {
        jumpToPageText = ""
        showJumpToPage = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            jumpToPageFieldFocused = true
        }
    }

    private func submitJumpToPage() {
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
    private var jumpToPagePopover: some View {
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

    private func editorChromeLayer(containerSize: CGSize) -> some View {
        let isEditingRichText = (editingTextBoxID != nil || editingShapeLabelID != nil)
        let topDockNeedsSecondRow = (settings.toolbarDock == .top && containerSize.width < 680)
        let isBottomDockOverlapZoom = (
            settings.toolbarDock == .bottom &&
            (isDualCanvasSplit || containerSize.width < 1040 || (document.layoutMode == .singlePage && containerSize.width < 1120))
        )
        let verticalDockClearance: CGFloat = hasActiveToolbarSubTray ? 132 : 76
        let pillLeadingClearance: CGFloat = settings.toolbarDock == .left ? verticalDockClearance : 16
        let pillTrailingClearance: CGFloat = (!isDualCanvasSplit && settings.toolbarDock == .right) ? verticalDockClearance : 16

        return ZStack {
            // 4 Translucent Edge Drop Zones shown while dragging the dockable toolbar (single / mixed mode)
            if !isDualCanvasSplit, let dropTarget = toolbarDockDropTarget {
                toolbarDockDropZonesOverlay(highlighted: dropTarget)
                    .allowsHitTesting(false)
                    .zIndex(5)
            }

            VStack(spacing: 8) {
                if isDualCanvasSplit {
                    Color.clear
                        .frame(height: settings.toolbarDock == .top ? 64 : 52)
                        .allowsHitTesting(false)
                } else {
                    // Top Row: Back + Switcher | Optional Top Toolbar | Undo/Redo/Share/More
                    HStack(alignment: .top, spacing: 12) {
                        topNavLeftCluster
                        Spacer(minLength: 4)
                        if settings.toolbarDock == .top && !topDockNeedsSecondRow {
                            floatingToolbar(containerSize: containerSize)
                        }
                        Spacer(minLength: 4)
                        topNavRightCluster
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)

                    if topDockNeedsSecondRow {
                        floatingToolbar(containerSize: containerSize)
                            .padding(.horizontal, 12)
                    }
                }

                if showInNoteSearch {
                    inNoteSearchPanel
                        .padding(.leading, pillLeadingClearance)
                        .padding(.trailing, pillTrailingClearance)
                }

                if audioManager.isRecording || !document.audioTracks.isEmpty {
                    audioBarPill
                        .padding(.leading, pillLeadingClearance)
                        .padding(.trailing, pillTrailingClearance)
                }

                Spacer()

                // Contextual action bars (Image / Shape / Text Box / Lasso / Empty Note Quick Setup) — direct VStack children
                if let imgSelID = selectedImageID, document.images.contains(where: { $0.id == imgSelID }) {
                    imageSelectedActionPill(imageID: imgSelID)
                } else if let stSelID = selectedStickerID, document.stickers.contains(where: { $0.id == stSelID }) {
                    stickerSelectedActionPill(stickerID: stSelID)
                } else if let embSelID = selectedMediaEmbedID, document.mediaEmbeds.contains(where: { $0.id == embSelID }) {
                    mediaEmbedSelectedActionPill(embedID: embSelID)
                } else if let pdfSelID = selectedWhiteboardPDFPageID,
                          document.layoutMode == .whiteboard,
                          document.pages.contains(where: { $0.id == pdfSelID && $0.pdfAssetFilename != nil }) {
                    whiteboardPDFSelectedActionPill(pageID: pdfSelID)
                } else if let selID = selectedShapeID, document.shapes.contains(where: { $0.id == selID }), editingShapeLabelID == nil {
                    shapeSelectedActionPill(shapeID: selID)
                } else if let boxSelID = selectedTextBoxID, document.textBoxes.contains(where: { $0.id == boxSelID }), editingTextBoxID == nil {
                    textBoxSelectedActionPill(boxID: boxSelID)
                } else if let pdfWord = pdfWordSelection {
                    pdfWordSelectionActionPill(selection: pdfWord)
                } else if hasLassoSelection {
                    lassoActionPill
                } else if shouldShowNewNoteQuickBar {
                    newNoteQuickBar
                }

                // Single-row flush bottom baseline (`floatingToolbar` sits right at the bottom edge with zero dead space; `zoomPillControl` shifts cleanly when overlapped)
                ZStack(alignment: .bottom) {
                    let bottomOverlapOffset: CGFloat = isBottomDockOverlapZoom ? (hasActiveToolbarSubTray ? 108 : 60) : 0
                    HStack {
                        if document.layoutMode == .singlePage {
                            HStack(spacing: 8) {
                                Button {
                                    jumpToPage(index: max(0, currentPageIndex - 1))
                                } label: {
                                    Image(systemName: "chevron.left").frame(width: 28, height: 28)
                                }
                                .disabled(currentPageIndex <= 0)

                                Text("Page \(currentPageIndex + 1) of \(document.pages.count)")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.primaryText)
                                    .contentShape(Rectangle())
                                    .onTapGesture { openJumpToPageInput() }
                                    .accessibilityLabel("Jump to page")

                                Button {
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
                            .padding(.bottom, bottomOverlapOffset)
                        }

                        Spacer()
                        zoomPillControl
                            .padding(.bottom, bottomOverlapOffset)
                    }
                    .padding(.horizontal, 16)

                    if !isDualCanvasSplit && settings.toolbarDock == .bottom {
                        floatingToolbar(containerSize: containerSize)
                    }
                }
                .padding(.bottom, isEditingRichText ? 6 : 8)

                // Full-width Bottom Text Formatting Bar (strictly UUID-safe -> zero index crashes!)
                if let editID = editingTextBoxID, document.textBoxes.contains(where: { $0.id == editID }) {
                    fullWidthTextFormattingBar(boxID: editID)
                } else if let shapeEditID = editingShapeLabelID, document.shapes.contains(where: { $0.id == shapeEditID }) {
                    shapeTextFormattingBar(shapeID: shapeEditID)
                }
            }

            // Left / Right Docked Toolbars constrained cleanly between top navigation controls and bottom zoom pill (single / mixed mode)
            if !isDualCanvasSplit {
                if settings.toolbarDock == .left {
                    HStack {
                        floatingToolbar(containerSize: containerSize)
                            .padding(.leading, 12)
                            .padding(.top, 64)
                            .padding(.bottom, 58)
                        Spacer()
                    }
                } else if settings.toolbarDock == .right {
                    HStack {
                        Spacer()
                        floatingToolbar(containerSize: containerSize)
                            .padding(.trailing, 12)
                            .padding(.top, 64)
                            .padding(.bottom, 58)
                    }
                }

                // Left-edge Multi-Note Switcher Drawer (always reads latest library summaries sorted newest-first!)
                if showNoteSwitcher {
                    noteSwitcherDrawerOverlay
                }
            }

            // Prodrafts-style fast page scrubber (Pages Canvas only)
            if isPagedCanvas,
               !isDualCanvasSplit,
               document.pages.count > 1,
               !showPageManager,
               !showNoteSwitcher,
               !showInNoteSearch {
                HStack {
                    Spacer()
                    pageScrubberOverlay
                }
                .padding(.vertical, 84)
                .padding(.trailing, settings.toolbarDock == .right ? 74 : 2)
                .transition(.opacity)
                .zIndex(4)
            }

            // Typed Jump-to-Page input (page pill tap / scrollbar badge double-tap)
            if showJumpToPage {
                jumpToPagePopover
                    .zIndex(60)
            }

            // Right-edge Slide-out Page & Media Manager Drawer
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
                        onSelectPage: { idx in jumpToPage(index: idx) },
                        onJumpToCanvasRect: { rect in
                            if document.layoutMode != .whiteboard {
                                currentPageIndex = pageIndex(at: Vec2(rect.midX, rect.midY))
                            }
                            jumpToCanvasRect(rect)
                        },
                        onSelectItemID: { itemID, kind in
                            // Mirror a canvas tap: clear any lasso selection so
                            // the drawer-picked item is the one highlighted.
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
                            case "image": selectedImageID = itemID
                            case "sticker": selectedStickerID = itemID
                            case "media": selectedMediaEmbedID = itemID
                            case "pdf": selectedWhiteboardPDFPageID = itemID
                            default: break
                            }
                        },
                        onSelectMediaItems: { imageIDs, stickerIDs, mediaEmbedIDs, pdfPageIDs in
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
                            lassoSelectedImageIDs = imageIDs
                            lassoSelectedStickerIDs = stickerIDs
                            lassoSelectedMediaIDs = mediaEmbedIDs
                            lassoSelectedPDFPageIDs = pdfPageIDs
                            recomputeLassoSelectionBounds()
                        },
                        onClearItemSelection: {
                            clearLassoSelection()
                            selectedImageID = nil
                            selectedStickerID = nil
                            selectedMediaEmbedID = nil
                            selectedWhiteboardPDFPageID = nil
                        },
                        selectedCanvasItemKey: primarySelectedCanvasItemKey,
                        selectedCanvasMediaKeys: primarySelectedCanvasMediaKeys,
                        onSaveDocument: {
                            onSaveDocument(document)
                        },
                        onPushUndo: {
                            pushUndoSnapshot()
                        },
                        onPagesRemovedFrom: { fromIdx in
                            ocrIndexer.removeNotePagesFrom(noteID: document.id, startingAt: fromIdx)
                        },
                        onStructureChanged: {
                            // Drawer edits (reorder/delete/clear/paste) move ink
                            // between pages; rebuild so the Metal canvas culls and
                            // draws the updated stroke set instead of stale copies,
                            // then force an immediate redraw via the nonce.
                            spatialIndex.rebuild(from: document.strokes)
                            canvasStructureNonce += 1
                        },
                        backlinksByPage: backlinksByPage,
                        onJumpToBacklink: { ref in
                            navigateToBacklink(ref)
                        }
                    )
                }
                .transition(.move(edge: .trailing))
                .zIndex(40)
            }
        }
    }

    private var primarySelectedCanvasItemKey: String? {
        if let id = selectedImageID { return "image:\(id.uuidString)" }
        if let id = selectedStickerID { return "sticker:\(id.uuidString)" }
        if let id = selectedMediaEmbedID { return "media:\(id.uuidString)" }
        if let id = selectedWhiteboardPDFPageID { return "pdf:\(id.uuidString)" }
        return nil
    }

    private var primarySelectedCanvasMediaKeys: Set<String> {
        var keys = Set<String>()
        if let single = primarySelectedCanvasItemKey { keys.insert(single) }
        keys.formUnion(lassoSelectedImageIDs.map { "image:\($0.uuidString)" })
        keys.formUnion(lassoSelectedStickerIDs.map { "sticker:\($0.uuidString)" })
        keys.formUnion(lassoSelectedMediaIDs.map { "media:\($0.uuidString)" })
        if document.layoutMode == .whiteboard {
            keys.formUnion(lassoSelectedPDFPageIDs.map { "pdf:\($0.uuidString)" })
        }
        return keys
    }

    @ViewBuilder
    private func toolbarDockDropZonesOverlay(highlighted: ToolbarDockEdge) -> some View {
        ZStack {
            VStack {
                dockDropZoneCapsule(edge: .top, highlighted: highlighted == .top)
                    .frame(width: 340, height: 42)
                    .padding(.top, 14)
                Spacer()
                dockDropZoneCapsule(edge: .bottom, highlighted: highlighted == .bottom)
                    .frame(width: 340, height: 42)
                    .padding(.bottom, 14)
            }
            HStack {
                dockDropZoneCapsule(edge: .left, highlighted: highlighted == .left)
                    .frame(width: 46, height: 320)
                    .padding(.leading, 14)
                Spacer()
                dockDropZoneCapsule(edge: .right, highlighted: highlighted == .right)
                    .frame(width: 46, height: 320)
                    .padding(.trailing, 14)
            }
        }
    }

    private func dockDropZoneCapsule(edge: ToolbarDockEdge, highlighted: Bool) -> some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(highlighted ? palette.accentBlue.opacity(0.28) : palette.pillBackground.opacity(0.45))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(
                        highlighted ? palette.accentBlue : palette.pillBorder.opacity(0.7),
                        style: StrokeStyle(lineWidth: highlighted ? 2.5 : 1.2, dash: highlighted ? [] : [6, 4])
                    )
            )
            .animation(.easeOut(duration: 0.14), value: highlighted)
    }

    private func floatingToolbar(containerSize: CGSize) -> some View {
        let targetDoc = (isDualCanvasSplit && focusedSplitPaneIsSecondary ? secondaryDocument : nil) ?? document
        return FloatingToolbarView(
            activeTool: $activeTool,
            isRulerVisible: $showRulerPersistent,
            isCompassVisible: $showCompassOverlay,
            eraserMode: $eraserMode,
            eraserRadius: $eraserRadius,
            styleState: $styleState,
            calibrationPreset: $calibrationPreset,
            dockEdge: $settings.toolbarDock,
            palette: palette,
            isDarkPaper: targetDoc.paperColor.isDarkPaper,
            contentMatchesTheme: settings.contentMatchesTheme,
            containerSize: containerSize,
            isRecordingAudio: audioManager.isRecording,
            onTogglePageManager: {
                withAnimation(.easeInOut(duration: 0.2)) {
                    // Route to whichever split pane is currently focused: the right
                    // pane's drawer lives inside SecondarySplitPaneView.
                    if isDualCanvasSplit && focusedSplitPaneIsSecondary && secondaryDocument != nil {
                        showSplitPageManager.toggle()
                    } else {
                        showPageManager.toggle()
                    }
                }
            },
            onInsertAction: {
                // Media inserts land in whichever split pane is focused.
                splitActionTargetsSecondary = (isDualCanvasSplit && focusedSplitPaneIsSecondary && secondaryDocument != nil)
                showInsertActionDialog = true
            },
            onToggleAudioRecording: {
                if isDualCanvasSplit && focusedSplitPaneIsSecondary, let sec = secondaryDocument {
                    if let newTrack = audioManager.toggleRecording(in: store.assetDirectory(for: sec.id)) {
                        var updated = sec
                        updated.audioTracks.append(newTrack)
                        updated.modifiedAt = Date()
                        secondaryDocument = updated
                        store.scheduleSaveDocument(updated, debounce: 0.15)
                        showToast("Audio saved (\(Int(newTrack.durationSeconds))s)")
                    } else if audioManager.isRecording {
                        showToast("Recording audio synced to ink...")
                    }
                } else if let newTrack = audioManager.toggleRecording(in: assetDirectory) {
                    pushUndoSnapshot()
                    document.audioTracks.append(newTrack)
                    onSaveDocument(document)
                    showToast("Audio saved (\(Int(newTrack.durationSeconds))s)")
                } else if audioManager.isRecording {
                    showToast("Recording audio synced to ink...")
                }
            },
            onOpenEditorSettings: { onOpenSettings() },
            onOpenCalibrationHUD: {
                withAnimation(.spring(response: 0.25)) { showCalibrationHUD.toggle() }
            },
            onColorPickCustom: { swiftUIColor in
                let uiColor = UIColor(swiftUIColor)
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
                let picked = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: Double(a))
                switch activeTool {
                case .pencil: styleState.pencilColor = picked
                case .highlighter:
                    let preservedAlpha = Double(a) < 0.999 ? Double(a) : max(0.05, styleState.highlighterColor.a)
                    styleState.highlighterColor = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: preservedAlpha)
                case .shapes: styleState.shapeStrokeColor = picked
                default: styleState.penColor = picked
                }
            },
            onClearAllTapes: {
                if isDualCanvasSplit && focusedSplitPaneIsSecondary, var sec = secondaryDocument {
                    guard !sec.tapes.isEmpty else { return }
                    sec.tapes.removeAll()
                    sec.modifiedAt = Date()
                    secondaryDocument = sec
                    store.scheduleSaveDocument(sec, debounce: 0.15)
                    showToast("Cleared all tapes")
                } else {
                    clearAllTapes()
                }
            },
            onDragDockStateChanged: { hovered in
                if toolbarDockDropTarget != hovered {
                    toolbarDockDropTarget = hovered
                }
            },
            isInfiniteCanvas: document.layoutMode == .whiteboard,
            selectedElementCount: lassoSelectionElementCount,
            keyObjectAnchorID: $alignmentKeyObjectID,
            isKeyObjectAnchorActive: $isKeyObjectAlignmentMode,
            onAlignSelection: { command in
                applySelectionAlignment(command)
            },
            onDistributeSelection: { horizontal, spacingPoints in
                applySelectionAlignment(
                    horizontal ? .distributeHorizontally : .distributeVertically,
                    spacing: spacingPoints
                )
            }
        )
    }

    /// Elements covered by the current lasso/finger selection (drives the
    /// Alignment tool's availability).
    private var lassoSelectionElementCount: Int {
        currentLassoSelectionSets.count
    }

    /// Runs an Alignment tool command against the current lasso selection.
    private func applySelectionAlignment(_ command: SelectionAlignmentCommand, spacing: Double? = nil) {
        let selection = currentLassoSelectionSets
        guard !selection.isEmpty else { return }
        if command.needsPageAnchor && document.layoutMode == .whiteboard { return }
        if command.needsMultipleElements && selection.count < 2 { return }

        var chosenKeyID: UUID? = nil
        if command.needsKeyObject {
            guard let explicitKey = alignmentKeyObjectID,
                  CanvasSelectionTransforms.rectForSelectedElement(id: explicitKey, in: document, selection: selection) != nil else {
                showToast("Tap one of the selected objects first to set it as Key Object")
                return
            }
            chosenKeyID = explicitKey
        }

        pushUndoSnapshot()
        lassoCommittedShapeOverrides.removeAll()
        committedStickerOverrides.removeAll()
        committedTextBoxOverrides.removeAll()
        committedWhiteboardPDFOverrides.removeAll()
        lassoDragTranslationCanvas = .zero

        var doc = document
        let pageRect = document.layoutMode == .whiteboard ? nil : pageBoundsRect(forPageIndex: currentPageIndex)
        let applied = CanvasSelectionTransforms.align(
            command,
            to: &doc,
            selection: selection,
            pageRect: pageRect,
            keyObjectID: chosenKeyID,
            fixedSpacing: spacing,
            pageIndexForPoint: { pageIndex(at: $0) }
        )
        guard applied else { return }

        document = doc
        spatialIndex.rebuild(from: document.strokes)
        canvasStructureNonce += 1
        recomputeLassoSelectionBounds()
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private var shouldShowNewNoteQuickBar: Bool {
        !hideNewNoteQuickBar &&
        document.layoutMode != .whiteboard &&
        document.layoutMode != .textDocument &&
        document.strokes.isEmpty &&
        document.shapes.isEmpty &&
        document.textBoxes.isEmpty &&
        document.tables.isEmpty &&
        document.mindMaps.isEmpty &&
        document.tapes.isEmpty &&
        document.pages.allSatisfy { $0.pdfAssetFilename == nil }
    }

    /// Matching `New Note.mp4`: generously sized bottom quick setup bar inside freshly opened blank notes.
    private var newNoteQuickBar: some View {
        HStack(spacing: 16) {
            quickSetupChip("Text", icon: "doc.text") {
                document.layoutMode = .textDocument
                document.paperPattern = .blank
                onSaveDocument(document)
            }
            quickSetupChip("Whiteboard", icon: "scribble.variable") {
                document.layoutMode = .whiteboard
                document.paperSize = .whiteboard
                document.paperPattern = .dotsMedium
                centerDocumentInViewport(size: containerSize)
                onSaveDocument(document)
            }
            quickSetupChip("Rule", icon: "line.3.horizontal") {
                document.layoutMode = .seamless
                document.paperSize = .letter
                document.paperPattern = .linesCollege
                centerDocumentInViewport(size: containerSize)
                onSaveDocument(document)
            }
            quickSetupChip("Grid", icon: "grid") {
                document.layoutMode = .seamless
                document.paperSize = .letter
                document.paperPattern = .gridEngineering
                centerDocumentInViewport(size: containerSize)
                onSaveDocument(document)
            }
            quickSetupChip("Dot", icon: "circle.grid.3x3") {
                document.layoutMode = .seamless
                document.paperSize = .letter
                document.paperPattern = .dotsMedium
                centerDocumentInViewport(size: containerSize)
                onSaveDocument(document)
            }
            quickSetupChip("Import PDF", icon: "square.and.arrow.down") {
                showPDFImportPicker = true
            }
            quickSetupChip("Templates", icon: "doc.richtext") {
                showPaperTemplateSheet = true
            }
            Button {
                withAnimation { hideNewNoteQuickBar = true }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 28, height: 28)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
        .padding(.bottom, 8)
    }

    private func quickSetupChip(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                Text(title)
                    .font(.system(size: 14, weight: .medium))
            }
            .foregroundStyle(palette.pillIcon)
            .padding(.horizontal, 4)
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
    }

    /// Floating Shape Capsule Menu
    private func shapeSelectedActionPill(shapeID: UUID) -> some View {
        let currentIdx = document.shapes.firstIndex(where: { $0.id == shapeID })
        let shape = currentIdx.map { document.shapes[$0] }
        let kindSymbol: String = {
            switch shape?.kind ?? .rectangle {
            case .circle: return "circle"
            case .triangle: return "triangle"
            case .star: return "star"
            case .diamond: return "diamond"
            case .hexagon: return "hexagon"
            case .connector: return "line.diagonal"
            case .arrow: return "arrow.up.right"
            case .rectangle: return "square"
            }
        }()
        return HStack(spacing: 10) {
            // 1. Shape Switcher + Polygon Sides (5 / 6 / 7 / 8)
            Menu {
                Button("Circle") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .circle, sides: nil, cornerRadius: 0) } }
                Button("Rectangle") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .rectangle, sides: nil, cornerRadius: 0) } }
                Button("Rounded Rectangle") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .rectangle, sides: nil, cornerRadius: 16) } }
                Button("Triangle") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .triangle, sides: nil, cornerRadius: 0) } }
                Button("Diamond") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .diamond, sides: nil, cornerRadius: 0) } }
                Button("Star") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .star, sides: nil, cornerRadius: 0) } }
                Divider()
                Menu("Polygon Sides") {
                    ForEach([5, 6, 7, 8], id: \.self) { sides in
                        Button("\(sides) Sides") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeKind(at: i, kind: .hexagon, sides: sides, cornerRadius: 0) } }
                    }
                }
            } label: {
                Image(systemName: kindSymbol)
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }

            // 2. Fill Color Swatch Grid + Custom + No Fill (visual swatches instead of hex strings!)
            Button {
                showShapeActionFillPopover.toggle()
            } label: {
                ZStack {
                    Circle()
                        .fill(shape?.fillColor.map { Color(rgba: $0) } ?? Color.clear)
                        .frame(width: 20, height: 20)
                        .overlay(Circle().stroke(palette.pillBorder, lineWidth: 1.5))
                    if shape?.fillColor == nil {
                        Rectangle()
                            .fill(Color.red)
                            .frame(width: 18, height: 1.6)
                            .rotationEffect(.degrees(-45))
                    }
                }
                .frame(width: 34, height: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showShapeActionFillPopover) {
                shapeFillPopoverEditor(shapeID: shapeID)
            }

            // 3. Stroke Width Slider + Dash + Color Swatches Popover (slider instead of pt dropdown!)
            Button {
                if let shape {
                    actionShapeStrokeOpacity = max(0.05, shape.strokeColor.a)
                    actionCustomStrokeColor = Color(rgba: ColorRGBA(r: shape.strokeColor.r, g: shape.strokeColor.g, b: shape.strokeColor.b, a: 1.0))
                }
                showShapeActionStrokePopover.toggle()
            } label: {
                let sw = shape?.strokeWidth ?? 0
                let sc = shape?.strokeColor ?? .black
                let dispCol = (isPageBackgroundDark(atPageIndex: shape?.pageIndex ?? currentPageIndex) && settings.contentMatchesTheme) ? sc.invertedForDarkPaper() : sc
                Circle()
                    .stroke(sw > 0 ? Color(rgba: dispCol) : Color.red, lineWidth: 2.4)
                    .frame(width: 20, height: 20)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showShapeActionStrokePopover) {
                shapeStrokePopoverEditor(shapeID: shapeID)
            }

            // 4. Edit Text inside Shape
            Button {
                if let shape { editingShapeLabelID = shape.id }
            } label: {
                Image(systemName: "textformat.abc")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 5. Duplicate Shape
            Button {
                if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) {
                    duplicateShape(at: i)
                }
            } label: {
                Image(systemName: "plus.square.on.square")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if let shape, shape.kind != .arrow && shape.kind != .connector {
                Button {
                    convertShapesToMindMap(rootShapeID: shapeID, explicitShapeIDs: nil)
                } label: {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(palette.accentBlue)
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Turn connected shapes into Mind Map")
            }

            // 6. More (To Mind Map, Mirror H/V, Lock, Layer Order)
            Menu {
                if let shape, shape.kind != .arrow && shape.kind != .connector {
                    Button {
                        convertShapesToMindMap(rootShapeID: shapeID, explicitShapeIDs: nil)
                    } label: {
                        Label("Turn into Mind Map", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                    Divider()
                }
                Button("Mirror Horizontal") {
                    guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                    pushUndoSnapshot()
                    if let verts = document.shapes[i].customVertices {
                        document.shapes[i].customVertices = verts.map { Vec2(1.0 - $0.x, $0.y) }
                    }
                    document.shapes[i].rotation = -document.shapes[i].rotation
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                Button("Mirror Vertical") {
                    guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                    pushUndoSnapshot()
                    if let verts = document.shapes[i].customVertices {
                        document.shapes[i].customVertices = verts.map { Vec2($0.x, 1.0 - $0.y) }
                    }
                    document.shapes[i].rotation = .pi - document.shapes[i].rotation
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                Divider()
                if shape?.controlPoint != nil {
                    Button("Straighten Curve") {
                        guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                        pushUndoSnapshot()
                        document.shapes[i].controlPoint = nil
                        liveArrowTransform = nil
                        document.modifiedAt = Date()
                        onSaveDocument(document)
                    }
                    Divider()
                }
                if shape?.parentStickerID != nil {
                    Button("Detach from Sticker") {
                        guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                        pushUndoSnapshot()
                        document.shapes[i].parentStickerID = nil
                        document.modifiedAt = Date()
                        onSaveDocument(document)
                        showToast("Detached shape from sticker")
                    }
                }
                Button((shape?.isLocked ?? false) ? "Unlock Shape" : "Lock Shape") {
                    guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                    pushUndoSnapshot()
                    document.shapes[i].isLocked.toggle()
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                layerOrderingMenuContent { action in
                    pushUndoSnapshot()
                    applyUnifiedLayerOrder(selectedShapeIDs: [shapeID], action: action)
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }

            if let shape {
                Menu {
                    if secondaryDocument != nil {
                        Button {
                            pullExcerptFromPrimaryToSplit(
                                kind: .visualSnapshot,
                                explicitRect: shape.rect,
                                explicitPageIndex: shape.pageIndex
                            )
                        } label: {
                            Label("Send Visual Excerpt to Split →", systemImage: "photo.badge.arrow.down")
                        }
                        if let rawLabel = shape.labelText,
                           !rawLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button {
                                pullExcerptFromPrimaryToSplit(
                                    kind: .extractedText,
                                    explicitRect: shape.rect,
                                    explicitPageIndex: shape.pageIndex,
                                    explicitText: rawLabel
                                )
                            } label: {
                                Label("Send Text Excerpt to Split →", systemImage: "text.quote")
                            }
                        }
                        Divider()
                    }
                    if document.layoutMode != .whiteboard && document.pages.count > 1 {
                        Button {
                            openSendExcerptToPageSheetFromPrimary(
                                kind: .visualSnapshot,
                                explicitRect: shape.rect,
                                explicitPageIndex: shape.pageIndex
                            )
                        } label: {
                            Label("Send Excerpt to Page…", systemImage: "doc.on.doc")
                        }
                    }
                    Button {
                        copyExcerptToClipboardFromPrimary(
                            kind: .visualSnapshot,
                            explicitRect: shape.rect,
                            explicitPageIndex: shape.pageIndex
                        )
                    } label: {
                        Label("Copy Visual Excerpt", systemImage: "camera.viewfinder")
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.right.doc.on.clipboard")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Excerpt")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(palette.accentBadgeBackground, in: Capsule())
                }
            }

            // 7. Delete Shape
            Button(role: .destructive) {
                pushUndoSnapshot()
                document.shapes.removeAll { $0.id == shapeID }
                selectedShapeID = nil
                editingShapeLabelID = nil
                liveShapeTransform = nil
                liveArrowTransform = nil
                arrowDragStart = nil
                document.modifiedAt = Date()
                onSaveDocument(document)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.red)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 8. Done
            Button {
                selectedShapeID = nil
                editingShapeLabelID = nil
                liveShapeTransform = nil
                liveArrowTransform = nil
                arrowDragStart = nil
                onSaveDocument(document)
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(palette.pillIcon)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(radius: 10)
        .padding(.bottom, 6)
    }

    private func shapeFillPopoverEditor(shapeID: UUID) -> some View {
        let currentFill = document.shapes.first(where: { $0.id == shapeID })?.fillColor
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Shape Fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { showShapeActionFillPopover = false }
                    .font(.caption.weight(.semibold))
            }

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                ForEach(ToolbarToolStyleState.palette24Hex, id: \.self) { hex in
                    let col = ColorRGBA(hex: hex)
                    let isSel = currentFill.map {
                        abs($0.r - col.r) < 0.04 && abs($0.g - col.g) < 0.04 && abs($0.b - col.b) < 0.04
                    } ?? false
                    Button {
                        if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) {
                            pushUndoSnapshot()
                            document.shapes[i].fillColor = ColorRGBA(r: col.r, g: col.g, b: col.b, a: actionShapeFillOpacity)
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        }
                    } label: {
                        Circle()
                            .fill(Color(rgba: col))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(isSel ? palette.accentBlue : Color.primary.opacity(0.25), lineWidth: isSel ? 2.2 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Fill Opacity")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Text("\(Int(round((currentFill?.a ?? actionShapeFillOpacity) * 100)))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: Binding(
                        get: { currentFill?.a ?? actionShapeFillOpacity },
                        set: { newAlpha in
                            let clamped = max(0.05, min(1.0, newAlpha))
                            actionShapeFillOpacity = clamped
                            guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                            let base = document.shapes[i].fillColor ?? document.shapes[i].strokeColor
                            document.shapes[i].fillColor = ColorRGBA(r: base.r, g: base.g, b: base.b, a: clamped)
                            document.modifiedAt = Date()
                        }
                    ),
                    in: 0.05...1.0,
                    onEditingChanged: { editing in
                        if editing {
                            if !hasPushedShapeFillUndo {
                                pushUndoSnapshot()
                                hasPushedShapeFillUndo = true
                            }
                        } else {
                            hasPushedShapeFillUndo = false
                            onSaveDocument(document)
                        }
                    }
                )
            }

            ColorPicker("Custom Fill", selection: $actionCustomFillColor, supportsOpacity: false)
                .font(.caption)
                .onChange(of: actionCustomFillColor) { _, picked in
                    guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                    let ui = UIColor(picked)
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                    ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                    pushUndoSnapshot()
                    document.shapes[i].fillColor = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: actionShapeFillOpacity)
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }

            Button {
                if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) {
                    pushUndoSnapshot()
                    document.shapes[i].fillColor = nil
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                showShapeActionFillPopover = false
            } label: {
                Text("No Fill")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15)))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 248)
        .onAppear {
            hasPushedShapeFillUndo = false
            if let fill = document.shapes.first(where: { $0.id == shapeID })?.fillColor {
                actionShapeFillOpacity = max(0.05, min(1.0, fill.a))
                actionCustomFillColor = Color(rgba: ColorRGBA(r: fill.r, g: fill.g, b: fill.b, a: 1.0))
            } else {
                actionShapeFillOpacity = 1.0
            }
        }
    }

    private func shapeStrokePopoverEditor(shapeID: UUID) -> some View {
        let idx = document.shapes.firstIndex(where: { $0.id == shapeID })
        let currentDash = idx.map { document.shapes[$0].dashPattern } ?? .solid
        let currentWidth = idx.map { document.shapes[$0].strokeWidth } ?? 0.0
        let currentStrokeColor = idx.map { document.shapes[$0].strokeColor } ?? .black
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Stroke Width")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Slider(
                    value: Binding(
                        get: {
                            guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return 3.1875 }
                            return document.shapes[i].strokeWidth
                        },
                        set: { newW in
                            if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) {
                                if !hasPushedShapeStrokeUndo {
                                    pushUndoSnapshot()
                                    hasPushedShapeStrokeUndo = true
                                }
                                document.shapes[i].strokeWidth = newW
                            }
                        }
                    ),
                    in: 1.0...20.0,
                    onEditingChanged: { editing in
                        if !editing {
                            hasPushedShapeStrokeUndo = false
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        }
                    }
                )
                Text("\(Int((idx.map { document.shapes[$0].strokeWidth } ?? 3.1875).rounded()))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                Button("Solid") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeStroke(at: i, dash: .solid) } }
                    .font(.caption.weight(currentDash == .solid ? .bold : .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                Button("Dashed") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeStroke(at: i, dash: .dashed) } }
                    .font(.caption.weight(currentDash == .dashed ? .bold : .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                Button("Dotted") { if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) { updateShapeStroke(at: i, dash: .dotted) } }
                    .font(.caption.weight(currentDash == .dotted ? .bold : .medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                ForEach(ToolbarToolStyleState.palette24Hex, id: \.self) { hex in
                    let col = ColorRGBA(hex: hex)
                    let isSel = currentWidth > 0 && abs(currentStrokeColor.r - col.r) < 0.04 && abs(currentStrokeColor.g - col.g) < 0.04 && abs(currentStrokeColor.b - col.b) < 0.04
                    Button {
                        if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) {
                            updateShapeStroke(at: i, color: col.withAlpha(actionShapeStrokeOpacity))
                        }
                    } label: {
                        Circle()
                            .fill(Color(rgba: col))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(isSel ? palette.accentBlue : Color.primary.opacity(0.25), lineWidth: isSel ? 2.2 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Stroke Opacity")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Text("\(Int(round(currentStrokeColor.a * 100)))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: $actionShapeStrokeOpacity,
                    in: 0.05...1.0,
                    onEditingChanged: { editing in
                        if editing {
                            if !hasPushedShapeStrokeOpacityUndo {
                                pushUndoSnapshot()
                                hasPushedShapeStrokeOpacityUndo = true
                            }
                        } else {
                            hasPushedShapeStrokeOpacityUndo = false
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        }
                    }
                )
                .onChange(of: actionShapeStrokeOpacity) { _, newAlpha in
                    guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                    if !hasPushedShapeStrokeOpacityUndo {
                        pushUndoSnapshot()
                        hasPushedShapeStrokeOpacityUndo = true
                    }
                    document.shapes[i].strokeColor = document.shapes[i].strokeColor.withAlpha(newAlpha)
                }
            }

            ColorPicker("Custom Stroke", selection: $actionCustomStrokeColor, supportsOpacity: false)
                .font(.caption)
                .onChange(of: actionCustomStrokeColor) { _, picked in
                    guard let i = document.shapes.firstIndex(where: { $0.id == shapeID }) else { return }
                    let ui = UIColor(picked)
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                    ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                    updateShapeStroke(at: i, color: ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: actionShapeStrokeOpacity))
                }

            Button {
                if let i = document.shapes.firstIndex(where: { $0.id == shapeID }) {
                    updateShapeStroke(at: i, width: 0)
                }
                showShapeActionStrokePopover = false
            } label: {
                Text("No Stroke")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.15)))
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 248)
    }

    private func updateShapeKind(at idx: Int, kind: GeometricShapeKind, sides: Int?, cornerRadius: Double) {
        guard document.shapes.indices.contains(idx) else { return }
        pushUndoSnapshot()
        document.shapes[idx].kind = kind
        document.shapes[idx].customVertices = nil
        document.shapes[idx].polygonSides = sides
        document.shapes[idx].cornerRadius = cornerRadius
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func updateShapeStroke(at idx: Int, color: ColorRGBA? = nil, width: Double? = nil, dash: InkDashPattern? = nil) {
        guard document.shapes.indices.contains(idx) else { return }
        pushUndoSnapshot()
        if let color {
            document.shapes[idx].strokeColor = color
            if document.shapes[idx].strokeWidth <= 0 { document.shapes[idx].strokeWidth = 3.1875 }
        }
        if let width { document.shapes[idx].strokeWidth = width }
        if let dash { document.shapes[idx].dashPattern = dash }
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func duplicateShape(at idx: Int) {
        guard document.shapes.indices.contains(idx) else { return }
        pushUndoSnapshot()
        var copy = document.shapes[idx]
        copy.id = UUID()
        copy.rect.x += 28
        copy.rect.y += 28
        if let ls = copy.lineStart, let le = copy.lineEnd {
            let off = Vec2(28, 28)
            copy.lineStart = ls + off
            copy.lineEnd = le + off
        }
        if let cp = copy.controlPoint {
            copy.controlPoint = cp + Vec2(28, 28)
        }
        copy.isLocked = false
        document.shapes.append(copy)
        selectedShapeID = copy.id
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    /// Floating Text Box Capsule Menu — strictly UUID-safe (zero index-out-of-range crashes!)
    private func textBoxSelectedActionPill(boxID: UUID) -> some View {
        let currentBox = document.textBoxes.first(where: { $0.id == boxID })
        let hasWideFlow = (currentBox?.rect.width ?? 0) > 340
        return HStack(spacing: 10) {
            // 1. Style / Edit Formatting
            Button {
                if let currentBox { editingTextBoxID = currentBox.id }
            } label: {
                Image(systemName: "textformat")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 2. Duplicate
            Button {
                guard let currentBox else { return }
                pushUndoSnapshot()
                var copy = currentBox
                copy.id = UUID()
                copy.rect.x += 24
                copy.rect.y += 24
                copy.isLocked = false
                document.textBoxes.append(copy)
                selectedTextBoxID = copy.id
                document.modifiedAt = Date()
                onSaveDocument(document)
            } label: {
                Image(systemName: "plus.square.on.square")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 3. Cut
            Button {
                guard let currentBox else { return }
                copiedTextBoxPayload = currentBox
                UIPasteboard.general.string = currentBox.text
                pushUndoSnapshot()
                document.textBoxes.removeAll { $0.id == boxID }
                selectedTextBoxID = nil
                editingTextBoxID = nil
                pendingTextBoxWordSelect = nil
                highlightedHitRect = nil
                document.modifiedAt = Date()
                onSaveDocument(document)
                showToast("Cut text box (1-finger tap anywhere to Paste)")
            } label: {
                Image(systemName: "scissors")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 4. Copy
            Button {
                guard let currentBox else { return }
                copiedTextBoxPayload = currentBox
                UIPasteboard.general.string = currentBox.text
                showToast("Copied text box")
            } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 5. Paste
            if copiedTextBoxPayload != nil {
                Button {
                    guard var pasted = copiedTextBoxPayload else { return }
                    pushUndoSnapshot()
                    pasted.id = UUID()
                    pasted.rect.x = (currentBox?.rect.x ?? 80) + 28
                    pasted.rect.y = (currentBox?.rect.maxY ?? 100) + 14
                    pasted.isLocked = false
                    document.textBoxes.append(pasted)
                    selectedTextBoxID = pasted.id
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            // 6. More (Disable/Enable Text Wrap, Round Corners, Lock, Bring Front/Send Back)
            Menu {
                Button("Edit Text") {
                    editingTextBoxID = boxID
                }
                Button(hasWideFlow ? "Disable Text Wrap (Compact Card)" : "Enable Text Wrap (Full Width)") {
                    guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                    pushUndoSnapshot()
                    if hasWideFlow {
                        document.textBoxes[i].rect.width = max(180, min(260, document.textBoxes[i].rect.width * 0.52))
                    } else {
                        let pageW = document.layoutMode == .whiteboard
                            ? 760.0
                            : (document.pages.indices.contains(document.textBoxes[i].pageIndex) ? document.pages[document.textBoxes[i].pageIndex].width : 612.0)
                        let margin = document.narrowMargins ? 24.0 : 42.0
                        document.textBoxes[i].rect.width = document.layoutMode == .whiteboard ? 640.0 : max(240, pageW - document.textBoxes[i].rect.x - margin)
                    }
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                Button((currentBox?.cornerRadius ?? 0) > 0.5 ? "Square Corners" : "Round Corners") {
                    guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                    pushUndoSnapshot()
                    document.textBoxes[i].cornerRadius = document.textBoxes[i].cornerRadius > 0.5 ? 0 : 12
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                Divider()
                if currentBox?.parentStickerID != nil {
                    Button("Detach from Sticker") {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        pushUndoSnapshot()
                        document.textBoxes[i].parentStickerID = nil
                        document.modifiedAt = Date()
                        onSaveDocument(document)
                        showToast("Detached text from sticker")
                    }
                }
                Button((currentBox?.isLocked ?? false) ? "Unlock Text Box" : "Lock Text Box") {
                    guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                    pushUndoSnapshot()
                    document.textBoxes[i].isLocked.toggle()
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                layerOrderingMenuContent { action in
                    pushUndoSnapshot()
                    applyUnifiedLayerOrder(selectedTextBoxIDs: [boxID], action: action)
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 16, weight: .medium))
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }

            if let currentBox {
                Menu {
                    if secondaryDocument != nil {
                        Button {
                            pullExcerptFromPrimaryToSplit(
                                kind: .extractedText,
                                explicitRect: currentBox.rect,
                                explicitPageIndex: currentBox.pageIndex,
                                explicitText: currentBox.text
                            )
                        } label: {
                            Label("Send Text Excerpt to Split →", systemImage: "text.quote")
                        }
                        Divider()
                    }
                    if document.layoutMode != .whiteboard && document.pages.count > 1 {
                        Button {
                            openSendExcerptToPageSheetFromPrimary(
                                kind: .extractedText,
                                explicitRect: currentBox.rect,
                                explicitPageIndex: currentBox.pageIndex,
                                explicitText: currentBox.text
                            )
                        } label: {
                            Label("Send Excerpt to Page…", systemImage: "doc.on.doc")
                        }
                    }
                    Button {
                        copyExcerptToClipboardFromPrimary(
                            kind: .extractedText,
                            explicitRect: currentBox.rect,
                            explicitPageIndex: currentBox.pageIndex,
                            explicitText: currentBox.text
                        )
                    } label: {
                        Label("Copy Linked Excerpt", systemImage: "doc.on.clipboard")
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.right.doc.on.clipboard")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Excerpt")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(palette.accentBadgeBackground, in: Capsule())
                }
            }

            // 7. Delete
            Button(role: .destructive) {
                pushUndoSnapshot()
                document.textBoxes.removeAll { $0.id == boxID }
                selectedTextBoxID = nil
                editingTextBoxID = nil
                pendingTextBoxWordSelect = nil
                highlightedHitRect = nil
                document.modifiedAt = Date()
                onSaveDocument(document)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.red)
                    .frame(width: 34, height: 34)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 8. Done
            Button {
                selectedTextBoxID = nil
                editingTextBoxID = nil
            } label: {
                Image(systemName: "checkmark")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(palette.pillIcon)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(radius: 10)
        .padding(.bottom, 6)
    }

    private func fullWidthTextFormattingBar(boxID: UUID) -> some View {
        let current = document.textBoxes.first(where: { $0.id == boxID })
        let currentFontSize = current?.fontSize ?? 14.0
        let currentFontFamily = current?.fontFamily ?? "Inter"
        let currentBold = current?.isBold ?? false
        let currentItalic = current?.isItalic ?? false
        let currentUnderline = current?.isUnderline ?? false
        let currentAlign = current?.textAlignmentRaw ?? 0
        let currentRTL = current?.isRTL ?? false
        let currentColor = current?.color ?? canonicalDefaultInkForCurrentTheme()
        let pageForBox = current?.pageIndex ?? currentPageIndex
        let displayCol = (isPageBackgroundDark(atPageIndex: pageForBox) && settings.contentMatchesTheme) ? currentColor.invertedForDarkPaper() : currentColor

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Button("Title (24pt Bold)") {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].fontSize = 24
                        document.textBoxes[i].isBold = true
                        onSaveDocument(document)
                    }
                    Button("Heading (18pt Bold)") {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].fontSize = 18
                        document.textBoxes[i].isBold = true
                        onSaveDocument(document)
                    }
                    Button("Body (14pt)") {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].fontSize = 14
                        document.textBoxes[i].isBold = false
                        onSaveDocument(document)
                    }
                } label: {
                    Text(currentFontSize >= 22 ? "Title" : (currentFontSize >= 17 ? "Heading" : "Body"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.primaryText)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .frame(minHeight: 32)
                        .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)

                // Searchable System Font Family Picker (all installed iPadOS fonts!)
                Button {
                    fontSearchQuery = ""
                    showTextFontPopover.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text(currentFontFamily)
                            .fixedSize()
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(palette.primaryText)
                    .fixedSize()
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showTextFontPopover) {
                    fontPickerPopover(boxID: boxID, currentFontFamily: currentFontFamily)
                }

                HStack(spacing: 6) {
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].fontSize = max(9, document.textBoxes[i].fontSize - 2)
                        onSaveDocument(document)
                    } label: {
                        Image(systemName: "minus.circle")
                            .font(.body)
                            .frame(minWidth: 28, minHeight: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Text("\(Int(currentFontSize.rounded()))")
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(palette.primaryText)
                        .fixedSize()
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].fontSize = min(72, document.textBoxes[i].fontSize + 2)
                        onSaveDocument(document)
                    } label: {
                        Image(systemName: "plus.circle")
                            .font(.body)
                            .frame(minWidth: 28, minHeight: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .fixedSize()
                .padding(.horizontal, 8)
                .frame(minHeight: 32)
                .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 8))

                // Visual 24-color swatch popover (replaces raw hex dropdown!)
                Button {
                    if let cur = document.textBoxes.first(where: { $0.id == boxID })?.color {
                        actionTextOpacity = max(0.05, cur.a)
                        actionCustomTextColor = Color(rgba: ColorRGBA(r: cur.r, g: cur.g, b: cur.b, a: 1.0))
                    }
                    showTextActionColorPopover.toggle()
                } label: {
                    Circle()
                        .fill(Color(rgba: displayCol))
                        .frame(width: 22, height: 22)
                        .overlay(Circle().stroke(palette.pillBorder, lineWidth: 1.5))
                        .frame(minWidth: 32, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .popover(isPresented: $showTextActionColorPopover) {
                    textColorPopoverEditor(boxID: boxID)
                }

                Divider().frame(height: 20)

                Group {
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].isBold.toggle()
                        onSaveDocument(document)
                    } label: {
                        Text("B").font(.headline.bold())
                            .foregroundStyle(currentBold ? palette.accentBlue : palette.primaryText)
                            .frame(minWidth: 32, minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].isItalic.toggle()
                        onSaveDocument(document)
                    } label: {
                        Text("I").font(.headline.italic())
                            .foregroundStyle(currentItalic ? palette.accentBlue : palette.primaryText)
                            .frame(minWidth: 32, minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].isUnderline.toggle()
                        onSaveDocument(document)
                    } label: {
                        Text("U").font(.headline).underline()
                            .foregroundStyle(currentUnderline ? palette.accentBlue : palette.primaryText)
                            .frame(minWidth: 32, minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Divider().frame(height: 20)

                Group {
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        let sep = document.textBoxes[i].text.isEmpty || document.textBoxes[i].text.hasSuffix("\n") ? "" : "\n"
                        document.textBoxes[i].text += "\(sep)☐ "
                        onSaveDocument(document)
                    } label: {
                        Image(systemName: "checkmark.circle")
                            .frame(minWidth: 32, minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        let sep = document.textBoxes[i].text.isEmpty || document.textBoxes[i].text.hasSuffix("\n") ? "" : "\n"
                        document.textBoxes[i].text += "\(sep)• "
                        onSaveDocument(document)
                    } label: {
                        Image(systemName: "list.bullet")
                            .frame(minWidth: 32, minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        let sep = document.textBoxes[i].text.isEmpty || document.textBoxes[i].text.hasSuffix("\n") ? "" : "\n"
                        document.textBoxes[i].text += "\(sep)1. "
                        onSaveDocument(document)
                    } label: {
                        Image(systemName: "list.number")
                            .frame(minWidth: 32, minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].textAlignmentRaw = (document.textBoxes[i].textAlignmentRaw + 1) % 3
                        onSaveDocument(document)
                    } label: {
                        Image(systemName: currentAlign == 1 ? "text.aligncenter" : (currentAlign == 2 ? "text.alignright" : "text.alignleft"))
                            .frame(minWidth: 32, minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button {
                        guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                        document.textBoxes[i].isRTL.toggle()
                        onSaveDocument(document)
                    } label: {
                        Text(currentRTL ? "RTL" : "LTR")
                            .font(.caption.weight(.semibold))
                            .fixedSize()
                            .padding(.horizontal, 8)
                            .frame(minWidth: 36, minHeight: 32)
                            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }

                Button("Done") {
                    editingTextBoxID = nil
                    pendingTextBoxWordSelect = nil
                    onSaveDocument(document)
                }
                .font(.subheadline.weight(.semibold))
                .fixedSize()
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .foregroundStyle(palette.primaryText)
            .padding(.horizontal, 14)
            .padding(.trailing, 8)
            .padding(.vertical, 8)
        }
        .background(palette.pillBackground)
        .overlay(Rectangle().frame(height: 1).foregroundStyle(palette.pillBorder), alignment: .top)
    }

    private func textColorPopoverEditor(boxID: UUID) -> some View {
        let curColor = document.textBoxes.first(where: { $0.id == boxID })?.color
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Text Color")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("Done") { showTextActionColorPopover = false }
                    .font(.caption.weight(.semibold))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                ForEach(ToolbarToolStyleState.palette24Hex, id: \.self) { hex in
                    let col = ColorRGBA(hex: hex)
                    let isSel = curColor.map {
                        abs($0.r - col.r) < 0.04 && abs($0.g - col.g) < 0.04 && abs($0.b - col.b) < 0.04
                    } ?? false
                    Button {
                        if let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) {
                            pushUndoSnapshot()
                            document.textBoxes[i].color = col.withAlpha(actionTextOpacity)
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        }
                    } label: {
                        Circle()
                            .fill(Color(rgba: col))
                            .frame(width: 22, height: 22)
                            .overlay(Circle().stroke(isSel ? palette.accentBlue : Color.primary.opacity(0.25), lineWidth: isSel ? 2.2 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Opacity")
                        .font(.caption.weight(.medium))
                    Spacer()
                    Text("\(Int(round((curColor?.a ?? actionTextOpacity) * 100)))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Slider(
                    value: $actionTextOpacity,
                    in: 0.05...1.0,
                    onEditingChanged: { editing in
                        if editing {
                            if !hasPushedTextOpacityUndo {
                                pushUndoSnapshot()
                                hasPushedTextOpacityUndo = true
                            }
                        } else {
                            hasPushedTextOpacityUndo = false
                            document.modifiedAt = Date()
                            onSaveDocument(document)
                        }
                    }
                )
                .onChange(of: actionTextOpacity) { _, newAlpha in
                    guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                    if !hasPushedTextOpacityUndo {
                        pushUndoSnapshot()
                        hasPushedTextOpacityUndo = true
                    }
                    document.textBoxes[i].color = document.textBoxes[i].color.withAlpha(newAlpha)
                }
            }
            ColorPicker("Custom Color", selection: $actionCustomTextColor, supportsOpacity: false)
                .font(.caption)
                .onChange(of: actionCustomTextColor) { _, picked in
                    guard let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) else { return }
                    let ui = UIColor(picked)
                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                    ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                    pushUndoSnapshot()
                    document.textBoxes[i].color = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: actionTextOpacity)
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
        }
        .padding(14)
        .frame(width: 248)
    }

    private func shapeTextFormattingBar(shapeID: UUID) -> some View {
        HStack(spacing: 14) {
            Text("Shape Text")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(palette.primaryText)
            Spacer()
            Button("Done") {
                editingShapeLabelID = nil
                onSaveDocument(document)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(palette.pillBackground)
        .overlay(Rectangle().frame(height: 1).foregroundStyle(palette.pillBorder), alignment: .top)
    }

    private var zoomPillControl: some View {
        HStack(spacing: 4) {
            Button {
                applyZoomPreset(max(0.10, viewport.zoom - 0.25))
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.pillIcon)
                    .frame(width: 28, height: 28)
            }

            Menu {
                if document.layoutMode == .whiteboard {
                    Button {
                        jumpToWhiteboardOrigin()
                    } label: {
                        Label("Origin (Start)", systemImage: "scope")
                    }
                    Divider()
                }
                ForEach([0.10, 0.25, 0.50, 0.75, 1.0, 2.0, 3.0, 4.0, 5.0], id: \.self) { z in
                    Button("\(Int(z * 100))%") { applyZoomPreset(z) }
                }
            } label: {
                HStack(spacing: 3) {
                    Text("\(Int((viewport.zoom * 100).rounded()))%")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(palette.pillIcon)
                .padding(.horizontal, 6)
            }

            Button {
                applyZoomPreset(min(10.0, viewport.zoom + 0.25))
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.pillIcon)
                    .frame(width: 28, height: 28)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
    }

    private var audioBarPill: some View {
        HStack(spacing: 10) {
            if audioManager.isRecording {
                Circle()
                    .fill(Color.red)
                    .frame(width: 8 + CGFloat(audioManager.recordingMeterLevel) * 5, height: 8 + CGFloat(audioManager.recordingMeterLevel) * 5)
                    .animation(.easeOut(duration: 0.1), value: audioManager.recordingMeterLevel)
                Text("REC \(formatSeconds(audioManager.currentTimeSeconds))")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.red)
                Button("Stop") {
                    if let newTrack = audioManager.stopRecording() {
                        pushUndoSnapshot()
                        document.audioTracks.append(newTrack)
                        onSaveDocument(document)
                        showToast("Audio saved (\(Int(newTrack.durationSeconds))s)")
                    }
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.mini)
            } else if let firstTrack = document.audioTracks.first {
                Circle()
                    .fill(palette.accentBlue)
                    .frame(width: 8, height: 8)
                Text(audioManager.isPlaying || audioManager.currentTimeSeconds > 0
                     ? "\(formatSeconds(audioManager.currentTimeSeconds)) / \(formatSeconds(max(audioManager.durationSeconds, firstTrack.durationSeconds)))"
                     : "\(document.audioTracks.count) Audio")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(palette.primaryText)

                if audioManager.isPlaying {
                    Button { audioManager.skip(by: -15) } label: {
                        Image(systemName: "gobackward.15").font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Button {
                    playFirstAudioTrack(seekTo: nil)
                } label: {
                    Image(systemName: audioManager.isPlaying ? "pause.fill" : "play.fill")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                if audioManager.isPlaying {
                    Button { audioManager.skip(by: 15) } label: {
                        Image(systemName: "goforward.15").font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }

                Button {
                    audioManager.cyclePlaybackRate()
                } label: {
                    Text(String(format: "%.2gx", audioManager.playbackRate))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)

                Button("Tracks & Transcript") { showAudioSheet = true }
                    .font(.caption2.weight(.medium))
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .help(firstTrack.filename)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
    }

    private var hasLassoSelection: Bool {
        lassoPDFRegion != nil ||
        !lassoSelectedStrokeIDs.isEmpty ||
        !lassoSelectedShapeIDs.isEmpty ||
        !lassoSelectedTextBoxIDs.isEmpty ||
        !lassoSelectedImageIDs.isEmpty ||
        !lassoSelectedStickerIDs.isEmpty ||
        !lassoSelectedMediaIDs.isEmpty ||
        !lassoSelectedTapeIDs.isEmpty ||
        !lassoSelectedPDFPageIDs.isEmpty ||
        !lassoSelectedMindMapIDs.isEmpty ||
        !lassoSelectedPinIDs.isEmpty ||
        !lassoSelectedTableIDs.isEmpty
    }

    /// Floating Lasso Capsule Menu with `+` / `−` selection modes
    private var lassoActionPill: some View {
        HStack(spacing: 8) {
            // 1. Add (+) / Subtract (−) selection modes (works INSIDE or OUTSIDE current selection!)
            Button {
                lassoCombineMode = (lassoCombineMode == .add) ? .replace : .add
            } label: {
                Image(systemName: "plus.circle\(lassoCombineMode == .add ? ".fill" : "")")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(lassoCombineMode == .add ? .white : palette.accentBlue)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(lassoCombineMode == .add ? palette.accentBlue : palette.cardBackground))
            }
            .help("Add next lasso to selection")

            Button {
                lassoCombineMode = (lassoCombineMode == .subtract) ? .replace : .subtract
            } label: {
                Image(systemName: "minus.circle\(lassoCombineMode == .subtract ? ".fill" : "")")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(lassoCombineMode == .subtract ? .white : .orange)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(lassoCombineMode == .subtract ? Color.orange : palette.cardBackground))
            }
            .help("Subtract next lasso from selection")

            if lassoPDFRegion != nil || (lassoSelectionRect.width >= 10 && lassoSelectionRect.height >= 10) {
                Divider().frame(height: 18)

                Menu {
                    if secondaryDocument != nil {
                        Button {
                            pullExcerptFromPrimaryToSplit(kind: .visualSnapshot)
                        } label: {
                            Label("Send Visual Excerpt to Split →", systemImage: "photo.badge.arrow.down")
                        }
                        Button {
                            pullExcerptFromPrimaryToSplit(kind: .extractedText)
                        } label: {
                            Label("Send Text Excerpt to Split →", systemImage: "text.quote")
                        }
                        Divider()
                    }
                    if document.layoutMode != .whiteboard && document.pages.count > 1 {
                        Button {
                            openSendExcerptToPageSheetFromPrimary(kind: .visualSnapshot)
                        } label: {
                            Label("Send Visual Excerpt to Page…", systemImage: "doc.on.doc")
                        }
                        Button {
                            openSendExcerptToPageSheetFromPrimary(kind: .extractedText)
                        } label: {
                            Label("Send Text Excerpt to Page…", systemImage: "doc.text")
                        }
                        Divider()
                    }
                    Button {
                        copyExcerptToClipboardFromPrimary(kind: .visualSnapshot)
                    } label: {
                        Label("Copy Visual Excerpt", systemImage: "camera.viewfinder")
                    }
                    Button {
                        copyExcerptToClipboardFromPrimary(kind: .extractedText)
                    } label: {
                        Label("Copy Text Excerpt", systemImage: "doc.on.clipboard")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.right.doc.on.clipboard")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Excerpt")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(palette.accentBadgeBackground, in: Capsule())
                }
                .help("Pull or copy linked excerpt")
            }

            Divider().frame(height: 18)

            // 2. Style Popover (24 Color Swatches + Stroke Width + Shape Fill + Tape Design)
            Button {
                if let firstStroke = document.strokes.first(where: { lassoSelectedStrokeIDs.contains($0.id) }) {
                    lassoStrokeWidthSlider = firstStroke.baseWidth
                    lassoStrokeOpacitySlider = max(0.05, firstStroke.color.a)
                } else if let firstShape = document.shapes.first(where: { lassoSelectedShapeIDs.contains($0.id) }) {
                    lassoStrokeWidthSlider = max(1.0, firstShape.strokeWidth)
                    lassoStrokeOpacitySlider = max(0.05, firstShape.strokeColor.a)
                } else if let firstTape = document.tapes.first(where: { lassoSelectedTapeIDs.contains($0.id) }) {
                    lassoStrokeOpacitySlider = max(0.05, firstTape.color.a)
                }
                if let firstShape = document.shapes.first(where: { lassoSelectedShapeIDs.contains($0.id) }) {
                    if let fill = firstShape.fillColor {
                        lassoFillOpacity = max(0.05, fill.a)
                        lassoCustomFillColor = Color(rgba: ColorRGBA(r: fill.r, g: fill.g, b: fill.b, a: 1.0))
                    } else {
                        lassoFillOpacity = 1.0
                    }
                }
                if let firstTape = document.tapes.first(where: { lassoSelectedTapeIDs.contains($0.id) }) {
                    lassoTapeWidthSlider = firstTape.thickness
                }
                showLassoStylePopover.toggle()
            } label: {
                Image(systemName: "paintbrush")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $showLassoStylePopover) {
                lassoStylePopoverEditor
            }

            // 3. Duplicate
            Button { duplicateLassoSelection() } label: {
                Image(systemName: "plus.square.on.square")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 4. Cut
            Button { cutLassoSelection() } label: {
                Image(systemName: "scissors")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 5. Copy
            Button { copyLassoSelection() } label: {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 6. Paste (if clipboard populated)
            if copiedLassoPayload != nil {
                Button { pasteLassoSelection() } label: {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 15, weight: .medium))
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if lassoHasDetachableMiniCanvasItems {
                Button { detachLassoMiniCanvasItems() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "rectangle.on.rectangle.slash")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Detach")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Ungroup / detach attached text and drawings from sticker")
            }

            let lassoConvertibleShapes = document.shapes.contains {
                lassoSelectedShapeIDs.contains($0.id) && $0.kind != .arrow && $0.kind != .connector
            }
            if lassoConvertibleShapes {
                Button {
                    convertShapesToMindMap(rootShapeID: nil, explicitShapeIDs: Set(lassoSelectedShapeIDs))
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "point.3.connected.trianglepath.dotted")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Mind Map")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.accentBlue)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(palette.accentBlue.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Convert selected shapes into an editable Mind Map")
            }

            let lassoSelSets = currentLassoSelectionSets
            let canGroup = lassoSelSets.count >= 2 && !CanvasSelectionTransforms.allElementsInSelectionShareSingleGroup(in: document, selection: lassoSelSets)
            let canUngroup = !CanvasSelectionTransforms.distinctGroupIDs(in: document, selection: lassoSelSets).isEmpty
            if canGroup {
                Button { groupPrimaryLassoSelection() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "rectangle.3.group")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Group")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.accentBlue)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(palette.accentBlue.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Group selected objects")
            }
            if canUngroup {
                Button { ungroupPrimaryLassoSelection() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "rectangle.3.group.fill")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Ungroup")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Ungroup selected group")
            }

            // 7. Rotate 90°
            Button { rotateLassoSelection(by: .pi * 0.5) } label: {
                Image(systemName: "rotate.right")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 8. More (Convert to Text, Mind Map, Mirror H/V, Rotate 45°)
            Menu {
                if !lassoSelectedStrokeIDs.isEmpty {
                    Button {
                        convertSelectedStrokesToText()
                    } label: {
                        Label("Convert to Text", systemImage: "textformat.abc")
                    }
                }
                if lassoConvertibleShapes {
                    Button {
                        convertShapesToMindMap(rootShapeID: nil, explicitShapeIDs: Set(lassoSelectedShapeIDs))
                    } label: {
                        Label("Convert Shapes to Mind Map", systemImage: "point.3.connected.trianglepath.dotted")
                    }
                }
                if !lassoSelectedStrokeIDs.isEmpty || lassoConvertibleShapes {
                    Divider()
                }
                Button("Mirror Horizontal") { mirrorLassoSelection(horizontal: true) }
                Button("Mirror Vertical") { mirrorLassoSelection(horizontal: false) }
                Button("Rotate 45° Clockwise") { rotateLassoSelection(by: .pi * 0.25) }
                Button("Rotate 90° Clockwise") { rotateLassoSelection(by: .pi * 0.5) }
                Divider()
                Menu("Arrange Layer") {
                    layerOrderingMenuContent { action in
                        pushUndoSnapshot()
                        applyUnifiedLayerOrder(
                            selectedStrokeIDs: Set(lassoSelectedStrokeIDs),
                            selectedShapeIDs: Set(lassoSelectedShapeIDs),
                            selectedTextBoxIDs: Set(lassoSelectedTextBoxIDs),
                            selectedImageIDs: Set(lassoSelectedImageIDs),
                            selectedStickerIDs: Set(lassoSelectedStickerIDs),
                            selectedMediaIDs: Set(lassoSelectedMediaIDs),
                            action: action
                        )
                        document.modifiedAt = Date()
                        onSaveDocument(document)
                    }
                }
                Divider()
                Button("Delete Selection", role: .destructive) { deleteLassoSelection() }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }

            // 9. Delete
            Button(role: .destructive) { deleteLassoSelection() } label: {
                Image(systemName: "trash")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.red)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            // 10. Deselect
            Button { clearLassoSelection() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(palette.pillIcon)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(radius: 10)
        .padding(.bottom, 6)
    }

    private var lassoStylePopoverEditor: some View {
        let hasStrokesOrShapes = !lassoSelectedStrokeIDs.isEmpty || !lassoSelectedShapeIDs.isEmpty
        let hasShapes = !lassoSelectedShapeIDs.isEmpty
        let hasTapes = !lassoSelectedTapeIDs.isEmpty
        let activeStrokeColor = document.strokes.first(where: { lassoSelectedStrokeIDs.contains($0.id) })?.color
            ?? document.shapes.first(where: { lassoSelectedShapeIDs.contains($0.id) })?.strokeColor
            ?? document.tapes.first(where: { lassoSelectedTapeIDs.contains($0.id) })?.color
        let activeFill = document.shapes.first(where: { lassoSelectedShapeIDs.contains($0.id) })?.fillColor
        let activeTape = document.tapes.first(where: { lassoSelectedTapeIDs.contains($0.id) })

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Style Selection")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Done") { showLassoStylePopover = false }
                        .font(.caption.weight(.semibold))
                }

                if hasStrokesOrShapes {
                    HStack {
                        Text(hasShapes && lassoSelectedStrokeIDs.isEmpty ? "Stroke Width" : "Width")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(
                            value: $lassoStrokeWidthSlider,
                            in: 1.0...22.0,
                            onEditingChanged: { editing in
                                if editing {
                                    if !hasPushedLassoStyleUndo {
                                        pushUndoSnapshot()
                                        hasPushedLassoStyleUndo = true
                                    }
                                } else {
                                    hasPushedLassoStyleUndo = false
                                    resizeLassoSelectionWidth(lassoStrokeWidthSlider, commitSave: true)
                                }
                            }
                        )
                        .onChange(of: lassoStrokeWidthSlider) { _, newWidth in
                            if !hasPushedLassoStyleUndo {
                                pushUndoSnapshot()
                                hasPushedLassoStyleUndo = true
                            }
                            resizeLassoSelectionWidth(newWidth, commitSave: false)
                        }
                        Text("\(Int(lassoStrokeWidthSlider.rounded()))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }

                Text(hasTapes && !hasStrokesOrShapes ? "Tape Color" : (hasShapes ? "Stroke / Ink Color" : "Color"))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)

                LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                    ForEach(ToolbarToolStyleState.palette24Hex, id: \.self) { hex in
                        let col = ColorRGBA(hex: hex)
                        let isSel = activeStrokeColor.map {
                            abs($0.r - col.r) < 0.04 && abs($0.g - col.g) < 0.04 && abs($0.b - col.b) < 0.04
                        } ?? false
                        Button {
                            recolorLassoSelection(col.withAlpha(lassoStrokeOpacitySlider))
                        } label: {
                            Circle()
                                .fill(Color(rgba: col))
                                .frame(width: 22, height: 22)
                                .overlay(Circle().stroke(isSel ? palette.accentBlue : Color.primary.opacity(0.25), lineWidth: isSel ? 2.2 : 1))
                        }
                        .buttonStyle(.plain)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(hasShapes ? "Stroke / Ink Opacity" : "Opacity")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text("\(Int(round((activeStrokeColor?.a ?? lassoStrokeOpacitySlider) * 100)))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: $lassoStrokeOpacitySlider,
                        in: 0.05...1.0,
                        onEditingChanged: { editing in
                            if editing {
                                if !hasPushedLassoOpacityUndo {
                                    pushUndoSnapshot()
                                    hasPushedLassoOpacityUndo = true
                                }
                            } else {
                                hasPushedLassoOpacityUndo = false
                                updateLassoStrokeOpacity(lassoStrokeOpacitySlider, commitSave: true)
                            }
                        }
                    )
                    .onChange(of: lassoStrokeOpacitySlider) { _, newAlpha in
                        if !hasPushedLassoOpacityUndo {
                            pushUndoSnapshot()
                            hasPushedLassoOpacityUndo = true
                        }
                        updateLassoStrokeOpacity(newAlpha, commitSave: false)
                    }
                }

                ColorPicker("Custom Color", selection: $lassoCustomColor, supportsOpacity: false)
                    .font(.caption)
                    .onChange(of: lassoCustomColor) { _, picked in
                        let ui = UIColor(picked)
                        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                        recolorLassoSelection(ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: lassoStrokeOpacitySlider))
                    }

                if hasShapes {
                    Divider()

                    HStack {
                        Text("Shape Fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("No Fill") {
                            recolorLassoShapeFill(nil)
                        }
                        .font(.caption.weight(.semibold))
                    }

                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(26), spacing: 8), count: 6), spacing: 8) {
                        ForEach(ToolbarToolStyleState.palette24Hex, id: \.self) { hex in
                            let col = ColorRGBA(hex: hex)
                            let isSel = activeFill.map {
                                abs($0.r - col.r) < 0.04 && abs($0.g - col.g) < 0.04 && abs($0.b - col.b) < 0.04
                            } ?? false
                            Button {
                                recolorLassoShapeFill(ColorRGBA(r: col.r, g: col.g, b: col.b, a: lassoFillOpacity))
                            } label: {
                                Circle()
                                    .fill(Color(rgba: col))
                                    .frame(width: 22, height: 22)
                                    .overlay(Circle().stroke(isSel ? palette.accentBlue : Color.primary.opacity(0.25), lineWidth: isSel ? 2.2 : 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Fill Opacity")
                                .font(.caption.weight(.medium))
                            Spacer()
                            Text("\(Int(round((activeFill?.a ?? lassoFillOpacity) * 100)))%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Slider(
                            value: $lassoFillOpacity,
                            in: 0.05...1.0,
                            onEditingChanged: { editing in
                                if editing {
                                    if !hasPushedLassoFillUndo {
                                        pushUndoSnapshot()
                                        hasPushedLassoFillUndo = true
                                    }
                                } else {
                                    hasPushedLassoFillUndo = false
                                    updateLassoShapeFillOpacity(lassoFillOpacity, commitSave: true)
                                }
                            }
                        )
                        .onChange(of: lassoFillOpacity) { _, newAlpha in
                            if !hasPushedLassoFillUndo {
                                pushUndoSnapshot()
                                hasPushedLassoFillUndo = true
                            }
                            updateLassoShapeFillOpacity(newAlpha, commitSave: false)
                        }
                    }

                    ColorPicker("Custom Fill", selection: $lassoCustomFillColor, supportsOpacity: false)
                        .font(.caption)
                        .onChange(of: lassoCustomFillColor) { _, picked in
                            let ui = UIColor(picked)
                            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                            ui.getRed(&r, green: &g, blue: &b, alpha: &a)
                            recolorLassoShapeFill(ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: lassoFillOpacity))
                        }
                }

                if hasTapes {
                    Divider()

                    Text("Tape Design")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    let previewColor = activeTape?.color ?? styleState.tapeColor
                    VStack(spacing: 6) {
                        ForEach(TapePatternStyle.allCases, id: \.self) { pat in
                            let isActivePat = activeTape?.pattern == pat
                            let tileImg = PaperCanvasUnderlayView.makeTapeTileImage(pattern: pat, baseColor: previewColor)
                            Button {
                                setLassoTapePattern(pat)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(uiImage: tileImg)
                                        .resizable(resizingMode: .tile)
                                        .frame(width: 58, height: 18)
                                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(Color.primary.opacity(0.25), lineWidth: 1))
                                    Text(tapePatternTitle(pat))
                                        .font(.caption.weight(isActivePat ? .bold : .medium))
                                        .foregroundStyle(palette.primaryText)
                                    Spacer()
                                    if isActivePat {
                                        Image(systemName: "checkmark")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(palette.accentBlue)
                                    }
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(RoundedRectangle(cornerRadius: 8).fill(isActivePat ? palette.accentBlue.opacity(0.14) : Color.clear))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack {
                        Text("Tape Width")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Slider(
                            value: $lassoTapeWidthSlider,
                            in: 4.0...60.0,
                            onEditingChanged: { editing in
                                if editing {
                                    if !hasPushedLassoTapeWidthUndo {
                                        pushUndoSnapshot()
                                        hasPushedLassoTapeWidthUndo = true
                                    }
                                } else {
                                    hasPushedLassoTapeWidthUndo = false
                                    resizeLassoTapeWidth(lassoTapeWidthSlider, commitSave: true)
                                }
                            }
                        )
                        .onChange(of: lassoTapeWidthSlider) { _, newThick in
                            if !hasPushedLassoTapeWidthUndo {
                                pushUndoSnapshot()
                                hasPushedLassoTapeWidthUndo = true
                            }
                            resizeLassoTapeWidth(newThick, commitSave: false)
                        }
                        Text("\(Int(lassoTapeWidthSlider.rounded()))")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(14)
        }
        .frame(width: 264)
        .frame(maxHeight: hasShapes || hasTapes ? 460 : 320)
    }

    private var inNoteSearchPanel: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(palette.secondaryText)
                TextField("Search handwriting, text boxes, or PDFs...", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .foregroundStyle(palette.primaryText)
                    .onChange(of: searchQuery) { _, q in
                        let trimmed = q.trimmingCharacters(in: .whitespacesAndNewlines)
                        searchHits = trimmed.isEmpty ? [] : ocrIndexer.search(query: trimmed, noteID: document.id)
                        selectedSearchHitIndex = 0
                        if let first = searchHits.first {
                            jumpToSearchHit(first)
                        } else {
                            highlightedHitRect = nil
                        }
                    }

                if !searchHits.isEmpty {
                    let safeIdx = min(selectedSearchHitIndex, searchHits.count - 1)
                    Text("\(safeIdx + 1) / \(searchHits.count)")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(palette.accentBlue)

                    Button {
                        cycleSearchHit(delta: -1)
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button {
                        cycleSearchHit(delta: 1)
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                } else if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("No matches")
                        .font(.caption2)
                        .foregroundStyle(palette.secondaryText)
                }

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                        searchHits = []
                        selectedSearchHitIndex = 0
                        highlightedHitRect = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(palette.secondaryText)
                    }
                }
                Button("Close") {
                    showInNoteSearch = false
                    highlightedHitRect = nil
                }
                .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(palette.pillBackground, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(palette.pillBorder, lineWidth: 1))

            if !searchHits.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(searchHits.enumerated()), id: \.element.id) { idx, hit in
                            let isCurrent = idx == selectedSearchHitIndex
                            let iconName = hit.sourceType == "pdf"
                                ? "doc.richtext"
                                : (hit.sourceType == "handwriting" ? "scribble.variable" : "text.alignleft")
                            Button {
                                selectedSearchHitIndex = idx
                                jumpToSearchHit(hit)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Image(systemName: iconName)
                                            .font(.caption2)
                                        Text("Page \(hit.pageIndex + 1)")
                                            .font(.caption2.weight(.bold))
                                    }
                                    .foregroundStyle(palette.accentBlue)
                                    Text(hit.matchedText)
                                        .font(.caption)
                                        .foregroundStyle(palette.primaryText)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 8))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8)
                                        .stroke(isCurrent ? palette.accentBlue : palette.cardBorder, lineWidth: isCurrent ? 2.0 : 1.0)
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    private func cycleSearchHit(delta: Int) {
        guard !searchHits.isEmpty else { return }
        let count = searchHits.count
        selectedSearchHitIndex = ((selectedSearchHitIndex + delta) % count + count) % count
        let hit = searchHits[selectedSearchHitIndex]
        jumpToSearchHit(hit)
    }

    private func jumpToSearchHit(_ hit: HandwritingSearchHit) {
        jumpToSearchTarget(pageIndex: hit.pageIndex, normRect: hit.normalizedRect, animated: true)
    }

    private func jumpToSearchTarget(
        pageIndex: Int,
        normRect: RectD,
        containerSize overrideSize: CGSize? = nil,
        animated: Bool = true
    ) {
        highlightedHitRect = (pageIndex, normRect)
        let targetSize = overrideSize ?? containerSize
        if document.layoutMode == .whiteboard {
            if document.pages.indices.contains(pageIndex),
               document.pages[pageIndex].pdfAssetFilename != nil,
               let ox = document.pages[pageIndex].originX,
               let oy = document.pages[pageIndex].originY {
                let p = document.pages[pageIndex]
                let rect = RectD(
                    x: ox + normRect.x * p.width,
                    y: oy + normRect.y * p.height,
                    width: max(24.0, normRect.width * p.width),
                    height: max(16.0, normRect.height * p.height)
                )
                jumpToCanvasRect(rect, containerSize: targetSize, minimumZoom: 1.25, animated: animated)
                return
            }
            let wbW = max(1.0, document.pages.first?.width ?? 4096.0)
            let wbH = max(1.0, document.pages.first?.height ?? 4096.0)
            let rect = RectD(
                x: normRect.x * wbW,
                y: normRect.y * wbH,
                width: max(20.0, normRect.width * wbW),
                height: max(14.0, normRect.height * wbH)
            )
            jumpToCanvasRect(rect, containerSize: targetSize, minimumZoom: 1.25, animated: animated)
            return
        }
        guard document.pages.indices.contains(pageIndex) else { return }
        currentPageIndex = pageIndex
        var yOffset = 0.0
        for i in 0..<pageIndex {
            yOffset += document.pages[i].height + 16.0
        }
        let p = document.pages[pageIndex]
        let hitRect = RectD(
            x: normRect.x * p.width,
            y: yOffset + normRect.y * p.height,
            width: max(24.0, normRect.width * p.width),
            height: max(16.0, normRect.height * p.height)
        )
        jumpToCanvasRect(hitRect, containerSize: targetSize, minimumZoom: 1.05, animated: animated)
    }

    // MARK: - Actions & Business Logic

    private func makeCurrentUndoSnapshot() -> EditorUndoSnapshot {
        EditorUndoSnapshot(
            document: document,
            lassoStrokeIDs: lassoSelectedStrokeIDs,
            lassoShapeIDs: lassoSelectedShapeIDs,
            lassoTextBoxIDs: lassoSelectedTextBoxIDs,
            lassoImageIDs: lassoSelectedImageIDs,
            lassoStickerIDs: lassoSelectedStickerIDs,
            lassoMediaIDs: lassoSelectedMediaIDs,
            lassoTapeIDs: lassoSelectedTapeIDs,
            lassoPolygon: lassoSelectionPolygon,
            lassoRect: lassoSelectionRect,
            estimatedBytes: veritasEstimatedUndoBytes(document)
        )
    }

    private func applyUndoSnapshot(_ snap: EditorUndoSnapshot) {
        document = snap.document
        lassoSelectedStrokeIDs = snap.lassoStrokeIDs
        lassoSelectedShapeIDs = snap.lassoShapeIDs
        lassoSelectedTextBoxIDs = snap.lassoTextBoxIDs
        lassoSelectedImageIDs = snap.lassoImageIDs
        lassoSelectedStickerIDs = snap.lassoStickerIDs
        lassoSelectedMediaIDs = snap.lassoMediaIDs
        lassoSelectedTapeIDs = snap.lassoTapeIDs
        lassoSelectionPolygon = snap.lassoPolygon
        lassoSelectionRect = snap.lassoRect
        lassoDragTranslationCanvas = .zero
        recomputeLassoSelectionBounds()
        spatialIndex.rebuild(from: document.strokes)
        onSaveDocument(document)
    }

    private func pushUndoSnapshot() {
        undoStack.append(makeCurrentUndoSnapshot())
        trimUndoHistory(&undoStack) { $0.estimatedBytes }
        redoStack.removeAll()
    }

    /// Rolls the document back to the snapshot captured when the (finger) erase
    /// gesture began, discarding that gesture's undo entry. Used when a long-press
    /// interrupts a stationary erase hold to summon the press-and-hold menu, so the
    /// dot erased under the finger before the gesture recognized is undone.
    private func revertInFlightEraseGesture() {
        activePartialEraseMaskIndexByShape.removeAll()
        guard hasPushedUndoInEraseGesture, didEraseMutateDocument, let previous = undoStack.last else {
            hasPushedUndoInEraseGesture = false
            didEraseMutateDocument = false
            return
        }
        undoStack.removeLast()
        applyUndoSnapshot(previous)
        hasPushedUndoInEraseGesture = false
        didEraseMutateDocument = false
    }

    private func performUndo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(makeCurrentUndoSnapshot())
        trimUndoHistory(&redoStack) { $0.estimatedBytes }
        lassoCommittedShapeOverrides.removeAll()
        committedStickerOverrides.removeAll()
        committedTextBoxOverrides.removeAll()
        committedWhiteboardPDFOverrides.removeAll()
        liveStickerTransform = nil
        liveWhiteboardPDFRect = nil
        directDraggedStickerID = nil
        directStickerDragDelta = .zero
        applyUndoSnapshot(previous)
        showToast("Undo")
    }

    private func performRedo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(makeCurrentUndoSnapshot())
        trimUndoHistory(&undoStack) { $0.estimatedBytes }
        lassoCommittedShapeOverrides.removeAll()
        committedStickerOverrides.removeAll()
        committedTextBoxOverrides.removeAll()
        committedWhiteboardPDFOverrides.removeAll()
        liveStickerTransform = nil
        liveWhiteboardPDFRect = nil
        directDraggedStickerID = nil
        directStickerDragDelta = .zero
        applyUndoSnapshot(next)
        showToast("Redo")
    }

    private func togglePencilEraser() {
        if activeTool == .eraser {
            activeTool = previousInkTool
            showToast("Switched to \(previousInkTool.rawValue.capitalized)")
        } else {
            activeTool = .eraser
            showToast("Eraser")
        }
    }

    private func applyZoomPreset(_ z: CGFloat) {
        let clampedZ = max(0.10, min(10.0, z))
        let screenAnchor = CGPoint(
            x: max(120, containerSize.width) * 0.5,
            y: max(120, containerSize.height) * 0.45
        )
        let canvasFocus = viewport.viewToCanvas(screenAnchor)
        var next = CanvasViewportTransform(
            offset: CGPoint(
                x: screenAnchor.x - CGFloat(canvasFocus.x) * clampedZ,
                y: screenAnchor.y - CGFloat(canvasFocus.y) * clampedZ
            ),
            zoom: clampedZ
        )
        if document.layoutMode != .whiteboard {
            next = clampedViewport(next, containerWidth: containerSize.width)
        }
        userHasManuallyNavigated = true
        viewport = next
    }

    private func jumpToWhiteboardOrigin() {
        userHasManuallyNavigated = true
        withAnimation(.easeOut(duration: 0.25)) {
            if let first = document.strokes.first {
                let targetX = CGFloat(first.bounds.minX) * viewport.zoom
                let targetY = CGFloat(first.bounds.minY) * viewport.zoom
                viewport.offset = CGPoint(x: 60 - targetX, y: 84 - targetY)
            } else {
                viewport.offset = CGPoint(x: 0, y: 0)
            }
        }
        showToast("Returned to Origin")
    }

    private func clampedViewport(_ vp: CanvasViewportTransform, containerWidth: CGFloat) -> CanvasViewportTransform {
        guard document.layoutMode != .whiteboard, containerWidth > 60 else { return vp }
        let baseW = CGFloat(document.pages.first?.width ?? document.paperSize.pointSize.width)
        let scaledW = max(100, baseW) * vp.zoom
        var out = vp
        if scaledW <= containerWidth - 12.0 {
            out.offset.x = (containerWidth - scaledW) * 0.5
        } else {
            let minX = containerWidth - scaledW - 24.0
            let maxX: CGFloat = 24.0
            out.offset.x = min(max(out.offset.x, minX), maxX)
        }
        return out
    }

    private func centeredOffsetX(for containerWidth: CGFloat, zoom: CGFloat? = nil) -> CGFloat {
        let z = zoom ?? viewport.zoom
        if document.layoutMode == .whiteboard {
            if let firstStroke = document.strokes.first {
                let minX = document.strokes.prefix(200).map(\.bounds.minX).min() ?? firstStroke.bounds.minX
                return max(-CGFloat(minX) * z + 40, (containerWidth - 800 * z) * 0.5)
            }
            return 0
        }
        let pageW = CGFloat(document.pages.first?.width ?? 612.0) * z
        return (containerWidth - pageW) * 0.5
    }

    private func centerDocumentInViewport(size: CGSize) {
        guard size.width > 120, size.height > 120 else { return }
        if document.layoutMode == .whiteboard {
            if let first = document.strokes.first {
                let targetX = CGFloat(first.bounds.minX) * viewport.zoom
                let targetY = CGFloat(first.bounds.minY) * viewport.zoom
                viewport.offset = CGPoint(x: 60 - targetX, y: 84 - targetY)
            } else {
                viewport.offset = CGPoint(x: 0, y: 0)
            }
            return
        }
        let baseW = CGFloat(document.pages.first?.width ?? 612.0)
        if !userHasManuallyNavigated && size.width < baseW + 44 {
            viewport.zoom = max(0.55, (size.width - 40.0) / baseW)
        }
        let cx = centeredOffsetX(for: size.width, zoom: viewport.zoom)
        viewport = clampedViewport(CanvasViewportTransform(offset: CGPoint(x: cx, y: 76), zoom: viewport.zoom), containerWidth: size.width)
    }

    /// Returns exact paper sheet bounds for non-whiteboard documents (`nil` for whiteboard or outside paper).
    private func pageBounds(at canvasPoint: Vec2) -> RectD? {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else { return nil }
        var cumulativeY = 0.0
        for page in document.pages {
            let rect = RectD(x: 0, y: cumulativeY, width: page.width, height: page.height)
            if rect.contains(canvasPoint) {
                return rect
            }
            cumulativeY += page.height + 16.0
        }
        return nil
    }

    /// Automatically appends a fresh page when writing/inserting onto the last page of a paged note.
    private func appendPageIfTouchedLastPage(pageIndex: Int) {
        guard document.layoutMode != .whiteboard,
              !document.pages.isEmpty,
              pageIndex >= document.pages.count - 1 else { return }
        let last = document.pages[document.pages.count - 1]
        let sz = document.paperSize.pointSize
        document.pages.append(
            VeritasPage(
                index: document.pages.count,
                width: last.width > 0 ? last.width : sz.width,
                height: last.height > 0 ? last.height : sz.height
            )
        )
    }

    private func handleTapTextCanvas(at canvasPt: Vec2) {
        selectedShapeID = nil
        if let hitBox = document.textBoxes.last(where: { $0.rect.insetBy(dx: -8, dy: -8).contains(canvasPt) }) {
            if !document.audioTracks.isEmpty, let offsetSec = hitBox.audioOffsetSeconds,
               selectedTextBoxID != hitBox.id && editingTextBoxID != hitBox.id {
                playFirstAudioTrack(seekTo: offsetSec)
            }
            if selectedTextBoxID == hitBox.id || editingTextBoxID == hitBox.id {
                selectedTextBoxID = hitBox.id
                editingTextBoxID = hitBox.id
            } else {
                selectedTextBoxID = hitBox.id
                editingTextBoxID = nil
            }
            return
        }
        if editingTextBoxID != nil {
            editingTextBoxID = nil
            selectedTextBoxID = nil
            onSaveDocument(document)
            return
        }
        if selectedTextBoxID != nil {
            selectedTextBoxID = nil
            return
        }
        let sheet = pageBounds(at: canvasPt)
        let targetPage = pageIndex(at: canvasPt)
        let ownerSticker = owningPaperSticker(for: canvasPt, pageIndex: targetPage)
        if document.layoutMode != .whiteboard && sheet == nil && ownerSticker == nil {
            return
        }
        let leftMargin = document.narrowMargins ? 24.0 : 48.0
        let rightMargin = document.narrowMargins ? 24.0 : 42.0
        let startX: Double
        let flowWidth: Double
        let startY: Double
        let resolvedTextColor: ColorRGBA
        let resolvedZOrder: Double
        if let ownerSticker {
            startX = max(ownerSticker.rect.x + 12.0, min(canvasPt.x, ownerSticker.rect.maxX - 80.0))
            flowWidth = max(72.0, ownerSticker.rect.maxX - startX - 10.0)
            startY = max(ownerSticker.rect.y + 8.0, min(canvasPt.y - 12.0, ownerSticker.rect.maxY - 30.0))
            resolvedTextColor = .black
            resolvedZOrder = max(10.0, ownerSticker.zOrder + 0.5)
        } else if document.layoutMode == .whiteboard {
            // Infinite canvas: fixed wide readable column unaffected by current screen zoom
            startX = canvasPt.x
            flowWidth = 720.0
            startY = max(24.0, canvasPt.y - 12.0)
            resolvedTextColor = contrastingTextColorForStorage(atPageIndex: targetPage)
            resolvedZOrder = 10.0
        } else {
            let pageWidth = sheet?.width ?? (document.pages.indices.contains(targetPage) ? document.pages[targetPage].width : 612.0)
            startX = max(leftMargin, min(canvasPt.x, pageWidth - 160.0))
            flowWidth = max(120.0, pageWidth - startX - rightMargin)
            startY = max(24.0, canvasPt.y - 12.0)
            resolvedTextColor = contrastingTextColorForStorage(atPageIndex: targetPage)
            resolvedZOrder = 10.0
        }

        let newBox = NoteTextBox(
            rect: RectD(x: startX, y: startY, width: flowWidth, height: 42.0),
            text: "",
            fontFamily: document.defaultFontFamily,
            fontSize: document.defaultFontSize,
            color: resolvedTextColor,
            isRTL: false,
            narrowMargins: document.narrowMargins,
            isDocumentFlow: true,
            pageIndex: targetPage,
            audioOffsetSeconds: audioManager.isRecording ? audioManager.currentTimeSeconds : nil,
            zOrder: resolvedZOrder,
            parentStickerID: ownerSticker?.id
        )
        pushUndoSnapshot()
        hideNewNoteQuickBar = true
        document.textBoxes.append(newBox)
        appendPageIfTouchedLastPage(pageIndex: targetPage)
        selectedTextBoxID = newBox.id
        editingTextBoxID = newBox.id
    }

    private func pageIndex(at canvasPoint: Vec2) -> Int {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else { return 0 }
        var cumulativeY = 0.0
        for (idx, page) in document.pages.enumerated() {
            let nextY = cumulativeY + page.height + 16.0
            if canvasPoint.y < nextY || idx == document.pages.count - 1 {
                return idx
            }
            cumulativeY = nextY
        }
        return 0
    }

    private func pageBoundsRect(forPageIndex idx: Int) -> RectD {
        guard !document.pages.isEmpty else { return RectD(x: 0, y: 0, width: 612, height: 792) }
        let safeIdx = max(0, min(idx, document.pages.count - 1))
        var cumulativeY = 0.0
        for i in 0..<safeIdx {
            cumulativeY += document.pages[i].height + 16.0
        }
        let page = document.pages[safeIdx]
        return RectD(x: 0, y: cumulativeY, width: page.width, height: page.height)
    }

    /// Constrains a live lasso drag offset in Pages mode: keeps X inside the
    /// page width margins while letting Y travel freely across pages so users
    /// can drag selections between pages. Infinite Canvas is unbounded.
    private func clampedLassoDragTranslation(_ translation: Vec2) -> Vec2 {
        guard document.layoutMode != .whiteboard,
              !document.pages.isEmpty,
              lassoSelectionRect.width > 0,
              lassoSelectionRect.height > 0 else { return translation }
        let base = lassoSelectionRect
        let pIdx = pageIndex(at: Vec2(base.midX, base.midY))
        let bounds = pageBoundsRect(forPageIndex: pIdx)
        let firstBounds = pageBoundsRect(forPageIndex: 0)
        let lastBounds = pageBoundsRect(forPageIndex: document.pages.count - 1)
        let margin = 8.0
        var d = translation
        if base.width <= bounds.width - margin * 2.0 {
            let minDX = (bounds.x + margin) - base.x
            let maxDX = (bounds.maxX - margin) - base.maxX
            d.x = min(max(d.x, minDX), maxDX)
        }
        let minDY = (firstBounds.y + margin) - base.y
        let maxDY = (lastBounds.maxY - margin) - base.maxY
        if minDY <= maxDY {
            d.y = min(max(d.y, minDY), maxDY)
        }
        return d
    }

    /// Snaps a dropped lasso translation onto the target page nearest the
    /// selection's center so elements never land in the 16pt inter-page gap.
    private func clampedLassoDropTranslation(_ translation: Vec2) -> Vec2 {
        guard document.layoutMode != .whiteboard,
              !document.pages.isEmpty,
              lassoSelectionRect.width > 0,
              lassoSelectionRect.height > 0 else { return translation }
        var d = clampedLassoDragTranslation(translation)
        let base = lassoSelectionRect
        let targetPage = pageIndex(at: Vec2(base.midX + d.x, base.midY + d.y))
        let bounds = pageBoundsRect(forPageIndex: targetPage)
        let margin = 8.0
        if base.width <= bounds.width - margin * 2.0 {
            let minDX = (bounds.x + margin) - base.x
            let maxDX = (bounds.maxX - margin) - base.maxX
            d.x = min(max(d.x, minDX), maxDX)
        }
        if base.height <= bounds.height - margin * 2.0 {
            let minDY = (bounds.y + margin) - base.y
            let maxDY = (bounds.maxY - margin) - base.maxY
            d.y = min(max(d.y, minDY), maxDY)
        }
        return d
    }

    /// Live cross-page drag clamp (Pages mode): clamps X within page left/right
    /// margins while letting Y travel freely between pages until drop.
    private func clampedLiveCrossPageRect(_ rect: RectD, margin: Double = 8.0) -> RectD {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else { return rect }
        let pIdx = pageIndex(at: Vec2(rect.midX, rect.midY))
        let bounds = pageBoundsRect(forPageIndex: pIdx)
        let firstBounds = pageBoundsRect(forPageIndex: 0)
        let lastBounds = pageBoundsRect(forPageIndex: document.pages.count - 1)
        let minX = bounds.x + margin
        let maxX = max(minX, bounds.maxX - margin - rect.width)
        let minY = firstBounds.y + margin
        let maxY = max(minY, lastBounds.maxY - margin - rect.height)
        return RectD(
            x: min(max(minX, rect.x), maxX),
            y: min(max(minY, rect.y), maxY),
            width: rect.width,
            height: rect.height
        )
    }

    private func clampedEmbedRect(
        _ rect: RectD,
        preferredPageIndex: Int? = nil,
        margin: Double = 8.0
    ) -> (rect: RectD, pageIndex: Int) {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else {
            return (rect, 0)
        }
        let pIdx: Int
        if let preferredPageIndex, document.pages.indices.contains(preferredPageIndex) {
            pIdx = preferredPageIndex
        } else {
            pIdx = pageIndex(at: Vec2(rect.midX, rect.midY))
        }
        let bounds = pageBoundsRect(forPageIndex: pIdx)
        let maxW = max(36.0, bounds.width - margin * 2.0)
        let maxH = max(36.0, bounds.height - margin * 2.0)
        var w = min(rect.width, maxW)
        var h = min(rect.height, maxH)
        if rect.width > maxW || rect.height > maxH {
            let aspect = rect.height / max(rect.width, 1.0)
            if w * aspect <= maxH {
                h = max(36.0, w * aspect)
            } else {
                w = max(36.0, h / max(aspect, 0.01))
            }
        }
        let minX = bounds.x + margin
        let maxX = max(minX, bounds.maxX - margin - w)
        let minY = bounds.y + margin
        let maxY = max(minY, bounds.maxY - margin - h)
        let cx = min(max(minX, rect.x), maxX)
        let cy = min(max(minY, rect.y), maxY)
        return (RectD(x: cx, y: cy, width: w, height: h), pIdx)
    }

    private func clampedEmbedResizeRect(
        _ rect: RectD,
        pageIndex pIdx: Int,
        minWidth: Double = 28.0,
        minHeight: Double = 28.0,
        margin: Double = 8.0
    ) -> RectD {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else { return rect }
        let bounds = pageBoundsRect(forPageIndex: pIdx)
        let left = max(bounds.x + margin, rect.x)
        let top = max(bounds.y + margin, rect.y)
        let right = min(bounds.maxX - margin, rect.maxX)
        let bottom = min(bounds.maxY - margin, rect.maxY)
        let clampedW = max(minWidth, right - left)
        let clampedH = max(minHeight, bottom - top)
        let finalX = min(left, max(bounds.x + margin, bounds.maxX - margin - clampedW))
        let finalY = min(top, max(bounds.y + margin, bounds.maxY - margin - clampedH))
        return RectD(x: finalX, y: finalY, width: clampedW, height: clampedH)
    }

    private func startPagesViewMode(_ mode: PagesViewMode) {
        guard mode != .editing, isPagedCanvas, !document.pages.isEmpty else { return }
        document.sanitizeCanvasElements()
        spatialIndex.rebuild(from: document.strokes)
        // Always resume from the page the user is currently viewing.
        pagesReaderAnnotating = false
        withAnimation(.easeInOut(duration: 0.2)) {
            pagesViewMode = mode
        }
    }

    private func exitPagesViewMode() {
        pagesReaderAnnotating = false
        withAnimation(.easeInOut(duration: 0.2)) {
            pagesViewMode = .editing
        }
        // Reader navigation is authoritative: land the canvas on the last page
        // that was on screen instead of snapping back to the old viewport.
        jumpToPage(index: currentPageIndex)
    }

    private func jumpToPage(index: Int, animated: Bool = true) {
        guard index >= 0, index < document.pages.count else { return }
        currentPageIndex = index
        var yOffset = 0.0
        for i in 0..<index {
            yOffset += document.pages[i].height + 16.0
        }
        let cx = centeredOffsetX(for: containerSize.width)
        let target = CGPoint(x: cx, y: 76 - CGFloat(yOffset) * viewport.zoom)
        if animated {
            withAnimation(.easeOut(duration: 0.22)) {
                viewport.offset = target
            }
        } else {
            viewport.offset = target
        }
    }

    private func scheduleOCRAndSave(pageIndex: Int) {
        onSaveDocument(document)
        ocrIndexer.scheduleIncrementalIndex(document: document, pageIndex: pageIndex)
    }

    // MARK: - Erase Shapes/Tapes & Clear All Tapes

    private func eraseShapesAndTapes(from a: Vec2, to b: Vec2, radius: Double, mode: EraserMode) {
        var didTouch = false
        let mutated = CanvasShapeEraserHelper.eraseShapesAndTapes(
            in: &document,
            from: a,
            to: b,
            radius: radius,
            mode: mode,
            activeMasks: &activePartialEraseMaskIndexByShape,
            beforeFirstMutation: {
                if !hasPushedUndoInEraseGesture {
                    pushUndoSnapshot()
                    hasPushedUndoInEraseGesture = true
                }
                didTouch = true
            }
        )
        if mutated || didTouch {
            if let selID = selectedShapeID, !document.shapes.contains(where: { $0.id == selID }) {
                selectedShapeID = nil
                editingShapeLabelID = nil
            }
            didEraseMutateDocument = true
        }
    }

    private func clearAllTapes() {
        guard !document.tapes.isEmpty else {
            showToast("No tapes to remove")
            return
        }
        pushUndoSnapshot()
        let count = document.tapes.count
        document.tapes.removeAll()
        document.modifiedAt = Date()
        onSaveDocument(document)
        showToast("Removed all \(count) tape\(count == 1 ? "" : "s")")
    }

    /// Tight actual text bounding box (avoids falsely selecting invisible trailing blank margins of flow textboxes).
    private func effectiveTextHitRect(for box: NoteTextBox) -> RectD {
        let lines = box.text.components(separatedBy: .newlines)
        let longestChars = max(4, lines.map(\.count).max() ?? 4)
        let approxWidth = min(box.rect.width, max(54.0, Double(longestChars) * box.fontSize * 0.56 + 16.0))
        return RectD(x: box.rect.x, y: box.rect.y, width: approxWidth, height: max(24.0, box.rect.height))
    }

    // MARK: - Lasso Completion, Move, Recolor, Duplicate, Cut/Copy/Paste, Mirror, Rotate, Convert

    // MARK: - Finger-Only Hit Selection, Release Anti-Flicker & Tape Bounds Helpers

    private func handleFingerSingleTapOnCanvas(at canvasPt: Vec2) {
        pdfWordSelection = nil
        pdfWordExpandedToLine = false
        if editingShapeLabelID != nil || editingTextBoxID != nil {
            editingShapeLabelID = nil
            editingTextBoxID = nil
            pendingTextBoxWordSelect = nil
            onSaveDocument(document)
        }

        // In "Align to Key Object" mode with multiple objects selected, tapping
        // any selected element locks it as the Key Object instead of clearing lasso.
        let activeSel = currentLassoSelectionSets
        if isKeyObjectAlignmentMode, activeSel.count >= 2 {
            let tol = 14.0 / max(Double(viewport.zoom), 0.25)
            if let hitKeyID = CanvasSelectionTransforms.hitTestSelectedElement(at: canvasPt, in: document, selection: activeSel, tolerance: tol) {
                alignmentKeyObjectID = hitKeyID
                pendingPasteCanvasPoint = nil
                showToast("Key Object locked — choose an Align option")
                return
            }
        }

        // Priority: Images -> TextBoxes -> Shapes (outline/label/filled) -> Stickers -> Media Embeds
        if let hitImg = document.images.last(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(canvasPt) }) {
            pendingPasteCanvasPoint = nil
            if let gid = hitImg.groupID {
                selectGroupAsLasso(gid)
                return
            }
            clearLassoSelection()
            selectedShapeID = nil
            selectedTextBoxID = nil
            selectedStickerID = nil
            selectedMediaEmbedID = nil
            selectedWhiteboardPDFPageID = nil
            selectedImageID = hitImg.id
            return
        }

        if let hitBox = document.textBoxes.last(where: { effectiveTextHitRect(for: $0).insetBy(dx: -6, dy: -6).contains(canvasPt) }) {
            if !document.audioTracks.isEmpty, let ts = hitBox.audioOffsetSeconds {
                playFirstAudioTrack(seekTo: ts)
                return
            }
            pendingPasteCanvasPoint = nil
            if let gid = hitBox.groupID {
                selectGroupAsLasso(gid)
                return
            }
            clearLassoSelection()
            selectedShapeID = nil
            selectedImageID = nil
            selectedStickerID = nil
            selectedMediaEmbedID = nil
            selectedWhiteboardPDFPageID = nil
            selectedTextBoxID = hitBox.id
            return
        }

        if let hitShapeID = hitTestShape(at: canvasPt) {
            pendingPasteCanvasPoint = nil
            if let gid = document.shapes.first(where: { $0.id == hitShapeID })?.groupID {
                selectGroupAsLasso(gid)
                return
            }
            clearLassoSelection()
            selectedTextBoxID = nil
            selectedImageID = nil
            selectedStickerID = nil
            selectedMediaEmbedID = nil
            selectedWhiteboardPDFPageID = nil
            selectedShapeID = hitShapeID
            return
        }

        if let hitSticker = document.stickers.last(where: { $0.rect.insetBy(dx: -6, dy: -6).contains(canvasPt) }) {
            pendingPasteCanvasPoint = nil
            if let gid = hitSticker.groupID {
                selectGroupAsLasso(gid)
                return
            }
            clearLassoSelection()
            selectedShapeID = nil
            selectedTextBoxID = nil
            selectedImageID = nil
            selectedMediaEmbedID = nil
            selectedWhiteboardPDFPageID = nil
            selectedStickerID = hitSticker.id
            return
        }

        if let hitMedia = document.mediaEmbeds.last(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(canvasPt) }) {
            pendingPasteCanvasPoint = nil
            if let gid = hitMedia.groupID {
                selectGroupAsLasso(gid)
                return
            }
            clearLassoSelection()
            selectedShapeID = nil
            selectedTextBoxID = nil
            selectedImageID = nil
            selectedStickerID = nil
            selectedWhiteboardPDFPageID = nil
            selectedMediaEmbedID = hitMedia.id
            return
        }

        if handlePDFAnnotationTapIfNeeded(at: canvasPt) {
            pendingPasteCanvasPoint = nil
            return
        }

        if document.layoutMode == .whiteboard,
           let hitPDF = document.pages.last(where: { page in
               guard page.pdfAssetFilename != nil else { return false }
               let pad = 12.0 / max(Double(viewport.zoom), 0.25)
               return whiteboardPDFRect(for: page).insetBy(dx: -pad, dy: -pad).contains(canvasPt)
           }) {
            if selectedWhiteboardPDFPageID != hitPDF.id {
                pendingPasteCanvasPoint = nil
                if let gid = hitPDF.groupID {
                    selectGroupAsLasso(gid)
                    return
                }
                clearLassoSelection()
                selectedShapeID = nil
                selectedTextBoxID = nil
                selectedImageID = nil
                selectedStickerID = nil
                selectedMediaEmbedID = nil
                selectedWhiteboardPDFPageID = hitPDF.id
                return
            }
        }

        // Blank canvas tap: deselect everything, and ONLY toggle Paste pill when nothing was selected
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
        longPressCanvasMenuPoint = nil
        liveWhiteboardPDFRect = nil
        liveShapeTransform = nil
        liveArrowTransform = nil
        clearLassoSelection()

        // Single tap only clears: the Paste pill is long-press-only (the
        // long-press action bar offers Paste when the clipboard has content).
        pendingPasteCanvasPoint = nil
    }

    private func handleFingerDoubleTapOnCanvas(at canvasPt: Vec2) {
        longPressCanvasMenuPoint = nil
        pendingPasteCanvasPoint = nil

        // 1. Text Box word selection on double-tap
        if let hitBox = document.textBoxes.last(where: { effectiveTextHitRect(for: $0).insetBy(dx: -6, dy: -6).contains(canvasPt) }) {
            clearLassoSelection()
            pdfWordSelection = nil
            selectedShapeID = nil
            selectedImageID = nil
            selectedStickerID = nil
            selectedMediaEmbedID = nil
            selectedWhiteboardPDFPageID = nil
            let localPt = CGPoint(
                x: max(0.0, min(CGFloat(hitBox.rect.width), CGFloat(canvasPt.x - hitBox.rect.x))),
                y: max(0.0, min(CGFloat(hitBox.rect.height), CGFloat(canvasPt.y - hitBox.rect.y)))
            )
            pendingTextBoxWordSelect = (hitBox.id, RichTextWordSelectionTrigger(localPoint: localPt))
            selectedTextBoxID = hitBox.id
            editingTextBoxID = hitBox.id
            return
        }

        // Skip PDF lookup if double-tapping higher-priority objects
        if document.images.contains(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(canvasPt) }) ||
           document.stickers.contains(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(canvasPt) }) ||
           document.mediaEmbeds.contains(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(canvasPt) }) {
            return
        }

        // 2. PDF word selection on double-tap
        if let match = PDFAndExportManager.selectPDFWord(in: document, assetDirectory: assetDirectory, at: canvasPt) {
            clearLassoSelection()
            selectedShapeID = nil
            selectedTextBoxID = nil
            editingTextBoxID = nil
            selectedImageID = nil
            selectedStickerID = nil
            selectedMediaEmbedID = nil
            selectedWhiteboardPDFPageID = nil
            pdfWordExpandedToLine = false
            pdfWordSelection = match
        }
    }

    @ViewBuilder
    private func pdfWordHighlightOverlay(
        selection: PDFAndExportManager.PDFWordSelectionMatch,
        expandedToLine: Bool
    ) -> some View {
        let activeRect = expandedToLine ? (selection.lineCanvasRect ?? selection.canvasRect) : selection.canvasRect
        let tl = viewport.canvasToView(Vec2(activeRect.x, activeRect.y))
        let w = max(14.0, CGFloat(activeRect.width) * viewport.zoom)
        let h = max(12.0, CGFloat(activeRect.height) * viewport.zoom)
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(palette.accentBlue.opacity(0.24))
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(palette.accentBlue, lineWidth: 1.8)
            )
            .frame(width: w + 4, height: h + 4)
            .position(x: tl.x + w * 0.5, y: tl.y + h * 0.5)
    }

    private func pdfWordSelectionActionPill(selection: PDFAndExportManager.PDFWordSelectionMatch) -> some View {
        let activeText = (pdfWordExpandedToLine ? (selection.lineText ?? selection.text) : selection.text)
        let activeRect = (pdfWordExpandedToLine ? (selection.lineCanvasRect ?? selection.canvasRect) : selection.canvasRect)
        return HStack(spacing: 10) {
            Text(activeText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
                .frame(maxWidth: 140)

            Button {
                UIPasteboard.general.string = activeText
                showToast("Copied text")
                pdfWordSelection = nil
            } label: {
                Label("Copy", systemImage: "doc.on.doc")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.plain)

            if selection.lineText != nil {
                Button {
                    pdfWordExpandedToLine.toggle()
                } label: {
                    Text(pdfWordExpandedToLine ? "Word" : "Line")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.accentBlue)
                }
                .buttonStyle(.plain)
            }

            Menu {
                if secondaryDocument != nil {
                    Button {
                        pullExcerptFromPrimaryToSplit(
                            kind: .extractedText,
                            explicitRect: activeRect,
                            explicitPageIndex: selection.pageIndex,
                            explicitText: activeText
                        )
                        pdfWordSelection = nil
                    } label: {
                        Label("Send Excerpt to Split →", systemImage: "text.quote")
                    }
                    Divider()
                }
                if document.layoutMode != .whiteboard && document.pages.count > 1 {
                    Button {
                        openSendExcerptToPageSheetFromPrimary(
                            kind: .extractedText,
                            explicitRect: activeRect,
                            explicitPageIndex: selection.pageIndex,
                            explicitText: activeText
                        )
                        pdfWordSelection = nil
                    } label: {
                        Label("Send Excerpt to Page…", systemImage: "doc.on.doc")
                    }
                }
                Button {
                    copyExcerptToClipboardFromPrimary(
                        kind: .extractedText,
                        explicitRect: activeRect,
                        explicitPageIndex: selection.pageIndex,
                        explicitText: activeText
                    )
                    pdfWordSelection = nil
                } label: {
                    Label("Copy Linked Excerpt", systemImage: "doc.on.clipboard")
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "arrow.up.right.doc.on.clipboard")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Excerpt")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(palette.accentBadgeForeground)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(palette.accentBadgeBackground, in: Capsule())
            }

            Button {
                pdfWordSelection = nil
                pdfWordExpandedToLine = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(palette.secondaryText)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(radius: 8)
        .padding(.bottom, 6)
    }

    /// Hit-tests all shape kinds (including circles, ovals, polygons, stars, connectors, and curved/straight arrows) in reverse z-order.
    private func hitTestShape(at pt: Vec2) -> UUID? {
        CanvasShapeEraserHelper.hitTestShape(in: document, at: pt, zoom: viewport.zoom)
    }

    /// Keeps a shape frame inside the paper in paged layouts. Content may never
    /// hang off the page into the empty area, so oversized frames are scaled to
    /// fit and the position is clamped to the page bounds. The infinite
    /// whiteboard has no page boundary and is exempt.
    private func clampedShapeRect(_ r: RectD, within bounds: RectD) -> RectD {
        var rect = r
        let maxW = max(bounds.width, 12.0)
        let maxH = max(bounds.height, 12.0)
        if rect.width > maxW || rect.height > maxH {
            let scale = min(maxW / max(rect.width, 1.0), maxH / max(rect.height, 1.0))
            rect.width *= scale
            rect.height *= scale
        }
        rect.x = max(bounds.x, min(rect.x, bounds.maxX - rect.width))
        rect.y = max(bounds.y, min(rect.y, bounds.maxY - rect.height))
        return rect
    }

    private func clampedShapePoint(_ p: Vec2, within bounds: RectD) -> Vec2 {
        Vec2(
            max(bounds.x, min(p.x, bounds.maxX)),
            max(bounds.y, min(p.y, bounds.maxY))
        )
    }

    private func commitDirectShapeTransform(shapeID: UUID) {
        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
        // A Shift-locked resize/rotation just committed: mark it so the
        // modifier fingers' lift can't fire a two-finger-tap Undo over it.
        if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(graceSeconds: 0.3) {
            VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
        }
        if let fin = liveShapeTransform, fin.id == shapeID,
           let idx = document.shapes.firstIndex(where: { $0.id == shapeID }) {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                let oldRect = document.shapes[idx].rect
                let oldRot = document.shapes[idx].rotation
                var targetRect = fin.rect
                if document.layoutMode != .whiteboard {
                    let targetPage = pageIndex(at: Vec2(fin.rect.midX, fin.rect.midY))
                    let bounds = pageBoundsRect(forPageIndex: targetPage)
                    targetRect = clampedShapeRect(fin.rect, within: bounds)
                    document.shapes[idx].pageIndex = targetPage
                }
                if !document.shapes[idx].erasedPaths.isEmpty {
                    document.shapes[idx].erasedPaths = PaperCanvasUnderlayView.transformErasedPaths(
                        document.shapes[idx].erasedPaths,
                        fromRect: oldRect,
                        fromRotation: oldRot,
                        toRect: targetRect,
                        toRotation: fin.rotation
                    )
                }
                document.shapes[idx].rect = targetRect
                document.shapes[idx].rotation = fin.rotation
                StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                    &document.shapes[idx],
                    in: document.stickers,
                    layoutMode: document.layoutMode
                )
                document.modifiedAt = Date()
            }
            onSaveDocument(document)
        }
        shapeDragStartRect = nil
        shapeDragStartVertices = nil
        shapeRotateStartAngle = nil
        DispatchQueue.main.async {
            if shapeDragStartRect == nil && shapeRotateStartAngle == nil && liveShapeTransform?.id == shapeID {
                liveShapeTransform = nil
            }
        }
    }

    private func commitDirectArrowTransform(shapeID: UUID) {
        if let fin = liveArrowTransform, fin.id == shapeID,
           let idx = document.shapes.firstIndex(where: { $0.id == shapeID }) {
            var tx = Transaction()
            tx.disablesAnimations = true
            withTransaction(tx) {
                let oldStart = document.shapes[idx].lineStart ?? Vec2(document.shapes[idx].rect.x, document.shapes[idx].rect.y)
                let oldEnd = document.shapes[idx].lineEnd ?? Vec2(document.shapes[idx].rect.maxX, document.shapes[idx].rect.maxY)
                let delta = fin.start - oldStart
                if !document.shapes[idx].erasedPaths.isEmpty && (fin.end - oldEnd).distance(to: delta) < 1e-3 {
                    for eIdx in document.shapes[idx].erasedPaths.indices {
                        document.shapes[idx].erasedPaths[eIdx].points = document.shapes[idx].erasedPaths[eIdx].points.map { $0 + delta }
                    }
                }
                var newStart = fin.start
                var newEnd = fin.end
                var newControl: Vec2? = fin.control
                if document.layoutMode != .whiteboard {
                    let bounds = pageBoundsRect(forPageIndex: document.shapes[idx].pageIndex)
                    newStart = clampedShapePoint(fin.start, within: bounds)
                    newEnd = clampedShapePoint(fin.end, within: bounds)
                    newControl = fin.control.map { clampedShapePoint($0, within: bounds) }
                }
                document.shapes[idx].lineStart = newStart
                document.shapes[idx].lineEnd = newEnd
                document.shapes[idx].controlPoint = newControl
                document.shapes[idx].rect = arrowBoundingRect(start: newStart, end: newEnd, control: newControl)
                StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                    &document.shapes[idx],
                    in: document.stickers,
                    layoutMode: document.layoutMode
                )
                document.modifiedAt = Date()
            }
            onSaveDocument(document)
        }
        arrowDragStart = nil
        DispatchQueue.main.async {
            if arrowDragStart == nil && liveArrowTransform?.id == shapeID {
                liveArrowTransform = nil
            }
        }
    }

    private func tapeBoundingRect(_ tape: TapeStrip) -> RectD {
        CanvasShapeEraserHelper.tapeBoundingRect(tape)
    }

    private func tapeIntersectsPolygon(_ tape: TapeStrip, polygon: [Vec2]) -> Bool {
        CanvasShapeEraserHelper.tapeIntersectsPolygon(tape, polygon: polygon, spatialIndex: spatialIndex)
    }

    private func mindMapBoundingRect(_ map: VeritasMindMapObject) -> RectD {
        guard !map.nodes.isEmpty else { return .zero }
        var rects = map.nodes.map { RectD(x: $0.position.x - 62, y: $0.position.y - 22, width: 124, height: 44) }
        var u = rects.removeFirst()
        for r in rects { u = u.union(r) }
        return u
    }

    private func pinBoundingRect(_ pin: VeritasPinObject) -> RectD {
        RectD(x: pin.position.x - 20, y: pin.position.y - 20, width: 40, height: 40)
    }

    private func handleLassoCompleted(polygon: [Vec2], strokeIDs: [UUID]) {
        selectedShapeID = nil
        selectedTextBoxID = nil
        editingTextBoxID = nil
        let newShapeIDs = document.shapes.filter { !$0.isLocked && spatialIndex.rectIntersectsPolygon($0.rect, polygon: polygon) }.map(\.id)
        let newBoxIDs = document.textBoxes.filter { !$0.isLocked && spatialIndex.rectIntersectsPolygon(effectiveTextHitRect(for: $0), polygon: polygon) }.map(\.id)
        let newImageIDs = document.images.filter { spatialIndex.rectIntersectsPolygon($0.rect, polygon: polygon) }.map(\.id)
        let newStickerIDs = document.stickers.filter { !$0.isLocked && spatialIndex.rectIntersectsPolygon($0.rect, polygon: polygon) }.map(\.id)
        let paperStickerIDs = Set(newStickerIDs.filter { sid in
            document.stickers.first(where: { $0.id == sid }).map { isPaperCanvasSticker($0) } ?? false
        })
        let mergedStrokeIDs: [UUID] = paperStickerIDs.isEmpty
            ? strokeIDs
            : Array(Set(strokeIDs).union(attachedStrokeIDs(for: paperStickerIDs)))
        let mergedShapeIDs: [UUID] = paperStickerIDs.isEmpty
            ? newShapeIDs
            : Array(Set(newShapeIDs).union(attachedShapeIDs(for: paperStickerIDs)))
        let mergedBoxIDs: [UUID] = paperStickerIDs.isEmpty
            ? newBoxIDs
            : Array(Set(newBoxIDs).union(attachedTextBoxIDs(for: paperStickerIDs)))
        let newMediaIDs = document.mediaEmbeds.filter { !$0.isLocked && spatialIndex.rectIntersectsPolygon($0.rect, polygon: polygon) }.map(\.id)
        let newTapeIDs = document.tapes.filter { tapeIntersectsPolygon($0, polygon: polygon) }.map(\.id)
        let newMindMapIDs = document.mindMaps.filter { map in
            guard !map.isLocked else { return false }
            return map.nodes.contains { node in
                let nodeRect = RectD(x: node.position.x - 62, y: node.position.y - 22, width: 124, height: 44)
                return spatialIndex.rectIntersectsPolygon(nodeRect, polygon: polygon)
            }
        }.map(\.id)
        let newPinIDs = document.pins.filter { pin in
            spatialIndex.rectIntersectsPolygon(pinBoundingRect(pin), polygon: polygon)
        }.map(\.id)
        let newTableIDs = document.tables.filter { table in
            !table.isLocked && spatialIndex.rectIntersectsPolygon(table.rect, polygon: polygon)
        }.map(\.id)
        let polyBounds = RectD.bounding(points: polygon)
        let newPDFIDs: [UUID] = document.layoutMode == .whiteboard
            ? document.pages.filter { page in
                guard page.pdfAssetFilename != nil else { return false }
                let r = whiteboardPDFRect(for: page)
                let band = 28.0
                let edges = [
                    RectD(x: r.minX - band * 0.5, y: r.minY - band * 0.5, width: r.width + band, height: band),
                    RectD(x: r.minX - band * 0.5, y: r.maxY - band * 0.5, width: r.width + band, height: band),
                    RectD(x: r.minX - band * 0.5, y: r.minY, width: band, height: r.height),
                    RectD(x: r.maxX - band * 0.5, y: r.minY, width: band, height: r.height)
                ]
                let crossesBorder = edges.contains { spatialIndex.rectIntersectsPolygon($0, polygon: polygon) }
                let coversMajor = polyBounds.intersects(r) && (polyBounds.width >= r.width * 0.55 || polyBounds.height >= r.height * 0.55)
                return crossesBorder || coversMajor
            }.map(\.id)
            : []

        switch lassoCombineMode {
        case .replace:
            lassoSelectedStrokeIDs = mergedStrokeIDs
            lassoSelectedShapeIDs = mergedShapeIDs
            lassoSelectedTextBoxIDs = mergedBoxIDs
            lassoSelectedImageIDs = newImageIDs
            lassoSelectedStickerIDs = newStickerIDs
            lassoSelectedMediaIDs = newMediaIDs
            lassoSelectedTapeIDs = newTapeIDs
            lassoSelectedPDFPageIDs = newPDFIDs
            lassoSelectedMindMapIDs = newMindMapIDs
            lassoSelectedPinIDs = newPinIDs
            lassoSelectedTableIDs = newTableIDs
            lassoSelectionPolygon = styleState.lassoBoxMode ? [] : polygon
        case .add:
            let sMerged = Set(lassoSelectedStrokeIDs).union(mergedStrokeIDs)
            let shMerged = Set(lassoSelectedShapeIDs).union(mergedShapeIDs)
            let tbMerged = Set(lassoSelectedTextBoxIDs).union(mergedBoxIDs)
            let imMerged = Set(lassoSelectedImageIDs).union(newImageIDs)
            let stMerged = Set(lassoSelectedStickerIDs).union(newStickerIDs)
            let mMerged = Set(lassoSelectedMediaIDs).union(newMediaIDs)
            let tpMerged = Set(lassoSelectedTapeIDs).union(newTapeIDs)
            let pdfMerged = Set(lassoSelectedPDFPageIDs).union(newPDFIDs)
            let mmMerged = Set(lassoSelectedMindMapIDs).union(newMindMapIDs)
            let pinMerged = Set(lassoSelectedPinIDs).union(newPinIDs)
            let tableMerged = Set(lassoSelectedTableIDs).union(newTableIDs)
            lassoSelectedStrokeIDs = Array(sMerged)
            lassoSelectedShapeIDs = Array(shMerged)
            lassoSelectedTextBoxIDs = Array(tbMerged)
            lassoSelectedImageIDs = Array(imMerged)
            lassoSelectedStickerIDs = Array(stMerged)
            lassoSelectedMediaIDs = Array(mMerged)
            lassoSelectedTapeIDs = Array(tpMerged)
            lassoSelectedPDFPageIDs = Array(pdfMerged)
            lassoSelectedMindMapIDs = Array(mmMerged)
            lassoSelectedPinIDs = Array(pinMerged)
            lassoSelectedTableIDs = Array(tableMerged)
            lassoSelectionPolygon = []
        case .subtract:
            let touched = CanvasSelectionSets(
                strokes: Set(strokeIDs),
                shapes: Set(newShapeIDs),
                textBoxes: Set(newBoxIDs),
                images: Set(newImageIDs),
                stickers: Set(newStickerIDs),
                mediaEmbeds: Set(newMediaIDs),
                tapes: Set(newTapeIDs),
                mindMaps: Set(newMindMapIDs),
                pins: Set(newPinIDs),
                tables: Set(newTableIDs),
                whiteboardPDFPages: Set(newPDFIDs)
            )
            let expandedTouched = CanvasSelectionTransforms.expandedSelectionByGroups(in: document, selection: touched)
            lassoSelectedStrokeIDs = Array(Set(lassoSelectedStrokeIDs).subtracting(expandedTouched.strokes))
            lassoSelectedShapeIDs = Array(Set(lassoSelectedShapeIDs).subtracting(expandedTouched.shapes))
            lassoSelectedTextBoxIDs = Array(Set(lassoSelectedTextBoxIDs).subtracting(expandedTouched.textBoxes))
            lassoSelectedImageIDs = Array(Set(lassoSelectedImageIDs).subtracting(expandedTouched.images))
            lassoSelectedStickerIDs = Array(Set(lassoSelectedStickerIDs).subtracting(expandedTouched.stickers))
            lassoSelectedMediaIDs = Array(Set(lassoSelectedMediaIDs).subtracting(expandedTouched.mediaEmbeds))
            lassoSelectedTapeIDs = Array(Set(lassoSelectedTapeIDs).subtracting(expandedTouched.tapes))
            lassoSelectedPDFPageIDs = Array(Set(lassoSelectedPDFPageIDs).subtracting(expandedTouched.whiteboardPDFPages))
            lassoSelectedMindMapIDs = Array(Set(lassoSelectedMindMapIDs).subtracting(expandedTouched.mindMaps))
            lassoSelectedPinIDs = Array(Set(lassoSelectedPinIDs).subtracting(expandedTouched.pins))
            lassoSelectedTableIDs = Array(Set(lassoSelectedTableIDs).subtracting(expandedTouched.tables))
            lassoSelectionPolygon = []
        }
        if lassoCombineMode != .subtract {
            let expanded = CanvasSelectionTransforms.expandedSelectionByGroups(in: document, selection: currentLassoSelectionSets)
            lassoSelectedStrokeIDs = Array(expanded.strokes)
            lassoSelectedShapeIDs = Array(expanded.shapes)
            lassoSelectedTextBoxIDs = Array(expanded.textBoxes)
            lassoSelectedImageIDs = Array(expanded.images)
            lassoSelectedStickerIDs = Array(expanded.stickers)
            lassoSelectedMediaIDs = Array(expanded.mediaEmbeds)
            lassoSelectedTapeIDs = Array(expanded.tapes)
            lassoSelectedPDFPageIDs = Array(expanded.whiteboardPDFPages)
            lassoSelectedMindMapIDs = Array(expanded.mindMaps)
            lassoSelectedPinIDs = Array(expanded.pins)
            lassoSelectedTableIDs = Array(expanded.tables)
        }
        lassoDragTranslationCanvas = .zero

        var rects: [RectD] = []
        let activeStrokeSet = Set(lassoSelectedStrokeIDs)
        let activeShapeSet = Set(lassoSelectedShapeIDs)
        let activeBoxSet = Set(lassoSelectedTextBoxIDs)
        let activeImgSet = Set(lassoSelectedImageIDs)
        let activeStickerSet = Set(lassoSelectedStickerIDs)
        let activeMediaSet = Set(lassoSelectedMediaIDs)
        let activeTapeSet = Set(lassoSelectedTapeIDs)
        let activePDFSet = Set(lassoSelectedPDFPageIDs)
        let activeMMSet = Set(lassoSelectedMindMapIDs)
        let activePinSet = Set(lassoSelectedPinIDs)
        let activeTableSet = Set(lassoSelectedTableIDs)
        rects.append(contentsOf: document.strokes.filter { activeStrokeSet.contains($0.id) }.map(\.bounds))
        rects.append(contentsOf: document.shapes.filter { activeShapeSet.contains($0.id) }.map(\.rect))
        rects.append(contentsOf: document.textBoxes.filter { activeBoxSet.contains($0.id) }.map { effectiveTextHitRect(for: $0) })
        rects.append(contentsOf: document.images.filter { activeImgSet.contains($0.id) }.map(\.rect))
        rects.append(contentsOf: document.stickers.filter { activeStickerSet.contains($0.id) }.map(\.rect))
        rects.append(contentsOf: document.mediaEmbeds.filter { activeMediaSet.contains($0.id) }.map(\.rect))
        rects.append(contentsOf: document.tapes.filter { activeTapeSet.contains($0.id) }.map { tapeBoundingRect($0) })
        rects.append(contentsOf: document.mindMaps.filter { activeMMSet.contains($0.id) }.map { mindMapBoundingRect($0) })
        rects.append(contentsOf: document.pins.filter { activePinSet.contains($0.id) }.map { pinBoundingRect($0) })
        rects.append(contentsOf: document.tables.filter { activeTableSet.contains($0.id) }.map(\.rect))
        if document.layoutMode == .whiteboard {
            rects.append(contentsOf: document.pages.filter { activePDFSet.contains($0.id) }.map { whiteboardPDFRect(for: $0) })
        }

        lassoPDFRegion = nil
        if polyBounds.width >= 18 && polyBounds.height >= 14 {
            if document.layoutMode == .whiteboard {
                var matchedPDF: (pageIndex: Int, canvasRect: RectD)? = nil
                for idx in document.pages.indices where document.pages[idx].pdfAssetFilename != nil {
                    let pRect = canvasRect(forPageAt: idx)
                    if polyBounds.intersects(pRect) {
                        let minX = max(polyBounds.x, pRect.x)
                        let minY = max(polyBounds.y, pRect.y)
                        let maxX = min(polyBounds.maxX, pRect.maxX)
                        let maxY = min(polyBounds.maxY, pRect.maxY)
                        if maxX - minX >= 18, maxY - minY >= 14 {
                            matchedPDF = (
                                pageIndex: idx,
                                canvasRect: RectD(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                            )
                            break
                        }
                    }
                }
                lassoPDFRegion = matchedPDF ?? (pageIndex: 0, canvasRect: polyBounds)
            } else {
                for idx in document.pages.indices {
                    let pRect = canvasRect(forPageAt: idx)
                    if polyBounds.intersects(pRect) {
                        let minX = max(polyBounds.x, pRect.x)
                        let minY = max(polyBounds.y, pRect.y)
                        let maxX = min(polyBounds.maxX, pRect.maxX)
                        let maxY = min(polyBounds.maxY, pRect.maxY)
                        if maxX - minX >= 18, maxY - minY >= 14 {
                            lassoPDFRegion = (
                                pageIndex: idx,
                                canvasRect: RectD(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                            )
                            break
                        }
                    }
                }
            }
        }

        if let first = rects.first {
            var union = first
            for r in rects.dropFirst() { union = union.union(r) }
            lassoSelectionRect = union
        } else if let pdfRegion = lassoPDFRegion {
            lassoSelectionRect = pdfRegion.canvasRect
            lassoSelectionPolygon = styleState.lassoBoxMode ? [] : polygon
        } else {
            lassoSelectionRect = .zero
            lassoSelectionPolygon.removeAll()
        }
        AppLogManager.shared.logSync(.info, category: "LASSO", "Selected strokes=\(lassoSelectedStrokeIDs.count), shapes=\(lassoSelectedShapeIDs.count), textBoxes=\(lassoSelectedTextBoxIDs.count), images=\(lassoSelectedImageIDs.count), tapes=\(lassoSelectedTapeIDs.count)")
    }

    private func commitLassoTranslation() {
        var d = lassoDragTranslationCanvas
        if document.layoutMode != .whiteboard {
            d = clampedLassoDropTranslation(d)
        }
        guard abs(d.x) > 0.5 || abs(d.y) > 0.5 else {
            lassoDragTranslationCanvas = .zero
            return
        }
        pushUndoSnapshot()

        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            var updatedDoc = document
            let movedStickerIDs = Set(lassoSelectedStickerIDs)
            let sSet = Set(lassoSelectedStrokeIDs)
            for i in updatedDoc.strokes.indices where sSet.contains(updatedDoc.strokes[i].id) {
                for j in updatedDoc.strokes[i].segments.indices {
                    updatedDoc.strokes[i].segments[j].p0 = updatedDoc.strokes[i].segments[j].p0 + d
                    updatedDoc.strokes[i].segments[j].cp1 = updatedDoc.strokes[i].segments[j].cp1 + d
                    updatedDoc.strokes[i].segments[j].cp2 = updatedDoc.strokes[i].segments[j].cp2 + d
                    updatedDoc.strokes[i].segments[j].p1 = updatedDoc.strokes[i].segments[j].p1 + d
                }
                updatedDoc.strokes[i].recomputeBounds()
                let b = updatedDoc.strokes[i].bounds
                updatedDoc.strokes[i].pageIndex = pageIndex(at: Vec2(b.midX, b.midY))
                StickerMiniCanvasAttachmentHelper.attachStrokeIfEligible(
                    &updatedDoc.strokes[i],
                    in: updatedDoc.stickers,
                    layoutMode: updatedDoc.layoutMode,
                    excluding: movedStickerIDs
                )
            }

            var committedOverrides: [UUID: ShapeObject] = [:]
            let shSet = Set(lassoSelectedShapeIDs)
            for i in updatedDoc.shapes.indices where shSet.contains(updatedDoc.shapes[i].id) && !updatedDoc.shapes[i].isLocked {
                updatedDoc.shapes[i].rect.x += d.x
                updatedDoc.shapes[i].rect.y += d.y
                if let ls = updatedDoc.shapes[i].lineStart, let le = updatedDoc.shapes[i].lineEnd {
                    updatedDoc.shapes[i].lineStart = ls + d
                    updatedDoc.shapes[i].lineEnd = le + d
                }
                if let cp = updatedDoc.shapes[i].controlPoint {
                    updatedDoc.shapes[i].controlPoint = cp + d
                }
                for eIdx in updatedDoc.shapes[i].erasedPaths.indices {
                    updatedDoc.shapes[i].erasedPaths[eIdx].points = updatedDoc.shapes[i].erasedPaths[eIdx].points.map { $0 + d }
                }
                let shRect = updatedDoc.shapes[i].rect
                updatedDoc.shapes[i].pageIndex = pageIndex(at: Vec2(shRect.midX, shRect.midY))
                StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                    &updatedDoc.shapes[i],
                    in: updatedDoc.stickers,
                    layoutMode: updatedDoc.layoutMode,
                    excluding: movedStickerIDs
                )
                committedOverrides[updatedDoc.shapes[i].id] = updatedDoc.shapes[i]
            }

            var committedBoxes: [UUID: RectD] = [:]
            let tbSet = Set(lassoSelectedTextBoxIDs)
            for i in updatedDoc.textBoxes.indices where tbSet.contains(updatedDoc.textBoxes[i].id) && !updatedDoc.textBoxes[i].isLocked {
                updatedDoc.textBoxes[i].rect.x += d.x
                updatedDoc.textBoxes[i].rect.y += d.y
                let tbRect = updatedDoc.textBoxes[i].rect
                updatedDoc.textBoxes[i].pageIndex = pageIndex(at: Vec2(tbRect.midX, tbRect.midY))
                StickerMiniCanvasAttachmentHelper.attachTextBoxIfEligible(
                    &updatedDoc.textBoxes[i],
                    in: updatedDoc.stickers,
                    inkZOrder: updatedDoc.inkZOrder,
                    layoutMode: updatedDoc.layoutMode,
                    excluding: movedStickerIDs
                )
                committedBoxes[updatedDoc.textBoxes[i].id] = updatedDoc.textBoxes[i].rect
            }

            let imSet = Set(lassoSelectedImageIDs)
            for i in updatedDoc.images.indices where imSet.contains(updatedDoc.images[i].id) {
                var moved = updatedDoc.images[i].rect
                moved.x += d.x
                moved.y += d.y
                let bounded = clampedEmbedRect(moved)
                updatedDoc.images[i].rect = bounded.rect
                updatedDoc.images[i].pageIndex = bounded.pageIndex
            }

            var committedStickers: [UUID: RectD] = [:]
            let stSet = Set(lassoSelectedStickerIDs)
            for i in updatedDoc.stickers.indices where stSet.contains(updatedDoc.stickers[i].id) && !updatedDoc.stickers[i].isLocked {
                var moved = updatedDoc.stickers[i].rect
                moved.x += d.x
                moved.y += d.y
                let bounded = clampedEmbedRect(moved)
                updatedDoc.stickers[i].rect = bounded.rect
                updatedDoc.stickers[i].pageIndex = bounded.pageIndex
                committedStickers[updatedDoc.stickers[i].id] = bounded.rect
            }

            let mSet = Set(lassoSelectedMediaIDs)
            for i in updatedDoc.mediaEmbeds.indices where mSet.contains(updatedDoc.mediaEmbeds[i].id) && !updatedDoc.mediaEmbeds[i].isLocked {
                var moved = updatedDoc.mediaEmbeds[i].rect
                moved.x += d.x
                moved.y += d.y
                let bounded = clampedEmbedRect(moved)
                updatedDoc.mediaEmbeds[i].rect = bounded.rect
                updatedDoc.mediaEmbeds[i].pageIndex = bounded.pageIndex
            }

            let tpSet = Set(lassoSelectedTapeIDs)
            for i in updatedDoc.tapes.indices where tpSet.contains(updatedDoc.tapes[i].id) {
                updatedDoc.tapes[i].start = updatedDoc.tapes[i].start + d
                updatedDoc.tapes[i].end = updatedDoc.tapes[i].end + d
                updatedDoc.tapes[i].points = updatedDoc.tapes[i].points.map { $0 + d }
                let tpMid = (updatedDoc.tapes[i].start + updatedDoc.tapes[i].end) * 0.5
                updatedDoc.tapes[i].pageIndex = pageIndex(at: tpMid)
            }

            let mmSet = Set(lassoSelectedMindMapIDs)
            for i in updatedDoc.mindMaps.indices where mmSet.contains(updatedDoc.mindMaps[i].id) && !updatedDoc.mindMaps[i].isLocked {
                for nIdx in updatedDoc.mindMaps[i].nodes.indices {
                    updatedDoc.mindMaps[i].nodes[nIdx].position = updatedDoc.mindMaps[i].nodes[nIdx].position + d
                }
                if let firstNode = updatedDoc.mindMaps[i].nodes.first {
                    updatedDoc.mindMaps[i].pageIndex = pageIndex(at: firstNode.position)
                }
            }

            let pinSet = Set(lassoSelectedPinIDs)
            for i in updatedDoc.pins.indices where pinSet.contains(updatedDoc.pins[i].id) {
                let nextPos = updatedDoc.pins[i].position + d
                updatedDoc.pins[i].position = nextPos
                updatedDoc.pins[i].pageIndex = pageIndex(at: nextPos)
            }

            let tableSet = Set(lassoSelectedTableIDs)
            for i in updatedDoc.tables.indices where tableSet.contains(updatedDoc.tables[i].id) && !updatedDoc.tables[i].isLocked {
                updatedDoc.tables[i].rect.x += d.x
                updatedDoc.tables[i].rect.y += d.y
                let tableRect = updatedDoc.tables[i].rect
                updatedDoc.tables[i].pageIndex = pageIndex(at: Vec2(tableRect.midX, tableRect.midY))
            }

            var committedPDFs: [UUID: RectD] = [:]
            if updatedDoc.layoutMode == .whiteboard, !lassoSelectedPDFPageIDs.isEmpty {
                let pdfSet = Set(lassoSelectedPDFPageIDs)
                for i in updatedDoc.pages.indices where pdfSet.contains(updatedDoc.pages[i].id) {
                    updatedDoc.pages[i].originX = (updatedDoc.pages[i].originX ?? 0.0) + d.x
                    updatedDoc.pages[i].originY = (updatedDoc.pages[i].originY ?? 0.0) + d.y
                    committedPDFs[updatedDoc.pages[i].id] = whiteboardPDFRect(for: updatedDoc.pages[i])
                }
            }

            lassoCommittedShapeOverrides = committedOverrides
            committedStickerOverrides = committedStickers
            committedTextBoxOverrides = committedBoxes
            committedWhiteboardPDFOverrides = committedPDFs
            updatedDoc.modifiedAt = Date()
            document = updatedDoc
            lassoSelectionRect.x += d.x
            lassoSelectionRect.y += d.y
            if !lassoSelectionPolygon.isEmpty {
                lassoSelectionPolygon = lassoSelectionPolygon.map { $0 + d }
            }
            lassoDragTranslationCanvas = .zero
        }
        spatialIndex.rebuild(from: document.strokes)
        onSaveDocument(document)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if !lassoCommittedShapeOverrides.isEmpty {
                let shapeByID = Dictionary(uniqueKeysWithValues: document.shapes.map { ($0.id, $0) })
                for (id, ov) in lassoCommittedShapeOverrides {
                    if let cur = shapeByID[id], abs(cur.rect.x - ov.rect.x) < 1e-4 && abs(cur.rect.y - ov.rect.y) < 1e-4 {
                        lassoCommittedShapeOverrides.removeValue(forKey: id)
                    }
                }
            }
            if !committedStickerOverrides.isEmpty {
                let byID = Dictionary(uniqueKeysWithValues: document.stickers.map { ($0.id, $0) })
                for (id, ov) in committedStickerOverrides {
                    if let cur = byID[id], abs(cur.rect.x - ov.x) < 1e-4 && abs(cur.rect.y - ov.y) < 1e-4 {
                        committedStickerOverrides.removeValue(forKey: id)
                    }
                }
            }
            if !committedTextBoxOverrides.isEmpty {
                let byID = Dictionary(uniqueKeysWithValues: document.textBoxes.map { ($0.id, $0) })
                for (id, ov) in committedTextBoxOverrides {
                    if let cur = byID[id], abs(cur.rect.x - ov.x) < 1e-4 && abs(cur.rect.y - ov.y) < 1e-4 {
                        committedTextBoxOverrides.removeValue(forKey: id)
                    }
                }
            }
            if !committedWhiteboardPDFOverrides.isEmpty {
                let byID = Dictionary(uniqueKeysWithValues: document.pages.map { ($0.id, $0) })
                for (id, ov) in committedWhiteboardPDFOverrides {
                    if let cur = byID[id], abs((cur.originX ?? 0.0) - ov.x) < 1e-4 && abs((cur.originY ?? 0.0) - ov.y) < 1e-4 {
                        committedWhiteboardPDFOverrides.removeValue(forKey: id)
                    }
                }
            }
        }
    }

    private func recomputeLassoSelectionBounds() {
        var rects: [RectD] = []
        let sSet = Set(lassoSelectedStrokeIDs)
        let shSet = Set(lassoSelectedShapeIDs)
        let tbSet = Set(lassoSelectedTextBoxIDs)
        let imSet = Set(lassoSelectedImageIDs)
        let tpSet = Set(lassoSelectedTapeIDs)
        rects.append(contentsOf: document.strokes.filter { sSet.contains($0.id) }.map(\.bounds))
        rects.append(contentsOf: document.shapes.filter { shSet.contains($0.id) }.map(\.rect))
        rects.append(contentsOf: document.textBoxes.filter { tbSet.contains($0.id) }.map { effectiveTextHitRect(for: $0) })
        rects.append(contentsOf: document.images.filter { imSet.contains($0.id) }.map(\.rect))
        let stSet = Set(lassoSelectedStickerIDs)
        let mSet = Set(lassoSelectedMediaIDs)
        let pdfSet = Set(lassoSelectedPDFPageIDs)
        let mmSet = Set(lassoSelectedMindMapIDs)
        let pinSet = Set(lassoSelectedPinIDs)
        let tableSet = Set(lassoSelectedTableIDs)
        rects.append(contentsOf: document.stickers.filter { stSet.contains($0.id) }.map(\.rect))
        rects.append(contentsOf: document.mediaEmbeds.filter { mSet.contains($0.id) }.map(\.rect))
        rects.append(contentsOf: document.tapes.filter { tpSet.contains($0.id) }.map { tapeBoundingRect($0) })
        rects.append(contentsOf: document.mindMaps.filter { mmSet.contains($0.id) }.map { mindMapBoundingRect($0) })
        rects.append(contentsOf: document.pins.filter { pinSet.contains($0.id) }.map { pinBoundingRect($0) })
        rects.append(contentsOf: document.tables.filter { tableSet.contains($0.id) }.map(\.rect))
        if document.layoutMode == .whiteboard {
            rects.append(contentsOf: document.pages.filter { pdfSet.contains($0.id) }.map { whiteboardPDFRect(for: $0) })
        }
        if let first = rects.first {
            var u = first
            for r in rects.dropFirst() { u = u.union(r) }
            lassoSelectionRect = u
        }
    }

    private func mirrorLassoSelection(horizontal: Bool) {
        guard lassoSelectionRect.width > 0 else { return }
        pushUndoSnapshot()
        let cx = lassoSelectionRect.midX
        let cy = lassoSelectionRect.midY
        func reflect(_ p: Vec2) -> Vec2 {
            horizontal ? Vec2(2 * cx - p.x, p.y) : Vec2(p.x, 2 * cy - p.y)
        }
        let sSet = Set(lassoSelectedStrokeIDs)
        for i in document.strokes.indices where sSet.contains(document.strokes[i].id) {
            for j in document.strokes[i].segments.indices {
                document.strokes[i].segments[j].p0 = reflect(document.strokes[i].segments[j].p0)
                document.strokes[i].segments[j].cp1 = reflect(document.strokes[i].segments[j].cp1)
                document.strokes[i].segments[j].cp2 = reflect(document.strokes[i].segments[j].cp2)
                document.strokes[i].segments[j].p1 = reflect(document.strokes[i].segments[j].p1)
            }
            document.strokes[i].recomputeBounds()
        }
        let shSet = Set(lassoSelectedShapeIDs)
        for i in document.shapes.indices where shSet.contains(document.shapes[i].id) {
            let old = document.shapes[i].rect
            if horizontal {
                document.shapes[i].rect.x = 2 * cx - old.maxX
            } else {
                document.shapes[i].rect.y = 2 * cy - old.maxY
            }
            if let ls = document.shapes[i].lineStart, let le = document.shapes[i].lineEnd {
                document.shapes[i].lineStart = reflect(ls)
                document.shapes[i].lineEnd = reflect(le)
            }
            if let cp = document.shapes[i].controlPoint {
                document.shapes[i].controlPoint = reflect(cp)
            }
            for eIdx in document.shapes[i].erasedPaths.indices {
                document.shapes[i].erasedPaths[eIdx].points = document.shapes[i].erasedPaths[eIdx].points.map { reflect($0) }
            }
            document.shapes[i].rotation = -document.shapes[i].rotation
        }
        let tpSet = Set(lassoSelectedTapeIDs)
        for i in document.tapes.indices where tpSet.contains(document.tapes[i].id) {
            document.tapes[i].start = reflect(document.tapes[i].start)
            document.tapes[i].end = reflect(document.tapes[i].end)
            document.tapes[i].points = document.tapes[i].points.map { reflect($0) }
        }
        if !lassoSelectionPolygon.isEmpty {
            lassoSelectionPolygon = lassoSelectionPolygon.map { reflect($0) }
        }
        recomputeLassoSelectionBounds()
        spatialIndex.rebuild(from: document.strokes)
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func rotateLassoSelection(by radians: Double) {
        guard lassoSelectionRect.width > 0 else { return }
        pushUndoSnapshot()
        let cx = lassoSelectionRect.midX
        let cy = lassoSelectionRect.midY
        let c = cos(radians)
        let s = sin(radians)
        func rotPt(_ p: Vec2) -> Vec2 {
            let dx = p.x - cx, dy = p.y - cy
            return Vec2(cx + dx * c - dy * s, cy + dx * s + dy * c)
        }
        let sSet = Set(lassoSelectedStrokeIDs)
        for i in document.strokes.indices where sSet.contains(document.strokes[i].id) {
            for j in document.strokes[i].segments.indices {
                document.strokes[i].segments[j].p0 = rotPt(document.strokes[i].segments[j].p0)
                document.strokes[i].segments[j].cp1 = rotPt(document.strokes[i].segments[j].cp1)
                document.strokes[i].segments[j].cp2 = rotPt(document.strokes[i].segments[j].cp2)
                document.strokes[i].segments[j].p1 = rotPt(document.strokes[i].segments[j].p1)
            }
            document.strokes[i].recomputeBounds()
        }
        let shSet = Set(lassoSelectedShapeIDs)
        for i in document.shapes.indices where shSet.contains(document.shapes[i].id) {
            let center = Vec2(document.shapes[i].rect.midX, document.shapes[i].rect.midY)
            let movedCenter = rotPt(center)
            document.shapes[i].rect.x = movedCenter.x - document.shapes[i].rect.width * 0.5
            document.shapes[i].rect.y = movedCenter.y - document.shapes[i].rect.height * 0.5
            if let ls = document.shapes[i].lineStart, let le = document.shapes[i].lineEnd {
                document.shapes[i].lineStart = rotPt(ls)
                document.shapes[i].lineEnd = rotPt(le)
            }
            if let cp = document.shapes[i].controlPoint {
                document.shapes[i].controlPoint = rotPt(cp)
            }
            for eIdx in document.shapes[i].erasedPaths.indices {
                document.shapes[i].erasedPaths[eIdx].points = document.shapes[i].erasedPaths[eIdx].points.map { rotPt($0) }
            }
            document.shapes[i].rotation += radians
        }
        let tpSet = Set(lassoSelectedTapeIDs)
        for i in document.tapes.indices where tpSet.contains(document.tapes[i].id) {
            document.tapes[i].start = rotPt(document.tapes[i].start)
            document.tapes[i].end = rotPt(document.tapes[i].end)
            document.tapes[i].points = document.tapes[i].points.map { rotPt($0) }
        }
        if !lassoSelectionPolygon.isEmpty {
            lassoSelectionPolygon = lassoSelectionPolygon.map { rotPt($0) }
        }
        recomputeLassoSelectionBounds()
        spatialIndex.rebuild(from: document.strokes)
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func copyLassoSelection() {
        let sSet = Set(lassoSelectedStrokeIDs)
        let shSet = Set(lassoSelectedShapeIDs)
        let tbSet = Set(lassoSelectedTextBoxIDs)
        let imSet = Set(lassoSelectedImageIDs)
        let stSet = Set(lassoSelectedStickerIDs)
        let mSet = Set(lassoSelectedMediaIDs)
        let tpSet = Set(lassoSelectedTapeIDs)
        let mmSet = Set(lassoSelectedMindMapIDs)
        let pinSet = Set(lassoSelectedPinIDs)
        copiedLassoPayload = VeritasEditorClipboard.LassoBundle(
            strokes: document.strokes.filter { sSet.contains($0.id) },
            shapes: document.shapes.filter { shSet.contains($0.id) },
            textBoxes: document.textBoxes.filter { tbSet.contains($0.id) },
            images: document.images.filter { imSet.contains($0.id) },
            stickers: document.stickers.filter { stSet.contains($0.id) },
            mediaEmbeds: document.mediaEmbeds.filter { mSet.contains($0.id) },
            tapes: document.tapes.filter { tpSet.contains($0.id) },
            mindMaps: document.mindMaps.filter { mmSet.contains($0.id) },
            pins: document.pins.filter { pinSet.contains($0.id) }
        )
        showToast("Copied")
    }

    private func cutLassoSelection() {
        copyLassoSelection()
        // Tables are not part of the Codable lasso clipboard payload, so a Cut
        // must never remove them (they would disappear without being pastable).
        // Keep them selected and only delete the clipboard-capable elements.
        let retainedTableIDs = lassoSelectedTableIDs
        lassoSelectedTableIDs = []
        deleteLassoSelection()
        if !retainedTableIDs.isEmpty {
            lassoSelectedTableIDs = retainedTableIDs
            recomputeLassoSelectionBounds()
        }
        showToast("Cut (1-finger tap anywhere to Paste)")
    }

    private func pasteLassoSelection() {
        pasteLassoPayload(offset: Vec2(32, 32))
    }

    private func pasteClipboardAtCanvasPoint(_ targetPt: Vec2) {
        pendingPasteCanvasPoint = nil
        if let payload = copiedLassoPayload {
            var rects: [RectD] = payload.strokes.map(\.bounds)
            rects.append(contentsOf: payload.shapes.map(\.rect))
            rects.append(contentsOf: payload.textBoxes.map(\.rect))
            rects.append(contentsOf: payload.images.map(\.rect))
            rects.append(contentsOf: payload.stickers.map(\.rect))
            rects.append(contentsOf: payload.mediaEmbeds.map(\.rect))
            rects.append(contentsOf: payload.tapes.map { tapeBoundingRect($0) })
            rects.append(contentsOf: payload.mindMaps.map { mindMapBoundingRect($0) })
            rects.append(contentsOf: payload.pins.map { pinBoundingRect($0) })
            if let first = rects.first {
                let u = rects.dropFirst().reduce(first) { $0.union($1) }
                let delta = Vec2(targetPt.x - u.midX, targetPt.y - u.midY)
                pasteLassoPayload(offset: delta)
                return
            }
        }
        if var pastedBox = copiedTextBoxPayload {
            pushUndoSnapshot()
            pastedBox.id = UUID()
            pastedBox.rect.x = max(16.0, targetPt.x - pastedBox.rect.width * 0.25)
            pastedBox.rect.y = max(16.0, targetPt.y - pastedBox.rect.height * 0.5)
            pastedBox.pageIndex = pageIndex(at: targetPt)
            pastedBox.isLocked = false
            pastedBox.parentStickerID = nil
            StickerMiniCanvasAttachmentHelper.attachTextBoxIfEligible(
                &pastedBox,
                in: document.stickers,
                inkZOrder: document.inkZOrder,
                layoutMode: document.layoutMode
            )
            document.textBoxes.append(pastedBox)
            selectedTextBoxID = pastedBox.id
            document.modifiedAt = Date()
            onSaveDocument(document)
            showToast("Pasted text box")
        }
    }

    private func pasteLassoPayload(offset off: Vec2) {
        guard let payload = copiedLassoPayload else { return }
        pushUndoSnapshot()
        var newStrokeIDs: [UUID] = []
        var newShapeIDs: [UUID] = []
        var newBoxIDs: [UUID] = []
        var newImageIDs: [UUID] = []
        var newStickerIDs: [UUID] = []
        var newMediaIDs: [UUID] = []
        var newTapeIDs: [UUID] = []

        var stickerIDMap: [UUID: UUID] = [:]
        var groupIDMap: [UUID: UUID] = [:]
        func remappedGroup(_ gid: UUID?) -> UUID? {
            guard let gid else { return nil }
            if let existing = groupIDMap[gid] { return existing }
            let fresh = UUID()
            groupIDMap[gid] = fresh
            return fresh
        }
        for var st in payload.stickers {
            let oldID = st.id
            st.id = UUID()
            st.groupID = remappedGroup(st.groupID)
            stickerIDMap[oldID] = st.id
            st.rect.x += off.x; st.rect.y += off.y
            st.pageIndex = pageIndex(at: Vec2(st.rect.midX, st.rect.midY))
            document.stickers.append(st)
            newStickerIDs.append(st.id)
        }
        for var s in payload.strokes {
            s.id = UUID()
            s.groupID = remappedGroup(s.groupID)
            s.parentStickerID = s.parentStickerID.flatMap { stickerIDMap[$0] }
            for j in s.segments.indices {
                s.segments[j].p0 = s.segments[j].p0 + off
                s.segments[j].cp1 = s.segments[j].cp1 + off
                s.segments[j].cp2 = s.segments[j].cp2 + off
                s.segments[j].p1 = s.segments[j].p1 + off
            }
            s.recomputeBounds()
            s.pageIndex = pageIndex(at: Vec2(s.bounds.midX, s.bounds.midY))
            StickerMiniCanvasAttachmentHelper.attachStrokeIfEligible(
                &s,
                in: document.stickers,
                layoutMode: document.layoutMode,
                excluding: Set(newStickerIDs)
            )
            document.strokes.append(s)
            newStrokeIDs.append(s.id)
        }
        for var sh in payload.shapes {
            sh.id = UUID()
            sh.groupID = remappedGroup(sh.groupID)
            sh.parentStickerID = sh.parentStickerID.flatMap { stickerIDMap[$0] }
            sh.rect.x += off.x; sh.rect.y += off.y
            if let ls = sh.lineStart, let le = sh.lineEnd {
                sh.lineStart = ls + off; sh.lineEnd = le + off
            }
            if let cp = sh.controlPoint {
                sh.controlPoint = cp + off
            }
            for idx in sh.erasedPaths.indices {
                sh.erasedPaths[idx].points = sh.erasedPaths[idx].points.map { $0 + off }
            }
            sh.pageIndex = pageIndex(at: Vec2(sh.rect.midX, sh.rect.midY))
            StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                &sh,
                in: document.stickers,
                layoutMode: document.layoutMode,
                excluding: Set(newStickerIDs)
            )
            document.shapes.append(sh)
            newShapeIDs.append(sh.id)
        }
        for var tb in payload.textBoxes {
            tb.id = UUID()
            tb.groupID = remappedGroup(tb.groupID)
            tb.parentStickerID = tb.parentStickerID.flatMap { stickerIDMap[$0] }
            tb.rect.x += off.x; tb.rect.y += off.y
            tb.pageIndex = pageIndex(at: Vec2(tb.rect.midX, tb.rect.midY))
            StickerMiniCanvasAttachmentHelper.attachTextBoxIfEligible(
                &tb,
                in: document.stickers,
                inkZOrder: document.inkZOrder,
                layoutMode: document.layoutMode,
                excluding: Set(newStickerIDs)
            )
            document.textBoxes.append(tb)
            newBoxIDs.append(tb.id)
        }
        for var im in payload.images {
            im.id = UUID()
            im.groupID = remappedGroup(im.groupID)
            im.rect.x += off.x; im.rect.y += off.y
            im.pageIndex = pageIndex(at: Vec2(im.rect.midX, im.rect.midY))
            document.images.append(im)
            newImageIDs.append(im.id)
        }
        for var m in payload.mediaEmbeds {
            m.id = UUID()
            m.groupID = remappedGroup(m.groupID)
            m.rect.x += off.x; m.rect.y += off.y
            m.pageIndex = pageIndex(at: Vec2(m.rect.midX, m.rect.midY))
            document.mediaEmbeds.append(m)
            newMediaIDs.append(m.id)
        }
        for var tp in payload.tapes {
            tp.id = UUID()
            tp.groupID = remappedGroup(tp.groupID)
            tp.start = tp.start + off
            tp.end = tp.end + off
            tp.points = tp.points.map { $0 + off }
            let tpMid = (tp.start + tp.end) * 0.5
            tp.pageIndex = pageIndex(at: tpMid)
            document.tapes.append(tp)
            newTapeIDs.append(tp.id)
        }
        var newMindMapIDs: [UUID] = []
        for var mm in payload.mindMaps {
            mm.id = UUID()
            mm.groupID = remappedGroup(mm.groupID)
            var nodeIDMap: [UUID: UUID] = [:]
            for n in mm.nodes { nodeIDMap[n.id] = UUID() }
            for i in mm.nodes.indices {
                mm.nodes[i].id = nodeIDMap[mm.nodes[i].id] ?? UUID()
                mm.nodes[i].parentId = mm.nodes[i].parentId.flatMap { nodeIDMap[$0] }
                mm.nodes[i].position = mm.nodes[i].position + off
            }
            mm.isLocked = false
            document.mindMaps.append(mm)
            newMindMapIDs.append(mm.id)
        }
        var newPinIDs: [UUID] = []
        for var pin in payload.pins {
            pin.id = UUID()
            pin.groupID = remappedGroup(pin.groupID)
            pin.position = pin.position + off
            pin.pageIndex = pageIndex(at: pin.position)
            document.pins.append(pin)
            newPinIDs.append(pin.id)
        }
        lassoSelectedStrokeIDs = newStrokeIDs
        lassoSelectedShapeIDs = newShapeIDs
        lassoSelectedTextBoxIDs = newBoxIDs
        lassoSelectedImageIDs = newImageIDs
        lassoSelectedStickerIDs = newStickerIDs
        lassoSelectedMediaIDs = newMediaIDs
        lassoSelectedTapeIDs = newTapeIDs
        lassoSelectedMindMapIDs = newMindMapIDs
        lassoSelectedPinIDs = newPinIDs
        lassoSelectionPolygon = []
        recomputeLassoSelectionBounds()
        spatialIndex.rebuild(from: document.strokes)
        document.modifiedAt = Date()
        onSaveDocument(document)
        showToast("Pasted")
    }

    private func recolorLassoSelection(_ newColor: ColorRGBA) {
        pushUndoSnapshot()
        let canonical = canonicalColorForStorage(newColor)
        let sSet = Set(lassoSelectedStrokeIDs)
        for i in document.strokes.indices where sSet.contains(document.strokes[i].id) {
            document.strokes[i].color = canonical
        }
        let shSet = Set(lassoSelectedShapeIDs)
        for i in document.shapes.indices where shSet.contains(document.shapes[i].id) {
            document.shapes[i].strokeColor = canonical
        }
        let tpSet = Set(lassoSelectedTapeIDs)
        for i in document.tapes.indices where tpSet.contains(document.tapes[i].id) {
            document.tapes[i].color = newColor
        }
        spatialIndex.rebuild(from: document.strokes)
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func updateLassoStrokeOpacity(_ opacity: Double, commitSave: Bool) {
        let clamped = max(0.05, min(1.0, opacity))
        let sSet = Set(lassoSelectedStrokeIDs)
        for i in document.strokes.indices where sSet.contains(document.strokes[i].id) {
            document.strokes[i].color = document.strokes[i].color.withAlpha(clamped)
        }
        let shSet = Set(lassoSelectedShapeIDs)
        for i in document.shapes.indices where shSet.contains(document.shapes[i].id) {
            document.shapes[i].strokeColor = document.shapes[i].strokeColor.withAlpha(clamped)
        }
        let tpSet = Set(lassoSelectedTapeIDs)
        for i in document.tapes.indices where tpSet.contains(document.tapes[i].id) {
            document.tapes[i].color = document.tapes[i].color.withAlpha(clamped)
        }
        document.modifiedAt = Date()
        if commitSave {
            spatialIndex.rebuild(from: document.strokes)
            onSaveDocument(document)
        }
    }

    private func resizeLassoSelectionWidth(_ newWidth: Double, commitSave: Bool = true) {
        let clampedW = max(0.75, min(40.0, newWidth))
        let sSet = Set(lassoSelectedStrokeIDs)
        for i in document.strokes.indices where sSet.contains(document.strokes[i].id) {
            let oldBase = max(document.strokes[i].baseWidth, 0.5)
            let ratio = clampedW / oldBase
            document.strokes[i].baseWidth = clampedW
            for j in document.strokes[i].segments.indices {
                document.strokes[i].segments[j].width0 *= ratio
                document.strokes[i].segments[j].width1 *= ratio
            }
            document.strokes[i].recomputeBounds()
        }
        let shSet = Set(lassoSelectedShapeIDs)
        for i in document.shapes.indices where shSet.contains(document.shapes[i].id) {
            document.shapes[i].strokeWidth = clampedW
        }
        document.modifiedAt = Date()
        if commitSave {
            spatialIndex.rebuild(from: document.strokes)
            onSaveDocument(document)
        }
    }

    private func recolorLassoShapeFill(_ fillColor: ColorRGBA?) {
        guard !lassoSelectedShapeIDs.isEmpty else { return }
        pushUndoSnapshot()
        let shSet = Set(lassoSelectedShapeIDs)
        for i in document.shapes.indices where shSet.contains(document.shapes[i].id) {
            document.shapes[i].fillColor = fillColor
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func updateLassoShapeFillOpacity(_ opacity: Double, commitSave: Bool) {
        guard !lassoSelectedShapeIDs.isEmpty else { return }
        let clamped = max(0.05, min(1.0, opacity))
        let shSet = Set(lassoSelectedShapeIDs)
        for i in document.shapes.indices where shSet.contains(document.shapes[i].id) {
            let base = document.shapes[i].fillColor ?? document.shapes[i].strokeColor
            document.shapes[i].fillColor = ColorRGBA(r: base.r, g: base.g, b: base.b, a: clamped)
        }
        document.modifiedAt = Date()
        if commitSave {
            onSaveDocument(document)
        }
    }

    private func tapePatternTitle(_ pattern: TapePatternStyle) -> String {
        switch pattern {
        case .solid: return "Solid"
        case .diagonalStripes: return "Diagonal Stripes"
        case .checkerboard: return "Checkerboard"
        case .dots: return "Dots"
        case .crosshatch: return "Crosshatch"
        }
    }

    private func setLassoTapePattern(_ pattern: TapePatternStyle) {
        guard !lassoSelectedTapeIDs.isEmpty else { return }
        pushUndoSnapshot()
        let tpSet = Set(lassoSelectedTapeIDs)
        for i in document.tapes.indices where tpSet.contains(document.tapes[i].id) {
            document.tapes[i].pattern = pattern
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func resizeLassoTapeWidth(_ thickness: Double, commitSave: Bool) {
        guard !lassoSelectedTapeIDs.isEmpty else { return }
        let clamped = max(4.0, min(64.0, thickness))
        let tpSet = Set(lassoSelectedTapeIDs)
        for i in document.tapes.indices where tpSet.contains(document.tapes[i].id) {
            document.tapes[i].thickness = clamped
        }
        document.modifiedAt = Date()
        if commitSave {
            onSaveDocument(document)
        }
    }

    private func duplicateLassoSelection() {
        pushUndoSnapshot()
        let offset = Vec2(28, 28)
        var newStrokes: [UUID] = []
        var newShapes: [UUID] = []
        var newBoxes: [UUID] = []
        var newImages: [UUID] = []
        var newStickers: [UUID] = []
        var newMedia: [UUID] = []
        var newTapes: [UUID] = []
        var newMindMaps: [UUID] = []
        var newPins: [UUID] = []

        var stickerIDMap: [UUID: UUID] = [:]
        var groupIDMap: [UUID: UUID] = [:]
        func remappedGroup(_ gid: UUID?) -> UUID? {
            guard let gid else { return nil }
            if let existing = groupIDMap[gid] { return existing }
            let fresh = UUID()
            groupIDMap[gid] = fresh
            return fresh
        }
        let stSet = Set(lassoSelectedStickerIDs)
        for st in document.stickers where stSet.contains(st.id) {
            var copy = st
            copy.id = UUID()
            copy.groupID = remappedGroup(st.groupID)
            stickerIDMap[st.id] = copy.id
            copy.rect.x += offset.x; copy.rect.y += offset.y
            copy.isLocked = false
            document.stickers.append(copy)
            newStickers.append(copy.id)
        }

        let sSet = Set(lassoSelectedStrokeIDs)
        for stroke in document.strokes where sSet.contains(stroke.id) {
            var copy = stroke
            copy.id = UUID()
            copy.groupID = remappedGroup(stroke.groupID)
            copy.parentStickerID = stroke.parentStickerID.flatMap { stickerIDMap[$0] }
            for j in copy.segments.indices {
                copy.segments[j].p0 = copy.segments[j].p0 + offset
                copy.segments[j].cp1 = copy.segments[j].cp1 + offset
                copy.segments[j].cp2 = copy.segments[j].cp2 + offset
                copy.segments[j].p1 = copy.segments[j].p1 + offset
            }
            copy.recomputeBounds()
            document.strokes.append(copy)
            newStrokes.append(copy.id)
        }
        let shSet = Set(lassoSelectedShapeIDs)
        for shape in document.shapes where shSet.contains(shape.id) {
            var copy = shape
            copy.id = UUID()
            copy.groupID = remappedGroup(shape.groupID)
            copy.parentStickerID = shape.parentStickerID.flatMap { stickerIDMap[$0] }
            copy.rect.x += offset.x; copy.rect.y += offset.y
            copy.isLocked = false
            if let ls = copy.lineStart, let le = copy.lineEnd {
                copy.lineStart = ls + offset; copy.lineEnd = le + offset
            }
            if let cp = copy.controlPoint {
                copy.controlPoint = cp + offset
            }
            for eIdx in copy.erasedPaths.indices {
                copy.erasedPaths[eIdx].points = copy.erasedPaths[eIdx].points.map { $0 + offset }
            }
            document.shapes.append(copy)
            newShapes.append(copy.id)
        }
        let tbSet = Set(lassoSelectedTextBoxIDs)
        for box in document.textBoxes where tbSet.contains(box.id) {
            var copy = box
            copy.id = UUID()
            copy.groupID = remappedGroup(box.groupID)
            copy.parentStickerID = box.parentStickerID.flatMap { stickerIDMap[$0] }
            copy.rect.x += offset.x; copy.rect.y += offset.y
            copy.isLocked = false
            document.textBoxes.append(copy)
            newBoxes.append(copy.id)
        }
        let imSet = Set(lassoSelectedImageIDs)
        for im in document.images where imSet.contains(im.id) {
            var copy = im
            copy.id = UUID()
            copy.groupID = remappedGroup(im.groupID)
            copy.rect.x += offset.x; copy.rect.y += offset.y
            document.images.append(copy)
            newImages.append(copy.id)
        }
        let mSet = Set(lassoSelectedMediaIDs)
        for m in document.mediaEmbeds where mSet.contains(m.id) {
            var copy = m
            copy.id = UUID()
            copy.groupID = remappedGroup(m.groupID)
            copy.rect.x += offset.x; copy.rect.y += offset.y
            copy.isLocked = false
            document.mediaEmbeds.append(copy)
            newMedia.append(copy.id)
        }
        let tpSet = Set(lassoSelectedTapeIDs)
        for tp in document.tapes where tpSet.contains(tp.id) {
            var copy = tp
            copy.id = UUID()
            copy.groupID = remappedGroup(tp.groupID)
            copy.start = copy.start + offset
            copy.end = copy.end + offset
            copy.points = copy.points.map { $0 + offset }
            document.tapes.append(copy)
            newTapes.append(copy.id)
        }
        let mmSet = Set(lassoSelectedMindMapIDs)
        for mm in document.mindMaps where mmSet.contains(mm.id) {
            var copy = mm
            copy.id = UUID()
            copy.groupID = remappedGroup(mm.groupID)
            var nodeMap: [UUID: UUID] = [:]
            for n in copy.nodes { nodeMap[n.id] = UUID() }
            for i in copy.nodes.indices {
                copy.nodes[i].id = nodeMap[copy.nodes[i].id] ?? UUID()
                copy.nodes[i].parentId = copy.nodes[i].parentId.flatMap { nodeMap[$0] }
                copy.nodes[i].position = copy.nodes[i].position + offset
            }
            copy.isLocked = false
            document.mindMaps.append(copy)
            newMindMaps.append(copy.id)
        }
        let pinSet = Set(lassoSelectedPinIDs)
        for p in document.pins where pinSet.contains(p.id) {
            var copy = p
            copy.id = UUID()
            copy.groupID = remappedGroup(p.groupID)
            copy.position = copy.position + offset
            copy.pageIndex = pageIndex(at: copy.position)
            document.pins.append(copy)
            newPins.append(copy.id)
        }

        lassoSelectedStrokeIDs = newStrokes
        lassoSelectedShapeIDs = newShapes
        lassoSelectedTextBoxIDs = newBoxes
        lassoSelectedImageIDs = newImages
        lassoSelectedStickerIDs = newStickers
        lassoSelectedMediaIDs = newMedia
        lassoSelectedTapeIDs = newTapes
        lassoSelectedMindMapIDs = newMindMaps
        lassoSelectedPinIDs = newPins
        if !lassoSelectionPolygon.isEmpty {
            lassoSelectionPolygon = lassoSelectionPolygon.map { $0 + offset }
        }
        recomputeLassoSelectionBounds()
        spatialIndex.rebuild(from: document.strokes)
        document.modifiedAt = Date()
        onSaveDocument(document)
        showToast("Duplicated")
    }

    private func selectGroupAsLasso(_ groupID: UUID) {
        let sel = CanvasSelectionTransforms.selectionForGroupIDs([groupID], in: document)
        guard !sel.isEmpty else { return }
        clearLassoSelection()
        selectedShapeID = nil
        selectedTextBoxID = nil
        selectedImageID = nil
        selectedStickerID = nil
        selectedMediaEmbedID = nil
        selectedWhiteboardPDFPageID = nil
        editingTextBoxID = nil
        editingShapeLabelID = nil
        lassoSelectedStrokeIDs = Array(sel.strokes)
        lassoSelectedShapeIDs = Array(sel.shapes)
        lassoSelectedTextBoxIDs = Array(sel.textBoxes)
        lassoSelectedImageIDs = Array(sel.images)
        lassoSelectedStickerIDs = Array(sel.stickers)
        lassoSelectedMediaIDs = Array(sel.mediaEmbeds)
        lassoSelectedTapeIDs = Array(sel.tapes)
        lassoSelectedMindMapIDs = Array(sel.mindMaps)
        lassoSelectedPinIDs = Array(sel.pins)
        lassoSelectedTableIDs = Array(sel.tables)
        lassoSelectedPDFPageIDs = Array(sel.whiteboardPDFPages)
        lassoSelectionPolygon = []
        recomputeLassoSelectionBounds()
    }

    private func groupPrimaryLassoSelection() {
        let sel = currentLassoSelectionSets
        guard sel.count >= 2 else { return }
        pushUndoSnapshot()
        let newGroupID = UUID()
        CanvasSelectionTransforms.assignGroupID(newGroupID, to: sel, in: &document)
        document.modifiedAt = Date()
        onSaveDocument(document)
        showToast("Grouped objects")
    }

    private func ungroupPrimaryLassoSelection() {
        let sel = currentLassoSelectionSets
        let gIDs = CanvasSelectionTransforms.distinctGroupIDs(in: document, selection: sel)
        guard !gIDs.isEmpty else { return }
        let fullGroupSel = CanvasSelectionTransforms.selectionForGroupIDs(gIDs, in: document)
        pushUndoSnapshot()
        CanvasSelectionTransforms.assignGroupID(nil, to: fullGroupSel, in: &document)
        document.modifiedAt = Date()
        onSaveDocument(document)
        showToast("Ungrouped")
    }

    private func deleteLassoSelection() {
        pushUndoSnapshot()
        let sSet = Set(lassoSelectedStrokeIDs)
        let shSet = Set(lassoSelectedShapeIDs)
        let tbSet = Set(lassoSelectedTextBoxIDs)
        let imSet = Set(lassoSelectedImageIDs)
        let stSet = Set(lassoSelectedStickerIDs)
        let mSet = Set(lassoSelectedMediaIDs)
        let tpSet = Set(lassoSelectedTapeIDs)
        let pdfSet = Set(lassoSelectedPDFPageIDs)
        let mmSet = Set(lassoSelectedMindMapIDs)
        let pinSet = Set(lassoSelectedPinIDs)
        let tableSet = Set(lassoSelectedTableIDs)
        document.strokes.removeAll { sSet.contains($0.id) }
        document.shapes.removeAll { shSet.contains($0.id) }
        document.textBoxes.removeAll { tbSet.contains($0.id) }
        document.images.removeAll { imSet.contains($0.id) }
        document.stickers.removeAll { stSet.contains($0.id) }
        if !mSet.isEmpty {
            NotificationCenter.default.post(name: .veritasStopMediaEmbed, object: mSet)
        }
        document.mediaEmbeds.removeAll { mSet.contains($0.id) }
        document.tapes.removeAll { tpSet.contains($0.id) }
        document.mindMaps.removeAll { mmSet.contains($0.id) }
        document.pins.removeAll { pinSet.contains($0.id) }
        document.tables.removeAll { tableSet.contains($0.id) }
        if !pinSet.isEmpty, let eid = editingPinID, pinSet.contains(eid) {
            editingPinID = nil
        }
        if let tid = selectedTableID, tableSet.contains(tid) {
            selectedTableID = nil
            editingTableCell = nil
        }
        if document.layoutMode == .whiteboard && !pdfSet.isEmpty {
            document.pages.removeAll { pdfSet.contains($0.id) && $0.pdfAssetFilename != nil }
            for i in document.pages.indices { document.pages[i].index = i }
            ocrIndexer.removeNotePagesFrom(noteID: document.id, startingAt: document.pages.count)
        }
        spatialIndex.rebuild(from: document.strokes)
        clearLassoSelection()
        highlightedHitRect = nil
        pdfWordSelection = nil
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func clearLassoSelection() {
        lassoCombineMode = .replace
        lassoPDFRegion = nil
        lassoSelectedStrokeIDs.removeAll()
        lassoSelectedShapeIDs.removeAll()
        lassoSelectedTextBoxIDs.removeAll()
        lassoSelectedImageIDs.removeAll()
        lassoSelectedStickerIDs.removeAll()
        lassoSelectedMediaIDs.removeAll()
        lassoSelectedTapeIDs.removeAll()
        lassoSelectedPDFPageIDs.removeAll()
        lassoSelectedMindMapIDs.removeAll()
        lassoSelectedPinIDs.removeAll()
        lassoSelectedTableIDs.removeAll()
        lassoSelectionPolygon.removeAll()
        lassoSelectionRect = .zero
        lassoDragTranslationCanvas = .zero
        alignmentKeyObjectID = nil
    }

    private func handleHoldShapeSnap(rawStroke: InkStroke) {
        if let recognized = HoldToSnapRecognizer.recognize(stroke: rawStroke) {
            pushUndoSnapshot()
            hideNewNoteQuickBar = true
            let shape: ShapeObject?
            switch recognized {
            case .line(let start, let end):
                let rect = arrowBoundingRect(start: start, end: end, control: nil)
                shape = ShapeObject(
                    kind: .connector,
                    rect: rect,
                    strokeColor: rawStroke.color,
                    fillColor: nil,
                    strokeWidth: rawStroke.baseWidth,
                    dashPattern: rawStroke.dashPattern,
                    pageIndex: rawStroke.pageIndex,
                    lineStart: start,
                    lineEnd: end,
                    toolKind: rawStroke.tool
                )

            case .arrow(let start, let end, let controlPoint):
                let rect = arrowBoundingRect(start: start, end: end, control: controlPoint)
                shape = ShapeObject(
                    kind: .arrow,
                    rect: rect,
                    strokeColor: rawStroke.color,
                    fillColor: nil,
                    strokeWidth: rawStroke.baseWidth,
                    dashPattern: rawStroke.dashPattern,
                    pageIndex: rawStroke.pageIndex,
                    lineStart: start,
                    lineEnd: end,
                    controlPoint: controlPoint,
                    toolKind: rawStroke.tool
                )

            case .circle(let center, let radius):
                shape = ShapeObject(
                    kind: .circle,
                    rect: RectD(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2),
                    strokeColor: rawStroke.color,
                    fillColor: styleState.shapeFillColor,
                    strokeWidth: rawStroke.baseWidth,
                    dashPattern: rawStroke.dashPattern,
                    pageIndex: rawStroke.pageIndex,
                    toolKind: rawStroke.tool
                )

            case .ellipse(let rect, let rotation):
                shape = ShapeObject(
                    kind: .circle,
                    rect: rect,
                    rotation: rotation,
                    strokeColor: rawStroke.color,
                    fillColor: styleState.shapeFillColor,
                    strokeWidth: rawStroke.baseWidth,
                    dashPattern: rawStroke.dashPattern,
                    pageIndex: rawStroke.pageIndex,
                    toolKind: rawStroke.tool
                )

            case .rectangle(let rect):
                shape = ShapeObject(
                    kind: .rectangle,
                    rect: rect,
                    strokeColor: rawStroke.color,
                    fillColor: styleState.shapeFillColor,
                    strokeWidth: rawStroke.baseWidth,
                    dashPattern: rawStroke.dashPattern,
                    pageIndex: rawStroke.pageIndex,
                    toolKind: rawStroke.tool
                )

            case .triangle(let vertices):
                let triBounds = RectD.bounding(points: vertices)
                let normVerts: [Vec2]? = (triBounds.width > 1 && triBounds.height > 1)
                    ? vertices.map { Vec2(($0.x - triBounds.x) / triBounds.width, ($0.y - triBounds.y) / triBounds.height) }
                    : nil
                shape = ShapeObject(
                    kind: .triangle,
                    rect: triBounds,
                    strokeColor: rawStroke.color,
                    fillColor: styleState.shapeFillColor,
                    strokeWidth: rawStroke.baseWidth,
                    dashPattern: rawStroke.dashPattern,
                    pageIndex: rawStroke.pageIndex,
                    customVertices: normVerts,
                    toolKind: rawStroke.tool
                )
            }
            if var shape {
                StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                    &shape,
                    in: document.stickers,
                    layoutMode: document.layoutMode
                )
                document.shapes.append(shape)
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
                AppLogManager.shared.logSync(.info, category: "SHAPE", "Hold-to-Snap created \(shape.kind.rawValue) on page \(shape.pageIndex + 1)")
            }
            appendPageIfTouchedLastPage(pageIndex: rawStroke.pageIndex)
            document.modifiedAt = Date()
            onSaveDocument(document)
            showToast("Snapped Shape")
        } else {
            var keptStroke = rawStroke
            StickerMiniCanvasAttachmentHelper.attachStrokeIfEligible(
                &keptStroke,
                in: document.stickers,
                layoutMode: document.layoutMode
            )
            pushUndoSnapshot()
            document.strokes.append(keptStroke)
            appendPageIfTouchedLastPage(pageIndex: keptStroke.pageIndex)
            spatialIndex.insert(keptStroke)
            onSaveDocument(document)
        }
    }

    private func commitHoldSnappedLine(
        start: Vec2,
        end: Vec2,
        color: ColorRGBA,
        width: Double,
        dashPattern: InkDashPattern,
        pageIndex: Int
    ) {
        pendingPasteCanvasPoint = nil
        pushUndoSnapshot()
        hideNewNoteQuickBar = true
        let rect = arrowBoundingRect(start: start, end: end, control: nil)
        let currentToolKind: InkToolKind = {
            switch activeTool {
            case .pencil: return .pencil
            case .highlighter: return .highlighter
            case .calligraphy: return .calligraphy
            case .pen: return .pen
            default: return .fountain
            }
        }()
        let ownerSticker = owningPaperSticker(for: (start + end) * 0.5, pageIndex: pageIndex)
            ?? owningPaperSticker(for: start, pageIndex: pageIndex)
        let shape = ShapeObject(
            kind: .connector,
            rect: rect,
            strokeColor: color,
            fillColor: nil,
            strokeWidth: width,
            dashPattern: dashPattern,
            pageIndex: pageIndex,
            lineStart: start,
            lineEnd: end,
            toolKind: currentToolKind,
            zOrder: ownerSticker.map { max(-10.0, $0.zOrder + 0.25) } ?? -10.0,
            parentStickerID: ownerSticker?.id
        )
        document.shapes.append(shape)
        selectedTextBoxID = nil
        selectedImageID = nil
        selectedStickerID = nil
        selectedMediaEmbedID = nil
        clearLassoSelection()
        showShapeActionFillPopover = false
        showShapeActionStrokePopover = false
        shapeDragStartRect = nil
        shapeDragStartVertices = nil
        shapeRotateStartAngle = nil
        arrowDragStart = nil
        selectedShapeID = shape.id
        AppLogManager.shared.logSync(.info, category: "SHAPE", "Hold-to-Snap committed line on page \(pageIndex + 1)")
        appendPageIfTouchedLastPage(pageIndex: pageIndex)
        document.modifiedAt = Date()
        onSaveDocument(document)
        showToast("Snapped Line")
    }

    private func togglePencilSqueezeArchMenu(at viewPoint: CGPoint?) {
        let now = Date()
        guard now.timeIntervalSince(lastPencilSqueezeAt) > 0.18 else { return }
        lastPencilSqueezeAt = now
        pendingPasteCanvasPoint = nil
        if showSqueezeArchMenu {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                showSqueezeArchMenu = false
            }
        } else {
            squeezeArchAnchorPoint = viewPoint ?? CGPoint(x: containerSize.width * 0.5, y: containerSize.height * 0.45)
            withAnimation(.spring(response: 0.22, dampingFraction: 0.80)) {
                showSqueezeArchMenu = true
            }
        }
    }

    private func fillClosedShapeOrStroke(at point: Vec2) {
        if let idx = document.shapes.lastIndex(where: { $0.rect.contains(point) }) {
            pushUndoSnapshot()
            let fill = ColorRGBA(r: activeStrokeColor.r, g: activeStrokeColor.g, b: activeStrokeColor.b, a: 1.0)
            document.shapes[idx].fillColor = fill
            document.modifiedAt = Date()
            onSaveDocument(document)
            showToast("Shape Filled")
        }
    }

    private func convertSelectedStrokesToText() {
        let selected = document.strokes.filter { lassoSelectedStrokeIDs.contains($0.id) }
        guard !selected.isEmpty else { return }
        isConvertingHandwriting = true

        let box = lassoSelectionRect
        let targetPage = selected.first?.pageIndex ?? 0
        let lang = document.handwritingLanguage.replacingOccurrences(of: "_", with: "-")

        DispatchQueue.global(qos: .userInitiated).async {
            let pad = 36.0
            let scaleFactor = 3.0
            let w = min(2800.0, max(280.0, (box.width + pad * 2) * scaleFactor))
            let h = min(2800.0, max(160.0, (box.height + pad * 2) * scaleFactor))
            let actualScale = min(w / max(box.width + pad * 2, 1), h / max(box.height + pad * 2, 1))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            let imgRenderer = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format)
            let image = imgRenderer.image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
                let cg = ctx.cgContext
                cg.scaleBy(x: actualScale, y: actualScale)
                cg.translateBy(x: -box.x + pad, y: -box.y + pad)
                cg.setStrokeColor(UIColor.black.cgColor)
                cg.setFillColor(UIColor.black.cgColor)
                cg.setLineCap(.round)
                cg.setLineJoin(.round)
                for s in selected {
                    for seg in s.segments {
                        let lineW = CGFloat(max(2.4, (seg.width0 + seg.width1) * 0.65))
                        if seg.p0.distance(to: seg.p1) < 1.2 {
                            let r = lineW * 0.5
                            cg.fillEllipse(in: CGRect(x: seg.p0.x - r, y: seg.p0.y - r, width: lineW, height: lineW))
                        } else {
                            cg.setLineWidth(lineW)
                            cg.move(to: CGPoint(x: seg.p0.x, y: seg.p0.y))
                            cg.addCurve(
                                to: CGPoint(x: seg.p1.x, y: seg.p1.y),
                                control1: CGPoint(x: seg.cp1.x, y: seg.cp1.y),
                                control2: CGPoint(x: seg.cp2.x, y: seg.cp2.y)
                            )
                            cg.strokePath()
                        }
                    }
                }
            }

            var recognizedLines: [String] = []
            if let cgImg = image.cgImage {
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate
                req.usesLanguageCorrection = true
                req.automaticallyDetectsLanguage = true
                req.recognitionLanguages = lang == "en-US" ? ["en-US"] : [lang, "en-US"]
                let handler = VNImageRequestHandler(cgImage: cgImg, options: [:])
                if (try? handler.perform([req])) != nil, let res = req.results {
                    recognizedLines = res.compactMap { $0.topCandidates(1).first?.string }
                }
            }

            let joinedText = recognizedLines.joined(separator: "\n")
            DispatchQueue.main.async {
                self.isConvertingHandwriting = false
                if !joinedText.isEmpty {
                    self.pushUndoSnapshot()
                    let ids = Set(self.lassoSelectedStrokeIDs)
                    self.document.strokes.removeAll { ids.contains($0.id) }
                    for id in ids { self.spatialIndex.remove(id: id) }
                    var newBox = NoteTextBox(
                        rect: RectD(
                            x: box.x,
                            y: box.y,
                            width: self.document.layoutMode == .whiteboard ? max(360, box.width) : max(220, box.width),
                            height: max(60, box.height)
                        ),
                        text: joinedText,
                        fontSize: self.document.defaultFontSize,
                        color: self.contrastingTextColorForStorage(atPageIndex: targetPage),
                        isRTL: false,
                        narrowMargins: self.document.narrowMargins,
                        pageIndex: targetPage,
                        audioOffsetSeconds: selected.compactMap(\.audioOffsetSeconds).first,
                        parentStickerID: selected.compactMap(\.parentStickerID).first
                    )
                    if let pid = newBox.parentStickerID,
                       let st = self.document.stickers.first(where: { $0.id == pid }) {
                        newBox.zOrder = max(newBox.zOrder, max(self.document.inkZOrder + 0.5, st.zOrder + 0.5))
                    } else {
                        StickerMiniCanvasAttachmentHelper.attachTextBoxIfEligible(
                            &newBox,
                            in: self.document.stickers,
                            inkZOrder: self.document.inkZOrder,
                            layoutMode: self.document.layoutMode
                        )
                    }
                    self.document.textBoxes.append(newBox)
                    self.clearLassoSelection()
                    self.scheduleOCRAndSave(pageIndex: targetPage)
                    self.showToast("Converted to Text")
                } else {
                    self.showToast("No handwriting recognized")
                }
            }
        }
    }

    private func convertShapesToMindMap(rootShapeID: UUID?, explicitShapeIDs: Set<UUID>?) {
        let closedShapes = document.shapes.filter { $0.kind != .arrow && $0.kind != .connector }
        let connectors = document.shapes.filter { $0.kind == .arrow || $0.kind == .connector }
        guard !closedShapes.isEmpty else { return }

        func pointToRectDistance(_ p: Vec2, _ r: RectD) -> Double {
            let cx = min(max(p.x, r.x), r.x + r.width)
            let cy = min(max(p.y, r.y), r.y + r.height)
            return hypot(p.x - cx, p.y - cy)
        }

        func nearestShape(to p: Vec2, within maxDist: Double, from candidates: [ShapeObject]) -> ShapeObject? {
            var best: ShapeObject?
            var bestD = maxDist
            for s in candidates {
                let d = pointToRectDistance(p, s.rect)
                if d <= bestD {
                    bestD = d
                    best = s
                }
            }
            return best
        }

        // Build adjacency across connectors/arrows
        var directedEdges: [(from: UUID, to: UUID, connectorID: UUID)] = []
        var undirectedAdj: [UUID: [UUID]] = [:]
        let connectThreshold = 52.0
        for conn in connectors {
            guard let ls = conn.lineStart, let le = conn.lineEnd else { continue }
            guard let src = nearestShape(to: ls, within: connectThreshold, from: closedShapes),
                  let dst = nearestShape(to: le, within: connectThreshold, from: closedShapes),
                  src.id != dst.id else { continue }
            directedEdges.append((src.id, dst.id, conn.id))
            undirectedAdj[src.id, default: []].append(dst.id)
            undirectedAdj[dst.id, default: []].append(src.id)
        }

        var targetShapeIDs: Set<UUID> = []
        if let explicit = explicitShapeIDs, !explicit.isEmpty {
            targetShapeIDs = Set(closedShapes.filter { explicit.contains($0.id) }.map(\.id))
        } else if let rid = rootShapeID {
            var queue: [UUID] = [rid]
            var seen: Set<UUID> = [rid]
            while !queue.isEmpty {
                let cur = queue.removeFirst()
                for nxt in undirectedAdj[cur, default: []] where !seen.contains(nxt) {
                    seen.insert(nxt)
                    queue.append(nxt)
                }
            }
            targetShapeIDs = seen
        }

        let chosenShapes = closedShapes.filter { targetShapeIDs.contains($0.id) }
        guard !chosenShapes.isEmpty else { return }

        // Choose root shape
        let chosenByID = Dictionary(uniqueKeysWithValues: chosenShapes.map { ($0.id, $0) })
        let incomingCounts: [UUID: Int] = directedEdges.reduce(into: [:]) { counts, edge in
            if targetShapeIDs.contains(edge.from) && targetShapeIDs.contains(edge.to) {
                counts[edge.to, default: 0] += 1
            }
        }
        let chosenRootShape: ShapeObject = {
            if let rid = rootShapeID, let direct = chosenByID[rid] {
                return direct
            }
            let rootsWithNoIncoming = chosenShapes.filter { incomingCounts[$0.id, default: 0] == 0 }
            let pool = rootsWithNoIncoming.isEmpty ? chosenShapes : rootsWithNoIncoming
            return pool.min {
                let ay = $0.rect.y + $0.rect.height * 0.5
                let by = $1.rect.y + $1.rect.height * 0.5
                if abs(ay - by) > 24 { return ay < by }
                return $0.rect.x < $1.rect.x
            } ?? chosenShapes[0]
        }()

        // Traverse BFS from chosenRootShape outward to assign parent-child links
        var parentByShapeID: [UUID: UUID?] = [chosenRootShape.id: nil]
        var order: [UUID] = [chosenRootShape.id]
        var bfsQueue: [UUID] = [chosenRootShape.id]
        while !bfsQueue.isEmpty {
            let cur = bfsQueue.removeFirst()
            var neighbors: [UUID] = directedEdges
                .filter { $0.from == cur && targetShapeIDs.contains($0.to) }
                .map(\.to)
            for nb in undirectedAdj[cur, default: []] where targetShapeIDs.contains(nb) && !neighbors.contains(nb) {
                neighbors.append(nb)
            }
            for nb in neighbors where parentByShapeID[nb] == nil && nb != chosenRootShape.id {
                parentByShapeID[nb] = cur
                order.append(nb)
                bfsQueue.append(nb)
            }
        }
        // Attach any disconnected selected shapes directly to root
        for sh in chosenShapes where parentByShapeID[sh.id] == nil && sh.id != chosenRootShape.id {
            parentByShapeID[sh.id] = chosenRootShape.id
            order.append(sh.id)
        }

        // Collect all connector IDs linking chosen shapes + explicitly selected connectors
        var removeIDs = targetShapeIDs
        for edge in directedEdges where targetShapeIDs.contains(edge.from) && targetShapeIDs.contains(edge.to) {
            removeIDs.insert(edge.connectorID)
        }
        if let explicit = explicitShapeIDs {
            for c in connectors where explicit.contains(c.id) {
                removeIDs.insert(c.id)
            }
        }

        var consumedTextBoxIDs: Set<UUID> = []
        var nodeIDByShapeID: [UUID: UUID] = [:]
        for sid in order { nodeIDByShapeID[sid] = UUID() }

        var nodes: [VeritasMindMapNode] = []
        for (idx, sid) in order.enumerated() {
            guard let sh = chosenByID[sid], let nodeID = nodeIDByShapeID[sid] else { continue }
            let trimmedLabel = (sh.labelText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            var title = trimmedLabel
            if title.isEmpty {
                if let tb = document.textBoxes.first(where: { tb in
                    !consumedTextBoxIDs.contains(tb.id) &&
                    sh.rect.contains(Vec2(tb.rect.x + tb.rect.width * 0.5, tb.rect.y + tb.rect.height * 0.5))
                }) {
                    let tbText = tb.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !tbText.isEmpty {
                        title = tbText
                        consumedTextBoxIDs.insert(tb.id)
                    }
                }
            }
            if title.isEmpty {
                title = (sid == chosenRootShape.id) ? "Central Idea" : "Topic \(idx)"
            }
            let style: Int = {
                switch sh.kind {
                case .circle: return 2
                case .rectangle where sh.cornerRadius > 8: return 0
                default: return 1
                }
            }()
            let baseColor: ColorRGBA = {
                if let fill = sh.fillColor, fill.a > 0.08 {
                    return ColorRGBA(r: fill.r, g: fill.g, b: fill.b, a: 1.0)
                }
                if sh.strokeWidth > 0 && sh.strokeColor.a > 0.08 {
                    return ColorRGBA(r: sh.strokeColor.r, g: sh.strokeColor.g, b: sh.strokeColor.b, a: 1.0)
                }
                return ColorRGBA(hex: "#006FFF")
            }()
            let parentShapeID = parentByShapeID[sid] ?? nil
            let parentNodeID = parentShapeID.flatMap { nodeIDByShapeID[$0] }
            nodes.append(
                VeritasMindMapNode(
                    id: nodeID,
                    parentId: parentNodeID,
                    text: title,
                    position: Vec2(sh.rect.x + sh.rect.width * 0.5, sh.rect.y + sh.rect.height * 0.5),
                    color: baseColor,
                    shapeStyle: style,
                    isCollapsed: false
                )
            )
        }

        guard !nodes.isEmpty, let rootNodeID = nodeIDByShapeID[chosenRootShape.id] else { return }

        pushUndoSnapshot()
        document.shapes.removeAll { removeIDs.contains($0.id) }
        if !consumedTextBoxIDs.isEmpty {
            document.textBoxes.removeAll { consumedTextBoxIDs.contains($0.id) }
        }
        let newMap = VeritasMindMapObject(
            nodes: nodes,
            pageIndex: chosenRootShape.pageIndex,
            zOrder: max(document.inkZOrder + 2.0, 14.0)
        )
        document.mindMaps.append(newMap)
        selectedShapeID = nil
        editingShapeLabelID = nil
        clearLassoSelection()
        selectedMindMapNodeRef = VeritasMindMapNodeSelection(mapID: newMap.id, nodeID: rootNodeID)
        document.modifiedAt = Date()
        onSaveDocument(document)
        showToast("Converted \(nodes.count) shapes into Mind Map")
    }

    private func playFirstAudioTrack(seekTo: Double?) {
        if audioManager.isRecording, let track = audioManager.stopRecording() {
            document.audioTracks.append(track)
            document.modifiedAt = Date()
            onSaveDocument(document)
        }
        guard let track = document.audioTracks.first else { return }
        let url = PDFAndExportManager.resolveAssetURL(filename: track.filename, assetDirectory: assetDirectory)
        audioManager.playOrPause(url: url, seekTo: seekTo)
        if let seekTo {
            showToast("Audio synced -> \(formatSeconds(seekTo))")
        }
    }

    private func imageSelectedActionPill(imageID: UUID) -> some View {
        HStack(spacing: 12) {
            Text("Image")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.primaryText)

            if let imgObj = document.images.first(where: { $0.id == imageID }) {
                Menu {
                    if secondaryDocument != nil {
                        Button {
                            pullExcerptFromPrimaryToSplit(
                                kind: .visualSnapshot,
                                explicitRect: imgObj.rect,
                                explicitPageIndex: imgObj.pageIndex,
                                explicitImageFilename: imgObj.assetFilename
                            )
                        } label: {
                            Label("Send Image Excerpt to Split →", systemImage: "photo.badge.arrow.down")
                        }
                        Divider()
                    }
                    if document.layoutMode != .whiteboard && document.pages.count > 1 {
                        Button {
                            openSendExcerptToPageSheetFromPrimary(
                                kind: .visualSnapshot,
                                explicitRect: imgObj.rect,
                                explicitPageIndex: imgObj.pageIndex,
                                explicitImageFilename: imgObj.assetFilename
                            )
                        } label: {
                            Label("Send Excerpt to Page…", systemImage: "doc.on.doc")
                        }
                    }
                    Button {
                        copyExcerptToClipboardFromPrimary(
                            kind: .visualSnapshot,
                            explicitRect: imgObj.rect,
                            explicitPageIndex: imgObj.pageIndex,
                            explicitImageFilename: imgObj.assetFilename
                        )
                    } label: {
                        Label("Copy Image Excerpt", systemImage: "camera.viewfinder")
                    }
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.up.right.doc.on.clipboard")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Excerpt")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(palette.accentBadgeBackground, in: Capsule())
                }
            }

            Menu {
                layerOrderingMenuContent { action in
                    pushUndoSnapshot()
                    applyUnifiedLayerOrder(selectedImageIDs: [imageID], action: action)
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
            } label: {
                Image(systemName: "square.3.layers.3d")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.pillIcon)
            }

            Button("Delete", role: .destructive) {
                pushUndoSnapshot()
                document.images.removeAll { $0.id == imageID }
                selectedImageID = nil
                highlightedHitRect = nil
                pdfWordSelection = nil
                document.modifiedAt = Date()
                onSaveDocument(document)
            }
            .font(.caption.weight(.semibold))

            Button("Done") {
                selectedImageID = nil
                onSaveDocument(document)
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(radius: 8)
        .padding(.bottom, 6)
    }

    private func insertImageIntoCurrentNote(_ uiImage: UIImage, intoSecondary: Bool = false) {
        guard let imageData = uiImage.jpegData(compressionQuality: 0.90) ?? uiImage.pngData() else { return }
        let ext = uiImage.jpegData(compressionQuality: 0.90) != nil ? "jpg" : "png"
        if intoSecondary, var secDoc = secondaryDocument {
            let filename = store.importDeduplicatedAssetData(imageData, fileExtension: ext)
            let aspect = max(0.2, min(4.0, Double(uiImage.size.height / max(uiImage.size.width, 1))))
            let targetW = secDoc.layoutMode == .textDocument ? 280.0 : 320.0
            let targetH = min(360.0, targetW * aspect)
            let imgX = secDoc.layoutMode == .textDocument ? 0.0 : 40.0
            let imgY = secDoc.layoutMode == .textDocument ? (60.0 + Double(secDoc.images.count) * 44.0) : 60.0
            let obj = VeritasImageObject(
                assetFilename: filename,
                rect: RectD(x: imgX, y: imgY, width: targetW, height: targetH),
                pageIndex: 0,
                textWrapMode: .wrapSquare
            )
            secDoc.images.append(obj)
            secDoc.modifiedAt = Date()
            secondaryDocument = secDoc
            store.scheduleSaveDocument(secDoc, debounce: 0.15)
            showToast("Inserted Image")
            return
        }
        let filename = store.importDeduplicatedAssetData(imageData, fileExtension: ext)

        let aspect = max(0.2, min(4.0, Double(uiImage.size.height / max(uiImage.size.width, 1))))
        let visibleCenter = viewport.viewToCanvas(
            CGPoint(x: max(120, containerSize.width) * 0.5, y: max(120, containerSize.height) * 0.45)
        )
        let targetPage: Int
        let targetW: Double
        let targetH: Double
        let imgX: Double
        let imgY: Double

        if document.layoutMode == .textDocument {
            targetPage = 0
            targetW = 280.0
            targetH = min(360.0, targetW * aspect)
            imgX = 0.0
            imgY = 60.0 + Double(document.images.count) * 44.0
        } else if document.layoutMode == .whiteboard {
            targetPage = 0
            targetW = 360.0
            targetH = targetW * aspect
            imgX = visibleCenter.x - targetW * 0.5
            imgY = visibleCenter.y - targetH * 0.5
        } else {
            targetPage = max(0, min(currentPageIndex, max(0, document.pages.count - 1)))
            var cumulativeY = 0.0
            for i in 0..<targetPage {
                cumulativeY += document.pages[i].height + 16.0
            }
            let pageW = document.pages.indices.contains(targetPage) ? document.pages[targetPage].width : 612.0
            let pageH = document.pages.indices.contains(targetPage) ? document.pages[targetPage].height : 792.0
            var cw = min(360.0, pageW * 0.65)
            var ch = cw * aspect
            if ch > pageH * 0.72 {
                ch = pageH * 0.72
                cw = ch / aspect
            }
            targetW = cw
            targetH = ch
            imgX = min(max(16.0, visibleCenter.x - targetW * 0.5), max(16.0, pageW - targetW - 16.0))
            let rawY = visibleCenter.y - targetH * 0.5
            let minPageY = cumulativeY + 16.0
            let maxPageY = cumulativeY + max(16.0, pageH - targetH - 16.0)
            imgY = min(max(minPageY, rawY), maxPageY)
        }

        pushUndoSnapshot()
        hideNewNoteQuickBar = true
        let obj = VeritasImageObject(
            assetFilename: filename,
            rect: RectD(x: imgX, y: imgY, width: targetW, height: targetH),
            pageIndex: targetPage,
            textWrapMode: .wrapSquare
        )
        document.images.append(obj)
        appendPageIfTouchedLastPage(pageIndex: targetPage)
        selectedImageID = obj.id
        document.modifiedAt = Date()
        onSaveDocument(document)
        showToast("Inserted Image (Drag or resize corners, then tap Done)")
        AppLogManager.shared.log(.info, category: "MEDIA", "Inserted image \(filename) on page \(targetPage + 1)")
    }

    private func importPDFIntoCurrentNote(url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        pushUndoSnapshot()
        let visibleCenter = viewport.viewToCanvas(
            CGPoint(x: max(120, containerSize.width) * 0.5, y: max(120, containerSize.height) * 0.45)
        )
        do {
            let insertedIdx = try PDFAndExportManager.appendPDFPages(
                pdfURL: url,
                to: &document,
                assetDirectory: assetDirectory,
                preferredInsertionPage: currentPageIndex,
                whiteboardVisibleCenter: visibleCenter,
                deduplicationStore: store
            )
            PDFAndExportManager.cleanupInboxDuplicateIfNeeded(url: url)
            hideNewNoteQuickBar = true
            document.modifiedAt = Date()
            if document.layoutMode != .whiteboard, document.pages.indices.contains(insertedIdx) {
                currentPageIndex = insertedIdx
                jumpToPage(index: insertedIdx)
            } else if document.layoutMode == .whiteboard,
                      document.pages.indices.contains(insertedIdx) {
                let p = document.pages[insertedIdx]
                let ox = p.originX ?? 0
                let oy = p.originY ?? 0
                jumpToCanvasRect(RectD(x: ox, y: oy, width: p.width, height: p.height))
            }
            onSaveDocument(document)
            ocrIndexer.indexEntireDocument(document)
            showToast("Imported \(url.lastPathComponent)")
        } catch {
            AppLogManager.shared.log(.error, category: "PDF", "Failed in-note PDF import: \(error.localizedDescription)")
            showToast("PDF import failed: \(error.localizedDescription)")
        }
    }

    private func insertBuiltInSticker(_ sticker: VeritasBuiltInSticker) {
        let sz = sticker.defaultSize
        let pt = defaultCenterInsertionPoint(width: Double(sz.width), height: Double(sz.height))
        let bounded = clampedEmbedRect(
            RectD(x: pt.x, y: pt.y, width: Double(sz.width), height: Double(sz.height)),
            preferredPageIndex: pageIndex(at: Vec2(pt.x + Double(sz.width) * 0.5, pt.y + Double(sz.height) * 0.5))
        )
        pushUndoSnapshot()
        hideNewNoteQuickBar = true
        let obj = StickerObject(
            stickerKind: sticker.rawValue,
            customAssetFilename: nil,
            rect: bounded.rect,
            pageIndex: bounded.pageIndex
        )
        document.stickers.append(obj)
        appendPageIfTouchedLastPage(pageIndex: obj.pageIndex)
        selectedStickerID = obj.id
        document.modifiedAt = Date()
        onSaveDocument(document)
        showToast("Inserted Sticker")
    }

    private func insertCustomSticker(_ custom: VeritasCustomSticker) {
        guard let pngData = try? Data(contentsOf: custom.url),
              let uiImg = UIImage(data: pngData) else { return }
        let assetName = store.importDeduplicatedAssetData(pngData, fileExtension: "png")
        let aspect = Double(uiImg.size.height / max(uiImg.size.width, 1))
        let w = 140.0
        let h = max(48.0, w * aspect)
        let pt = defaultCenterInsertionPoint(width: w, height: h)
        let bounded = clampedEmbedRect(
            RectD(x: pt.x, y: pt.y, width: w, height: h),
            preferredPageIndex: pageIndex(at: Vec2(pt.x + w * 0.5, pt.y + h * 0.5))
        )
        pushUndoSnapshot()
        hideNewNoteQuickBar = true
        let obj = StickerObject(
            stickerKind: "custom",
            customAssetFilename: assetName,
            rect: bounded.rect,
            pageIndex: bounded.pageIndex
        )
        document.stickers.append(obj)
        appendPageIfTouchedLastPage(pageIndex: obj.pageIndex)
        selectedStickerID = obj.id
        document.modifiedAt = Date()
        onSaveDocument(document)
        showToast("Inserted Custom Sticker")
    }

    private func insertMediaEmbed(
        kind: MediaEmbedKind,
        title: String,
        urlString: String?,
        assetFilename: String?,
        thumbFilename: String?
    ) {
        let w = kind == .webArticle ? 360.0 : 360.0
        let h = kind == .webArticle ? 270.0 : 220.0
        let pt = defaultCenterInsertionPoint(width: w, height: h)
        let targetPage = document.layoutMode == .whiteboard
            ? 0
            : pageIndex(at: Vec2(pt.x + w * 0.5, pt.y + h * 0.5))
        let bounded = clampedEmbedRect(
            RectD(x: pt.x, y: pt.y, width: w, height: h),
            preferredPageIndex: targetPage
        )
        pushUndoSnapshot()
        hideNewNoteQuickBar = true
        let emb = MediaEmbedObject(
            kind: kind,
            title: title,
            urlString: urlString,
            assetFilename: assetFilename,
            thumbnailFilename: thumbFilename,
            rect: bounded.rect,
            pageIndex: bounded.pageIndex
        )
        document.mediaEmbeds.append(emb)
        appendPageIfTouchedLastPage(pageIndex: emb.pageIndex)
        selectedMediaEmbedID = emb.id
        document.modifiedAt = Date()
        onSaveDocument(document)
        showToast(kind == .webArticle ? "Embedded Article" : "Embedded Video")
    }

    private func importLocalVideoIntoCurrentNote(url: URL, customTitle: String) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension
            let filename = try store.importDeduplicatedAsset(from: url, fileExtension: ext)
            let dest = store.globalAssetURL(for: filename)
            PDFAndExportManager.cleanupInboxDuplicateIfNeeded(url: url)

            var thumbName: String? = nil
            if let jpg = VeritasVideoThumbnailHelper.generateThumbnailJPEG(for: dest) {
                thumbName = store.importDeduplicatedAssetData(jpg, fileExtension: "jpg")
            }
            let defaultTitle = url.deletingPathExtension().lastPathComponent
            insertMediaEmbed(
                kind: .videoFile,
                title: customTitle.isEmpty ? (defaultTitle.isEmpty ? filename : defaultTitle) : customTitle,
                urlString: nil,
                assetFilename: filename,
                thumbFilename: thumbName
            )
        } catch {
            showToast("Video import failed")
        }
    }

    private func openMediaEmbed(_ embed: MediaEmbedObject) {
        if embed.kind == .webArticle {
            activeWebArticleEmbed = embed
        } else {
            activeVideoEmbed = embed
        }
    }

    private func defaultCenterInsertionPoint(width: Double, height: Double) -> Vec2 {
        let visibleCenter = viewport.viewToCanvas(
            CGPoint(x: max(120, containerSize.width) * 0.5, y: max(120, containerSize.height) * 0.45)
        )
        if document.layoutMode == .whiteboard {
            return Vec2(visibleCenter.x - width * 0.5, visibleCenter.y - height * 0.5)
        }
        let targetPage = max(0, min(currentPageIndex, max(0, document.pages.count - 1)))
        let bounds = pageBoundsRect(forPageIndex: targetPage)
        let raw = RectD(
            x: visibleCenter.x - width * 0.5,
            y: visibleCenter.y - height * 0.5,
            width: width,
            height: height
        )
        let bounded = clampedEmbedRect(raw, preferredPageIndex: targetPage, margin: 16.0).rect
        return Vec2(
            min(max(bounds.x + 16.0, bounded.x), max(bounds.x + 16.0, bounds.maxX - 16.0 - bounded.width)),
            min(max(bounds.y + 16.0, bounded.y), max(bounds.y + 16.0, bounds.maxY - 16.0 - bounded.height))
        )
    }

    private func jumpToCanvasRect(
        _ rect: RectD,
        containerSize overrideSize: CGSize? = nil,
        minimumZoom: CGFloat? = nil,
        animated: Bool = true
    ) {
        let size = overrideSize ?? containerSize
        let targetZoom = minimumZoom.map { min(10.0, max(viewport.zoom, $0)) } ?? viewport.zoom
        let cx = size.width * 0.5 - CGFloat(rect.midX) * targetZoom
        let cy = size.height * 0.45 - CGFloat(rect.midY) * targetZoom
        let targetVP = clampedViewport(
            CanvasViewportTransform(offset: CGPoint(x: cx, y: cy), zoom: targetZoom),
            containerWidth: size.width
        )
        if animated {
            withAnimation(.easeOut(duration: 0.25)) {
                viewport = targetVP
            }
        } else {
            viewport = targetVP
        }
    }

    private func whiteboardPDFRect(for page: VeritasPage) -> RectD {
        RectD(x: page.originX ?? 0.0, y: page.originY ?? 0.0, width: page.width, height: page.height)
    }

    private func canvasRect(forPageAt index: Int) -> RectD {
        guard document.pages.indices.contains(index) else { return .zero }
        let page = document.pages[index]
        if document.layoutMode == .whiteboard {
            return whiteboardPDFRect(for: page)
        }
        var cumY = 0.0
        for i in 0..<index {
            cumY += document.pages[i].height + 16.0
        }
        return RectD(x: 0.0, y: cumY, width: page.width, height: page.height)
    }

    private func handlePDFAnnotationTapIfNeeded(at canvasPt: Vec2) -> Bool {
        for index in document.pages.indices.reversed() {
            let page = document.pages[index]
            guard let filename = page.pdfAssetFilename,
                  let pdfPageIdx = page.pdfPageIndex else { continue }
            let pageRect = canvasRect(forPageAt: index)
            guard pageRect.width > 1, pageRect.height > 1, pageRect.contains(canvasPt) else { continue }

            let pdfURL = PDFAndExportManager.resolveAssetURL(filename: filename, assetDirectory: assetDirectory)
            guard let pdfDoc = PDFDocument(url: pdfURL),
                  let pdfPage = pdfDoc.page(at: pdfPageIdx) else { continue }

            let crop = pdfPage.bounds(for: .cropBox)
            let isRotated = (pdfPage.rotation % 180 != 0)
            let uprightW = max(1.0, Double(isRotated ? crop.height : crop.width))
            let uprightH = max(1.0, Double(isRotated ? crop.width : crop.height))

            let relX = (canvasPt.x - pageRect.x) / pageRect.width
            let relY = (canvasPt.y - pageRect.y) / pageRect.height
            let uprightPt = CGPoint(x: relX * uprightW, y: (1.0 - relY) * uprightH)
            let displayTransform = pdfPage.transform(for: .cropBox)
            let pdfPt = uprightPt.applying(displayTransform.inverted())

            let annotations = pdfPage.annotations
            for ann in annotations.reversed() {
                let annType = (ann.type ?? "").lowercased()
                let isLink = (annType == "link") || (ann.action != nil) || (ann.url != nil) || (ann.destination != nil)
                guard isLink else { continue }
                guard ann.bounds.insetBy(dx: -8, dy: -8).contains(pdfPt) else { continue }

                if let dest = (ann.action as? PDFActionGoTo)?.destination ?? ann.destination,
                   let targetPDFPage = dest.page {
                    let targetPDFIdx = pdfDoc.index(for: targetPDFPage)
                    if targetPDFIdx != NSNotFound,
                       let targetVeritasIdx = document.pages.firstIndex(where: {
                           $0.pdfAssetFilename == filename && $0.pdfPageIndex == targetPDFIdx
                       }) {
                        let destRect = canvasRect(forPageAt: targetVeritasIdx)
                        var targetY = destRect.y
                        let destPt = dest.point
                        if destPt.x.isFinite && destPt.y.isFinite && abs(destPt.y) < 50_000 {
                            let dCrop = targetPDFPage.bounds(for: .cropBox)
                            let dRot = (targetPDFPage.rotation % 180 != 0)
                            let dUprightH = max(1.0, Double(dRot ? dCrop.width : dCrop.height))
                            let dTransformed = destPt.applying(targetPDFPage.transform(for: .cropBox))
                            let relDestY = min(0.92, max(0.0, 1.0 - Double(dTransformed.y) / dUprightH))
                            targetY = destRect.y + relDestY * destRect.height
                        }

                        if document.layoutMode == .whiteboard {
                            let targetFocusRect = RectD(x: destRect.x, y: targetY, width: destRect.width, height: min(destRect.height, 260))
                            jumpToCanvasRect(targetFocusRect)
                        } else {
                            currentPageIndex = targetVeritasIdx
                            let cx = centeredOffsetX(for: containerSize.width)
                            let targetOffsetY = max(76.0, containerSize.height * 0.16) - CGFloat(targetY) * viewport.zoom
                            let targetVP = clampedViewport(
                                CanvasViewportTransform(offset: CGPoint(x: cx, y: targetOffsetY), zoom: viewport.zoom),
                                containerWidth: containerSize.width
                            )
                            withAnimation(.easeOut(duration: 0.26)) {
                                viewport = targetVP
                            }
                        }
                        showToast("Jumped to Page \(targetVeritasIdx + 1)")
                        return true
                    }
                }

                if let url = (ann.action as? PDFActionURL)?.url ?? ann.url {
                    UIApplication.shared.open(url)
                    return true
                }
            }
        }
        return false
    }

    @ViewBuilder
    private var whiteboardPDFOverlaysLayer: some View {
        if document.layoutMode == .whiteboard {
            ForEach(document.pages.filter { $0.pdfAssetFilename != nil }, id: \.id) { page in
                let isSel = (selectedWhiteboardPDFPageID == page.id)
                let committed = committedWhiteboardPDFOverrides[page.id]
                let isLassoMoving = committed == nil && Set(lassoSelectedPDFPageIDs).contains(page.id)
                if isSel || isLassoMoving {
                    let baseRect = (liveWhiteboardPDFRect?.id == page.id)
                        ? liveWhiteboardPDFRect!.rect
                        : (committed ?? whiteboardPDFRect(for: page))
                    let dxCanvas = isLassoMoving ? lassoDragTranslationCanvas.x : 0
                    let dyCanvas = isLassoMoving ? lassoDragTranslationCanvas.y : 0
                    let tl = viewport.canvasToView(Vec2(baseRect.x + dxCanvas, baseRect.y + dyCanvas))
                    let w = max(60, CGFloat(baseRect.width) * viewport.zoom)
                    let h = max(60, CGFloat(baseRect.height) * viewport.zoom)

                    ZStack {
                        if isSel {
                            Color.white.opacity(0.001)
                                .contentShape(Rectangle())
                                .gesture(
                                    DragGesture(minimumDistance: 2, coordinateSpace: .named("EditorCanvasSpace"))
                                        .onChanged { val in
                                            if pdfDragStartRect == nil {
                                                pushUndoSnapshot()
                                                pdfDragStartRect = whiteboardPDFRect(for: page)
                                            }
                                            guard let startR = pdfDragStartRect else { return }
                                            liveWhiteboardPDFRect = (
                                                id: page.id,
                                                rect: RectD(
                                                    x: startR.x + Double(val.translation.width / viewport.zoom),
                                                    y: startR.y + Double(val.translation.height / viewport.zoom),
                                                    width: startR.width,
                                                    height: startR.height
                                                )
                                            )
                                        }
                                        .onEnded { _ in
                                            var tx = Transaction()
                                            tx.disablesAnimations = true
                                            withTransaction(tx) {
                                                if let fin = liveWhiteboardPDFRect, fin.id == page.id,
                                                   let idx = document.pages.firstIndex(where: { $0.id == page.id }) {
                                                    committedWhiteboardPDFOverrides[page.id] = fin.rect
                                                    document.pages[idx].originX = fin.rect.x
                                                    document.pages[idx].originY = fin.rect.y
                                                    document.modifiedAt = Date()
                                                }
                                                pdfDragStartRect = nil
                                                liveWhiteboardPDFRect = nil
                                            }
                                            onSaveDocument(document)
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                                                committedWhiteboardPDFOverrides.removeValue(forKey: page.id)
                                            }
                                        }
                                )
                                .simultaneousGesture(
                                    LongPressGesture(minimumDuration: 0.48, maximumDistance: 14)
                                        .onEnded { _ in
                                            selectedWhiteboardPDFPageID = page.id
                                            longPressCanvasMenuPoint = Vec2(
                                                baseRect.midX,
                                                max(baseRect.y + 32, baseRect.midY - min(baseRect.height * 0.2, 60))
                                            )
                                        }
                                )
                                .onTapGesture {
                                    selectedWhiteboardPDFPageID = nil
                                }
                        }

                        Rectangle()
                            .stroke(palette.accentBlue, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                            .allowsHitTesting(false)

                        if isSel {
                            whiteboardPDFResizeHandles(page: page, width: w, height: h)
                        }
                    }
                    .frame(width: w, height: h)
                    .allowsHitTesting(isSel)
                    .position(x: tl.x + w * 0.5, y: tl.y + h * 0.5)
                }
            }
        }
    }

    @ViewBuilder
    private func whiteboardPDFResizeHandles(page: VeritasPage, width: CGFloat, height: CGFloat) -> some View {
        let corners: [(CGFloat, CGFloat)] = [(0, 0), (1, 0), (0, 1), (1, 1)]
        ForEach(0..<corners.count, id: \.self) { i in
            let corner = corners[i]
            ZStack {
                Color.clear
                    .frame(width: 48, height: 48)
                    .contentShape(Rectangle())
                Circle()
                    .fill(Color.white)
                    .overlay(Circle().stroke(palette.accentBlue, lineWidth: 2.2))
                    .frame(width: 18, height: 18)
                    .shadow(color: .black.opacity(0.20), radius: 2, y: 1)
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named("EditorCanvasSpace"))
                    .onChanged { val in
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
                        if pdfDragStartRect == nil {
                            pushUndoSnapshot()
                            pdfDragStartRect = whiteboardPDFRect(for: page)
                        }
                        guard let base = pdfDragStartRect else { return }
                        let dx = Double(val.translation.width / viewport.zoom)
                        let aspect = base.height / max(base.width, 1.0)
                        let signedDx = corner.0 == 0 ? -dx : dx
                        let newW = max(120.0, base.width + signedDx)
                        let newH = max(120.0, newW * aspect)
                        let newX = corner.0 == 0 ? (base.maxX - newW) : base.x
                        let newY = corner.1 == 0 ? (base.maxY - newH) : base.y
                        liveWhiteboardPDFRect = (id: page.id, rect: RectD(x: newX, y: newY, width: newW, height: newH))
                    }
                    .onEnded { _ in
                        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
                        var tx = Transaction()
                        tx.disablesAnimations = true
                        withTransaction(tx) {
                            if let fin = liveWhiteboardPDFRect, fin.id == page.id,
                               let idx = document.pages.firstIndex(where: { $0.id == page.id }) {
                                committedWhiteboardPDFOverrides[page.id] = fin.rect
                                document.pages[idx].originX = fin.rect.x
                                document.pages[idx].originY = fin.rect.y
                                document.pages[idx].width = fin.rect.width
                                document.pages[idx].height = fin.rect.height
                                document.modifiedAt = Date()
                            }
                            pdfDragStartRect = nil
                            liveWhiteboardPDFRect = nil
                        }
                        onSaveDocument(document)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                            committedWhiteboardPDFOverrides.removeValue(forKey: page.id)
                        }
                    }
            )
            .position(x: corner.0 * width, y: corner.1 * height)
        }
    }

    private func whiteboardPDFSelectedActionPill(pageID: UUID) -> some View {
        let current = document.pages.first(where: { $0.id == pageID })
        return HStack(spacing: 12) {
            Text("PDF Page \((current?.pdfPageIndex ?? 0) + 1)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.primaryText)

            Button {
                guard let current else { return }
                pushUndoSnapshot()
                var copy = current
                copy.id = UUID()
                copy.index = document.pages.count
                copy.originX = (current.originX ?? 0.0) + 28.0
                copy.originY = (current.originY ?? 0.0) + 28.0
                document.pages.append(copy)
                selectedWhiteboardPDFPageID = copy.id
                document.modifiedAt = Date()
                onSaveDocument(document)
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.plain)

            Button("Delete", role: .destructive) {
                pushUndoSnapshot()
                document.pages.removeAll { $0.id == pageID }
                for i in document.pages.indices { document.pages[i].index = i }
                selectedWhiteboardPDFPageID = nil
                ocrIndexer.removeNotePagesFrom(noteID: document.id, startingAt: document.pages.count)
                document.modifiedAt = Date()
                onSaveDocument(document)
            }
            .font(.caption.weight(.semibold))

            Button("Done") {
                selectedWhiteboardPDFPageID = nil
                onSaveDocument(document)
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(radius: 8)
        .padding(.bottom, 6)
    }

    private func isPaperCanvasSticker(_ sticker: StickerObject) -> Bool {
        StickerMiniCanvasAttachmentHelper.isPaperCanvasSticker(sticker)
    }

    private func owningPaperSticker(for point: Vec2, pageIndex: Int) -> StickerObject? {
        StickerMiniCanvasAttachmentHelper.owningPaperSticker(
            for: point,
            pageIndex: pageIndex,
            in: document.stickers,
            layoutMode: document.layoutMode
        )
    }

    private func attachedStrokeIDs(for stickerIDs: Set<UUID>) -> Set<UUID> {
        guard !stickerIDs.isEmpty else { return [] }
        return Set(document.strokes.compactMap { st in
            guard let pid = st.parentStickerID, stickerIDs.contains(pid) else { return nil }
            return st.id
        })
    }

    private func attachedShapeIDs(for stickerIDs: Set<UUID>) -> Set<UUID> {
        guard !stickerIDs.isEmpty else { return [] }
        return Set(document.shapes.compactMap { sh in
            guard let pid = sh.parentStickerID, stickerIDs.contains(pid) else { return nil }
            return sh.id
        })
    }

    private func attachedTextBoxIDs(for stickerIDs: Set<UUID>) -> Set<UUID> {
        guard !stickerIDs.isEmpty else { return [] }
        return Set(document.textBoxes.compactMap { tb in
            guard let pid = tb.parentStickerID, stickerIDs.contains(pid) else { return nil }
            return tb.id
        })
    }

    private func hasAttachedMiniCanvasItems(stickerID: UUID) -> Bool {
        document.strokes.contains { $0.parentStickerID == stickerID } ||
        document.shapes.contains { $0.parentStickerID == stickerID } ||
        document.textBoxes.contains { $0.parentStickerID == stickerID }
    }

    private var lassoHasDetachableMiniCanvasItems: Bool {
        let sSet = Set(lassoSelectedStrokeIDs)
        let shSet = Set(lassoSelectedShapeIDs)
        let tbSet = Set(lassoSelectedTextBoxIDs)
        let stSet = Set(lassoSelectedStickerIDs)
        return document.strokes.contains { $0.parentStickerID != nil && (sSet.contains($0.id) || $0.parentStickerID.map { stSet.contains($0) } == true) } ||
               document.shapes.contains { $0.parentStickerID != nil && (shSet.contains($0.id) || $0.parentStickerID.map { stSet.contains($0) } == true) } ||
               document.textBoxes.contains { $0.parentStickerID != nil && (tbSet.contains($0.id) || $0.parentStickerID.map { stSet.contains($0) } == true) }
    }

    private func detachMiniCanvasItems(fromStickerID stickerID: UUID) {
        pushUndoSnapshot()
        for i in document.strokes.indices where document.strokes[i].parentStickerID == stickerID {
            document.strokes[i].parentStickerID = nil
        }
        for i in document.shapes.indices where document.shapes[i].parentStickerID == stickerID {
            document.shapes[i].parentStickerID = nil
        }
        for i in document.textBoxes.indices where document.textBoxes[i].parentStickerID == stickerID {
            document.textBoxes[i].parentStickerID = nil
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
        showToast("Detached items from sticker — now independent")
    }

    private func detachLassoMiniCanvasItems() {
        pushUndoSnapshot()
        let sSet = Set(lassoSelectedStrokeIDs)
        let shSet = Set(lassoSelectedShapeIDs)
        let tbSet = Set(lassoSelectedTextBoxIDs)
        let stSet = Set(lassoSelectedStickerIDs)
        for i in document.strokes.indices {
            guard let pid = document.strokes[i].parentStickerID else { continue }
            if sSet.contains(document.strokes[i].id) || stSet.contains(pid) {
                document.strokes[i].parentStickerID = nil
            }
        }
        for i in document.shapes.indices {
            guard let pid = document.shapes[i].parentStickerID else { continue }
            if shSet.contains(document.shapes[i].id) || stSet.contains(pid) {
                document.shapes[i].parentStickerID = nil
            }
        }
        for i in document.textBoxes.indices {
            guard let pid = document.textBoxes[i].parentStickerID else { continue }
            if tbSet.contains(document.textBoxes[i].id) || stSet.contains(pid) {
                document.textBoxes[i].parentStickerID = nil
            }
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
        showToast("Detached from sticker")
    }

    private func commitDirectStickerChildDrag(stickerID: UUID, delta d: Vec2) {
        guard abs(d.x) > 0.05 || abs(d.y) > 0.05 else { return }
        var strokesChanged = false
        for i in document.strokes.indices where document.strokes[i].parentStickerID == stickerID {
            strokesChanged = true
            for j in document.strokes[i].segments.indices {
                document.strokes[i].segments[j].p0 = document.strokes[i].segments[j].p0 + d
                document.strokes[i].segments[j].cp1 = document.strokes[i].segments[j].cp1 + d
                document.strokes[i].segments[j].cp2 = document.strokes[i].segments[j].cp2 + d
                document.strokes[i].segments[j].p1 = document.strokes[i].segments[j].p1 + d
            }
            document.strokes[i].recomputeBounds()
        }
        var shapeOv: [UUID: ShapeObject] = lassoCommittedShapeOverrides
        for i in document.shapes.indices where document.shapes[i].parentStickerID == stickerID && !document.shapes[i].isLocked {
            document.shapes[i].rect.x += d.x
            document.shapes[i].rect.y += d.y
            if let ls = document.shapes[i].lineStart, let le = document.shapes[i].lineEnd {
                document.shapes[i].lineStart = ls + d
                document.shapes[i].lineEnd = le + d
            }
            if let cp = document.shapes[i].controlPoint {
                document.shapes[i].controlPoint = cp + d
            }
            for eIdx in document.shapes[i].erasedPaths.indices {
                document.shapes[i].erasedPaths[eIdx].points = document.shapes[i].erasedPaths[eIdx].points.map { $0 + d }
            }
            shapeOv[document.shapes[i].id] = document.shapes[i]
        }
        lassoCommittedShapeOverrides = shapeOv

        var boxOv: [UUID: RectD] = committedTextBoxOverrides
        for i in document.textBoxes.indices where document.textBoxes[i].parentStickerID == stickerID && !document.textBoxes[i].isLocked {
            document.textBoxes[i].rect.x += d.x
            document.textBoxes[i].rect.y += d.y
            boxOv[document.textBoxes[i].id] = document.textBoxes[i].rect
        }
        committedTextBoxOverrides = boxOv
        if strokesChanged {
            spatialIndex.rebuild(from: document.strokes)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            for id in shapeOv.keys { lassoCommittedShapeOverrides.removeValue(forKey: id) }
            for id in boxOv.keys { committedTextBoxOverrides.removeValue(forKey: id) }
        }
    }

    private func stickerSelectedActionPill(stickerID: UUID) -> some View {
        let currentSticker = document.stickers.first(where: { $0.id == stickerID })
        let hasAttached = hasAttachedMiniCanvasItems(stickerID: stickerID)
        return HStack(spacing: 12) {
            Text(currentSticker.map { isPaperCanvasSticker($0) } == true ? "Paper Sticker" : "Sticker")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.primaryText)

            if hasAttached {
                Button {
                    detachMiniCanvasItems(fromStickerID: stickerID)
                } label: {
                    Label("Detach Text", systemImage: "rectangle.on.rectangle.slash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.orange.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Menu {
                if hasAttached {
                    Button("Ungroup / Detach Text") {
                        detachMiniCanvasItems(fromStickerID: stickerID)
                    }
                    Divider()
                }
                Button((currentSticker?.isLocked ?? false) ? "Unlock Sticker" : "Lock Sticker") {
                    guard let i = document.stickers.firstIndex(where: { $0.id == stickerID }) else { return }
                    pushUndoSnapshot()
                    document.stickers[i].isLocked.toggle()
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                Divider()
                layerOrderingMenuContent { action in
                    pushUndoSnapshot()
                    applyUnifiedLayerOrder(selectedStickerIDs: [stickerID], action: action)
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.pillIcon)
            }
            Button("Delete", role: .destructive) {
                pushUndoSnapshot()
                document.stickers.removeAll { $0.id == stickerID }
                document.strokes.removeAll { $0.parentStickerID == stickerID }
                document.shapes.removeAll { $0.parentStickerID == stickerID }
                document.textBoxes.removeAll { $0.parentStickerID == stickerID }
                spatialIndex.rebuild(from: document.strokes)
                selectedStickerID = nil
                document.modifiedAt = Date()
                onSaveDocument(document)
            }
            .font(.caption.weight(.semibold))
            Button("Done") {
                selectedStickerID = nil
                onSaveDocument(document)
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(radius: 8)
        .padding(.bottom, 6)
    }

    private func mediaEmbedSelectedActionPill(embedID: UUID) -> some View {
        let current = document.mediaEmbeds.first(where: { $0.id == embedID })
        return HStack(spacing: 12) {
            Text(current?.kind == .webArticle ? "Web Article" : "Video")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.primaryText)
            if let current {
                Button("Open") {
                    openMediaEmbed(current)
                }
                .font(.caption.weight(.semibold))
            }
            Menu {
                Button((current?.isLocked ?? false) ? "Unlock Card" : "Lock Card") {
                    guard let i = document.mediaEmbeds.firstIndex(where: { $0.id == embedID }) else { return }
                    pushUndoSnapshot()
                    document.mediaEmbeds[i].isLocked.toggle()
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
                Divider()
                layerOrderingMenuContent { action in
                    pushUndoSnapshot()
                    applyUnifiedLayerOrder(selectedMediaIDs: [embedID], action: action)
                    document.modifiedAt = Date()
                    onSaveDocument(document)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(palette.pillIcon)
            }
            Button("Delete", role: .destructive) {
                pushUndoSnapshot()
                NotificationCenter.default.post(name: .veritasStopMediaEmbed, object: Set([embedID]))
                document.mediaEmbeds.removeAll { $0.id == embedID }
                selectedMediaEmbedID = nil
                document.modifiedAt = Date()
                onSaveDocument(document)
            }
            .font(.caption.weight(.semibold))
            Button("Done") {
                selectedMediaEmbedID = nil
                onSaveDocument(document)
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(radius: 8)
        .padding(.bottom, 6)
    }

    private func dismissPrimaryEditor() {
        if audioManager.isRecording, let track = audioManager.stopRecording() {
            document.audioTracks.append(track)
            document.modifiedAt = Date()
        }
        syncLastViewportToDocument(size: containerSize)
        didExplicitlyDismiss = true
        onSaveDocument(document)
        onDismissWithDocument(document)
    }

    private var noteSwitcherDrawerOverlay: some View {
        let liveSummaries = (store.loadManifestOrBootstrap().summaries.isEmpty ? allSummaries : store.loadManifestOrBootstrap().summaries)
            .sorted { $0.modifiedAt > $1.modifiedAt }
        return HStack {
            MultiNoteSwitcherDrawer(
                summaries: liveSummaries,
                currentPrimaryID: document.id,
                secondaryNoteID: secondaryDocument?.id,
                palette: palette,
                onOpenPrimary: { chosenID in
                    if chosenID == document.id {
                        showNoteSwitcher = false
                        return
                    }
                    if let sec = secondaryDocument, sec.id == chosenID {
                        let oldPri = document
                        onSaveDocument(oldPri)
                        try? store.saveDocument(sec)
                        undoStack.removeAll()
                        redoStack.removeAll()
                        canSplitUndo = false
                        canSplitRedo = false
                        clearLassoSelection()
                        document = sec
                        secondaryDocument = oldPri
                        focusedSplitPaneIsSecondary = false
                        spatialIndex.rebuild(from: document.strokes)
                        ocrIndexer.indexEntireDocument(document)
                        showNoteSwitcher = false
                        return
                    }
                    if let loaded = try? store.loadDocument(id: chosenID) {
                        onSaveDocument(document)
                        undoStack.removeAll()
                        redoStack.removeAll()
                        clearLassoSelection()
                        selectedShapeID = nil
                        selectedTextBoxID = nil
                        selectedImageID = nil
                        selectedStickerID = nil
                        selectedMediaEmbedID = nil
                        selectedWhiteboardPDFPageID = nil
                        document = loaded
                        focusedSplitPaneIsSecondary = false
                        spatialIndex.rebuild(from: document.strokes)
                        ocrIndexer.indexEntireDocument(document)
                        showNoteSwitcher = false
                    }
                },
                onOpenSecondary: { chosenID in
                    if chosenID == document.id {
                        showToast("Note is already open on the left side")
                        return
                    }
                    if let loaded = try? store.loadDocument(id: chosenID) {
                        canSplitUndo = false
                        canSplitRedo = false
                        secondaryDocument = loaded
                        focusedSplitPaneIsSecondary = true
                        showNoteSwitcher = false
                    }
                },
                onCloseSecondary: {
                    if let sec = secondaryDocument {
                        try? store.saveDocument(sec)
                    }
                    secondaryDocument = nil
                },
                onDismiss: { showNoteSwitcher = false }
            )
            Spacer()
        }
        .background(Color.black.opacity(0.24).ignoresSafeArea().onTapGesture { showNoteSwitcher = false })
        .transition(.move(edge: .leading))
        .zIndex(40)
    }

    private func insertTableAtViewportCenter(at optionalCanvasPoint: Vec2? = nil) {
        let center = optionalCanvasPoint ?? viewport.viewToCanvas(CGPoint(x: containerSize.width * 0.5, y: containerSize.height * 0.45))
        let rawRect = RectD(x: center.x - 160, y: center.y - 60, width: 320, height: 120)
        let clamped = clampedEmbedRect(rawRect)
        pushUndoSnapshot()
        hideNewNoteQuickBar = true
        let tbl = VeritasTableObject(
            rect: clamped.rect,
            rows: 3,
            columns: 3,
            pageIndex: clamped.pageIndex
        )
        document.tables.append(tbl)
        selectedTableID = tbl.id
        editingTableCell = VeritasTableCellSelection(tableID: tbl.id, row: 0, col: 0)
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private var activeCompassStrokeTool: InkToolKind {
        switch activeTool {
        case .pencil: return .pencil
        case .highlighter: return .highlighter
        case .fountain: return .fountain
        case .calligraphy: return .calligraphy
        default: return .pen
        }
    }

    private var compassOverlayLayer: some View {
        CompassOverlayView(
            isPresented: $showCompassOverlay,
            centerCanvas: $compassCenterCanvas,
            radiusCanvas: $compassRadiusCanvas,
            viewport: viewport,
            strokeTool: activeCompassStrokeTool,
            strokeColor: activeStrokeColor,
            strokeWidth: activeStrokeWidth,
            dashPattern: styleState.dashPattern,
            isDarkPaper: document.paperColor.isDarkPaper,
            contentMatchesTheme: settings.contentMatchesTheme,
            pageIndex: pageIndex(at: compassCenterCanvas),
            palette: palette,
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
    private func auxiliaryOverlaysLayer(containerSize: CGSize) -> some View {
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
                    .padding(.top, 58)
                    .padding(.trailing, 18)
                }
                Spacer()
            }
            .zIndex(47)
        }

        if showCalculator {
            FloatingCalculatorView(
                isPresented: $showCalculator,
                palette: palette
            )
            .zIndex(48)
        }
    }

    private func insertMindMapAtViewportCenter(at optionalCanvasPoint: Vec2? = nil) {
        let center = optionalCanvasPoint ?? viewport.viewToCanvas(CGPoint(x: containerSize.width * 0.5, y: containerSize.height * 0.45))
        let pIdx = pageIndex(at: center)
        pushUndoSnapshot()
        hideNewNoteQuickBar = true
        let map = VeritasMindMapObject.starterMap(centeredAt: center, pageIndex: pIdx)
        document.mindMaps.append(map)
        if let root = map.nodes.first(where: { $0.parentId == nil }) {
            selectedMindMapNodeRef = VeritasMindMapNodeSelection(mapID: map.id, nodeID: root.id)
        }
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func createAndEditPin(at canvasPoint: Vec2) {
        let pIdx = pageIndex(at: canvasPoint)
        pushUndoSnapshot()
        let nextNum = document.pins.count + 1
        let pin = VeritasPinObject(
            title: "Pin \(nextNum)",
            showTitle: false,
            iconName: "pin.fill",
            color: ColorRGBA(hex: "#F59E0B"),
            position: canvasPoint,
            zoomLock: false,
            savedZoom: Double(viewport.zoom),
            pageIndex: pIdx
        )
        document.pins.append(pin)
        editingPinID = pin.id
        document.modifiedAt = Date()
        onSaveDocument(document)
    }

    private func jumpToCanvasPin(_ pin: VeritasPinObject, containerSize: CGSize) {
        let targetZoom = pin.zoomLock ? CGFloat(min(max(pin.savedZoom, 0.25), 5.0)) : viewport.zoom
        let anchorXFrac: CGFloat
        let anchorYFrac: CGFloat
        switch pin.jumpAnchorRaw {
        case 0: // Top Left
            anchorXFrac = 0.20
            anchorYFrac = 0.22
        case 2: // Top Center
            anchorXFrac = 0.50
            anchorYFrac = 0.22
        default: // Center
            anchorXFrac = 0.50
            anchorYFrac = 0.45
        }
        let ox = containerSize.width * anchorXFrac - CGFloat(pin.position.x) * targetZoom
        let oy = containerSize.height * anchorYFrac - CGFloat(pin.position.y) * targetZoom
        withAnimation(.easeInOut(duration: 0.28)) {
            viewport = clampedViewport(
                CanvasViewportTransform(offset: CGPoint(x: ox, y: oy), zoom: targetZoom),
                containerWidth: containerSize.width
            )
        }
        if document.layoutMode != .whiteboard {
            currentPageIndex = pageIndex(at: pin.position)
        }
    }

    private func primaryLongPressTagTarget(at canvasPt: Vec2) -> LongPressTagTarget? {
        if let id = selectedImageID, document.images.contains(where: { $0.id == id }) {
            return .image(id)
        }
        if let id = selectedStickerID, document.stickers.contains(where: { $0.id == id }) {
            return .sticker(id)
        }
        if let id = selectedMediaEmbedID, document.mediaEmbeds.contains(where: { $0.id == id }) {
            return .media(id)
        }
        if let id = selectedWhiteboardPDFPageID, document.pages.contains(where: { $0.id == id && $0.pdfAssetFilename != nil }) {
            return .page(id)
        }
        if document.layoutMode != .whiteboard {
            let pIdx = pageIndex(at: canvasPt)
            if document.pages.indices.contains(pIdx) {
                return .page(document.pages[pIdx].id)
            }
        }
        return nil
    }

    private func longPressTagsForTarget(_ target: LongPressTagTarget) -> [String] {
        switch target {
        case .page(let id): return document.pages.first(where: { $0.id == id })?.tags ?? []
        case .image(let id): return document.images.first(where: { $0.id == id })?.tags ?? []
        case .sticker(let id): return document.stickers.first(where: { $0.id == id })?.tags ?? []
        case .media(let id): return document.mediaEmbeds.first(where: { $0.id == id })?.tags ?? []
        }
    }

    private func toggleLongPressTag(_ raw: String, target: LongPressTagTarget) {
        guard let normalized = VeritasLibraryStore.normalizePageTag(raw) else { return }
        pushUndoSnapshot()
        var changed = false
        switch target {
        case .page(let id):
            if let i = document.pages.firstIndex(where: { $0.id == id }) {
                if let e = document.pages[i].tags.firstIndex(of: normalized) { document.pages[i].tags.remove(at: e) }
                else { document.pages[i].tags.append(normalized) }
                changed = true
            }
        case .image(let id):
            if let i = document.images.firstIndex(where: { $0.id == id }) {
                if let e = document.images[i].tags.firstIndex(of: normalized) { document.images[i].tags.remove(at: e) }
                else { document.images[i].tags.append(normalized) }
                changed = true
            }
        case .sticker(let id):
            if let i = document.stickers.firstIndex(where: { $0.id == id }) {
                if let e = document.stickers[i].tags.firstIndex(of: normalized) { document.stickers[i].tags.remove(at: e) }
                else { document.stickers[i].tags.append(normalized) }
                changed = true
            }
        case .media(let id):
            if let i = document.mediaEmbeds.firstIndex(where: { $0.id == id }) {
                if let e = document.mediaEmbeds[i].tags.firstIndex(of: normalized) { document.mediaEmbeds[i].tags.remove(at: e) }
                else { document.mediaEmbeds[i].tags.append(normalized) }
                changed = true
            }
        }
        guard changed else { return }
        document.modifiedAt = Date()
        onSaveDocument(document)
        NotificationCenter.default.post(name: .veritasPageTagsDidChange, object: document.id)
    }

    @ViewBuilder
    private func longPressTagPopoverView(for target: LongPressTagTarget) -> some View {
        let currentTags = longPressTagsForTarget(target)
        let presets = ["#formula", "#exam", "#doubt", "#important", "#definition", "#review"]
        let heading: String = {
            switch target {
            case .page: return "Page Tags"
            case .image: return "Image Tags"
            case .sticker: return "Sticker Tags"
            case .media: return "Media Tags"
            }
        }()
        VStack(alignment: .leading, spacing: 10) {
            Text(heading)
                .font(.headline)
                .foregroundStyle(palette.primaryText)
            HStack(spacing: 6) {
                TextField("#custom_tag", text: $longPressCustomTagDraft)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.done)
                    .onSubmit {
                        if let norm = VeritasLibraryStore.normalizePageTag(longPressCustomTagDraft),
                           !currentTags.contains(norm) {
                            toggleLongPressTag(norm, target: target)
                        }
                        longPressCustomTagDraft = ""
                    }
                Button("Add") {
                    if let norm = VeritasLibraryStore.normalizePageTag(longPressCustomTagDraft),
                       !currentTags.contains(norm) {
                        toggleLongPressTag(norm, target: target)
                    }
                    longPressCustomTagDraft = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(VeritasLibraryStore.normalizePageTag(longPressCustomTagDraft) == nil)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                ForEach(presets, id: \.self) { tag in
                    let active = currentTags.contains(tag)
                    Button {
                        toggleLongPressTag(tag, target: target)
                    } label: {
                        Text(tag)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(active ? palette.accentBadgeForeground : palette.primaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(active ? palette.accentBadgeBackground : palette.cardBackground, in: Capsule())
                            .overlay(Capsule().stroke(palette.cardBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            let customCurrent = currentTags.filter { !presets.contains($0) }
            if !customCurrent.isEmpty {
                Divider()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(customCurrent, id: \.self) { tag in
                            Button {
                                toggleLongPressTag(tag, target: target)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(tag)
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accentBadgeForeground)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(palette.accentBadgeBackground, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 280)
    }

    private func longPressCanvasActionBar(at canvasPt: Vec2, containerSize: CGSize) -> some View {
        let pt = viewport.canvasToView(canvasPt)
        let clampedX = min(max(130, pt.x), max(130, containerSize.width - 130))
        let clampedY = max(72, pt.y - 46)
        let tagTarget = primaryLongPressTagTarget(at: canvasPt)
        return HStack(spacing: 12) {
            if copiedLassoPayload != nil || copiedTextBoxPayload != nil {
                Button {
                    longPressCanvasMenuPoint = nil
                    pasteClipboardAtCanvasPoint(canvasPt)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "doc.on.clipboard")
                        Text("Paste").font(.system(size: 10, weight: .semibold))
                    }
                }
                .buttonStyle(.plain)
            }

            if VeritasEditorClipboard.shared.linkedExcerptPayload != nil {
                Button {
                    longPressCanvasMenuPoint = nil
                    pasteLinkedExcerptInPrimary(at: canvasPt)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "arrow.down.doc.fill")
                        Text("Excerpt").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(palette.backlinkTint)
                }
                .buttonStyle(.plain)
            }

            if let tagTarget {
                let tagCount = longPressTagsForTarget(tagTarget).count
                Button {
                    longPressCustomTagDraft = ""
                    longPressTagTarget = (longPressTagTarget == tagTarget) ? nil : tagTarget
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: tagCount > 0 ? "number.circle.fill" : "number")
                        Text("Tag").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(tagCount > 0 ? palette.backlinkTint : palette.primaryText)
                }
                .buttonStyle(.plain)
                .popover(isPresented: Binding(
                    get: { longPressTagTarget == tagTarget },
                    set: { if !$0 && longPressTagTarget == tagTarget { longPressTagTarget = nil } }
                )) {
                    longPressTagPopoverView(for: tagTarget)
                }
            }

            Button {
                longPressCanvasMenuPoint = nil
                createAndEditPin(at: canvasPt)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "pin.fill")
                    Text("Pin").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.plain)

            Button {
                longPressCanvasMenuPoint = nil
                insertTableAtViewportCenter(at: canvasPt)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "tablecells")
                    Text("Table").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.plain)

            Button {
                longPressCanvasMenuPoint = nil
                insertMindMapAtViewportCenter(at: canvasPt)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                    Text("Mind Map").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.plain)

            Button {
                longPressCanvasMenuPoint = nil
                handleTapTextCanvas(at: canvasPt)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "textformat")
                    Text("Text").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.plain)

            Button {
                longPressCanvasMenuPoint = nil
                // This menu lives on the primary pane: never let a stale
                // secondary-targeting flag route these inserts to the other pane.
                splitActionTargetsSecondary = false
                showInsertActionDialog = true
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "photo.on.rectangle")
                    Text("Media").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.plain)

            Button {
                longPressCanvasMenuPoint = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(4)
            }
            .buttonStyle(.plain)
        }
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(palette.primaryText)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.24), radius: 10, y: 4)
        .position(x: clampedX, y: clampedY)
    }

    private func exportVectorPDFToShareSheet(fromSecondary: Bool = false) {
        let targetDoc = (fromSecondary ? secondaryDocument : nil) ?? document
        let targetDir = (fromSecondary && secondaryDocument != nil) ? store.assetDirectory(for: targetDoc.id) : assetDirectory
        let data = PDFAndExportManager.exportVectorPDF(
            document: targetDoc,
            assetDirectory: targetDir,
            contentMatchesTheme: settings.contentMatchesTheme
        )
        let safeTitle = targetDoc.title.replacingOccurrences(of: "/", with: "-")
        let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeTitle).pdf")
        do {
            try data.write(to: outURL, options: .atomic)
            sharePDFURL = outURL
        } catch {
            showToast("Export failed")
        }
    }

    private func exportVeritasNoteToShareSheet(fromSecondary: Bool = false) {
        let targetDoc = (fromSecondary ? secondaryDocument : nil) ?? document
        let targetDir = (fromSecondary && secondaryDocument != nil) ? store.assetDirectory(for: targetDoc.id) : assetDirectory
        do {
            let data = try PDFAndExportManager.exportVeritasArchive(document: targetDoc, assetDirectory: targetDir)
            let safeTitle = targetDoc.title.replacingOccurrences(of: "/", with: "-")
            let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeTitle).veritas")
            try data.write(to: outURL, options: .atomic)
            sharePDFURL = outURL
        } catch {
            showToast("Veritas export failed")
        }
    }

    private enum LayerOrderAction {
        case bringForward, bringToFront, sendBackward, sendToBack
    }

    private enum UnifiedLayerSlotKind {
        case shape(Int)
        case image(Int)
        case sticker(Int)
        case ink
        case media(Int)
        case textBox(Int)
    }

    private func applyUnifiedLayerOrder(
        selectedStrokeIDs: Set<UUID> = [],
        selectedShapeIDs: Set<UUID> = [],
        selectedTextBoxIDs: Set<UUID> = [],
        selectedImageIDs: Set<UUID> = [],
        selectedStickerIDs: Set<UUID> = [],
        selectedMediaIDs: Set<UUID> = [],
        action: LayerOrderAction
    ) {
        if !selectedStrokeIDs.isEmpty {
            reorderItems(&document.strokes, selectedIDs: selectedStrokeIDs, action: action)
        }
        if !selectedShapeIDs.isEmpty {
            reorderItems(&document.shapes, selectedIDs: selectedShapeIDs, action: action)
        }
        if !selectedTextBoxIDs.isEmpty {
            reorderItems(&document.textBoxes, selectedIDs: selectedTextBoxIDs, action: action)
        }
        if !selectedImageIDs.isEmpty {
            reorderItems(&document.images, selectedIDs: selectedImageIDs, action: action)
        }
        if !selectedStickerIDs.isEmpty {
            reorderItems(&document.stickers, selectedIDs: selectedStickerIDs, action: action)
        }
        if !selectedMediaIDs.isEmpty {
            reorderItems(&document.mediaEmbeds, selectedIDs: selectedMediaIDs, action: action)
        }

        struct LayerNode {
            let kind: UnifiedLayerSlotKind
            let zOrder: Double
            let tieGroup: Int
            let arrayIndex: Int
            let isSelected: Bool
        }

        var nodes: [LayerNode] = []
        nodes.reserveCapacity(
            document.shapes.count + document.images.count + document.stickers.count +
            document.mediaEmbeds.count + document.textBoxes.count + 1
        )
        for i in document.images.indices {
            nodes.append(LayerNode(
                kind: .image(i),
                zOrder: document.images[i].zOrder,
                tieGroup: 0,
                arrayIndex: i,
                isSelected: selectedImageIDs.contains(document.images[i].id)
            ))
        }
        for i in document.stickers.indices {
            nodes.append(LayerNode(
                kind: .sticker(i),
                zOrder: document.stickers[i].zOrder,
                tieGroup: 1,
                arrayIndex: i,
                isSelected: selectedStickerIDs.contains(document.stickers[i].id)
            ))
        }
        for i in document.shapes.indices {
            nodes.append(LayerNode(
                kind: .shape(i),
                zOrder: document.shapes[i].zOrder,
                tieGroup: 2,
                arrayIndex: i,
                isSelected: selectedShapeIDs.contains(document.shapes[i].id)
            ))
        }
        nodes.append(LayerNode(
            kind: .ink,
            zOrder: document.inkZOrder,
            tieGroup: 3,
            arrayIndex: 0,
            isSelected: !selectedStrokeIDs.isEmpty
        ))
        for i in document.mediaEmbeds.indices {
            nodes.append(LayerNode(
                kind: .media(i),
                zOrder: document.mediaEmbeds[i].zOrder,
                tieGroup: 4,
                arrayIndex: i,
                isSelected: selectedMediaIDs.contains(document.mediaEmbeds[i].id)
            ))
        }
        for i in document.textBoxes.indices {
            nodes.append(LayerNode(
                kind: .textBox(i),
                zOrder: document.textBoxes[i].zOrder,
                tieGroup: 5,
                arrayIndex: i,
                isSelected: selectedTextBoxIDs.contains(document.textBoxes[i].id)
            ))
        }

        guard nodes.contains(where: { $0.isSelected }), nodes.count > 1 else { return }

        nodes.sort { lhs, rhs in
            if abs(lhs.zOrder - rhs.zOrder) > 0.0001 { return lhs.zOrder < rhs.zOrder }
            if lhs.tieGroup != rhs.tieGroup { return lhs.tieGroup < rhs.tieGroup }
            return lhs.arrayIndex < rhs.arrayIndex
        }

        switch action {
        case .bringToFront:
            let nonSel = nodes.filter { !$0.isSelected }
            let sel = nodes.filter { $0.isSelected }
            nodes = nonSel + sel
        case .sendToBack:
            let sel = nodes.filter { $0.isSelected }
            let nonSel = nodes.filter { !$0.isSelected }
            nodes = sel + nonSel
        case .bringForward:
            for i in stride(from: nodes.count - 2, through: 0, by: -1) {
                if nodes[i].isSelected && !nodes[i + 1].isSelected {
                    nodes.swapAt(i, i + 1)
                }
            }
        case .sendBackward:
            for i in 1..<nodes.count {
                if nodes[i].isSelected && !nodes[i - 1].isSelected {
                    nodes.swapAt(i, i - 1)
                }
            }
        }

        for (idx, node) in nodes.enumerated() {
            let z = Double(idx)
            switch node.kind {
            case .shape(let i): document.shapes[i].zOrder = z
            case .image(let i): document.images[i].zOrder = z
            case .sticker(let i): document.stickers[i].zOrder = z
            case .ink: document.inkZOrder = z
            case .media(let i): document.mediaEmbeds[i].zOrder = z
            case .textBox(let i): document.textBoxes[i].zOrder = z
            }
        }
    }

    private func reorderItems<T: Identifiable>(_ array: inout [T], selectedIDs: Set<UUID>, action: LayerOrderAction) where T.ID == UUID {
        guard !selectedIDs.isEmpty, array.count > 1 else { return }
        switch action {
        case .bringToFront:
            let nonSel = array.filter { !selectedIDs.contains($0.id) }
            let sel = array.filter { selectedIDs.contains($0.id) }
            array = nonSel + sel
        case .sendToBack:
            let sel = array.filter { selectedIDs.contains($0.id) }
            let nonSel = array.filter { !selectedIDs.contains($0.id) }
            array = sel + nonSel
        case .bringForward:
            for i in stride(from: array.count - 2, through: 0, by: -1) {
                if selectedIDs.contains(array[i].id) && !selectedIDs.contains(array[i + 1].id) {
                    array.swapAt(i, i + 1)
                }
            }
        case .sendBackward:
            for i in 1..<array.count {
                if selectedIDs.contains(array[i].id) && !selectedIDs.contains(array[i - 1].id) {
                    array.swapAt(i, i - 1)
                }
            }
        }
    }

    @ViewBuilder
    private func layerOrderingMenuContent(onOrder: @escaping (LayerOrderAction) -> Void) -> some View {
        Button {
            onOrder(.bringForward)
        } label: {
            Label("Bring Forward", systemImage: "square.2.layers.3d.top.filled")
        }
        Button {
            onOrder(.bringToFront)
        } label: {
            Label("Bring to Front", systemImage: "square.3.layers.3d.top.filled")
        }
        Button {
            onOrder(.sendBackward)
        } label: {
            Label("Send Backward", systemImage: "square.2.layers.3d.bottom.filled")
        }
        Button {
            onOrder(.sendToBack)
        } label: {
            Label("Send to Back", systemImage: "square.3.layers.3d.bottom.filled")
        }
    }

    private func fontPickerPopover(boxID: UUID, currentFontFamily: String) -> some View {
        let trimmed = fontSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let filtered = trimmed.isEmpty
            ? Self.allSystemFontFamilies
            : Self.allSystemFontFamilies.filter { $0.localizedCaseInsensitiveContains(trimmed) }
        return NavigationStack {
            List(filtered, id: \.self) { fam in
                Button {
                    if let i = document.textBoxes.firstIndex(where: { $0.id == boxID }) {
                        document.textBoxes[i].fontFamily = fam
                        onSaveDocument(document)
                    }
                    showTextFontPopover = false
                } label: {
                    HStack {
                        Text(fam)
                            .font(fam == "Inter" ? .body : .custom(fam, size: 15))
                            .foregroundStyle(.primary)
                        Spacer()
                        if fam == currentFontFamily {
                            Image(systemName: "checkmark")
                                .foregroundStyle(.tint)
                        }
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $fontSearchQuery, prompt: "Search fonts (\(Self.allSystemFontFamilies.count))")
            .navigationTitle("Fonts")
            .navigationBarTitleDisplayMode(.inline)
        }
        .frame(width: 280, height: 380)
    }

    private func isPageBackgroundDark(atPageIndex pageIndex: Int) -> Bool {
        let isPDFPage = document.pages.indices.contains(pageIndex) && document.pages[pageIndex].pdfAssetFilename != nil
        if isPDFPage { return false }
        return document.paperColor.isDarkPaper
    }

    private func displayTextColor(for box: NoteTextBox) -> ColorRGBA {
        let isDarkBG = isPageBackgroundDark(atPageIndex: box.pageIndex)
        if box.deepLinkSource != nil {
            return isDarkBG ? .white : ColorRGBA(r: 0.08, g: 0.09, b: 0.11, a: 1.0)
        }
        if !isDarkBG {
            return box.color
        }
        if settings.contentMatchesTheme {
            return box.color.adaptedForDarkPaper(preserveLightColors: true)
        }
        return box.color
    }

    private func contrastingTextColorForStorage(atPageIndex pageIndex: Int) -> ColorRGBA {
        let isDarkBG = isPageBackgroundDark(atPageIndex: pageIndex)
        if isDarkBG && settings.contentMatchesTheme {
            // Inverted storage renders `.black` as bright crisp white on dark paper
            return .black
        }
        return isDarkBG ? .white : .black
    }

    private func canonicalDefaultInkForCurrentTheme() -> ColorRGBA {
        contrastingTextColorForStorage(atPageIndex: currentPageIndex)
    }

    private func canonicalColorForStorage(_ rawColor: ColorRGBA) -> ColorRGBA {
        // Keep colors stored in canonical light-paper coordinates when contentMatchesTheme is enabled
        rawColor
    }

    private func syncDefaultColorsToThemeIfNeeded() {
        let isDarkPage = document.paperColor.isDarkPaper
        if isDarkPage && settings.contentMatchesTheme {
            if styleState.penColor == .white {
                styleState.penColor = .black
            }
        } else if isDarkPage && !settings.contentMatchesTheme {
            if styleState.penColor == .black {
                styleState.penColor = .white
            }
        } else {
            if styleState.penColor == .white {
                styleState.penColor = .black
            }
        }
    }

    private func showToast(_ msg: String) {
        withAnimation { toastMessage = msg }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
            if toastMessage == msg {
                withAnimation { toastMessage = nil }
            }
        }
    }

    private func formatSeconds(_ t: Double) -> String {
        let secs = max(0, Int(t.rounded()))
        return String(format: "%02d:%02d", secs / 60, secs % 60)
    }

    // MARK: - Cross-Note Deep Links, Excerpt Pulling & Backlinks

    private var backlinksBadgeLinks: [VeritasLibraryStore.VeritasBacklinkReference] {
        let pageLinks = backlinksByPage[currentPageIndex] ?? []
        if !pageLinks.isEmpty { return pageLinks }
        if document.layoutMode == .whiteboard {
            return backlinksByPage.keys.sorted().flatMap { backlinksByPage[$0] ?? [] }
        }
        return []
    }

    @ViewBuilder
    private var backlinksPopoverContent: some View {
        let currentPageLinks = backlinksByPage[currentPageIndex] ?? []
        let otherPageIndices = backlinksByPage.keys.filter { $0 != currentPageIndex }.sorted()
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .foregroundStyle(palette.accentBlue)
                Text("Backlinks")
                    .font(.headline)
                    .foregroundStyle(palette.primaryText)
                Spacer()
            }
            Divider()
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 10) {
                    if !currentPageLinks.isEmpty {
                        Text("Citing Page \(currentPageIndex + 1)")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.secondaryText)
                        ForEach(currentPageLinks) { ref in
                            backlinkRowButton(ref)
                        }
                    }
                    if !otherPageIndices.isEmpty {
                        if !currentPageLinks.isEmpty { Divider() }
                        ForEach(otherPageIndices, id: \.self) { pIdx in
                            let refs = backlinksByPage[pIdx] ?? []
                            if !refs.isEmpty {
                                Text("Page \(pIdx + 1) Cited By")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.secondaryText)
                                ForEach(refs) { ref in
                                    backlinkRowButton(ref)
                                }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 280)
        }
        .padding(14)
        .frame(width: 290)
    }

    private func backlinkRowButton(_ ref: VeritasLibraryStore.VeritasBacklinkReference) -> some View {
        Button {
            showBacklinksPopover = false
            navigateToBacklink(ref)
        } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: ref.previewText == "Visual Excerpt" ? "photo" : "text.quote")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accentBlue)
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ref.citingNoteTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                    Text("Excerpt on p.\(ref.citingPageIndex + 1)" + (ref.previewText.isEmpty ? "" : " • \(ref.previewText)"))
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(2)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(palette.secondaryText)
            }
            .padding(8)
            .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(palette.cardBorder, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func deepLinkJumpBadgesOverlay(
        shiftedImages: Set<UUID>,
        shiftedBoxes: Set<UUID>,
        dragDelta: Vec2
    ) -> some View {
        ForEach(document.images.filter { $0.deepLinkSource != nil }, id: \.id) { img in
            if let link = img.deepLinkSource {
                let moving = shiftedImages.contains(img.id)
                let dx = moving ? dragDelta.x : 0
                let dy = moving ? dragDelta.y : 0
                let tl = viewport.canvasToView(Vec2(img.rect.x + dx, img.rect.y + dy))
                let w = max(24, CGFloat(img.rect.width) * viewport.zoom)
                Button {
                    navigateToDeepLink(link)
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
        ForEach(document.textBoxes.filter { $0.deepLinkSource != nil }, id: \.id) { box in
            if let link = box.deepLinkSource {
                let moving = shiftedBoxes.contains(box.id)
                let dx = moving ? dragDelta.x : 0
                let dy = moving ? dragDelta.y : 0
                let r = effectiveTextHitRect(for: box)
                let tl = viewport.canvasToView(Vec2(r.x + dx, r.y + dy))
                let w = max(32, CGFloat(r.width) * viewport.zoom)
                Button {
                    navigateToDeepLink(link)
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

    private func refreshBacklinks() {
        let targetNoteID = document.id
        let storeRef = store
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = storeRef.loadBacklinks(forNoteID: targetNoteID)
            DispatchQueue.main.async {
                if self.document.id == targetNoteID {
                    self.backlinksByPage = loaded
                }
            }
        }
    }

    private func navigateToDeepLink(_ link: VeritasDeepLinkSource) {
        navigateToTargetNote(
            noteID: link.sourceNoteID,
            pageIndex: link.sourcePageIndex,
            normRect: link.normalizedRect,
            fallbackCanvasRect: link.sourceCanvasRect
        )
    }

    private func navigateToBacklink(_ ref: VeritasLibraryStore.VeritasBacklinkReference) {
        navigateToTargetNote(
            noteID: ref.citingNoteID,
            pageIndex: ref.citingPageIndex,
            normRect: nil,
            fallbackCanvasRect: ref.citingRect
        )
    }

    private func navigateToTargetNote(
        noteID: UUID,
        pageIndex: Int,
        normRect: RectD?,
        fallbackCanvasRect: RectD?
    ) {
        func computeNormRect(in doc: VeritasDocument) -> RectD {
            if let nr = normRect { return nr }
            if let cr = fallbackCanvasRect {
                let pRect = PDFAndExportManager.pageCanvasRect(in: doc, pageIndex: pageIndex)
                if pRect.width > 1 && pRect.height > 1 {
                    return RectD(
                        x: max(0, min(1, (cr.x - pRect.x) / pRect.width)),
                        y: max(0, min(1, (cr.y - pRect.y) / pRect.height)),
                        width: max(0.05, min(1, cr.width / pRect.width)),
                        height: max(0.04, min(1, cr.height / pRect.height))
                    )
                }
            }
            return RectD(x: 0.1, y: 0.1, width: 0.8, height: 0.25)
        }

        if noteID == document.id {
            let nr = computeNormRect(in: document)
            jumpToSearchTarget(pageIndex: pageIndex, normRect: nr, animated: true)
            return
        }

        if let sec = secondaryDocument, sec.id == noteID {
            let nr = computeNormRect(in: sec)
            focusedSplitPaneIsSecondary = true
            splitHighlightJump = (nonce: UUID(), noteID: noteID, pageIndex: pageIndex, normRect: nr)
            return
        }

        if let loaded = try? store.loadDocument(id: noteID) {
            onSaveDocument(document)
            let nr = computeNormRect(in: loaded)
            undoStack.removeAll()
            redoStack.removeAll()
            clearLassoSelection()
            selectedShapeID = nil
            selectedTextBoxID = nil
            selectedImageID = nil
            selectedStickerID = nil
            selectedMediaEmbedID = nil
            selectedWhiteboardPDFPageID = nil
            pendingDeepLinkJump = (noteID: loaded.id, pageIndex: pageIndex, normRect: nr)
            document = loaded
            focusedSplitPaneIsSecondary = false
            ocrIndexer.indexEntireDocument(loaded)
        } else {
            showToast("Source note not found")
        }
    }

    private func pullExcerptFromPrimaryToSplit(
        kind: VeritasExcerptPullKind,
        explicitRect: RectD? = nil,
        explicitPageIndex: Int? = nil,
        explicitText: String? = nil,
        explicitImageFilename: String? = nil,
        explicitDropPoint: Vec2? = nil
    ) {
        guard var target = secondaryDocument else { return }
        let srcPageIdx: Int
        let srcRect: RectD
        if let r = explicitRect {
            srcRect = r
            srcPageIdx = explicitPageIndex ?? pageIndex(at: Vec2(r.midX, r.midY))
        } else if let pdfReg = lassoPDFRegion {
            srcPageIdx = pdfReg.pageIndex
            srcRect = pdfReg.canvasRect
        } else if lassoSelectionRect.width >= 10 && lassoSelectionRect.height >= 10 {
            srcRect = lassoSelectionRect
            srcPageIdx = pageIndex(at: Vec2(srcRect.midX, srcRect.midY))
        } else {
            return
        }

        let targetAssetDir = store.assetDirectory(for: target.id)
        let ok = VeritasDeepLinkExcerptHelper.insertExcerpt(
            kind: kind,
            from: document,
            sourceAssetDir: assetDirectory,
            pageIndex: srcPageIdx,
            canvasRect: srcRect,
            contentMatchesTheme: settings.contentMatchesTheme,
            selectedTextBoxIDs: Set(lassoSelectedTextBoxIDs),
            explicitText: explicitText,
            explicitImageFilename: explicitImageFilename,
            into: &target,
            targetStore: store,
            targetAssetDir: targetAssetDir,
            preferredVisibleCenter: splitSecondaryVisibleCenter,
            preferredCanvasDropPoint: explicitDropPoint,
            preferredCursorY: VeritasEditorClipboard.shared.lastTextDocCursorYByDocID[target.id]
        )
        if ok {
            secondaryDocument = target
            try? store.saveDocument(target)
            ThumbnailMemoryCache.shared.invalidate(noteID: target.id)
            refreshBacklinks()
            clearLassoSelection()
            showToast("Excerpt sent with deep link")
        } else {
            showToast("Could not extract text or image from selection")
        }
    }

    private func insertLinkedExcerptPayloadFromPrimaryToSplit(_ payload: VeritasEditorClipboard.LinkedExcerptPayload) {
        guard var target = secondaryDocument else { return }
        let ok = VeritasDeepLinkExcerptHelper.insertPayload(
            payload,
            into: &target,
            targetStore: store,
            preferredVisibleCenter: splitSecondaryVisibleCenter,
            preferredCursorY: VeritasEditorClipboard.shared.lastTextDocCursorYByDocID[target.id]
        )
        if ok {
            secondaryDocument = target
            try? store.saveDocument(target)
            ThumbnailMemoryCache.shared.invalidate(noteID: target.id)
            refreshBacklinks()
            showToast("Excerpt sent with deep link")
        }
    }

    @discardableResult
    private func insertLinkedExcerptPayloadFromSplitToPrimary(
        _ payload: VeritasEditorClipboard.LinkedExcerptPayload,
        canvasDropPoint: Vec2? = nil
    ) -> Bool {
        pushUndoSnapshot()
        var updated = document
        let visibleCenter = viewport.viewToCanvas(
            CGPoint(x: max(120, containerSize.width) * 0.5, y: max(120, containerSize.height) * 0.45)
        )
        let ok = VeritasDeepLinkExcerptHelper.insertPayload(
            payload,
            into: &updated,
            targetStore: store,
            preferredVisibleCenter: visibleCenter,
            preferredCanvasDropPoint: canvasDropPoint,
            preferredCursorY: VeritasEditorClipboard.shared.lastTextDocCursorYByDocID[updated.id]
        )
        if ok {
            document = updated
            onSaveDocument(updated)
            refreshBacklinks()
            showToast("Excerpt pulled with deep link")
        }
        return ok
    }

    private func pullExcerptFromSplitToPrimary(
        kind: VeritasExcerptPullKind,
        pageIndex srcPageIdx: Int,
        canvasRect srcRect: RectD,
        explicitText: String? = nil,
        explicitImageFilename: String? = nil
    ) {
        guard let sec = secondaryDocument else { return }
        pushUndoSnapshot()
        var updated = document
        let visibleCenter = viewport.viewToCanvas(
            CGPoint(x: max(120, containerSize.width) * 0.5, y: max(120, containerSize.height) * 0.45)
        )
        let ok = VeritasDeepLinkExcerptHelper.insertExcerpt(
            kind: kind,
            from: sec,
            sourceAssetDir: store.assetDirectory(for: sec.id),
            pageIndex: srcPageIdx,
            canvasRect: srcRect,
            contentMatchesTheme: settings.contentMatchesTheme,
            selectedTextBoxIDs: [],
            explicitText: explicitText,
            explicitImageFilename: explicitImageFilename,
            into: &updated,
            targetStore: store,
            targetAssetDir: assetDirectory,
            preferredVisibleCenter: visibleCenter,
            preferredCursorY: VeritasEditorClipboard.shared.lastTextDocCursorYByDocID[updated.id]
        )
        if ok {
            document = updated
            onSaveDocument(updated)
            refreshBacklinks()
            showToast("Excerpt pulled with deep link")
        } else {
            showToast("Could not extract text or image from selection")
        }
    }

    private func copyExcerptToClipboardFromPrimary(
        kind: VeritasExcerptPullKind,
        explicitRect: RectD? = nil,
        explicitPageIndex: Int? = nil,
        explicitText: String? = nil,
        explicitImageFilename: String? = nil
    ) {
        let srcPageIdx: Int
        let srcRect: RectD
        if let r = explicitRect {
            srcRect = r
            srcPageIdx = explicitPageIndex ?? pageIndex(at: Vec2(r.midX, r.midY))
        } else if let pdfReg = lassoPDFRegion {
            srcPageIdx = pdfReg.pageIndex
            srcRect = pdfReg.canvasRect
        } else if lassoSelectionRect.width >= 10 && lassoSelectionRect.height >= 10 {
            srcRect = lassoSelectionRect
            srcPageIdx = pageIndex(at: Vec2(srcRect.midX, srcRect.midY))
        } else {
            return
        }
        guard let payload = VeritasDeepLinkExcerptHelper.makePayload(
            kind: kind,
            from: document,
            sourceAssetDir: assetDirectory,
            pageIndex: srcPageIdx,
            canvasRect: srcRect,
            contentMatchesTheme: settings.contentMatchesTheme,
            selectedTextBoxIDs: Set(lassoSelectedTextBoxIDs),
            explicitText: explicitText,
            explicitImageFilename: explicitImageFilename,
            store: store
        ) else {
            showToast("Could not capture excerpt")
            return
        }
        VeritasEditorClipboard.shared.linkedExcerptPayload = payload
        if let txt = payload.text, !txt.isEmpty {
            UIPasteboard.general.string = txt
        }
        showToast("Copied linked excerpt")
    }

    private func pasteLinkedExcerptInPrimary(at canvasPt: Vec2) {
        guard let payload = VeritasEditorClipboard.shared.linkedExcerptPayload else { return }
        pushUndoSnapshot()
        var updated = document
        let ok = VeritasDeepLinkExcerptHelper.insertPayload(
            payload,
            into: &updated,
            targetStore: store,
            preferredCanvasDropPoint: canvasPt,
            preferredCursorY: VeritasEditorClipboard.shared.lastTextDocCursorYByDocID[updated.id]
        )
        if ok {
            document = updated
            onSaveDocument(updated)
            refreshBacklinks()
            showToast("Pasted linked excerpt")
        }
    }

    private func openSendExcerptToPageSheetFromPrimary(
        kind: VeritasExcerptPullKind,
        explicitRect: RectD? = nil,
        explicitPageIndex: Int? = nil,
        explicitText: String? = nil,
        explicitImageFilename: String? = nil
    ) {
        let srcPageIdx: Int
        let srcRect: RectD
        if let r = explicitRect {
            srcRect = r
            srcPageIdx = explicitPageIndex ?? pageIndex(at: Vec2(r.midX, r.midY))
        } else if let pdfReg = lassoPDFRegion {
            srcPageIdx = pdfReg.pageIndex
            srcRect = pdfReg.canvasRect
        } else if lassoSelectionRect.width >= 10 && lassoSelectionRect.height >= 10 {
            srcRect = lassoSelectionRect
            srcPageIdx = pageIndex(at: Vec2(srcRect.midX, srcRect.midY))
        } else {
            return
        }
        pendingExcerptSourceForPageSheet = (
            sourceDoc: document,
            sourceAssetDir: assetDirectory,
            kind: kind,
            pageIndex: srcPageIdx,
            canvasRect: srcRect,
            selectedBoxes: Set(lassoSelectedTextBoxIDs),
            explicitText: explicitText,
            explicitImageFilename: explicitImageFilename,
            fromSecondary: false
        )
        sendExcerptTargetPageSelection = min(max(0, document.pages.count - 1), currentPageIndex + 1)
        showSendExcerptToPageSheet = true
    }

    @ViewBuilder
    private var sendExcerptToPageSheetContent: some View {
        NavigationStack {
            List {
                if let pending = pendingExcerptSourceForPageSheet {
                    let targetDocRef = pending.fromSecondary ? (secondaryDocument ?? document) : document
                    Section("Choose Target Page in \(targetDocRef.title)") {
                        ForEach(targetDocRef.pages.indices, id: \.self) { idx in
                            Button {
                                applySendExcerptToTargetPage(idx)
                            } label: {
                                HStack {
                                    Text(targetDocRef.pages[idx].pdfAssetFilename != nil ? "PDF Page \(idx + 1)" : "Page \(idx + 1)")
                                        .foregroundStyle(palette.primaryText)
                                    Spacer()
                                    if idx == pending.pageIndex {
                                        Text("Current")
                                            .font(.caption)
                                            .foregroundStyle(palette.secondaryText)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Send Excerpt to Page")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        pendingExcerptSourceForPageSheet = nil
                        showSendExcerptToPageSheet = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func applySendExcerptToTargetPage(_ targetPageIdx: Int) {
        guard let pending = pendingExcerptSourceForPageSheet else {
            showSendExcerptToPageSheet = false
            return
        }
        pendingExcerptSourceForPageSheet = nil
        showSendExcerptToPageSheet = false
        if pending.fromSecondary, var sec = secondaryDocument {
            let ok = VeritasDeepLinkExcerptHelper.insertExcerpt(
                kind: pending.kind,
                from: sec,
                sourceAssetDir: store.assetDirectory(for: sec.id),
                pageIndex: pending.pageIndex,
                canvasRect: pending.canvasRect,
                contentMatchesTheme: settings.contentMatchesTheme,
                selectedTextBoxIDs: pending.selectedBoxes,
                explicitText: pending.explicitText,
                explicitImageFilename: pending.explicitImageFilename,
                into: &sec,
                targetStore: store,
                targetAssetDir: store.assetDirectory(for: sec.id),
                preferredTargetPageIndex: targetPageIdx
            )
            if ok {
                secondaryDocument = sec
                try? store.saveDocument(sec)
                refreshBacklinks()
                showToast("Sent excerpt to Page \(targetPageIdx + 1)")
            }
        } else {
            pushUndoSnapshot()
            var updated = document
            let ok = VeritasDeepLinkExcerptHelper.insertExcerpt(
                kind: pending.kind,
                from: document,
                sourceAssetDir: assetDirectory,
                pageIndex: pending.pageIndex,
                canvasRect: pending.canvasRect,
                contentMatchesTheme: settings.contentMatchesTheme,
                selectedTextBoxIDs: pending.selectedBoxes,
                explicitText: pending.explicitText,
                explicitImageFilename: pending.explicitImageFilename,
                into: &updated,
                targetStore: store,
                targetAssetDir: assetDirectory,
                preferredTargetPageIndex: targetPageIdx
            )
            if ok {
                document = updated
                onSaveDocument(updated)
                refreshBacklinks()
                clearLassoSelection()
                showToast("Sent excerpt to Page \(targetPageIdx + 1)")
            }
        }
    }
}

private enum VeritasExcerptPullKind {
    case visualSnapshot
    case extractedText
}

private enum VeritasDeepLinkExcerptHelper {
    static func makePayload(
        kind: VeritasExcerptPullKind,
        from sourceDoc: VeritasDocument,
        sourceAssetDir: URL,
        pageIndex: Int,
        canvasRect: RectD,
        contentMatchesTheme: Bool,
        selectedTextBoxIDs: Set<UUID>,
        explicitText: String? = nil,
        explicitImageFilename: String? = nil,
        store: VeritasLibraryStore
    ) -> VeritasEditorClipboard.LinkedExcerptPayload? {
        let extracted = PDFAndExportManager.extractRegionExcerpt(
            document: sourceDoc,
            assetDirectory: sourceAssetDir,
            stickersDirectory: store.stickersDirectory,
            pageIndex: pageIndex,
            canvasRect: canvasRect,
            contentMatchesTheme: contentMatchesTheme
        )

        var text = PDFAndExportManager.cleanExtractedExcerptText(explicitText ?? extracted.extractedText)
        if text.isEmpty {
            let matchingBoxes = sourceDoc.textBoxes
                .filter { box in selectedTextBoxIDs.contains(box.id) || box.rect.intersects(canvasRect) }
                .sorted { ($0.rect.y, $0.rect.x) < ($1.rect.y, $1.rect.x) }
            text = PDFAndExportManager.cleanExtractedExcerptText(
                matchingBoxes.map(\.text).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.joined(separator: "\n\n")
            )
        }

        let previewSource = text.isEmpty ? "Visual Excerpt" : text
        let preview = String(previewSource.prefix(120))
        let link = VeritasDeepLinkSource(
            sourceNoteID: sourceDoc.id,
            sourceNoteTitle: sourceDoc.title,
            sourcePageID: extracted.pageID,
            sourcePageIndex: extracted.pageIndex,
            normalizedRect: extracted.normalizedRect,
            sourceCanvasRect: extracted.sourceCanvasRect,
            excerptPreviewText: preview
        )

        switch kind {
        case .visualSnapshot:
            if let explicitImageFilename {
                let resolved = PDFAndExportManager.resolveAssetURL(filename: explicitImageFilename, assetDirectory: sourceAssetDir)
                let rawData = try? Data(contentsOf: resolved)
                let dedup = rawData.map { store.importDeduplicatedAssetData($0, fileExtension: (explicitImageFilename as NSString).pathExtension.isEmpty ? "jpg" : (explicitImageFilename as NSString).pathExtension) } ?? explicitImageFilename
                return VeritasEditorClipboard.LinkedExcerptPayload(
                    kind: .image,
                    source: link,
                    text: text.isEmpty ? nil : text,
                    imageAssetFilename: dedup,
                    imageData: rawData,
                    preferredSize: Vec2(max(120.0, canvasRect.width), max(60.0, canvasRect.height))
                )
            }
            if let imgData = extracted.imageData {
                let dedup = store.importDeduplicatedAssetData(imgData, fileExtension: "jpg")
                return VeritasEditorClipboard.LinkedExcerptPayload(
                    kind: .visualSnapshot,
                    source: link,
                    text: text.isEmpty ? nil : text,
                    imageAssetFilename: dedup,
                    imageData: imgData,
                    preferredSize: Vec2(max(140.0, canvasRect.width), max(60.0, canvasRect.height))
                )
            }
            let finalText = text.isEmpty ? "Linked excerpt from \(sourceDoc.title) (p.\(extracted.pageIndex + 1))" : text
            return VeritasEditorClipboard.LinkedExcerptPayload(
                kind: .extractedText,
                source: link,
                text: finalText,
                imageAssetFilename: nil,
                imageData: nil,
                preferredSize: Vec2(320.0, 96.0)
            )

        case .extractedText:
            let finalText = text.isEmpty ? "Linked excerpt from \(sourceDoc.title) (p.\(extracted.pageIndex + 1))" : text
            return VeritasEditorClipboard.LinkedExcerptPayload(
                kind: .extractedText,
                source: link,
                text: finalText,
                imageAssetFilename: nil,
                imageData: nil,
                preferredSize: Vec2(320.0, 96.0)
            )
        }
    }

    static func insertExcerpt(
        kind: VeritasExcerptPullKind,
        from sourceDoc: VeritasDocument,
        sourceAssetDir: URL,
        pageIndex: Int,
        canvasRect: RectD,
        contentMatchesTheme: Bool,
        selectedTextBoxIDs: Set<UUID>,
        explicitText: String? = nil,
        explicitImageFilename: String? = nil,
        into targetDoc: inout VeritasDocument,
        targetStore: VeritasLibraryStore,
        targetAssetDir: URL,
        preferredTargetPageIndex: Int? = nil,
        preferredVisibleCenter: Vec2? = nil,
        preferredCanvasDropPoint: Vec2? = nil,
        preferredCursorY: Double? = nil
    ) -> Bool {
        guard let payload = makePayload(
            kind: kind,
            from: sourceDoc,
            sourceAssetDir: sourceAssetDir,
            pageIndex: pageIndex,
            canvasRect: canvasRect,
            contentMatchesTheme: contentMatchesTheme,
            selectedTextBoxIDs: selectedTextBoxIDs,
            explicitText: explicitText,
            explicitImageFilename: explicitImageFilename,
            store: targetStore
        ) else {
            return false
        }
        return insertPayload(
            payload,
            into: &targetDoc,
            targetStore: targetStore,
            preferredTargetPageIndex: preferredTargetPageIndex,
            preferredVisibleCenter: preferredVisibleCenter,
            preferredCanvasDropPoint: preferredCanvasDropPoint,
            preferredCursorY: preferredCursorY
        )
    }

    static func insertPayload(
        _ payload: VeritasEditorClipboard.LinkedExcerptPayload,
        into targetDoc: inout VeritasDocument,
        targetStore: VeritasLibraryStore,
        preferredTargetPageIndex: Int? = nil,
        preferredVisibleCenter: Vec2? = nil,
        preferredCanvasDropPoint: Vec2? = nil,
        preferredCursorY: Double? = nil
    ) -> Bool {
        let targetPageIndex: Int = {
            if targetDoc.layoutMode == .textDocument || targetDoc.layoutMode == .whiteboard || targetDoc.pages.isEmpty {
                return 0
            }
            if let explicit = preferredTargetPageIndex {
                return max(0, min(explicit, targetDoc.pages.count - 1))
            }
            if let dropPt = preferredCanvasDropPoint {
                return pageIndex(in: targetDoc, at: dropPt)
            }
            if let visCenter = preferredVisibleCenter {
                return pageIndex(in: targetDoc, at: visCenter)
            }
            return 0
        }()

        let targetBounds: RectD = {
            if targetDoc.layoutMode == .whiteboard {
                let first = targetDoc.pages.first
                return RectD(
                    x: first?.originX ?? 0.0,
                    y: first?.originY ?? 0.0,
                    width: first?.width ?? targetDoc.paperSize.pointSize.width,
                    height: first?.height ?? targetDoc.paperSize.pointSize.height
                )
            } else if targetDoc.layoutMode == .textDocument {
                return RectD(x: 0, y: 0, width: 612, height: 10000)
            } else {
                return PDFAndExportManager.pageCanvasRect(in: targetDoc, pageIndex: targetPageIndex)
            }
        }()

        let samePageDeepCount =
            targetDoc.images.filter { $0.pageIndex == targetPageIndex && $0.deepLinkSource != nil }.count +
            targetDoc.textBoxes.filter { $0.pageIndex == targetPageIndex && $0.deepLinkSource != nil }.count
        let nudgeX = Double((samePageDeepCount % 3) * 14 - 14)
        let nudgeY = Double((samePageDeepCount % 3) * 16 - 16)
        let margin = 8.0

        switch payload.kind {
        case .visualSnapshot, .image:
            let savedFilename: String
            if let existingName = payload.imageAssetFilename {
                if let imgData = payload.imageData {
                    let ext = (existingName as NSString).pathExtension.isEmpty ? "jpg" : (existingName as NSString).pathExtension
                    savedFilename = targetStore.importDeduplicatedAssetData(imgData, fileExtension: ext)
                } else {
                    savedFilename = existingName
                }
            } else if let imgData = payload.imageData {
                savedFilename = targetStore.importDeduplicatedAssetData(imgData, fileExtension: "jpg")
            } else {
                return false
            }

            let aspect = max(0.15, payload.preferredSize.y / max(payload.preferredSize.x, 1.0))
            let boxW: Double
            let boxH: Double
            let dropX: Double
            let dropY: Double
            if targetDoc.layoutMode == .textDocument {
                boxW = min(max(180.0, payload.preferredSize.x), 360.0)
                boxH = max(48.0, min(360.0, boxW * aspect))
                dropX = 0.0
                let fallbackY = max(
                    targetDoc.images.map(\.rect.maxY).max() ?? 40.0,
                    60.0
                ) + 16.0
                dropY = preferredCursorY ?? fallbackY
            } else if targetDoc.layoutMode == .whiteboard {
                boxW = min(max(180.0, payload.preferredSize.x), 420.0)
                boxH = max(48.0, min(420.0, boxW * aspect))
                let anchor = preferredCanvasDropPoint ?? preferredVisibleCenter ?? Vec2(targetBounds.midX, targetBounds.midY)
                dropX = anchor.x - boxW * 0.5 + (preferredCanvasDropPoint == nil ? nudgeX : 0)
                dropY = anchor.y - boxH * 0.5 + (preferredCanvasDropPoint == nil ? nudgeY : 0)
            } else {
                let maxPageW = max(60.0, targetBounds.width - margin * 2.0)
                let maxPageH = max(60.0, targetBounds.height - margin * 2.0)
                boxW = min(max(160.0, payload.preferredSize.x), min(380.0, maxPageW))
                boxH = min(max(48.0, boxW * aspect), min(380.0, maxPageH))
                let anchor = preferredCanvasDropPoint ?? preferredVisibleCenter ?? Vec2(targetBounds.midX, targetBounds.midY)
                let rawX = anchor.x - boxW * 0.5 + (preferredCanvasDropPoint == nil ? nudgeX : 0)
                let rawY = anchor.y - boxH * 0.5 + (preferredCanvasDropPoint == nil ? nudgeY : 0)
                let minX = targetBounds.x + margin
                let maxX = max(minX, targetBounds.maxX - margin - boxW)
                let minY = targetBounds.y + margin
                let maxY = max(minY, targetBounds.maxY - margin - boxH)
                dropX = min(max(minX, rawX), maxX)
                dropY = min(max(minY, rawY), maxY)
            }

            let z = max(
                targetDoc.inkZOrder + 2.0,
                (targetDoc.images.map(\.zOrder).max() ?? targetDoc.inkZOrder) + 1.0
            )
            let img = VeritasImageObject(
                assetFilename: savedFilename,
                rect: RectD(x: dropX, y: dropY, width: boxW, height: boxH),
                pageIndex: targetPageIndex,
                zOrder: z,
                textWrapMode: .breakText,
                deepLinkSource: payload.source
            )
            targetDoc.images.append(img)
            targetDoc.modifiedAt = Date()
            return true

        case .extractedText:
            let cleaned = PDFAndExportManager.cleanExtractedExcerptText(payload.text ?? "")
            let finalText = cleaned.isEmpty
                ? "Linked excerpt from \(payload.source.sourceNoteTitle) (p.\(payload.source.sourcePageIndex + 1))"
                : cleaned

            let boxW: Double = {
                if targetDoc.layoutMode == .whiteboard || targetDoc.layoutMode == .textDocument {
                    return 340.0
                }
                return min(340.0, max(200.0, targetBounds.width - 64.0))
            }()

            let measuredTextRect = (finalText as NSString).boundingRect(
                with: CGSize(width: max(120.0, boxW - 22.0), height: 2200.0),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: UIFont.systemFont(ofSize: 13.5)],
                context: nil
            )
            let desiredH = max(66.0, ceil(Double(measuredTextRect.height)) + 32.0)
            let boxH: Double = (targetDoc.layoutMode == .whiteboard || targetDoc.layoutMode == .textDocument)
                ? desiredH
                : min(desiredH, max(66.0, targetBounds.height - margin * 2.0))

            let dropX: Double
            let dropY: Double
            if targetDoc.layoutMode == .textDocument {
                dropX = 24.0
                dropY = preferredCursorY ?? ((targetDoc.textBoxes.map(\.rect.maxY).max() ?? 40.0) + 16.0)
            } else if targetDoc.layoutMode == .whiteboard {
                let anchor = preferredCanvasDropPoint ?? preferredVisibleCenter ?? Vec2(targetBounds.midX, targetBounds.midY)
                dropX = anchor.x - boxW * 0.5 + (preferredCanvasDropPoint == nil ? nudgeX : 0)
                dropY = anchor.y - boxH * 0.5 + (preferredCanvasDropPoint == nil ? nudgeY : 0)
            } else {
                let anchor = preferredCanvasDropPoint ?? preferredVisibleCenter ?? Vec2(targetBounds.midX, targetBounds.midY)
                let rawX = anchor.x - boxW * 0.5 + (preferredCanvasDropPoint == nil ? nudgeX : 0)
                let rawY = anchor.y - boxH * 0.5 + (preferredCanvasDropPoint == nil ? nudgeY : 0)
                let minX = targetBounds.x + margin
                let maxX = max(minX, targetBounds.maxX - margin - boxW)
                let minY = targetBounds.y + margin
                let maxY = max(minY, targetBounds.maxY - margin - boxH)
                dropX = min(max(minX, rawX), maxX)
                dropY = min(max(minY, rawY), maxY)
            }

            let targetPageHasPDF = targetDoc.pages.indices.contains(targetPageIndex) && targetDoc.pages[targetPageIndex].pdfAssetFilename != nil
            let isEffectiveDark = !targetPageHasPDF && targetDoc.paperColor.isDarkPaper
            let boxColor: ColorRGBA = isEffectiveDark ? .white : .black
            let z = max(
                targetDoc.inkZOrder + 2.0,
                (targetDoc.textBoxes.map(\.zOrder).max() ?? targetDoc.inkZOrder) + 1.0
            )
            let box = NoteTextBox(
                rect: RectD(x: dropX, y: dropY, width: boxW, height: boxH),
                text: finalText,
                fontSize: 13.5,
                color: boxColor,
                pageIndex: targetPageIndex,
                cornerRadius: 10.0,
                zOrder: z,
                deepLinkSource: payload.source
            )
            targetDoc.textBoxes.append(box)
            targetDoc.modifiedAt = Date()
            return true
        }
    }

    private static func pageIndex(in doc: VeritasDocument, at pt: Vec2) -> Int {
        guard doc.layoutMode != .whiteboard, !doc.pages.isEmpty else { return 0 }
        var cumulativeY = 0.0
        for (idx, page) in doc.pages.enumerated() {
            let nextY = cumulativeY + page.height + 16.0
            if pt.y < nextY || idx == doc.pages.count - 1 {
                return idx
            }
            cumulativeY = nextY
        }
        return 0
    }
}

// MARK: - UIViewRepresentable Bridge to InkCanvasView

private struct InkCanvasViewRepresentable: UIViewRepresentable {
    @Binding var document: VeritasDocument
    let spatialIndex: SpatialStrokeIndex
    let activeTool: ActiveEditorTool
    let eraserMode: EraserMode
    let eraserRadius: Double
    let activeColor: ColorRGBA
    let activeBaseWidth: Double
    let activeDashPattern: InkDashPattern
    let activeNibAngle: Double
    let activeShapeKind: GeometricShapeKind
    let activeShapeHasStroke: Bool
    let activeShapeFillColor: ColorRGBA?
    let activeTapeColor: ColorRGBA
    let activeTapeThickness: Double
    let activePointerColor: ColorRGBA
    let activePointerHasTail: Bool
    let lassoBoxMode: Bool
    let lassoCombineModeIsReplace: Bool
    let lassoSelectionRect: RectD?
    let lassoSelectionPolygon: [Vec2]
    let selectedStrokeIDs: Set<UUID>
    let selectedStrokeTranslation: Vec2
    let existingTapes: [TapeStrip]
    let layoutMode: CanvasLayoutMode
    let basePageWidth: Double
    let activeRulerGeometry: ActiveRulerGeometry?
    let activeCompassGeometry: ActiveCompassGeometry?
    let calibrationPreset: InkCalibrationPreset
    let settings: VeritasSettings
    let palette: VeritasThemePalette
    let audioPlaybackHighlightTime: Double?
    let activeAudioTimeProvider: () -> Double?
    let pageIndexForPoint: (Vec2) -> Int
    let pageBoundsForPoint: ((Vec2) -> RectD?)?
    var isActiveSplitPane: Bool = true
    var shouldResignFirstResponderOnTouch: Bool = false
    /// Incremented by the host after structural page edits (reorder/delete) so
    /// `applyConfig` can force an immediate Metal redraw of the rebuilt stroke set.
    var structureNonce: Int = 0

    let onViewportChange: (CanvasViewportTransform) -> Void
    let onCommitStroke: (InkStroke) -> Void
    let onHoldShapeSnap: (InkStroke) -> Void
    let onCommitHoldSnappedLine: (Vec2, Vec2, ColorRGBA, Double, InkDashPattern, Int) -> Void
    let onStartDrawingInteraction: () -> Void
    let onCreateInteractiveShape: (GeometricShapeKind, RectD, Vec2?, Vec2?) -> Void
    let onBeginEraseGesture: () -> Void
    let onEraseWhole: ([UUID]) -> Void
    let onPartialErase: ([UUID], [InkStroke]) -> Void
    let onFlushEraseBatch: ([UUID], [InkStroke]) -> Void
    let onEraseShapesAndTapes: (Vec2, Vec2, Double, EraserMode) -> Void
    let onEndEraseGesture: () -> Void
    let onCancelEraseGesture: () -> Void
    let onCompleteLasso: ([Vec2], [UUID]) -> Void
    let onUpdateLassoDrag: (Vec2, Bool) -> Void
    let onClearLassoSelection: () -> Void
    let onTapStrokeAudio: (Double) -> Void
    let onCreateTapeStrip: ([Vec2]) -> Void
    let onTapTapeStrip: (UUID) -> Void
    let onTapTextCanvas: (Vec2) -> Void
    let onSingleFingerTapCanvas: (Vec2) -> Void
    let onTapFillShape: (Vec2) -> Void
    let onTwoFingerUndo: () -> Void
    let onThreeFingerRedo: () -> Void
    let onPencilDoubleTap: () -> Void
    let onPencilSqueezePalette: (CGPoint?) -> Void
    let onMultiNoteSwitcher: () -> Void
    let onLongPressBlankCanvas: (Vec2) -> Void
    var onDoubleTapCanvas: ((Vec2) -> Void)? = nil
    let viewportExternal: CanvasViewportTransform

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> InkCanvasView {
        AppLogManager.shared.logSync(.info, category: "CANVAS", "Creating InkCanvasView")
        let canvas = InkCanvasView(frame: .zero)
        canvas.interactionDelegate = context.coordinator
        canvas.spatialIndex = spatialIndex
        canvas.renderer?.committedStrokesProvider = { [weak coordinator = context.coordinator] visibleRect in
            coordinator?.strokes(in: visibleRect) ?? []
        }
        applyConfig(to: canvas, coordinator: context.coordinator)
        return canvas
    }

    func updateUIView(_ uiView: InkCanvasView, context: Context) {
        context.coordinator.parent = self
        applyConfig(to: uiView, coordinator: context.coordinator)
    }

    private func applyConfig(to canvas: InkCanvasView, coordinator: Coordinator) {
        canvas.activeTool = activeTool
        canvas.eraserMode = eraserMode
        canvas.eraserRadius = eraserRadius
        canvas.activeColor = activeColor
        canvas.activeBaseWidth = activeBaseWidth
        canvas.activeDashPattern = activeDashPattern
        canvas.activeNibAngle = activeNibAngle
        canvas.activeShapeKind = activeShapeKind
        canvas.activeShapeHasStroke = activeShapeHasStroke
        canvas.activeShapeFillColor = activeShapeFillColor
        canvas.activeTapeColor = activeTapeColor
        canvas.activeTapeThickness = activeTapeThickness
        canvas.activePointerColor = activePointerColor
        canvas.activePointerHasTail = activePointerHasTail
        canvas.lassoBoxMode = lassoBoxMode
        canvas.lassoCombineModeIsReplace = lassoCombineModeIsReplace
        canvas.currentLassoSelectionRect = lassoSelectionRect
        canvas.currentLassoPolygon = lassoSelectionPolygon
        canvas.existingTapes = existingTapes
        canvas.layoutMode = layoutMode
        canvas.basePageWidth = basePageWidth
        canvas.activeRulerGeometry = activeRulerGeometry
        canvas.activeCompassGeometry = activeCompassGeometry
        canvas.calibrationPreset = calibrationPreset
        canvas.settings = settings
        canvas.spatialIndex = spatialIndex
        canvas.activeAudioOffsetProvider = activeAudioTimeProvider
        canvas.pageHeightProvider = pageIndexForPoint
        canvas.pageBoundsForPoint = pageBoundsForPoint
        canvas.isActiveSplitPane = isActiveSplitPane
        canvas.shouldResignFirstResponderOnTouch = shouldResignFirstResponderOnTouch
        canvas.hasErasableShapesOrTapes = !document.shapes.isEmpty || !document.tapes.isEmpty
        canvas.setPanOneFingerEnabled(activeTool == .pan || settings.fingerPansOnly)

        if let renderer = canvas.renderer {
            let isPaperDark = document.paperColor.isDarkPaper
            let structureChanged = coordinator.lastStructureNonce != structureNonce
            let needsRedraw = (
                coordinator.lastDocID != document.id ||
                coordinator.lastDocModifiedAt != document.modifiedAt ||
                coordinator.lastStrokeCount != document.strokes.count ||
                coordinator.lastDarkPaper != isPaperDark ||
                coordinator.lastContentMatchesTheme != settings.contentMatchesTheme ||
                coordinator.lastHighlighterBehind != document.isHighlighterBehindText ||
                coordinator.lastSelectedIDs != selectedStrokeIDs ||
                coordinator.lastTranslation != selectedStrokeTranslation ||
                coordinator.lastViewport != viewportExternal ||
                coordinator.lastAudioHighlight != audioPlaybackHighlightTime ||
                structureChanged
            )
            coordinator.lastStructureNonce = structureNonce
            coordinator.lastDocID = document.id
            coordinator.lastDocModifiedAt = document.modifiedAt
            let strokeCountChanged = (coordinator.lastStrokeCount != document.strokes.count)
            coordinator.lastStrokeCount = document.strokes.count
            coordinator.lastDarkPaper = isPaperDark
            coordinator.lastContentMatchesTheme = settings.contentMatchesTheme
            coordinator.lastHighlighterBehind = document.isHighlighterBehindText
            coordinator.lastSelectedIDs = selectedStrokeIDs
            coordinator.lastTranslation = selectedStrokeTranslation
            coordinator.lastViewport = viewportExternal
            coordinator.lastAudioHighlight = audioPlaybackHighlightTime

            renderer.isDarkPaper = isPaperDark
            renderer.isNativeDarkPaper = isPaperDark
            renderer.contentMatchesTheme = settings.contentMatchesTheme
            renderer.isHighlighterBehindText = document.isHighlighterBehindText
            renderer.selectedStrokeIDs = selectedStrokeIDs
            if !canvas.isActivelyDraggingLasso {
                renderer.selectedStrokeTranslation = selectedStrokeTranslation
            }
            renderer.audioPlaybackHighlightTime = audioPlaybackHighlightTime
            if !canvas.isActivelyNavigating {
                if renderer.viewport != viewportExternal {
                    renderer.viewport = canvas.clampedViewport(viewportExternal)
                }
                if needsRedraw || audioPlaybackHighlightTime != nil {
                    canvas.mtkView.setNeedsDisplay()
                }
            } else if needsRedraw && strokeCountChanged {
                canvas.mtkView.setNeedsDisplay()
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, InkCanvasInteractionDelegate {
        var parent: InkCanvasViewRepresentable
        var lastDocID: UUID?
        var lastDocModifiedAt: Date?
        var lastStrokeCount: Int = -1
        var lastDarkPaper: Bool = false
        var lastContentMatchesTheme: Bool = true
        var lastHighlighterBehind: Bool = true
        var lastSelectedIDs: Set<UUID> = []
        var lastTranslation: Vec2 = .zero
        var lastViewport: CanvasViewportTransform = CanvasViewportTransform()
        var lastAudioHighlight: Double? = nil
        var lastStructureNonce: Int = 0

        init(parent: InkCanvasViewRepresentable) {
            self.parent = parent
        }

        func strokes(in visibleRect: RectD) -> [InkStroke] {
            parent.spatialIndex.queryStrokes(in: visibleRect)
        }

        func canvasDidCommitStroke(_ stroke: InkStroke) {
            parent.onCommitStroke(stroke)
        }

        func canvasDidRequestHoldShapeSnap(for stroke: InkStroke) {
            parent.onHoldShapeSnap(stroke)
        }

        func canvasDidCommitHoldSnappedLine(
            start: Vec2,
            end: Vec2,
            color: ColorRGBA,
            width: Double,
            dashPattern: InkDashPattern,
            pageIndex: Int
        ) {
            parent.onCommitHoldSnappedLine(start, end, color, width, dashPattern, pageIndex)
        }

        func canvasDidStartDrawingInteraction() {
            parent.onStartDrawingInteraction()
        }

        func canvasDidCreateInteractiveShape(kind: GeometricShapeKind, rect: RectD, lineStart: Vec2?, lineEnd: Vec2?) {
            parent.onCreateInteractiveShape(kind, rect, lineStart, lineEnd)
        }

        func canvasDidBeginEraseGesture() {
            parent.onBeginEraseGesture()
        }

        func canvasDidCancelEraseGesture() {
            parent.onCancelEraseGesture()
        }

        func canvasDidEraseWholeStrokes(_ ids: [UUID]) {
            parent.onEraseWhole(ids)
        }

        func canvasDidPartialErase(removed: [UUID], replacements: [InkStroke]) {
            parent.onPartialErase(removed, replacements)
        }

        func canvasDidFlushStrokeEraseBatch(removedIDs: [UUID], addedStrokes: [InkStroke]) {
            parent.onFlushEraseBatch(removedIDs, addedStrokes)
        }

        func canvasDidEraseShapesAndTapes(from a: Vec2, to b: Vec2, radius: Double, mode: EraserMode) {
            parent.onEraseShapesAndTapes(a, b, radius, mode)
        }

        func canvasDidEndEraseGesture() {
            parent.onEndEraseGesture()
        }

        func canvasDidCompleteLasso(polygon: [Vec2], selectedIDs: [UUID]) {
            parent.onCompleteLasso(polygon, selectedIDs)
        }

        func canvasDidUpdateLassoDrag(translation: Vec2, ended: Bool) {
            parent.onUpdateLassoDrag(translation, ended)
        }

        func canvasDidClearLassoSelection() {
            parent.onClearLassoSelection()
        }

        func canvasDidTapStrokeWithAudio(offsetSeconds: Double) {
            parent.onTapStrokeAudio(offsetSeconds)
        }

        func canvasDidCreateTapeStrip(points: [Vec2]) {
            parent.onCreateTapeStrip(points)
        }

        func canvasDidTapTapeStrip(id: UUID) {
            parent.onTapTapeStrip(id)
        }

        func canvasDidTapTextCanvas(at point: Vec2) {
            parent.onTapTextCanvas(point)
        }

        func canvasDidSingleFingerTapCanvas(at point: Vec2) {
            parent.onSingleFingerTapCanvas(point)
        }

        func canvasDidDoubleTapCanvas(at point: Vec2) {
            parent.onDoubleTapCanvas?(point)
        }

        func canvasDidTapFillShape(at point: Vec2) {
            parent.onTapFillShape(point)
        }

        func canvasDidRequestTwoFingerUndo() {
            parent.onTwoFingerUndo()
        }

        func canvasDidRequestThreeFingerRedo() {
            parent.onThreeFingerRedo()
        }

        func canvasDidRequestPencilDoubleTapToggle() {
            parent.onPencilDoubleTap()
        }

        func canvasDidRequestPencilSqueezePalette(at viewPoint: CGPoint?) {
            parent.onPencilSqueezePalette(viewPoint)
        }

        func canvasDidRequestMultiNoteSwitcher() {
            parent.onMultiNoteSwitcher()
        }

        func canvasDidLongPressBlankCanvas(at canvasPoint: Vec2) {
            parent.onLongPressBlankCanvas(canvasPoint)
        }

        func canvasDidUpdateViewport(_ viewport: CanvasViewportTransform) {
            parent.onViewportChange(viewport)
        }
    }
}

// MARK: - PDF Page Underlay View (UIView subclass for crisp vector PDF pages)

private struct PDFBackgroundCanvasLayer: UIViewRepresentable {
    let document: VeritasDocument
    let viewport: CanvasViewportTransform
    let assetDirectory: URL
    var liveWhiteboardPDFTransform: (id: UUID, rect: RectD)? = nil
    var committedWhiteboardPDFOverrides: [UUID: RectD] = [:]
    var lassoShiftedPDFPageIDs: Set<UUID> = []
    var lassoDragTranslation: Vec2 = .zero

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> PDFCanvasHostView {
        let v = PDFCanvasHostView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        v.isOpaque = false
        v.contentMode = .redraw
        return v
    }

    func updateUIView(_ uiView: PDFCanvasHostView, context: Context) {
        let pageSig = document.pages.map {
            "\($0.id.uuidString)|\($0.pdfAssetFilename ?? "")|\($0.pdfPageIndex ?? -1)|\($0.originX ?? 0)|\($0.originY ?? 0)|\($0.width)|\($0.height)"
        }
        // The live drag translation only affects the PDF layer when a page is
        // actually part of the lasso selection. Ignoring it otherwise prevents
        // every drag tick (e.g. dragging an image) from forcing a full PDF
        // re-render on the Infinite Canvas.
        let effectiveLassoTranslation = lassoShiftedPDFPageIDs.isEmpty ? Vec2.zero : lassoDragTranslation
        let c = context.coordinator
        let dirty =
            c.lastDocID != document.id ||
            c.lastLayoutMode != document.layoutMode ||
            c.lastPagesSignature != pageSig ||
            c.lastViewport != viewport ||
            c.lastAssetDir != assetDirectory ||
            c.lastLiveID != liveWhiteboardPDFTransform?.id ||
            c.lastLiveRect != liveWhiteboardPDFTransform?.rect ||
            c.lastCommittedOverrides != committedWhiteboardPDFOverrides ||
            c.lastLassoIDs != lassoShiftedPDFPageIDs ||
            c.lastLassoTranslation != effectiveLassoTranslation

        uiView.document = document
        uiView.viewport = viewport
        uiView.assetDirectory = assetDirectory
        uiView.liveWhiteboardPDFTransform = liveWhiteboardPDFTransform
        uiView.committedWhiteboardPDFOverrides = committedWhiteboardPDFOverrides
        uiView.lassoShiftedPDFPageIDs = lassoShiftedPDFPageIDs
        uiView.lassoDragTranslation = effectiveLassoTranslation

        if dirty {
            c.lastDocID = document.id
            c.lastLayoutMode = document.layoutMode
            c.lastPagesSignature = pageSig
            c.lastViewport = viewport
            c.lastAssetDir = assetDirectory
            c.lastLiveID = liveWhiteboardPDFTransform?.id
            c.lastLiveRect = liveWhiteboardPDFTransform?.rect
            c.lastCommittedOverrides = committedWhiteboardPDFOverrides
            c.lastLassoIDs = lassoShiftedPDFPageIDs
            c.lastLassoTranslation = effectiveLassoTranslation
            uiView.setNeedsDisplay()
        }
    }

    final class Coordinator {
        var lastDocID: UUID?
        var lastLayoutMode: CanvasLayoutMode?
        var lastPagesSignature: [String] = []
        var lastViewport = CanvasViewportTransform()
        var lastAssetDir: URL?
        var lastLiveID: UUID?
        var lastLiveRect: RectD?
        var lastCommittedOverrides: [UUID: RectD] = [:]
        var lastLassoIDs: Set<UUID> = []
        var lastLassoTranslation: Vec2 = .zero
    }

    final class PDFCanvasHostView: UIView {
        var document: VeritasDocument?
        var viewport = CanvasViewportTransform()
        var assetDirectory: URL?
        var liveWhiteboardPDFTransform: (id: UUID, rect: RectD)?
        var committedWhiteboardPDFOverrides: [UUID: RectD] = [:]
        var lassoShiftedPDFPageIDs: Set<UUID> = []
        var lassoDragTranslation: Vec2 = .zero
        private var cachedPDFDocs: [String: PDFDocument] = [:]

        private static let renderedPageCache: NSCache<NSString, UIImage> = {
            let c = NSCache<NSString, UIImage>()
            c.countLimit = 48
            return c
        }()

        private static let latestPageCache: NSCache<NSString, UIImage> = {
            let c = NSCache<NSString, UIImage>()
            c.countLimit = 48
            return c
        }()

        override func draw(_ rect: CGRect) {
            guard let document, let assetDirectory, let cg = UIGraphicsGetCurrentContext() else { return }

            var cumulativeY = 0.0
            for page in document.pages {
                let pageOrigin: Vec2
                let pageW: Double
                let pageH: Double
                if document.layoutMode == .whiteboard {
                    let committed = committedWhiteboardPDFOverrides[page.id]
                    if let ov = liveWhiteboardPDFTransform, ov.id == page.id {
                        pageOrigin = Vec2(ov.rect.x, ov.rect.y)
                        pageW = ov.rect.width
                        pageH = ov.rect.height
                    } else if let committed {
                        pageOrigin = Vec2(committed.x, committed.y)
                        pageW = committed.width
                        pageH = committed.height
                    } else if lassoShiftedPDFPageIDs.contains(page.id) {
                        pageOrigin = Vec2((page.originX ?? 0.0) + lassoDragTranslation.x, (page.originY ?? 0.0) + lassoDragTranslation.y)
                        pageW = page.width
                        pageH = page.height
                    } else {
                        pageOrigin = Vec2(page.originX ?? 0.0, page.originY ?? 0.0)
                        pageW = page.width
                        pageH = page.height
                    }
                } else {
                    pageOrigin = Vec2(0.0, cumulativeY)
                    pageW = page.width
                    pageH = page.height
                }
                let origin = viewport.canvasToView(pageOrigin)
                let w = CGFloat(pageW) * viewport.zoom
                let h = CGFloat(pageH) * viewport.zoom
                let pageRect = CGRect(x: origin.x, y: origin.y, width: w, height: h)

                if pageRect.intersects(bounds),
                   let filename = page.pdfAssetFilename,
                   let pdfIdx = page.pdfPageIndex {
                    let pdfDoc: PDFDocument?
                    if let cached = cachedPDFDocs[filename] {
                        pdfDoc = cached
                    } else {
                        let pdfURL = PDFAndExportManager.resolveAssetURL(filename: filename, assetDirectory: assetDirectory)
                        let loaded = PDFDocument(url: pdfURL)
                        if loaded == nil {
                            AppLogManager.shared.log(.error, category: "PDF", "Failed loading PDFDocument at \(pdfURL.path)")
                        }
                        cachedPDFDocs[filename] = loaded
                        pdfDoc = loaded
                    }

                    if let pdfPage = pdfDoc?.page(at: pdfIdx) {
                        let crop = pdfPage.bounds(for: .cropBox)
                        let isRotated = (pdfPage.rotation % 180 != 0)
                        let uprightW = max(1, isRotated ? crop.height : crop.width)
                        let uprightH = max(1, isRotated ? crop.width : crop.height)

                        let scale = max(contentScaleFactor, window?.screen.scale ?? 2.0)
                        let maxPxDim = max(max(64.0, pageRect.width * scale), max(64.0, pageRect.height * scale))
                        let bucketPx = min(1800, max(512, Int(ceil(maxPxDim / 256.0)) * 256))
                        let exactKey = "\(assetDirectory.lastPathComponent)|\(filename)|\(pdfIdx)|\(bucketPx)" as NSString
                        let latestKey = "\(assetDirectory.lastPathComponent)|\(filename)|\(pdfIdx)|latest" as NSString

                        let isActivelyTransforming = (liveWhiteboardPDFTransform?.id == page.id) ||
                            lassoShiftedPDFPageIDs.contains(page.id)

                        let bitmap: UIImage?
                        if let exact = Self.renderedPageCache.object(forKey: exactKey) {
                            bitmap = exact
                        } else if isActivelyTransforming, let fastReuse = Self.latestPageCache.object(forKey: latestKey) {
                            bitmap = fastReuse
                        } else {
                            let aspect = uprightH / uprightW
                            let renderW = uprightW >= uprightH ? CGFloat(bucketPx) : max(64, CGFloat(bucketPx) / aspect)
                            let renderH = uprightW >= uprightH ? max(64, CGFloat(bucketPx) * aspect) : CGFloat(bucketPx)
                            let renderSize = CGSize(width: renderW, height: renderH)
                            let format = UIGraphicsImageRendererFormat()
                            format.scale = 1.0
                            format.opaque = true
                            let renderer = UIGraphicsImageRenderer(size: renderSize, format: format)
                            let rendered = renderer.image { ctx in
                                let rcg = ctx.cgContext
                                rcg.setFillColor(UIColor.white.cgColor)
                                rcg.fill(CGRect(origin: .zero, size: renderSize))
                                rcg.translateBy(x: 0, y: renderH)
                                rcg.scaleBy(x: renderW / uprightW, y: -(renderH / uprightH))
                                pdfPage.draw(with: .cropBox, to: rcg)
                            }
                            Self.renderedPageCache.setObject(rendered, forKey: exactKey)
                            Self.latestPageCache.setObject(rendered, forKey: latestKey)
                            bitmap = rendered
                        }

                        if let bitmap {
                            cg.saveGState()
                            cg.setBlendMode(.normal)
                            cg.setAlpha(1.0)
                            cg.clip(to: pageRect)
                            UIColor.white.setFill()
                            cg.fill(pageRect)
                            bitmap.draw(in: pageRect)
                            cg.restoreGState()
                        }
                    }
                }
                cumulativeY += page.height + 16.0
            }
        }
    }
}

// MARK: - Shared Shape & Tape Eraser / Hit-Test Helper

private enum CanvasShapeEraserHelper {
    static func tapeBoundingRect(_ tape: TapeStrip) -> RectD {
        let pts = tape.pathPoints
        guard let first = pts.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in pts.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        let pad = max(8.0, tape.thickness * 0.5)
        return RectD(x: minX - pad, y: minY - pad, width: (maxX - minX) + pad * 2.0, height: (maxY - minY) + pad * 2.0)
    }

    static func tapeIntersectsPolygon(_ tape: TapeStrip, polygon: [Vec2], spatialIndex: SpatialStrokeIndex) -> Bool {
        let pts = tape.pathPoints
        guard pts.count >= 2 else { return false }
        let pad = max(8.0, tape.thickness * 0.5)
        for k in 0..<(pts.count - 1) {
            let a = pts[k], b = pts[k + 1]
            let segRect = RectD(
                x: min(a.x, b.x) - pad,
                y: min(a.y, b.y) - pad,
                width: abs(b.x - a.x) + pad * 2.0,
                height: abs(b.y - a.y) + pad * 2.0
            )
            if spatialIndex.rectIntersectsPolygon(segRect, polygon: polygon) {
                return true
            }
        }
        return false
    }

    @discardableResult
    static func eraseShapesAndTapes(
        in doc: inout VeritasDocument,
        from a: Vec2,
        to b: Vec2,
        radius: Double,
        mode: EraserMode,
        activeMasks: inout [UUID: Int],
        beforeFirstMutation: () -> Void
    ) -> Bool {
        var didMutate = false

        // 1. Tapes: .whole deletes entire strip; .partial splits touched segment cleanly
        if mode == .whole {
            var erasedAny = false
            let remainingTapes = doc.tapes.filter { tape in
                let pts = tape.pathPoints
                let hitR = radius + tape.thickness * 0.45
                for idx in 0..<max(0, pts.count - 1) {
                    let d0 = HoldToSnapRecognizer.pointToSegmentDistance(pts[idx], a, b)
                    let d1 = HoldToSnapRecognizer.pointToSegmentDistance(pts[idx + 1], a, b)
                    let d2 = HoldToSnapRecognizer.pointToSegmentDistance(a, pts[idx], pts[idx + 1])
                    let d3 = HoldToSnapRecognizer.pointToSegmentDistance(b, pts[idx], pts[idx + 1])
                    if min(min(d0, d1), min(d2, d3)) <= hitR {
                        erasedAny = true
                        return false
                    }
                }
                return true
            }
            if erasedAny {
                beforeFirstMutation()
                doc.tapes = remainingTapes
                didMutate = true
            }
        } else {
            var updatedTapes: [TapeStrip] = []
            var tapeMutated = false
            for tape in doc.tapes {
                let hitR = radius + tape.thickness * 0.30
                let split = splitTapeStrip(tape, erasingFrom: a, to: b, hitRadius: hitR)
                if split.changed {
                    tapeMutated = true
                    updatedTapes.append(contentsOf: split.pieces)
                } else {
                    updatedTapes.append(tape)
                }
            }
            if tapeMutated {
                beforeFirstMutation()
                doc.tapes = updatedTapes
                didMutate = true
            }
        }

        // 2. Shapes: .whole deletes entire shape; .partial carves clean vector cutout mask
        if mode == .whole {
            var shapeHit = false
            let remainingShapes = doc.shapes.filter { shape in
                guard !shape.isLocked else { return true }
                if shapeIntersectsEraseSegment(shape, a: a, b: b, radius: radius) {
                    shapeHit = true
                    return false
                }
                return true
            }
            if shapeHit {
                beforeFirstMutation()
                doc.shapes = remainingShapes
                didMutate = true
            }
        } else {
            var shapeMasked = false
            for i in doc.shapes.indices {
                let shape = doc.shapes[i]
                guard !shape.isLocked else { continue }
                if shapeIntersectsEraseSegment(shape, a: a, b: b, radius: radius) {
                    beforeFirstMutation()
                    if let activeMaskIdx = activeMasks[shape.id],
                       doc.shapes[i].erasedPaths.indices.contains(activeMaskIdx) {
                        if let lastPt = doc.shapes[i].erasedPaths[activeMaskIdx].points.last {
                            if lastPt.distance(to: a) > 1.0 {
                                doc.shapes[i].erasedPaths[activeMaskIdx].points.append(a)
                            }
                            if b.distance(to: a) > 0.5 {
                                doc.shapes[i].erasedPaths[activeMaskIdx].points.append(b)
                            }
                        }
                    } else {
                        let newMask = ErasedMaskPath(points: [a, b], radius: radius)
                        doc.shapes[i].erasedPaths.append(newMask)
                        activeMasks[shape.id] = doc.shapes[i].erasedPaths.count - 1
                    }
                    shapeMasked = true
                } else {
                    activeMasks.removeValue(forKey: shape.id)
                }
            }
            if shapeMasked {
                didMutate = true
            }
        }
        return didMutate
    }

    static func shapeIntersectsEraseSegment(_ shape: ShapeObject, a: Vec2, b: Vec2, radius: Double) -> Bool {
        let hitR = radius + max(shape.strokeWidth * 0.5, 4.0)
        if shape.kind == .connector || shape.kind == .arrow {
            let p1 = shape.lineStart ?? Vec2(shape.rect.x, shape.rect.y)
            let p2 = shape.lineEnd ?? Vec2(shape.rect.x + shape.rect.width, shape.rect.y + shape.rect.height)
            let samples = max(2, Int(ceil(a.distance(to: b) / max(2.0, hitR * 0.5))))
            for s in 0...samples {
                let tSeg = Double(s) / Double(samples)
                let q = Vec2(a.x + (b.x - a.x) * tSeg, a.y + (b.y - a.y) * tSeg)
                if let cp = shape.controlPoint {
                    let steps = 12
                    var prev = p1
                    for k in 1...steps {
                        let t = Double(k) / Double(steps)
                        let u = 1.0 - t
                        let cur = Vec2(
                            u * u * p1.x + 2.0 * u * t * cp.x + t * t * p2.x,
                            u * u * p1.y + 2.0 * u * t * cp.y + t * t * p2.y
                        )
                        if HoldToSnapRecognizer.pointToSegmentDistance(q, prev, cur) <= hitR {
                            return true
                        }
                        prev = cur
                    }
                } else if HoldToSnapRecognizer.pointToSegmentDistance(q, p1, p2) <= hitR {
                    return true
                }
            }
            return false
        }

        let r = shape.rect
        let pad = hitR + max(r.width, r.height) * 0.42
        let broad = r.insetBy(dx: -pad, dy: -pad)
        guard broad.contains(a) || broad.contains(b) || broad.contains(Vec2((a.x + b.x) * 0.5, (a.y + b.y) * 0.5)) else {
            return false
        }

        let localRect = CGRect(x: 0, y: 0, width: max(1, r.width), height: max(1, r.height))
        let swiftPath = PaperCanvasUnderlayView.shapePath(for: shape, in: localRect, zoom: 1.0)
        var xf = CGAffineTransform(translationX: r.midX, y: r.midY)
        if abs(shape.rotation) > 1e-4 {
            xf = xf.rotated(by: CGFloat(shape.rotation))
        }
        xf = xf.translatedBy(x: -CGFloat(r.width) * 0.5, y: -CGFloat(r.height) * 0.5)
        guard let worldPath = swiftPath.cgPath.copy(using: &xf) else { return false }

        let strokedPath = worldPath.copy(
            strokingWithWidth: CGFloat(hitR * 2.0),
            lineCap: .round,
            lineJoin: .round,
            miterLimit: 4.0
        )
        let samples = max(2, Int(ceil(a.distance(to: b) / max(2.0, hitR * 0.5))))
        for s in 0...samples {
            let t = Double(s) / Double(samples)
            let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            if shape.fillColor != nil && worldPath.contains(p) {
                return true
            }
            if strokedPath.contains(p) {
                return true
            }
        }
        return false
    }

    static func splitTapeStrip(_ tape: TapeStrip, erasingFrom a: Vec2, to b: Vec2, hitRadius: Double) -> (changed: Bool, pieces: [TapeStrip]) {
        let raw = tape.pathPoints
        guard raw.count >= 2 else { return (false, [tape]) }
        var dense: [Vec2] = [raw[0]]
        for i in 0..<(raw.count - 1) {
            let p0 = raw[i], p1 = raw[i + 1]
            let dist = p0.distance(to: p1)
            let steps = max(1, Int(ceil(dist / 3.0)))
            for s in 1...steps {
                let t = Double(s) / Double(steps)
                dense.append(Vec2(p0.x + (p1.x - p0.x) * t, p0.y + (p1.y - p0.y) * t))
            }
        }
        var didHitAny = false
        var runs: [[Vec2]] = []
        var cur: [Vec2] = []
        for pt in dense {
            let hit = HoldToSnapRecognizer.pointToSegmentDistance(pt, a, b) <= hitRadius
            if hit {
                didHitAny = true
                if cur.count >= 2 { runs.append(cur) }
                cur.removeAll(keepingCapacity: true)
            } else {
                cur.append(pt)
            }
        }
        if cur.count >= 2 { runs.append(cur) }
        guard didHitAny else { return (false, [tape]) }

        let pieces: [TapeStrip] = runs.compactMap { pts in
            guard pts.count >= 2, (pts.first?.distance(to: pts.last!) ?? 0) >= 3.0 || pts.count >= 3 else { return nil }
            return TapeStrip(
                id: UUID(),
                start: pts.first!,
                end: pts.last!,
                points: pts,
                thickness: tape.thickness,
                color: tape.color,
                pattern: tape.pattern,
                isRevealed: tape.isRevealed,
                pageIndex: tape.pageIndex
            )
        }
        return (true, pieces)
    }

    static func hitTestShape(in document: VeritasDocument, at pt: Vec2, zoom: CGFloat) -> UUID? {
        let zoomScale = max(Double(zoom), 0.25)
        let cgPt = CGPoint(x: pt.x, y: pt.y)

        for shape in document.shapes.reversed() {
            let hitWidth = max(28.0 / zoomScale, shape.strokeWidth + 14.0)
            if shape.kind == .connector || shape.kind == .arrow {
                let p1 = shape.lineStart ?? Vec2(shape.rect.x, shape.rect.y)
                let p2 = shape.lineEnd ?? Vec2(shape.rect.x + shape.rect.width, shape.rect.y + shape.rect.height)
                let cgPath = CGMutablePath()
                cgPath.move(to: CGPoint(x: p1.x, y: p1.y))
                if let cp = shape.controlPoint {
                    cgPath.addQuadCurve(to: CGPoint(x: p2.x, y: p2.y), control: CGPoint(x: cp.x, y: cp.y))
                } else {
                    cgPath.addLine(to: CGPoint(x: p2.x, y: p2.y))
                }
                let stroked = cgPath.copy(strokingWithWidth: CGFloat(hitWidth), lineCap: .round, lineJoin: .round, miterLimit: 4.0)
                if stroked.contains(cgPt) {
                    return shape.id
                }
                continue
            }

            let r = shape.rect
            let broadPad = hitWidth + max(r.width, r.height) * 0.42
            guard r.insetBy(dx: -broadPad, dy: -broadPad).contains(pt) else { continue }

            let localRect = CGRect(x: 0, y: 0, width: max(1, r.width), height: max(1, r.height))
            let swiftPath = PaperCanvasUnderlayView.shapePath(for: shape, in: localRect, zoom: 1.0)
            var xf = CGAffineTransform(translationX: r.midX, y: r.midY)
            if abs(shape.rotation) > 1e-4 {
                xf = xf.rotated(by: CGFloat(shape.rotation))
            }
            xf = xf.translatedBy(x: -CGFloat(r.width) * 0.5, y: -CGFloat(r.height) * 0.5)
            guard let worldPath = swiftPath.cgPath.copy(using: &xf) else { continue }

            if shape.fillColor != nil && worldPath.contains(cgPt) {
                return shape.id
            }
            let stroked = worldPath.copy(strokingWithWidth: CGFloat(hitWidth), lineCap: .round, lineJoin: .round, miterLimit: 4.0)
            if stroked.contains(cgPt) {
                return shape.id
            }
            if let label = shape.labelText, !label.isEmpty, worldPath.contains(cgPt) {
                return shape.id
            }
        }
        return nil
    }
}

private enum StickerMiniCanvasAttachmentHelper {
    static func isPaperCanvasSticker(_ sticker: StickerObject) -> Bool {
        VeritasBuiltInSticker(rawValue: sticker.stickerKind)?.family == .paper
    }

    static func hasActiveSticker(_ pid: UUID?, in stickers: [StickerObject]) -> Bool {
        guard let pid else { return false }
        return stickers.contains { $0.id == pid }
    }

    static func owningPaperSticker(
        for point: Vec2,
        pageIndex: Int,
        in stickers: [StickerObject],
        layoutMode: CanvasLayoutMode,
        excluding: Set<UUID> = []
    ) -> StickerObject? {
        stickers.reversed().first { st in
            guard !excluding.contains(st.id), isPaperCanvasSticker(st) else { return false }
            if layoutMode != .whiteboard && st.pageIndex != pageIndex { return false }
            return st.rect.contains(point)
        }
    }

    static func owningPaperSticker(
        forRect rect: RectD,
        pageIndex: Int,
        in stickers: [StickerObject],
        layoutMode: CanvasLayoutMode,
        excluding: Set<UUID> = []
    ) -> StickerObject? {
        let mid = Vec2(rect.midX, rect.midY)
        let area = max(rect.width * rect.height, 1.0)
        return stickers.reversed().first { st in
            guard !excluding.contains(st.id), isPaperCanvasSticker(st) else { return false }
            if layoutMode != .whiteboard && st.pageIndex != pageIndex { return false }
            if st.rect.contains(mid) { return true }
            let ix = max(0.0, min(st.rect.maxX, rect.maxX) - max(st.rect.x, rect.x))
            let iy = max(0.0, min(st.rect.maxY, rect.maxY) - max(st.rect.y, rect.y))
            return (ix * iy) >= area * 0.35
        }
    }

    static func attachStrokeIfEligible(
        _ stroke: inout InkStroke,
        in stickers: [StickerObject],
        layoutMode: CanvasLayoutMode,
        excluding: Set<UUID> = []
    ) {
        if hasActiveSticker(stroke.parentStickerID, in: stickers) { return }
        let startPt = stroke.segments.first?.p0 ?? Vec2(stroke.bounds.midX, stroke.bounds.midY)
        if let owner = owningPaperSticker(for: startPt, pageIndex: stroke.pageIndex, in: stickers, layoutMode: layoutMode, excluding: excluding)
            ?? owningPaperSticker(forRect: stroke.bounds, pageIndex: stroke.pageIndex, in: stickers, layoutMode: layoutMode, excluding: excluding) {
            stroke.parentStickerID = owner.id
        } else if stroke.parentStickerID != nil {
            stroke.parentStickerID = nil
        }
    }

    static func attachShapeIfEligible(
        _ shape: inout ShapeObject,
        in stickers: [StickerObject],
        layoutMode: CanvasLayoutMode,
        excluding: Set<UUID> = []
    ) {
        if hasActiveSticker(shape.parentStickerID, in: stickers) { return }
        let owner: StickerObject?
        if shape.kind == .connector || shape.kind == .arrow,
           let ls = shape.lineStart,
           let le = shape.lineEnd {
            let mid = (ls + le) * 0.5
            owner = owningPaperSticker(for: mid, pageIndex: shape.pageIndex, in: stickers, layoutMode: layoutMode, excluding: excluding)
                ?? owningPaperSticker(for: ls, pageIndex: shape.pageIndex, in: stickers, layoutMode: layoutMode, excluding: excluding)
                ?? owningPaperSticker(for: le, pageIndex: shape.pageIndex, in: stickers, layoutMode: layoutMode, excluding: excluding)
        } else {
            owner = owningPaperSticker(forRect: shape.rect, pageIndex: shape.pageIndex, in: stickers, layoutMode: layoutMode, excluding: excluding)
        }
        if let owner {
            shape.parentStickerID = owner.id
            shape.zOrder = max(shape.zOrder, owner.zOrder + 0.25)
        } else if shape.parentStickerID != nil {
            shape.parentStickerID = nil
        }
    }

    static func attachTextBoxIfEligible(
        _ box: inout NoteTextBox,
        in stickers: [StickerObject],
        inkZOrder: Double,
        layoutMode: CanvasLayoutMode,
        excluding: Set<UUID> = []
    ) {
        if hasActiveSticker(box.parentStickerID, in: stickers) { return }
        if let owner = owningPaperSticker(forRect: box.rect, pageIndex: box.pageIndex, in: stickers, layoutMode: layoutMode, excluding: excluding) {
            box.parentStickerID = owner.id
            box.zOrder = max(box.zOrder, max(inkZOrder + 0.5, owner.zOrder + 0.5))
        } else if box.parentStickerID != nil {
            box.parentStickerID = nil
        }
    }
}

// MARK: - Secondary Side-by-Side Split Note Pane

private struct SecondarySplitPaneView: View {
    enum TappedSelection: Equatable {
        case shape(UUID)
        case textBox(UUID)
        case image(UUID)
        case sticker(UUID)
        case media(UUID)
        /// An imported PDF page on the Infinite Canvas (selected from the
        /// Page & Media Drawer).
        case pdf(UUID)

        var isImageCase: Bool {
            if case .image = self { return true }
            return false
        }
    }

    @Binding var document: VeritasDocument
    @Binding var settingsBinding: VeritasSettings
    let store: VeritasLibraryStore
    let ocrIndexer: VisionOCRIndexer
    let audioManager: AudioSyncManager
    let palette: VeritasThemePalette
    let contentMatchesTheme: Bool
    let assetDirectory: URL
    let stickersDirectory: URL
    let activeTool: ActiveEditorTool
    let eraserMode: EraserMode
    let eraserRadius: Double
    let activeColor: ColorRGBA
    let activeBaseWidth: Double
    let activeDashPattern: InkDashPattern
    let activeNibAngle: Double
    let activeShapeKind: GeometricShapeKind
    let activeShapeHasStroke: Bool
    let activeShapeFillColor: ColorRGBA?
    let activeTapeColor: ColorRGBA
    let activeTapeThickness: Double
    let activePointerColor: ColorRGBA
    let activePointerHasTail: Bool
    let lassoBoxMode: Bool
    let calibrationPreset: InkCalibrationPreset
    let settings: VeritasSettings
    let isPrimaryTextDoc: Bool
    let isDualCanvasSplit: Bool
    @Binding var activeToolBinding: ActiveEditorTool
    @Binding var isRulerVisibleBinding: Bool
    @Binding var isCompassVisibleBinding: Bool
    @Binding var eraserModeBinding: EraserMode
    @Binding var eraserRadiusBinding: Double
    @Binding var styleStateBinding: ToolbarToolStyleState
    @Binding var calibrationPresetBinding: InkCalibrationPreset
    let isFocusedPane: Bool
    @Binding var canUndoExternal: Bool
    @Binding var canRedoExternal: Bool
    @Binding var isPageDrawerPresented: Bool
    let externalUndoTrigger: Int
    let externalRedoTrigger: Int
    let onFocusPane: () -> Void
    let onSaveDebounced: (VeritasDocument) -> Void
    let onOpenSettings: () -> Void
    let onOpenTemplates: () -> Void
    let onOpenAudioSheet: () -> Void
    let onInsertPhotoLibrary: () -> Void
    let onInsertImageFile: () -> Void
    let onScanDocument: (() -> Void)?
    let onExportPDF: () -> Void
    let onExportVeritas: () -> Void
    let onPencilDoubleTap: () -> Void
    let onPencilSqueezePalette: (CGPoint?, CGSize) -> Void
    let onSwapWithPrimary: () -> Void
    let onClose: () -> Void
    var onTapSyncedAudio: (Double) -> Void = { _ in }
    var onToast: (String) -> Void = { _ in }
    /// Opens the shared "Insert into Note" dialog in the parent, targeted at this pane.
    var onOpenInsertActionDialog: () -> Void = {}
    var externalHighlightJump: (nonce: UUID, pageIndex: Int, normRect: RectD)? = nil
    var onOpenDeepLink: (VeritasDeepLinkSource) -> Void = { _ in }
    var onPullExcerptToOtherPane: (VeritasExcerptPullKind, Int, RectD) -> Void = { _, _, _ in }
    var onJumpToBacklink: (VeritasLibraryStore.VeritasBacklinkReference) -> Void = { _ in }
    var onBacklinksChanged: () -> Void = {}
    @Binding var visibleCanvasCenterBinding: Vec2
    @Binding var paneSizeBinding: CGSize
    @Binding var viewportSnapshotBinding: CanvasViewportTransform
    var onCrossPaneDragUpdate: (CGPoint, String) -> Void = { _, _ in }
    var onCrossPaneDropPayload: (VeritasEditorClipboard.LinkedExcerptPayload, CGPoint) -> Bool = { _, _ in false }
    var onCrossPaneCancel: () -> Void = {}

    @State private var viewport = CanvasViewportTransform(offset: CGPoint(x: 40, y: 70), zoom: 0.72)
    @State private var spatialIndex = SpatialStrokeIndex()
    @State private var splitLongPressTagTarget: NoteEditorView.LongPressTagTarget? = nil
    @State private var splitCustomTagDraft = ""
    @State private var splitCrossDragStartRect: RectD? = nil
    /// See `NoteEditorView.canvasStructureNonce` — forces an immediate Metal
    /// redraw after Page Drawer structural edits in this pane.
    @State private var canvasStructureNonce = 0
    @State private var undoStack: [VeritasDocument] = []
    @State private var redoStack: [VeritasDocument] = []
    @State private var splitHighlightedHitRect: (pageIndex: Int, normRect: RectD)? = nil
    @State private var splitLassoPDFRegion: (pageIndex: Int, canvasRect: RectD)? = nil
    @State private var splitPendingTextBoxWordSelect: (boxID: UUID, trigger: RichTextWordSelectionTrigger)? = nil
    @State private var splitPdfWordSelection: PDFAndExportManager.PDFWordSelectionMatch? = nil
    @State private var splitPdfWordExpandedToLine: Bool = false
    @State private var splitBacklinksByPage: [Int: [VeritasLibraryStore.VeritasBacklinkReference]] = [:]

    @State private var hasPushedEraseUndo = false
    @State private var didEraseMutate = false
    @State private var activeShapeMasks: [UUID: Int] = [:]
    @State private var showSplitSqueezeArchMenu = false
    @State private var splitSqueezeArchAnchor: CGPoint = .zero
    @State private var lastSplitPencilSqueezeAt: Date = .distantPast

    @State private var lassoSelectedStrokeIDs: [UUID] = []
    @State private var lassoSelectedShapeIDs: [UUID] = []
    @State private var lassoSelectedTextBoxIDs: [UUID] = []
    @State private var lassoSelectedImageIDs: [UUID] = []
    @State private var lassoSelectedStickerIDs: [UUID] = []
    @State private var lassoSelectedMediaIDs: [UUID] = []
    @State private var lassoSelectedTapeIDs: [UUID] = []
    @State private var lassoSelectedMindMapIDs: [UUID] = []
    @State private var lassoSelectedPinIDs: [UUID] = []
    @State private var lassoSelectedTableIDs: [UUID] = []
    @State private var lassoSelectedPDFPageIDs: [UUID] = []
    @State private var lassoSelectionPolygon: [Vec2] = []
    @State private var lassoSelectionRect: RectD = .zero
    @State private var lassoDragTranslationCanvas: Vec2 = .zero
    @State private var alignmentKeyObjectID: UUID? = nil
    @State private var isKeyObjectAlignmentMode: Bool = false

    @State private var tappedSelection: TappedSelection?
    @State private var editingTextBoxID: UUID?
    @State private var selectedTableID: UUID?
    @State private var editingTableCell: VeritasTableCellSelection?
    @State private var selectedMindMapNodeRef: VeritasMindMapNodeSelection?
    @State private var editingPinID: UUID?
    /// Long-press (press-and-hold) menu anchor in canvas coordinates — mirrors the
    /// primary pane's `longPressCanvasMenuPoint`.
    @State private var longPressCanvasMenuPoint: Vec2?

    private var hasLassoSelection: Bool {
        splitLassoPDFRegion != nil ||
        !lassoSelectedStrokeIDs.isEmpty ||
        !lassoSelectedShapeIDs.isEmpty ||
        !lassoSelectedTextBoxIDs.isEmpty ||
        !lassoSelectedImageIDs.isEmpty ||
        !lassoSelectedStickerIDs.isEmpty ||
        !lassoSelectedMediaIDs.isEmpty ||
        !lassoSelectedTapeIDs.isEmpty ||
        !lassoSelectedMindMapIDs.isEmpty ||
        !lassoSelectedPinIDs.isEmpty ||
        !lassoSelectedTableIDs.isEmpty ||
        !lassoSelectedPDFPageIDs.isEmpty
    }

    private var shiftedLassoRect: RectD? {
        guard hasLassoSelection, lassoSelectionRect.width > 0 else { return nil }
        return RectD(
            x: lassoSelectionRect.x + lassoDragTranslationCanvas.x,
            y: lassoSelectionRect.y + lassoDragTranslationCanvas.y,
            width: lassoSelectionRect.width,
            height: lassoSelectionRect.height
        )
    }

    private var shiftedLassoPolygon: [Vec2] {
        guard hasLassoSelection, lassoSelectionPolygon.count >= 3 else { return [] }
        return lassoSelectionPolygon.map { $0 + lassoDragTranslationCanvas }
    }

    var body: some View {
        Group {
            if document.layoutMode == .textDocument {
                TextDocumentEditorView(
                    document: $document,
                    settings: $settingsBinding,
                    store: store,
                    ocrIndexer: ocrIndexer,
                    audioManager: audioManager,
                    palette: palette,
                    assetDirectory: assetDirectory,
                    hasNoteSwitcherTarget: false,
                    onBack: { onClose() },
                    onToggleSwitcher: {},
                    onSaveDocument: { updated in onSaveDebounced(updated) },
                    onOpenSettings: { onOpenSettings() },
                    onOpenTemplates: { onOpenTemplates() },
                    onOpenAudioSheet: { onOpenAudioSheet() },
                    onInsertPhotoLibrary: { onInsertPhotoLibrary() },
                    onInsertImageFile: { onInsertImageFile() },
                    onScanDocument: onScanDocument,
                    onExportPDF: { onExportPDF() },
                    onExportVeritas: { onExportVeritas() },
                    isSplitSecondary: true,
                    onSwapSplit: onSwapWithPrimary,
                    onCloseSplit: onClose,
                    onOpenDeepLink: onOpenDeepLink,
                    onSendLinkedExcerptToOtherPane: { payload in
                        _ = onCrossPaneDropPayload(payload, .zero)
                    }
                )
            } else {
                GeometryReader { sGeo in
                    ZStack(alignment: .topTrailing) {
                        splitCanvasLayers(paneSize: sGeo.size)
                            .frame(width: sGeo.size.width, height: sGeo.size.height)
                            .ignoresSafeArea(.all, edges: .bottom)
                            .onAppear {
                                paneSizeBinding = sGeo.size
                                viewportSnapshotBinding = viewport
                                visibleCanvasCenterBinding = viewport.viewToCanvas(
                                    CGPoint(x: sGeo.size.width * 0.5, y: sGeo.size.height * 0.45)
                                )
                            }
                            .onChange(of: sGeo.size) { _, newSize in
                                paneSizeBinding = newSize
                                visibleCanvasCenterBinding = viewport.viewToCanvas(
                                    CGPoint(x: newSize.width * 0.5, y: newSize.height * 0.45)
                                )
                            }
                        if let menuPt = longPressCanvasMenuPoint {
                            splitLongPressCanvasActionBar(at: menuPt, containerSize: sGeo.size)
                        }
                        if !isDualCanvasSplit {
                            splitHeaderPill
                        }
                        if isPageDrawerPresented {
                            HStack {
                                Spacer()
                                splitPageManagerDrawer(paneSize: sGeo.size)
                            }
                            .frame(width: sGeo.size.width, height: sGeo.size.height)
                            .transition(.move(edge: .trailing))
                            .zIndex(44)
                        }
                        VStack(spacing: 8) {
                            Spacer()
                            if let editID = editingTextBoxID,
                               document.textBoxes.contains(where: { $0.id == editID }) {
                                splitTextFormattingBar(boxID: editID)
                            } else {
                                splitBottomActionPill
                                if isPrimaryTextDoc {
                                    splitFloatingToolbar(containerSize: sGeo.size)
                                        .padding(.horizontal, 8)
                                        .padding(.bottom, 12)
                                }
                            }
                        }
                        .frame(width: sGeo.size.width, height: sGeo.size.height)

                        if isPrimaryTextDoc && showSplitSqueezeArchMenu {
                            PencilSqueezeArchMenu(
                                activeTool: $activeToolBinding,
                                styleState: $styleStateBinding,
                                eraserMode: $eraserModeBinding,
                                eraserRadius: $eraserRadiusBinding,
                                palette: palette,
                                isDarkPaper: document.paperColor.isDarkPaper,
                                contentMatchesTheme: contentMatchesTheme,
                                anchorPoint: splitSqueezeArchAnchor,
                                containerSize: sGeo.size,
                                canUndo: !undoStack.isEmpty,
                                onUndo: { performSplitUndo() },
                                onColorPickCustom: { swiftUIColor in
                                    let uiColor = UIColor(swiftUIColor)
                                    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                                    uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
                                    let picked = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: Double(a))
                                    switch activeToolBinding {
                                    case .pencil: styleStateBinding.pencilColor = picked
                                    case .highlighter:
                                        let preservedAlpha = Double(a) < 0.999 ? Double(a) : max(0.05, styleStateBinding.highlighterColor.a)
                                        styleStateBinding.highlighterColor = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: preservedAlpha)
                                    case .shapes: styleStateBinding.shapeStrokeColor = picked
                                    default: styleStateBinding.penColor = picked
                                    }
                                },
                                onSqueezeToggle: {
                                    toggleSplitSqueezeArchMenu(at: nil, containerSize: sGeo.size)
                                },
                                onDismiss: {
                                    withAnimation(.spring(response: 0.20, dampingFraction: 0.86)) {
                                        showSplitSqueezeArchMenu = false
                                    }
                                }
                            )
                            .zIndex(46)
                        }
                    }
                    .frame(width: sGeo.size.width, height: sGeo.size.height)
                    .clipped()
                    .coordinateSpace(name: "EditorCanvasSpace")
                }
                .ignoresSafeArea(.all, edges: .bottom)
                .overlay(
                    RoundedRectangle(cornerRadius: 2)
                        .stroke(isFocusedPane ? palette.accentBlue.opacity(0.45) : Color.clear, lineWidth: 2)
                        .allowsHitTesting(false)
                )
                .onAppear {
                    spatialIndex.rebuild(from: document.strokes)
                    syncExternalUndoState()
                    refreshSplitBacklinks()
                    if let jump = externalHighlightJump {
                        splitJumpToSearchTarget(pageIndex: jump.pageIndex, normRect: jump.normRect, paneSize: UIScreen.main.bounds.size)
                    }
                }
                .onChange(of: document.id) { _, _ in
                    undoStack.removeAll()
                    redoStack.removeAll()
                    clearLassoSelection()
                    tappedSelection = nil
                    editingTextBoxID = nil
                    selectedTableID = nil
                    editingTableCell = nil
                    selectedMindMapNodeRef = nil
                    editingPinID = nil
                    splitHighlightedHitRect = nil
                    spatialIndex.rebuild(from: document.strokes)
                    syncExternalUndoState()
                    refreshSplitBacklinks()
                }
                .onChange(of: externalHighlightJump?.nonce) { _, _ in
                    if let jump = externalHighlightJump {
                        splitJumpToSearchTarget(pageIndex: jump.pageIndex, normRect: jump.normRect, paneSize: UIScreen.main.bounds.size)
                    }
                }
                .onChange(of: document.modifiedAt) { _, _ in
                    onBacklinksChanged()
                    refreshSplitBacklinks()
                }
                .onChange(of: externalUndoTrigger) { _, _ in
                    performSplitUndo()
                }
                .onChange(of: externalRedoTrigger) { _, _ in
                    performSplitRedo()
                }
            }
        }
    }

    private func splitCanvasLayers(paneSize: CGSize) -> some View {
        ZStack {
            splitBaseUnderlayView
            splitInkCanvasRepresentable(paneSize: paneSize)
            splitAboveInkOverlaysView(paneSize: paneSize)
        }
    }

    private var splitBaseUnderlayView: some View {
        ZStack {
            PaperBackgroundFillLayer(
                document: document,
                palette: palette,
                viewport: viewport
            )
            PaperCanvasUnderlayView(
                document: document,
                palette: palette,
                viewport: viewport,
                contentMatchesTheme: contentMatchesTheme,
                highlightedHitRect: nil,
                assetDirectory: assetDirectory,
                stickersDirectory: stickersDirectory,
                filterElementsAboveInk: false,
                includePattern: true,
                includeElements: false,
                includeSearchHighlight: false
            )
            PDFBackgroundCanvasLayer(
                document: document,
                viewport: viewport,
                assetDirectory: assetDirectory,
                lassoShiftedPDFPageIDs: Set(lassoSelectedPDFPageIDs),
                lassoDragTranslation: lassoDragTranslationCanvas
            )
            PaperCanvasUnderlayView(
                document: document,
                palette: palette,
                viewport: viewport,
                contentMatchesTheme: contentMatchesTheme,
                highlightedHitRect: nil,
                assetDirectory: assetDirectory,
                stickersDirectory: stickersDirectory,
                lassoShiftedShapeIDs: Set(lassoSelectedShapeIDs),
                lassoShiftedStickerIDs: Set(lassoSelectedStickerIDs),
                lassoShiftedTapeIDs: Set(lassoSelectedTapeIDs),
                lassoDragTranslation: lassoDragTranslationCanvas,
                filterElementsAboveInk: false,
                includePattern: false,
                includeElements: true,
                includeSearchHighlight: false
            )
        }
    }

    private func splitAboveInkOverlaysView(paneSize: CGSize) -> some View {
        ZStack {
            PaperCanvasUnderlayView(
                document: document,
                palette: palette,
                viewport: viewport,
                contentMatchesTheme: contentMatchesTheme,
                highlightedHitRect: nil,
                assetDirectory: assetDirectory,
                stickersDirectory: stickersDirectory,
                lassoShiftedShapeIDs: Set(lassoSelectedShapeIDs),
                lassoShiftedStickerIDs: Set(lassoSelectedStickerIDs),
                lassoShiftedTapeIDs: Set(lassoSelectedTapeIDs),
                lassoDragTranslation: lassoDragTranslationCanvas,
                filterElementsAboveInk: true,
                includePattern: false
            )
            .allowsHitTesting(false)

            if splitHighlightedHitRect != nil {
                PaperCanvasUnderlayView(
                    document: document,
                    palette: palette,
                    viewport: viewport,
                    contentMatchesTheme: contentMatchesTheme,
                    highlightedHitRect: splitHighlightedHitRect,
                    assetDirectory: assetDirectory,
                    stickersDirectory: stickersDirectory,
                    filterElementsAboveInk: false,
                    includePattern: false,
                    includeElements: false,
                    includeSearchHighlight: true
                )
                .allowsHitTesting(false)
            }

            splitTextBoxesOverlay

            if let splitPDFWord = splitPdfWordSelection {
                let activeRect = splitPdfWordExpandedToLine ? (splitPDFWord.lineCanvasRect ?? splitPDFWord.canvasRect) : splitPDFWord.canvasRect
                let tl = viewport.canvasToView(Vec2(activeRect.x, activeRect.y))
                let pw = max(14.0, CGFloat(activeRect.width) * viewport.zoom)
                let ph = max(12.0, CGFloat(activeRect.height) * viewport.zoom)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(palette.accentBlue.opacity(0.24))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .stroke(palette.accentBlue, lineWidth: 1.8)
                    )
                    .frame(width: pw + 4, height: ph + 4)
                    .position(x: tl.x + pw * 0.5, y: tl.y + ph * 0.5)
                    .allowsHitTesting(false)
            }

            splitDeepLinkJumpBadgesOverlay

            splitLassoAndSelectionOverlay

            CanvasRichObjectsOverlayLayer(
                document: $document,
                viewport: viewport,
                palette: palette,
                isDarkPaper: document.paperColor.isDarkPaper,
                contentMatchesTheme: contentMatchesTheme,
                selectedTableID: $selectedTableID,
                editingCell: $editingTableCell,
                selectedNodeRef: $selectedMindMapNodeRef,
                editingPinID: $editingPinID,
                containerSize: paneSize,
                lassoShiftedMindMapIDs: Set(lassoSelectedMindMapIDs),
                lassoShiftedPinIDs: Set(lassoSelectedPinIDs),
                lassoShiftedTableIDs: Set(lassoSelectedTableIDs),
                lassoDragTranslation: lassoDragTranslationCanvas,
                clampTableRect: { rect in splitClampedEmbedRect(rect).rect },
                onDuplicatePin: { pinID in
                    guard let src = document.pins.first(where: { $0.id == pinID }) else { return }
                    pushSplitUndo()
                    var updated = document
                    var copy = src
                    copy.id = UUID()
                    copy.title = src.title.isEmpty ? "Pin" : "\(src.title) Copy"
                    copy.position = Vec2(src.position.x + 28, src.position.y + 28)
                    updated.pins.append(copy)
                    updated.modifiedAt = Date()
                    document = updated
                    editingPinID = copy.id
                    onSaveDebounced(updated)
                },
                onPushUndo: { pushSplitUndo() },
                onSave: {
                    document.modifiedAt = Date()
                    onSaveDebounced(document)
                }
            )
            .frame(width: paneSize.width, height: paneSize.height)

            TapeCanvasOverlayView(
                document: document,
                viewport: viewport,
                lassoShiftedTapeIDs: Set(lassoSelectedTapeIDs),
                lassoDragTranslation: lassoDragTranslationCanvas
            )
            .allowsHitTesting(false)
        }
    }

    private func splitInkCanvasRepresentable(paneSize: CGSize) -> some View {
        InkCanvasViewRepresentable(
                document: $document,
                spatialIndex: spatialIndex,
                activeTool: activeTool,
                eraserMode: eraserMode,
                eraserRadius: eraserRadius,
                activeColor: activeColor,
                activeBaseWidth: activeBaseWidth,
                activeDashPattern: activeDashPattern,
                activeNibAngle: activeNibAngle,
                activeShapeKind: activeShapeKind,
                activeShapeHasStroke: activeShapeHasStroke,
                activeShapeFillColor: activeShapeFillColor,
                activeTapeColor: activeTapeColor,
                activeTapeThickness: activeTapeThickness,
                activePointerColor: activePointerColor,
                activePointerHasTail: activePointerHasTail,
                lassoBoxMode: lassoBoxMode,
                lassoCombineModeIsReplace: true,
                lassoSelectionRect: shiftedLassoRect,
                lassoSelectionPolygon: shiftedLassoPolygon,
                selectedStrokeIDs: Set(lassoSelectedStrokeIDs),
                selectedStrokeTranslation: lassoDragTranslationCanvas,
                existingTapes: document.tapes,
                layoutMode: document.layoutMode,
                basePageWidth: document.pages.first?.width ?? document.paperSize.pointSize.width,
                activeRulerGeometry: nil,
                activeCompassGeometry: nil,
                calibrationPreset: calibrationPreset,
                settings: settings,
                palette: palette,
                audioPlaybackHighlightTime: nil,
                activeAudioTimeProvider: { nil },
                pageIndexForPoint: { splitPageIndex(at: $0) },
                pageBoundsForPoint: document.layoutMode == .whiteboard ? nil : { pt in
                    var cumY = 0.0
                    for p in document.pages {
                        let rect = RectD(x: 0, y: cumY, width: p.width, height: p.height)
                        if pt.y < cumY + p.height + 16.0 { return rect }
                        cumY += p.height + 16.0
                    }
                    return nil
                },
                isActiveSplitPane: isFocusedPane,
                shouldResignFirstResponderOnTouch: editingTextBoxID != nil || editingPinID != nil || editingTableCell != nil,
                structureNonce: canvasStructureNonce,
                onViewportChange: { newVP in
                    viewport = newVP
                    viewportSnapshotBinding = newVP
                    visibleCanvasCenterBinding = newVP.viewToCanvas(
                        CGPoint(x: max(120, paneSize.width) * 0.5, y: max(120, paneSize.height) * 0.45)
                    )
                },
                onCommitStroke: { stroke in
                    onFocusPane()
                    guard stroke.isRenderableInk else { return }
                    pushSplitUndo()
                    var updated = document
                    var committed = stroke
                    StickerMiniCanvasAttachmentHelper.attachStrokeIfEligible(
                        &committed,
                        in: updated.stickers,
                        layoutMode: updated.layoutMode
                    )
                    updated.strokes.append(committed)
                    updated.modifiedAt = Date()
                    document = updated
                    spatialIndex.insert(committed)
                    onSaveDebounced(updated)
                },
                onHoldShapeSnap: { rawStroke in
                    onFocusPane()
                    pushSplitUndo()
                    var updated = document
                    if let recognized = HoldToSnapRecognizer.recognize(stroke: rawStroke) {
                        var newShape: ShapeObject?
                        switch recognized {
                        case .line(let s, let e):
                            newShape = ShapeObject(
                                kind: .connector,
                                rect: RectD.bounding(points: [s, e]),
                                strokeColor: rawStroke.color,
                                fillColor: nil,
                                strokeWidth: rawStroke.baseWidth,
                                dashPattern: rawStroke.dashPattern,
                                pageIndex: rawStroke.pageIndex,
                                lineStart: s,
                                lineEnd: e,
                                toolKind: rawStroke.tool
                            )
                        case .arrow(let s, let e, let cp):
                            newShape = ShapeObject(
                                kind: .arrow,
                                rect: RectD.bounding(points: [s, e, cp ?? s]),
                                strokeColor: rawStroke.color,
                                fillColor: nil,
                                strokeWidth: rawStroke.baseWidth,
                                dashPattern: rawStroke.dashPattern,
                                pageIndex: rawStroke.pageIndex,
                                lineStart: s,
                                lineEnd: e,
                                controlPoint: cp,
                                toolKind: rawStroke.tool
                            )
                        case .circle(let c, let r):
                            newShape = ShapeObject(
                                kind: .circle,
                                rect: RectD(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2),
                                strokeColor: rawStroke.color,
                                fillColor: activeShapeFillColor,
                                strokeWidth: rawStroke.baseWidth,
                                dashPattern: rawStroke.dashPattern,
                                pageIndex: rawStroke.pageIndex,
                                toolKind: rawStroke.tool
                            )
                        case .ellipse(let rect, let rot):
                            newShape = ShapeObject(
                                kind: .circle,
                                rect: rect,
                                rotation: rot,
                                strokeColor: rawStroke.color,
                                fillColor: activeShapeFillColor,
                                strokeWidth: rawStroke.baseWidth,
                                dashPattern: rawStroke.dashPattern,
                                pageIndex: rawStroke.pageIndex,
                                toolKind: rawStroke.tool
                            )
                        case .rectangle(let rect):
                            newShape = ShapeObject(
                                kind: .rectangle,
                                rect: rect,
                                strokeColor: rawStroke.color,
                                fillColor: activeShapeFillColor,
                                strokeWidth: rawStroke.baseWidth,
                                dashPattern: rawStroke.dashPattern,
                                pageIndex: rawStroke.pageIndex,
                                toolKind: rawStroke.tool
                            )
                        case .triangle(let verts):
                            let tb = RectD.bounding(points: verts)
                            let norm = (tb.width > 1 && tb.height > 1) ? verts.map { Vec2(($0.x - tb.x) / tb.width, ($0.y - tb.y) / tb.height) } : nil
                            newShape = ShapeObject(
                                kind: .triangle,
                                rect: tb,
                                strokeColor: rawStroke.color,
                                fillColor: activeShapeFillColor,
                                strokeWidth: rawStroke.baseWidth,
                                dashPattern: rawStroke.dashPattern,
                                pageIndex: rawStroke.pageIndex,
                                customVertices: norm,
                                toolKind: rawStroke.tool
                            )
                        }
                        if var shapeToAdd = newShape {
                            StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                                &shapeToAdd,
                                in: updated.stickers,
                                layoutMode: updated.layoutMode
                            )
                            updated.shapes.append(shapeToAdd)
                        }
                    } else {
                        var kept = rawStroke
                        StickerMiniCanvasAttachmentHelper.attachStrokeIfEligible(
                            &kept,
                            in: updated.stickers,
                            layoutMode: updated.layoutMode
                        )
                        updated.strokes.append(kept)
                        spatialIndex.insert(kept)
                    }
                    updated.modifiedAt = Date()
                    document = updated
                    onSaveDebounced(updated)
                },
                onCommitHoldSnappedLine: { start, end, color, width, dashPattern, pIdx in
                    onFocusPane()
                    pushSplitUndo()
                    var updated = document
                    var shape = ShapeObject(
                        kind: .connector,
                        rect: RectD.bounding(points: [start, end]),
                        strokeColor: color,
                        fillColor: nil,
                        strokeWidth: width,
                        dashPattern: dashPattern,
                        pageIndex: pIdx,
                        lineStart: start,
                        lineEnd: end,
                        toolKind: activeTool == .pencil ? .pencil : (activeTool == .highlighter ? .highlighter : .pen)
                    )
                    StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                        &shape,
                        in: updated.stickers,
                        layoutMode: updated.layoutMode
                    )
                    updated.shapes.append(shape)
                    updated.modifiedAt = Date()
                    document = updated
                    onSaveDebounced(updated)
                },
                onStartDrawingInteraction: {
                    onFocusPane()
                    tappedSelection = nil
                    editingTextBoxID = nil
                    selectedTableID = nil
                    editingTableCell = nil
                    selectedMindMapNodeRef = nil
                    editingPinID = nil
                },
                onCreateInteractiveShape: { kind, rect, ls, le in
                    onFocusPane()
                    pushSplitUndo()
                    var updated = document
                    var shape = ShapeObject(
                        kind: kind,
                        rect: rect,
                        strokeColor: activeColor,
                        fillColor: activeShapeFillColor,
                        strokeWidth: activeShapeHasStroke ? activeBaseWidth : 0,
                        dashPattern: activeDashPattern,
                        lineStart: ls,
                        lineEnd: le,
                        toolKind: .pen
                    )
                    StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                        &shape,
                        in: updated.stickers,
                        layoutMode: updated.layoutMode
                    )
                    updated.shapes.append(shape)
                    updated.modifiedAt = Date()
                    document = updated
                    onSaveDebounced(updated)
                },
                onBeginEraseGesture: {
                    onFocusPane()
                    hasPushedEraseUndo = false
                    didEraseMutate = false
                    activeShapeMasks.removeAll()
                },
                onEraseWhole: { ids in
                    guard !ids.isEmpty else { return }
                    if !hasPushedEraseUndo {
                        pushSplitUndo()
                        hasPushedEraseUndo = true
                    }
                    let s = Set(ids)
                    var updated = document
                    updated.strokes.removeAll { s.contains($0.id) }
                    for id in ids { spatialIndex.remove(id: id) }
                    updated.modifiedAt = Date()
                    document = updated
                    didEraseMutate = true
                },
                onPartialErase: { removed, reps in
                    guard !removed.isEmpty || !reps.isEmpty else { return }
                    if !hasPushedEraseUndo {
                        pushSplitUndo()
                        hasPushedEraseUndo = true
                    }
                    let s = Set(removed)
                    var updated = document
                    updated.strokes.removeAll { s.contains($0.id) }
                    for id in removed { spatialIndex.remove(id: id) }
                    for r in reps {
                        updated.strokes.append(r)
                        spatialIndex.insert(r)
                    }
                    updated.modifiedAt = Date()
                    document = updated
                    didEraseMutate = true
                },
                onFlushEraseBatch: { removedIDs, addedStrokes in
                    guard !removedIDs.isEmpty || !addedStrokes.isEmpty else { return }
                    if !hasPushedEraseUndo {
                        pushSplitUndo()
                        hasPushedEraseUndo = true
                    }
                    let s = Set(removedIDs)
                    var updated = document
                    updated.strokes.removeAll { s.contains($0.id) }
                    let syncedAdded: [InkStroke] = addedStrokes.compactMap { rep in
                        guard rep.isRenderableInk else { return nil }
                        var copy = rep
                        copy.pageIndex = splitPageIndex(at: Vec2(copy.bounds.midX, copy.bounds.midY))
                        return copy
                    }
                    updated.strokes.append(contentsOf: syncedAdded)
                    updated.modifiedAt = Date()
                    document = updated
                    didEraseMutate = true
                },
                onEraseShapesAndTapes: { a, b, radius, mode in
                    var updated = document
                    let hit = CanvasShapeEraserHelper.eraseShapesAndTapes(
                        in: &updated,
                        from: a,
                        to: b,
                        radius: radius,
                        mode: mode,
                        activeMasks: &activeShapeMasks,
                        beforeFirstMutation: {
                            if !hasPushedEraseUndo {
                                pushSplitUndo()
                                hasPushedEraseUndo = true
                            }
                        }
                    )
                    if hit {
                        updated.modifiedAt = Date()
                        document = updated
                        didEraseMutate = true
                    }
                },
                onEndEraseGesture: {
                    activeShapeMasks.removeAll()
                    hasPushedEraseUndo = false
                    if didEraseMutate {
                        onSaveDebounced(document)
                        didEraseMutate = false
                    }
                },
                onCancelEraseGesture: {
                    revertSplitEraseGesture()
                },
                onCompleteLasso: { polygon, strokeIDs in
                    onFocusPane()
                    tappedSelection = nil
                    editingTextBoxID = nil
                    let newShapes = document.shapes.filter { !$0.isLocked && spatialIndex.rectIntersectsPolygon($0.rect, polygon: polygon) }.map(\.id)
                    let newBoxes = document.textBoxes.filter { !$0.isLocked && spatialIndex.rectIntersectsPolygon($0.rect, polygon: polygon) }.map(\.id)
                    let newStickers = document.stickers.filter { !$0.isLocked && spatialIndex.rectIntersectsPolygon($0.rect, polygon: polygon) }.map(\.id)
                    let paperStickerIDs = Set(newStickers.filter { sid in
                        document.stickers.first(where: { $0.id == sid }).map { StickerMiniCanvasAttachmentHelper.isPaperCanvasSticker($0) } ?? false
                    })
                    let mergedStrokes = paperStickerIDs.isEmpty
                        ? strokeIDs
                        : Array(Set(strokeIDs).union(document.strokes.compactMap { st in
                            guard let pid = st.parentStickerID, paperStickerIDs.contains(pid) else { return nil }
                            return st.id
                        }))
                    let mergedShapes = paperStickerIDs.isEmpty
                        ? newShapes
                        : Array(Set(newShapes).union(document.shapes.compactMap { sh in
                            guard let pid = sh.parentStickerID, paperStickerIDs.contains(pid) else { return nil }
                            return sh.id
                        }))
                    let mergedBoxes = paperStickerIDs.isEmpty
                        ? newBoxes
                        : Array(Set(newBoxes).union(document.textBoxes.compactMap { tb in
                            guard let pid = tb.parentStickerID, paperStickerIDs.contains(pid) else { return nil }
                            return tb.id
                        }))
                    lassoSelectedStrokeIDs = mergedStrokes
                    lassoSelectedShapeIDs = mergedShapes
                    lassoSelectedTextBoxIDs = mergedBoxes
                    lassoSelectedImageIDs = document.images.filter { spatialIndex.rectIntersectsPolygon($0.rect, polygon: polygon) }.map(\.id)
                    lassoSelectedStickerIDs = newStickers
                    lassoSelectedMediaIDs = document.mediaEmbeds.filter { !$0.isLocked && spatialIndex.rectIntersectsPolygon($0.rect, polygon: polygon) }.map(\.id)
                    lassoSelectedTapeIDs = document.tapes.filter { CanvasShapeEraserHelper.tapeIntersectsPolygon($0, polygon: polygon, spatialIndex: spatialIndex) }.map(\.id)
                    lassoSelectedMindMapIDs = document.mindMaps.filter { map in
                        guard !map.isLocked else { return false }
                        return map.nodes.contains { node in
                            let nodeRect = RectD(x: node.position.x - 62, y: node.position.y - 22, width: 124, height: 44)
                            return spatialIndex.rectIntersectsPolygon(nodeRect, polygon: polygon)
                        }
                    }.map(\.id)
                    lassoSelectedPinIDs = document.pins.filter { pin in
                        spatialIndex.rectIntersectsPolygon(CanvasSelectionTransforms.pinBoundingRect(pin), polygon: polygon)
                    }.map(\.id)
                    lassoSelectedTableIDs = document.tables.filter { table in
                        !table.isLocked && spatialIndex.rectIntersectsPolygon(table.rect, polygon: polygon)
                    }.map(\.id)
                    let polyBounds = RectD.bounding(points: polygon)
                    lassoSelectedPDFPageIDs = document.layoutMode == .whiteboard
                        ? document.pages.filter { page in
                            guard page.pdfAssetFilename != nil else { return false }
                            let r = RectD(x: page.originX ?? 0.0, y: page.originY ?? 0.0, width: page.width, height: page.height)
                            let band = 28.0
                            let edges = [
                                RectD(x: r.minX - band * 0.5, y: r.minY - band * 0.5, width: r.width + band, height: band),
                                RectD(x: r.minX - band * 0.5, y: r.maxY - band * 0.5, width: r.width + band, height: band),
                                RectD(x: r.minX - band * 0.5, y: r.minY, width: band, height: r.height),
                                RectD(x: r.maxX - band * 0.5, y: r.minY, width: band, height: r.height)
                            ]
                            let crossesBorder = edges.contains { spatialIndex.rectIntersectsPolygon($0, polygon: polygon) }
                            let coversMajor = polyBounds.intersects(r) && (polyBounds.width >= r.width * 0.55 || polyBounds.height >= r.height * 0.55)
                            return crossesBorder || coversMajor
                        }.map(\.id)
                        : []
                    selectedTableID = nil
                    editingTableCell = nil
                    selectedMindMapNodeRef = nil
                    editingPinID = nil
                    splitLassoPDFRegion = nil
                    if polyBounds.width >= 18 && polyBounds.height >= 14 {
                        if document.layoutMode == .whiteboard {
                            var matchedPDF: (pageIndex: Int, canvasRect: RectD)? = nil
                            for idx in document.pages.indices where document.pages[idx].pdfAssetFilename != nil {
                                let pRect = PDFAndExportManager.pageCanvasRect(in: document, pageIndex: idx)
                                if polyBounds.intersects(pRect) {
                                    let minX = max(polyBounds.x, pRect.x)
                                    let minY = max(polyBounds.y, pRect.y)
                                    let maxX = min(polyBounds.maxX, pRect.maxX)
                                    let maxY = min(polyBounds.maxY, pRect.maxY)
                                    if maxX - minX >= 18, maxY - minY >= 14 {
                                        matchedPDF = (
                                            pageIndex: idx,
                                            canvasRect: RectD(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                                        )
                                        break
                                    }
                                }
                            }
                            splitLassoPDFRegion = matchedPDF ?? (pageIndex: 0, canvasRect: polyBounds)
                        } else {
                            for idx in document.pages.indices {
                                let pRect = PDFAndExportManager.pageCanvasRect(in: document, pageIndex: idx)
                                if polyBounds.intersects(pRect) {
                                    let minX = max(polyBounds.x, pRect.x)
                                    let minY = max(polyBounds.y, pRect.y)
                                    let maxX = min(polyBounds.maxX, pRect.maxX)
                                    let maxY = min(polyBounds.maxY, pRect.maxY)
                                    if maxX - minX >= 18, maxY - minY >= 14 {
                                        splitLassoPDFRegion = (
                                            pageIndex: idx,
                                            canvasRect: RectD(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
                                        )
                                        break
                                    }
                                }
                            }
                        }
                    }
                    lassoSelectionPolygon = lassoBoxMode ? [] : polygon
                    lassoDragTranslationCanvas = .zero
                    let expandedSplit = CanvasSelectionTransforms.expandedSelectionByGroups(in: document, selection: splitSelectionSets)
                    lassoSelectedStrokeIDs = Array(expandedSplit.strokes)
                    lassoSelectedShapeIDs = Array(expandedSplit.shapes)
                    lassoSelectedTextBoxIDs = Array(expandedSplit.textBoxes)
                    lassoSelectedImageIDs = Array(expandedSplit.images)
                    lassoSelectedStickerIDs = Array(expandedSplit.stickers)
                    lassoSelectedMediaIDs = Array(expandedSplit.mediaEmbeds)
                    lassoSelectedTapeIDs = Array(expandedSplit.tapes)
                    lassoSelectedMindMapIDs = Array(expandedSplit.mindMaps)
                    lassoSelectedPinIDs = Array(expandedSplit.pins)
                    lassoSelectedTableIDs = Array(expandedSplit.tables)
                    lassoSelectedPDFPageIDs = Array(expandedSplit.whiteboardPDFPages)
                    recomputeSplitLassoBounds()
                    if lassoSelectionRect.width <= 0, let pdfReg = splitLassoPDFRegion {
                        lassoSelectionRect = pdfReg.canvasRect
                        lassoSelectionPolygon = lassoBoxMode ? [] : polygon
                    }
                },
                onUpdateLassoDrag: { translation, ended in
                    let clamped = clampedSplitLassoDragTranslation(translation)
                    if ended {
                        lassoDragTranslationCanvas = clamped
                        commitSplitLassoTranslation()
                    } else {
                        lassoDragTranslationCanvas = clamped
                    }
                },
                onClearLassoSelection: {
                    clearLassoSelection()
                },
                onTapStrokeAudio: { offsetSeconds in
                    onTapSyncedAudio(offsetSeconds)
                },
                onCreateTapeStrip: { pts in
                    onFocusPane()
                    guard pts.count >= 2 else { return }
                    pushSplitUndo()
                    var updated = document
                    updated.tapes.append(TapeStrip(
                        start: pts[0],
                        end: pts[pts.count - 1],
                        points: pts,
                        thickness: activeTapeThickness,
                        color: activeTapeColor
                    ))
                    updated.modifiedAt = Date()
                    document = updated
                    onSaveDebounced(updated)
                },
                onTapTapeStrip: { tapeID in
                    onFocusPane()
                    if let idx = document.tapes.firstIndex(where: { $0.id == tapeID }) {
                        var updated = document
                        updated.tapes[idx].isRevealed.toggle()
                        updated.modifiedAt = Date()
                        document = updated
                        onSaveDebounced(updated)
                    }
                },
                onTapTextCanvas: { pt in
                    onFocusPane()
                    handleSplitTapTextCanvas(at: pt)
                },
                onSingleFingerTapCanvas: { pt in
                    onFocusPane()
                    handleSplitSingleTap(at: pt)
                },
                onTapFillShape: { pt in
                    onFocusPane()
                    if let hitID = CanvasShapeEraserHelper.hitTestShape(in: document, at: pt, zoom: viewport.zoom),
                       let idx = document.shapes.firstIndex(where: { $0.id == hitID }) {
                        pushSplitUndo()
                        var updated = document
                        updated.shapes[idx].fillColor = activeShapeFillColor ?? activeColor.withAlpha(0.35)
                        updated.modifiedAt = Date()
                        document = updated
                        onSaveDebounced(updated)
                    }
                },
                onTwoFingerUndo: {
                    onFocusPane()
                    performSplitUndo()
                },
                onThreeFingerRedo: {
                    onFocusPane()
                    performSplitRedo()
                },
                onPencilDoubleTap: {
                    onFocusPane()
                    onPencilDoubleTap()
                },
                onPencilSqueezePalette: { viewPt in
                    onFocusPane()
                    if isPrimaryTextDoc {
                        toggleSplitSqueezeArchMenu(at: viewPt, containerSize: paneSize)
                    } else {
                        onPencilSqueezePalette(viewPt, paneSize)
                    }
                },
                onMultiNoteSwitcher: {},
                onLongPressBlankCanvas: { canvasPt in
                    onFocusPane()
                    // Long-press is the only way to summon the press-and-hold menu
                    // (Paste / Pin / Table / Mind Map / Text / Media), mirroring the
                    // primary pane's longPressCanvasActionBar.
                    longPressCanvasMenuPoint = canvasPt
                },
                onDoubleTapCanvas: { pt in
                    onFocusPane()
                    handleSplitDoubleTap(at: pt)
                },
                viewportExternal: viewport
            )
    }

    private func toggleSplitSqueezeArchMenu(at viewPoint: CGPoint?, containerSize: CGSize) {
        let now = Date()
        guard now.timeIntervalSince(lastSplitPencilSqueezeAt) > 0.18 else { return }
        lastSplitPencilSqueezeAt = now
        if showSplitSqueezeArchMenu {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                showSplitSqueezeArchMenu = false
            }
        } else {
            splitSqueezeArchAnchor = viewPoint ?? CGPoint(x: containerSize.width * 0.5, y: containerSize.height * 0.45)
            withAnimation(.spring(response: 0.22, dampingFraction: 0.80)) {
                showSplitSqueezeArchMenu = true
            }
        }
    }

    @ViewBuilder
    private var splitTextBoxesOverlay: some View {
        let shiftedBoxes = Set(lassoSelectedTextBoxIDs)
        ForEach(document.textBoxes, id: \.id) { box in
            let isLassoMoving = shiftedBoxes.contains(box.id) && !box.isLocked
            let dx = isLassoMoving ? lassoDragTranslationCanvas.x : 0
            let dy = isLassoMoving ? lassoDragTranslationCanvas.y : 0
            let tl = viewport.canvasToView(Vec2(box.rect.x + dx, box.rect.y + dy))
            let canonicalW = max(60.0, CGFloat(box.rect.width))
            let canonicalH = max(32.0, CGFloat(box.rect.height))
            let w = canonicalW * viewport.zoom
            let h = canonicalH * viewport.zoom
            let isEditing = (editingTextBoxID == box.id)
            let isSel = (tappedSelection == .textBox(box.id))
            let hasPDFOnPage = document.pages.indices.contains(box.pageIndex) && document.pages[box.pageIndex].pdfAssetFilename != nil
            let isDarkBG = !hasPDFOnPage && document.paperColor.isDarkPaper
            let activeWordTrigger = (isEditing && splitPendingTextBoxWordSelect?.boxID == box.id) ? splitPendingTextBoxWordSelect?.trigger : nil
            let displayCol: ColorRGBA = {
                if box.deepLinkSource != nil {
                    return isDarkBG ? .white : ColorRGBA(r: 0.08, g: 0.09, b: 0.11, a: 1.0)
                }
                if isDarkBG && contentMatchesTheme {
                    return box.color.adaptedForDarkPaper(preserveLightColors: true)
                }
                return box.color
            }()

            ZStack(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    if box.deepLinkSource != nil {
                        let cardFill = isDarkBG ? Color(hex: "#162033").opacity(0.95) : Color(hex: "#F4F7FC").opacity(0.97)
                        let cardStroke = isDarkBG ? Color.white.opacity(0.24) : palette.accentBadgeBackground.opacity(0.35)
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
                    }

                    RichTextBoxHostView(
                        text: Binding(
                            get: { document.textBoxes.first(where: { $0.id == box.id })?.text ?? "" },
                            set: { val in
                                if let i = document.textBoxes.firstIndex(where: { $0.id == box.id }) {
                                    document.textBoxes[i].text = val
                                }
                            }
                        ),
                        fontFamily: .constant(box.fontFamily),
                        fontSize: .constant(box.fontSize),
                        isBold: .constant(box.isBold),
                        isItalic: .constant(box.isItalic),
                        isUnderline: .constant(box.isUnderline),
                        textAlignmentRaw: .constant(box.textAlignmentRaw),
                        isRTL: .constant(box.isRTL),
                        narrowMargins: .constant(box.narrowMargins),
                        color: .constant(box.color),
                        isEditing: isEditing,
                        isCentered: false,
                        zoom: 1.0,
                        canvasWidth: box.rect.width,
                        displayTextColor: displayCol,
                        showInputAccessoryToolbar: false,
                        wordSelectionTrigger: activeWordTrigger,
                        onMeasuredCanvasHeight: { measuredH in
                            guard editingTextBoxID == box.id,
                                  let i = document.textBoxes.firstIndex(where: { $0.id == box.id }),
                                  abs(document.textBoxes[i].rect.height - measuredH) > 4.0 else { return }
                            document.textBoxes[i].rect.height = max(32.0, measuredH)
                        },
                        onCommit: {
                            onSaveDebounced(document)
                        },
                        onEndEditing: {
                            if editingTextBoxID == box.id {
                                editingTextBoxID = nil
                            }
                            if splitPendingTextBoxWordSelect?.boxID == box.id {
                                splitPendingTextBoxWordSelect = nil
                            }
                            onSaveDebounced(document)
                        }
                    )
                    .frame(width: canonicalW, height: canonicalH, alignment: .topLeading)
                    .allowsHitTesting(isEditing)

                    if !isEditing {
                        Color.white.opacity(0.001)
                            .contentShape(Rectangle())
                    }
                }
                .frame(width: canonicalW, height: canonicalH, alignment: .topLeading)
                .scaleEffect(viewport.zoom, anchor: .topLeading)
            }
            .frame(width: w, height: h, alignment: .topLeading)
            .contentShape(Rectangle())
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(isEditing || isSel ? palette.accentBlue : Color.clear, lineWidth: 1.5)
                    .allowsHitTesting(false)
            )
            .gesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .named("RootSplitEditorSpace"))
                    .onChanged { val in
                        guard isSel, !isEditing, !box.isLocked else { return }
                        let dividerX = max(120, paneSizeBinding.width) + 2
                        if val.location.x < dividerX {
                            if splitCrossDragStartRect == nil { splitCrossDragStartRect = box.rect }
                            if let base = splitCrossDragStartRect,
                               let i = document.textBoxes.firstIndex(where: { $0.id == box.id }) {
                                document.textBoxes[i].rect = base
                            }
                            onCrossPaneDragUpdate(val.location, "Drop to Pull Linked Text")
                            return
                        }
                        onCrossPaneCancel()
                        if splitCrossDragStartRect == nil {
                            pushSplitUndo()
                            splitCrossDragStartRect = box.rect
                        }
                        if let base = splitCrossDragStartRect,
                           let i = document.textBoxes.firstIndex(where: { $0.id == box.id }) {
                            let candidate = RectD(
                                x: base.x + Double(val.translation.width / viewport.zoom),
                                y: base.y + Double(val.translation.height / viewport.zoom),
                                width: base.width,
                                height: base.height
                            )
                            let bounded = splitClampedLiveCrossPageRect(candidate)
                            document.textBoxes[i].rect = bounded
                            document.textBoxes[i].pageIndex = splitPageIndex(at: Vec2(bounded.midX, bounded.midY))
                        }
                    }
                    .onEnded { val in
                        guard isSel, !isEditing else { return }
                        let dividerX = max(120, paneSizeBinding.width) + 2
                        if val.location.x < dividerX, let base = splitCrossDragStartRect {
                            if let i = document.textBoxes.firstIndex(where: { $0.id == box.id }) {
                                document.textBoxes[i].rect = base
                            }
                            splitCrossDragStartRect = nil
                            let payload = VeritasDeepLinkExcerptHelper.makePayload(
                                kind: .extractedText,
                                from: document,
                                sourceAssetDir: assetDirectory,
                                pageIndex: box.pageIndex,
                                canvasRect: box.rect,
                                contentMatchesTheme: contentMatchesTheme,
                                selectedTextBoxIDs: [box.id],
                                explicitText: box.text,
                                store: store
                            )
                            if let payload {
                                _ = onCrossPaneDropPayload(payload, val.location)
                            } else {
                                onCrossPaneCancel()
                            }
                            return
                        }
                        if let i = document.textBoxes.firstIndex(where: { $0.id == box.id }) {
                            let snapped = splitClampedEmbedRect(document.textBoxes[i].rect)
                            document.textBoxes[i].rect = snapped.rect
                            document.textBoxes[i].pageIndex = snapped.pageIndex
                        }
                        onCrossPaneCancel()
                        splitCrossDragStartRect = nil
                        document.modifiedAt = Date()
                        onSaveDebounced(document)
                    }
            )
            .simultaneousGesture(
                SpatialTapGesture(count: 2, coordinateSpace: .local)
                    .onEnded { val in
                        if isSel || isEditing {
                            let localCanvasPt = CGPoint(
                                x: max(0, min(canonicalW, val.location.x / max(0.1, viewport.zoom))),
                                y: max(0, min(canonicalH, val.location.y / max(0.1, viewport.zoom)))
                            )
                            splitPendingTextBoxWordSelect = (box.id, RichTextWordSelectionTrigger(localPoint: localCanvasPt))
                            tappedSelection = .textBox(box.id)
                            editingTextBoxID = box.id
                        }
                    }
            )
            .allowsHitTesting(isEditing || isSel)
            .position(x: tl.x + w * 0.5, y: tl.y + h * 0.5)
            .zIndex(box.zOrder)
        }
    }

    @ViewBuilder
    private var splitLassoAndSelectionOverlay: some View {
        ZStack(alignment: .topLeading) {
            if let r = shiftedLassoRect {
                let tl = viewport.canvasToView(Vec2(r.x, r.y))
                let w = max(20, CGFloat(r.width) * viewport.zoom)
                let h = max(20, CGFloat(r.height) * viewport.zoom)
                if !shiftedLassoPolygon.isEmpty {
                    Path { p in
                        for (idx, pt) in shiftedLassoPolygon.enumerated() {
                            let vp = viewport.canvasToView(pt)
                            if idx == 0 { p.move(to: vp) } else { p.addLine(to: vp) }
                        }
                        p.closeSubpath()
                    }
                    .stroke(palette.accentBlue, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .allowsHitTesting(false)
                } else {
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(palette.accentBlue, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .frame(width: w, height: h)
                        .allowsHitTesting(false)
                        .position(x: tl.x + w * 0.5, y: tl.y + h * 0.5)
                }

                // Cross-pane & local lasso drag handle on split pane
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                        .font(.system(size: 11, weight: .bold))
                    Text("Move")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(palette.accentBadgeForeground)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(palette.accentBadgeBackground, in: Capsule())
                .shadow(radius: 4)
                .contentShape(Capsule())
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .named("RootSplitEditorSpace"))
                        .onChanged { val in
                            let dividerX = max(120, paneSizeBinding.width) + 2
                            if val.location.x < dividerX {
                                lassoDragTranslationCanvas = .zero
                                onCrossPaneDragUpdate(val.location, "Drop to Pull Linked Excerpt")
                                return
                            }
                            onCrossPaneCancel()
                            lassoDragTranslationCanvas = clampedSplitLassoDragTranslation(Vec2(
                                Double(val.translation.width / viewport.zoom),
                                Double(val.translation.height / viewport.zoom)
                            ))
                        }
                        .onEnded { val in
                            let dividerX = max(120, paneSizeBinding.width) + 2
                            if val.location.x < dividerX {
                                let srcPageIdx: Int
                                let srcRect: RectD
                                if let reg = splitLassoPDFRegion {
                                    srcPageIdx = reg.pageIndex
                                    srcRect = reg.canvasRect
                                } else {
                                    srcRect = lassoSelectionRect
                                    srcPageIdx = splitPageIndex(at: Vec2(srcRect.midX, srcRect.midY))
                                }
                                if let payload = VeritasDeepLinkExcerptHelper.makePayload(
                                    kind: .visualSnapshot,
                                    from: document,
                                    sourceAssetDir: assetDirectory,
                                    pageIndex: srcPageIdx,
                                    canvasRect: srcRect,
                                    contentMatchesTheme: contentMatchesTheme,
                                    selectedTextBoxIDs: Set(lassoSelectedTextBoxIDs),
                                    store: store
                                ) {
                                    _ = onCrossPaneDropPayload(payload, val.location)
                                } else {
                                    onCrossPaneCancel()
                                }
                                lassoDragTranslationCanvas = .zero
                                return
                            }
                            onCrossPaneCancel()
                            commitSplitLassoTranslation()
                        }
                )
                .position(x: tl.x + 36, y: max(26, tl.y - 16))

                if isKeyObjectAlignmentMode {
                    let selSets = splitSelectionSets
                    if selSets.count >= 2 {
                        splitKeyObjectSelectionOverlay(selection: selSets, lassoTopLeft: tl, lassoWidth: w)
                    }
                }
            } else if let sel = tappedSelection, let r = rectForSplitSelection(sel) {
                let tl = viewport.canvasToView(Vec2(r.x, r.y))
                let w = max(24, CGFloat(r.width) * viewport.zoom)
                let h = max(24, CGFloat(r.height) * viewport.zoom)
                Color.white.opacity(0.001)
                    .frame(width: w, height: h)
                    .contentShape(Rectangle())
                    .overlay(
                        RoundedRectangle(cornerRadius: 5)
                            .stroke(palette.accentBlue, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
                            .allowsHitTesting(false)
                    )
                    .gesture(
                        DragGesture(minimumDistance: 4, coordinateSpace: .named("RootSplitEditorSpace"))
                            .onChanged { val in
                                let dividerX = max(120, paneSizeBinding.width) + 2
                                if val.location.x < dividerX {
                                    if splitCrossDragStartRect == nil { splitCrossDragStartRect = r }
                                    onCrossPaneDragUpdate(
                                        val.location,
                                        sel.isImageCase ? "Drop to Pull Linked Image" : "Drop to Pull Linked Excerpt"
                                    )
                                    return
                                }
                                onCrossPaneCancel()
                                if splitCrossDragStartRect == nil {
                                    pushSplitUndo()
                                    splitCrossDragStartRect = r
                                }
                                guard let base = splitCrossDragStartRect else { return }
                                let candidate = RectD(
                                    x: base.x + Double(val.translation.width / viewport.zoom),
                                    y: base.y + Double(val.translation.height / viewport.zoom),
                                    width: base.width,
                                    height: base.height
                                )
                                applySplitSingleSelectionRect(sel, candidate: candidate)
                            }
                            .onEnded { val in
                                let dividerX = max(120, paneSizeBinding.width) + 2
                                if val.location.x < dividerX {
                                    if let base = splitCrossDragStartRect {
                                        applySplitSingleSelectionRect(sel, candidate: base)
                                    }
                                    splitCrossDragStartRect = nil
                                    var explicitImg: String? = nil
                                    var pIdx = splitPageIndex(at: Vec2(r.midX, r.midY))
                                    if case .image(let imgID) = sel,
                                       let imgObj = document.images.first(where: { $0.id == imgID }) {
                                        explicitImg = imgObj.assetFilename
                                        pIdx = imgObj.pageIndex
                                    } else if case .pdf(let pdfID) = sel,
                                              let idx = document.pages.firstIndex(where: { $0.id == pdfID }) {
                                        pIdx = idx
                                    }
                                    if let payload = VeritasDeepLinkExcerptHelper.makePayload(
                                        kind: .visualSnapshot,
                                        from: document,
                                        sourceAssetDir: assetDirectory,
                                        pageIndex: pIdx,
                                        canvasRect: r,
                                        contentMatchesTheme: contentMatchesTheme,
                                        selectedTextBoxIDs: [],
                                        explicitImageFilename: explicitImg,
                                        store: store
                                    ) {
                                        _ = onCrossPaneDropPayload(payload, val.location)
                                    } else {
                                        onCrossPaneCancel()
                                    }
                                    return
                                }
                                if let curRect = rectForSplitSelection(sel) {
                                    applySplitSingleSelectionRect(sel, candidate: curRect, snapToPageBounds: true)
                                }
                                onCrossPaneCancel()
                                splitCrossDragStartRect = nil
                                document.modifiedAt = Date()
                                onSaveDebounced(document)
                            }
                    )
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.48, maximumDistance: 14)
                            .onEnded { _ in
                                longPressCanvasMenuPoint = Vec2(
                                    r.midX,
                                    max(r.y + 32, r.midY - min(r.height * 0.2, 60))
                                )
                            }
                    )
                    .position(x: tl.x + w * 0.5, y: tl.y + h * 0.5)
            }
        }
    }

    @ViewBuilder
    private func splitKeyObjectSelectionOverlay(
        selection: CanvasSelectionSets,
        lassoTopLeft tl: CGPoint,
        lassoWidth w: CGFloat
    ) -> some View {
        let elementsByAreaDesc = CanvasSelectionTransforms
            .selectedElementRects(of: document, selection: selection)
            .sorted { ($0.rect.width * $0.rect.height) > ($1.rect.width * $1.rect.height) }

        ForEach(elementsByAreaDesc, id: \.id) { item in
            let itemTL = viewport.canvasToView(Vec2(item.rect.x + lassoDragTranslationCanvas.x, item.rect.y + lassoDragTranslationCanvas.y))
            let itemW = max(24, CGFloat(item.rect.width) * viewport.zoom)
            let itemH = max(24, CGFloat(item.rect.height) * viewport.zoom)
            Color.white.opacity(0.001)
                .frame(width: itemW, height: itemH)
                .contentShape(Rectangle())
                .position(x: itemTL.x + itemW * 0.5, y: itemTL.y + itemH * 0.5)
                .onTapGesture {
                    alignmentKeyObjectID = item.id
                    onToast("Key Object locked — choose an Align option")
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
                .position(x: tl.x + w * 0.5, y: max(18, tl.y - 22))
        }
    }

    private var splitHeaderPill: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(isFocusedPane ? palette.accentBlue : palette.secondaryText.opacity(0.4))
                .frame(width: 7, height: 7)
            Text(document.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
            Divider().frame(height: 14).overlay(palette.pillBorder)
            Button {
                onFocusPane()
                performSplitUndo()
            } label: {
                Image(systemName: "arrow.uturn.backward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(undoStack.isEmpty ? palette.secondaryText.opacity(0.4) : palette.pillIcon)
            }
            .disabled(undoStack.isEmpty)
            .help("Undo")
            Button {
                onFocusPane()
                performSplitRedo()
            } label: {
                Image(systemName: "arrow.uturn.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(redoStack.isEmpty ? palette.secondaryText.opacity(0.4) : palette.pillIcon)
            }
            .disabled(redoStack.isEmpty)
            .help("Redo")
            Button { onSwapWithPrimary() } label: {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.accentBlue)
            }
            .help("Swap with main note")
            Button { onClose() } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(palette.secondaryText)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(isFocusedPane ? palette.accentBlue : palette.pillBorder, lineWidth: isFocusedPane ? 1.5 : 1))
        .padding(12)
    }

    private func splitFloatingToolbar(containerSize: CGSize) -> some View {
        FloatingToolbarView(
            activeTool: $activeToolBinding,
            isRulerVisible: $isRulerVisibleBinding,
            isCompassVisible: $isCompassVisibleBinding,
            eraserMode: $eraserModeBinding,
            eraserRadius: $eraserRadiusBinding,
            styleState: $styleStateBinding,
            calibrationPreset: $calibrationPresetBinding,
            dockEdge: .constant(.bottom),
            palette: palette,
            isDarkPaper: document.paperColor.isDarkPaper,
            contentMatchesTheme: contentMatchesTheme,
            containerSize: containerSize,
            isRecordingAudio: audioManager.isRecording,
            onTogglePageManager: {},
            onInsertAction: {},
            onToggleAudioRecording: {},
            onOpenEditorSettings: { onOpenSettings() },
            onOpenCalibrationHUD: {},
            onColorPickCustom: { swiftUIColor in
                let uiColor = UIColor(swiftUIColor)
                var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
                uiColor.getRed(&r, green: &g, blue: &b, alpha: &a)
                let picked = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: Double(a))
                switch activeToolBinding {
                case .pencil: styleStateBinding.pencilColor = picked
                case .highlighter:
                    let preservedAlpha = Double(a) < 0.999 ? Double(a) : max(0.05, styleStateBinding.highlighterColor.a)
                    styleStateBinding.highlighterColor = ColorRGBA(r: Double(r), g: Double(g), b: Double(b), a: preservedAlpha)
                case .shapes: styleStateBinding.shapeStrokeColor = picked
                default: styleStateBinding.penColor = picked
                }
            },
            onClearAllTapes: {
                guard !document.tapes.isEmpty else { return }
                pushSplitUndo()
                document.tapes.removeAll()
                document.modifiedAt = Date()
                onSaveDebounced(document)
                onToast("Cleared all tapes")
            },
            onDragDockStateChanged: nil,
            isInfiniteCanvas: document.layoutMode == .whiteboard,
            selectedElementCount: splitSelectionElementCount,
            keyObjectAnchorID: $alignmentKeyObjectID,
            isKeyObjectAnchorActive: $isKeyObjectAlignmentMode,
            onAlignSelection: { command in
                applySplitSelectionAlignment(command)
            },
            onDistributeSelection: { horizontal, spacingPoints in
                applySplitSelectionAlignment(
                    horizontal ? .distributeHorizontally : .distributeVertically,
                    spacing: spacingPoints
                )
            }
        )
    }

    private var splitSelectionSets: CanvasSelectionSets {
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

    /// Elements covered by this pane's lasso selection (drives the Alignment tool).
    private var splitSelectionElementCount: Int {
        splitSelectionSets.count
    }

    /// Runs an Alignment tool command against this pane's lasso selection.
    private func applySplitSelectionAlignment(_ command: SelectionAlignmentCommand, spacing: Double? = nil) {
        let selection = splitSelectionSets
        guard !selection.isEmpty else { return }
        if command.needsPageAnchor && document.layoutMode == .whiteboard { return }
        if command.needsMultipleElements && selection.count < 2 { return }

        var chosenKeyID: UUID? = nil
        if command.needsKeyObject {
            guard let explicitKey = alignmentKeyObjectID,
                  CanvasSelectionTransforms.rectForSelectedElement(id: explicitKey, in: document, selection: selection) != nil else {
                onToast("Tap one of the selected objects first to set it as Key Object")
                return
            }
            chosenKeyID = explicitKey
        }

        pushSplitUndo()
        var doc = document
        // Anchor the alignment against the page that holds the selection center.
        let selBounds = CanvasSelectionTransforms.selectionBounds(of: document, selection: selection)
        let anchorIdx = selBounds.map { splitPageIndex(at: Vec2($0.midX, $0.midY)) } ?? 0
        let pageRect: RectD? = {
            guard document.layoutMode != .whiteboard, !document.pages.isEmpty else { return nil }
            let safeIdx = max(0, min(anchorIdx, document.pages.count - 1))
            var cumulativeY = 0.0
            for i in 0..<safeIdx {
                cumulativeY += document.pages[i].height + 16.0
            }
            let page = document.pages[safeIdx]
            return RectD(x: 0, y: cumulativeY, width: page.width, height: page.height)
        }()
        let applied = CanvasSelectionTransforms.align(
            command,
            to: &doc,
            selection: selection,
            pageRect: pageRect,
            keyObjectID: chosenKeyID,
            fixedSpacing: spacing,
            pageIndexForPoint: { splitPageIndex(at: $0) }
        )
        guard applied else { return }

        document = doc
        spatialIndex.rebuild(from: document.strokes)
        canvasStructureNonce += 1
        if let bounds = CanvasSelectionTransforms.selectionBounds(of: document, selection: selection) {
            lassoSelectionRect = bounds
        }
        onSaveDebounced(document)
    }

    private var hasSplitClipboardContent: Bool {
        VeritasEditorClipboard.shared.lassoPayload != nil
            || VeritasEditorClipboard.shared.textBoxPayload != nil
    }

    /// Full press-and-hold action bar for the right split pane — mirrors the primary
    /// pane's `longPressCanvasActionBar` exactly (same buttons, layout and styling),
    /// with every action targeting this pane's document.
    private func splitLongPressTagTarget(at canvasPt: Vec2) -> NoteEditorView.LongPressTagTarget? {
        if let sel = tappedSelection {
            switch sel {
            case .image(let id) where document.images.contains(where: { $0.id == id }):
                return .image(id)
            case .sticker(let id) where document.stickers.contains(where: { $0.id == id }):
                return .sticker(id)
            case .media(let id) where document.mediaEmbeds.contains(where: { $0.id == id }):
                return .media(id)
            case .pdf(let id) where document.pages.contains(where: { $0.id == id && $0.pdfAssetFilename != nil }):
                return .page(id)
            default:
                break
            }
        }
        if document.layoutMode != .whiteboard {
            let pIdx = splitPageIndex(at: canvasPt)
            if document.pages.indices.contains(pIdx) {
                return .page(document.pages[pIdx].id)
            }
        }
        return nil
    }

    private func splitTagsForTarget(_ target: NoteEditorView.LongPressTagTarget) -> [String] {
        switch target {
        case .page(let id): return document.pages.first(where: { $0.id == id })?.tags ?? []
        case .image(let id): return document.images.first(where: { $0.id == id })?.tags ?? []
        case .sticker(let id): return document.stickers.first(where: { $0.id == id })?.tags ?? []
        case .media(let id): return document.mediaEmbeds.first(where: { $0.id == id })?.tags ?? []
        }
    }

    private func toggleSplitLongPressTag(_ raw: String, target: NoteEditorView.LongPressTagTarget) {
        guard let normalized = VeritasLibraryStore.normalizePageTag(raw) else { return }
        pushSplitUndo()
        var updated = document
        var changed = false
        switch target {
        case .page(let id):
            if let i = updated.pages.firstIndex(where: { $0.id == id }) {
                if let e = updated.pages[i].tags.firstIndex(of: normalized) { updated.pages[i].tags.remove(at: e) }
                else { updated.pages[i].tags.append(normalized) }
                changed = true
            }
        case .image(let id):
            if let i = updated.images.firstIndex(where: { $0.id == id }) {
                if let e = updated.images[i].tags.firstIndex(of: normalized) { updated.images[i].tags.remove(at: e) }
                else { updated.images[i].tags.append(normalized) }
                changed = true
            }
        case .sticker(let id):
            if let i = updated.stickers.firstIndex(where: { $0.id == id }) {
                if let e = updated.stickers[i].tags.firstIndex(of: normalized) { updated.stickers[i].tags.remove(at: e) }
                else { updated.stickers[i].tags.append(normalized) }
                changed = true
            }
        case .media(let id):
            if let i = updated.mediaEmbeds.firstIndex(where: { $0.id == id }) {
                if let e = updated.mediaEmbeds[i].tags.firstIndex(of: normalized) { updated.mediaEmbeds[i].tags.remove(at: e) }
                else { updated.mediaEmbeds[i].tags.append(normalized) }
                changed = true
            }
        }
        guard changed else { return }
        updated.modifiedAt = Date()
        document = updated
        onSaveDebounced(updated)
        NotificationCenter.default.post(name: .veritasPageTagsDidChange, object: document.id)
    }

    @ViewBuilder
    private func splitLongPressTagPopoverView(for target: NoteEditorView.LongPressTagTarget) -> some View {
        let currentTags = splitTagsForTarget(target)
        let presets = ["#formula", "#exam", "#doubt", "#important", "#definition", "#review"]
        let heading: String = {
            switch target {
            case .page: return "Page Tags"
            case .image: return "Image Tags"
            case .sticker: return "Sticker Tags"
            case .media: return "Media Tags"
            }
        }()
        VStack(alignment: .leading, spacing: 10) {
            Text(heading)
                .font(.headline)
                .foregroundStyle(palette.primaryText)
            HStack(spacing: 6) {
                TextField("#custom_tag", text: $splitCustomTagDraft)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.done)
                    .onSubmit {
                        if let norm = VeritasLibraryStore.normalizePageTag(splitCustomTagDraft),
                           !currentTags.contains(norm) {
                            toggleSplitLongPressTag(norm, target: target)
                        }
                        splitCustomTagDraft = ""
                    }
                Button("Add") {
                    if let norm = VeritasLibraryStore.normalizePageTag(splitCustomTagDraft),
                       !currentTags.contains(norm) {
                        toggleSplitLongPressTag(norm, target: target)
                    }
                    splitCustomTagDraft = ""
                }
                .buttonStyle(.borderedProminent)
                .disabled(VeritasLibraryStore.normalizePageTag(splitCustomTagDraft) == nil)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                ForEach(presets, id: \.self) { tag in
                    let active = currentTags.contains(tag)
                    Button {
                        toggleSplitLongPressTag(tag, target: target)
                    } label: {
                        Text(tag)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(active ? palette.accentBadgeForeground : palette.primaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .background(active ? palette.accentBadgeBackground : palette.cardBackground, in: Capsule())
                            .overlay(Capsule().stroke(palette.cardBorder, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            let customCurrent = currentTags.filter { !presets.contains($0) }
            if !customCurrent.isEmpty {
                Divider()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(customCurrent, id: \.self) { tag in
                            Button {
                                toggleSplitLongPressTag(tag, target: target)
                            } label: {
                                HStack(spacing: 4) {
                                    Text(tag)
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption2)
                                }
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accentBadgeForeground)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(palette.accentBadgeBackground, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 280)
    }

    private func splitLongPressCanvasActionBar(at canvasPt: Vec2, containerSize: CGSize) -> some View {
        let pt = viewport.canvasToView(canvasPt)
        let clampedX = min(max(130, pt.x), max(130, containerSize.width - 130))
        let clampedY = max(72, pt.y - 46)
        let tagTarget = splitLongPressTagTarget(at: canvasPt)
        return HStack(spacing: 12) {
            if hasSplitClipboardContent {
                Button {
                    longPressCanvasMenuPoint = nil
                    pasteSplitClipboardAtCanvasPoint(canvasPt)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "doc.on.clipboard")
                        Text("Paste").font(.system(size: 10, weight: .semibold))
                    }
                }
                .buttonStyle(.plain)
            }

            if VeritasEditorClipboard.shared.linkedExcerptPayload != nil {
                Button {
                    longPressCanvasMenuPoint = nil
                    pasteLinkedExcerptInSplit(at: canvasPt)
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: "arrow.down.doc.fill")
                        Text("Excerpt").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(palette.backlinkTint)
                }
                .buttonStyle(.plain)
            }

            if let tagTarget {
                let tagCount = splitTagsForTarget(tagTarget).count
                Button {
                    splitCustomTagDraft = ""
                    splitLongPressTagTarget = (splitLongPressTagTarget == tagTarget) ? nil : tagTarget
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: tagCount > 0 ? "number.circle.fill" : "number")
                        Text("Tag").font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(tagCount > 0 ? palette.backlinkTint : palette.primaryText)
                }
                .buttonStyle(.plain)
                .popover(isPresented: Binding(
                    get: { splitLongPressTagTarget == tagTarget },
                    set: { if !$0 && splitLongPressTagTarget == tagTarget { splitLongPressTagTarget = nil } }
                )) {
                    splitLongPressTagPopoverView(for: tagTarget)
                }
            }

            Button {
                longPressCanvasMenuPoint = nil
                createSplitPin(at: canvasPt)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "pin.fill")
                    Text("Pin").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.plain)

            Button {
                longPressCanvasMenuPoint = nil
                insertSplitTable(at: canvasPt)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "tablecells")
                    Text("Table").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.plain)

            Button {
                longPressCanvasMenuPoint = nil
                insertSplitMindMap(at: canvasPt)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "point.3.connected.trianglepath.dotted")
                    Text("Mind Map").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.plain)

            Button {
                longPressCanvasMenuPoint = nil
                handleSplitTapTextCanvas(at: canvasPt)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "textformat")
                    Text("Text").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.plain)

            Button {
                longPressCanvasMenuPoint = nil
                onOpenInsertActionDialog()
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: "photo.on.rectangle")
                    Text("Media").font(.system(size: 10, weight: .semibold))
                }
            }
            .buttonStyle(.plain)

            Button {
                longPressCanvasMenuPoint = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .padding(4)
            }
            .buttonStyle(.plain)
        }
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(palette.primaryText)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(palette.pillBackground, in: Capsule())
        .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
        .shadow(color: .black.opacity(0.24), radius: 10, y: 4)
        .position(x: clampedX, y: clampedY)
        .zIndex(34)
    }

    // MARK: - Split Press-and-Hold Menu Actions (target this pane's document)

    private func createSplitPin(at canvasPoint: Vec2) {
        let pIdx = splitPageIndex(at: canvasPoint)
        pushSplitUndo()
        var updated = document
        let nextNum = updated.pins.count + 1
        let pin = VeritasPinObject(
            title: "Pin \(nextNum)",
            showTitle: false,
            iconName: "pin.fill",
            color: ColorRGBA(hex: "#F59E0B"),
            position: canvasPoint,
            zoomLock: false,
            savedZoom: Double(viewport.zoom),
            pageIndex: pIdx
        )
        updated.pins.append(pin)
        updated.modifiedAt = Date()
        document = updated
        clearLassoSelection()
        tappedSelection = nil
        editingTextBoxID = nil
        selectedTableID = nil
        editingTableCell = nil
        selectedMindMapNodeRef = nil
        editingPinID = pin.id
        onSaveDebounced(updated)
        onToast("Pin added")
    }

    private func insertSplitTable(at center: Vec2) {
        let rawRect = RectD(x: center.x - 160, y: center.y - 60, width: 320, height: 120)
        let clamped = splitClampedEmbedRect(rawRect)
        pushSplitUndo()
        var updated = document
        let tbl = VeritasTableObject(
            rect: clamped.rect,
            rows: 3,
            columns: 3,
            pageIndex: clamped.pageIndex
        )
        updated.tables.append(tbl)
        updated.modifiedAt = Date()
        document = updated
        clearLassoSelection()
        tappedSelection = nil
        editingTextBoxID = nil
        editingPinID = nil
        selectedMindMapNodeRef = nil
        selectedTableID = tbl.id
        editingTableCell = VeritasTableCellSelection(tableID: tbl.id, row: 0, col: 0)
        onSaveDebounced(updated)
        onToast("Table added")
    }

    private func insertSplitMindMap(at center: Vec2) {
        let pIdx = splitPageIndex(at: center)
        pushSplitUndo()
        var updated = document
        let map = VeritasMindMapObject.starterMap(centeredAt: center, pageIndex: pIdx)
        updated.mindMaps.append(map)
        updated.modifiedAt = Date()
        document = updated
        clearLassoSelection()
        tappedSelection = nil
        editingTextBoxID = nil
        editingPinID = nil
        selectedTableID = nil
        editingTableCell = nil
        if let root = map.nodes.first(where: { $0.parentId == nil }) {
            selectedMindMapNodeRef = VeritasMindMapNodeSelection(mapID: map.id, nodeID: root.id)
        }
        onSaveDebounced(updated)
        onToast("Mind Map added")
    }

    /// Keeps freshly inserted embeds (tables) inside this pane's page bounds —
    /// mirrors the primary pane's `clampedEmbedRect`.
    private func splitClampedEmbedRect(_ rect: RectD) -> (rect: RectD, pageIndex: Int) {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else { return (rect, 0) }
        let pIdx = splitPageIndex(at: Vec2(rect.midX, rect.midY))
        var cumulativeY = 0.0
        var bounds = RectD(x: 0, y: 0, width: 612, height: 792)
        for (idx, page) in document.pages.enumerated() {
            if idx == pIdx {
                bounds = RectD(x: 0, y: cumulativeY, width: page.width, height: page.height)
                break
            }
            cumulativeY += page.height + 16.0
        }
        let margin = 8.0
        let w = min(rect.width, max(36.0, bounds.width - margin * 2.0))
        let h = min(rect.height, max(36.0, bounds.height - margin * 2.0))
        let minX = bounds.x + margin
        let maxX = max(minX, bounds.maxX - margin - w)
        let minY = bounds.y + margin
        let maxY = max(minY, bounds.maxY - margin - h)
        let cx = min(max(minX, rect.x), maxX)
        let cy = min(max(minY, rect.y), maxY)
        return (RectD(x: cx, y: cy, width: w, height: h), pIdx)
    }

    // MARK: - Split Page & Media Drawer (right pane)

    private var splitSelectedCanvasItemKey: String? {
        switch tappedSelection {
        case .image(let id): return "image:\(id.uuidString)"
        case .sticker(let id): return "sticker:\(id.uuidString)"
        case .media(let id): return "media:\(id.uuidString)"
        case .pdf(let id): return "pdf:\(id.uuidString)"
        default: return nil
        }
    }

    private var splitSelectedCanvasMediaKeys: Set<String> {
        var keys = Set<String>()
        if let single = splitSelectedCanvasItemKey { keys.insert(single) }
        keys.formUnion(lassoSelectedImageIDs.map { "image:\($0.uuidString)" })
        keys.formUnion(lassoSelectedStickerIDs.map { "sticker:\($0.uuidString)" })
        keys.formUnion(lassoSelectedMediaIDs.map { "media:\($0.uuidString)" })
        if document.layoutMode == .whiteboard {
            keys.formUnion(lassoSelectedPDFPageIDs.map { "pdf:\($0.uuidString)" })
        }
        return keys
    }

    /// Right-edge Page & Media Manager drawer for this pane, presented when the
    /// shared toolbar's Page Drawer button is tapped while this pane is focused.
    private func splitPageManagerDrawer(paneSize: CGSize) -> some View {
        PageManagerDrawer(
            document: $document,
            currentPageIndex: Binding(
                get: {
                    splitPageIndex(at: viewport.viewToCanvas(CGPoint(x: paneSize.width * 0.5, y: paneSize.height * 0.4)))
                },
                set: { idx in
                    splitJumpToPage(index: idx, paneSize: paneSize)
                }
            ),
            isPresented: $isPageDrawerPresented,
            palette: palette,
            assetDirectory: assetDirectory,
            stickersDirectory: stickersDirectory,
            onSelectPage: { idx in
                splitJumpToPage(index: idx, paneSize: paneSize)
            },
            onJumpToCanvasRect: { rect in
                splitJumpToCanvasRect(rect, paneSize: paneSize)
            },
            onSelectItemID: { itemID, kind in
                // Mirror a canvas tap: clear any lasso selection so the
                // drawer-picked item is the one highlighted.
                clearLassoSelection()
                editingTextBoxID = nil
                selectedTableID = nil
                editingTableCell = nil
                selectedMindMapNodeRef = nil
                editingPinID = nil
                switch kind {
                case "image": tappedSelection = .image(itemID)
                case "sticker": tappedSelection = .sticker(itemID)
                case "media": tappedSelection = .media(itemID)
                case "pdf": tappedSelection = .pdf(itemID)
                default: break
                }
            },
            onSelectMediaItems: { imageIDs, stickerIDs, mediaEmbedIDs, pdfPageIDs in
                clearLassoSelection()
                tappedSelection = nil
                editingTextBoxID = nil
                selectedTableID = nil
                editingTableCell = nil
                selectedMindMapNodeRef = nil
                editingPinID = nil
                lassoSelectedImageIDs = imageIDs
                lassoSelectedStickerIDs = stickerIDs
                lassoSelectedMediaIDs = mediaEmbedIDs
                lassoSelectedPDFPageIDs = pdfPageIDs
                recomputeSplitLassoBounds()
            },
            onClearItemSelection: {
                clearLassoSelection()
                tappedSelection = nil
            },
            selectedCanvasItemKey: splitSelectedCanvasItemKey,
            selectedCanvasMediaKeys: splitSelectedCanvasMediaKeys,
            onSaveDocument: {
                onSaveDebounced(document)
            },
            onPushUndo: {
                pushSplitUndo()
            },
            onPagesRemovedFrom: { fromIdx in
                ocrIndexer.removeNotePagesFrom(noteID: document.id, startingAt: fromIdx)
            },
            onStructureChanged: {
                spatialIndex.rebuild(from: document.strokes)
                canvasStructureNonce += 1
            },
            backlinksByPage: splitBacklinksByPage,
            onJumpToBacklink: { ref in
                onJumpToBacklink(ref)
            }
        )
    }

    private func splitJumpToPage(index: Int, paneSize: CGSize) {
        guard index >= 0, index < document.pages.count else { return }
        var yOffset = 0.0
        for i in 0..<index {
            yOffset += document.pages[i].height + 16.0
        }
        let pageW = CGFloat(document.pages[index].width) * viewport.zoom
        let cx = max(0, (paneSize.width - pageW) * 0.5)
        viewport.offset = CGPoint(x: cx, y: 70 - CGFloat(yOffset) * viewport.zoom)
    }

    private func splitJumpToCanvasRect(_ rect: RectD, paneSize: CGSize) {
        let center = Vec2(rect.midX, rect.midY)
        viewport.offset = CGPoint(
            x: paneSize.width * 0.5 - CGFloat(center.x) * viewport.zoom,
            y: paneSize.height * 0.5 - CGFloat(center.y) * viewport.zoom
        )
    }

    private func copySplitLassoSelection() {
        let sSet = Set(lassoSelectedStrokeIDs)
        let shSet = Set(lassoSelectedShapeIDs)
        let tbSet = Set(lassoSelectedTextBoxIDs)
        let imSet = Set(lassoSelectedImageIDs)
        let stSet = Set(lassoSelectedStickerIDs)
        let mSet = Set(lassoSelectedMediaIDs)
        let tpSet = Set(lassoSelectedTapeIDs)
        let mmSet = Set(lassoSelectedMindMapIDs)
        let pinSet = Set(lassoSelectedPinIDs)
        VeritasEditorClipboard.shared.lassoPayload = VeritasEditorClipboard.LassoBundle(
            strokes: document.strokes.filter { sSet.contains($0.id) },
            shapes: document.shapes.filter { shSet.contains($0.id) },
            textBoxes: document.textBoxes.filter { tbSet.contains($0.id) },
            images: document.images.filter { imSet.contains($0.id) },
            stickers: document.stickers.filter { stSet.contains($0.id) },
            mediaEmbeds: document.mediaEmbeds.filter { mSet.contains($0.id) },
            tapes: document.tapes.filter { tpSet.contains($0.id) },
            mindMaps: document.mindMaps.filter { mmSet.contains($0.id) },
            pins: document.pins.filter { pinSet.contains($0.id) }
        )
        onToast("Copied")
    }

    private func cutSplitLassoSelection() {
        copySplitLassoSelection()
        deleteSplitLassoSelection()
        onToast("Cut (tap to Paste)")
    }

    private func pasteSplitLassoSelection() {
        pasteSplitLassoPayload(offset: Vec2(32, 32))
    }

    private func pasteSplitClipboardAtCanvasPoint(_ targetPt: Vec2) {
        longPressCanvasMenuPoint = nil
        if let payload = VeritasEditorClipboard.shared.lassoPayload {
            var rects: [RectD] = payload.strokes.map(\.bounds)
            rects.append(contentsOf: payload.shapes.map(\.rect))
            rects.append(contentsOf: payload.textBoxes.map(\.rect))
            rects.append(contentsOf: payload.images.map(\.rect))
            rects.append(contentsOf: payload.stickers.map(\.rect))
            rects.append(contentsOf: payload.mediaEmbeds.map(\.rect))
            rects.append(contentsOf: payload.tapes.map(Self.tapeBoundsForSplitPaste))
            for map in payload.mindMaps {
                for node in map.nodes {
                    rects.append(RectD(x: node.position.x, y: node.position.y, width: 1, height: 1))
                }
            }
            rects.append(contentsOf: payload.pins.map { RectD(x: $0.position.x, y: $0.position.y, width: 1, height: 1) })
            if let first = rects.first {
                let union = rects.dropFirst().reduce(first) { $0.union($1) }
                pasteSplitLassoPayload(offset: Vec2(targetPt.x - union.midX, targetPt.y - union.midY))
                return
            }
        }
        if var box = VeritasEditorClipboard.shared.textBoxPayload {
            pushSplitUndo()
            box.id = UUID()
            box.rect.x = max(16.0, targetPt.x - box.rect.width * 0.25)
            box.rect.y = max(16.0, targetPt.y - box.rect.height * 0.5)
            box.pageIndex = splitPageIndex(at: targetPt)
            box.isLocked = false
            box.parentStickerID = nil
            StickerMiniCanvasAttachmentHelper.attachTextBoxIfEligible(
                &box,
                in: document.stickers,
                inkZOrder: document.inkZOrder,
                layoutMode: document.layoutMode
            )
            document.textBoxes.append(box)
            document.modifiedAt = Date()
            onSaveDebounced(document)
            onToast("Pasted text box")
        }
    }

    private static func tapeBoundsForSplitPaste(_ tape: TapeStrip) -> RectD {
        let pts = tape.pathPoints
        let x0 = pts.map(\.x).min() ?? tape.start.x
        let x1 = pts.map(\.x).max() ?? tape.end.x
        let y0 = pts.map(\.y).min() ?? tape.start.y
        let y1 = pts.map(\.y).max() ?? tape.end.y
        return RectD(x: x0, y: y0, width: max(1, x1 - x0), height: max(1, y1 - y0))
    }

    private func pasteSplitLassoPayload(offset off: Vec2) {
        guard let payload = VeritasEditorClipboard.shared.lassoPayload else { return }
        pushSplitUndo()
        var stickerIDMap: [UUID: UUID] = [:]
        var groupIDMap: [UUID: UUID] = [:]
        func remappedGroup(_ gid: UUID?) -> UUID? {
            guard let gid else { return nil }
            if let existing = groupIDMap[gid] { return existing }
            let fresh = UUID()
            groupIDMap[gid] = fresh
            return fresh
        }
        var newStickerIDs: [UUID] = []
        for var sticker in payload.stickers {
            let oldID = sticker.id
            sticker.id = UUID()
            sticker.groupID = remappedGroup(sticker.groupID)
            stickerIDMap[oldID] = sticker.id
            sticker.rect.x += off.x
            sticker.rect.y += off.y
            sticker.pageIndex = splitPageIndex(at: Vec2(sticker.rect.midX, sticker.rect.midY))
            document.stickers.append(sticker)
            newStickerIDs.append(sticker.id)
        }
        var newStrokeIDs: [UUID] = []
        for var stroke in payload.strokes {
            stroke.id = UUID()
            stroke.groupID = remappedGroup(stroke.groupID)
            stroke.parentStickerID = stroke.parentStickerID.flatMap { stickerIDMap[$0] }
            for j in stroke.segments.indices {
                stroke.segments[j].p0 = stroke.segments[j].p0 + off
                stroke.segments[j].cp1 = stroke.segments[j].cp1 + off
                stroke.segments[j].cp2 = stroke.segments[j].cp2 + off
                stroke.segments[j].p1 = stroke.segments[j].p1 + off
            }
            stroke.recomputeBounds()
            stroke.pageIndex = splitPageIndex(at: Vec2(stroke.bounds.midX, stroke.bounds.midY))
            StickerMiniCanvasAttachmentHelper.attachStrokeIfEligible(
                &stroke,
                in: document.stickers,
                layoutMode: document.layoutMode,
                excluding: Set(newStickerIDs)
            )
            document.strokes.append(stroke)
            newStrokeIDs.append(stroke.id)
        }
        var newShapeIDs: [UUID] = []
        for var shape in payload.shapes {
            shape.id = UUID()
            shape.groupID = remappedGroup(shape.groupID)
            shape.parentStickerID = shape.parentStickerID.flatMap { stickerIDMap[$0] }
            shape.rect.x += off.x
            shape.rect.y += off.y
            if let ls = shape.lineStart, let le = shape.lineEnd {
                shape.lineStart = ls + off
                shape.lineEnd = le + off
            }
            if let cp = shape.controlPoint { shape.controlPoint = cp + off }
            for idx in shape.erasedPaths.indices {
                shape.erasedPaths[idx].points = shape.erasedPaths[idx].points.map { $0 + off }
            }
            shape.pageIndex = splitPageIndex(at: Vec2(shape.rect.midX, shape.rect.midY))
            StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                &shape,
                in: document.stickers,
                layoutMode: document.layoutMode,
                excluding: Set(newStickerIDs)
            )
            document.shapes.append(shape)
            newShapeIDs.append(shape.id)
        }
        var newBoxIDs: [UUID] = []
        for var box in payload.textBoxes {
            box.id = UUID()
            box.groupID = remappedGroup(box.groupID)
            box.parentStickerID = box.parentStickerID.flatMap { stickerIDMap[$0] }
            box.rect.x += off.x
            box.rect.y += off.y
            box.pageIndex = splitPageIndex(at: Vec2(box.rect.midX, box.rect.midY))
            StickerMiniCanvasAttachmentHelper.attachTextBoxIfEligible(
                &box,
                in: document.stickers,
                inkZOrder: document.inkZOrder,
                layoutMode: document.layoutMode,
                excluding: Set(newStickerIDs)
            )
            document.textBoxes.append(box)
            newBoxIDs.append(box.id)
        }
        var newImageIDs: [UUID] = []
        for var image in payload.images {
            image.id = UUID()
            image.groupID = remappedGroup(image.groupID)
            image.rect.x += off.x
            image.rect.y += off.y
            image.pageIndex = splitPageIndex(at: Vec2(image.rect.midX, image.rect.midY))
            document.images.append(image)
            newImageIDs.append(image.id)
        }
        var newMediaIDs: [UUID] = []
        for var embed in payload.mediaEmbeds {
            embed.id = UUID()
            embed.groupID = remappedGroup(embed.groupID)
            embed.rect.x += off.x
            embed.rect.y += off.y
            embed.pageIndex = splitPageIndex(at: Vec2(embed.rect.midX, embed.rect.midY))
            document.mediaEmbeds.append(embed)
            newMediaIDs.append(embed.id)
        }
        var newTapeIDs: [UUID] = []
        for var tape in payload.tapes {
            tape.id = UUID()
            tape.groupID = remappedGroup(tape.groupID)
            tape.start = tape.start + off
            tape.end = tape.end + off
            tape.points = tape.points.map { $0 + off }
            let mid = (tape.start + tape.end) * 0.5
            tape.pageIndex = splitPageIndex(at: mid)
            document.tapes.append(tape)
            newTapeIDs.append(tape.id)
        }
        var newMapIDs: [UUID] = []
        for var map in payload.mindMaps {
            map.id = UUID()
            map.groupID = remappedGroup(map.groupID)
            var nodeIDMap: [UUID: UUID] = [:]
            for node in map.nodes { nodeIDMap[node.id] = UUID() }
            for i in map.nodes.indices {
                map.nodes[i].id = nodeIDMap[map.nodes[i].id] ?? UUID()
                map.nodes[i].parentId = map.nodes[i].parentId.flatMap { nodeIDMap[$0] }
                map.nodes[i].position = map.nodes[i].position + off
            }
            map.isLocked = false
            document.mindMaps.append(map)
            newMapIDs.append(map.id)
        }
        var newPinIDs: [UUID] = []
        for var pin in payload.pins {
            pin.id = UUID()
            pin.groupID = remappedGroup(pin.groupID)
            pin.position = pin.position + off
            pin.pageIndex = splitPageIndex(at: pin.position)
            document.pins.append(pin)
            newPinIDs.append(pin.id)
        }
        lassoSelectedStrokeIDs = newStrokeIDs
        lassoSelectedShapeIDs = newShapeIDs
        lassoSelectedTextBoxIDs = newBoxIDs
        lassoSelectedImageIDs = newImageIDs
        lassoSelectedStickerIDs = newStickerIDs
        lassoSelectedMediaIDs = newMediaIDs
        lassoSelectedTapeIDs = newTapeIDs
        lassoSelectedMindMapIDs = newMapIDs
        lassoSelectedPinIDs = newPinIDs
        lassoSelectedTableIDs = []
        lassoSelectedPDFPageIDs = []
        lassoSelectionPolygon = []
        recomputeSplitLassoBounds()
        document.modifiedAt = Date()
        spatialIndex.rebuild(from: document.strokes)
        onSaveDebounced(document)
        onToast("Pasted")
    }

    @ViewBuilder
    private var splitBottomActionPill: some View {
        if hasLassoSelection {
            HStack(spacing: 12) {
                Text("Selected")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
            if splitLassoPDFRegion != nil || (lassoSelectionRect.width >= 10 && lassoSelectionRect.height >= 10) {
                Menu {
                    Button {
                        pullExcerptFromSplit(kind: .visualSnapshot)
                    } label: {
                        Label("← Send Visual Excerpt to Primary", systemImage: "photo.badge.arrow.down")
                    }
                    Button {
                        pullExcerptFromSplit(kind: .extractedText)
                    } label: {
                        Label("← Send Text Excerpt to Primary", systemImage: "text.quote")
                    }
                    Divider()
                    Button {
                        copySplitExcerptToClipboard(kind: .visualSnapshot)
                    } label: {
                        Label("Copy Visual Excerpt", systemImage: "camera.viewfinder")
                    }
                    Button {
                        copySplitExcerptToClipboard(kind: .extractedText)
                    } label: {
                        Label("Copy Text Excerpt", systemImage: "doc.on.clipboard")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.left.doc.on.clipboard")
                            .font(.caption2.weight(.semibold))
                        Text("Excerpt")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(palette.accentBadgeBackground, in: Capsule())
                }
            }
            Button { copySplitLassoSelection() } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.plain)
                Button { cutSplitLassoSelection() } label: {
                    Label("Cut", systemImage: "scissors")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.plain)
                if hasSplitClipboardContent {
                    Button { pasteSplitLassoSelection() } label: {
                        Label("Paste", systemImage: "doc.on.clipboard")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.plain)
                }
                Button { duplicateSplitLassoSelection() } label: {
                    Label("Duplicate", systemImage: "plus.square.on.square")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.plain)
                let splitSelSets = splitSelectionSets
                let canSplitGroup = splitSelSets.count >= 2 && !CanvasSelectionTransforms.allElementsInSelectionShareSingleGroup(in: document, selection: splitSelSets)
                let canSplitUngroup = !CanvasSelectionTransforms.distinctGroupIDs(in: document, selection: splitSelSets).isEmpty
                if canSplitGroup {
                    Button { groupSplitLassoSelection() } label: {
                        Label("Group", systemImage: "rectangle.3.group")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accentBlue)
                    }
                    .buttonStyle(.plain)
                }
                if canSplitUngroup {
                    Button { ungroupSplitLassoSelection() } label: {
                        Label("Ungroup", systemImage: "rectangle.3.group.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(.plain)
                }
                Button("Delete", role: .destructive) {
                    deleteSplitLassoSelection()
                }
                .font(.caption.weight(.semibold))
                Button("Done") { clearLassoSelection() }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(palette.pillBackground, in: Capsule())
            .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
            .shadow(radius: 8)
            .padding(.bottom, 16)
        } else if let sel = tappedSelection {
            HStack(spacing: 12) {
                Text("Selection")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                if case .textBox(let tid) = sel {
                    Button("Edit") { editingTextBoxID = tid }
                        .font(.caption.weight(.semibold))
                }
                if let selRect = rectForSplitSelection(sel) {
                    Menu {
                        Button {
                            let imgName: String? = {
                                if case .image(let id) = sel {
                                    return document.images.first(where: { $0.id == id })?.assetFilename
                                }
                                return nil
                            }()
                            let boxTxt: String? = {
                                if case .textBox(let id) = sel {
                                    return document.textBoxes.first(where: { $0.id == id })?.text
                                }
                                return nil
                            }()
                            let kind: VeritasExcerptPullKind = (boxTxt != nil) ? .extractedText : .visualSnapshot
                            let pIdx = splitPageIndex(at: Vec2(selRect.midX, selRect.midY))
                            if let payload = VeritasDeepLinkExcerptHelper.makePayload(
                                kind: kind,
                                from: document,
                                sourceAssetDir: assetDirectory,
                                pageIndex: pIdx,
                                canvasRect: selRect,
                                contentMatchesTheme: contentMatchesTheme,
                                selectedTextBoxIDs: [],
                                explicitText: boxTxt,
                                explicitImageFilename: imgName,
                                store: store
                            ) {
                                _ = onCrossPaneDropPayload(payload, .zero)
                            }
                        } label: {
                            Label("← Send Excerpt to Primary", systemImage: "arrow.left.doc.on.clipboard")
                        }
                        Button {
                            let imgName: String? = {
                                if case .image(let id) = sel {
                                    return document.images.first(where: { $0.id == id })?.assetFilename
                                }
                                return nil
                            }()
                            let boxTxt: String? = {
                                if case .textBox(let id) = sel {
                                    return document.textBoxes.first(where: { $0.id == id })?.text
                                }
                                return nil
                            }()
                            copySplitExcerptToClipboard(
                                kind: boxTxt != nil ? .extractedText : .visualSnapshot,
                                explicitRect: selRect,
                                explicitPageIndex: splitPageIndex(at: Vec2(selRect.midX, selRect.midY)),
                                explicitText: boxTxt,
                                explicitImageFilename: imgName
                            )
                        } label: {
                            Label("Copy Linked Excerpt", systemImage: "doc.on.clipboard")
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.left.doc.on.clipboard")
                                .font(.caption2.weight(.semibold))
                            Text("Excerpt")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(palette.accentBadgeForeground)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(palette.accentBadgeBackground, in: Capsule())
                    }
                }
                Button("Delete", role: .destructive) {
                    deleteTappedSelection(sel)
                }
                .font(.caption.weight(.semibold))
                Button("Done") { tappedSelection = nil }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(palette.pillBackground, in: Capsule())
            .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
            .shadow(radius: 8)
            .padding(.bottom, 16)
        } else if let splitPDFWord = splitPdfWordSelection {
            let activeText = splitPdfWordExpandedToLine ? (splitPDFWord.lineText ?? splitPDFWord.text) : splitPDFWord.text
            let activeRect = splitPdfWordExpandedToLine ? (splitPDFWord.lineCanvasRect ?? splitPDFWord.canvasRect) : splitPDFWord.canvasRect
            HStack(spacing: 10) {
                Text(activeText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                    .frame(maxWidth: 110)

                Button {
                    UIPasteboard.general.string = activeText
                    onToast("Copied text")
                    splitPdfWordSelection = nil
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.plain)

                if splitPDFWord.lineText != nil {
                    Button {
                        splitPdfWordExpandedToLine.toggle()
                    } label: {
                        Text(splitPdfWordExpandedToLine ? "Word" : "Line")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.accentBlue)
                    }
                    .buttonStyle(.plain)
                }

                Menu {
                    Button {
                        if let payload = VeritasDeepLinkExcerptHelper.makePayload(
                            kind: .extractedText,
                            from: document,
                            sourceAssetDir: assetDirectory,
                            pageIndex: splitPDFWord.pageIndex,
                            canvasRect: activeRect,
                            contentMatchesTheme: contentMatchesTheme,
                            selectedTextBoxIDs: [],
                            explicitText: activeText,
                            store: store
                        ) {
                            _ = onCrossPaneDropPayload(payload, .zero)
                        }
                        splitPdfWordSelection = nil
                    } label: {
                        Label("← Send Excerpt to Primary", systemImage: "arrow.left.doc.on.clipboard")
                    }
                    Button {
                        copySplitExcerptToClipboard(
                            kind: .extractedText,
                            explicitRect: activeRect,
                            explicitPageIndex: splitPDFWord.pageIndex,
                            explicitText: activeText
                        )
                        splitPdfWordSelection = nil
                    } label: {
                        Label("Copy Linked Excerpt", systemImage: "doc.on.clipboard")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.left.doc.on.clipboard")
                            .font(.caption2.weight(.semibold))
                        Text("Excerpt")
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(palette.accentBadgeForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(palette.accentBadgeBackground, in: Capsule())
                }

                Button {
                    splitPdfWordSelection = nil
                    splitPdfWordExpandedToLine = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(palette.pillBackground, in: Capsule())
            .overlay(Capsule().stroke(palette.pillBorder, lineWidth: 1))
            .shadow(radius: 8)
            .padding(.bottom, 16)
        }
    }

    private func splitTextFormattingBar(boxID: UUID) -> some View {
        let current = document.textBoxes.first(where: { $0.id == boxID })
        let currentBold = current?.isBold ?? false
        let currentItalic = current?.isItalic ?? false
        let currentUnderline = current?.isUnderline ?? false
        let currentAlign = current?.textAlignmentRaw ?? 0
        let currentRTL = current?.isRTL ?? false

        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    var updated = document
                    if let i = updated.textBoxes.firstIndex(where: { $0.id == boxID }) {
                        updated.textBoxes[i].fontSize = max(9, updated.textBoxes[i].fontSize - 2)
                        document = updated
                        onSaveDebounced(updated)
                    }
                } label: {
                    Text("A-")
                        .font(.subheadline.weight(.medium))
                        .fixedSize()
                        .frame(minWidth: 32, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    var updated = document
                    if let i = updated.textBoxes.firstIndex(where: { $0.id == boxID }) {
                        updated.textBoxes[i].fontSize = min(72, updated.textBoxes[i].fontSize + 2)
                        document = updated
                        onSaveDebounced(updated)
                    }
                } label: {
                    Text("A+")
                        .font(.subheadline.weight(.medium))
                        .fixedSize()
                        .frame(minWidth: 32, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Divider().frame(height: 20)

                Button {
                    var updated = document
                    if let i = updated.textBoxes.firstIndex(where: { $0.id == boxID }) {
                        updated.textBoxes[i].isBold.toggle()
                        document = updated
                        onSaveDebounced(updated)
                    }
                } label: {
                    Text("B")
                        .font(.headline.bold())
                        .foregroundStyle(currentBold ? palette.accentBlue : palette.primaryText)
                        .frame(minWidth: 32, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    var updated = document
                    if let i = updated.textBoxes.firstIndex(where: { $0.id == boxID }) {
                        updated.textBoxes[i].isItalic.toggle()
                        document = updated
                        onSaveDebounced(updated)
                    }
                } label: {
                    Text("I")
                        .font(.headline.italic())
                        .foregroundStyle(currentItalic ? palette.accentBlue : palette.primaryText)
                        .frame(minWidth: 32, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    var updated = document
                    if let i = updated.textBoxes.firstIndex(where: { $0.id == boxID }) {
                        updated.textBoxes[i].isUnderline.toggle()
                        document = updated
                        onSaveDebounced(updated)
                    }
                } label: {
                    Text("U")
                        .font(.headline).underline()
                        .foregroundStyle(currentUnderline ? palette.accentBlue : palette.primaryText)
                        .frame(minWidth: 32, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    var updated = document
                    if let i = updated.textBoxes.firstIndex(where: { $0.id == boxID }) {
                        updated.textBoxes[i].textAlignmentRaw = (updated.textBoxes[i].textAlignmentRaw + 1) % 3
                        document = updated
                        onSaveDebounced(updated)
                    }
                } label: {
                    Image(systemName: currentAlign == 1 ? "text.aligncenter" : (currentAlign == 2 ? "text.alignright" : "text.alignleft"))
                        .frame(minWidth: 32, minHeight: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button {
                    var updated = document
                    if let i = updated.textBoxes.firstIndex(where: { $0.id == boxID }) {
                        updated.textBoxes[i].isRTL.toggle()
                        document = updated
                        onSaveDebounced(updated)
                    }
                } label: {
                    Text(currentRTL ? "RTL" : "LTR")
                        .font(.caption.weight(.semibold))
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .frame(minWidth: 36, minHeight: 32)
                        .background(palette.cardBackground, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain)

                Button("Done") {
                    editingTextBoxID = nil
                    splitPendingTextBoxWordSelect = nil
                    onSaveDebounced(document)
                }
                .font(.subheadline.weight(.semibold))
                .fixedSize()
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            .foregroundStyle(palette.primaryText)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(palette.pillBackground)
        .overlay(Rectangle().frame(height: 1).foregroundStyle(palette.pillBorder), alignment: .top)
    }

    private func splitPageIndex(at pt: Vec2) -> Int {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else { return 0 }
        var cumY = 0.0
        for (idx, p) in document.pages.enumerated() {
            if pt.y < cumY + p.height + 16.0 || idx == document.pages.count - 1 {
                return idx
            }
            cumY += p.height + 16.0
        }
        return 0
    }

    private func splitPageBoundsRect(forPageIndex idx: Int) -> RectD {
        guard !document.pages.isEmpty else { return RectD(x: 0, y: 0, width: 612, height: 792) }
        let safeIdx = max(0, min(idx, document.pages.count - 1))
        var cumY = 0.0
        for i in 0..<safeIdx {
            cumY += document.pages[i].height + 16.0
        }
        let page = document.pages[safeIdx]
        return RectD(x: 0, y: cumY, width: page.width, height: page.height)
    }

    /// Pages-mode clamp mirrored from the primary editor so a split-pane lasso
    /// drag cannot push the whole selection past the current page boundary.
    private func splitClampedLiveCrossPageRect(_ rect: RectD, margin: Double = 8.0) -> RectD {
        guard document.layoutMode != .whiteboard, !document.pages.isEmpty else { return rect }
        let pIdx = splitPageIndex(at: Vec2(rect.midX, rect.midY))
        let bounds = splitPageBoundsRect(forPageIndex: pIdx)
        let firstBounds = splitPageBoundsRect(forPageIndex: 0)
        let lastBounds = splitPageBoundsRect(forPageIndex: document.pages.count - 1)
        let minX = bounds.x + margin
        let maxX = max(minX, bounds.maxX - margin - rect.width)
        let minY = firstBounds.y + margin
        let maxY = max(minY, lastBounds.maxY - margin - rect.height)
        return RectD(
            x: min(max(minX, rect.x), maxX),
            y: min(max(minY, rect.y), maxY),
            width: rect.width,
            height: rect.height
        )
    }

    private func clampedSplitLassoDragTranslation(_ translation: Vec2) -> Vec2 {
        guard document.layoutMode != .whiteboard,
              !document.pages.isEmpty,
              lassoSelectionRect.width > 0,
              lassoSelectionRect.height > 0 else { return translation }
        let base = lassoSelectionRect
        let pIdx = splitPageIndex(at: Vec2(base.midX, base.midY))
        let bounds = splitPageBoundsRect(forPageIndex: pIdx)
        let firstBounds = splitPageBoundsRect(forPageIndex: 0)
        let lastBounds = splitPageBoundsRect(forPageIndex: document.pages.count - 1)
        let margin = 8.0
        var d = translation
        if base.width <= bounds.width - margin * 2.0 {
            let minDX = (bounds.x + margin) - base.x
            let maxDX = (bounds.maxX - margin) - base.maxX
            d.x = min(max(d.x, minDX), maxDX)
        }
        let minDY = (firstBounds.y + margin) - base.y
        let maxDY = (lastBounds.maxY - margin) - base.maxY
        if minDY <= maxDY {
            d.y = min(max(d.y, minDY), maxDY)
        }
        return d
    }

    private func clampedSplitLassoDropTranslation(_ translation: Vec2) -> Vec2 {
        guard document.layoutMode != .whiteboard,
              !document.pages.isEmpty,
              lassoSelectionRect.width > 0,
              lassoSelectionRect.height > 0 else { return translation }
        var d = clampedSplitLassoDragTranslation(translation)
        let base = lassoSelectionRect
        let targetPage = splitPageIndex(at: Vec2(base.midX + d.x, base.midY + d.y))
        let bounds = splitPageBoundsRect(forPageIndex: targetPage)
        let margin = 8.0
        if base.width <= bounds.width - margin * 2.0 {
            let minDX = (bounds.x + margin) - base.x
            let maxDX = (bounds.maxX - margin) - base.maxX
            d.x = min(max(d.x, minDX), maxDX)
        }
        if base.height <= bounds.height - margin * 2.0 {
            let minDY = (bounds.y + margin) - base.y
            let maxDY = (bounds.maxY - margin) - base.maxY
            d.y = min(max(d.y, minDY), maxDY)
        }
        return d
    }

    private func rectForSplitSelection(_ sel: TappedSelection) -> RectD? {
        switch sel {
        case .shape(let id): return document.shapes.first(where: { $0.id == id })?.rect
        case .textBox(let id): return document.textBoxes.first(where: { $0.id == id })?.rect
        case .image(let id): return document.images.first(where: { $0.id == id })?.rect
        case .sticker(let id): return document.stickers.first(where: { $0.id == id })?.rect
        case .media(let id): return document.mediaEmbeds.first(where: { $0.id == id })?.rect
        case .pdf(let id):
            return document.pages.first(where: { $0.id == id }).map { page in
                RectD(x: page.originX ?? 0.0, y: page.originY ?? 0.0, width: page.width, height: page.height)
            }
        }
    }

    private func handleSplitSingleTap(at pt: Vec2) {
        splitPdfWordSelection = nil
        splitPdfWordExpandedToLine = false
        splitPendingTextBoxWordSelect = nil
        longPressCanvasMenuPoint = nil
        let activeSel = splitSelectionSets
        if isKeyObjectAlignmentMode, activeSel.count >= 2 {
            let tol = 14.0 / max(Double(viewport.zoom), 0.25)
            if let hitKeyID = CanvasSelectionTransforms.hitTestSelectedElement(at: pt, in: document, selection: activeSel, tolerance: tol) {
                alignmentKeyObjectID = hitKeyID
                onToast("Key Object locked — choose an Align option")
                return
            }
        }
        if let hitImg = document.images.last(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(pt) }) {
            if let gid = hitImg.groupID { selectSplitGroupAsLasso(gid); return }
            clearLassoSelection(); editingTextBoxID = nil; tappedSelection = .image(hitImg.id); return
        }
        if let hitBox = document.textBoxes.last(where: { $0.rect.insetBy(dx: -6, dy: -6).contains(pt) }) {
            if let gid = hitBox.groupID { selectSplitGroupAsLasso(gid); return }
            clearLassoSelection(); editingTextBoxID = nil; tappedSelection = .textBox(hitBox.id); return
        }
        if let hitShape = CanvasShapeEraserHelper.hitTestShape(in: document, at: pt, zoom: viewport.zoom) {
            if let gid = document.shapes.first(where: { $0.id == hitShape })?.groupID {
                selectSplitGroupAsLasso(gid); return
            }
            clearLassoSelection(); editingTextBoxID = nil; tappedSelection = .shape(hitShape); return
        }
        if let hitSticker = document.stickers.last(where: { $0.rect.insetBy(dx: -6, dy: -6).contains(pt) }) {
            if let gid = hitSticker.groupID { selectSplitGroupAsLasso(gid); return }
            clearLassoSelection(); editingTextBoxID = nil; tappedSelection = .sticker(hitSticker.id); return
        }
        if let hitMedia = document.mediaEmbeds.last(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(pt) }) {
            if let gid = hitMedia.groupID { selectSplitGroupAsLasso(gid); return }
            clearLassoSelection(); editingTextBoxID = nil; tappedSelection = .media(hitMedia.id); return
        }
        if document.layoutMode == .whiteboard,
           let hitPDF = document.pages.last(where: { page in
               guard page.pdfAssetFilename != nil else { return false }
               let pad = 12.0 / max(Double(viewport.zoom), 0.25)
               let r = RectD(x: page.originX ?? 0.0, y: page.originY ?? 0.0, width: page.width, height: page.height)
               return r.insetBy(dx: -pad, dy: -pad).contains(pt)
           }) {
            if tappedSelection != .pdf(hitPDF.id) {
                if let gid = hitPDF.groupID { selectSplitGroupAsLasso(gid); return }
                clearLassoSelection(); editingTextBoxID = nil; tappedSelection = .pdf(hitPDF.id); return
            }
        }
        editingTextBoxID = nil
        tappedSelection = nil
        selectedTableID = nil
        editingTableCell = nil
        selectedMindMapNodeRef = nil
        editingPinID = nil
        clearLassoSelection()
        // Single tap only clears: the press-and-hold menu is long-press-only.
        longPressCanvasMenuPoint = nil
    }

    private func handleSplitDoubleTap(at pt: Vec2) {
        longPressCanvasMenuPoint = nil
        if let hitBox = document.textBoxes.last(where: { $0.rect.insetBy(dx: -6, dy: -6).contains(pt) }) {
            clearLassoSelection()
            splitPdfWordSelection = nil
            let localPt = CGPoint(
                x: max(0.0, min(CGFloat(hitBox.rect.width), CGFloat(pt.x - hitBox.rect.x))),
                y: max(0.0, min(CGFloat(hitBox.rect.height), CGFloat(pt.y - hitBox.rect.y)))
            )
            splitPendingTextBoxWordSelect = (hitBox.id, RichTextWordSelectionTrigger(localPoint: localPt))
            tappedSelection = .textBox(hitBox.id)
            editingTextBoxID = hitBox.id
            return
        }
        if document.images.contains(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(pt) }) ||
           document.stickers.contains(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(pt) }) ||
           document.mediaEmbeds.contains(where: { $0.rect.insetBy(dx: -4, dy: -4).contains(pt) }) {
            return
        }
        if let match = PDFAndExportManager.selectPDFWord(in: document, assetDirectory: assetDirectory, at: pt) {
            clearLassoSelection()
            tappedSelection = nil
            editingTextBoxID = nil
            splitPdfWordExpandedToLine = false
            splitPdfWordSelection = match
        }
    }

    private func handleSplitTapTextCanvas(at pt: Vec2) {
        if let hitBox = document.textBoxes.last(where: { $0.rect.insetBy(dx: -8, dy: -8).contains(pt) }) {
            tappedSelection = .textBox(hitBox.id)
            editingTextBoxID = hitBox.id
            return
        }
        if editingTextBoxID != nil {
            editingTextBoxID = nil
            tappedSelection = nil
            onSaveDebounced(document)
            return
        }
        let pIdx = splitPageIndex(at: pt)
        let pageW = document.pages.indices.contains(pIdx) ? document.pages[pIdx].width : 612.0
        let ownerSticker = StickerMiniCanvasAttachmentHelper.owningPaperSticker(
            for: pt,
            pageIndex: pIdx,
            in: document.stickers,
            layoutMode: document.layoutMode
        )
        let startX: Double
        let flowW: Double
        let startY: Double
        let resolvedColor: ColorRGBA
        let resolvedZ: Double
        if let ownerSticker {
            startX = max(ownerSticker.rect.x + 12.0, min(pt.x, ownerSticker.rect.maxX - 80.0))
            flowW = max(72.0, ownerSticker.rect.maxX - startX - 10.0)
            startY = max(ownerSticker.rect.y + 8.0, min(pt.y - 12.0, ownerSticker.rect.maxY - 30.0))
            resolvedColor = .black
            resolvedZ = max(10.0, ownerSticker.zOrder + 0.5)
        } else {
            startX = pt.x
            flowW = document.layoutMode == .whiteboard ? 420.0 : max(120.0, pageW - pt.x - 36.0)
            startY = max(20.0, pt.y - 12.0)
            let darkPaper = document.paperColor.isDarkPaper
            resolvedColor = (darkPaper && !contentMatchesTheme) ? .white : .black
            resolvedZ = 10.0
        }
        let newBox = NoteTextBox(
            rect: RectD(x: startX, y: startY, width: flowW, height: 40.0),
            text: "",
            fontFamily: document.defaultFontFamily,
            fontSize: document.defaultFontSize,
            color: resolvedColor,
            narrowMargins: document.narrowMargins,
            isDocumentFlow: true,
            pageIndex: pIdx,
            zOrder: resolvedZ,
            parentStickerID: ownerSticker?.id
        )
        pushSplitUndo()
        var updated = document
        updated.textBoxes.append(newBox)
        updated.modifiedAt = Date()
        document = updated
        tappedSelection = .textBox(newBox.id)
        editingTextBoxID = newBox.id
        onSaveDebounced(updated)
    }

    private func deleteTappedSelection(_ sel: TappedSelection) {
        pushSplitUndo()
        var updated = document
        switch sel {
        case .shape(let id): updated.shapes.removeAll { $0.id == id }
        case .textBox(let id): updated.textBoxes.removeAll { $0.id == id }
        case .image(let id): updated.images.removeAll { $0.id == id }
        case .sticker(let id): updated.stickers.removeAll { $0.id == id }
        case .media(let id):
            NotificationCenter.default.post(name: .veritasStopMediaEmbed, object: Set([id]))
            updated.mediaEmbeds.removeAll { $0.id == id }
        case .pdf(let id):
            // Remove the imported PDF page, its annotations, and renumber the
            // remaining pages/content so pageIndex stays contiguous.
            if let removedIndex = updated.pages.firstIndex(where: { $0.id == id }) {
                updated.strokes.removeAll { $0.pageIndex == removedIndex }
                updated.shapes.removeAll { $0.pageIndex == removedIndex }
                updated.textBoxes.removeAll { $0.pageIndex == removedIndex }
                updated.images.removeAll { $0.pageIndex == removedIndex }
                updated.stickers.removeAll { $0.pageIndex == removedIndex }
                updated.mediaEmbeds.removeAll { $0.pageIndex == removedIndex }
                updated.tapes.removeAll { $0.pageIndex == removedIndex }
                updated.tables.removeAll { $0.pageIndex == removedIndex }
                updated.mindMaps.removeAll { $0.pageIndex == removedIndex }
                updated.pins.removeAll { $0.pageIndex == removedIndex }
                updated.pages.remove(at: removedIndex)
                func remapped(_ index: Int) -> Int { index > removedIndex ? index - 1 : index }
                for i in updated.pages.indices { updated.pages[i].index = i }
                for i in updated.strokes.indices { updated.strokes[i].pageIndex = remapped(updated.strokes[i].pageIndex) }
                for i in updated.shapes.indices { updated.shapes[i].pageIndex = remapped(updated.shapes[i].pageIndex) }
                for i in updated.textBoxes.indices { updated.textBoxes[i].pageIndex = remapped(updated.textBoxes[i].pageIndex) }
                for i in updated.images.indices { updated.images[i].pageIndex = remapped(updated.images[i].pageIndex) }
                for i in updated.stickers.indices { updated.stickers[i].pageIndex = remapped(updated.stickers[i].pageIndex) }
                for i in updated.mediaEmbeds.indices { updated.mediaEmbeds[i].pageIndex = remapped(updated.mediaEmbeds[i].pageIndex) }
                for i in updated.tapes.indices { updated.tapes[i].pageIndex = remapped(updated.tapes[i].pageIndex) }
                for i in updated.tables.indices { updated.tables[i].pageIndex = remapped(updated.tables[i].pageIndex) }
                for i in updated.mindMaps.indices { updated.mindMaps[i].pageIndex = remapped(updated.mindMaps[i].pageIndex) }
                for i in updated.pins.indices { updated.pins[i].pageIndex = remapped(updated.pins[i].pageIndex) }
                spatialIndex.rebuild(from: updated.strokes)
                canvasStructureNonce += 1
            }
        }
        tappedSelection = nil
        editingTextBoxID = nil
        splitPendingTextBoxWordSelect = nil
        splitHighlightedHitRect = nil
        splitPdfWordSelection = nil
        updated.modifiedAt = Date()
        document = updated
        onSaveDebounced(updated)
    }

    private func recomputeSplitLassoBounds() {
        var rects: [RectD] = []
        let sSet = Set(lassoSelectedStrokeIDs)
        let shSet = Set(lassoSelectedShapeIDs)
        let tbSet = Set(lassoSelectedTextBoxIDs)
        let imSet = Set(lassoSelectedImageIDs)
        let stSet = Set(lassoSelectedStickerIDs)
        let mSet = Set(lassoSelectedMediaIDs)
        let tpSet = Set(lassoSelectedTapeIDs)
        let mmSet = Set(lassoSelectedMindMapIDs)
        let pinSet = Set(lassoSelectedPinIDs)
        let tableSet = Set(lassoSelectedTableIDs)
        let pdfSet = Set(lassoSelectedPDFPageIDs)
        rects.append(contentsOf: document.strokes.filter { sSet.contains($0.id) }.map(\.bounds))
        rects.append(contentsOf: document.shapes.filter { shSet.contains($0.id) }.map(\.rect))
        rects.append(contentsOf: document.textBoxes.filter { tbSet.contains($0.id) }.map(\.rect))
        rects.append(contentsOf: document.images.filter { imSet.contains($0.id) }.map(\.rect))
        rects.append(contentsOf: document.stickers.filter { stSet.contains($0.id) }.map(\.rect))
        rects.append(contentsOf: document.mediaEmbeds.filter { mSet.contains($0.id) }.map(\.rect))
        rects.append(contentsOf: document.tapes.filter { tpSet.contains($0.id) }.map { CanvasShapeEraserHelper.tapeBoundingRect($0) })
        rects.append(contentsOf: document.mindMaps.filter { mmSet.contains($0.id) }.map { CanvasSelectionTransforms.mindMapBoundingRect($0) })
        rects.append(contentsOf: document.pins.filter { pinSet.contains($0.id) }.map { CanvasSelectionTransforms.pinBoundingRect($0) })
        rects.append(contentsOf: document.tables.filter { tableSet.contains($0.id) }.map(\.rect))
        if document.layoutMode == .whiteboard {
            rects.append(contentsOf: document.pages.filter { pdfSet.contains($0.id) }.map {
                RectD(x: $0.originX ?? 0.0, y: $0.originY ?? 0.0, width: $0.width, height: $0.height)
            })
        }
        if let first = rects.first {
            lassoSelectionRect = rects.dropFirst().reduce(first) { $0.union($1) }
        } else {
            lassoSelectionRect = .zero
            lassoSelectionPolygon.removeAll()
        }
    }

    private func commitSplitLassoTranslation() {
        var d = lassoDragTranslationCanvas
        if document.layoutMode != .whiteboard {
            d = clampedSplitLassoDropTranslation(d)
        }
        guard abs(d.x) > 0.5 || abs(d.y) > 0.5 else {
            lassoDragTranslationCanvas = .zero
            return
        }
        pushSplitUndo()
        var updated = document
        let movedStickerIDs = Set(lassoSelectedStickerIDs)
        let sSet = Set(lassoSelectedStrokeIDs)
        for i in updated.strokes.indices where sSet.contains(updated.strokes[i].id) {
            for j in updated.strokes[i].segments.indices {
                updated.strokes[i].segments[j].p0 = updated.strokes[i].segments[j].p0 + d
                updated.strokes[i].segments[j].cp1 = updated.strokes[i].segments[j].cp1 + d
                updated.strokes[i].segments[j].cp2 = updated.strokes[i].segments[j].cp2 + d
                updated.strokes[i].segments[j].p1 = updated.strokes[i].segments[j].p1 + d
            }
            updated.strokes[i].recomputeBounds()
            let strokeBounds = updated.strokes[i].bounds
            updated.strokes[i].pageIndex = splitPageIndex(at: Vec2(strokeBounds.midX, strokeBounds.midY))
            StickerMiniCanvasAttachmentHelper.attachStrokeIfEligible(
                &updated.strokes[i],
                in: updated.stickers,
                layoutMode: updated.layoutMode,
                excluding: movedStickerIDs
            )
        }
        let shSet = Set(lassoSelectedShapeIDs)
        for i in updated.shapes.indices where shSet.contains(updated.shapes[i].id) && !updated.shapes[i].isLocked {
            updated.shapes[i].rect.x += d.x; updated.shapes[i].rect.y += d.y
            if let ls = updated.shapes[i].lineStart, let le = updated.shapes[i].lineEnd {
                updated.shapes[i].lineStart = ls + d; updated.shapes[i].lineEnd = le + d
            }
            if let cp = updated.shapes[i].controlPoint { updated.shapes[i].controlPoint = cp + d }
            for eIdx in updated.shapes[i].erasedPaths.indices {
                updated.shapes[i].erasedPaths[eIdx].points = updated.shapes[i].erasedPaths[eIdx].points.map { $0 + d }
            }
            updated.shapes[i].pageIndex = splitPageIndex(at: Vec2(updated.shapes[i].rect.midX, updated.shapes[i].rect.midY))
            StickerMiniCanvasAttachmentHelper.attachShapeIfEligible(
                &updated.shapes[i],
                in: updated.stickers,
                layoutMode: updated.layoutMode,
                excluding: movedStickerIDs
            )
        }
        let tbSet = Set(lassoSelectedTextBoxIDs)
        for i in updated.textBoxes.indices where tbSet.contains(updated.textBoxes[i].id) && !updated.textBoxes[i].isLocked {
            updated.textBoxes[i].rect.x += d.x; updated.textBoxes[i].rect.y += d.y
            updated.textBoxes[i].pageIndex = splitPageIndex(at: Vec2(updated.textBoxes[i].rect.midX, updated.textBoxes[i].rect.midY))
            StickerMiniCanvasAttachmentHelper.attachTextBoxIfEligible(
                &updated.textBoxes[i],
                in: updated.stickers,
                inkZOrder: updated.inkZOrder,
                layoutMode: updated.layoutMode,
                excluding: movedStickerIDs
            )
        }
        let imSet = Set(lassoSelectedImageIDs)
        for i in updated.images.indices where imSet.contains(updated.images[i].id) {
            updated.images[i].rect.x += d.x; updated.images[i].rect.y += d.y
            updated.images[i].pageIndex = splitPageIndex(at: Vec2(updated.images[i].rect.midX, updated.images[i].rect.midY))
        }
        let stSet = Set(lassoSelectedStickerIDs)
        for i in updated.stickers.indices where stSet.contains(updated.stickers[i].id) && !updated.stickers[i].isLocked {
            updated.stickers[i].rect.x += d.x; updated.stickers[i].rect.y += d.y
            updated.stickers[i].pageIndex = splitPageIndex(at: Vec2(updated.stickers[i].rect.midX, updated.stickers[i].rect.midY))
        }
        let mSet = Set(lassoSelectedMediaIDs)
        for i in updated.mediaEmbeds.indices where mSet.contains(updated.mediaEmbeds[i].id) && !updated.mediaEmbeds[i].isLocked {
            updated.mediaEmbeds[i].rect.x += d.x; updated.mediaEmbeds[i].rect.y += d.y
            updated.mediaEmbeds[i].pageIndex = splitPageIndex(at: Vec2(updated.mediaEmbeds[i].rect.midX, updated.mediaEmbeds[i].rect.midY))
        }
        let tpSet = Set(lassoSelectedTapeIDs)
        for i in updated.tapes.indices where tpSet.contains(updated.tapes[i].id) {
            updated.tapes[i].start = updated.tapes[i].start + d
            updated.tapes[i].end = updated.tapes[i].end + d
            updated.tapes[i].points = updated.tapes[i].points.map { $0 + d }
            let tapeMid = (updated.tapes[i].start + updated.tapes[i].end) * 0.5
            updated.tapes[i].pageIndex = splitPageIndex(at: tapeMid)
        }
        let mmSet = Set(lassoSelectedMindMapIDs)
        for i in updated.mindMaps.indices where mmSet.contains(updated.mindMaps[i].id) && !updated.mindMaps[i].isLocked {
            for j in updated.mindMaps[i].nodes.indices {
                updated.mindMaps[i].nodes[j].position = updated.mindMaps[i].nodes[j].position + d
            }
            if let firstNode = updated.mindMaps[i].nodes.first {
                updated.mindMaps[i].pageIndex = splitPageIndex(at: firstNode.position)
            }
        }
        let pinSet = Set(lassoSelectedPinIDs)
        for i in updated.pins.indices where pinSet.contains(updated.pins[i].id) {
            updated.pins[i].position = updated.pins[i].position + d
            updated.pins[i].pageIndex = splitPageIndex(at: updated.pins[i].position)
        }
        let tableSet = Set(lassoSelectedTableIDs)
        for i in updated.tables.indices where tableSet.contains(updated.tables[i].id) && !updated.tables[i].isLocked {
            updated.tables[i].rect.x += d.x
            updated.tables[i].rect.y += d.y
            updated.tables[i].pageIndex = splitPageIndex(at: Vec2(updated.tables[i].rect.midX, updated.tables[i].rect.midY))
        }
        if updated.layoutMode == .whiteboard && !lassoSelectedPDFPageIDs.isEmpty {
            let pdfSet = Set(lassoSelectedPDFPageIDs)
            for i in updated.pages.indices where pdfSet.contains(updated.pages[i].id) && updated.pages[i].pdfAssetFilename != nil {
                updated.pages[i].originX = (updated.pages[i].originX ?? 0.0) + d.x
                updated.pages[i].originY = (updated.pages[i].originY ?? 0.0) + d.y
            }
        }
        updated.modifiedAt = Date()
        document = updated
        lassoSelectionRect.x += d.x
        lassoSelectionRect.y += d.y
        if !lassoSelectionPolygon.isEmpty {
            lassoSelectionPolygon = lassoSelectionPolygon.map { $0 + d }
        }
        lassoDragTranslationCanvas = .zero
        spatialIndex.rebuild(from: updated.strokes)
        onSaveDebounced(updated)
    }

    private func selectSplitGroupAsLasso(_ groupID: UUID) {
        let sel = CanvasSelectionTransforms.selectionForGroupIDs([groupID], in: document)
        guard !sel.isEmpty else { return }
        clearLassoSelection()
        tappedSelection = nil
        editingTextBoxID = nil
        selectedTableID = nil
        editingTableCell = nil
        selectedMindMapNodeRef = nil
        editingPinID = nil
        lassoSelectedStrokeIDs = Array(sel.strokes)
        lassoSelectedShapeIDs = Array(sel.shapes)
        lassoSelectedTextBoxIDs = Array(sel.textBoxes)
        lassoSelectedImageIDs = Array(sel.images)
        lassoSelectedStickerIDs = Array(sel.stickers)
        lassoSelectedMediaIDs = Array(sel.mediaEmbeds)
        lassoSelectedTapeIDs = Array(sel.tapes)
        lassoSelectedMindMapIDs = Array(sel.mindMaps)
        lassoSelectedPinIDs = Array(sel.pins)
        lassoSelectedTableIDs = Array(sel.tables)
        lassoSelectedPDFPageIDs = Array(sel.whiteboardPDFPages)
        lassoSelectionPolygon = []
        recomputeSplitLassoBounds()
    }

    private func groupSplitLassoSelection() {
        let sel = splitSelectionSets
        guard sel.count >= 2 else { return }
        pushSplitUndo()
        var updated = document
        CanvasSelectionTransforms.assignGroupID(UUID(), to: sel, in: &updated)
        updated.modifiedAt = Date()
        document = updated
        onSaveDebounced(updated)
        onToast("Grouped objects")
    }

    private func ungroupSplitLassoSelection() {
        let sel = splitSelectionSets
        let gIDs = CanvasSelectionTransforms.distinctGroupIDs(in: document, selection: sel)
        guard !gIDs.isEmpty else { return }
        let fullSel = CanvasSelectionTransforms.selectionForGroupIDs(gIDs, in: document)
        pushSplitUndo()
        var updated = document
        CanvasSelectionTransforms.assignGroupID(nil, to: fullSel, in: &updated)
        updated.modifiedAt = Date()
        document = updated
        onSaveDebounced(updated)
        onToast("Ungrouped")
    }

    private func duplicateSplitLassoSelection() {
        pushSplitUndo()
        let off = Vec2(24, 24)
        var updated = document
        var stickerIDMap: [UUID: UUID] = [:]
        var groupIDMap: [UUID: UUID] = [:]
        func remappedGroup(_ gid: UUID?) -> UUID? {
            guard let gid else { return nil }
            if let existing = groupIDMap[gid] { return existing }
            let fresh = UUID()
            groupIDMap[gid] = fresh
            return fresh
        }

        var newSt: [UUID] = []
        let stSet = Set(lassoSelectedStickerIDs)
        for var st in updated.stickers where stSet.contains(st.id) {
            let oldID = st.id
            st.id = UUID()
            st.groupID = remappedGroup(st.groupID)
            stickerIDMap[oldID] = st.id
            st.rect.x += off.x; st.rect.y += off.y
            st.isLocked = false
            updated.stickers.append(st)
            newSt.append(st.id)
        }
        var newS: [UUID] = []
        let sSet = Set(lassoSelectedStrokeIDs)
        for var st in updated.strokes where sSet.contains(st.id) {
            st.id = UUID()
            st.groupID = remappedGroup(st.groupID)
            st.parentStickerID = st.parentStickerID.flatMap { stickerIDMap[$0] }
            for j in st.segments.indices {
                st.segments[j].p0 = st.segments[j].p0 + off
                st.segments[j].cp1 = st.segments[j].cp1 + off
                st.segments[j].cp2 = st.segments[j].cp2 + off
                st.segments[j].p1 = st.segments[j].p1 + off
            }
            st.recomputeBounds()
            updated.strokes.append(st)
            newS.append(st.id)
        }
        var newSh: [UUID] = []
        let shSet = Set(lassoSelectedShapeIDs)
        for var sh in updated.shapes where shSet.contains(sh.id) {
            sh.id = UUID()
            sh.groupID = remappedGroup(sh.groupID)
            sh.parentStickerID = sh.parentStickerID.flatMap { stickerIDMap[$0] }
            sh.rect.x += off.x; sh.rect.y += off.y
            if let ls = sh.lineStart, let le = sh.lineEnd { sh.lineStart = ls + off; sh.lineEnd = le + off }
            if let cp = sh.controlPoint { sh.controlPoint = cp + off }
            updated.shapes.append(sh); newSh.append(sh.id)
        }
        var newTb: [UUID] = []
        let tbSet = Set(lassoSelectedTextBoxIDs)
        for var tb in updated.textBoxes where tbSet.contains(tb.id) {
            tb.id = UUID()
            tb.groupID = remappedGroup(tb.groupID)
            tb.parentStickerID = tb.parentStickerID.flatMap { stickerIDMap[$0] }
            tb.rect.x += off.x; tb.rect.y += off.y
            tb.isLocked = false
            updated.textBoxes.append(tb); newTb.append(tb.id)
        }
        var newIm: [UUID] = []
        let imSet = Set(lassoSelectedImageIDs)
        for var im in updated.images where imSet.contains(im.id) {
            im.id = UUID()
            im.groupID = remappedGroup(im.groupID)
            im.rect.x += off.x; im.rect.y += off.y
            updated.images.append(im); newIm.append(im.id)
        }
        var newM: [UUID] = []
        let mSet = Set(lassoSelectedMediaIDs)
        for var m in updated.mediaEmbeds where mSet.contains(m.id) {
            m.id = UUID()
            m.groupID = remappedGroup(m.groupID)
            m.rect.x += off.x; m.rect.y += off.y
            m.isLocked = false
            updated.mediaEmbeds.append(m); newM.append(m.id)
        }
        var newTp: [UUID] = []
        let tpSet = Set(lassoSelectedTapeIDs)
        for var tp in updated.tapes where tpSet.contains(tp.id) {
            tp.id = UUID()
            tp.groupID = remappedGroup(tp.groupID)
            tp.start = tp.start + off
            tp.end = tp.end + off
            tp.points = tp.points.map { $0 + off }
            updated.tapes.append(tp); newTp.append(tp.id)
        }
        var newMM: [UUID] = []
        let mmSet = Set(lassoSelectedMindMapIDs)
        for var mm in updated.mindMaps where mmSet.contains(mm.id) {
            mm.id = UUID()
            mm.groupID = remappedGroup(mm.groupID)
            var nodeMap: [UUID: UUID] = [:]
            for n in mm.nodes { nodeMap[n.id] = UUID() }
            for i in mm.nodes.indices {
                mm.nodes[i].id = nodeMap[mm.nodes[i].id] ?? UUID()
                mm.nodes[i].parentId = mm.nodes[i].parentId.flatMap { nodeMap[$0] }
                mm.nodes[i].position = mm.nodes[i].position + off
            }
            mm.isLocked = false
            updated.mindMaps.append(mm); newMM.append(mm.id)
        }
        var newPin: [UUID] = []
        let pSet = Set(lassoSelectedPinIDs)
        for var pin in updated.pins where pSet.contains(pin.id) {
            pin.id = UUID()
            pin.groupID = remappedGroup(pin.groupID)
            pin.position = pin.position + off
            updated.pins.append(pin); newPin.append(pin.id)
        }
        lassoSelectedStrokeIDs = newS
        lassoSelectedShapeIDs = newSh
        lassoSelectedTextBoxIDs = newTb
        lassoSelectedImageIDs = newIm
        lassoSelectedStickerIDs = newSt
        lassoSelectedMediaIDs = newM
        lassoSelectedTapeIDs = newTp
        lassoSelectedMindMapIDs = newMM
        lassoSelectedPinIDs = newPin
        lassoSelectionPolygon.removeAll()
        updated.modifiedAt = Date()
        document = updated
        recomputeSplitLassoBounds()
        spatialIndex.rebuild(from: updated.strokes)
        onSaveDebounced(updated)
    }

    private func deleteSplitLassoSelection() {
        pushSplitUndo()
        var updated = document
        let sSet = Set(lassoSelectedStrokeIDs)
        let shSet = Set(lassoSelectedShapeIDs)
        let tbSet = Set(lassoSelectedTextBoxIDs)
        let imSet = Set(lassoSelectedImageIDs)
        let stSet = Set(lassoSelectedStickerIDs)
        let mSet = Set(lassoSelectedMediaIDs)
        let tpSet = Set(lassoSelectedTapeIDs)
        let mmSet = Set(lassoSelectedMindMapIDs)
        let pinSet = Set(lassoSelectedPinIDs)
        let tableSet = Set(lassoSelectedTableIDs)
        let pdfSet = Set(lassoSelectedPDFPageIDs)
        updated.strokes.removeAll { sSet.contains($0.id) }
        updated.shapes.removeAll { shSet.contains($0.id) }
        updated.textBoxes.removeAll { tbSet.contains($0.id) }
        updated.images.removeAll { imSet.contains($0.id) }
        updated.stickers.removeAll { stSet.contains($0.id) }
        if !mSet.isEmpty {
            NotificationCenter.default.post(name: .veritasStopMediaEmbed, object: mSet)
        }
        updated.mediaEmbeds.removeAll { mSet.contains($0.id) }
        updated.tapes.removeAll { tpSet.contains($0.id) }
        updated.mindMaps.removeAll { mmSet.contains($0.id) }
        updated.pins.removeAll { pinSet.contains($0.id) }
        updated.tables.removeAll { tableSet.contains($0.id) }
        if let eid = editingPinID, pinSet.contains(eid) {
            editingPinID = nil
        }
        if let tid = selectedTableID, tableSet.contains(tid) {
            selectedTableID = nil
            editingTableCell = nil
        }
        if updated.layoutMode == .whiteboard && !pdfSet.isEmpty {
            updated.pages.removeAll { pdfSet.contains($0.id) && $0.pdfAssetFilename != nil }
            for i in updated.pages.indices { updated.pages[i].index = i }
            ocrIndexer.removeNotePagesFrom(noteID: updated.id, startingAt: updated.pages.count)
        }
        clearLassoSelection()
        splitHighlightedHitRect = nil
        splitPdfWordSelection = nil
        updated.modifiedAt = Date()
        document = updated
        spatialIndex.rebuild(from: updated.strokes)
        onSaveDebounced(updated)
    }

    @ViewBuilder
    private var splitDeepLinkJumpBadgesOverlay: some View {
        let shiftedImages = Set(lassoSelectedImageIDs)
        let shiftedBoxes = Set(lassoSelectedTextBoxIDs)
        ForEach(document.images.filter { $0.deepLinkSource != nil }, id: \.id) { img in
            if let link = img.deepLinkSource {
                let moving = shiftedImages.contains(img.id)
                let dx = moving ? lassoDragTranslationCanvas.x : 0
                let dy = moving ? lassoDragTranslationCanvas.y : 0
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
        ForEach(document.textBoxes.filter { $0.deepLinkSource != nil }, id: \.id) { box in
            if let link = box.deepLinkSource {
                let moving = shiftedBoxes.contains(box.id)
                let dx = moving ? lassoDragTranslationCanvas.x : 0
                let dy = moving ? lassoDragTranslationCanvas.y : 0
                let tl = viewport.canvasToView(Vec2(box.rect.x + dx, box.rect.y + dy))
                let w = max(32, CGFloat(box.rect.width) * viewport.zoom)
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

    private func pullExcerptFromSplit(kind: VeritasExcerptPullKind) {
        let pageIdx: Int
        let rect: RectD
        if let pdfReg = splitLassoPDFRegion {
            pageIdx = pdfReg.pageIndex
            rect = pdfReg.canvasRect
        } else if lassoSelectionRect.width >= 10 && lassoSelectionRect.height >= 10 {
            rect = lassoSelectionRect
            pageIdx = splitPageIndex(at: Vec2(rect.midX, rect.midY))
        } else {
            return
        }
        onPullExcerptToOtherPane(kind, pageIdx, rect)
        clearLassoSelection()
    }

    private func copySplitExcerptToClipboard(
        kind: VeritasExcerptPullKind,
        explicitRect: RectD? = nil,
        explicitPageIndex: Int? = nil,
        explicitText: String? = nil,
        explicitImageFilename: String? = nil
    ) {
        let srcPageIdx: Int
        let srcRect: RectD
        if let r = explicitRect {
            srcRect = r
            srcPageIdx = explicitPageIndex ?? splitPageIndex(at: Vec2(r.midX, r.midY))
        } else if let reg = splitLassoPDFRegion {
            srcPageIdx = reg.pageIndex
            srcRect = reg.canvasRect
        } else if lassoSelectionRect.width >= 10 && lassoSelectionRect.height >= 10 {
            srcRect = lassoSelectionRect
            srcPageIdx = splitPageIndex(at: Vec2(srcRect.midX, srcRect.midY))
        } else {
            return
        }
        guard let payload = VeritasDeepLinkExcerptHelper.makePayload(
            kind: kind,
            from: document,
            sourceAssetDir: assetDirectory,
            pageIndex: srcPageIdx,
            canvasRect: srcRect,
            contentMatchesTheme: contentMatchesTheme,
            selectedTextBoxIDs: Set(lassoSelectedTextBoxIDs),
            explicitText: explicitText,
            explicitImageFilename: explicitImageFilename,
            store: store
        ) else {
            onToast("Could not capture excerpt")
            return
        }
        VeritasEditorClipboard.shared.linkedExcerptPayload = payload
        if let txt = payload.text, !txt.isEmpty {
            UIPasteboard.general.string = txt
        }
        onToast("Copied linked excerpt")
    }

    private func pasteLinkedExcerptInSplit(at canvasPt: Vec2) {
        guard let payload = VeritasEditorClipboard.shared.linkedExcerptPayload else { return }
        pushSplitUndo()
        var updated = document
        let ok = VeritasDeepLinkExcerptHelper.insertPayload(
            payload,
            into: &updated,
            targetStore: store,
            preferredCanvasDropPoint: canvasPt,
            preferredCursorY: VeritasEditorClipboard.shared.lastTextDocCursorYByDocID[updated.id]
        )
        if ok {
            document = updated
            onSaveDebounced(updated)
            refreshSplitBacklinks()
            onToast("Pasted linked excerpt")
        }
    }

    private func applySplitSingleSelectionRect(_ sel: TappedSelection, candidate: RectD, snapToPageBounds: Bool = false) {
        var updated = document
        let resolvedRect: RectD
        let resolvedPageIndex: Int
        if snapToPageBounds {
            let clamped = splitClampedEmbedRect(candidate)
            resolvedRect = clamped.rect
            resolvedPageIndex = clamped.pageIndex
        } else {
            resolvedRect = splitClampedLiveCrossPageRect(candidate)
            resolvedPageIndex = splitPageIndex(at: Vec2(resolvedRect.midX, resolvedRect.midY))
        }
        switch sel {
        case .shape(let id):
            if let i = updated.shapes.firstIndex(where: { $0.id == id && !$0.isLocked }) {
                updated.shapes[i].rect = resolvedRect
                updated.shapes[i].pageIndex = resolvedPageIndex
            }
        case .textBox(let id):
            if let i = updated.textBoxes.firstIndex(where: { $0.id == id && !$0.isLocked }) {
                updated.textBoxes[i].rect = resolvedRect
                updated.textBoxes[i].pageIndex = resolvedPageIndex
            }
        case .image(let id):
            if let i = updated.images.firstIndex(where: { $0.id == id }) {
                updated.images[i].rect = resolvedRect
                updated.images[i].pageIndex = resolvedPageIndex
            }
        case .sticker(let id):
            if let i = updated.stickers.firstIndex(where: { $0.id == id && !$0.isLocked }) {
                updated.stickers[i].rect = resolvedRect
                updated.stickers[i].pageIndex = resolvedPageIndex
            }
        case .media(let id):
            if let i = updated.mediaEmbeds.firstIndex(where: { $0.id == id && !$0.isLocked }) {
                updated.mediaEmbeds[i].rect = resolvedRect
                updated.mediaEmbeds[i].pageIndex = resolvedPageIndex
            }
        case .pdf(let id):
            if updated.layoutMode == .whiteboard,
               let i = updated.pages.firstIndex(where: { $0.id == id }) {
                updated.pages[i].originX = candidate.x
                updated.pages[i].originY = candidate.y
            }
        }
        document = updated
    }

    private func refreshSplitBacklinks() {
        let targetNoteID = document.id
        let storeRef = store
        DispatchQueue.global(qos: .userInitiated).async {
            let loaded = storeRef.loadBacklinks(forNoteID: targetNoteID)
            DispatchQueue.main.async {
                if self.document.id == targetNoteID {
                    self.splitBacklinksByPage = loaded
                }
            }
        }
    }

    private func splitJumpToSearchTarget(pageIndex: Int, normRect: RectD, paneSize: CGSize) {
        splitHighlightedHitRect = (pageIndex, normRect)
        let pRect = PDFAndExportManager.pageCanvasRect(in: document, pageIndex: pageIndex)
        let rect = RectD(
            x: pRect.x + normRect.x * pRect.width,
            y: pRect.y + normRect.y * pRect.height,
            width: max(24.0, normRect.width * pRect.width),
            height: max(16.0, normRect.height * pRect.height)
        )
        let safeW = max(320.0, paneSize.width)
        let safeH = max(320.0, paneSize.height)
        let targetZoom = max(viewport.zoom, 1.1)
        withAnimation(.easeOut(duration: 0.24)) {
            viewport = CanvasViewportTransform(
                offset: CGPoint(
                    x: safeW * 0.5 - CGFloat(rect.midX) * targetZoom,
                    y: safeH * 0.45 - CGFloat(rect.midY) * targetZoom
                ),
                zoom: targetZoom
            )
        }
    }

    private func clearLassoSelection() {
        splitLassoPDFRegion = nil
        lassoSelectedStrokeIDs.removeAll()
        lassoSelectedShapeIDs.removeAll()
        lassoSelectedTextBoxIDs.removeAll()
        lassoSelectedImageIDs.removeAll()
        lassoSelectedStickerIDs.removeAll()
        lassoSelectedMediaIDs.removeAll()
        lassoSelectedTapeIDs.removeAll()
        lassoSelectedMindMapIDs.removeAll()
        lassoSelectedPinIDs.removeAll()
        lassoSelectedTableIDs.removeAll()
        lassoSelectedPDFPageIDs.removeAll()
        lassoSelectionPolygon.removeAll()
        lassoSelectionRect = .zero
        lassoDragTranslationCanvas = .zero
        alignmentKeyObjectID = nil
    }

    private func performSplitUndo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(document)
        trimUndoHistory(&redoStack, estimatedBytes: veritasEstimatedUndoBytes)
        document = prev
        clearLassoSelection()
        tappedSelection = nil
        editingTextBoxID = nil
        selectedTableID = nil
        editingTableCell = nil
        selectedMindMapNodeRef = nil
        editingPinID = nil
        spatialIndex.rebuild(from: prev.strokes)
        syncExternalUndoState()
        onSaveDebounced(prev)
        onToast("Undo")
    }

    private func performSplitRedo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(document)
        trimUndoHistory(&undoStack, estimatedBytes: veritasEstimatedUndoBytes)
        document = next
        clearLassoSelection()
        tappedSelection = nil
        editingTextBoxID = nil
        selectedTableID = nil
        editingTableCell = nil
        selectedMindMapNodeRef = nil
        editingPinID = nil
        spatialIndex.rebuild(from: next.strokes)
        syncExternalUndoState()
        onSaveDebounced(next)
        onToast("Redo")
    }

    private func syncExternalUndoState() {
        canUndoExternal = !undoStack.isEmpty
        canRedoExternal = !redoStack.isEmpty
    }

    private func pushSplitUndo() {
        undoStack.append(document)
        trimUndoHistory(&undoStack, estimatedBytes: veritasEstimatedUndoBytes)
        redoStack.removeAll()
        syncExternalUndoState()
    }

    /// Rolls this pane's document back to the snapshot captured when the (finger)
    /// erase gesture began, discarding that gesture's undo entry. Used when a
    /// long-press interrupts a stationary erase hold to summon the menu.
    private func revertSplitEraseGesture() {
        activeShapeMasks.removeAll()
        guard hasPushedEraseUndo, didEraseMutate, let previous = undoStack.last else {
            hasPushedEraseUndo = false
            didEraseMutate = false
            return
        }
        undoStack.removeLast()
        document = previous
        spatialIndex.rebuild(from: previous.strokes)
        syncExternalUndoState()
        onSaveDebounced(previous)
        hasPushedEraseUndo = false
        didEraseMutate = false
    }
}

// MARK: - Helper Sheets (Templates, Audio Transcripts, Pickers, Share)

private struct PaperTemplateConfigSheet: View {
    @Binding var document: VeritasDocument
    let palette: VeritasThemePalette
    @Environment(\.dismiss) private var dismiss

    private let colorCols = Array(repeating: GridItem(.adaptive(minimum: 56), spacing: 10), count: 4)

    var body: some View {
        NavigationStack {
            Form {
                Section("Live Preview") {
                    HStack {
                        Spacer()
                        GeometryReader { geo in
                            Canvas { ctx, size in
                                let r = CGRect(origin: .zero, size: size)
                                let bg = document.paperColor.lightColor
                                ctx.fill(Path(r), with: .color(Color(rgba: bg)))
                                PaperCanvasUnderlayView.drawThumbnailPattern(
                                    in: &ctx,
                                    rect: r,
                                    pattern: document.paperPattern,
                                    isDark: document.paperColor.isDarkPaper
                                )
                            }
                            .frame(width: geo.size.width, height: geo.size.height)
                        }
                        .frame(width: 170, height: 210)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(palette.cardBorder, lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                        Spacer()
                    }
                    .listRowBackground(Color.clear)
                }

                Section("Paper Theme") {
                    LazyVGrid(columns: colorCols, spacing: 10) {
                        ForEach(PaperThemeColor.allCases, id: \.self) { tone in
                            let selected = document.paperColor == tone
                            Button {
                                document.paperColor = tone
                                document.modifiedAt = Date()
                            } label: {
                                VStack(spacing: 4) {
                                    Circle()
                                        .fill(Color(rgba: tone.lightColor))
                                        .frame(width: 32, height: 32)
                                        .overlay(
                                            Circle().stroke(
                                                selected ? palette.accentBlue : Color.gray.opacity(0.35),
                                                lineWidth: selected ? 3 : 1
                                            )
                                        )
                                    Text(tone.displayName)
                                        .font(.caption2.weight(selected ? .bold : .regular))
                                        .foregroundStyle(palette.primaryText)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section("Paper Pattern") {
                    Picker("Pattern", selection: $document.paperPattern) {
                        Text("Blank").tag(PaperTemplatePattern.blank)
                        Text("Small Dots").tag(PaperTemplatePattern.dotsSmall)
                        Text("Medium Dots").tag(PaperTemplatePattern.dotsMedium)
                        Text("Narrow Ruled").tag(PaperTemplatePattern.linesNarrow)
                        Text("College Ruled").tag(PaperTemplatePattern.linesCollege)
                        Text("Wide Ruled").tag(PaperTemplatePattern.linesWide)
                        Text("Small Grid").tag(PaperTemplatePattern.gridSmall)
                        Text("Engineering Grid").tag(PaperTemplatePattern.gridEngineering)
                        Text("Cornell").tag(PaperTemplatePattern.cornell)
                        Text("Isometric").tag(PaperTemplatePattern.isometric)
                        Text("Music Staff").tag(PaperTemplatePattern.music)
                        Text("Checklist").tag(PaperTemplatePattern.checklist)
                        Text("Penmanship").tag(PaperTemplatePattern.penmanship)
                        Text("Day Planner").tag(PaperTemplatePattern.dayPlanner)
                        Text("Week Planner").tag(PaperTemplatePattern.weekPlanner)
                        Text("Storyboard").tag(PaperTemplatePattern.storyboard)
                    }
                }

                Section("Paper Size") {
                    if document.layoutMode == .whiteboard {
                        LabeledContent("Paper Size") {
                            Label("Infinite Whiteboard (Locked)", systemImage: "lock.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Picker("Paper Size", selection: $document.paperSize) {
                            Text("US Letter").tag(PaperSizePreset.letter)
                            Text("US Legal").tag(PaperSizePreset.legal)
                            Text("Tabloid").tag(PaperSizePreset.tabloid)
                            Text("A4").tag(PaperSizePreset.a4)
                            Text("A5").tag(PaperSizePreset.a5)
                            Text("A3").tag(PaperSizePreset.a3)
                            Text("Widescreen 16:9").tag(PaperSizePreset.widescreen)
                        }
                    }
                }

                Section("Text & Margins") {
                    Toggle("Narrow Margins", isOn: $document.narrowMargins)
                    Picker("Default Font", selection: $document.defaultFontFamily) {
                        ForEach(["Inter"] + UIFont.familyNames.sorted(), id: \.self) { fam in
                            Text(fam).tag(fam)
                        }
                    }
                    Picker("Handwriting Language", selection: $document.handwritingLanguage) {
                        Text("English (US)").tag("en_US")
                        Text("English (UK)").tag("en_GB")
                        Text("Hindi (Devanagari)").tag("hi_IN")
                        Text("Hinglish (English + India)").tag("en_IN")
                        Text("Arabic").tag("ar_SA")
                        Text("Hebrew").tag("he_IL")
                        Text("Spanish").tag("es_ES")
                        Text("French").tag("fr_FR")
                        Text("German").tag("de_DE")
                        Text("Japanese").tag("ja_JP")
                        Text("Chinese (Simplified)").tag("zh_Hans")
                    }
                }
            }
            .navigationTitle("Templates & Paper")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(palette.isDark ? .dark : .light)
    }
}

private struct AudioRecordingsSheet: View {
    @Binding var document: VeritasDocument
    let assetDirectory: URL
    @ObservedObject var audioManager: AudioSyncManager
    let palette: VeritasThemePalette
    var onSave: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var transcriptionLangCode: String = "auto"

    var body: some View {
        NavigationStack {
            List {
                if audioManager.durationSeconds > 0 {
                    Section("Playback & Scrubbing") {
                        VStack(spacing: 8) {
                            Slider(
                                value: Binding(
                                    get: { audioManager.currentTimeSeconds },
                                    set: { audioManager.seek(to: $0) }
                                ),
                                in: 0...max(audioManager.durationSeconds, 0.1)
                            )
                            HStack {
                                Text(formatTime(audioManager.currentTimeSeconds))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.secondaryText)
                                Spacer()
                                Button { audioManager.skip(by: -15) } label: {
                                    Image(systemName: "gobackward.15")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Button {
                                    if let url = audioManager.activeTrackURL ?? document.audioTracks.first.map({ PDFAndExportManager.resolveAssetURL(filename: $0.filename, assetDirectory: assetDirectory) }) {
                                        audioManager.playOrPause(url: url)
                                    }
                                } label: {
                                    Image(systemName: audioManager.isPlaying ? "pause.fill" : "play.fill")
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button { audioManager.skip(by: 15) } label: {
                                    Image(systemName: "goforward.15")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                Spacer()
                                Text(formatTime(audioManager.durationSeconds))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(palette.secondaryText)
                            }
                            HStack(spacing: 6) {
                                Text("Speed:")
                                    .font(.caption)
                                    .foregroundStyle(palette.secondaryText)
                                ForEach([Float(0.5), 1.0, 1.25, 1.5, 2.0], id: \.self) { rate in
                                    Button(String(format: "%.2gx", rate)) {
                                        audioManager.setPlaybackRate(rate)
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .buttonStyle(.bordered)
                                    .tint(abs(audioManager.playbackRate - rate) < 0.05 ? palette.accentBlue : Color.secondary)
                                    .controlSize(.mini)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if let err = audioManager.lastError {
                    Section {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                Section("Speech Language & Transcription") {
                    Picker("Language", selection: $transcriptionLangCode) {
                        Text("Auto (Note Default)").tag("auto")
                        Text("English (US)").tag("en-US")
                        Text("Hindi (हिन्दी)").tag("hi-IN")
                        Text("Hinglish (Eng + Hindi)").tag("hi-Latn")
                    }
                }

                Section("Recordings (\(document.audioTracks.count))") {
                    ForEach(document.audioTracks.indices, id: \.self) { idx in
                        let track = document.audioTracks[idx]
                        let fileURL = PDFAndExportManager.resolveAssetURL(filename: track.filename, assetDirectory: assetDirectory)
                        let isActiveTrack = audioManager.activeTrackURL == fileURL
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Button {
                                    audioManager.playOrPause(url: fileURL)
                                } label: {
                                    Image(systemName: (isActiveTrack && audioManager.isPlaying) ? "pause.circle.fill" : "play.circle.fill")
                                        .font(.title2)
                                        .foregroundStyle(palette.accentBlue)
                                }
                                VStack(alignment: .leading) {
                                    Text(track.filename).font(.subheadline.weight(.semibold))
                                    Text("\(Int(track.durationSeconds))s recorded")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    Task {
                                        let chosenLocale = transcriptionLangCode == "auto"
                                            ? document.handwritingLanguage
                                            : transcriptionLangCode
                                        let segs = await audioManager.transcribeOnDevice(
                                            url: fileURL,
                                            localeIdentifier: chosenLocale
                                        )
                                        if idx < document.audioTracks.count {
                                            document.audioTracks[idx].transcriptSegments = segs
                                            onSave()
                                        }
                                    }
                                } label: {
                                    if audioManager.isTranscribing {
                                        ProgressView().controlSize(.mini)
                                    } else {
                                        Text("Transcribe Offline")
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(audioManager.isTranscribing)
                            }

                            if !track.transcriptSegments.isEmpty {
                                Divider()
                                ForEach(track.transcriptSegments, id: \.startSeconds) { seg in
                                    let isSpokenNow = isActiveTrack && audioManager.isPlaying
                                        && audioManager.currentTimeSeconds >= seg.startSeconds
                                        && audioManager.currentTimeSeconds <= max(seg.endSeconds, seg.startSeconds + 0.5)
                                    Button {
                                        audioManager.playOrPause(url: fileURL, seekTo: seg.startSeconds)
                                    } label: {
                                        HStack(alignment: .top, spacing: 6) {
                                            Text(formatTime(seg.startSeconds))
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(isSpokenNow ? Color.white : Color.blue)
                                            Text(seg.text)
                                                .font(.caption)
                                                .foregroundStyle(isSpokenNow ? Color.white : Color.primary)
                                        }
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 3)
                                        .background(isSpokenNow ? palette.accentBlue : Color.clear, in: RoundedRectangle(cornerRadius: 6))
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                if isActiveTrack { audioManager.stopPlayback() }
                                try? FileManager.default.removeItem(at: fileURL)
                                document.audioTracks.remove(at: idx)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Audio & Transcript")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(palette.isDark ? .dark : .light)
    }

    private func formatTime(_ secs: Double) -> String {
        let s = max(0, Int(secs.rounded()))
        return String(format: "%02d:%02d", s / 60, s % 60)
    }
}

private struct PDFImportDocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first { onPick(first) }
        }
    }
}

private struct ShareURLItem: Identifiable {
    let id = UUID()
    let url: URL
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

private struct PhotoLibraryPickerView: UIViewControllerRepresentable {
    let onSelect: ([UIImage]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> PHPickerViewController {
        var config = PHPickerConfiguration(photoLibrary: .shared())
        config.filter = .images
        config.selectionLimit = 4
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: PHPickerViewController, context: Context) {}

    final class Coordinator: NSObject, PHPickerViewControllerDelegate {
        private final class DataCollector: @unchecked Sendable {
            let lock = NSLock()
            var items: [Data] = []
        }

        let parent: PhotoLibraryPickerView
        init(parent: PhotoLibraryPickerView) { self.parent = parent }

        func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
            guard !results.isEmpty else {
                DispatchQueue.main.async { self.parent.dismiss() }
                return
            }
            let group = DispatchGroup()
            let collector = DataCollector()
            for r in results {
                let provider = r.itemProvider
                if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    group.enter()
                    provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                        if let data {
                            collector.lock.lock()
                            collector.items.append(data)
                            collector.lock.unlock()
                        }
                        group.leave()
                    }
                }
            }
            group.notify(queue: .main) {
                let images = collector.items.compactMap { UIImage(data: $0) }
                if !images.isEmpty {
                    self.parent.onSelect(images)
                }
                self.parent.dismiss()
            }
        }
    }
}

private struct ImageFileDocumentPicker: UIViewControllerRepresentable {
    let onPick: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL) -> Void
        init(onPick: @escaping (URL) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let first = urls.first { onPick(first) }
        }
    }
}

#if canImport(VisionKit) && !targetEnvironment(macCatalyst)
private struct DocumentCameraScannerView: UIViewControllerRepresentable {
    let onScan: ([UIImage]) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let scanner = VNDocumentCameraViewController()
        scanner.delegate = context.coordinator
        return scanner
    }

    func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        let parent: DocumentCameraScannerView
        init(parent: DocumentCameraScannerView) { self.parent = parent }

        func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            parent.dismiss()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            AppLogManager.shared.log(.error, category: "SCAN", "Document scan failed: \(error.localizedDescription)")
            parent.dismiss()
        }

        func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraScan) {
            var imgs: [UIImage] = []
            for idx in 0..<scan.pageCount {
                imgs.append(scan.imageOfPage(at: idx))
            }
            parent.onScan(imgs)
            parent.dismiss()
        }
    }
}
#endif
