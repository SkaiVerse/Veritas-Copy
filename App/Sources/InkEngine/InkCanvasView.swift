import UIKit
import UIKit.UIGestureRecognizerSubclass
import Combine
import MetalKit
import PencilKit
import DocumentModel
import InkEngineMath

@MainActor
public final class VeritasFingerModifierTracker: ObservableObject {
    public static let shared = VeritasFingerModifierTracker()

    @Published public private(set) var isShiftHeldPublished = false
    /// True only while a user is dragging an element/lasso resize handle so
    /// two-finger Shift holds never trigger canvas pinch-zoom or pan.
    public var isActivelyResizingElement: Bool = false

    private let activeDirectTouches = NSHashTable<UITouch>.weakObjects()
    private let activePencilTouches = NSHashTable<UITouch>.weakObjects()
    private let listeners = NSHashTable<InkCanvasView>.weakObjects()
    private weak var attachedWindow: UIWindow?
    private var modifierRecognizer: WindowModifierRecognizer?
    private var lastReportedShift = false
    private var lastShiftHeldAt: Date = .distantPast
    /// Timestamp of the last Shift-constrained interaction (shape drawn with
    /// perfect proportions, 45°-snapped line, or aspect-locked resize). The
    /// two-finger lift that follows such an interaction is "release the
    /// modifier" — never a two-finger-tap Undo.
    private var lastConstrainedInteractionAt: Date = .distantPast

    public var isShiftHeld: Bool {
        pruneEndedTouches()
        let directCount = activeDirectTouches.allObjects.count
        let pencilCount = activePencilTouches.allObjects.count
        let active = (pencilCount > 0 && directCount >= 1) || directCount >= 2
        if active {
            lastShiftHeldAt = Date()
        }
        return active
    }

    /// Evaluates Shift lock at stroke/drag lift-off so releasing the Pencil (with or without
    /// simultaneously lifting the holding finger) never snaps the shape back to unconstrained geometry.
    public func isShiftHeldForCommit(endingTouch: UITouch? = nil, graceSeconds: TimeInterval = 0.14) -> Bool {
        if isShiftHeld { return true }
        pruneEndedTouches()
        let activeDirect = activeDirectTouches.allObjects
        if let ending = endingTouch {
            if ending.type == .pencil && !activeDirect.isEmpty {
                return true
            }
            if ending.type == .direct && activeDirect.contains(where: { $0 !== ending }) {
                return true
            }
        }
        return Date().timeIntervalSince(lastShiftHeldAt) <= graceSeconds
    }

    /// Records that a Shift-constrained interaction just committed, so the
    /// two-finger hold that drove it can lift without the two-finger-tap
    /// recognizer firing an Undo right after (which used to erase/revert the
    /// shape or resize the moment the modifier fingers came up).
    public func noteConstrainedInteraction() {
        lastConstrainedInteractionAt = Date()
    }

    /// True within `graceSeconds` of the last Shift-constrained interaction.
    /// Kept tight (0.22s) so the modifier pair's immediate lift is suppressed
    /// without swallowing an intentional two-finger Undo tap made shortly after
    /// a constrained shape/resize commits.
    public func shouldSuppressTwoFingerTapUndo(graceSeconds: TimeInterval = 0.22) -> Bool {
        Date().timeIntervalSince(lastConstrainedInteractionAt) <= graceSeconds
    }

    private init() {}

    func attach(to window: UIWindow?, listener: InkCanvasView) {
        if !listeners.contains(listener) {
            listeners.add(listener)
        }
        guard let window else { return }
        if attachedWindow !== window {
            if let oldWin = attachedWindow, let oldRec = modifierRecognizer {
                oldWin.removeGestureRecognizer(oldRec)
            }
            let rec = WindowModifierRecognizer(tracker: self)
            window.addGestureRecognizer(rec)
            attachedWindow = window
            modifierRecognizer = rec
            activeDirectTouches.removeAllObjects()
            activePencilTouches.removeAllObjects()
            lastReportedShift = false
            isShiftHeldPublished = false
        }
    }

    /// Drops a listener when its canvas leaves the window. Once no live listeners
    /// remain, the shared window recognizer is removed so the tracker never keeps
    /// observing a detached window.
    func detach(listener: InkCanvasView) {
        listeners.remove(listener)
        guard listeners.allObjects.isEmpty else { return }
        if let window = attachedWindow, let rec = modifierRecognizer {
            window.removeGestureRecognizer(rec)
        }
        modifierRecognizer = nil
        attachedWindow = nil
        isActivelyResizingElement = false
        activeDirectTouches.removeAllObjects()
        activePencilTouches.removeAllObjects()
        lastReportedShift = false
        isShiftHeldPublished = false
    }

    func syncFromEvent(_ event: UIEvent?) {
        guard let all = event?.allTouches else { return }
        for t in all {
            if t.phase == .ended || t.phase == .cancelled {
                activePencilTouches.remove(t)
                activeDirectTouches.remove(t)
            } else {
                if t.type == .pencil {
                    if !activePencilTouches.contains(t) { activePencilTouches.add(t) }
                } else if t.type == .direct, t.majorRadius <= 36.0 {
                    if !activeDirectTouches.contains(t) { activeDirectTouches.add(t) }
                }
            }
        }
        notifyIfNeeded()
    }

    fileprivate func handleTouchesBegan(_ touches: Set<UITouch>, event: UIEvent?) {
        for t in touches where t.phase != .ended && t.phase != .cancelled {
            if t.type == .pencil {
                if !activePencilTouches.contains(t) { activePencilTouches.add(t) }
            } else if t.type == .direct, t.majorRadius <= 36.0 {
                if !activeDirectTouches.contains(t) { activeDirectTouches.add(t) }
            }
        }
        syncFromEvent(event)
    }

    fileprivate func handleTouchesEnded(_ touches: Set<UITouch>, event: UIEvent?) {
        _ = isShiftHeld
        for t in touches {
            activePencilTouches.remove(t)
            activeDirectTouches.remove(t)
        }
        syncFromEvent(event)
        // A cancelled SwiftUI resize may never reach onEnded. No resize
        // can still own the window once every contact has gone away.
        if isActivelyResizingElement, let all = event?.allTouches,
           all.allSatisfy({ $0.phase == .ended || $0.phase == .cancelled }) {
            isActivelyResizingElement = false
        }
    }

    private func pruneEndedTouches() {
        for t in activeDirectTouches.allObjects where t.phase == .ended || t.phase == .cancelled {
            activeDirectTouches.remove(t)
        }
        for t in activePencilTouches.allObjects where t.phase == .ended || t.phase == .cancelled {
            activePencilTouches.remove(t)
        }
    }

    private func notifyIfNeeded() {
        let now = isShiftHeld
        guard now != lastReportedShift else { return }
        lastReportedShift = now
        isShiftHeldPublished = now
        for canvas in listeners.allObjects {
            canvas.modifierStateDidChange()
        }
    }

    private final class WindowModifierRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
        weak var tracker: VeritasFingerModifierTracker?

        init(tracker: VeritasFingerModifierTracker) {
            self.tracker = tracker
            super.init(target: nil, action: nil)
            allowedTouchTypes = [
                NSNumber(value: UITouch.TouchType.direct.rawValue),
                NSNumber(value: UITouch.TouchType.pencil.rawValue)
            ]
            // Crucial: UIKit defaults requiresExclusiveTouchType to true, which blocks simultaneous Pencil + Finger!
            requiresExclusiveTouchType = false
            cancelsTouchesInView = false
            delaysTouchesBegan = false
            delaysTouchesEnded = false
            delegate = self
        }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            tracker?.handleTouchesBegan(touches, event: event)
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            tracker?.syncFromEvent(event)
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            tracker?.handleTouchesEnded(touches, event: event)
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            tracker?.handleTouchesEnded(touches, event: event)
        }

        override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func shouldRequireFailure(of otherGestureRecognizer: UIGestureRecognizer) -> Bool { false }
        override func shouldBeRequiredToFail(by otherGestureRecognizer: UIGestureRecognizer) -> Bool { false }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}

public enum VeritasShapeConstraintHelper {
    public static func snapEndpoint45(from start: Vec2, to end: Vec2, bounds: RectD? = nil) -> Vec2 {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let len = hypot(dx, dy)
        guard len > 1e-3 else { return end }
        let angle = atan2(dy, dx)
        let step = Double.pi / 4.0
        let snapped = (angle / step).rounded() * step
        var out = Vec2(start.x + len * cos(snapped), start.y + len * sin(snapped))
        if let bounds {
            out = Vec2(min(max(out.x, bounds.minX), bounds.maxX), min(max(out.y, bounds.minY), bounds.maxY))
        }
        return out
    }

    public static func constrainedBoxEnd(
        kind: GeometricShapeKind,
        start: Vec2,
        end: Vec2,
        bounds: RectD? = nil
    ) -> Vec2 {
        if kind == .connector || kind == .arrow || kind == .orthogonalArrow {
            return snapEndpoint45(from: start, to: end, bounds: bounds)
        }
        let dx = end.x - start.x
        let dy = end.y - start.y
        let signX = dx >= 0 ? 1.0 : -1.0
        let signY = dy >= 0 ? 1.0 : -1.0
        let aspect: Double = (kind == .triangle) ? (sqrt(3.0) * 0.5) : 1.0
        var w = max(12.0, max(abs(dx), abs(dy) / aspect))
        var h = w * aspect
        if let bounds {
            let maxAvailW = signX > 0 ? max(12.0, bounds.maxX - start.x) : max(12.0, start.x - bounds.minX)
            let maxAvailH = signY > 0 ? max(12.0, bounds.maxY - start.y) : max(12.0, start.y - bounds.minY)
            if w > maxAvailW {
                w = maxAvailW
                h = w * aspect
            }
            if h > maxAvailH {
                h = maxAvailH
                w = h / aspect
            }
        }
        return Vec2(start.x + signX * w, start.y + signY * h)
    }
}

public enum ActiveEditorTool: String, CaseIterable {
    case pen
    case fountain
    case pencil
    case applePen
    case highlighter
    case eraser
    case lasso
    case shapes
    case textBox
    case ruler
    case pointer
    case tape
    case insertSpace
    case pan
}

public enum EraserMode: String, CaseIterable {
    case whole
    case partial
}

@MainActor
public protocol InkCanvasInteractionDelegate: AnyObject {
    func canvasDidCommitStroke(_ stroke: InkStroke)
    func canvasDidCommitNativeGesture(_ strokes: [InkStroke])
    func canvasDidRequestHoldShapeSnap(for stroke: InkStroke)
    func canvasDidCommitHoldSnappedLine(start: Vec2, end: Vec2, color: ColorRGBA, width: Double, dashPattern: InkDashPattern, pageIndex: Int)
    func canvasDidStartDrawingInteraction()
    func canvasDidCreateInteractiveShape(kind: GeometricShapeKind, rect: RectD, lineStart: Vec2?, lineEnd: Vec2?)
    func canvasDidEraseWholeStrokes(_ ids: [UUID])
    func canvasDidPartialErase(removed: [UUID], replacements: [InkStroke])
    func canvasDidFlushStrokeEraseBatch(removedIDs: [UUID], addedStrokes: [InkStroke])
    func canvasDidBeginEraseGesture()
    /// The long-press gesture interrupted an in-flight erase hold: the host must
    /// roll the document back to the snapshot taken at gesture start.
    func canvasDidCancelEraseGesture()
    func canvasDidEraseShapesAndTapes(from a: Vec2, to b: Vec2, radius: Double, mode: EraserMode)
    func canvasDidEndEraseGesture()
    func canvasDidCompleteLasso(polygon: [Vec2], selectedIDs: [UUID])
    func canvasDidUpdateLiveLassoPoints(_ points: [Vec2], isClosed: Bool)
    func canvasDidUpdateLassoDrag(translation: Vec2, ended: Bool)
    func canvasDidClearLassoSelection()
    func canvasDidTapStrokeWithAudio(offsetSeconds: Double)
    func canvasDidCreateTapeStrip(points: [Vec2])
    func canvasDidTapTapeStrip(id: UUID)
    func canvasDidTapTextCanvas(at point: Vec2)
    func canvasDidSingleFingerTapCanvas(at point: Vec2)
    func canvasDidDoubleTapCanvas(at point: Vec2)
    func canvasDidTapFillShape(at point: Vec2)
    func canvasDidRequestTwoFingerUndo()
    func canvasDidRequestThreeFingerRedo()
    func canvasDidRequestPencilDoubleTapToggle()
    func canvasDidRequestPencilSqueezePalette(at viewPoint: CGPoint?)
    func canvasDidRequestMultiNoteSwitcher()
    func canvasDidUpdateViewport(_ viewport: CanvasViewportTransform)
    func canvasDidLongPressBlankCanvas(at canvasPoint: Vec2)
}

/// Custom UIKit 240Hz touch + Metal host enforcing strict palm rejection, coalesced + predicted touches,
/// Apple Pencil hover nib preview, barrel double-tap, two-finger Undo, three-finger Redo,
/// live Shape rubber-banding, live Tape strips, Pointer Tail/No-Tail, and Magnetic Ruler straight-edge snap.
public final class InkCanvasView: UIView, UIGestureRecognizerDelegate, UIPencilInteractionDelegate, UIScribbleInteractionDelegate {
    public let mtkView: MTKView
    public let renderer: MetalInkRenderer?
    public weak var interactionDelegate: InkCanvasInteractionDelegate?
    private var guidedPreview: PKCanvasView?
    private var nativeSurface: PaneWritingSurface?
    private var nativeDocumentID: UUID?
    // The Settings practice pad owns an in-memory index and no note.
    var practiceCommit: ((InkStroke) -> Void)?
    var brushResponse = BrushResponse()
    // Only populated during the synchronous hold-recognition callback.
    var snappedInk: ShapeObject.SnappedInk?
    var snappedTool: InkToolKind?

    // Keep the tool that owns a live contact until PencilKit ends it.
    // The closure captures only tool values, never the editor or document.
    private var deferredTool: ((InkCanvasView) -> Void)?

    func selectTool(_ tool: ActiveEditorTool, dash: InkDashPattern, eraserChanged: Bool, documentID: UUID,
                    apply: @escaping (InkCanvasView) -> Void) {
        let nativeDestination = tool == .eraser ||
            (dash == .solid && InkToolKind(rawValue: tool.rawValue) != nil)
        let crossesEraser = (activeTool == .eraser) != (tool == .eraser)
        if nativeDocumentID == documentID,
           let surface = nativeSurface, surface.inputEnabled, surface.active,
           nativeDestination || surface is NativeNoteCanvas,
           crossesEraser || (tool == .eraser && eraserChanged) {
            deferredTool = apply
            return
        }
        deferredTool = nil
        apply(self)
    }

    func finishNativeContact(on surface: PaneWritingSurface) {
        guard deferredTool != nil else { return }
        // Leave the delegate callback before retiring or reconfiguring input.
        DispatchQueue.main.async { [weak self, weak surface] in
            guard let self, let surface, self.nativeSurface === surface,
                  !surface.active, surface.inputEnabled, let id = self.nativeDocumentID,
                  let apply = self.deferredTool else { return }
            self.deferredTool = nil
            apply(self)
            self.updateWritingSurface(documentID: id)
        }
    }

    func updateWritingSurface(documentID: UUID) {
        let requested = renderer != nil && layoutMode != .textDocument
        let eligible: Bool
        switch activeTool {
        case .pen, .fountain, .pencil, .applePen, .highlighter:
            eligible = activeDashPattern == .solid
        case .eraser:
            eligible = true
        default:
            eligible = false
        }
        let useNative = eligible
        if nativeDocumentID != documentID || !requested {
            if shapePreviewCommit != nil {
                shapePreviewCommit = nil
                shapePreviewLayer.path = nil
            }
            archSample = nil
            squeezeStartPoint = nil
            resetPencilHover()
            deferredTool = nil
            nativeSurface?.detach(finishing: nativeDocumentID == documentID)
            nativeSurface = nil
        }
        nativeDocumentID = documentID
        guard requested else { return }
        let continuous = NativeNoteCanvas.supports(self)
        if let surface = nativeSurface, (surface is NativeNoteCanvas) != continuous {
            surface.detach(finishing: true)
            nativeSurface = nil
        }
        if nativeSurface == nil {
            if continuous { nativeSurface = NativeNoteCanvas(host: self) }
            else { nativeSurface = PencilKitWritingSurface(host: self) }
        }
        if useNative && nativeSurface?.inputEnabled != true { pruneEndedPencil() }
        nativeSurface?.setInputEnabled(useNative)
        // Only incoming hover events may draw the idle eraser ring.
        if nativeSurface?.inputEnabled == true {
            cancelDelayedHoverPreviewReveal()
            Self.withoutImplicitActions { hoverPreviewLayer.isHidden = true }
        }
    }

    func metalStrokes(in strokes: [InkStroke]) -> [InkStroke] {
        nativeSurface?.metalStrokes(in: strokes) ?? strokes
    }

    func flushNativeInk() {
        deferredTool = nil
        nativeSurface?.flush()
    }
    func refreshNativeHistory() { nativeSurface?.refreshHistory() }

    // Use the exact snapshot that finished indexing, even if SwiftUI already
    // consumed the new page IDs or the destination needs no scrolling.
    func applyPageReorder(pages: [VeritasPage], index: SpatialStrokeIndex,
                          viewport: CanvasViewportTransform) {
        guard layoutMode == .seamless || layoutMode == .singlePage else { return }
        spatialIndex = index
        canvasContentHeight = VeritasPageLayout.contentHeight(pages: pages)
        renderer?.pdfPageIndices = Set(pages.indices.filter { pages[$0].pdfAssetFilename != nil })
        renderer?.viewport = clampedViewport(viewport)
        if let pane = nativeSurface as? NativeNoteCanvas {
            pane.refreshPageOrder()
        } else {
            refreshNativeHistory()
        }
        mtkView.setNeedsDisplay()
    }
    func expectShapeInk(revision: UUID) { nativeSurface?.expectShapeInk(revision: revision) }
    private var shapePreviewCommit: UUID?

    func handOffShapePreview(revision: UUID) {
        guard shapeStartPoint != nil, shapePreviewLayer.path != nil else { return }
        shapePreviewCommit = revision
    }

    func presentShapeInk(revision: UUID) {
        nativeSurface?.presentShapeInk(revision: revision)
        guard shapePreviewCommit == revision else { return }
        shapePreviewCommit = nil
        if shapeStartPoint == nil { shapePreviewLayer.path = nil }
    }
    func finishPendingErase() {
        nativeSurface?.recoverEndedGesture()
        if let pane = nativeSurface as? NativeNoteCanvas {
            pane.settlePublishedErase()
            return
        }
        guard activeTool == .eraser else { return }
        nativeSurface?.finishErase(force: true)
    }

    private var eraserHoverExpiry: DispatchWorkItem?
    private static let hoverLifetime: CFTimeInterval = 0.35

    // UIKit can interrupt hover without a final event. Keep one expiry
    // check per hover session, independent of canvas refresh frequency.
    private func scheduleEraserHoverExpiry(after delay: CFTimeInterval) {
        guard eraserHoverExpiry == nil else { return }
        let check = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.eraserHoverExpiry = nil
            guard self.activeTool == .eraser, let sample = self.recentPencilHover,
                  self.lastHoverLocation != nil else { return }
            let remaining = Self.hoverLifetime - (CACurrentMediaTime() - sample.time)
            if remaining > 0 {
                self.scheduleEraserHoverExpiry(after: remaining)
            } else if !self.hasLivePencilHover {
                self.lastHoverLocation = nil
                self.isPencilHovering = false
                self.nativeSurface?.updateEraserHover(at: nil, altitude: self.lastHoverAltitude)
            }
        }
        eraserHoverExpiry = check
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: check)
    }

    private var hasLivePencilHover: Bool {
        guard window != nil, let hoverRecognizer else { return false }
        if let scene = window?.windowScene, scene.activationState != .foregroundActive { return false }
        return hoverRecognizer.state == .began || hoverRecognizer.state == .changed
    }

    // A recognizer can still report .changed for the pre-contact location.
    // Require an actual hover event since the last contact or interruption.
    func resumeEraserHover() {
        guard isActiveSplitPane, activeTool == .eraser, hasLivePencilHover,
              let point = lastHoverLocation, activePencilTouch == nil,
              nativeSurface?.active == false else { return }
        nativeSurface?.updateEraserHover(at: point, altitude: lastHoverAltitude)
    }

    @objc private func pencilWillResignActive(_ notification: Notification) {
        invalidatePencilPosition()
    }

    private func invalidatePencilPosition() {
        cursorContact = PencilCursorContact()
        archSample = nil
        squeezeStartPoint = nil
        resetPencilHover()
        nativeSurface?.clearIdleCursor()
    }

    private func resetPencilHover() {
        eraserHoverExpiry?.cancel()
        eraserHoverExpiry = nil
        recentPencilHover = nil
        lastHoverLocation = nil
        isPencilHovering = false
        cancelDelayedHoverPreviewReveal()
        Self.withoutImplicitActions { hoverPreviewLayer.isHidden = true }
        nativeSurface?.updateEraserHover(at: nil, altitude: lastHoverAltitude)
    }

    func beginNativeInteraction() {
        resetPencilHover()
        if shouldResignFirstResponderOnTouch {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        interactionDelegate?.canvasDidStartDrawingInteraction()
    }

    private func commitGuidedStroke(_ stroke: InkStroke) {
        if stroke.dashPattern == .solid, !stroke.segments.isEmpty,
           activeRulerGeometry != nil || activeCompassGeometry != nil {
            commitWritingInk(PencilKitStrokeBridge.archiveGuidedStroke(stroke, nib: nativeSurface?.guideNib(for: stroke)))
        } else {
            commitWritingInk(stroke)
        }
    }

    func commitWritingInk(_ ink: InkStroke) {
        if let practiceCommit { practiceCommit(ink) }
        else { interactionDelegate?.canvasDidCommitStroke(ink) }
    }


    public var activeTool: ActiveEditorTool = .pen {
        didSet {
            if oldValue == .eraser && activeTool != .eraser {
                flushPendingEraseBatch()
                if isErasingActive {
                    isErasingActive = false
                    interactionDelegate?.canvasDidEndEraseGesture()
                }
                lastErasePoint = nil
                lastShapeErasePoint = nil
            }
            if oldValue != activeTool {
                cursorContact = PencilCursorContact()
                if oldValue == .eraser || (activeTool == .eraser && !hasLivePencilHover) {
                    resetPencilHover()
                }
                cancelDelayedHoverPreviewReveal()
                Self.withoutImplicitActions {
                    if nativeSurface?.inputEnabled != true, isPencilHovering, activePencilTouch == nil,
                       settings.applePencilHoverEnabled, let pt = lastHoverLocation {
                        if usesDelayedHoverPreview {
                            hoverPreviewLayer.isHidden = true
                            scheduleHoverPreviewRevealIfNeeded()
                        } else {
                            isHoverRevealArmed = true
                            updateHoverPreviewAppearance(at: pt)
                            hoverPreviewLayer.isHidden = false
                        }
                    } else {
                        hoverPreviewLayer.isHidden = true
                    }
                }
            }
        }
    }
    public var eraserMode: EraserMode = .partial
    public var eraserRadius: Double = 14.0
    public var eraserTiltToSize: Bool = true
    public var activeColor: ColorRGBA = .black
    public var activeColorMode: InkColorMode = .adaptive
    public var activeBaseWidth: Double = 3.1875
    public var activeDashPattern: InkDashPattern = .solid
    public var activeNibAngle: Double = .pi / 4.0
    public var activeShapeKind: GeometricShapeKind = .rectangle
    public var activeShapeHasStroke: Bool = true
    public var activeShapeFillColor: ColorRGBA?
    public var activeTapeColor: ColorRGBA = ColorRGBA(hex: "#F6C33D")
    public var activeTapeThickness: Double = 28.0
    public var activePointerColor: ColorRGBA = ColorRGBA(hex: "#F05F50")
    public var activePointerHasTail: Bool = true
    public var lassoBoxMode: Bool = false
    public var lassoCombineModeIsReplace: Bool = true
    public var currentLassoSelectionRect: RectD?
    public var currentLassoPolygon: [Vec2] = []
    public var activeRulerGeometry: ActiveRulerGeometry?
    public var activeCompassGeometry: ActiveCompassGeometry?
    public var existingTapes: [TapeStrip] = []
    public var layoutMode: CanvasLayoutMode = .seamless
    public var basePageWidth: Double = 612.0
    /// Total height of the stacked pages in canvas space. Used to keep the page
    /// on screen instead of letting it scroll entirely off the viewport.
    public var canvasContentHeight: Double = 0

    public var calibrationPreset: InkCalibrationPreset = .veritasDefault
    public var settings: VeritasSettings = VeritasSettings()
    public var spatialIndex: SpatialStrokeIndex?
    public var activeAudioOffsetProvider: (() -> Double?)?
    public var pageHeightProvider: ((Vec2) -> Int)?
    public var pageBoundsForPoint: ((Vec2) -> RectD?)?
    public var isActiveSplitPane: Bool = true {
        didSet {
            pencilInteraction?.isEnabled = isActiveSplitPane
            if !isActiveSplitPane {
                archSample = nil
                squeezeStartPoint = nil
                resetPencilHover()
                nativeSurface?.clearIdleCursor()
            }
        }
    }
    public var shouldResignFirstResponderOnTouch: Bool = false
    public var hasErasableShapesOrTapes: Bool = true

    public var isActivelyDraggingLasso: Bool { isDraggingLassoSelection }
    public var isActivelyNavigating: Bool {
        panGesture.state == .began || panGesture.state == .changed ||
        pinchGesture.state == .began || pinchGesture.state == .changed
    }

    // Live state
    private weak var activePencilTouch: UITouch?
    private weak var activeFingerDrawTouch: UITouch?
    private var liveBuilder: LiveInkStrokeBuilder? {
        didSet {
            if liveBuilder == nil {
                guidedPreview?.removeFromSuperview()
                guidedPreview = nil
            }
        }
    }
    private var activeDrawingPageBounds: RectD?
    private var snappedRulerEdge: (start: Vec2, dir: Vec2)?
    private var snappedCompassArc: ActiveCompassGeometry?
    private var lastErasePoint: Vec2?
    private var lastShapeErasePoint: Vec2?
    private var isErasingActive = false
    private var eraseSessionRemovedIDs: Set<UUID> = []
    private var eraseSessionAddedByID: [UUID: InkStroke] = [:]
    private weak var pencilInteraction: UIPencilInteraction?
    private var lassoPoints: [Vec2] = []
    public var rendersLassoOverlayExternally: Bool = false
    public var onAnyTouchInteraction: (() -> Void)? = nil
    private var isDraggingLassoSelection = false
    private var lassoDragAnchor: Vec2?
    private var shapeStartPoint: Vec2?
    private var shapeCurrentPoint: Vec2?
    private var tapePoints: [Vec2] = []
    private var pointerTrail: [Vec2] = []
    private var pointerFadeWorkItem: DispatchWorkItem?
    private var pointerCleanupWorkItem: DispatchWorkItem?
    private var holdSnapWorkItem: DispatchWorkItem?
    private var holdFillWorkItem: DispatchWorkItem?
    private var lastHoldMotionAnchor: Vec2?

    private struct ActiveHoldSnappedLine {
        var start: Vec2
        var end: Vec2
        let color: ColorRGBA
        let baseWidth: Double
        let dashPattern: InkDashPattern
        let pageIndex: Int
        let sheetBounds: RectD?
        let toolKind: InkToolKind
    }

    private var activeHoldLine: ActiveHoldSnappedLine?
    private var lastHoverLocation: CGPoint?
    private var recentPencilHover: (point: CGPoint, time: CFTimeInterval)?
    private var squeezeStartPoint: (point: CGPoint, size: CGSize, time: CFTimeInterval)?
    // Cursor expiry must never discard the location for a squeeze. This
    // cache is pane-local, only used by the Arch, and never shows a cursor.
    private var archSample: (point: CGPoint, time: CFTimeInterval, size: CGSize)?
    private func rememberArchPoint(_ point: CGPoint) {
        guard window != nil, point != .zero, bounds.contains(point) else { return }
        archSample = (point, CACurrentMediaTime(), bounds.size)
    }

    // Keep contact coordinates separate from hover. Reject repeated samples
    // that replays the origin of a completed drag. A tap, closed
    // lasso or genuine return to the origin must still be able to hover.
    struct PencilCursorContact {
        private var start: CGPoint?
        private var last: CGPoint?

        mutating func record(_ point: CGPoint, began: Bool) {
            if began || start == nil { start = point }
            last = point
        }

        func replaysOrigin(_ point: CGPoint, scale: CGFloat) -> Bool {
            func pixel(_ value: CGPoint) -> CGPoint {
                CGPoint(x: (value.x * scale).rounded(), y: (value.y * scale).rounded())
            }
            guard let start, let last else { return false }
            return pixel(last) != pixel(start) && pixel(point) == pixel(start)
        }

        mutating func accepts(_ point: CGPoint, scale: CGFloat) -> Bool {
            if replaysOrigin(point, scale: scale) { return false }
            self = PencilCursorContact()
            return true
        }
    }
    private var cursorContact = PencilCursorContact()

    func rememberPencilContact(_ touch: UITouch) {
        guard touch.type == .pencil else { return }
        guard touch.phase != .cancelled else { cursorContact = PencilCursorContact(); return }
        if activeTool == .eraser || activeTool == .lasso {
            cursorContact.record(touch.location(in: self), began: touch.phase == .began)
        }
        rememberArchPoint(touch.preciseLocation(in: self))
    }
    private var lastHoverAzimuth: CGFloat = -.pi * 0.25
    private var lastHoverRoll: CGFloat = 0.0
    private var lastHoverAltitude: CGFloat = .pi * 0.5

    // Hover, Lasso, Shape, Tape & Pointer Overlays
    private var isPencilHovering = false
    private var isHoverRevealArmed = false
    private var hoverRevealWorkItem: DispatchWorkItem?
    private static let hoverRevealDelaySeconds: TimeInterval = 0.50
    private let hoverPreviewLayer = CAShapeLayer()
    private let lassoOverlayLayer = CAShapeLayer()
    private let shapePreviewLayer = CAShapeLayer()
    private let tapePreviewLayer = CAShapeLayer()
    private let pointerOverlayLayer = CAShapeLayer()

    // Gestures (explicitly restricted to .direct finger touches so .pencil strokes are never cancelled)
    var movableSelection: (rect: RectD, angle: Double)?
    private var selectionPan: UIPanGestureRecognizer!
    private var panGesture: UIPanGestureRecognizer!

    func selectionContains(_ point: CGPoint) -> Bool {
        guard let box = movableSelection, let viewport = renderer?.viewport else { return false }
        let p = viewport.viewToCanvas(point)
        let dx = p.x - box.rect.midX, dy = p.y - box.rect.midY
        let co = cos(box.angle), si = sin(box.angle)
        let minimum = 7 / Double(viewport.zoom)
        return abs(dx * co + dy * si) <= max(minimum, box.rect.width / 2) &&
               abs(dy * co - dx * si) <= max(minimum, box.rect.height / 2)
    }

    // Let the pane own a selection contact before PKCanvasView starts ink.
    // Its existing pinch, pan and history recognizers stay on the touch path.
    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // Gate stale hover before it reaches PencilKit's own cursor. The
        // pane recognizer alone only controls the lasso and Arch position.
        if event?.type == .hover, activeTool == .eraser, nativeSurface is NativeNoteCanvas,
           bounds.contains(point), !isHidden, isUserInteractionEnabled,
           (!settings.applePencilHoverEnabled || cursorContact.replaysOrigin(point, scale: max(1, traitCollection.displayScale))) {
            return self
        }
        let target = super.hitTest(point, with: event)
        if target != nil, event?.type == .touches,
           activeTool == .lasso || selectionContains(point) { return self }
        return target
    }

    @objc private func moveSelection(_ gesture: UIPanGestureRecognizer) {
        guard let viewport = renderer?.viewport else { return }
        switch gesture.state {
        case .began, .changed, .ended:
            let d = gesture.translation(in: self)
            interactionDelegate?.canvasDidUpdateLassoDrag(
                translation: Vec2(Double(d.x / viewport.zoom), Double(d.y / viewport.zoom)),
                ended: gesture.state == .ended)
        case .cancelled, .failed:
            interactionDelegate?.canvasDidUpdateLassoDrag(translation: .zero, ended: true)
        default: break
        }
    }
    var zoomLocked = false {
        didSet { if oldValue != zoomLocked { pinchGesture.isEnabled = !zoomLocked } }
    }
    private var pinchGesture: UIPinchGestureRecognizer!
    private var singleFingerTap: UITapGestureRecognizer!
    private var singleFingerDoubleTap: UITapGestureRecognizer!
    private var twoFingerTap: UITapGestureRecognizer!
    private var threeFingerTap: UITapGestureRecognizer!
    private var longPressGesture: UILongPressGestureRecognizer!
    private var leftEdgePanGesture: UIScreenEdgePanGestureRecognizer!
    private var hoverRecognizer: UIHoverGestureRecognizer!

    private var pinchAnchorCanvas: Vec2 = .zero
    private var initialPinchZoom: CGFloat = 1.0

    public override init(frame: CGRect) {
        self.mtkView = MTKView(frame: frame)
        self.renderer = MetalInkRenderer(mtkView: mtkView)
        super.init(frame: frame)
        setupView()
    }

    public required init?(coder: NSCoder) {
        self.mtkView = MTKView(frame: .zero)
        self.renderer = MetalInkRenderer(mtkView: mtkView)
        super.init(coder: coder)
        setupView()
    }

    private func setupView() {
        isMultipleTouchEnabled = true
        backgroundColor = .clear

        mtkView.frame = bounds
        mtkView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        mtkView.isUserInteractionEnabled = false
        mtkView.isPaused = true
        mtkView.enableSetNeedsDisplay = true
        addSubview(mtkView)

        hoverPreviewLayer.fillColor = UIColor.clear.cgColor
        hoverPreviewLayer.strokeColor = UIColor.systemBlue.withAlphaComponent(0.65).cgColor
        hoverPreviewLayer.lineWidth = 1.25
        hoverPreviewLayer.isHidden = true
        layer.addSublayer(hoverPreviewLayer)

        lassoOverlayLayer.fillColor = UIColor.systemBlue.withAlphaComponent(0.08).cgColor
        lassoOverlayLayer.strokeColor = UIColor.systemBlue.cgColor
        lassoOverlayLayer.lineWidth = 1.75
        lassoOverlayLayer.lineDashPattern = [6, 4]
        layer.addSublayer(lassoOverlayLayer)

        shapePreviewLayer.fillColor = UIColor.clear.cgColor
        shapePreviewLayer.strokeColor = UIColor.white.cgColor
        shapePreviewLayer.lineWidth = 2.0
        shapePreviewLayer.lineCap = .round
        shapePreviewLayer.lineJoin = .round
        shapePreviewLayer.actions = ["path": NSNull(), "strokeColor": NSNull(), "fillColor": NSNull(),
                                     "lineWidth": NSNull(), "lineDashPattern": NSNull()]
        layer.addSublayer(shapePreviewLayer)

        tapePreviewLayer.fillColor = UIColor.clear.cgColor
        tapePreviewLayer.strokeColor = UIColor.systemYellow.withAlphaComponent(0.75).cgColor
        tapePreviewLayer.lineWidth = 28.0
        tapePreviewLayer.lineCap = .round
        tapePreviewLayer.lineJoin = .round
        layer.addSublayer(tapePreviewLayer)

        pointerOverlayLayer.fillColor = UIColor.clear.cgColor
        pointerOverlayLayer.strokeColor = UIColor.systemRed.withAlphaComponent(0.92).cgColor
        pointerOverlayLayer.lineWidth = 5.0
        pointerOverlayLayer.lineCap = .round
        pointerOverlayLayer.lineJoin = .round
        pointerOverlayLayer.shadowColor = UIColor.systemRed.cgColor
        pointerOverlayLayer.shadowRadius = 9.0
        pointerOverlayLayer.shadowOpacity = 0.85
        pointerOverlayLayer.shadowOffset = .zero
        layer.addSublayer(pointerOverlayLayer)

        let fingerOnly = [NSNumber(value: UITouch.TouchType.direct.rawValue)]

        // Non-interfering touch-down observer so tapping/drawing on either Split pane immediately focuses it
        let touchObserver = VeritasInstantTouchObserverGesture { [weak self] in
            self?.onAnyTouchInteraction?()
        }
        addGestureRecognizer(touchObserver)

        // Single-finger / multi-finger pan & pinch zoom (never steals or cancels Apple Pencil)
        panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        panGesture.minimumNumberOfTouches = 1
        panGesture.maximumNumberOfTouches = 2
        panGesture.allowedTouchTypes = fingerOnly
        panGesture.delaysTouchesBegan = false
        panGesture.delaysTouchesEnded = false
        panGesture.cancelsTouchesInView = false
        panGesture.delegate = self
        addGestureRecognizer(panGesture)
        selectionPan = UIPanGestureRecognizer(target: self, action: #selector(moveSelection(_:)))
        selectionPan.maximumNumberOfTouches = 1
        selectionPan.allowedTouchTypes = fingerOnly + [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        selectionPan.delegate = self
        addGestureRecognizer(selectionPan)
        panGesture.require(toFail: selectionPan)

        pinchGesture = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinchGesture.allowedTouchTypes = fingerOnly
        pinchGesture.delaysTouchesBegan = false
        pinchGesture.delaysTouchesEnded = false
        pinchGesture.cancelsTouchesInView = false
        pinchGesture.delegate = self
        addGestureRecognizer(pinchGesture)

        // Single-finger tap (Tape reveal, Text placement, or outside Lasso clear)
        singleFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleFingerTap(_:)))
        singleFingerTap.numberOfTouchesRequired = 1
        singleFingerTap.numberOfTapsRequired = 1
        singleFingerTap.allowedTouchTypes = fingerOnly + [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        singleFingerTap.delaysTouchesBegan = false
        singleFingerTap.delaysTouchesEnded = false
        singleFingerTap.cancelsTouchesInView = false
        singleFingerTap.delegate = self
        addGestureRecognizer(singleFingerTap)

        // Single-finger double-tap (Text box word selection or PDF text word selection)
        singleFingerDoubleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleFingerDoubleTap(_:)))
        singleFingerDoubleTap.numberOfTouchesRequired = 1
        singleFingerDoubleTap.numberOfTapsRequired = 2
        singleFingerDoubleTap.allowedTouchTypes = fingerOnly
        singleFingerDoubleTap.delaysTouchesBegan = false
        singleFingerDoubleTap.delaysTouchesEnded = false
        singleFingerDoubleTap.cancelsTouchesInView = false
        singleFingerDoubleTap.delegate = self
        addGestureRecognizer(singleFingerDoubleTap)

        // Two-finger tap -> Undo, Three-finger tap -> Redo
        twoFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleTwoFingerTap(_:)))
        twoFingerTap.numberOfTouchesRequired = 2
        twoFingerTap.numberOfTapsRequired = 1
        twoFingerTap.allowedTouchTypes = fingerOnly
        twoFingerTap.delaysTouchesBegan = false
        twoFingerTap.delaysTouchesEnded = false
        twoFingerTap.cancelsTouchesInView = false
        twoFingerTap.delegate = self
        addGestureRecognizer(twoFingerTap)

        threeFingerTap = UITapGestureRecognizer(target: self, action: #selector(handleThreeFingerTap(_:)))
        threeFingerTap.numberOfTouchesRequired = 3
        threeFingerTap.numberOfTapsRequired = 1
        threeFingerTap.allowedTouchTypes = fingerOnly
        threeFingerTap.delaysTouchesBegan = false
        threeFingerTap.delaysTouchesEnded = false
        threeFingerTap.cancelsTouchesInView = false
        threeFingerTap.delegate = self
        addGestureRecognizer(threeFingerTap)

        singleFingerTap.require(toFail: twoFingerTap)
        twoFingerTap.require(toFail: threeFingerTap)

        // Left-edge finger swipe to open multi-note switcher without interfering with Pencil ink
        leftEdgePanGesture = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleLeftEdgeSwipe(_:)))
        leftEdgePanGesture.edges = .left
        leftEdgePanGesture.allowedTouchTypes = fingerOnly
        leftEdgePanGesture.delaysTouchesBegan = false
        leftEdgePanGesture.cancelsTouchesInView = false
        leftEdgePanGesture.delegate = self
        addGestureRecognizer(leftEdgePanGesture)

        // Long-press on blank canvas to drop Pin / Quick Insert capsule (direct finger only)
        longPressGesture = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPressGesture.minimumPressDuration = 0.48
        longPressGesture.allowableMovement = 14
        longPressGesture.allowedTouchTypes = fingerOnly
        longPressGesture.delaysTouchesBegan = false
        longPressGesture.cancelsTouchesInView = false
        longPressGesture.delegate = self
        addGestureRecognizer(longPressGesture)

        // Apple Pencil hover nib preview (restricted to Pencil touch type so trackpad/mouse pointers never lock finger gestures)
        hoverRecognizer = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        hoverRecognizer.delegate = self
        hoverRecognizer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        addGestureRecognizer(hoverRecognizer)
        NotificationCenter.default.addObserver(self, selector: #selector(pencilWillResignActive(_:)),
                                               name: UIApplication.willResignActiveNotification, object: nil)

        // Apple Pencil barrel double-tap interaction
        let interaction = UIPencilInteraction()
        interaction.delegate = self
        interaction.isEnabled = isActiveSplitPane
        addInteraction(interaction)
        self.pencilInteraction = interaction

        // Prevent iPadOS Scribble from hijacking Apple Pencil strokes on the canvas
        let scribble = UIScribbleInteraction(delegate: self)
        addInteraction(scribble)
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            invalidatePencilPosition()
            flushNativeInk()
            VeritasFingerModifierTracker.shared.detach(listener: self)
        } else {
            VeritasFingerModifierTracker.shared.attach(to: window, listener: self)
        }
    }

    func modifierStateDidChange() {
        if activeTool == .shapes && shapeStartPoint != nil {
            updateShapePreviewOverlay()
        } else if activeHoldLine != nil {
            updateHoldLinePreviewOverlay()
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        if let sample = archSample, sample.size != bounds.size { invalidatePencilPosition() }
        if let renderer {
            let clamped = clampedViewport(renderer.viewport)
            if clamped != renderer.viewport {
                renderer.viewport = clamped
                mtkView.setNeedsDisplay()
            }
            nativeSurface?.viewportDidChange()
        }
    }

    public func setPanOneFingerEnabled(_ enabled: Bool) {
        let minimum = (enabled || settings.fingerPansOnly) ? 1 : 2
        let types = (activeTool == .pan ? [UITouch.TouchType.direct, .pencil] : [.direct])
            .map { NSNumber(value: $0.rawValue) }
        if panGesture.allowedTouchTypes != types { panGesture.allowedTouchTypes = types }
        if panGesture.minimumNumberOfTouches != minimum { panGesture.minimumNumberOfTouches = minimum }
    }

    // MARK: - Render Loop Idle Guard (Priority 2)

    /// The canvas is strictly draw-on-demand: `MTKView.isPaused == true` with
    /// `enableSetNeedsDisplay == true`, so Metal only draws in response to an explicit
    /// `setNeedsDisplay()`. There is no `CADisplayLink` and no repeating timer anywhere in the
    /// ink engine, so with no stroke in flight and no audio playback highlight the render loop
    /// is fully idle.
    ///
    /// This guard re-asserts that invariant whenever a gesture finishes: it pauses the view and
    /// drops any lingering active-stroke overlay snapshot. It can only ever *pause* (never
    /// resume), so it adds no per-frame latency and cannot affect ink responsiveness.
    private func pauseRenderLoopIfIdle() {
        let hasLivePreview = liveBuilder != nil
            || activeHoldLine != nil
            || isErasingActive
            || shapeStartPoint != nil
            || !tapePoints.isEmpty
            || !pointerTrail.isEmpty
            || isDraggingLassoSelection
        guard !hasLivePreview else { return }
        renderer?.activeStrokeSnapshot = nil
        if !mtkView.isPaused {
            mtkView.isPaused = true
        }
    }

    // MARK: - Predicted-Touch Discard (Priority 3)

    /// Discards every predicted-touch segment of the in-flight stroke, marks the canvas region
    /// those predictions covered as dirty, and forces a redraw from committed geometry only.
    ///
    /// Returns the dirty rect (canvas space) if anything was discarded. Transient predictions only:
    /// the committed stroke and the `.veritas` model are never modified here.
    @discardableResult
    private func discardPredictedGeometryAndInvalidate() -> RectD? {
        guard let builder = liveBuilder else { return nil }
        let predicted = builder.currentPredictedSegments()
        // Even with no predicted segments the live overlay may still be showing, so always drop it
        // and request one redraw; only touch the dirty-rect bookkeeping when predictions existed.
        let dirty: RectD? = predicted.isEmpty
            ? nil
            : (unionCanvasBounds(of: predicted) ?? unionCanvasBounds(of: builder.currentCommittedSegments()))
        if !predicted.isEmpty {
            builder.setPredicted([])
        }
        renderer?.activeStrokeSnapshot = nil
        if let dirty { renderer?.noteDirtyCanvasRect(dirty) }
        mtkView.setNeedsDisplay()
        return dirty
    }

    /// Canvas-space union bounds of a segment list (control points included).
    private func unionCanvasBounds(of segments: [CubicInkSegment]) -> RectD? {
        guard let first = segments.first else { return nil }
        var rect = RectD(x: first.p0.x, y: first.p0.y, width: 0, height: 0)
        for seg in segments {
            for p in [seg.p0, seg.cp1, seg.cp2, seg.p1] {
                rect = rect.union(RectD(x: p.x, y: p.y, width: 0, height: 0))
            }
        }
        return rect
    }

    // MARK: - UIScribbleInteractionDelegate

    public func scribbleInteraction(_ interaction: UIScribbleInteraction, shouldBeginAt location: CGPoint) -> Bool {
        false
    }

    // MARK: - 240Hz Raw Touch Pipeline (Coalesced + Predicted + Strict Palm Rejection)

    private func pruneEndedPencil() {
        guard let touch = activePencilTouch,
              touch.phase == .ended || touch.phase == .cancelled || touch.window == nil else { return }
        activePencilTouch = nil
        // UIKit can report lift to a recognizer before touchesEnded. A
        // completed contour must still reach the selection delegate once.
        if activeTool == .lasso, touch.phase == .ended,
           isDraggingLassoSelection || !lassoPoints.isEmpty {
            endDrawingTouch(touch, event: nil)
        } else {
            commitPartialOnCancelOrClear()
        }
    }

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        VeritasFingerModifierTracker.shared.handleTouchesBegan(touches, event: event)
        pruneEndedPencil()
        guard nativeSurface?.inputEnabled != true else { return }
        guard activeTool != .pan, !touches.contains(where: { selectionContains($0.location(in: self)) }) else { return }
        let pencilTouches = touches.filter { $0.type == .pencil }
        if !pencilTouches.isEmpty {
            if shouldResignFirstResponderOnTouch && activeTool != .textBox {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
            activeFingerDrawTouch = nil
            if activePencilTouch == nil, let firstPencil = pencilTouches.first {
                interactionDelegate?.canvasDidStartDrawingInteraction()
                if activeTool == .lasso {
                    resetPencilHover()
                    rememberPencilContact(firstPencil)
                }
                cancelDelayedHoverPreviewReveal()
                Self.withoutImplicitActions {
                    hoverPreviewLayer.isHidden = true
                }
                if beginDrawingTouch(firstPencil, event: event) {
                    activePencilTouch = firstPencil
                }
            }
            return
        }

        // Strict Finger-Pan Mode: finger touches only pan/pinch/tap (never draw strokes/lasso/tape)
        if settings.fingerPansOnly {
            return
        }

        // A second direct touch arriving mid finger-draw must never smear the
        // in-flight stroke across canvas coordinates. Shapes keep drawing (the
        // extra finger is the Shift constraint modifier); every other finger
        // tool flushes what it has so a following two-finger pan/pinch wins.
        if activePencilTouch == nil, !isPencilHovering,
           activeFingerDrawTouch != nil, activeTool != .shapes,
           touches.contains(where: { $0.type == .direct }) {
            commitPartialOnCancelOrClear()
            activeFingerDrawTouch = nil
            return
        }

        if activePencilTouch != nil || isPencilHovering || (event?.allTouches?.count ?? 0) > 1 {
            return
        }

        if activeTool == .pan || activeTool == .ruler || activeTool == .textBox {
            return
        }

        if let firstDirect = touches.first(where: { $0.type == .direct }) {
            if firstDirect.majorRadius > 32.0 {
                return
            }
            if activeTool == .shapes, let renderer {
                let pt = renderer.viewport.viewToCanvas(firstDirect.location(in: self))
                scheduleTapHoldFill(at: pt)
            }
            activeFingerDrawTouch = firstDirect
            interactionDelegate?.canvasDidStartDrawingInteraction()
            beginDrawingTouch(firstDirect, event: event)
        }
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        VeritasFingerModifierTracker.shared.syncFromEvent(event)
        holdFillWorkItem?.cancel()

        if let pencil = activePencilTouch, touches.contains(pencil) {
            if activeTool == .lasso { rememberPencilContact(pencil) }
            continueDrawingTouch(pencil, event: event)
            return
        }
        if activePencilTouch == nil && !isPencilHovering,
           let direct = activeFingerDrawTouch, touches.contains(direct) {
            continueDrawingTouch(direct, event: event)
        }
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        defer { pauseRenderLoopIfIdle() }
        holdSnapWorkItem?.cancel()
        holdSnapWorkItem = nil
        holdFillWorkItem?.cancel()
        holdFillWorkItem = nil

        if let pencil = activePencilTouch, touches.contains(pencil) {
            if activeTool == .lasso { rememberPencilContact(pencil) }
            if activeTool == .lasso { activePencilTouch = nil }
            endDrawingTouch(pencil, event: event)
            activePencilTouch = nil
            cancelDelayedHoverPreviewReveal()
            Self.withoutImplicitActions { hoverPreviewLayer.isHidden = true }
            if activeTool != .lasso && nativeSurface?.inputEnabled != true && isPencilHovering && settings.applePencilHoverEnabled {
                if usesDelayedHoverPreview {
                    scheduleHoverPreviewRevealIfNeeded()
                } else if let pt = lastHoverLocation {
                    isHoverRevealArmed = true
                    Self.withoutImplicitActions {
                        updateHoverPreviewAppearance(at: pt)
                        hoverPreviewLayer.isHidden = false
                    }
                }
            }
            VeritasFingerModifierTracker.shared.handleTouchesEnded(touches, event: event)
            return
        }
        if let direct = activeFingerDrawTouch, touches.contains(direct) {
            endDrawingTouch(direct, event: event)
            activeFingerDrawTouch = nil
            VeritasFingerModifierTracker.shared.handleTouchesEnded(touches, event: event)
            return
        }
        VeritasFingerModifierTracker.shared.handleTouchesEnded(touches, event: event)
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        defer { pauseRenderLoopIfIdle() }
        VeritasFingerModifierTracker.shared.handleTouchesEnded(touches, event: event)
        holdSnapWorkItem?.cancel()
        holdSnapWorkItem = nil
        holdFillWorkItem?.cancel()
        holdFillWorkItem = nil

        if let pencil = activePencilTouch, touches.contains(pencil) {
            cursorContact = PencilCursorContact()
            commitPartialOnCancelOrClear()
            activePencilTouch = nil
            cancelDelayedHoverPreviewReveal()
            Self.withoutImplicitActions { hoverPreviewLayer.isHidden = true }
            if isPencilHovering && settings.applePencilHoverEnabled && usesDelayedHoverPreview {
                scheduleHoverPreviewRevealIfNeeded()
            }
            return
        }
        if let direct = activeFingerDrawTouch, touches.contains(direct) {
            commitPartialOnCancelOrClear()
            activeFingerDrawTouch = nil
        }
    }

    private func clampPoint(_ pt: Vec2, to rect: RectD) -> Vec2 {        Vec2(
            min(max(pt.x, rect.minX), rect.maxX),
            min(max(pt.y, rect.minY), rect.maxY)
        )
    }

    /// Bounds any content created by dragging (ink strokes, shapes, tapes)
    /// while drawing in a paged layout.
    ///
    /// Pages are stacked edge-to-edge (zero gap), so content is allowed to run
    /// vertically across a page seam and continue onto the adjacent page — like
    /// writing on one continuous sheet. It is still confined to the page column
    /// horizontally, so nothing can spill past the left/right page edges, and
    /// vertically to the first/last page so it can't run off the document.
    func drawingClampBounds(forSheet sheet: RectD) -> RectD {
        guard layoutMode != .whiteboard, canvasContentHeight > 0 else { return sheet }
        let bottom = canvasContentHeight
        guard bottom > sheet.height else { return sheet }
        return RectD(x: sheet.x, y: 0, width: sheet.width, height: bottom)
    }

    private func clampSample(_ sample: StrokeInputSample, to rect: RectD?) -> StrokeInputSample {
        guard let rect else { return sample }
        let clamped = clampPoint(sample.position, to: rect)
        if clamped == sample.position { return sample }
        return StrokeInputSample(
            position: clamped,
            timestamp: sample.timestamp,
            force: sample.force,
            altitude: sample.altitude,
            azimuth: sample.azimuth,
            isPredicted: sample.isPredicted,
            estimationIndex: sample.estimationIndex
        )
    }

    private func pointHitsCurrentLassoSelection(_ pt: Vec2) -> Bool {
        if let selRect = currentLassoSelectionRect, selRect.width > 0, selRect.height > 0 {
            return selRect.contains(pt)
        }
        return false
    }

    @discardableResult
    private func beginDrawingTouch(_ touch: UITouch, event: UIEvent?) -> Bool {
        guard let renderer else { return false }
        holdSnapWorkItem?.cancel()
        holdSnapWorkItem = nil
        activeHoldLine = nil
        let coalesced = event?.coalescedTouches(for: touch) ?? [touch]
        var samples = makeSamples(from: coalesced, viewport: renderer.viewport, isPredicted: false)
        guard let first = samples.first else { return false }

        switch activeTool {
        case .pen, .fountain, .pencil, .applePen, .highlighter:
            if layoutMode != .whiteboard, let lookup = pageBoundsForPoint {
                guard let sheet = lookup(first.position) else {
                    activeDrawingPageBounds = nil
                    return false
                }
                activeDrawingPageBounds = drawingClampBounds(forSheet: sheet)
                samples = samples.map { clampSample($0, to: sheet) }
            } else {
                activeDrawingPageBounds = nil
            }
            guard let boundedFirst = samples.first else { return false }

            snappedRulerEdge = matchingRulerEdge(near: boundedFirst.position)
            snappedCompassArc = nil
            if let edge = snappedRulerEdge {
                samples = samples.map { clampSample(projectSample($0, onto: edge), to: activeDrawingPageBounds) }
            } else if let compass = matchingCompassRing(near: boundedFirst.position) {
                snappedCompassArc = compass
                samples = samples.map { clampSample(projectSample($0, ontoCompass: compass), to: activeDrawingPageBounds) }
            }
            lastHoldMotionAnchor = samples.first?.position

            let toolKind = currentInkToolKind()
            let pageIdx = pageHeightProvider?(boundedFirst.position) ?? 0
            let currentZoom = Double(renderer.viewport.zoom)
            let currentScale = Double(max(mtkView.contentScaleFactor, 1.0))
            let builder = LiveInkStrokeBuilder(
                tool: toolKind,
                dashPattern: activeDashPattern,
                color: activeColor,
                baseWidth: activeBaseWidth,
                nibAngle: activeNibAngle,
                pageIndex: pageIdx,
                audioOffsetSeconds: activeAudioOffsetProvider?(),
                preset: calibrationPreset,
                zoomScale: currentZoom,
                screenScale: currentScale
            )
            builder.appendCoalesced(samples)
            self.liveBuilder = builder
            updateRendererActiveSnapshot()

        case .shapes:
            if layoutMode != .whiteboard, let lookup = pageBoundsForPoint {
                guard let sheet = lookup(first.position) else {
                    activeDrawingPageBounds = nil
                    return false
                }
                activeDrawingPageBounds = drawingClampBounds(forSheet: sheet)
            } else {
                activeDrawingPageBounds = nil
            }
            let clamped = activeDrawingPageBounds.map { clampPoint(first.position, to: $0) } ?? first.position
            shapePreviewCommit = nil
            shapeStartPoint = clamped
            shapeCurrentPoint = clamped
            updateShapePreviewOverlay()
            return true

        case .eraser:
            activeDrawingPageBounds = nil
            snappedRulerEdge = matchingRulerEdge(near: first.position)
            snappedCompassArc = nil
            let startPt = snappedRulerEdge.map { projectSample(first, onto: $0).position } ?? first.position
            if !isErasingActive {
                isErasingActive = true
                eraseSessionRemovedIDs.removeAll(keepingCapacity: true)
                eraseSessionAddedByID.removeAll(keepingCapacity: true)
                lastShapeErasePoint = nil
                interactionDelegate?.canvasDidBeginEraseGesture()
            }
            lastErasePoint = startPt
            performErase(from: startPt, to: startPt, altitude: first.altitude)

        case .lasso:
            activeDrawingPageBounds = nil
            let hasActiveSel = (currentLassoSelectionRect?.width ?? 0) > 0 || currentLassoPolygon.count >= 3
            if hasActiveSel && lassoCombineModeIsReplace && pointHitsCurrentLassoSelection(first.position) {
                isDraggingLassoSelection = true
                lassoDragAnchor = first.position
                lassoPoints.removeAll()
                updateLassoOverlay()
                return true
            }
            if hasActiveSel && lassoCombineModeIsReplace {
                interactionDelegate?.canvasDidClearLassoSelection()
            }
            isDraggingLassoSelection = false
            lassoDragAnchor = nil
            lassoPoints = [first.position]
            updateLassoOverlay()

        case .tape:
            if layoutMode != .whiteboard, let lookup = pageBoundsForPoint {
                guard let sheet = lookup(first.position) else {
                    activeDrawingPageBounds = nil
                    return false
                }
                activeDrawingPageBounds = drawingClampBounds(forSheet: sheet)
            } else {
                activeDrawingPageBounds = nil
            }
            let clamped = activeDrawingPageBounds.map { clampPoint(first.position, to: $0) } ?? first.position
            tapePoints = [clamped]
            updateTapePreviewOverlay()
            return true

        case .pointer:
            activeDrawingPageBounds = nil
            pointerFadeWorkItem?.cancel()
            pointerFadeWorkItem = nil
            pointerCleanupWorkItem?.cancel()
            pointerCleanupWorkItem = nil
            pointerOverlayLayer.removeAnimation(forKey: "fadePointer")
            pointerOverlayLayer.opacity = 1.0
            pointerTrail = [first.position]
            updatePointerOverlay()
            return true

        case .textBox:
            activeDrawingPageBounds = nil
            if layoutMode != .whiteboard, let lookup = pageBoundsForPoint, lookup(first.position) == nil {
                return false
            }
            interactionDelegate?.canvasDidTapTextCanvas(at: first.position)
            return true

        case .ruler, .pan, .insertSpace:
            // `.insertSpace` is fully handled by the host's SwiftUI insertion-line
            // overlay, so the canvas itself never begins an ink gesture for it.
            activeDrawingPageBounds = nil
            return false
        }
        return true
    }

    private func continueDrawingTouch(_ touch: UITouch, event: UIEvent?) {
        guard let renderer else { return }
        let coalesced = event?.coalescedTouches(for: touch) ?? [touch]
        var samples = makeSamples(from: coalesced, viewport: renderer.viewport, isPredicted: false)
        let predictedRaw = event?.predictedTouches(for: touch) ?? []
        var predictedSamples = makeSamples(from: predictedRaw, viewport: renderer.viewport, isPredicted: true)

        if var holdLine = activeHoldLine, let last = samples.last {
            var targetEnd = holdLine.sheetBounds.map { clampPoint(last.position, to: $0) } ?? last.position
            if VeritasFingerModifierTracker.shared.isShiftHeld {
                targetEnd = VeritasShapeConstraintHelper.snapEndpoint45(
                    from: holdLine.start,
                    to: targetEnd,
                    bounds: holdLine.sheetBounds
                )
            }
            holdLine.end = targetEnd
            activeHoldLine = holdLine
            updateHoldLinePreviewOverlay()
            return
        }

        switch activeTool {
        case .pen, .fountain, .pencil, .applePen, .highlighter:
            guard let builder = liveBuilder else { return }
            if let sheet = activeDrawingPageBounds {
                samples = samples.map { clampSample($0, to: sheet) }
                predictedSamples = predictedSamples.map { clampSample($0, to: sheet) }
            }
            if let edge = snappedRulerEdge {
                samples = samples.map { clampSample(projectSample($0, onto: edge), to: activeDrawingPageBounds) }
                predictedSamples = predictedSamples.map { clampSample(projectSample($0, onto: edge), to: activeDrawingPageBounds) }
            } else if let compass = snappedCompassArc {
                samples = samples.map { clampSample(projectSample($0, ontoCompass: compass), to: activeDrawingPageBounds) }
                predictedSamples = predictedSamples.map { clampSample(projectSample($0, ontoCompass: compass), to: activeDrawingPageBounds) }
            }
            if let lastPos = samples.last?.position,
               let anchor = lastHoldMotionAnchor,
               lastPos.distance(to: anchor) > 4.5 {
                lastHoldMotionAnchor = lastPos
                holdSnapWorkItem?.cancel()
                scheduleHoldToSnap()
            } else if holdSnapWorkItem == nil && snappedRulerEdge == nil && snappedCompassArc == nil {
                scheduleHoldToSnap()
            }

            builder.preset = calibrationPreset
            builder.appendCoalesced(samples)
            builder.setPredicted(predictedSamples)
            updateRendererActiveSnapshot()

        case .shapes:
            guard shapeStartPoint != nil else { return }
            if let last = samples.last {
                let pt = activeDrawingPageBounds.map { clampPoint(last.position, to: $0) } ?? last.position
                shapeCurrentPoint = pt
                updateShapePreviewOverlay()
            }

        case .eraser:
            for (idx, s) in samples.enumerated() {
                let pt = snappedRulerEdge.map { projectSample(s, onto: $0).position } ?? s.position
                let prev = lastErasePoint ?? pt
                if idx < samples.count - 1 && prev.distance(to: pt) < 1.5 {
                    continue
                }
                performErase(from: prev, to: pt, altitude: s.altitude)
                lastErasePoint = pt
            }

        case .lasso:
            if isDraggingLassoSelection, let anchor = lassoDragAnchor, let last = samples.last {
                let delta = last.position - anchor
                if !renderer.selectedStrokeIDs.isEmpty {
                    renderer.selectedStrokeTranslation = delta
                    nativeSurface?.selectionDidMove()
                    mtkView.setNeedsDisplay()
                }
                interactionDelegate?.canvasDidUpdateLassoDrag(translation: delta, ended: false)
                return
            }
            if lassoBoxMode {
                if let last = samples.last, let first = lassoPoints.first {
                    lassoPoints = [
                        first,
                        Vec2(last.position.x, first.y),
                        last.position,
                        Vec2(first.x, last.position.y)
                    ]
                }
            } else {
                for s in samples {
                    if let prev = lassoPoints.last, prev.distance(to: s.position) < 2.0 { continue }
                    lassoPoints.append(s.position)
                }
            }
            updateLassoOverlay()

        case .tape:
            guard !tapePoints.isEmpty else { return }
            for s in samples {
                let pt = activeDrawingPageBounds.map { clampPoint(s.position, to: $0) } ?? s.position
                if let prev = tapePoints.last, prev.distance(to: pt) < 2.5 { continue }
                tapePoints.append(pt)
            }
            updateTapePreviewOverlay()

        case .pointer:
            if activePointerHasTail {
                // Keep FULL tail from first contact until lift!
                for s in samples {
                    if let prev = pointerTrail.last, prev.distance(to: s.position) < 1.5 { continue }
                    pointerTrail.append(s.position)
                }
            } else if let last = samples.last {
                pointerTrail = [last.position]
            }
            updatePointerOverlay()

        default:
            break
        }
    }

    private func endDrawingTouch(_ touch: UITouch, event: UIEvent?) {
        guard let renderer else { return }
        let coalesced = event?.coalescedTouches(for: touch) ?? [touch]
        var samples = makeSamples(from: coalesced, viewport: renderer.viewport, isPredicted: false)
        let sheetBounds = activeDrawingPageBounds

        if let holdLine = activeHoldLine {
            let rawEnd = samples.last?.position ?? holdLine.end
            var finalEnd = holdLine.sheetBounds.map { clampPoint(rawEnd, to: $0) } ?? rawEnd
            if VeritasFingerModifierTracker.shared.isShiftHeldForCommit(endingTouch: touch) {
                finalEnd = VeritasShapeConstraintHelper.snapEndpoint45(
                    from: holdLine.start,
                    to: finalEnd,
                    bounds: holdLine.sheetBounds
                )
                // The modifier fingers lift right after this commit — mark it
                // so their lift is never read as a two-finger-tap Undo.
                VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
            }
            activeHoldLine = nil
            activeDrawingPageBounds = nil
            liveBuilder = nil
            snappedRulerEdge = nil
            snappedCompassArc = nil
            lastHoldMotionAnchor = nil
            renderer.activeStrokeSnapshot = nil
            mtkView.setNeedsDisplay()
            shapePreviewLayer.path = nil
            shapePreviewLayer.lineDashPattern = nil
            interactionDelegate?.canvasDidCommitHoldSnappedLine(
                start: holdLine.start,
                end: finalEnd,
                color: holdLine.color,
                width: holdLine.baseWidth,
                dashPattern: holdLine.dashPattern,
                pageIndex: holdLine.pageIndex
            )
            return
        }

        activeDrawingPageBounds = nil

        switch activeTool {
        case .pen, .fountain, .pencil, .applePen, .highlighter:
            guard let builder = liveBuilder else { return }
            if let sheetBounds {
                samples = samples.map { clampSample($0, to: sheetBounds) }
            }
            if let edge = snappedRulerEdge {
                samples = samples.map { clampSample(projectSample($0, onto: edge), to: sheetBounds) }
            } else if let compass = snappedCompassArc {
                samples = samples.map { clampSample(projectSample($0, ontoCompass: compass), to: sheetBounds) }
            }
            builder.appendCoalesced(samples)
            let finished = builder.finalizeStroke()
            self.liveBuilder = nil
            self.snappedRulerEdge = nil
            self.snappedCompassArc = nil
            self.lastHoldMotionAnchor = nil
            renderer.activeStrokeSnapshot = nil

            let zoom = Double(renderer.viewport.zoom)
            let screenScale = Double(max(mtkView.contentScaleFactor, 1.0))
            let stab = calibrationPreset.stabilizationStrength
            let wobble = calibrationPreset.enableWobbleSmoother
            DispatchQueue.global(qos: .utility).async {
                let stats = InkWidthPhysics.widthMultiplierStats(for: finished)
                let endZones = InkWidthPhysics.endZoneWidthMultipliers(
                    for: finished,
                    zoomScale: zoom,
                    screenScale: screenScale,
                    screenPixels: 12.0
                )
                let capDeg = StrokeTessellator.capJunctionAngleDegrees(segments: finished.segments, zoomScale: zoom)
                let appVer = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
                let appBuild = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "1"
                AppLogManager.shared.log(
                    .info,
                    category: "INK",
                    String(
                        format: "Stroke tool=%@ base=%.2fpt mult(min=%.3fx mean=%.3fx max=%.3fx) first12px=%.3fx last12px=%.3fx capStep=(%.2fdeg,%.2fdeg) zoom=%.2f scale=%.1f stab=%.2f wobble=%d build=%@ (%@) commit=%@ segs=%d",
                        finished.tool.rawValue,
                        finished.baseWidth,
                        stats.min,
                        stats.mean,
                        stats.max,
                        endZones.firstPx,
                        endZones.lastPx,
                        capDeg.startDeg,
                        capDeg.endDeg,
                        zoom,
                        screenScale,
                        stab,
                        wobble ? 1 : 0,
                        appVer,
                        appBuild,
                        AppLogManager.buildCommitTag,
                        finished.segments.count
                    )
                )
            }
            commitGuidedStroke(finished)

        case .shapes:
            if let start = shapeStartPoint, let rawEnd = samples.last?.position ?? shapeCurrentPoint {
                let clampedEnd = sheetBounds.map { clampPoint(rawEnd, to: $0) } ?? rawEnd
                let shiftForCommit = VeritasFingerModifierTracker.shared.isShiftHeldForCommit(endingTouch: touch)
                let end = shiftForCommit
                    ? VeritasShapeConstraintHelper.constrainedBoxEnd(
                        kind: activeShapeKind,
                        start: start,
                        end: clampedEnd,
                        bounds: sheetBounds
                    )
                    : clampedEnd
                if shiftForCommit {
                    // Pencil-up-then-fingers-up must keep the snapped shape:
                    // flag the commit so the modifier pair's lift can't be read
                    // as a two-finger-tap Undo (which erased the fresh shape).
                    VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
                }
                let minX = min(start.x, end.x)
                let minY = min(start.y, end.y)
                let w = abs(end.x - start.x)
                let h = abs(end.y - start.y)
                if w > 8 || h > 8 {
                    let rect = RectD(x: minX, y: minY, width: max(12, w), height: max(12, h))
                    if activeShapeKind == .connector || activeShapeKind == .arrow || activeShapeKind == .orthogonalArrow {
                        interactionDelegate?.canvasDidCreateInteractiveShape(
                            kind: activeShapeKind,
                            rect: rect,
                            lineStart: start,
                            lineEnd: end
                        )
                    } else {
                        interactionDelegate?.canvasDidCreateInteractiveShape(
                            kind: activeShapeKind,
                            rect: rect,
                            lineStart: nil,
                            lineEnd: nil
                        )
                    }
                }
            }
            shapeStartPoint = nil
            shapeCurrentPoint = nil
            if shapePreviewCommit == nil { shapePreviewLayer.path = nil }

        case .eraser:
            for (idx, s) in samples.enumerated() {
                let pt = snappedRulerEdge.map { projectSample(s, onto: $0).position } ?? s.position
                let prev = lastErasePoint ?? pt
                if idx < samples.count - 1 && prev.distance(to: pt) < 1.5 {
                    continue
                }
                performErase(from: prev, to: pt, altitude: s.altitude)
                lastErasePoint = pt
            }
            snappedRulerEdge = nil
            lastErasePoint = nil
            lastShapeErasePoint = nil
            flushPendingEraseBatch()
            if isErasingActive {
                isErasingActive = false
                interactionDelegate?.canvasDidEndEraseGesture()
            }

        case .lasso:
            if isDraggingLassoSelection {
                let finalDelta: Vec2
                if let anchor = lassoDragAnchor, let last = samples.last?.position {
                    finalDelta = last - anchor
                } else {
                    finalDelta = renderer.selectedStrokeTranslation
                }
                let anchorPt = lassoDragAnchor ?? samples.last?.position ?? .zero
                let dragPixels = hypot(finalDelta.x, finalDelta.y) * Double(renderer.viewport.zoom)
                isDraggingLassoSelection = false
                lassoDragAnchor = nil
                if dragPixels < 5.0 {
                    // Pencil/stylus tap inside an active lasso selection (e.g. picking a Key Object)
                    interactionDelegate?.canvasDidUpdateLassoDrag(translation: .zero, ended: true)
                    if !renderer.selectedStrokeIDs.isEmpty || renderer.selectedStrokeTranslation != .zero {
                        renderer.selectedStrokeTranslation = .zero
                        mtkView.setNeedsDisplay()
                    }
                    interactionDelegate?.canvasDidSingleFingerTapCanvas(at: samples.last?.position ?? anchorPt)
                    return
                }
                interactionDelegate?.canvasDidUpdateLassoDrag(translation: finalDelta, ended: true)
                if !renderer.selectedStrokeIDs.isEmpty || renderer.selectedStrokeTranslation != .zero {
                    renderer.selectedStrokeTranslation = .zero
                    mtkView.setNeedsDisplay()
                }
                return
            }

            // A short fast drag may have its last useful sample only at lift.
            if lassoBoxMode, let first = lassoPoints.first, let last = samples.last?.position {
                lassoPoints = [first, Vec2(last.x, first.y), last, Vec2(first.x, last.y)]
            } else if !lassoBoxMode {
                for sample in samples where sample.position != lassoPoints.last {
                    lassoPoints.append(sample.position)
                }
            }
            let bounds = RectD.bounding(points: lassoPoints)
            let span = hypot(bounds.width, bounds.height) * Double(renderer.viewport.zoom)
            if span < 8.0 {
                // Tap cleanly outside selection clears selection in replace mode; keep selection in +/− modes
                if let pt = lassoPoints.first, let hitTape = hitTestTapeStrip(at: pt) {
                    interactionDelegate?.canvasDidTapTapeStrip(id: hitTape.id)
                } else if lassoCombineModeIsReplace {
                    interactionDelegate?.canvasDidClearLassoSelection()
                }
            } else if lassoPoints.count >= 3 {
                let closedPoly = lassoPoints.last == lassoPoints.first ? lassoPoints : lassoPoints + [lassoPoints[0]]
                let selected = spatialIndex?.queryIDs(in: bounds) ?? []
                interactionDelegate?.canvasDidCompleteLasso(polygon: closedPoly, selectedIDs: selected)
            }
            lassoPoints.removeAll()
            updateLassoOverlay()

        case .tape:
            tapePreviewLayer.path = nil
            guard !tapePoints.isEmpty else { return }
            if let last = samples.last {
                let pt = sheetBounds.map { clampPoint(last.position, to: $0) } ?? last.position
                if (tapePoints.last?.distance(to: pt) ?? 0) > 1.5 {
                    tapePoints.append(pt)
                }
            }
            let bounds = RectD.bounding(points: tapePoints)
            let span = hypot(bounds.width, bounds.height)
            if span < 8.0, let tapPt = tapePoints.first {
                if let hitTape = hitTestTapeStrip(at: tapPt) {
                    interactionDelegate?.canvasDidTapTapeStrip(id: hitTape.id)
                }
            } else if tapePoints.count >= 2 {
                interactionDelegate?.canvasDidCreateTapeStrip(points: tapePoints)
            }
            tapePoints.removeAll()

        case .pointer:
            // The delayed cleanup below races with a new stroke/pointer session
            // that starts within its 0.46s window, so track it as a cancellable
            // work item and guard it against live touches.
            pointerCleanupWorkItem?.cancel()
            let cleanup = DispatchWorkItem { [weak self] in
                guard let self, self.activePencilTouch == nil, self.activeFingerDrawTouch == nil else { return }
                self.pointerTrail.removeAll()
                self.pointerOverlayLayer.path = nil
                self.pointerOverlayLayer.opacity = 1.0
                self.pointerCleanupWorkItem = nil
            }
            pointerCleanupWorkItem = cleanup
            let item = DispatchWorkItem { [weak self] in
                guard let self else { return }
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 1.0
                fade.toValue = 0.0
                fade.duration = 0.45
                fade.isRemovedOnCompletion = true
                self.pointerOverlayLayer.add(fade, forKey: "fadePointer")
                self.pointerOverlayLayer.opacity = 0.0
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.46, execute: cleanup)
            }
            pointerFadeWorkItem?.cancel()
            pointerFadeWorkItem = item
            DispatchQueue.main.asyncAfter(deadline: .now() + (activePointerHasTail ? 0.50 : 0.16), execute: item)

        default:
            break
        }
    }

    private func commitPartialOnCancelOrClear() {
        // Priority 3: a system cancellation must never leave ghost ink. Discard every
        // predicted-touch segment for the in-flight stroke, mark the region those predictions
        // covered as dirty, and force a redraw from committed geometry only — before anything is
        // committed. The `.veritas` stroke model is untouched: only transient predictions are
        // dropped.
        discardPredictedGeometryAndInvalidate()
        // Critical Shift-modifier rule: if a system cancellation lands while a
        // shape is mid-draw under a held two-finger modifier (e.g. the Pencil
        // lifting first), the shape must COMMIT with its constraint applied —
        // never be silently discarded ("reset") or committed unconstrained.
        if activeTool == .shapes,
           shapeStartPoint != nil,
           VeritasFingerModifierTracker.shared.isShiftHeldForCommit() {
            commitInFlightShapeOnCancel()
            return
        }
        if let builder = liveBuilder {
            let committedSegs = builder.currentCommittedSegments()
            self.liveBuilder = nil
            self.snappedRulerEdge = nil
            self.snappedCompassArc = nil
            self.lastHoldMotionAnchor = nil
            renderer?.activeStrokeSnapshot = nil

            if !committedSegs.isEmpty {
                let finished = builder.finalizeStroke()
                let stats = InkWidthPhysics.widthMultiplierStats(for: finished)
                AppLogManager.shared.log(
                    .warning,
                    category: "INK",
                    String(format: "touchesCancelled recovered tool=%@ base=%.2fpt mult(min=%.3fx mean=%.3fx max=%.3fx) segs=%d",
                           finished.tool.rawValue, finished.baseWidth, stats.min, stats.mean, stats.max, finished.segments.count)
                )
                commitGuidedStroke(finished)
                return
            }
        }
        cancelActiveDrawing()
    }

    /// Commits an in-flight shape during a cancellation while the Shift
    /// modifier is held — mirroring the constraint path of a normal lift so
    /// the perfect square/circle/snapped line survives untouched.
    private func commitInFlightShapeOnCancel() {
        guard let start = shapeStartPoint else {
            cancelActiveDrawing()
            return
        }
        let rawEnd = shapeCurrentPoint ?? start
        let clampedEnd = activeDrawingPageBounds.map { clampPoint(rawEnd, to: $0) } ?? rawEnd
        let end = VeritasShapeConstraintHelper.constrainedBoxEnd(
            kind: activeShapeKind,
            start: start,
            end: clampedEnd,
            bounds: activeDrawingPageBounds
        )
        shapeStartPoint = nil
        shapeCurrentPoint = nil
        activeDrawingPageBounds = nil
        shapePreviewLayer.path = nil
        shapePreviewLayer.lineDashPattern = nil
        let w = abs(end.x - start.x)
        let h = abs(end.y - start.y)
        if w > 8 || h > 8 {
            let rect = RectD(x: min(start.x, end.x), y: min(start.y, end.y), width: max(12, w), height: max(12, h))
            if activeShapeKind == .connector || activeShapeKind == .arrow || activeShapeKind == .orthogonalArrow {
                interactionDelegate?.canvasDidCreateInteractiveShape(
                    kind: activeShapeKind,
                    rect: rect,
                    lineStart: start,
                    lineEnd: end
                )
            } else {
                interactionDelegate?.canvasDidCreateInteractiveShape(
                    kind: activeShapeKind,
                    rect: rect,
                    lineStart: nil,
                    lineEnd: nil
                )
            }
            VeritasFingerModifierTracker.shared.noteConstrainedInteraction()
        }
        mtkView.setNeedsDisplay()
    }

    private func cancelActiveDrawing() {
        liveBuilder = nil
        activeHoldLine = nil
        activeDrawingPageBounds = nil
        snappedRulerEdge = nil
        snappedCompassArc = nil
        lastHoldMotionAnchor = nil
        renderer?.activeStrokeSnapshot = nil
        renderer?.selectedStrokeTranslation = .zero
        isDraggingLassoSelection = false
        lassoDragAnchor = nil
        lassoPoints.removeAll()
        updateLassoOverlay()
        shapeStartPoint = nil
        shapeCurrentPoint = nil
        shapePreviewLayer.path = nil
        shapePreviewLayer.lineDashPattern = nil
        tapePoints.removeAll()
        tapePreviewLayer.path = nil
        lastErasePoint = nil
        lastShapeErasePoint = nil
        flushPendingEraseBatch()
        if isErasingActive {
            isErasingActive = false
            interactionDelegate?.canvasDidEndEraseGesture()
        }
        pointerCleanupWorkItem?.cancel()
        pointerCleanupWorkItem = nil
        mtkView.setNeedsDisplay()
    }

    private func hitTestTapeStrip(at point: Vec2) -> TapeStrip? {
        for tape in existingTapes.reversed() {
            let pts = tape.pathPoints
            let hitR = max(16.0, tape.thickness * 0.65)
            for idx in 0..<max(0, pts.count - 1) {
                if HoldToSnapRecognizer.pointToSegmentDistance(point, pts[idx], pts[idx + 1]) <= hitR {
                    return tape
                }
            }
        }
        return nil
    }

    private func currentInkToolKind() -> InkToolKind {
        switch activeTool {
        case .fountain: return .fountain
        case .pencil: return .pencil
        case .applePen: return .applePen
        case .highlighter: return .highlighter
        default: return .pen
        }
    }

    // MARK: - Compass tracing and patterned guide geometry

    // Freeze both the guide and its measurement unit at contact.
    func inkGuide(at start: Vec2) -> (project: (Vec2) -> Vec2, unit: RulerUnit?)? {
        if let edge = matchingRulerEdge(near: start) {
            let project: (Vec2) -> Vec2 = { p in
                let delta = p - edge.start
                return edge.start + edge.dir * (delta.x * edge.dir.x + delta.y * edge.dir.y)
            }
            return (project, activeRulerGeometry?.unit)
        }
        if let circle = matchingCompassRing(near: start) {
            let project: (Vec2) -> Vec2 = { p in
                let angle = atan2(p.y - circle.center.y, p.x - circle.center.x)
                return Vec2(circle.center.x + cos(angle) * circle.radius,
                            circle.center.y + sin(angle) * circle.radius)
            }
            return (project, nil)
        }
        return nil
    }

    private func matchingRulerEdge(near pt: Vec2) -> (start: Vec2, dir: Vec2)? {
        guard let ruler = activeRulerGeometry else { return nil }
        let distA = HoldToSnapRecognizer.pointToSegmentDistance(pt, ruler.edgeAStart, ruler.edgeAEnd)
        let distB = HoldToSnapRecognizer.pointToSegmentDistance(pt, ruler.edgeBStart, ruler.edgeBEnd)

        if distA <= ruler.snapThresholdCanvas && distA <= distB {
            let dir = (ruler.edgeAEnd - ruler.edgeAStart).normalized()
            return (ruler.edgeAStart, dir)
        } else if distB <= ruler.snapThresholdCanvas {
            let dir = (ruler.edgeBEnd - ruler.edgeBStart).normalized()
            return (ruler.edgeBStart, dir)
        }
        return nil
    }

    private func projectSample(_ sample: StrokeInputSample, onto edge: (start: Vec2, dir: Vec2)) -> StrokeInputSample {
        let v = sample.position - edge.start
        let projLen = v.x * edge.dir.x + v.y * edge.dir.y
        let projected = Vec2(edge.start.x + edge.dir.x * projLen, edge.start.y + edge.dir.y * projLen)
        return StrokeInputSample(
            position: projected,
            timestamp: sample.timestamp,
            force: sample.force,
            altitude: sample.altitude,
            azimuth: sample.azimuth,
            isPredicted: sample.isPredicted,
            estimationIndex: sample.estimationIndex
        )
    }

    // MARK: - Compass Ring Arc Snap

    private func matchingCompassRing(near pt: Vec2) -> ActiveCompassGeometry? {
        guard let compass = activeCompassGeometry, compass.radius > 10 else { return nil }
        let dist = pt.distance(to: compass.center)
        if abs(dist - compass.radius) <= compass.snapThresholdCanvas {
            return compass
        }
        return nil
    }

    private func projectSample(_ sample: StrokeInputSample, ontoCompass compass: ActiveCompassGeometry) -> StrokeInputSample {
        let dx = sample.position.x - compass.center.x
        let dy = sample.position.y - compass.center.y
        let angle = atan2(dy, dx)
        let projected = Vec2(
            compass.center.x + cos(angle) * compass.radius,
            compass.center.y + sin(angle) * compass.radius
        )
        return StrokeInputSample(
            position: projected,
            timestamp: sample.timestamp,
            force: sample.force,
            altitude: sample.altitude,
            azimuth: sample.azimuth,
            isPredicted: sample.isPredicted,
            estimationIndex: sample.estimationIndex
        )
    }

    // MARK: - Hold-to-Snap & Erase

    private func scheduleHoldToSnap() {
        guard practiceCommit == nil else { return }
        holdSnapWorkItem?.cancel()
        guard snappedRulerEdge == nil, activeHoldLine == nil, activeTool != .shapes, let builder = liveBuilder else { return }
        let item = DispatchWorkItem { [weak self] in
            guard let self, let activeBuilder = self.liveBuilder, activeBuilder === builder else { return }
            let candidateStroke = activeBuilder.previewStrokeSnapshot()
            let totalArc = candidateStroke.segments.reduce(0.0) { $0 + $1.p0.distance(to: $1.p1) }
            guard totalArc >= 30.0 else { return }
            if let recognized = HoldToSnapRecognizer.recognize(stroke: candidateStroke) {
                self.holdSnapWorkItem = nil
                let previewStroke = activeBuilder.finalizeStroke()
                self.liveBuilder = nil
                self.renderer?.activeStrokeSnapshot = nil
                self.mtkView.setNeedsDisplay()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                if case .line(let start, let end) = recognized {
                    // Keep straight line interactive while Apple Pencil remains down so direction & length drag live
                    let latest = self.lastHoldMotionAnchor ?? end
                    let clampedEnd = self.activeDrawingPageBounds.map { self.clampPoint(latest, to: $0) } ?? latest
                    self.activeHoldLine = ActiveHoldSnappedLine(
                        start: start,
                        end: clampedEnd,
                        color: self.activeColor,
                        baseWidth: self.activeBaseWidth,
                        dashPattern: self.activeDashPattern,
                        pageIndex: previewStroke.pageIndex,
                        sheetBounds: self.activeDrawingPageBounds,
                        toolKind: self.currentInkToolKind()
                    )
                    self.updateHoldLinePreviewOverlay()
                } else {
                    self.activeDrawingPageBounds = nil
                    self.interactionDelegate?.canvasDidRequestHoldShapeSnap(for: previewStroke)
                }
            }
        }
        holdSnapWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.56, execute: item)
    }

    private func scheduleTapHoldFill(at point: Vec2) {
        holdFillWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.interactionDelegate?.canvasDidTapFillShape(at: point)
        }
        holdFillWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: item)
    }

    func tiltAdjustedEraserRadius(baseRadius: Double, altitude: Double) -> Double {
        NativeEraserSize.radius(manual: baseRadius, tilt: eraserTiltToSize,
                                altitude: altitude)
    }

    func performErase(from a: Vec2, to b: Vec2, altitude: Double = .pi * 0.5, excluding nativeIDs: Set<UUID> = [],
                      capturedRadius: Double? = nil) {
        let zoomFactor = min(max(Double(renderer?.viewport.zoom ?? 1.0), 0.70), 2.40)
        let tiltedRadius = tiltAdjustedEraserRadius(baseRadius: eraserRadius, altitude: altitude)
        let effectiveRadius = capturedRadius ?? max(2.5, tiltedRadius / zoomFactor)

        if let spatialIndex {
            switch eraserMode {
            case .whole:
                // Query across all pages by canvas coordinates so strokes with
                // stale pageIndex or straddling a page edge never become ghosts.
                let sweepBox = RectD.bounding(points: [a, b], padding: effectiveRadius)
                let fills = spatialIndex.hasFilledInk ? spatialIndex.queryStrokes(in: sweepBox).filter { $0.fillColor != nil && !nativeIDs.contains($0.id) } : []
                var hit = spatialIndex.strokesIntersecting(point: b, radius: effectiveRadius, pageIndex: nil)
                    .filter { !nativeIDs.contains($0.id) && $0.fillColor == nil }
                if !fills.isEmpty {
                    let sweep = CanvasInkGeometry.band([a, b], radius: effectiveRadius)
                    hit.append(contentsOf: fills.filter { CanvasInkGeometry.hits($0, region: sweep) })
                }
                if !hit.isEmpty {
                    for s in hit {
                        spatialIndex.remove(id: s.id)
                        renderer?.invalidateCache(for: s.id)
                        if eraseSessionAddedByID.removeValue(forKey: s.id) == nil {
                            eraseSessionRemovedIDs.insert(s.id)
                        }
                    }
                    mtkView.setNeedsDisplay()
                }
            case .partial:
                // Cutting a filled contour as an open spline would reconnect
                // the ends across the erased area on the next fill pass.
                let box = RectD.bounding(points: [a, b], padding: effectiveRadius)
                let fills = spatialIndex.hasFilledInk ? spatialIndex.queryStrokes(in: box).filter { $0.fillColor != nil && !nativeIDs.contains($0.id) } : []
                let excluded = fills.isEmpty ? nativeIDs : nativeIDs.union(fills.map(\.id))
                var res = spatialIndex.erasePartial(from: a, to: b, radius: effectiveRadius, pageIndex: nil, excluding: excluded)
                for ink in fills {
                    let mask = ErasedMaskPath(points: [a, b], radius: effectiveRadius)
                    if let parts = CanvasInkGeometry.cutFill(CanvasInkGeometry.inkPath(ink), template: ink, masks: [mask]) {
                        res.removedStrokeIDs.append(ink.id)
                        res.replacementStrokes.append(contentsOf: parts)
                    }
                }
                if !res.removedStrokeIDs.isEmpty {
                    for id in res.removedStrokeIDs {
                        spatialIndex.remove(id: id)
                        renderer?.invalidateCache(for: id)
                        if eraseSessionAddedByID.removeValue(forKey: id) == nil {
                            eraseSessionRemovedIDs.insert(id)
                        }
                    }
                    for rep in res.replacementStrokes where rep.isRenderableInk {
                        spatialIndex.insert(rep)
                        eraseSessionAddedByID[rep.id] = rep
                    }
                    mtkView.setNeedsDisplay()
                }
            }
        }
        if hasErasableShapesOrTapes {
            // Native input has already sampled distance and altitude.
            if capturedRadius != nil || (lastShapeErasePoint.map { $0.distance(to: b) >= 2 } ?? true) {
                lastShapeErasePoint = b
                interactionDelegate?.canvasDidEraseShapesAndTapes(from: a, to: b, radius: effectiveRadius, mode: eraserMode)
            }
        }
    }

    func flushPendingEraseBatch() {
        lastShapeErasePoint = nil
        guard !eraseSessionRemovedIDs.isEmpty || !eraseSessionAddedByID.isEmpty else { return }
        let removed = Array(eraseSessionRemovedIDs)
        let added = Array(eraseSessionAddedByID.values)
        eraseSessionRemovedIDs.removeAll(keepingCapacity: true)
        eraseSessionAddedByID.removeAll(keepingCapacity: true)
        interactionDelegate?.canvasDidFlushStrokeEraseBatch(removedIDs: removed, addedStrokes: added)
    }

    private func findTappedAudioOffset(near point: Vec2?, radius: Double = 22.0) -> Double? {
        guard let point, let spatialIndex else { return nil }
        let zoomScale = max(Double(renderer?.viewport.zoom ?? 1.0), 0.25)
        let scaledRadius = max(radius, radius / zoomScale)
        let pageIdx = pageHeightProvider?(point) ?? 0
        let nearby = spatialIndex.strokesIntersecting(point: point, radius: scaledRadius, pageIndex: pageIdx)
        let synced = nearby.filter { $0.audioOffsetSeconds != nil }
        guard !synced.isEmpty else { return nil }
        let closest = synced.min { a, b in
            minDistance(from: point, to: a) < minDistance(from: point, to: b)
        }
        return closest?.audioOffsetSeconds
    }

    private func minDistance(from point: Vec2, to stroke: InkStroke) -> Double {
        var best = Double.greatestFiniteMagnitude
        for seg in stroke.segments {
            let d = HoldToSnapRecognizer.pointToSegmentDistance(point, seg.p0, seg.p1)
            if d < best { best = d }
        }
        return best
    }

    private func makeSamples(
        from touches: [UITouch],
        viewport: CanvasViewportTransform,
        isPredicted: Bool
    ) -> [StrokeInputSample] {
        touches.map { t in
            let loc = t.preciseLocation(in: self)
            if !isPredicted && t.type == .pencil { rememberArchPoint(loc) }
            let canvasPt = viewport.viewToCanvas(loc)
            let forceVal = t.maximumPossibleForce > 0 ? Double(t.force) : 1.0
            let azVec = t.azimuthUnitVector(in: self)
            let az = atan2(Double(azVec.dy), Double(azVec.dx))
            return StrokeInputSample(
                position: canvasPt,
                timestamp: t.timestamp,
                force: t.type == .pencil ? max(0.05, forceVal) : 1.0,
                altitude: t.type == .pencil ? Double(t.altitudeAngle) : (.pi * 0.5),
                azimuth: t.type == .pencil ? az : 0.0,
                isPredicted: isPredicted,
                estimationIndex: t.estimationUpdateIndex?.intValue
            )
        }
    }

    private func updateRendererActiveSnapshot() {
        guard let builder = liveBuilder else {
            renderer?.activeStrokeSnapshot = nil
            mtkView.setNeedsDisplay()
            return
        }
        renderer?.activeStrokePageIndex = builder.pageIndex
        if builder.dashPattern == .solid, activeRulerGeometry != nil || activeCompassGeometry != nil,
           let viewport = renderer?.viewport {
            let snapshot = builder.previewStrokeSnapshot()
            guard !snapshot.segments.isEmpty else { return }
            let surface = guidedPreview ?? PKCanvasView(frame: bounds)
            if guidedPreview == nil {
                surface.isUserInteractionEnabled = false
                surface.backgroundColor = .clear
                surface.isOpaque = false
                surface.overrideUserInterfaceStyle = .light
                addSubview(surface)
                guidedPreview = surface
            }
            var path = PencilKitStrokeBridge.reconstructedPath(snapshot, creationDate: Date(),
                                                                nib: nativeSurface?.guideNib(for: snapshot))
            path.transform = viewport.inkTransform
            surface.drawing = PKDrawing(strokes: [path])
            renderer?.activeStrokeSnapshot = nil
            return
        }
        renderer?.activeStrokeSnapshot = (
            tool: builder.tool,
            dash: builder.dashPattern,
            color: builder.color,
            baseWidth: builder.baseWidth,
            committed: builder.currentCommittedSegments(),
            predicted: builder.currentPredictedSegments(),
            colorMode: activeColorMode,
            authoredPaperDark: renderer?.isDarkPaper ?? false
        )
        mtkView.setNeedsDisplay()
    }

    // MARK: - Live Previews (Lasso, Shape, Tape, Pointer, Hover)

    private static func withoutImplicitActions(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    private func updateLassoOverlay() {
        Self.withoutImplicitActions {
            guard let renderer, lassoPoints.count >= 2 else {
                lassoOverlayLayer.path = nil
                interactionDelegate?.canvasDidUpdateLiveLassoPoints([], isClosed: false)
                return
            }
            interactionDelegate?.canvasDidUpdateLiveLassoPoints(lassoPoints, isClosed: lassoBoxMode)
            if rendersLassoOverlayExternally {
                lassoOverlayLayer.path = nil
                return
            }
            let path = UIBezierPath()
            path.move(to: renderer.viewport.canvasToView(lassoPoints[0]))
            for pt in lassoPoints.dropFirst() {
                path.addLine(to: renderer.viewport.canvasToView(pt))
            }
            if lassoBoxMode {
                path.close()
            }
            lassoOverlayLayer.path = path.cgPath
        }
    }

    private func updateShapePreviewOverlay() {
        Self.withoutImplicitActions {
            guard let renderer, let start = shapeStartPoint, let rawEnd = shapeCurrentPoint else {
                shapePreviewLayer.path = nil
                return
            }
        let end = VeritasFingerModifierTracker.shared.isShiftHeld
            ? VeritasShapeConstraintHelper.constrainedBoxEnd(
                kind: activeShapeKind,
                start: start,
                end: rawEnd,
                bounds: activeDrawingPageBounds
            )
            : rawEnd
        let pStart = renderer.viewport.canvasToView(start)
        let pEnd = renderer.viewport.canvasToView(end)
        let rect = CGRect(
            x: min(pStart.x, pEnd.x),
            y: min(pStart.y, pEnd.y),
            width: abs(pEnd.x - pStart.x),
            height: abs(pEnd.y - pStart.y)
        )

        let path = UIBezierPath()
        switch activeShapeKind {
        case .connector:
            path.move(to: pStart)
            path.addLine(to: pEnd)
        case .arrow:
            path.move(to: pStart)
            path.addLine(to: pEnd)
            let dx = pEnd.x - pStart.x
            let dy = pEnd.y - pStart.y
            let len = hypot(dx, dy)
            if len > 4.0 {
                let ang = atan2(dy, dx)
                let headLen = min(max(12.0 * renderer.viewport.zoom, CGFloat(activeBaseWidth) * renderer.viewport.zoom * 3.8), len * 0.45)
                let wing1 = CGPoint(x: pEnd.x - headLen * cos(ang - 0.52), y: pEnd.y - headLen * sin(ang - 0.52))
                let wing2 = CGPoint(x: pEnd.x - headLen * cos(ang + 0.52), y: pEnd.y - headLen * sin(ang + 0.52))
                path.move(to: wing1)
                path.addLine(to: pEnd)
                path.addLine(to: wing2)
            }
        case .orthogonalArrow:
            let corner = CGPoint(x: pEnd.x, y: pStart.y)
            path.move(to: pStart)
            path.addLine(to: corner)
            path.addLine(to: pEnd)
            let dx = pEnd.x - corner.x
            let dy = pEnd.y - corner.y
            var ang = atan2(dy, dx)
            if hypot(dx, dy) < 2.0 {
                ang = atan2(pEnd.y - pStart.y, pEnd.x - pStart.x)
            }
            let len = hypot(pEnd.x - pStart.x, pEnd.y - pStart.y)
            if len > 4.0 {
                let headLen = min(CGFloat(activeBaseWidth) * renderer.viewport.zoom * 3.8, len * 0.45)
                let wing1 = CGPoint(x: pEnd.x - headLen * cos(ang - 0.52), y: pEnd.y - headLen * sin(ang - 0.52))
                let wing2 = CGPoint(x: pEnd.x - headLen * cos(ang + 0.52), y: pEnd.y - headLen * sin(ang + 0.52))
                path.move(to: wing1)
                path.addLine(to: pEnd)
                path.addLine(to: wing2)
            }
        case .rectangle:
            path.append(UIBezierPath(rect: rect))
        case .circle:
            path.append(UIBezierPath(ovalIn: rect))
        case .triangle:
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.close()
        case .diamond:
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            path.close()
        case .cloud, .speechBubble:
            path.append(UIBezierPath(cgPath: CanvasInkGeometry.symbolPath(activeShapeKind, in: rect)))
        case .hexagon:
            let dx = rect.width * 0.25
            path.move(to: CGPoint(x: rect.minX + dx, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX - dx, y: rect.minY))
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            path.addLine(to: CGPoint(x: rect.maxX - dx, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX + dx, y: rect.maxY))
            path.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            path.close()
        case .star:
            let c = CGPoint(x: rect.midX, y: rect.midY)
            let outerR = min(rect.width, rect.height) * 0.5
            let innerR = outerR * 0.42
            for i in 0..<10 {
                let r = (i % 2 == 0) ? outerR : innerR
                let angle = (Double(i) * .pi / 5.0) - (.pi * 0.5)
                let pt = CGPoint(x: c.x + CGFloat(cos(angle)) * r, y: c.y + CGFloat(sin(angle)) * r)
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            path.close()
        }

        // Live preview: the shape is being drawn on the current paper, so its colours render
        // literally (authored == current polarity) — no theme mirror while previewing.
        shapePreviewLayer.strokeColor = activeShapeHasStroke ? UIColor(rgba: activeColor).cgColor : UIColor.clear.cgColor
        shapePreviewLayer.fillColor = activeShapeFillColor.map {
            UIColor(rgba: $0).cgColor
        } ?? UIColor.clear.cgColor
        let zoom = Double(renderer.viewport.zoom)
        let width = activeBaseWidth * zoom
        shapePreviewLayer.lineWidth = CGFloat(width)
        switch activeDashPattern {
        case .solid: shapePreviewLayer.lineDashPattern = nil
        case .dashed:
            shapePreviewLayer.lineDashPattern = [NSNumber(value: max(width * 2.6, 5.2 * zoom)),
                                                 NSNumber(value: max(width * 2.2, 5 * zoom))]
        case .dotted:
            shapePreviewLayer.lineDashPattern = [0.001, NSNumber(value: max(width * 2.6, 5.5 * zoom))]
        }
        shapePreviewLayer.path = path.cgPath
        }
    }

    private func updateHoldLinePreviewOverlay() {
        Self.withoutImplicitActions {
            guard let renderer, let line = activeHoldLine else {
                shapePreviewLayer.path = nil
                shapePreviewLayer.lineDashPattern = nil
                return
            }
        let pStart = renderer.viewport.canvasToView(line.start)
        let pEnd = renderer.viewport.canvasToView(line.end)
        let path = UIBezierPath()
        path.move(to: pStart)
        path.addLine(to: pEnd)

        // Hold-to-snap preview also renders literally (drawn on the current paper).
        shapePreviewLayer.strokeColor = UIColor(rgba: line.color).cgColor
        shapePreviewLayer.fillColor = UIColor.clear.cgColor
        let lw = CGFloat(line.baseWidth) * renderer.viewport.zoom
        shapePreviewLayer.lineWidth = lw
        shapePreviewLayer.lineCap = .round
        if line.dashPattern == .dashed {
            shapePreviewLayer.lineDashPattern = [NSNumber(value: Float(max(lw * 2.6, 5.2))), NSNumber(value: Float(max(lw * 2.2, 5.0)))]
        } else if line.dashPattern == .dotted {
            shapePreviewLayer.lineDashPattern = [NSNumber(value: 0.1), NSNumber(value: Float(max(lw * 2.6, 5.5)))]
        } else {
            shapePreviewLayer.lineDashPattern = nil
        }
        shapePreviewLayer.path = path.cgPath
        }
    }

    private func updateTapePreviewOverlay() {
        Self.withoutImplicitActions {
            guard let renderer, tapePoints.count >= 2 else {
                tapePreviewLayer.path = nil
                return
            }
        let path = UIBezierPath()
        let vPts = tapePoints.map { renderer.viewport.canvasToView($0) }
        path.move(to: vPts[0])
        if vPts.count == 2 {
            path.addLine(to: vPts[1])
        } else {
            for i in 1..<(vPts.count - 1) {
                let mid = CGPoint(x: (vPts[i].x + vPts[i + 1].x) * 0.5, y: (vPts[i].y + vPts[i + 1].y) * 0.5)
                path.addQuadCurve(to: mid, controlPoint: vPts[i])
            }
            if let last = vPts.last { path.addLine(to: last) }
        }
        tapePreviewLayer.strokeColor = UIColor(rgba: activeTapeColor).withAlphaComponent(0.84).cgColor
        tapePreviewLayer.lineWidth = CGFloat(activeTapeThickness) * renderer.viewport.zoom
        tapePreviewLayer.path = path.cgPath
        }
    }

    private func updatePointerOverlay() {
        Self.withoutImplicitActions {
            guard let renderer, !pointerTrail.isEmpty else {
                pointerOverlayLayer.path = nil
                return
            }
        let glowCol = UIColor(rgba: activePointerColor)
        pointerOverlayLayer.strokeColor = glowCol.withAlphaComponent(0.95).cgColor
        pointerOverlayLayer.shadowColor = glowCol.cgColor
        pointerOverlayLayer.shadowRadius = 9.0
        pointerOverlayLayer.shadowOpacity = 0.85
        if !activePointerHasTail || pointerTrail.count == 1, let last = pointerTrail.last {
            let vp = renderer.viewport.canvasToView(last)
            let r = max(7.0, CGFloat(activeBaseWidth) * renderer.viewport.zoom * 1.4)
            pointerOverlayLayer.fillColor = glowCol.withAlphaComponent(0.92).cgColor
            pointerOverlayLayer.path = UIBezierPath(ovalIn: CGRect(x: vp.x - r, y: vp.y - r, width: r * 2, height: r * 2)).cgPath
            return
        }
        pointerOverlayLayer.fillColor = UIColor.clear.cgColor
        pointerOverlayLayer.lineWidth = max(4.5, CGFloat(activeBaseWidth) * renderer.viewport.zoom)
        let vPts = pointerTrail.map { renderer.viewport.canvasToView($0) }
        let path = UIBezierPath()
        path.move(to: vPts[0])
        if vPts.count == 2 {
            path.addLine(to: vPts[1])
        } else {
            for i in 1..<(vPts.count - 1) {
                let mid = CGPoint(x: (vPts[i].x + vPts[i + 1].x) * 0.5, y: (vPts[i].y + vPts[i + 1].y) * 0.5)
                path.addQuadCurve(to: mid, controlPoint: vPts[i])
            }
            if let last = vPts.last { path.addLine(to: last) }
        }
        pointerOverlayLayer.path = path.cgPath
        }
    }

    /// Only writing/erasing tools (pen variants, pencil, highlighter, eraser) delay the hover
    /// preview after lifting so quick strokes don't flash the nib ring between letters.
    private var usesDelayedHoverPreview: Bool {
        switch activeTool {
        case .pen, .fountain, .applePen, .pencil, .highlighter, .eraser:
            return true
        default:
            return false
        }
    }

    private func cancelDelayedHoverPreviewReveal() {
        hoverRevealWorkItem?.cancel()
        hoverRevealWorkItem = nil
        isHoverRevealArmed = false
    }

    private func scheduleHoverPreviewRevealIfNeeded() {
        guard nativeSurface?.inputEnabled != true else { return }
        guard usesDelayedHoverPreview else {
            isHoverRevealArmed = true
            return
        }
        guard !isHoverRevealArmed, hoverRevealWorkItem == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.hoverRevealWorkItem = nil
            guard self.nativeSurface?.inputEnabled != true, self.isPencilHovering,
                  self.activePencilTouch == nil,
                  self.settings.applePencilHoverEnabled,
                  let pt = self.lastHoverLocation else {
                return
            }
            self.isHoverRevealArmed = true
            Self.withoutImplicitActions {
                self.updateHoverPreviewAppearance(at: pt)
                self.hoverPreviewLayer.isHidden = false
            }
        }
        hoverRevealWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.hoverRevealDelaySeconds, execute: work)
    }

    private func updateHoverPreviewAppearance(at pt: CGPoint) {
        guard let renderer else { return }
        if activeTool == .fountain {
            let zoom = renderer.viewport.zoom
            let scaledStroke = CGFloat(activeBaseWidth) * zoom
            let chiselLength = max(14.0, min(46.0, scaledStroke * 2.2))
            let chiselThickness = max(4.2, min(chiselLength * 0.34, scaledStroke * 0.72))
            let chiselRect = CGRect(
                x: -chiselLength * 0.5,
                y: -chiselThickness * 0.5,
                width: chiselLength,
                height: chiselThickness
            )
            let path = UIBezierPath(roundedRect: chiselRect, cornerRadius: chiselThickness * 0.45)
            let centerDot = UIBezierPath(ovalIn: CGRect(x: -1.1, y: -1.1, width: 2.2, height: 2.2))
            path.append(centerDot)
            // Apple Pencil barrel roll rotates counter to azimuth in UIKit coordinates.
            let angle = lastHoverAzimuth - lastHoverRoll + (.pi * 0.5)
            var xform = CGAffineTransform(translationX: pt.x, y: pt.y)
            xform = xform.rotated(by: angle)
            path.apply(xform)
            hoverPreviewLayer.path = path.cgPath
        } else {
            let rawR: CGFloat
            if activeTool == .eraser {
                let hoveredRadius = tiltAdjustedEraserRadius(baseRadius: eraserRadius, altitude: Double(lastHoverAltitude))
                rawR = CGFloat(hoveredRadius) * renderer.viewport.zoom
            } else {
                rawR = max(3.5, (CGFloat(activeBaseWidth) * renderer.viewport.zoom) * 0.5)
            }
            let rect = CGRect(x: pt.x - rawR, y: pt.y - rawR, width: rawR * 2, height: rawR * 2)
            hoverPreviewLayer.path = UIBezierPath(ovalIn: rect).cgPath
        }

        let displayHoverCol: UIColor
        if activeTool == .eraser {
            displayHoverCol = renderer.isDarkPaper ? UIColor.white.withAlphaComponent(0.85) : UIColor.darkGray.withAlphaComponent(0.85)
        } else {
            // Ink renders literally now; only the cursor ring itself needs a contrast guard.
            let ink = activeColor
            let lum = 0.2126 * ink.r + 0.7152 * ink.g + 0.0722 * ink.b
            if renderer.isDarkPaper && lum < 0.25 {
                displayHoverCol = UIColor.white.withAlphaComponent(0.88)
            } else {
                displayHoverCol = UIColor(rgba: ink).withAlphaComponent(renderer.isDarkPaper ? 0.85 : 0.75)
            }
        }
        hoverPreviewLayer.fillColor = activeTool == .fountain
            ? displayHoverCol.withAlphaComponent(0.16).cgColor
            : UIColor.clear.cgColor
        hoverPreviewLayer.strokeColor = displayHoverCol.cgColor
        hoverPreviewLayer.lineWidth = renderer.isDarkPaper ? 1.5 : 1.25
        hoverPreviewLayer.shadowColor = (renderer.isDarkPaper ? UIColor.white : UIColor.black).cgColor
        hoverPreviewLayer.shadowRadius = 1.6
        hoverPreviewLayer.shadowOpacity = renderer.isDarkPaper ? 0.55 : 0.22
        hoverPreviewLayer.shadowOffset = .zero
    }

    @objc private func handleHover(_ gesture: UIHoverGestureRecognizer) {
        switch gesture.state {
        case .began, .changed:
            let point = gesture.location(in: self)
            if activeTool == .eraser {
                pruneEndedPencil()
                if nativeSurface?.active == true { nativeSurface?.recoverEndedGesture() }
            }
            let tracksContact = activeTool == .eraser || activeTool == .lasso
            if !tracksContact { rememberArchPoint(point) }
            guard point != .zero, bounds.contains(point), window != nil,
                  nativeSurface?.active != true || (activeTool == .eraser && nativeSurface?.acceptEraserHover() == true),
                  activePencilTouch == nil else {
                resetPencilHover()
                return
            }
            if tracksContact {
                guard cursorContact.accepts(point, scale: max(1, traitCollection.displayScale)) else {
                    resetPencilHover()
                    return
                }
                rememberArchPoint(point)
            }
            lastHoverLocation = point
            recentPencilHover = (point, CACurrentMediaTime())
            if activeTool == .eraser { scheduleEraserHoverExpiry(after: Self.hoverLifetime) }
            lastHoverAzimuth = gesture.azimuthAngle(in: self)
            lastHoverAltitude = gesture.altitudeAngle
            if #available(iOS 17.5, *) {
                lastHoverRoll = gesture.rollAngle
            } else {
                lastHoverRoll = 0.0
            }
        default:
            lastHoverLocation = nil
            recentPencilHover = nil
        }
        nativeSurface?.updateEraserHover(at: lastHoverLocation, altitude: lastHoverAltitude)

        Self.withoutImplicitActions {
            guard settings.applePencilHoverEnabled, renderer != nil else {
                isPencilHovering = false
                cancelDelayedHoverPreviewReveal()
                hoverPreviewLayer.isHidden = true
                return
            }
            switch gesture.state {
            case .began, .changed:
                isPencilHovering = true
                // Keep hover state for palm rejection, but only one cursor.
                guard nativeSurface?.inputEnabled != true else {
                    cancelDelayedHoverPreviewReveal()
                    hoverPreviewLayer.isHidden = true
                    return
                }
                guard let pt = lastHoverLocation else { return }
                if activePencilTouch != nil {
                    cancelDelayedHoverPreviewReveal()
                    hoverPreviewLayer.isHidden = true
                    return
                }
                if usesDelayedHoverPreview {
                    if !isHoverRevealArmed {
                        scheduleHoverPreviewRevealIfNeeded()
                        hoverPreviewLayer.isHidden = true
                        return
                    }
                } else {
                    hoverRevealWorkItem?.cancel()
                    hoverRevealWorkItem = nil
                    isHoverRevealArmed = true
                }
                updateHoverPreviewAppearance(at: pt)
                hoverPreviewLayer.isHidden = false
            default:
                isPencilHovering = false
                cancelDelayedHoverPreviewReveal()
                hoverPreviewLayer.isHidden = true
            }
        }
    }

    // MARK: - Pan, Pinch & Multi-Finger Tap Shortcuts

    public func clampedViewport(_ vp: CanvasViewportTransform) -> CanvasViewportTransform {
        guard layoutMode != .whiteboard else { return vp }
        let viewW = max(bounds.width, 1)
        let viewH = max(bounds.height, 1)
        let scaledW = CGFloat(max(basePageWidth, 100.0)) * vp.zoom
        var out = vp
        if scaledW <= viewW - 12.0 {
            out.offset.x = (viewW - scaledW) * 0.5
        } else {
            let minX = viewW - scaledW - 24.0
            let maxX: CGFloat = 24.0
            out.offset.x = min(max(out.offset.x, minX), maxX)
        }
        if canvasContentHeight > 0, viewH > 60 {
            let clampedY = VeritasPageLayout.clampedVerticalOffset(
                Double(out.offset.y),
                contentHeight: canvasContentHeight,
                zoom: Double(vp.zoom),
                viewportHeight: Double(viewH)
            )
            out.offset.y = CGFloat(clampedY)
        }
        return out
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard let renderer else { return }
        // While a Pencil stroke or element resize is in flight, held fingers
        // act as a Shift modifier — never navigate the viewport mid-resize.
        guard activePencilTouch == nil, !VeritasFingerModifierTracker.shared.isActivelyResizingElement else { return }
        if gesture.state == .began { finishPendingErase() }
        let trans = gesture.translation(in: self)
        // Paged notes are a scrolling surface, but the Metal canvas has no UIScrollView
        // momentum, so a 1:1 pan reads as roughly half the speed of the text editor.
        // Scale finger travel to match it. The Infinite Canvas stays 1:1 (it is a canvas,
        // not a document), and the page scrubber drives `jumpToPage` directly, so neither
        // the scrubber nor the whiteboard is affected by this factor.
        let speed = layoutMode == .whiteboard
            ? CGFloat(1.0)
            : Self.pagedNoteFingerPanSpeed
        var next = renderer.viewport
        next.offset.x += trans.x * speed
        next.offset.y += trans.y * speed
        renderer.viewport = clampedViewport(next)
        nativeSurface?.viewportDidChange()
        gesture.setTranslation(.zero, in: self)
        mtkView.setNeedsDisplay()
        interactionDelegate?.canvasDidUpdateViewport(renderer.viewport)
    }

    /// Finger-pan travel multiplier for paged notes. The text editor scrolls with UIKit
    /// momentum, so an unscaled canvas pan feels about half as fast; 2× restores a
    /// comparable pace while keeping the drag 1:1-controllable (the vertical clamp still
    /// governs how far it can travel).
    private static let pagedNoteFingerPanSpeed: CGFloat = 2.0

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        guard let renderer else { return }
        // Same Shift-modifier rule as panning: freeze zooming while the Pencil
        // is drawing or an element resize handle is actively being dragged.
        guard activePencilTouch == nil, !VeritasFingerModifierTracker.shared.isActivelyResizingElement else { return }
        let loc = gesture.location(in: self)
        switch gesture.state {
        case .began:
            finishPendingErase()
            initialPinchZoom = renderer.viewport.zoom
            pinchAnchorCanvas = renderer.viewport.viewToCanvas(loc)
        case .changed:
            let newZoom = min(max(initialPinchZoom * gesture.scale, 0.10), 10.0)
            var next = renderer.viewport
            next.zoom = newZoom
            next.offset = CGPoint(
                x: loc.x - CGFloat(pinchAnchorCanvas.x) * newZoom,
                y: loc.y - CGFloat(pinchAnchorCanvas.y) * newZoom
            )
            renderer.viewport = clampedViewport(next)
            nativeSurface?.viewportDidChange()
            mtkView.setNeedsDisplay()
            interactionDelegate?.canvasDidUpdateViewport(renderer.viewport)
        default:
            nativeSurface?.viewportDidChange()
        }
    }

    @objc private func handleSingleFingerTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, let renderer else { return }
        if shouldResignFirstResponderOnTouch && activeTool != .textBox {
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        }
        let loc = gesture.location(in: self)
        let pt = renderer.viewport.viewToCanvas(loc)
        if selectionContains(loc) {
            interactionDelegate?.canvasDidSingleFingerTapCanvas(at: pt)
            return
        }
        // Always allow tapping Tape strips to toggle reveal/hide without blocking other tools!
        if let hitTape = hitTestTapeStrip(at: pt) {
            interactionDelegate?.canvasDidTapTapeStrip(id: hitTape.id)
            return
        }
        // Allow tapping Audio-Synced ink strokes with finger to jump & play audio!
        if let audioTime = findTappedAudioOffset(near: pt, radius: 22.0) {
            interactionDelegate?.canvasDidTapStrokeWithAudio(offsetSeconds: audioTime)
            return
        }
        if activeTool == .lasso {
            let hasActiveSel = (currentLassoSelectionRect?.width ?? 0) > 0 || currentLassoPolygon.count >= 3
            if hasActiveSel && lassoCombineModeIsReplace && !pointHitsCurrentLassoSelection(pt) {
                interactionDelegate?.canvasDidClearLassoSelection()
                return
            }
        }
        if activeTool == .textBox {
            interactionDelegate?.canvasDidTapTextCanvas(at: pt)
            return
        }
        interactionDelegate?.canvasDidSingleFingerTapCanvas(at: pt)
    }

    @objc private func handleSingleFingerDoubleTap(_ gesture: UITapGestureRecognizer) {
        guard gesture.state == .ended, let renderer else { return }
        let loc = gesture.location(in: self)
        let pt = renderer.viewport.viewToCanvas(loc)
        interactionDelegate?.canvasDidDoubleTapCanvas(at: pt)
    }

    @objc private func handleTwoFingerTap(_ gesture: UITapGestureRecognizer) {
        guard settings.twoFingerTapUndoEnabled, gesture.state == .ended else { return }
        // Two fingers held as the Shift modifier while a shape/line/resize was
        // committed must lift cleanly: right after a constrained interaction
        // this stationary pair is "release the modifier", NOT an Undo tap.
        guard !VeritasFingerModifierTracker.shared.shouldSuppressTwoFingerTapUndo() else { return }
        interactionDelegate?.canvasDidRequestTwoFingerUndo()
    }

    @objc private func handleThreeFingerTap(_ gesture: UITapGestureRecognizer) {
        guard settings.threeFingerTapRedoEnabled, gesture.state == .ended else { return }
        interactionDelegate?.canvasDidRequestThreeFingerRedo()
    }

    @objc private func handleLeftEdgeSwipe(_ gesture: UIScreenEdgePanGestureRecognizer) {
        if gesture.state == .recognized {
            interactionDelegate?.canvasDidRequestMultiNoteSwitcher()
        }
    }

    @objc private func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began,
              let renderer,
              activePencilTouch == nil,
              !(isPencilHovering && hasLivePencilHover) else { return }
        // A held two-finger pair is the Shift modifier (perfect shapes /
        // aspect-locked resize) — never summon the press-and-hold menu over it.
        guard !VeritasFingerModifierTracker.shared.isShiftHeld else { return }
        let loc = gesture.location(in: self)
        guard loc.y >= 84.0 else { return }
        // A recognized long-press means the finger wants the press-and-hold menu,
        // not the tool. A stationary hold may have already started a finger-driven
        // Lasso / Eraser / Laser action, so cancel it before summoning the menu.
        cancelInFlightFingerToolActionForLongPress()
        let canvasPt = renderer.viewport.viewToCanvas(loc)
        interactionDelegate?.canvasDidLongPressBlankCanvas(at: canvasPt)
    }

    /// Cancels a finger-driven Lasso / Eraser / Laser action that is still in
    /// flight when the long-press recognizes, so the press-and-hold menu wins
    /// over the tool's micro-action (dot erase, degenerate lasso, pointer blip).
    /// Pencil-driven actions never reach here (guarded upstream).
    private func cancelInFlightFingerToolActionForLongPress() {
        switch activeTool {
        case .eraser:
            if isErasingActive {
                isErasingActive = false
                // Drop the session batch without flushing: the host rolls the
                // document back via canvasDidCancelEraseGesture below.
                eraseSessionRemovedIDs.removeAll(keepingCapacity: true)
                eraseSessionAddedByID.removeAll(keepingCapacity: true)
                lastErasePoint = nil
                lastShapeErasePoint = nil
                activeFingerDrawTouch = nil
                interactionDelegate?.canvasDidCancelEraseGesture()
            }
        case .lasso:
            if isDraggingLassoSelection {
                isDraggingLassoSelection = false
                lassoDragAnchor = nil
                renderer?.selectedStrokeTranslation = .zero
                mtkView.setNeedsDisplay()
                interactionDelegate?.canvasDidUpdateLassoDrag(translation: .zero, ended: true)
            }
            lassoPoints.removeAll()
            updateLassoOverlay()
            activeFingerDrawTouch = nil
        case .pointer:
            pointerFadeWorkItem?.cancel()
            pointerFadeWorkItem = nil
            pointerTrail.removeAll()
            updatePointerOverlay()
            activeFingerDrawTouch = nil
        default:
            break
        }
    }

    public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if !(gestureRecognizer is UIHoverGestureRecognizer) { pruneEndedPencil() }
        if gestureRecognizer != hoverRecognizer, nativeSurface?.inputEnabled == true {
            nativeSurface?.recoverEndedGesture()
            if nativeSurface?.active == true { return false }
        }
        if gestureRecognizer == longPressGesture {
            // Long-press summons the press-and-hold menu for EVERY tool, including
            // Lasso / Eraser / Laser Pointer. In-flight finger tool actions are
            // cancelled in handleLongPress once the gesture recognizes.
            if activePencilTouch != nil || (isPencilHovering && hasLivePencilHover) {
                return false
            }
            // A held two-finger pair is the Shift modifier, not a menu request.
            if VeritasFingerModifierTracker.shared.isShiftHeld || VeritasFingerModifierTracker.shared.isActivelyResizingElement {
                return false
            }
            if gestureRecognizer.location(in: self).y < 84.0 {
                return false
            }
        }
        if gestureRecognizer == panGesture || gestureRecognizer == pinchGesture || gestureRecognizer == twoFingerTap {
            if VeritasFingerModifierTracker.shared.isActivelyResizingElement {
                return false
            }
            if activePencilTouch != nil || (activeFingerDrawTouch != nil && activeTool == .shapes) {
                return false
            }
            if activeTool == .shapes && isPencilHovering {
                return false
            }
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if gestureRecognizer == hoverRecognizer {
            return true
        }
        if gestureRecognizer === selectionPan {
            return selectionContains(touch.location(in: self)) &&
                (touch.type == .pencil || touch.majorRadius <= 30)
        }
        if touch.type == .pencil {
            if gestureRecognizer === singleFingerTap { return selectionContains(touch.location(in: self)) }
            return gestureRecognizer == panGesture && activeTool == .pan
        }
        pruneEndedPencil()
        if (gestureRecognizer == panGesture || gestureRecognizer == pinchGesture || gestureRecognizer == twoFingerTap || gestureRecognizer == singleFingerDoubleTap)
            && VeritasFingerModifierTracker.shared.isActivelyResizingElement {
            return false
        }
        let loc = touch.location(in: self)
        // Exclude top chrome bar zone so Back / Switcher / Undo / Menu buttons never lose touches
        if (gestureRecognizer == leftEdgePanGesture || gestureRecognizer == longPressGesture) && loc.y < 88.0 {
            return false
        }
        // Prevent palm rest or holding a Shift modifier finger while drawing a shape from panning/zooming
        if activePencilTouch != nil || (activeFingerDrawTouch != nil && activeTool == .shapes) {
            return false
        }
        if gestureRecognizer == panGesture && touch.majorRadius > 30.0 {
            return false
        }
        return true
    }

    public func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        if gestureRecognizer === hoverRecognizer || otherGestureRecognizer === hoverRecognizer { return true }
        let zoomPan = (gestureRecognizer == panGesture || gestureRecognizer == pinchGesture)
            && (otherGestureRecognizer == panGesture || otherGestureRecognizer == pinchGesture)
        if gestureRecognizer == panGesture || gestureRecognizer == pinchGesture ||
            gestureRecognizer == twoFingerTap || gestureRecognizer == threeFingerTap || gestureRecognizer == singleFingerTap {
            if nativeSurface?.allowsSimultaneousNavigation(with: otherGestureRecognizer) == true { return true }
        }
        return zoomPan
    }

    // MARK: - UIPencilInteractionDelegate

    public func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        guard isActiveSplitPane, settings.pencilDoubleTapTogglesEraser else { return }
        finishPendingErase()
        interactionDelegate?.canvasDidRequestPencilDoubleTapToggle()
    }

    @available(iOS 17.5, *)
    public func pencilInteraction(
        _ interaction: UIPencilInteraction,
        didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze
    ) {
        guard isActiveSplitPane else { return }
        guard UIPencilInteraction.preferredSqueezeAction != .ignore else { return }
        // UIKit may terminate hover before delivering the squeeze. Preserve
        // the pane-local point independently from the visible cursor.
        let tracksContact = activeTool == .eraser || activeTool == .lasso
        let live: CGPoint? = hasLivePencilHover ? (tracksContact ? lastHoverLocation : hoverRecognizer.location(in: self)) : nil
        let now = CACurrentMediaTime()
        let recent = archSample.flatMap { sample -> CGPoint? in
            guard sample.size == bounds.size, bounds.contains(sample.point),
                  now - sample.time < 8.0 else { return nil }
            return sample.point
        }
        let pose = squeeze.hoverPose.map { $0.location }.flatMap { point -> CGPoint? in
            guard point != .zero, bounds.contains(point) else { return nil }
            return point
        }
        if squeeze.phase == .began {
            // Only store live evidence here. A previous contact is a fallback,
            // not a squeeze position that may outrank new hover events.
            squeezeStartPoint = Self.squeezePoint(pose: pose, live: live, updated: nil,
                start: nil, recent: nil, bounds: bounds).map { ($0, bounds.size, now) }
            return
        }
        if squeeze.phase == .cancelled { squeezeStartPoint = nil; return }
        guard squeeze.phase == .ended else { return }
        defer { squeezeStartPoint = nil }
        let start = squeezeStartPoint?.size == bounds.size ? squeezeStartPoint : nil
        let updated = (archSample?.time ?? 0) > (start?.time ?? now) ? recent : nil
        let freshHover = recentPencilHover.flatMap { now - $0.time <= Self.hoverLifetime ? $0.point : nil }
        let hoverPoint = Self.squeezePoint(pose: pose, live: freshHover ?? (pose == nil ? live : nil), updated: updated,
                                           start: start?.point, recent: recent, bounds: bounds)
        let source: String
        if hoverPoint == nil { source = "fallback" }
        else if live == hoverPoint { source = "live" }
        else if pose == hoverPoint { source = "pose" }
        else if updated == hoverPoint { source = "updated" }
        else if start?.point == hoverPoint { source = "begin" }
        else { source = "recent" }
        AppLogManager.shared.log(.info, category: "ARCH", "Squeeze location source=\(source)")
        recentPencilHover = nil
        lastHoverLocation = nil
        isPencilHovering = false
        cancelDelayedHoverPreviewReveal()
        Self.withoutImplicitActions { hoverPreviewLayer.isHidden = true }
        nativeSurface?.clearIdleCursor()
        interactionDelegate?.canvasDidRequestPencilSqueezePalette(at: hoverPoint)
    }

    static func squeezePoint(pose: CGPoint?, live: CGPoint?, updated: CGPoint?,
                             start: CGPoint?, recent: CGPoint?, bounds: CGRect) -> CGPoint? {
        for case let point? in [live, pose, updated, start, recent] {
            if point != .zero, bounds.contains(point) { return point }
        }
        return nil
    }
}

private final class VeritasInstantTouchObserverGesture: UIGestureRecognizer {
    private let onTouchDown: () -> Void

    init(onTouchDown: @escaping () -> Void) {
        self.onTouchDown = onTouchDown
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
        requiresExclusiveTouchType = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouchDown()
        state = .failed
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        state = .failed
    }
}
