import SwiftUI
import UIKit
import DocumentModel
import InkEngineMath

// MARK: - Split View Coordination & Command Routing

/// Identifies which side of the Split View hosts an editor pane.
public enum SplitPaneRole: String, Hashable, CaseIterable, Sendable {
    case primary
    case secondary

    public var opposite: SplitPaneRole {
        self == .primary ? .secondary : .primary
    }

    public var coordinateSpaceName: String {
        "EditorCanvasSpace_\(rawValue)"
    }
}

/// Edge clearances injected by shared unified Split View chrome so per-pane
/// drawers, search bars, audio bars, and scrubbers never slide under toolbars.
public struct PaneChromeInsets: Equatable, Sendable {
    public var top: CGFloat
    public var bottom: CGFloat
    public var leading: CGFloat
    public var trailing: CGFloat

    public init(top: CGFloat = 0, bottom: CGFloat = 0, leading: CGFloat = 0, trailing: CGFloat = 0) {
        self.top = top
        self.bottom = bottom
        self.leading = leading
        self.trailing = trailing
    }

    public static let zero = PaneChromeInsets()
}

/// Published snapshot of per-pane UI/toolbar state observed by shared Split chrome.
public struct PaneToolbarState: Equatable {
    public var docID: UUID = UUID()
    public var canUndo: Bool = false
    public var canRedo: Bool = false
    public var selectedElementCount: Int = 0
    public var alignmentKeyObjectID: UUID? = nil
    public var isKeyObjectAlignmentMode: Bool = false
    public var hasSelectedShape: Bool = false
    public var currentPageIndex: Int = 0
    public var showPageManager: Bool = false
    public var showInNoteSearch: Bool = false
    public var showPinsPanel: Bool = false
    public var backlinksByPage: [Int: [VeritasLibraryStore.VeritasBacklinkReference]] = [:]
    public var viewport: CanvasViewportTransform = CanvasViewportTransform()
    public var paneSize: CGSize = .zero
    public var visibleCanvasCenter: Vec2 = Vec2(306, 396)

    public init() {}
}

/// Live action closures registered by each `VeritasCanvasPaneView` instance so
/// unified Split View chrome routes 100% of commands to the focused pane.
@MainActor
public struct PaneCommandHandlers {
    public var performUndo: (() -> Void)?
    public var performRedo: (() -> Void)?
    public var toggleInNoteSearch: (() -> Void)?
    public var togglePinsPanel: (() -> Void)?
    public var togglePageManager: (() -> Void)?
    public var closePageManager: (() -> Void)?
    public var insertTableAtCenter: (() -> Void)?
    public var chooseTableSize: (() -> Void)?
    var presentCollection: ((CollectionPlacementRequest.Action) -> Void)?
    public var insertMindMapAtCenter: (() -> Void)?
    public var clearAllTapes: (() -> Void)?
    public var clearHandwritingOnly: (() -> Void)?
    public var clearAllCanvas: (() -> Void)?
    public var applyAlignment: ((SelectionAlignmentCommand) -> Void)?
    public var applyDistribute: ((_ horizontal: Bool, _ spacingPoints: Double?) -> Void)?
    public var setAlignmentKeyObject: ((UUID?) -> Void)?
    public var setKeyObjectAlignmentMode: ((Bool) -> Void)?
    public var jumpToPage: ((Int) -> Void)?
    public var jumpToCanvasRect: ((RectD) -> Void)?
    public var jumpToSearchTarget: ((Int, RectD) -> Void)?
    public var jumpToBacklink: ((VeritasLibraryStore.VeritasBacklinkReference) -> Void)?
    public var insertBuiltInSticker: ((VeritasBuiltInSticker) -> Void)?
    public var insertCustomSticker: ((VeritasCustomSticker) -> Void)?
    public var insertMediaEmbed: ((_ kind: MediaEmbedKind, _ title: String, _ urlString: String?, _ assetFilename: String?, _ thumbFilename: String?) -> Void)?
    public var importLocalVideo: ((URL, String) -> Void)?
    public var insertImage: ((UIImage) -> Void)?
    public var importPDF: ((URL) -> Void)?
    public var importBook: ((URL) -> Void)?
    public var sanitizeForReaderOrExport: (() -> VeritasDocument)?
    public var syncAndFlushSave: (() -> Void)?
    public var rebuildSpatialAndSync: (() -> Void)?
    public var centerViewport: ((CGSize) -> Void)?
    public var receiveLinkedExcerptDrop: ((VeritasEditorClipboard.LinkedExcerptPayload, Vec2?) -> Void)?
    public var currentViewport: (() -> CanvasViewportTransform)?
    public var visibleCanvasCenter: (() -> Vec2)?

    public init() {}
}

/// Shared root coordinator bridging focused-pane state, per-pane command handlers,
/// root coordinate frames (for Squeeze Arch Menu & cross-pane drag-and-drop),
/// and live cross-pane excerpt drag banners.
@MainActor
public final class SplitPaneCommandBus: ObservableObject {
    @Published public var stateByRole: [SplitPaneRole: PaneToolbarState] = [:]
    @Published public var crossPaneDragTarget: SplitPaneRole? = nil
    @Published public var crossPaneDragKindLabel: String? = nil

    public var handlersByRole: [SplitPaneRole: PaneCommandHandlers] = [:]
    public var handlerRegistrationIDs: [SplitPaneRole: UUID] = [:]
    public var paneFramesInRoot: [SplitPaneRole: CGRect] = [:]

    /// Monotonic count of actual `stateByRole` mutations. Diagnostic only: lets the pane/editor
    /// breadcrumbs prove whether a re-render storm is being driven by command-bus publishes.
    public private(set) var publishCount: Int = 0

    public static let rootCoordinateSpaceName = "SplitRootCoordinateSpace"

    private var canvasUndoByDocID: [UUID: CanvasPaneUndoHistory] = [:]
    private var textDocUndoByDocID: [UUID: TextDocSessionUndoHistory] = [:]
    private var sessionUndoDocOrder: [UUID] = []
    private static let maxCachedUndoDocuments = 12

    public init() {}

    private func touchSessionUndoDoc(_ docID: UUID) {
        sessionUndoDocOrder.removeAll { $0 == docID }
        sessionUndoDocOrder.append(docID)
        while sessionUndoDocOrder.count > Self.maxCachedUndoDocuments {
            let oldest = sessionUndoDocOrder.removeFirst()
            canvasUndoByDocID.removeValue(forKey: oldest)
            textDocUndoByDocID.removeValue(forKey: oldest)
        }
    }

    public func saveCanvasUndo(for docID: UUID, undoStack: [CanvasUndoEntry], redoStack: [CanvasUndoEntry]) {
        if undoStack.isEmpty && redoStack.isEmpty {
            canvasUndoByDocID.removeValue(forKey: docID)
            return
        }
        canvasUndoByDocID[docID] = CanvasPaneUndoHistory(undoStack: undoStack, redoStack: redoStack)
        touchSessionUndoDoc(docID)
    }

    public func restoreCanvasUndo(for docID: UUID) -> CanvasPaneUndoHistory? {
        canvasUndoByDocID[docID]
    }

    public func saveTextDocUndo(for docID: UUID, history: TextDocSessionUndoHistory) {
        if history.isEmpty {
            textDocUndoByDocID.removeValue(forKey: docID)
            return
        }
        textDocUndoByDocID[docID] = history
        touchSessionUndoDoc(docID)
    }

    public func restoreTextDocUndo(for docID: UUID) -> TextDocSessionUndoHistory? {
        textDocUndoByDocID[docID]
    }

    public func state(for role: SplitPaneRole) -> PaneToolbarState {
        stateByRole[role] ?? PaneToolbarState()
    }

    public func updateState(for role: SplitPaneRole, _ newState: PaneToolbarState) {
        if stateByRole[role] != newState {
            stateByRole[role] = newState
            publishCount &+= 1
        }
    }

    public func handlers(for role: SplitPaneRole) -> PaneCommandHandlers? {
        handlersByRole[role]
    }

    public func setHandlers(for role: SplitPaneRole, _ handlers: PaneCommandHandlers, registrationID: UUID? = nil) {
        handlersByRole[role] = handlers
        if let registrationID {
            handlerRegistrationIDs[role] = registrationID
        }
    }

    public func setPaneFrame(_ frame: CGRect, for role: SplitPaneRole) {
        guard frame.width > 1, frame.height > 1 else { return }
        if paneFramesInRoot[role] != frame {
            paneFramesInRoot[role] = frame
        }
    }

    public func clearPane(_ role: SplitPaneRole, ifDocID docID: UUID? = nil, ifRegistrationID regID: UUID? = nil) {
        if let regID, let activeReg = handlerRegistrationIDs[role], activeReg != regID {
            return
        }
        if let docID, let currentID = stateByRole[role]?.docID, currentID != docID {
            return
        }
        stateByRole.removeValue(forKey: role)
        handlersByRole.removeValue(forKey: role)
        handlerRegistrationIDs.removeValue(forKey: role)
        paneFramesInRoot.removeValue(forKey: role)
        if crossPaneDragTarget == role {
            crossPaneDragTarget = nil
            crossPaneDragKindLabel = nil
        }
    }
}

// MARK: - Undo Budget & Stack Limits

// Procreate/Notability-class history depth. Snapshots are copy-on-write value
// types, so keeping 250 steps mostly retains each array's inline element storage
// while the deep payload (stroke segment buffers, RTF) is shared. Ink-only edits
// use lightweight deltas, so the 250-step cap stays cheap on very large notes,
// and a byte budget trims the oldest entries on structural-heavy documents.
let veritasUndoHistoryLimit = 250
let veritasUndoMemoryBudgetBytes = 128 * 1024 * 1024

public struct CanvasInkDelta {
    public var addedStrokes: [InkStroke]
    public var removedStrokes: [InkStroke]
    public var insertionIndex: Int?
    public var pagesBefore: Int?
    public var pagesAfter: Int?

    public init(
        addedStrokes: [InkStroke] = [],
        removedStrokes: [InkStroke] = [],
        insertionIndex: Int? = nil,
        pagesBefore: Int? = nil,
        pagesAfter: Int? = nil
    ) {
        self.addedStrokes = addedStrokes
        self.removedStrokes = removedStrokes
        self.insertionIndex = insertionIndex
        self.pagesBefore = pagesBefore
        self.pagesAfter = pagesAfter
    }

    public var estimatedBytes: Int {
        let stride = MemoryLayout<InkStroke>.stride
        let segStride = MemoryLayout<CubicInkSegment>.stride
        return (addedStrokes + removedStrokes).reduce(0) { total, stroke in
            total + stride + stroke.segments.count * segStride + (stroke.nativeInk?.data.count ?? 0)
        }
    }

    public var inverse: CanvasInkDelta {
        CanvasInkDelta(
            addedStrokes: removedStrokes,
            removedStrokes: addedStrokes,
            insertionIndex: insertionIndex,
            pagesBefore: pagesAfter,
            pagesAfter: pagesBefore
        )
    }
}

public struct CanvasEditorUndoSnapshot {
    public let document: VeritasDocument
    public let lassoStrokeIDs: [UUID]
    public let lassoShapeIDs: [UUID]
    public let lassoTextBoxIDs: [UUID]
    public let lassoImageIDs: [UUID]
    public let lassoStickerIDs: [UUID]
    public let lassoMediaIDs: [UUID]
    public let lassoTapeIDs: [UUID]
    public let lassoPDFPageIDs: [UUID]
    public let lassoMindMapIDs: [UUID]
    public let lassoPinIDs: [UUID]
    public let lassoTableIDs: [UUID]
    public let lassoPDFRegion: (pageIndex: Int, canvasRect: RectD)?
    public let lassoPolygon: [Vec2]
    public let lassoRect: RectD
    public let estimatedBytes: Int

    public init(
        document: VeritasDocument,
        lassoStrokeIDs: [UUID],
        lassoShapeIDs: [UUID],
        lassoTextBoxIDs: [UUID],
        lassoImageIDs: [UUID],
        lassoStickerIDs: [UUID],
        lassoMediaIDs: [UUID],
        lassoTapeIDs: [UUID],
        lassoPDFPageIDs: [UUID],
        lassoMindMapIDs: [UUID],
        lassoPinIDs: [UUID],
        lassoTableIDs: [UUID],
        lassoPDFRegion: (pageIndex: Int, canvasRect: RectD)?,
        lassoPolygon: [Vec2],
        lassoRect: RectD,
        estimatedBytes: Int
    ) {
        self.document = document
        self.lassoStrokeIDs = lassoStrokeIDs
        self.lassoShapeIDs = lassoShapeIDs
        self.lassoTextBoxIDs = lassoTextBoxIDs
        self.lassoImageIDs = lassoImageIDs
        self.lassoStickerIDs = lassoStickerIDs
        self.lassoMediaIDs = lassoMediaIDs
        self.lassoTapeIDs = lassoTapeIDs
        self.lassoPDFPageIDs = lassoPDFPageIDs
        self.lassoMindMapIDs = lassoMindMapIDs
        self.lassoPinIDs = lassoPinIDs
        self.lassoTableIDs = lassoTableIDs
        self.lassoPDFRegion = lassoPDFRegion
        self.lassoPolygon = lassoPolygon
        self.lassoRect = lassoRect
        self.estimatedBytes = estimatedBytes
    }
}

public enum CanvasUndoEntry {
    case snapshot(CanvasEditorUndoSnapshot)
    case inkDelta(CanvasInkDelta)

    public var estimatedBytes: Int {
        switch self {
        case .snapshot(let snap): return snap.estimatedBytes
        case .inkDelta(let delta): return delta.estimatedBytes
        }
    }
}

public struct CanvasPaneUndoHistory {
    public var undoStack: [CanvasUndoEntry]
    public var redoStack: [CanvasUndoEntry]

    public init(undoStack: [CanvasUndoEntry] = [], redoStack: [CanvasUndoEntry] = []) {
        self.undoStack = undoStack
        self.redoStack = redoStack
    }
}

public enum TextDocUndoSource {
    case text
    case document
}

public struct TextDocUndoSnapshot {
    public let attributedText: NSAttributedString
    public let selectedRange: NSRange
    public let typingAttributes: [NSAttributedString.Key: Any]
    public let textBlocks: [TextBlock]?
    // This snapshot is immutable. Trimming a stack should not revisit every
    // paragraph and source string in every previous snapshot.
    let estimatedBytes: Int
    public let collectionOffsets: [UUID: Int]

    public init(
        attributedText: NSAttributedString,
        selectedRange: NSRange,
        typingAttributes: [NSAttributedString.Key: Any],
        textBlocks: [TextBlock]? = nil,
        collectionOffsets: [UUID: Int] = [:]
    ) {
        self.attributedText = attributedText is NSMutableAttributedString
            ? NSAttributedString(attributedString: attributedText) : attributedText
        self.selectedRange = selectedRange
        self.typingAttributes = typingAttributes
        self.textBlocks = textBlocks
        let structure = textBlocks?.reduce(0) {
            $0 + MemoryLayout<TextBlock>.stride + ($1.content?.estimatedBytes ?? 0)
        } ?? 0
        estimatedBytes = 2_048 + structure + attributedText.length * 32 + collectionOffsets.count * 64
        self.collectionOffsets = collectionOffsets
    }
}

public struct TextDocSessionUndoHistory {
    // Text and object edits share a single future, including the fallback
    // stacks used after trimming. Branching must invalidate every source.
    static func discardRedo(documents: inout [VeritasDocument], timeline: inout [TextDocUndoSource],
                            clearText: () -> Void) {
        documents.removeAll()
        timeline.removeAll()
        clearText()
    }

    public var docUndoStack: [VeritasDocument]
    public var docRedoStack: [VeritasDocument]
    public var docUndoTimeline: [TextDocUndoSource]
    public var docRedoTimeline: [TextDocUndoSource]
    public var textUndoStack: [TextDocUndoSnapshot]
    public var textRedoStack: [TextDocUndoSnapshot]

    public init(
        docUndoStack: [VeritasDocument] = [],
        docRedoStack: [VeritasDocument] = [],
        docUndoTimeline: [TextDocUndoSource] = [],
        docRedoTimeline: [TextDocUndoSource] = [],
        textUndoStack: [TextDocUndoSnapshot] = [],
        textRedoStack: [TextDocUndoSnapshot] = []
    ) {
        self.docUndoStack = docUndoStack
        self.docRedoStack = docRedoStack
        self.docUndoTimeline = docUndoTimeline
        self.docRedoTimeline = docRedoTimeline
        self.textUndoStack = textUndoStack
        self.textRedoStack = textRedoStack
    }

    public var isEmpty: Bool {
        docUndoStack.isEmpty
            && docRedoStack.isEmpty
            && docUndoTimeline.isEmpty
            && docRedoTimeline.isEmpty
            && textUndoStack.isEmpty
            && textRedoStack.isEmpty
    }
}

func veritasEstimatedUndoBytes(_ document: VeritasDocument) -> Int {
    // Only the value-type *array storage* is duplicated per COW snapshot; the deep payload
    // behind each element (each stroke's `segments` buffer, image/text data) is shared with the
    // live document and other snapshots, so it must not be charged per snapshot or the budget
    // would trim a 250-step stack down to ~25 entries on stroke-heavy notes.
    let blockBytes = document.textBlocks?.reduce(0) { $0 + MemoryLayout<TextBlock>.stride + ($1.content?.estimatedBytes ?? 0) } ?? 0
    let fixedBytes = 8_192
    let strokeBytes = document.strokes.count * MemoryLayout<InkStroke>.stride
    let pageBytes = document.pages.count * MemoryLayout<VeritasPage>.stride
    let shapeBytes = document.shapes.count * MemoryLayout<ShapeObject>.stride
    let textBoxBytes = document.textBoxes.count * MemoryLayout<NoteTextBox>.stride
    let imageBytes = document.images.count * MemoryLayout<VeritasImageObject>.stride
    let stickerBytes = document.stickers.count * MemoryLayout<StickerObject>.stride
    let mediaBytes = document.mediaEmbeds.count * MemoryLayout<MediaEmbedObject>.stride
    let tableCellBytes = document.tables.reduce(0) { $0 + $1.cells.count * MemoryLayout<VeritasTableCell>.stride }
    let tableBytes = document.tables.count * MemoryLayout<VeritasTableObject>.stride + tableCellBytes
    let placementBytes = document.collectionReferences.count * MemoryLayout<CollectionReference>.stride
    let mindMapNodeBytes = document.mindMaps.reduce(0) { $0 + $1.nodes.count * MemoryLayout<VeritasMindMapNode>.stride }
    let mindMapBytes = document.mindMaps.count * MemoryLayout<VeritasMindMapObject>.stride + mindMapNodeBytes
    let pinBytes = document.pins.count * MemoryLayout<VeritasPinObject>.stride
    let tapeBytes = document.tapes.count * MemoryLayout<TapeStrip>.stride
    return fixedBytes
        + strokeBytes
        + pageBytes
        + shapeBytes
        + textBoxBytes
        + imageBytes
        + stickerBytes
        + mediaBytes
        + tableBytes
        + placementBytes
        + mindMapBytes
        + pinBytes
        + tapeBytes
        + blockBytes
        + (document.richBodyRTFData?.count ?? 0)
}

func trimUndoHistory<T>(_ stack: inout [T], estimatedBytes: (T) -> Int) {
    while stack.count > veritasUndoHistoryLimit {
        stack.removeFirst()
    }
    guard stack.count > 1 else { return }
    var total = stack.reduce(0) { $0 + estimatedBytes($1) }
    while stack.count > 1 && total > veritasUndoMemoryBudgetBytes {
        total -= estimatedBytes(stack.removeFirst())
    }
}

// MARK: - SwiftUI Release Stack-Overflow Isolation & Breadcrumbs

/// Isolates each editor layer into its own tiny SwiftUI view body so Release `-O`
/// builds never overflow the 1 MB main-thread stack constructing `VeritasCanvasPaneView`.
struct IsolatedEditorNode<Content: View>: View {
    let build: () -> Content
    init(@ViewBuilder _ build: @escaping () -> Content) {
        self.build = build
    }
    var body: some View { build() }
}

struct LazyTypeErasedNode: View {
    let build: () -> AnyView
    init<V: View>(@ViewBuilder _ build: @escaping () -> V) {
        self.build = { AnyView(build()) }
    }
    var body: some View { build() }
}

@MainActor
enum EditorOpenBreadcrumbs {
    private struct Window {
        var start: Date
        var count: Int
        var diagnostics: String
    }

    /// One rolling-second window per named region.
    private static var windows: [String: Window] = [:]
    private static let stormThreshold = 10
    private static var lastLoggedByKey: [String: Date] = [:]
    private static let minimumInterval: TimeInterval = 1.0

    /// Records one body evaluation for `region` and reports a storm — a rolling one-second window
    /// whose count exceeds `stormThreshold` — exactly once, with the diagnostics captured at the
    /// threshold crossing. `region` is what localises the driver: the pane bodies can be churning
    /// because `noteEditor` or `toolbar` is re-rendering, not because any pane state changed.
    static func recordRegionEntry(
        _ region: String,
        throttledKey: String? = nil,
        entryMessage: (() -> String)? = nil,
        diagnostics: @autoclosure () -> String = ""
    ) {
        let now = Date()
        var w = windows[region] ?? Window(start: now, count: 0, diagnostics: "")
        if now.timeIntervalSince(w.start) >= 1.0 {
            if w.count >= stormThreshold {
                AppLogManager.shared.log(
                    .warning,
                    category: "PERF",
                    "re-render storm \(w.count)/s region=\(region) \(w.diagnostics)"
                )
            }
            w = Window(start: now, count: 0, diagnostics: "")
        }
        w.count += 1
        if w.count == stormThreshold { w.diagnostics = diagnostics() }
        windows[region] = w

        guard let throttledKey else { return }
        if let last = lastLoggedByKey[throttledKey], now.timeIntervalSince(last) < minimumInterval { return }
        lastLoggedByKey[throttledKey] = now
        if let entryMessage {
            AppLogManager.shared.log(.info, category: "CANVAS", entryMessage())
        }
    }

    /// Pane body breadcrumb (throttled per pane key to one entry per second).
    static func recordCanvasEntry(
        docID: UUID,
        mode: CanvasLayoutMode,
        paneRole: SplitPaneRole,
        diagnostics: @autoclosure () -> String = ""
    ) {
        let key = "\(paneRole.rawValue):\(docID.uuidString):\(mode.rawValue)"
        recordRegionEntry(
            "pane:\(paneRole.rawValue)",
            throttledKey: key,
            entryMessage: { "Entered VeritasCanvasPaneView (pane=\(paneRole.rawValue), mode=\(mode.rawValue))" },
            diagnostics: diagnostics()
        )
    }

    /// Root editor body breadcrumb — existence of a `region=noteEditor` storm proves the panes are
    /// being re-rendered by their parent rather than by their own state.
    static func recordNoteEditorEntry(diagnostics: @autoclosure () -> String = "") {
        recordRegionEntry("noteEditor", diagnostics: diagnostics())
    }

    /// Shared floating-toolbar body breadcrumb.
    static func recordToolbarEntry(diagnostics: @autoclosure () -> String = "") {
        recordRegionEntry("toolbar", diagnostics: diagnostics())
    }
}

// MARK: - Cross-Note Clipboard

/// Cross-note clipboard for Lasso, Text Box, and Linked Excerpt payloads.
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

    public enum InternalPayloadKind {
        case none, lasso, textBox, plainText
    }

    private var cachedLasso: LassoBundle?
    private var cachedTextBox: NoteTextBox?
    private var cachedLinkedExcerpt: LinkedExcerptPayload?
    private var didAttemptLassoRestore = false
    private var didAttemptTextBoxRestore = false
    private var didAttemptExcerptRestore = false
    // Per-payload snapshot of the system pasteboard changeCount at the moment we
    // last read (or wrote) that payload. When the pasteboard changes underneath
    // us the `didAttempt*Restore` latch is re-armed so a fresh external copy is
    // picked up instead of staying permanently latched to `nil`.
    private var lastLassoChangeCount: Int = -1
    private var lastTextBoxChangeCount: Int = -1
    private var lastExcerptChangeCount: Int = -1
    var lastTextDocCursorYByDocID: [UUID: Double] = [:]
    var lastCopiedChangeCount: Int = -1
    var lastInternalCopyKind: InternalPayloadKind = .none

    public func copyPlainText(_ text: String) {
        cachedLasso = nil
        cachedTextBox = nil
        UIPasteboard.general.string = text
        lastCopiedChangeCount = UIPasteboard.general.changeCount
        lastInternalCopyKind = .plainText
    }

    var linkedExcerptPayload: LinkedExcerptPayload? {
        get {
            if let cachedLinkedExcerpt { return cachedLinkedExcerpt }
            let changeCount = UIPasteboard.general.changeCount
            if didAttemptExcerptRestore && changeCount == lastExcerptChangeCount { return nil }
            didAttemptExcerptRestore = true
            lastExcerptChangeCount = changeCount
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
                lastExcerptChangeCount = UIPasteboard.general.changeCount
            } else if newValue == nil {
                if UIPasteboard.general.items.contains(where: { $0[Self.linkedExcerptPasteboardType] != nil }) {
                    UIPasteboard.general.items = UIPasteboard.general.items.compactMap { item in
                        var item = item
                        item.removeValue(forKey: Self.linkedExcerptPasteboardType)
                        return item
                    }
                    lastExcerptChangeCount = UIPasteboard.general.changeCount
                }
            }
        }
    }

    var lassoPayload: LassoBundle? {
        get {
            if let cachedLasso { return cachedLasso }
            let changeCount = UIPasteboard.general.changeCount
            if didAttemptLassoRestore && changeCount == lastLassoChangeCount { return nil }
            didAttemptLassoRestore = true
            lastLassoChangeCount = changeCount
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
                lastCopiedChangeCount = UIPasteboard.general.changeCount
                lastLassoChangeCount = UIPasteboard.general.changeCount
                lastInternalCopyKind = .lasso
            } else if newValue == nil {
                if UIPasteboard.general.items.contains(where: { $0[Self.lassoBundlePasteboardType] != nil }) {
                    UIPasteboard.general.items = UIPasteboard.general.items.compactMap { item in
                        var item = item
                        item.removeValue(forKey: Self.lassoBundlePasteboardType)
                        return item
                    }
                    lastLassoChangeCount = UIPasteboard.general.changeCount
                }
            }
        }
    }

    var textBoxPayload: NoteTextBox? {
        get {
            if let cachedTextBox { return cachedTextBox }
            let changeCount = UIPasteboard.general.changeCount
            if didAttemptTextBoxRestore && changeCount == lastTextBoxChangeCount { return nil }
            didAttemptTextBoxRestore = true
            lastTextBoxChangeCount = changeCount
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
                lastCopiedChangeCount = UIPasteboard.general.changeCount
                lastTextBoxChangeCount = UIPasteboard.general.changeCount
                lastInternalCopyKind = .textBox
            } else if newValue == nil {
                if UIPasteboard.general.items.contains(where: { $0[Self.textBoxPasteboardType] != nil }) {
                    UIPasteboard.general.items = UIPasteboard.general.items.compactMap { item in
                        var item = item
                        item.removeValue(forKey: Self.textBoxPasteboardType)
                        return item
                    }
                    lastTextBoxChangeCount = UIPasteboard.general.changeCount
                }
            }
        }
    }
}

enum LayerOrderAction {
    case bringForward, bringToFront, sendBackward, sendToBack
}

enum UnifiedLayerSlotKind {
    case shape(Int)
    case image(Int)
    case sticker(Int)
    case ink
    case media(Int)
    case textBox(Int)
}

struct VeritasBacklinksToolbarButton: View {
    let currentCount: Int
    let totalCount: Int
    let palette: VeritasThemePalette
    let onTap: () -> Void

    var body: some View {
        let hasBacklinks = totalCount > 0
        let badgeText = (currentCount > 0 && currentCount != totalCount)
            ? "\(currentCount)/\(totalCount)"
            : "\(totalCount)"
        Button(action: onTap) {
            HStack(spacing: 4) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.system(size: 12, weight: .semibold))
                if hasBacklinks {
                    Text(badgeText)
                        .font(.system(size: 12, weight: .bold))
                }
            }
            .foregroundStyle(
                hasBacklinks
                    ? palette.accentBadgeForeground
                    : palette.accentBadgeForeground.opacity(0.65)
            )
            .padding(.horizontal, hasBacklinks ? 10 : 0)
            .frame(width: hasBacklinks ? nil : 36, height: 36)
            .background(
                hasBacklinks
                    ? palette.accentBadgeBackground
                    : palette.accentBadgeBackground.opacity(0.28),
                in: Capsule()
            )
            .overlay(
                Capsule().stroke(
                    hasBacklinks ? Color.clear : palette.accentBadgeBackground.opacity(0.45),
                    lineWidth: 1
                )
            )
            .shadow(color: .black.opacity(hasBacklinks ? 0.18 : 0.08), radius: 6, y: 2)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("Backlinks in this note")
    }
}

struct VeritasBacklinksPopoverView: View {
    let backlinksByPage: [Int: [VeritasLibraryStore.VeritasBacklinkReference]]
    let currentPageIndex: Int
    let isWhiteboard: Bool
    let palette: VeritasThemePalette
    let onSelectRef: (VeritasLibraryStore.VeritasBacklinkReference) -> Void

    var body: some View {
        let allSortedPages = backlinksByPage.keys.sorted().filter { !(backlinksByPage[$0] ?? []).isEmpty }
        let totalCount = allSortedPages.reduce(0) { $0 + (backlinksByPage[$1]?.count ?? 0) }
        let currentPageLinks = isWhiteboard
            ? allSortedPages.flatMap { backlinksByPage[$0] ?? [] }
            : (backlinksByPage[currentPageIndex] ?? [])

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .foregroundStyle(palette.accentBlue)
                Text("Backlinks")
                    .font(.headline)
                    .foregroundStyle(palette.primaryText)
                Spacer()
                if totalCount > 0 {
                    Text("\(totalCount)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(palette.accentBadgeForeground)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(palette.accentBadgeBackground, in: Capsule())
                }
            }
            Divider()
            if totalCount == 0 {
                VStack(spacing: 6) {
                    Image(systemName: "arrow.uturn.backward.circle")
                        .font(.title3)
                        .foregroundStyle(palette.secondaryText.opacity(0.65))
                    Text("No backlinks yet")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(palette.primaryText)
                    Text("Excerpts pulled from pages in this note into other notes will appear here.")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
            } else {
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 10) {
                        if !currentPageLinks.isEmpty {
                            Text(isWhiteboard ? "This Canvas" : "This Page (Page \(currentPageIndex + 1))")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.accentBlue)
                            ForEach(currentPageLinks) { ref in
                                rowButton(ref)
                                    .id("cur-\(ref.id.uuidString)")
                            }
                        }
                        if !allSortedPages.isEmpty {
                            if !currentPageLinks.isEmpty {
                                Divider()
                            }
                            Text("All Pages in This Note")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(palette.primaryText)
                            ForEach(allSortedPages, id: \.self) { pIdx in
                                let refs = backlinksByPage[pIdx] ?? []
                                if !refs.isEmpty {
                                    Text(isWhiteboard
                                         ? "Canvas • \(refs.count) \(refs.count == 1 ? "link" : "links")"
                                         : "Page \(pIdx + 1) • \(refs.count) \(refs.count == 1 ? "link" : "links")")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(palette.secondaryText)
                                    ForEach(refs) { ref in
                                        rowButton(ref)
                                            .id("all-\(pIdx)-\(ref.id.uuidString)")
                                    }
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 320)
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private func rowButton(_ ref: VeritasLibraryStore.VeritasBacklinkReference) -> some View {
        Button {
            onSelectRef(ref)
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
}
