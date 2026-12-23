import UIKit
import UIKit.UIGestureRecognizerSubclass
import MetalKit
import PencilKit
import DocumentModel
import InkEngineMath

final class PaneInkCanvas: PKCanvasView {
    // The parent draws the cursor above the eraser projection.
    // Contact still goes to this canvas and its PencilKit drawing gesture.
    private let pausedHover = NSHashTable<UIHoverGestureRecognizer>.weakObjects()
    var parentHandlesHover = false {
        didSet {
            guard oldValue != parentHandlesHover else { return }
            if parentHandlesHover {
                suppressEditing(in: self)
            } else {
                for hover in pausedHover.allObjects { hover.isEnabled = true }
                pausedHover.removeAllObjects()
            }
        }
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if parentHandlesHover, event?.type == .hover { return nil }
        return super.hitTest(point, with: event)
    }

    // Only the document's ink deltas and erase snapshots should respond to undo.
    override var undoManager: UndoManager? { nil }
    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool { false }

    override func layoutSubviews() {
        super.layoutSubviews()
        // PencilKit can install its editing interactions on a child view.
        // Leave the pane's own text, lasso and Insert Space controls alone.
        suppressEditing(in: self)
    }

    private func suppressEditing(in view: UIView) {
        // The owning InkCanvasView already handles Pencil squeeze and tap.
        for interaction in view.interactions {
            if let pencil = interaction as? UIPencilInteraction, pencil.isEnabled { pencil.isEnabled = false }
        }
        for interaction in view.interactions where interaction is UIEditMenuInteraction || interaction is UIContextMenuInteraction {
            view.removeInteraction(interaction)
        }
        for gesture in view.gestureRecognizers ?? [] where gesture !== drawingGestureRecognizer {
            if parentHandlesHover, let hover = gesture as? UIHoverGestureRecognizer, hover.isEnabled {
                pausedHover.add(hover)
                hover.isEnabled = false
            }
            if gesture.isEnabled && (gesture is UILongPressGestureRecognizer || gesture is UITapGestureRecognizer) {
                gesture.isEnabled = false
            }
        }
        for child in view.subviews { suppressEditing(in: child) }
    }
}

/// Sample the live path for hold recognition and shape/tape erasing without
/// competing with PencilKit for the Pencil gesture.
final class ObjectEraseObserver: UIGestureRecognizer {
    weak var pencil: UITouch?
    var start: CGPoint?
    var moved: ((UITouch, UIEvent) -> Void)?
    var finished: ((Bool) -> Void)?
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        pencil = touches.first(where: { $0.type == .pencil })
        start = pencil?.preciseLocation(in: view)
        // The PencilKit begin callback can precede this observer on a tap.
        if let pencil { moved?(pencil, event) }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let pencil, touches.contains(pencil) { moved?(pencil, event) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if let pencil, touches.contains(pencil) { moved?(pencil, event) }
        finished?(false)
        state = .failed
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        finished?(true)
        state = .failed
    }
    override func reset() { pencil = nil; start = nil; super.reset() }
}

/// A screen-space mask for the projected native ink only. Transparent
/// capsules expose the real paper, including PDFs and dark backgrounds.
/// UIKit coalesces invalidations so there is no drawing rebuild per sample.
private final class LiveEraseMask: UIView {
    private var cuts: [(start: CGPoint, end: CGPoint, radius: CGFloat, bounds: CGRect)] = []
    private var previous: CGPoint?
    private var sweepBounds = CGRect.null

    func extend(to point: CGPoint, radius: CGFloat) {
        let start = previous ?? point
        previous = point
        let box = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                         width: abs(start.x - point.x), height: abs(start.y - point.y))
            .insetBy(dx: -radius - 1, dy: -radius - 1)
        cuts.append((start, point, radius, box))
        sweepBounds = sweepBounds.union(box)
        setNeedsDisplay(box)
    }

    // Compute once per gesture from exactly the screen-space cuts used by draw.
    // Union in pairs so opposing path windings cannot cancel at overlaps.
    func footprint() -> CGPath? {
        var parts: [CGPath] = cuts.map { cut in
            let r = cut.radius
            if cut.start == cut.end {
                return CGPath(ellipseIn: CGRect(x: cut.end.x - r, y: cut.end.y - r,
                                               width: 2*r, height: 2*r), transform: nil)
            }
            let line = CGMutablePath()
            line.move(to: cut.start)
            line.addLine(to: cut.end)
            return line.copy(strokingWithWidth: 2*r, lineCap: .round, lineJoin: .round, miterLimit: 1)
        }
        while parts.count > 1 {
            var joined: [CGPath] = []
            for i in stride(from: 0, to: parts.count, by: 2) {
                joined.append(i + 1 < parts.count ? parts[i].union(parts[i+1]) : parts[i])
            }
            parts = joined
        }
        return parts.first
    }

    func intersectsInk(_ rect: CGRect) -> Bool {
        sweepBounds.intersects(rect) && cuts.contains { $0.bounds.intersects(rect) }
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.setFillColor(UIColor.white.cgColor)
        context.fill(rect)
        context.setBlendMode(.clear)
        context.setLineCap(.round)
        for cut in cuts where cut.bounds.intersects(rect) {
            if cut.start == cut.end {
                let r = cut.radius
                context.fillEllipse(in: CGRect(x: cut.end.x - r, y: cut.end.y - r, width: 2*r, height: 2*r))
            } else {
                context.setLineWidth(2 * cut.radius)
                context.move(to: cut.start)
                context.addLine(to: cut.end)
                context.strokePath()
            }
        }
    }
}

private final class InkInputClip: UIView {
    weak var guideHost: InkCanvasView?
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event) else { return false }
        guard let guideHost else { return true }
        guard let viewport = guideHost.renderer?.viewport, event?.type != .hover else { return false }
        return guideHost.inkGuide(at: viewport.viewToCanvas(point)) != nil
    }
}

/// The document layer owns saved ink. The input canvas owns new strokes
/// at one viewport, or editable targets while the eraser is selected.
@MainActor
final class PencilKitWritingSurface: NSObject, PKCanvasViewDelegate {
    private weak var host: InkCanvasView?
    private let clipView = InkInputClip()
    private weak var documentOwner: NativeNoteCanvas?
    private let preview = PencilKitMotionPreview(frame: .zero)
    private var canvas = PaneInkCanvas(frame: .zero)
    private let display = PencilKitDisplay()
    private var refreshDrawing = true
    private var originalMasks: [Date: CGPath] = [:]
    private var erasePaths: [Date: PKStroke] = [:]
    private var eraseKeys: [Date] = []
    private var reconciledIdleErase = false
    private var hasGeometryInk = false
    private var lastShapeRadius: Double?
    private var lastErasePoint: Vec2?
    private var lastEraseSample: (point: Vec2, radius: Double)?
    private var wholeHits = Set<UUID>()
    private var keyByID: [UUID: Date] = [:]
    private var queuedWholePreview: Int?
    private let eraserFootprint = CAShapeLayer()
    private var liveMask: LiveEraseMask?
    private weak var finishingShapeMask: LiveEraseMask?
    private var eraseDeadline: DispatchWorkItem?
    private var objectObserver = ObjectEraseObserver(target: nil, action: nil)
    private(set) var inputEnabled = false
    private var applying = false
    private(set) var active = false
    private var erasing = false
    private var eraseMode: EraserMode = .partial
    private var eraseViewport = CanvasViewportTransform()
    private var originals: [Date: InkStroke] = [:]
    private var eraseEnded = false
    private var style: InkToolKind = .pen
    private var lastLocation: CGPoint?
    private var lastMotion = CACurrentMediaTime()
    private struct Pending {
        let viewport: CanvasViewportTransform
        let template: InkStroke
        let response: BrushResponse
        var held = false
        var heldCandidate: InkStroke?
        var nib: (altitude: Double, azimuth: Double)?

        @MainActor mutating func captureNib(_ touch: UITouch, in view: UIView) {
            let altitude = Double(touch.altitudeAngle)
            let azimuth = Double(touch.azimuthAngle(in: view))
            if altitude.isFinite && azimuth.isFinite { nib = (altitude, azimuth) }
        }

        func snapStyle() -> ShapeObject.SnappedInk {
            var style = ShapeObject.SnappedInk(altitude: nib?.altitude ?? .pi / 2,
                                               azimuth: nib?.azimuth ?? template.nibAngle)
            style.literalNib = true
            style.seed = UInt32.random(in: .min ... .max)
            return style
        }

        var guide: ((Vec2) -> Vec2)? = nil
        var guidePreview: PKStroke? = nil
        var guideContact: Vec2? = nil
        var rulerUnit: RulerUnit? = nil

        // Keep the captured PencilKit ink, seed and brush response. Constrain
        // locations in document space before returning to stroke coordinates.
        func constrained(_ source: PKStroke, clip: RectD?) -> PKStroke? {
            guard let guide, !source.path.isEmpty else { return nil }
            let inverse = source.transform.inverted()
            let controls = source.path.map { sample -> PKStrokePoint in
                var p = guide(viewport.viewToCanvas(sample.location.applying(source.transform)))
                if let clip {
                    p.x = min(clip.maxX, max(clip.minX, p.x))
                    p.y = min(clip.maxY, max(clip.minY, p.y))
                }
                return PKStrokePoint(location: viewport.canvasToView(p).applying(inverse),
                    timeOffset: sample.timeOffset, size: sample.size, opacity: sample.opacity,
                    force: sample.force, azimuth: sample.azimuth, altitude: sample.altitude,
                    secondaryScale: sample.secondaryScale)
            }
            var result = source
            result.path = PKStrokePath(controlPoints: controls, creationDate: source.path.creationDate)
            return result
        }
    }
    private var pending: [Pending] = []
    private var consumed = 0
    private var lastResponseLog: String?
    private var lastNativeLog: String?
    private var nibSamples: [InkToolKind: PencilKitStrokeBridge.GuideNib] = [:]

    func guideNib(for stroke: InkStroke) -> PencilKitStrokeBridge.GuideNib? {
        guard let zoom = host?.renderer?.viewport.zoom, zoom > 0 else { return nil }
        return calibratedNib(for: stroke, zoom: zoom)
    }

    private func calibratedNib(for template: InkStroke, zoom: CGFloat) -> PencilKitStrokeBridge.GuideNib {
        if let sample = nibSamples[template.tool], sample.nominal == template.baseWidth,
           sample.zoom == zoom, sample.color == template.color { return sample }
        let sample = PencilKitStrokeBridge.GuideNib(template: template, zoom: zoom)
        nibSamples[template.tool] = sample
        let source = sample.sample == nil ? "fallback" : "generator"
        AppLogManager.shared.log(.info, category: "CANVAS",
            "Geometry nib \(source) tool=\(template.tool.rawValue) nominal=\(template.baseWidth) zoom=\(zoom) size=\(sample.size)")
        return sample
    }

    private var cancelled = false
    private var needsConfiguration = false
    private struct ToolConfiguration: Equatable {
        let tool: ActiveEditorTool
        let color: ColorRGBA
        let width: Double
        let zoom: CGFloat
        let pencilOnly: Bool
        let mode: EraserMode
        let radius: Double
        let tilt: Bool
        let response: BrushResponse?
    }
    private var appliedTool: ToolConfiguration?

    init(host: InkCanvasView, guideFor owner: NativeNoteCanvas? = nil) {
        self.host = host
        self.documentOwner = owner
        super.init()
        clipView.clipsToBounds = true
        clipView.frame = host.bounds
        clipView.addSubview(preview)
        setupInput()
        clipView.addSubview(canvas)
        eraserFootprint.fillColor = UIColor.systemGray.withAlphaComponent(0.10).cgColor
        eraserFootprint.strokeColor = UIColor.white.cgColor
        eraserFootprint.lineWidth = 1.5
        eraserFootprint.shadowColor = UIColor.black.cgColor
        eraserFootprint.shadowOffset = .zero
        eraserFootprint.shadowRadius = 1
        eraserFootprint.shadowOpacity = 1
        // Hide immediately on lift or hover exit without any implicit CA animation/ghosting.
        eraserFootprint.actions = [
            "path": NSNull(),
            "position": NSNull(),
            "bounds": NSNull(),
            "frame": NSNull(),
            "strokeColor": NSNull(),
            "shadowColor": NSNull(),
            "opacity": NSNull(),
            "hidden": NSNull()
        ]
        eraserFootprint.zPosition = 2
        clipView.layer.addSublayer(eraserFootprint)
        if let owner {
            clipView.guideHost = host
            host.insertSubview(clipView, aboveSubview: owner.canvas)
        } else {
            host.insertSubview(clipView, aboveSubview: host.mtkView)
        }
    }

    private func setupInput() {
        appliedTool = nil
        lastNativeLog = nil
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.overrideUserInterfaceStyle = .light
        canvas.isScrollEnabled = false
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.panGestureRecognizer.isEnabled = false
        canvas.pinchGestureRecognizer?.isEnabled = false
        canvas.drawingGestureRecognizer.addTarget(self, action: #selector(trackMotion(_:)))
        objectObserver.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        objectObserver.cancelsTouchesInView = false
        objectObserver.delaysTouchesEnded = false
        objectObserver.moved = { [weak self] touch, event in
            self?.host?.rememberPencilContact(touch)
            guard let self, self.active else { return }
            if !self.erasing, !self.pending.isEmpty, (touch.phase == .began || touch.phase == .moved) {
                self.pending[self.pending.count - 1].captureNib(touch, in: self.canvas)
            }
            if touch.phase == .ended, !self.erasing, self.pending.last?.guide != nil {
                self.sampleHold(touch.preciseLocation(in: self.canvas))
                return
            }
            if touch.phase != .moved {
                if self.erasing && touch.phase != .cancelled {
                    self.eraseOtherObjects(at: touch.preciseLocation(in: self.canvas), altitude: Double(touch.altitudeAngle))
                }
                return
            }
            // A constrained preview rebuilds a path. Publish once per event
            // while PencilKit continues collecting every native sample.
            if !self.erasing, self.pending.last?.guide != nil {
                self.sampleHold(touch.preciseLocation(in: self.canvas))
                return
            }
            for sample in event.coalescedTouches(for: touch) ?? [touch] {
                let point = sample.preciseLocation(in: self.canvas)
                if self.erasing {
                    self.eraseOtherObjects(at: point, altitude: Double(sample.altitudeAngle))
                } else {
                    self.sampleHold(point)
                }
            }
        }
        objectObserver.finished = { [weak self] cancelled in
            if let self, self.erasing && self.active { self.hideEraserFootprint() }
            self?.finishIfUnreported(cancelled: cancelled, pencilEnded: true)
        }
        canvas.addGestureRecognizer(objectObserver)
        canvas.delegate = self
    }

    func detach(finishing: Bool) {
        cancelHold()
        if finishing { flush() }
        preview.releaseSnap()
        eraseDeadline?.cancel()
        canvas.delegate = nil
        clipView.removeFromSuperview()
        // A deferred tool-up callback must never write through a reused pane.
        host = nil
    }

    func setInputEnabled(_ enabled: Bool) {
        guard let host else { return }
        let wantsEraser = enabled && host.activeTool == .eraser
        let switching = inputEnabled && (!enabled || erasing != wantsEraser ||
            (erasing ? eraseMode != host.eraserMode : style.rawValue != host.activeTool.rawValue))
        let started = CACurrentMediaTime()
        if switching {
            flush()
        }
        inputEnabled = enabled
        let interactive = enabled && presentation != .document && !retiredCanvas
        clipView.isUserInteractionEnabled = interactive
        canvas.isUserInteractionEnabled = interactive
        if !enabled { eraserFootprint.path = nil }
        if objectObserver.isEnabled != enabled { objectObserver.isEnabled = enabled }
        let changed = wantsEraser != erasing
        if changed {
            erasing = wantsEraser
            refreshDrawing = true
            originals.removeAll()
            erasePaths.removeAll()
            eraseKeys.removeAll()
            originalMasks.removeAll()
        }
        let editableSelection = host.activeTool == .lasso || host.movableSelection != nil ||
            host.renderer?.selectedStrokeAffine != nil
        let selection: Set<UUID> = editableSelection && !wantsEraser
            ? (host.renderer?.selectedStrokeIDs ?? []) : []
        let transformEnded = transformingSelection && host.renderer?.selectedStrokeAffine == nil
        transformingSelection = host.renderer?.selectedStrokeAffine != nil
        let selectionChanged = selection != lastSelection
        let dragEnded = lastTranslation != .zero && host.renderer?.selectedStrokeTranslation == Vec2.zero
        display.separateLasso = !selection.isEmpty
        lastSelection = selection
        if selectionChanged || dragEnded || transformEnded { bufferedArea = .null }
        viewportDidChange()
        configure()
        if selectionChanged || dragEnded || (switching && refreshDrawing && !active && !retiredCanvas) {
            synchronizeDrawing()
        }
        let elapsed = CACurrentMediaTime() - started
        if switching && elapsed > 0.05 {
            AppLogManager.shared.log(.warning, category: "PERF",
                "Tool switch to \(host.activeTool.rawValue) took \(Int(elapsed * 1000))ms projected=\(presentation == .erasing) strokes=\(display.ids.count)")
        }
    }

    private var lastSelection = Set<UUID>()
    private var lastTranslation = Vec2.zero
    private var transformingSelection = false
    private var bufferedArea = CGRect.null
    private var presentation: NativeInkPresentation = .document
    private var inputViewport: CanvasViewportTransform?
    private var retiredCanvas = false
    // Preserve the exact, already rendered batch during an idle pen -> eraser
    // handoff. It remains beneath the same live erase mask as the older ink.
    private var heldWritingCanvas: PaneInkCanvas?

    private func releaseWritingCanvas() {
        heldWritingCanvas?.removeFromSuperview()
        heldWritingCanvas = nil
    }

    // The editable PencilKit tiles supply input. Keep a single visible ink
    // layer across erase, navigation and history, independent of tile timing.
    private func stageProjection() {
        guard let drawing = display.stageWholeErase(removing: wholeHits) else { return }
        releaseWritingCanvas()
        UIView.performWithoutAnimation {
            let viewport = display.drawingViewport
            preview.install(base: drawing, selection: nil, preserveEraseGrid: true, entries: display.wholeEraseEntries)
            preview.update(viewport: viewport, translation: .zero, navigating: false)
            preview.isHidden = false
        }
    }

    private func retireInput(preservingUnpublished: Bool = false, holdWriting: Bool = false,
                             holdSnap: Bool = false) {
        VeritasConfigureSnap(canvas, false)
        removeHoldPatch()
        releaseWritingCanvas()
        clearGuide()
        guard !retiredCanvas else { return }
        clearErasePreview()
        retiredCanvas = true
        gestureID &+= 1
        canvas.isUserInteractionEnabled = false
        if !holdWriting && !holdSnap { canvas.alpha = 0 }
        // The projected canvas may still publish an old bitmap edit.
        // Detach its delegate before enabling the next writing surface.
        // A clear on a reused canvas can leave its old screen-space tiles
        // visible after an undo or viewport change. Retire the actual view.
        if preservingUnpublished || presentation == .erasing || consumed > 0 || !canvas.drawing.strokes.isEmpty {
            canvas.delegate = nil
            canvas.drawingGestureRecognizer.removeTarget(self, action: #selector(trackMotion(_:)))
            // A successful snap can retire the canvas inside its own end
            // callback. Never transfer that recognizer's touch or start point
            // into the next canvas, even if UIKit has not called reset yet.
            objectObserver.moved = nil
            objectObserver.finished = nil
            canvas.removeGestureRecognizer(objectObserver)
            objectObserver = ObjectEraseObserver(target: nil, action: nil)
            if holdSnap {
                preview.keepSnapUntilPresentation(canvas)
            } else if holdWriting {
                canvas.parentHandlesHover = true
                preview.addSubview(canvas)
                heldWritingCanvas = canvas
            } else {
                canvas.removeFromSuperview()
            }
            canvas = PaneInkCanvas(frame: clipView.bounds)
            setupInput()
            canvas.alpha = 0
            canvas.isUserInteractionEnabled = false
            clipView.addSubview(canvas)
        }
        consumed = 0
    }

    private func prepareInput() {
        retiredCanvas = false
        canvas.drawingGestureRecognizer.isEnabled = true
        canvas.isUserInteractionEnabled = inputEnabled
        canvas.alpha = 1
        canvas.frame = clipView.bounds
        canvas.contentSize = clipView.bounds.size
        if presentation == .erasing {
            // A full-size transparent mask suppresses editable tiles without
            // making the gesture recognizer ineligible for hit testing.
            let cover = canvas.mask ?? UIView(frame: canvas.bounds)
            cover.frame = canvas.bounds
            cover.backgroundColor = .clear
            if canvas.mask !== cover { canvas.mask = cover }
        } else {
            canvas.mask = nil
        }
        configure()
    }

    func viewportDidChange() {
        UIView.performWithoutAnimation { updateProjection() }
    }

    private func updateProjection() {
        guard let host, let renderer = host.renderer else { return }
        let size = host.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        // Never let a writing transaction consume a delayed eraser tile
        // or a previously projected document stroke as its new FIFO entry.
        let next = NativeInkPresentation(inputEnabled: inputEnabled, eraser: erasing,
                                         navigating: host.isActivelyNavigating)
        let viewport = renderer.viewport
        let moved = inputViewport != viewport || clipView.bounds.size != size
        let changed = next != presentation
        if !active && (changed || moved) {
            eraserFootprint.path = nil
            if eraseEnded { finishErase() }
            if !pending.isEmpty { flush() }
            let hasInk = !retiredCanvas && (consumed > 0 || !canvas.drawing.strokes.isEmpty)
            let rebuild = next.needsInkRefresh(from: presentation, viewportChanged: moved, hasLiveInk: hasInk)
            if next == .document || rebuild {
                let hold = hasInk && pending.isEmpty && guideView == nil && !display.separateLasso &&
                    next.canKeepWritingView(from: presentation, viewportChanged: moved,
                                            committed: consumed, published: canvas.drawing.strokes.count,
                                            adopted: display.liveCount)
                retireInput(holdWriting: hold)
            }
            if rebuild { refreshDrawing = true }
            clipView.frame = host.bounds
            preview.frame = clipView.bounds
            inputViewport = viewport
            presentation = next
            // Stored strokes use document coordinates even after navigation
            // ends. Only the eraser needs projected copies to edit directly.
            display.drawingViewport = next.usesDocumentLayer ? CanvasViewportTransform() : viewport
            if next != .document {
                prepareInput()
                lastTranslation = .zero
            }
            if rebuild || refreshDrawing { synchronizeDrawing() }
            preview.isHidden = false
            clipView.isUserInteractionEnabled = inputEnabled && next != .document
            if next == .erasing { host.resumeEraserHover() }
        }
        if presentation.usesDocumentLayer && documentOwner == nil {
            let visible = clipView.bounds.applying(viewport.inkTransform.inverted())
            if !bufferedArea.contains(visible) { synchronizeDrawing() }
            selectionDidMove()
        }
    }

    // Both the UIKit hit area and the SwiftUI Move handle use this path.
    func selectionDidMove() {
        guard presentation.usesDocumentLayer, let host, let renderer = host.renderer else { return }
        lastTranslation = display.separateLasso ? renderer.selectedStrokeTranslation : .zero
        preview.update(viewport: renderer.viewport, translation: lastTranslation,
                       navigating: host.isActivelyNavigating,
                       affine: display.separateLasso ? renderer.selectedStrokeAffine : nil)
    }

    func expectShapeInk(revision: UUID) {
        if preview.awaitingShapes {
            // A rapid undo can supersede a split before SwiftUI presents it.
            // Force the next install to come from the current index.
            display.invalidatePreview()
            refreshDrawing = true
        }
        preview.expectShapeInk(revision: revision)
    }

    func presentShapeInk(revision: UUID) {
        guard preview.awaitingShapes, let host, let renderer = host.renderer else { return }
        let started = CACurrentMediaTime()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if preview.presentShapeInk(revision: revision) {
            releaseWritingCanvas()
            if presentation.usesDocumentLayer { selectionDidMove() }
            else { preview.update(viewport: renderer.viewport, translation: .zero, navigating: false) }
            let elapsed = Int((CACurrentMediaTime() - started) * 1000)
            AppLogManager.shared.log(.info, category: "ERASE", "Shape ink presentationMs=\(elapsed) localPatch=\(preview.stationaryDamage != nil)")
        }
        // A newer gesture may already own the cursor and its own cutout.
        if !preview.awaitingShapes, let mask = finishingShapeMask {
            if preview.mask === mask { preview.mask = nil }
            if liveMask === mask { liveMask = nil }
            finishingShapeMask = nil
        }
    }

    func refreshHistory() {
        refreshDrawing = true
        bufferedArea = .null
        guard !active, pending.isEmpty else { return }
        if presentation == .erasing {
            retireInput()
            prepareInput()
        }
        synchronizeDrawing()
        if presentation == .erasing { host?.resumeEraserHover() }
    }

    private func synchronizeDrawing() {
        if let owner = documentOwner {
            // Only transient constrained input belongs here. Never install
            // the document a second time or retire the pane's visible tiles.
            if !active, pending.isEmpty, consumed > 0 {
                replaceDrawing(PKDrawing())
            }
            refreshDrawing = false
            owner.updateDocumentViewport()
            host?.mtkView.setNeedsDisplay()
            return
        }
        guard let host, let renderer = host.renderer, let index = host.spatialIndex else { return }
        let rect = renderer.viewport.visibleCanvasRect(viewSize: host.bounds.size)
        _ = metalStrokes(in: index.queryStrokes(in: rect))
        host.mtkView.setNeedsDisplay()
    }

    func metalStrokes(in strokes: [InkStroke]) -> [InkStroke] {
        guard let host, let renderer = host.renderer else { return strokes }
        let viewport = renderer.viewport
        let visible = clipView.bounds.applying(viewport.inkTransform.inverted())
        let usesDocumentLayer = presentation.usesDocumentLayer
        let navigating = usesDocumentLayer && host.isActivelyNavigating
        let translating = usesDocumentLayer && display.separateLasso && renderer.selectedStrokeTranslation != .zero
        let reuse = (navigating || translating || transformingSelection) && bufferedArea.contains(visible)
        if !active && !eraseEnded && pending.isEmpty && (refreshDrawing || !reuse) {
            var source = strokes
            // Keep the same prefetched stroke set for writing and erasing.
            // The eraser still receives its own screen-space projection.
            if let index = host.spatialIndex {
                let prefetch = visible.insetBy(dx: -visible.width / 4, dy: -visible.height / 4)
                if bufferedArea.isNull || !bufferedArea.contains(visible) ||
                    (!navigating && !display.separateLasso && bufferedArea.width > prefetch.width) {
                    bufferedArea = prefetch
                }
                let area = RectD(x: Double(bufferedArea.minX), y: Double(bufferedArea.minY),
                                 width: Double(bufferedArea.width), height: Double(bufferedArea.height))
                source = index.queryStrokes(in: area)
                if display.separateLasso {
                    // Keep selected paths in document space for the entire drag.
                    // Include offscreen members, but rasterize only the visible crop.
                    let present = Set(source.map(\.id))
                    for id in lastSelection.subtracting(present).sorted(by: { $0.uuidString < $1.uuidString }) {
                        if let stroke = index.stroke(for: id) { source.append(stroke) }
                    }
                }
            }
            if let drawing = display.drawingIfChanged(source, renderer: renderer, force: refreshDrawing,
                                                      erasing: presentation == .erasing,
                                                      heldIndex: heldWritingCanvas == nil ? nil : host.spatialIndex,
                                                      visible: viewport.visibleCanvasRect(viewSize: host.bounds.size)) {
                originals.removeAll()
                if drawing.installPreview {
                    if !preview.awaitingShapes { releaseWritingCanvas() }
                    // Keep the original stacking order, including markers. Never
                    // paint a second pencil pass above the same rasterized ink.
                    let selected = display.separateLasso ? renderer.selectedStrokeIDs : Set<UUID>()
                    preview.install(base: drawing.base, selection: drawing.selection,
                                    nativeSelection: !selected.isEmpty && source.contains {
                                        selected.contains($0.id) && $0.tool == .pencil && $0.nativeInk?.guidedPencil == true
                                    },
                                    preserveEraseGrid: inputViewport == viewport, entries: display.stationaryEntries)
                }
                if usesDocumentLayer {
                    // An undo, recolor, marker reorder or clipped stroke can
                    // fold the current pen batch into the document image.
                    if !retiredCanvas && (consumed > 0 || !canvas.drawing.strokes.isEmpty) {
                        retireInput()
                        if presentation == .writing { prepareInput() }
                    }
                } else if let input = drawing.eraseInput {
                    // The eraser edits a hidden screen-space copy. The visible
                    // drawing stays in the same document coordinates as writing.
                    preview.update(viewport: viewport, translation: .zero, navigating: false)
                    recordErasePaths(input)
                    replaceDrawing(input)
                }
            }
            refreshDrawing = false
        }
        if usesDocumentLayer { selectionDidMove() }
        let geometry = strokes.filter { !display.ids.contains($0.id) }
        hasGeometryInk = !geometry.isEmpty
        return geometry
    }

    // Capture the unmodified paths on installation. A tap may already have
    // removed a stroke by the time the begin callback is delivered.
    private func recordErasePaths(_ installed: PKDrawing) {
        erasePaths.removeAll(keepingCapacity: true)
        originalMasks.removeAll(keepingCapacity: true)
        eraseKeys.removeAll(keepingCapacity: true)
        for path in installed.strokes {
            let key = path.path.creationDate
            eraseKeys.append(key)
            erasePaths[key] = path
            originalMasks[key] = path.mask?.cgPath.copy()
        }
    }

    private func snapshotEraser() {
        originals.removeAll(keepingCapacity: true)
        keyByID.removeAll(keepingCapacity: true)
        eraseViewport = display.drawingViewport
        let ids = display.orderedIDs
        guard let index = host?.spatialIndex else { return }
        for (id, key) in zip(ids, eraseKeys) {
            // A stale entry must not disable erasing every other visible stroke.
            originals[key] = index.stroke(for: id)
            keyByID[id] = key
        }
    }

    private func configure() {
        guard inputEnabled, !retiredCanvas, presentation != .document else { return }
        guard let host, let renderer = host.renderer else { return }
        guard !active, !eraseEnded else {
            needsConfiguration = true
            return
        }
        needsConfiguration = false
        let zoom = renderer.viewport.zoom
        let configuration = ToolConfiguration(tool: host.activeTool, color: host.activeColor,
            width: host.activeBaseWidth, zoom: zoom, pencilOnly: host.settings.fingerPansOnly,
            mode: host.eraserMode, radius: host.eraserRadius, tilt: host.eraserTiltToSize,
            response: presentation == .writing && host.activeTool != .eraser
                ? host.brushResponse : nil)
        VeritasConfigureSnap(canvas, documentOwner == nil && presentation == .writing && host.activeTool == .pencil &&
                             host.practiceCommit == nil)
        guard configuration != appliedTool else { return }
        let previousResponse = appliedTool?.response
        eraserFootprint.path = nil
        appliedTool = configuration
        canvas.parentHandlesHover = host.activeTool == .eraser
        canvas.drawingPolicy = host.settings.fingerPansOnly ? .pencilOnly : .anyInput
        if host.activeTool == .eraser {
            eraseMode = host.eraserMode
            // The size control is a screen radius. Do not shrink the eraser
            // when the page is zoomed out or scale the writing tool with it.
            let diameter = CGFloat(host.tiltAdjustedEraserRadius(baseRadius: host.eraserRadius, altitude: .pi / 2) * 2)
            if eraseMode == .whole {
                canvas.tool = PKEraserTool(.vector)
            } else {
                // The captured altitude controls the extension. Do not apply
                // an additional variable native radius outside the preview.
                let type: PKEraserTool.EraserType = .fixedWidthBitmap
                let limits = type.validWidthRange
                canvas.tool = PKEraserTool(type, width: min(limits.upperBound, max(limits.lowerBound, diameter)))
            }
            host.resumeEraserHover()
        } else if let kind = InkToolKind(rawValue: host.activeTool.rawValue) {
            style = kind
            let type = PencilKitStrokeBridge.inkType(kind)
            let width = CGFloat(host.activeBaseWidth) * zoom
            let limits = type.validWidthRange
            canvas.tool = PKInkingTool(type, color: PencilKitStrokeBridge.color(host.activeColor),
                                       width: min(limits.upperBound, max(limits.lowerBound, width)))
            // Equal public tools can leave the prior inner ink installed. Explicitly
            // restore it on reset.
            let response = configuration.response ?? BrushResponse()
            guard type != .marker, response.hasNativeAdjustment || previousResponse?.hasNativeAdjustment == true else { return }
            let pressure = type == .pen || type == .pencil ? response.nativePressureStep : 0
            let flatten = type == .pen && !response.nativeSpeedWidth
            let complete = VeritasApplyNativeInk(canvas, response.nativeSmoothingStep, pressure, flatten, type == .pencil)
            let status = complete ? "configured" : "unavailable or partial"
            let message = "Native ink \(status) for \(kind.rawValue) smoothing=\(response.nativeSmoothingStep) pressure=\(pressure) flatten=\(flatten)"
            if lastNativeLog != message {
                lastNativeLog = message
                AppLogManager.shared.log(complete ? .info : .warning, category: "CANVAS", message)
            }
        }
    }

    private func replaceDrawing(_ drawing: PKDrawing) {
        applying = true
        UIView.performWithoutAnimation { canvas.drawing = drawing }
        applying = false
        consumed = drawing.strokes.count
    }

    private var holdPoints: [Vec2] = []
    private var holdTimer: DispatchWorkItem?
    private var gestureID = 0
    private let holdDelay = 0.56

    private let rulerReadout: UILabel = {
        let label = UILabel()
        label.font = .monospacedDigitSystemFont(ofSize: 14, weight: .semibold)
        label.textAlignment = .center
        label.textColor = .white
        label.backgroundColor = UIColor(white: 0.12, alpha: 0.94)
        label.layer.cornerRadius = 14
        label.clipsToBounds = true
        label.isUserInteractionEnabled = false
        return label
    }()

    private func showLength(_ input: Pending, at point: CGPoint) {
        guard let unit = input.rulerUnit, let start = guidePoints.first,
              let ruler = host?.activeRulerGeometry else { return }
        let viewport = input.viewport
        let p = viewport.viewToCanvas(point)
        let length = p.distance(to: viewport.viewToCanvas(start)) / unit.pointsPerUnit
        rulerReadout.text = String(format: "%.2f", length) + " " + unit.rawValue
        let width = ceil(rulerReadout.intrinsicContentSize.width) + 22
        let normal = (ruler.edgeAStart - ruler.edgeBStart).normalized()
        let delta = p - (ruler.edgeAStart + ruler.edgeBStart) * 0.5
        let sign: CGFloat = delta.x * normal.x + delta.y * normal.y >= 0 ? 1 : -1
        let gap = 30 + abs(CGFloat(normal.x)) * width / 2
        let x = point.x + sign * CGFloat(normal.x) * gap
        let y = point.y + sign * CGFloat(normal.y) * gap
        rulerReadout.frame = CGRect(x: max(0, min(clipView.bounds.width - width, x - width / 2)),
                                   y: max(0, min(clipView.bounds.height - 28, y - 14)),
                                   width: width, height: 28)
        if rulerReadout.superview == nil { clipView.addSubview(rulerReadout) }
    }

    private var guideView: PKCanvasView?
    private var guidePoints: [CGPoint] = []
    private var guideFoldedBatch = false

    private func previewGuide(_ input: Pending, at point: CGPoint) {
        if let last = guidePoints.last, hypot(last.x - point.x, last.y - point.y) < 1 { return }
        guidePoints.append(point)
        let coordinates = guidePoints.map { location -> CGPoint in
            let p = input.viewport.viewToCanvas(location)
            return CGPoint(x: p.x, y: p.y)
        }
        var preview: PKStroke
        if input.template.tool == .pencil {
            // Capture runs in view points. Use the same width and positions
            // for the temporary pencil path until the real path is published.
            var tool = input.template
            tool.baseWidth *= Double(input.viewport.zoom)
            guard let generated = PencilKitStrokeBridge.outline(guidePoints, template: tool,
                                                                seed: input.guidePreview?.randomSeed) else { return }
            preview = generated
        } else {
            guard let generated = PencilKitStrokeBridge.outline(coordinates, template: input.template,
                                                                seed: input.guidePreview?.randomSeed) else { return }
            preview = generated
            preview.transform = preview.transform.concatenating(input.viewport.inkTransform)
        }
        if guideView == nil {
            let view = PKCanvasView(frame: canvas.frame)
            view.overrideUserInterfaceStyle = .light
            view.isOpaque = false
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            if consumed > 0 {
                guard let background = display.guideBackground() else { return }
                self.preview.install(base: background, selection: nil, entries: display.stationaryEntries)
                self.preview.update(viewport: input.viewport, translation: .zero, navigating: false)
                guideFoldedBatch = true
            }
            canvas.mask = UIView(frame: canvas.bounds)
            clipView.addSubview(view)
            guideView = view
        }
        pending[pending.count - 1].guidePreview = preview
        guideView?.drawing = PKDrawing(strokes: [preview])
        if input.rulerUnit != nil { showLength(input, at: point) }
    }

    private func clearGuide() {
        rulerReadout.removeFromSuperview()
        guard guideView != nil || !guidePoints.isEmpty else { return }
        guideView?.removeFromSuperview()
        self.guideView = nil
        guidePoints.removeAll(keepingCapacity: true)
        guideFoldedBatch = false
        canvas.mask = nil
    }

    // A hold can precede publication. Leave the real Pencil contact alive
    // and replace only the affected screen region until its path arrives.
    private var holdPatch: UIImageView?
    private var holdMask: UIView?

    private func removeHoldPatch() {
        guard let holdPatch else { return }
        UIView.performWithoutAnimation {
            if canvas.mask === holdMask { canvas.mask = nil }
            holdPatch.removeFromSuperview()
        }
        self.holdPatch = nil
        holdMask = nil
    }

    private func previewHeldShape(_ shape: HoldToSnapRecognizer.RecognizedShape,
                                   input: Pending, prior: [PKStroke]) {
        guard canvas.mask == nil, !holdPoints.isEmpty else { return }
        let viewport = input.viewport
        let width = CGFloat(input.template.baseWidth) * viewport.zoom
        let paths = Self.holdPaths(shape, viewport: viewport, width: width)
        var template = input.template
        template.baseWidth = Double(width)
        let style = input.snapStyle()
        let projected = paths.compactMap { points -> PKStroke? in
            if template.tool == .pen || template.tool == .fountain || template.tool == .applePen {
                // If the generator cannot supply this nib, leave the real
                // stroke visible until its measured points become available.
                return PencilKitStrokeBridge.generatedGeometry(points, template: input.template, zoom: viewport.zoom)
            }
            return PencilKitStrokeBridge.referenceStroke(points, template: template, sample: style, date: Date())
        }
        guard projected.count == paths.count, !projected.isEmpty,
              projected.allSatisfy({ !$0.renderBounds.isEmpty && !$0.renderBounds.isInfinite &&
                  $0.path.contains(where: { $0.opacity > 0 && $0.size.width > 0 && $0.size.height > 0 })
              }) else { return }
        var region = projected.reduce(CGRect.null) { $0.union($1.renderBounds) }
        for p in holdPoints {
            region = region.union(CGRect(origin: viewport.canvasToView(p), size: CGSize(width: 1, height: 1)))
        }
        let margin = max(width * 2, 8)
        region = region.insetBy(dx: -margin, dy: -margin).integral.intersection(canvas.bounds)
        guard !region.isEmpty, !region.isNull else { return }
        // A usable path can still yield a transparent image for a thin
        // native nib. Check the replacement alone before hiding any ink.
        let base = prior.filter { $0.renderBounds.intersects(region) }
        let drawing = PKDrawing(strokes: base + projected)
        let pixelBudget: CGFloat = 4_000_000
        let scale = min(canvas.traitCollection.displayScale,
                        (pixelBudget / (region.width * region.height)).squareRoot())
        var image: UIImage?
        canvas.traitCollection.performAsCurrent {
            let outline = PKDrawing(strokes: projected).image(from: region, scale: scale)
            guard let pixels = outline.cgImage, SnappedInkRenderer.hasCoverage(pixels) else { return }
            image = base.isEmpty ? outline : drawing.image(from: region, scale: scale)
        }
        guard let image, image.cgImage != nil else { return }
        let patch = UIImageView(image: image)
        patch.frame = canvas.convert(region, to: clipView)
        patch.isUserInteractionEnabled = false
        let mask = UIView(frame: canvas.bounds)
        let outside = UIBezierPath(rect: canvas.bounds)
        outside.append(UIBezierPath(rect: region))
        let layer = CAShapeLayer()
        layer.fillRule = .evenOdd
        layer.path = outside.cgPath
        mask.layer.addSublayer(layer)
        UIView.performWithoutAnimation {
            clipView.addSubview(patch)
            canvas.mask = mask
        }
        holdPatch = patch
        holdMask = mask
        AppLogManager.shared.log(.info, category: "SHAPE", "\(template.tool.rawValue) hold preview waiting for native ink")
    }

    private static func holdPaths(_ shape: HoldToSnapRecognizer.RecognizedShape,
                                  viewport: CanvasViewportTransform, width: CGFloat) -> [[CGPoint]] {
        func view(_ p: Vec2) -> CGPoint { viewport.canvasToView(p) }
        func rotated(_ rect: RectD, _ rotation: Double, _ u: Double, _ v: Double) -> CGPoint {
            let x = u * rect.width / 2, y = v * rect.height / 2
            return view(Vec2(rect.midX + x * cos(rotation) - y * sin(rotation),
                             rect.midY + x * sin(rotation) + y * cos(rotation)))
        }
        func oval(_ rect: RectD, _ rotation: Double) -> [CGPoint] {
            let count = Int(min(1024, max(32, ceil(Double.pi * max(rect.width, rect.height) * Double(viewport.zoom) / 2))))
            return (0...count).map { i in
                let angle = Double(i) * 2 * Double.pi / Double(count)
                return rotated(rect, rotation, cos(angle), sin(angle))
            }
        }
        func line(_ a: CGPoint, _ b: CGPoint, control: CGPoint? = nil) -> [CGPoint] {
            let count = Int(min(512, max(2, ceil(hypot(b.x - a.x, b.y - a.y) / 2))))
            return (0...count).map { i -> CGPoint in
                let t = CGFloat(i) / CGFloat(count), s = 1 - t
                guard let c = control else { return CGPoint(x: s*a.x + t*b.x, y: s*a.y + t*b.y) }
                let x = s*s*a.x + 2*s*t*c.x + t*t*b.x
                let y = s*s*a.y + 2*s*t*c.y + t*t*b.y
                return CGPoint(x: x, y: y)
            }
        }
        func polygon(_ vertices: [CGPoint]) -> [[CGPoint]] {
            guard let first = vertices.first else { return [] }
            var result = [first]
            for i in vertices.indices {
                result.append(contentsOf: line(vertices[i], vertices[(i+1) % vertices.count]).dropFirst())
            }
            return [result]
        }
        switch shape {
        case .line(let a, let b): return [line(view(a), view(b))]
        case .triangle(let points): return polygon(points.map(view))
        case .rectangle(let r, let rotation):
            return polygon([rotated(r, rotation, -1, -1), rotated(r, rotation, 1, -1),
                            rotated(r, rotation, 1, 1), rotated(r, rotation, -1, 1)])
        case .circle(let center, let radius):
            return [oval(RectD(x: center.x-radius, y: center.y-radius, width: 2*radius, height: 2*radius), 0)]
        case .ellipse(let r, let rotation): return [oval(r, rotation)]
        case .arrow(let a, let b, let control):
            let start = view(a), end = view(b), ref = control.map(view) ?? start
            let shaft = line(start, end, control: control.map(view))
            let angle = atan2(end.y - ref.y, end.x - ref.x)
            let length = min(max(12 * viewport.zoom, width * 3.8), hypot(end.x-start.x, end.y-start.y) * 0.45)
            func wing(_ theta: CGFloat) -> CGPoint {
                CGPoint(x: end.x - length*cos(theta), y: end.y - length*sin(theta))
            }
            var head = line(wing(angle - 0.52), end)
            head.append(contentsOf: line(end, wing(angle + 0.52)).dropFirst())
            return [shaft, head]
        }
    }

    private func cancelHold() {
        VeritasArmSnap(canvas, nil)
        holdTimer?.cancel()
        holdTimer = nil
        holdPoints.removeAll(keepingCapacity: true)
    }

    private func sampleHold(_ point: CGPoint) {
        guard active, !erasing, !cancelled, let input = pending.last,
              let host, host.practiceCommit == nil else { return }
        let position = input.viewport.viewToCanvas(point)
        if let guide = input.guide {
            previewGuide(input, at: input.viewport.canvasToView(guide(position)))
            return
        }
        if input.heldCandidate != nil {
            // Allow contact drift within the visible nib after recognition.
            let tolerance = max(4.5, CGFloat(input.template.baseWidth) * input.viewport.zoom * 0.5)
            guard let anchor = lastLocation, hypot(point.x - anchor.x, point.y - anchor.y) > tolerance else { return }
            removeHoldPatch()
            pending[pending.count - 1].heldCandidate = nil
            pending[pending.count - 1].held = false
        }
        if let last = holdPoints.last, last.distance(to: position) * Double(input.viewport.zoom) < 1 { return }
        if holdPoints.count >= 2048 {
            holdPoints = stride(from: 0, to: holdPoints.count, by: 2).map { holdPoints[$0] }
        }
        holdPoints.append(position)
        if let anchor = lastLocation, hypot(point.x - anchor.x, point.y - anchor.y) <= 4.5 { return }
        lastLocation = point
        lastMotion = CACurrentMediaTime()
        if holdTimer == nil { scheduleHold(after: holdDelay) }
    }

    private func scheduleHold(after delay: TimeInterval) {
        let id = gestureID
        let item = DispatchWorkItem { [weak self] in
            guard let self, self.gestureID == id else { return }
            self.holdTimer = nil
            self.checkHold()
        }
        holdTimer = item
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
    }

    private func checkHold() {
        guard active, !cancelled, !erasing, !retiredCanvas, let host, let input = pending.last,
              let delegate = host.interactionDelegate, let start = holdPoints.first else { return }
        let gesture = canvas.drawingGestureRecognizer
        let touching = (objectObserver.pencil).map { $0.phase == .moved || $0.phase == .stationary || $0.phase == .began }
        guard touching ?? (gesture.state == .began || gesture.state == .changed) else { return }
        let remaining = holdDelay - (CACurrentMediaTime() - lastMotion)
        if remaining > 0 {
            scheduleHold(after: remaining)
            return
        }
        let sheet = host.layoutMode == .whiteboard ? nil : host.pageBoundsForPoint?(start)
        if host.layoutMode != .whiteboard && host.pageBoundsForPoint != nil && sheet == nil { return }
        var template = input.template
        template.pageIndex = host.pageHeightProvider?(start) ?? 0
        let clip = sheet.map { host.drawingClampBounds(forSheet: $0) }
        guard var ink = HoldToSnapRecognizer.liveCandidate(points: holdPoints, template: template, clip: clip),
              let shape = HoldToSnapRecognizer.recognize(stroke: ink) else { return }
        ink.baseWidth = template.baseWidth
        var style = input.snapStyle()
        if template.tool == .pencil || template.tool == .pen || template.tool == .fountain || template.tool == .applePen {
            if VeritasDetectedInk(canvas) != nil { return }
            // Only the published path contains PencilKit's actual pressure
            // response. Never cancel the live contact to manufacture a nib.
            let index = consumed + pending.count - 1
            let paths = canvas.drawing.strokes
            guard paths.indices.contains(index),
                  let captured = PencilKitStrokeBridge.heldInkStyle(paths[index],
                    width: template.baseWidth, zoom: input.viewport.zoom) else {
                guard input.heldCandidate == nil else { return }
                // Avoid flashing an estimated solid nib just before the
                // native alternative strokes arrive. Keep the fallback
                // candidate even when native recognition returns nothing.
                if !VeritasSnapArmed(canvas) {
                    previewHeldShape(shape, input: input, prior: Array(paths.prefix(index)))
                }
                pending[pending.count - 1].heldCandidate = ink
                pending[pending.count - 1].held = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                return
            }
            style = captured
        }
        // Consume the freehand transaction before cancelling its recognizer.
        // Neither cancellation nor a delayed tool-up can insert a second stroke.
        active = false
        defer { host.finishNativeContact(on: self) }
        gestureID &+= 1
        cancelHold()
        _ = pending.popLast()
        if !pending.isEmpty { commitAvailable() }
        gesture.isEnabled = false
        retireInput()
        refreshDrawing = true
        prepareInput()
        synchronizeDrawing()
        if input.heldCandidate == nil {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }
        host.snappedTool = template.tool
        host.snappedInk = snapProfile(style, shape: shape, tool: template.tool)
        defer { host.snappedInk = nil; host.snappedTool = nil }
        if case .line(let start, let end) = shape {
            delegate.canvasDidCommitHoldSnappedLine(start: start, end: end, color: ink.color,
                width: ink.baseWidth, dashPattern: ink.dashPattern, pageIndex: ink.pageIndex)
        } else {
            delegate.canvasDidRequestHoldShapeSnap(for: ink)
        }
    }

    // PencilKit delegate events and UIKit gesture termination can arrive in
    // either order. Allow the normal delegate one turn to finish the stroke.
    private func finishIfUnreported(cancelled wasCancelled: Bool, pencilEnded: Bool = false) {
        guard active else { return }
        let id = gestureID
        DispatchQueue.main.async { [weak self] in
            guard let self, self.gestureID == id, self.active, !self.retiredCanvas else { return }
            let gesture = self.canvas.drawingGestureRecognizer
            if !pencilEnded && gesture.numberOfTouches > 0 && (gesture.state == .began || gesture.state == .changed) { return }
            self.cancelled = self.cancelled || wasCancelled
            self.canvasViewDidEndUsingTool(self.canvas)
            if pencilEnded { self.resetStuckRecognizer(gesture) }
        }
    }

    private func resetStuckRecognizer(_ gesture: UIGestureRecognizer) {
        guard !active, !retiredCanvas, gesture === canvas.drawingGestureRecognizer,
              gesture.state == .began || gesture.state == .changed else { return }
        gesture.isEnabled = false
        gesture.isEnabled = true
    }

    func allowsSimultaneousNavigation(with gesture: UIGestureRecognizer) -> Bool {
        guard inputEnabled, !retiredCanvas, gesture !== canvas.drawingGestureRecognizer else { return false }
        return gesture === objectObserver || gesture.view?.isDescendant(of: canvas) == true
    }

    static func contactFinished(phase: UITouch.Phase?, attached: Bool,
                                state: UIGestureRecognizer.State, touches: Int) -> Bool {
        if let phase { return !attached || phase == .ended || phase == .cancelled }
        return touches == 0 || (state != .began && state != .changed)
    }

    private var hasReleasedContact: Bool {
        let touch = objectObserver.pencil
        let gesture = canvas.drawingGestureRecognizer
        return Self.contactFinished(phase: touch?.phase, attached: touch?.window != nil,
                                    state: gesture.state, touches: gesture.numberOfTouches)
    }

    // Never finalize a full erase inside the hover recognizer. UIKit can
    // deliver hover-began before the native end callback. Preserve the new
    // position and let the current gesture's guarded completion consume it.
    func acceptEraserHover() -> Bool {
        guard active else { return true }
        guard erasing, !retiredCanvas, hasReleasedContact else { return false }
        if let touch = objectObserver.pencil {
            finishIfUnreported(cancelled: touch.phase == .cancelled, pencilEnded: true)
        } else {
            let gesture = canvas.drawingGestureRecognizer
            finishIfUnreported(cancelled: gesture.state == .cancelled || gesture.state == .failed)
        }
        return true
    }

    func recoverEndedGesture() {
        guard inputEnabled, active, !retiredCanvas, hasReleasedContact else { return }
        let gesture = canvas.drawingGestureRecognizer
        cancelled = cancelled || objectObserver.pencil?.phase == .cancelled
        cancelled = cancelled || gesture.state == .failed || gesture.state == .cancelled
        AppLogManager.shared.log(.warning, category: "CANVAS", "Released stale PencilKit gesture before navigation")
        canvasViewDidEndUsingTool(canvas)
        resetStuckRecognizer(gesture)
    }

    @objc private func trackMotion(_ recognizer: UIGestureRecognizer) {
        guard !retiredCanvas, recognizer === canvas.drawingGestureRecognizer else { return }
        switch recognizer.state {
        case .cancelled, .failed:
            guard active else { return }
            cancelled = true
            finishIfUnreported(cancelled: true)
        case .ended:
            finishIfUnreported(cancelled: false)
        case .began, .changed:
            guard active, objectObserver.pencil == nil else { return }
            if erasing && recognizer.numberOfTouches == 0 { return }
            let point = recognizer.location(in: canvas)
            if erasing { eraseOtherObjects(at: point) }
            else { sampleHold(point) }
        default: break
        }
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        guard canvasView === canvas, !retiredCanvas, !applying, !active, inputEnabled,
              presentation != .document, let host, let renderer = host.renderer else { return }
        if eraseEnded { finishErase() }
        commitAvailable()
        removeHoldPatch()
        // Tool-up may precede publication. Preserve the FIFO for rapid
        // writing. Explicit cancellations are handled at tool-up.
        gestureID &+= 1
        cancelHold()
        active = true
        cancelled = false
        lastMotion = CACurrentMediaTime()
        lastLocation = nil
        host.beginNativeInteraction()
        if erasing {
            clearErasePreview()
            reconciledIdleErase = false
            snapshotEraser()
            host.interactionDelegate?.canvasDidBeginEraseGesture()
            lastErasePoint = nil
            lastShapeRadius = nil
            lastEraseSample = nil
            if let touch = objectObserver.pencil {
                eraseOtherObjects(at: touch.preciseLocation(in: canvas), altitude: Double(touch.altitudeAngle))
            } else if canvas.drawingGestureRecognizer.numberOfTouches > 0 {
                eraseOtherObjects(at: canvas.drawingGestureRecognizer.location(in: canvas))
            }
        } else {
            let ink = InkStroke(tool: style, color: host.activeColor, baseWidth: host.activeBaseWidth,
                                nibAngle: host.activeNibAngle, audioOffsetSeconds: host.activeAudioOffsetProvider?(),
                                segments: [])
            let first = objectObserver.start ?? (canvas.drawingGestureRecognizer.numberOfTouches > 0
                ? canvas.drawingGestureRecognizer.location(in: canvas) : nil)
            let contact = first.map { renderer.viewport.viewToCanvas($0) }
            let guide = contact.flatMap { host.inkGuide(at: $0) }
            if style == .pencil {
                let eligible = documentOwner == nil && guide == nil && host.practiceCommit == nil && pending.isEmpty
                VeritasConfigureSnap(canvas, eligible)
                if eligible {
                    let id = gestureID
                    VeritasArmSnap(canvas) { [weak self, weak canvasView] in
                        guard let self, self.active, self.canvas === canvasView, self.gestureID == id else { return }
                        // PencilKit has already installed its alternative strokes.
                        // Never put a generated preview on top of that animation.
                        self.removeHoldPatch()
                        AppLogManager.shared.log(.info, category: "SHAPE", "Native Pencil shape preview")
                    }
                }
            }
            pending.append(Pending(viewport: renderer.viewport, template: ink, response: host.brushResponse, guide: guide?.project,
                                   guideContact: contact, rulerUnit: guide?.unit))
            if let touch = objectObserver.pencil {
                pending[pending.count - 1].captureNib(touch, in: canvas)
            }
            if let start = objectObserver.start { sampleHold(start) }
            else if canvas.drawingGestureRecognizer.numberOfTouches > 0 {
                sampleHold(canvas.drawingGestureRecognizer.location(in: canvas))
            }
        }
    }

    private func clearErasePreview() {
        wholeHits.removeAll(keepingCapacity: true)
        queuedWholePreview = nil
        if let liveMask, preview.mask === liveMask { preview.mask = nil }
        liveMask = nil
        eraserFootprint.path = nil
    }

    private func showFootprint(at point: CGPoint, radius: CGFloat) {
        guard radius.isFinite, radius > 0, point.x.isFinite, point.y.isFinite else {
            eraserFootprint.path = nil
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        eraserFootprint.frame = clipView.bounds
        eraserFootprint.strokeColor = host?.renderer?.isDarkPaper == true ? UIColor.white.cgColor : UIColor.black.cgColor
        eraserFootprint.shadowColor = host?.renderer?.isDarkPaper == true ? UIColor.black.cgColor : UIColor.white.cgColor
        eraserFootprint.path = CGPath(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius,
                                                       width: 2 * radius, height: 2 * radius), transform: nil)
        CATransaction.commit()
    }

    private func hideEraserFootprint() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        eraserFootprint.path = nil
        CATransaction.commit()
    }

    func clearIdleCursor() {
        guard !active else { return }
        hideEraserFootprint()
    }

    func updateEraserHover(at point: CGPoint?, altitude: CGFloat) {
        guard !active else { return }
        // The cursor belongs to the host. A pending commit or a replacement
        // of the hidden editable drawing must not consume a real hover.
        guard let point, let host, host.bounds.contains(point), host.window != nil,
              host.activeTool == .eraser, inputEnabled, erasing,
              !host.isActivelyNavigating, host.settings.applePencilHoverEnabled else {
            hideEraserFootprint()
            return
        }
        let radius = host.tiltAdjustedEraserRadius(baseRadius: host.eraserRadius, altitude: Double(altitude))
        showFootprint(at: clipView.convert(point, from: host), radius: CGFloat(radius))
    }

    private func eraseOtherObjects(at point: CGPoint, altitude: Double = .pi / 2) {
        guard let host else { return }
        let p = eraseViewport.viewToCanvas(point)
        let radius = host.tiltAdjustedEraserRadius(baseRadius: host.eraserRadius, altitude: altitude) / Double(eraseViewport.zoom)
        if canvas.parentHandlesHover {
            showFootprint(at: point, radius: CGFloat(radius) * eraseViewport.zoom)
        }
        if !originals.isEmpty && radius > 0 {
            let spacing = min(radius * 0.35, 10 / Double(eraseViewport.zoom))
            let screenPoint = 1 / Double(eraseViewport.zoom)
            if eraseMode == .whole || (lastEraseSample.map({
                $0.point.distance(to: p) >= spacing || abs($0.radius - radius) >= screenPoint
            }) ?? true) {
                if eraseMode == .partial {
                    if liveMask == nil {
                        let mask = LiveEraseMask(frame: canvas.bounds)
                        mask.isOpaque = false
                        mask.backgroundColor = .clear
                        mask.contentScaleFactor = max(1, preview.traitCollection.displayScale)
                        mask.isUserInteractionEnabled = false
                        mask.setNeedsDisplay()
                        preview.mask = mask
                        liveMask = mask
                    }
                    liveMask?.extend(to: point, radius: CGFloat(radius) * eraseViewport.zoom)
                } else {
                    previewWholeErase(from: lastEraseSample?.point ?? p, to: p, radius: radius)
                }
                lastEraseSample = (p, radius)
            }
        }
        guard hasGeometryInk || host.hasErasableShapesOrTapes else { return }
        // Shape cuts use the same screen-space sampling as the live ring,
        // including tilt changes when the tip is nearly stationary.
        let pixel = 1 / Double(eraseViewport.zoom)
        if let lastErasePoint, let lastShapeRadius,
           lastErasePoint.distance(to: p) < min(radius * 0.35, 2 * pixel),
           abs(lastShapeRadius - radius) < pixel { return }
        lastShapeRadius = radius
        // Only shapes, tape and Veritas guide/pattern geometry need a second pass.
        host.performErase(from: lastErasePoint ?? p, to: p, altitude: altitude, excluding: display.ids,
                          capturedRadius: radius)
        lastErasePoint = p
    }

    private func previewWholeErase(from a: Vec2, to b: Vec2, radius: Double) {
        guard let index = host?.spatialIndex else { return }
        let before = wholeHits.count
        for id in index.wholeEraseHits(from: a, to: b, radius: radius, excluding: wholeHits) {
            guard let key = keyByID[id], originals[key] != nil, let stroke = erasePaths[key] else { continue }
            // A prior partial cut leaves a complete spline behind a mask.
            // A sweep entirely inside that gap must not delete the survivor.
            if let mask = stroke.mask {
                let start = eraseViewport.canvasToView(a), end = eraseViewport.canvasToView(b)
                let r = CGFloat(radius) * eraseViewport.zoom
                let sweep: CGPath
                if start == end {
                    sweep = CGPath(ellipseIn: CGRect(x: end.x - r, y: end.y - r, width: 2*r, height: 2*r), transform: nil)
                } else {
                    let line = CGMutablePath()
                    line.move(to: start)
                    line.addLine(to: end)
                    sweep = line.copy(strokingWithWidth: 2*r, lineCap: .round, lineJoin: .round, miterLimit: 1)
                }
                var inverse = stroke.transform.inverted()
                guard let local = sweep.copy(using: &inverse), !mask.cgPath.intersection(local).isEmpty else { continue }
            }
            wholeHits.insert(id)
        }
        guard wholeHits.count != before, queuedWholePreview == nil else { return }
        let id = gestureID
        queuedWholePreview = id
        DispatchQueue.main.async { [weak self] in
            guard let self, self.gestureID == id, self.queuedWholePreview == id,
                  self.active, self.erasing, !self.cancelled else { return }
            self.queuedWholePreview = nil
            self.stageProjection()
        }
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard canvasView === canvas, !retiredCanvas, !applying else { return }
        if erasing {
            // The visible whole-erase set is driven by the same sweep as commit.
            if eraseEnded {
                finishErase(force: false)
            } else if !active && presentation == .erasing {
                // A previously committed erasure may finish asynchronously.
                // Reconcile against the installed projection, never against
                // a previous drawing or an in-flight new gesture.
                let id = gestureID
                DispatchQueue.main.async { [weak self, weak canvasView] in
                    guard let self, let canvasView, self.canvas === canvasView, self.gestureID == id,
                          self.erasing, !self.active, !self.eraseEnded, !self.retiredCanvas,
                          !self.reconciledIdleErase,
                          canvasView.drawingGestureRecognizer.numberOfTouches == 0 else { return }
                    let paths = canvasView.drawing.strokes
                    guard paths.count != self.eraseKeys.count ||
                            !zip(paths, self.eraseKeys).allSatisfy({ $0.0.path.creationDate == $0.1 }) else { return }
                    self.reconciledIdleErase = true
                    self.refreshDrawing = true
                    self.synchronizeDrawing()
                }
            }
            return
        }
        if active, pending.last?.heldCandidate != nil,
           canvasView.drawing.strokes.count == consumed + pending.count {
            // A real pressure profile is now available. Leave PencilKit's
            // callback stack before retiring the old input and preview.
            let id = gestureID
            DispatchQueue.main.async { [weak self, weak canvasView] in
                guard let self, self.gestureID == id, self.canvas === canvasView,
                      self.active, self.pending.last?.heldCandidate != nil else { return }
                self.checkHold()
            }
        }
        if active, guideView != nil, let input = pending.last, input.guide != nil,
           canvasView.drawing.strokes.count == consumed + pending.count,
           let source = canvasView.drawing.strokes.last,
           let captured = input.constrained(source, clip: nil), !captured.renderBounds.isEmpty {
            guideView?.drawing = PKDrawing(strokes: [captured])
        }
        if !active { commitAvailable() }
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        guard canvasView === canvas, !retiredCanvas, active else { return }
        rulerReadout.removeFromSuperview()
        if !cancelled, !erasing, pending.count == 1, var input = pending.last,
           input.template.tool == .pencil, input.guide == nil,
           let data = VeritasDetectedInk(canvas), let detected = try? PKDrawing(data: data),
           let template = detected.strokes.first, let host,
           let start = holdPoints.first ?? input.guideContact {
            let animationMode = VeritasPreviewAdvanced(canvas) ? "advanced" : "system"
            AppLogManager.shared.log(.info, category: "SHAPE", "Pencil hold animation=\(animationMode)")
            var ink = input.template
            ink.pageIndex = host.pageHeightProvider?(start) ?? 0
            let sheet = host.layoutMode == .whiteboard ? nil : host.pageBoundsForPoint?(start)
            let clip = sheet.map { host.drawingClampBounds(forSheet: $0) }
            let validPage = host.layoutMode == .whiteboard || host.pageBoundsForPoint == nil || sheet != nil
            // Prefer the corrected centerline. Multi-component arrows need the
            // original continuous gesture for Veritas's editable arrow model.
            var corrected: InkStroke?
            if validPage && detected.strokes.count == 1 {
                let points = template.path.map { sample in
                    input.viewport.viewToCanvas(sample.location.applying(template.transform))
                }
                if let path = HoldToSnapRecognizer.liveCandidate(points: points, template: ink, clip: clip),
                   HoldToSnapRecognizer.recognize(stroke: path) != nil {
                    corrected = path
                }
            }
            if validPage, let candidate = corrected ?? HoldToSnapRecognizer.liveCandidate(
                points: holdPoints, template: ink, clip: clip),
               HoldToSnapRecognizer.recognize(stroke: candidate) != nil, host.interactionDelegate != nil {
                input.held = true
                input.heldCandidate = candidate
                if let profile = PencilKitStrokeBridge.heldInkStyle(template, width: ink.baseWidth,
                        zoom: input.viewport.zoom, detected: detected) {
                    cancelHold()
                    active = false
                    pending.removeAll()
                    // Register the editor revision before retiring the native
                    // result. An empty prior batch may require no base update.
                    let committed = commitMeasuredHold(input, native: template, ink: candidate, captured: profile)
                    let handoff = committed && preview.awaitingShapes
                    retireInput(preservingUnpublished: true, holdSnap: handoff)
                    refreshDrawing = true
                    prepareInput()
                    synchronizeDrawing()
                    host.finishNativeContact(on: self)
                    return
                }
            }
            // An unrepresentable result must never reserve slots in the
            // publication queue that might consume the user's next strokes.
            if validPage && detected.strokes.count > 1 {
                let pieces = detected.strokes.compactMap {
                    PencilKitStrokeBridge.convert($0, viewport: input.viewport, template: ink, clip: clip)
                }
                if pieces.count == detected.strokes.count {
                    cancelHold()
                    active = false
                    pending.removeAll()
                    retireInput(preservingUnpublished: true)
                    for piece in pieces { host.commitWritingInk(piece) }
                    refreshDrawing = true
                    prepareInput()
                    synchronizeDrawing()
                    host.finishNativeContact(on: self)
                    return
                }
            }
        }
        cancelHold()
        active = false
        defer {
            if let owner = documentOwner { host?.finishNativeContact(on: owner) }
            else { host?.finishNativeContact(on: self) }
        }
        if erasing {
            eraserFootprint.path = nil
            eraseEnded = true
            if lastEraseSample != nil || originals.isEmpty {
                finishErase()
                viewportDidChange()
                return
            }
            // Native erasures can be published hundreds of milliseconds after
            // tool-up. Keep a single undo transaction open across both callbacks.
            let id = gestureID
            let deadline = DispatchWorkItem { [weak self, weak canvasView] in
                guard let self, self.canvas === canvasView, self.gestureID == id, self.eraseEnded else { return }
                self.finishErase()
                self.viewportDidChange()
            }
            eraseDeadline = deadline
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: deadline)
            DispatchQueue.main.async { [weak self, weak canvasView] in
                guard let self, self.canvas === canvasView, self.gestureID == id else { return }
                self.finishErase(force: false)
                self.viewportDidChange()
            }
        } else {
            if cancelled { removeHoldPatch() }
            if cancelled && canvas.drawing.strokes.count < consumed + pending.count {
                let folded = guideFoldedBatch
                _ = pending.popLast()
                if folded && pending.isEmpty {
                    retireInput()
                    prepareInput()
                    refreshDrawing = true
                    synchronizeDrawing()
                } else {
                    clearGuide()
                }
            } else if !pending.isEmpty {
                let shouldSnap = !cancelled && pending.last?.guide == nil &&
                    (pending.last?.heldCandidate != nil || CACurrentMediaTime() - lastMotion >= holdDelay)
                pending[pending.count - 1].held = shouldSnap
            }
            // PencilKit can deliver the last pressure update after tool-up.
            DispatchQueue.main.async { [weak self, weak canvasView] in
                guard let self, self.canvas === canvasView else { return }
                self.commitAvailable()
                // A visible guided gesture can end without a published path.
                // Detach its canvas before a later callback can consume the
                // next gesture. A cancelled contact must never create ink.
                if !self.active, !self.cancelled, self.canvas === canvasView,
                   self.pending.count == 1, let input = self.pending.last,
                   input.guide != nil, (input.guidePreview?.path.count ?? 0) > 1 {
                    // Keep just this arc visible while the old canvas publishes.
                    // The document projection already includes the prior batch.
                    let cover = self.guideView
                    if let visible = input.guidePreview {
                        cover?.drawing = PKDrawing(strokes: [visible])
                    }
                    self.guideView = nil
                    self.guidePoints.removeAll(keepingCapacity: true)
                    self.guideFoldedBatch = false
                    self.retainUnpublishedInk(cover: cover)
                    self.synchronizeDrawing()
                }
                self.viewportDidChange()
            }
            if needsConfiguration { configure() }
        }
    }

    func flush() {
        defer { host?.finishNativeContact(on: self) }
        cancelHold()
        if active {
            // Let PencilKit finish/cancel its gesture while the original pane
            // and its delegate are still available.
            canvas.drawingGestureRecognizer.isEnabled = false
            canvas.drawingGestureRecognizer.isEnabled = true
        }
        if erasing {
            if active {
                active = false
                eraseEnded = true
            }
            if eraseEnded { finishErase() }
        } else {
            active = false
            commitAvailable()
            if !pending.isEmpty { retainUnpublishedInk() }
        }
    }

    // A tool or viewport change can arrive between tool-up and publication.
    // Retain the old drawing only for that gap. A new canvas cannot consume
    // its pending inputs, and the old callbacks cannot mutate the new tool.
    private func retainUnpublishedInk(cover: PKCanvasView? = nil) {
        let source = canvas
        let firstIndex = consumed
        let waiting = pending
        pending.removeAll()
        retireInput(preservingUnpublished: true)
        refreshDrawing = true
        if presentation != .document { prepareInput() }
        let deadline = CACurrentMediaTime() + 0.6
        readUnpublishedInk(source, from: firstIndex, inputs: waiting, deadline: deadline, cover: cover)
    }

    private func readUnpublishedInk(_ source: PKCanvasView, from start: Int, inputs: [Pending],
                                    deadline: CFTimeInterval, cover: PKCanvasView? = nil) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self, let host = self.host, self.canvas !== source else {
                cover?.removeFromSuperview()
                return
            }
            if let cover, let viewport = inputs.first?.viewport, viewport != host.renderer?.viewport {
                cover.removeFromSuperview()
            }
            let paths = source.drawing.strokes
            var ready = 0
            while ready < inputs.count, start + ready < paths.count, !paths[start + ready].path.isEmpty {
                ready += 1
            }
            for i in 0..<ready {
                let input = inputs[i]
                if input.guide != nil {
                    self.commitGuide(input, source: paths[start + i])
                    host.mtkView.setNeedsDisplay()
                    continue
                }
                let native = paths[start + i]
                guard let first = native.path.first else { continue }
                let point = input.viewport.viewToCanvas(first.location.applying(native.transform))
                var template = input.template
                template.pageIndex = host.pageHeightProvider?(point) ?? 0
                let sheet = host.layoutMode == .whiteboard ? nil : host.pageBoundsForPoint?(point)
                if host.layoutMode != .whiteboard && host.pageBoundsForPoint != nil && sheet == nil { continue }
                let clip = sheet.map { host.drawingClampBounds(forSheet: $0) }
                if let ink = PencilKitStrokeBridge.convert(native, viewport: input.viewport, template: template, clip: clip) {
                    if !self.commitMeasuredHold(input, native: native, ink: ink) {
                        host.commitWritingInk(ink)
                    }
                    self.refreshDrawing = true
                    host.mtkView.setNeedsDisplay()
                }
            }
            if ready < inputs.count {
                if CACurrentMediaTime() < deadline {
                    self.readUnpublishedInk(source, from: start + ready, inputs: Array(inputs.dropFirst(ready)),
                                            deadline: deadline, cover: cover)
                    return
                } else {
                    for input in inputs.dropFirst(ready) where input.guide != nil {
                        if self.commitGuide(input, source: nil) { host.mtkView.setNeedsDisplay() }
                    }
                    AppLogManager.shared.log(.warning, category: "CANVAS", "PencilKit unpublished paths=\(inputs.count - ready)")
                }
            }
            if let cover {
                self.synchronizeDrawing()
                cover.removeFromSuperview()
            }
        }
    }

    // Guide preview and PencilKit stroke can arrive in either order.
    // Resolve the page from the initial contact, before moving onto a guide
    // near the page edge. Use the displayed preview only if capture fails.
    @discardableResult
    private func commitGuide(_ input: Pending, source: PKStroke?) -> Bool {
        guard let host, input.guide != nil else { return false }
        let preview = input.guidePreview
        let contact = input.guideContact ?? source?.path.first.map {
            input.viewport.viewToCanvas($0.location.applying(source?.transform ?? .identity))
        }
        guard let contact else { return false }
        let sheet = host.layoutMode == .whiteboard ? nil : host.pageBoundsForPoint?(contact)
        if host.layoutMode != .whiteboard && host.pageBoundsForPoint != nil && sheet == nil {
            AppLogManager.shared.log(.warning, category: "CANVAS", "Guide contact outside page")
            return false
        }
        let clip = sheet.map { host.drawingClampBounds(forSheet: $0) }
        var template = input.template
        template.pageIndex = host.pageHeightProvider?(contact) ?? 0
        let hasPreviewPath = (preview?.path.count ?? 0) > 1
        func convert(_ candidate: PKStroke?) -> InkStroke? {
            guard let candidate, let first = candidate.path.first,
                  !candidate.renderBounds.isEmpty, !candidate.renderBounds.isInfinite,
                  candidate.path.contains(where: { $0.opacity > 0 && $0.size.width > 0 && $0.size.height > 0 }),
                  !hasPreviewPath || candidate.path.contains(where: { $0.location != first.location }) else { return nil }
            return PencilKitStrokeBridge.convert(candidate, viewport: input.viewport, template: template, clip: clip)
        }
        let captured = source.flatMap { convert(input.constrained($0, clip: clip)) }
        guard var ink = captured ?? convert(preview) else {
            AppLogManager.shared.log(.warning, category: "CANVAS",
                "Guide rejected tool=\(template.tool.rawValue) native=\(source?.path.count ?? 0) preview=\(preview?.path.count ?? 0)")
            return false
        }
        if ink.tool == .pencil { ink.nativeInk?.guidedPencil = true }
        host.commitWritingInk(ink)
        refreshDrawing = true
        let kind = input.rulerUnit == nil ? "compass" : "ruler"
        let mode = kind + (captured == nil ? " preview" : " captured")
        AppLogManager.shared.log(.info, category: "CANVAS",
            "Guide commit \(mode) tool=\(template.tool.rawValue) segments=\(ink.segments.count) page=\(template.pageIndex) indexed=\(host.spatialIndex?.stroke(for: ink.id) != nil)")
        return true
    }

    private func snapProfile(_ captured: ShapeObject.SnappedInk,
                             shape: HoldToSnapRecognizer.RecognizedShape,
                             tool: InkToolKind) -> ShapeObject.SnappedInk {
        guard case .arrow = shape, tool == .fountain || tool == .applePen || tool == .pen else {
            return captured
        }
        return captured.uniformArrowProfile()
    }

    private func commitMeasuredHold(_ input: Pending, native: PKStroke, ink: InkStroke,
                                  captured: ShapeObject.SnappedInk? = nil) -> Bool {
        let tool = input.template.tool
        guard input.held, tool == .pencil || tool == .pen || tool == .fountain || tool == .applePen,
              let host, host.practiceCommit == nil,
              let delegate = host.interactionDelegate else { return false }
        var candidate = input.heldCandidate ?? ink
        candidate.baseWidth = input.template.baseWidth
        guard let shape = HoldToSnapRecognizer.recognize(stroke: candidate),
              let profile = captured ?? PencilKitStrokeBridge.heldInkStyle(native,
                width: candidate.baseWidth, zoom: input.viewport.zoom) else { return false }
        AppLogManager.shared.log(.info, category: "SHAPE", "\(tool.rawValue) hold committed from published ink")
        host.snappedTool = tool
        host.snappedInk = snapProfile(profile, shape: shape, tool: tool)
        defer { host.snappedInk = nil; host.snappedTool = nil }
        if case .line(let start, let end) = shape {
            delegate.canvasDidCommitHoldSnappedLine(start: start, end: end, color: candidate.color,
                width: candidate.baseWidth, dashPattern: candidate.dashPattern, pageIndex: candidate.pageIndex)
        } else {
            delegate.canvasDidRequestHoldShapeSnap(for: candidate)
        }
        return true
    }

    private func commitAvailable() {
        guard let host, !active, !pending.isEmpty else { return }
        var committedShape = false
        let strokes = canvas.drawing.strokes
        while consumed < strokes.count && !pending.isEmpty {
            // An empty provisional path may gain points in the next callback.
            guard !strokes[consumed].path.isEmpty else { break }
            let index = consumed
            consumed += 1
            let input = pending.removeFirst()
            let response = input.response
            let summary = "Ink \(input.template.tool.rawValue) nativeSpeed=\(response.nativeSpeedWidth) pressureStep=\(response.nativePressureStep) smoothingStep=\(response.nativeSmoothingStep) live=false"
            if summary != lastResponseLog {
                lastResponseLog = summary
                AppLogManager.shared.log(.info, category: "CANVAS", summary)
            }
            if input.guide != nil {
                refreshDrawing = true
                commitGuide(input, source: strokes[index])
                continue
            }
            let native = strokes[index]
            guard let first = native.path.first else { refreshDrawing = true; continue }
            let start = input.viewport.viewToCanvas(first.location.applying(native.transform))
            var template = input.template
            template.pageIndex = host.pageHeightProvider?(start) ?? 0
            let sheet = host.layoutMode == .whiteboard ? nil : host.pageBoundsForPoint?(start)
            if host.layoutMode != .whiteboard && host.pageBoundsForPoint != nil && sheet == nil {
                refreshDrawing = true
                continue
            }
            let clip = sheet.map { host.drawingClampBounds(forSheet: $0) }
            guard var ink = PencilKitStrokeBridge.convert(native, viewport: input.viewport, template: template,
                                                          clip: clip) else {
                refreshDrawing = true
                continue
            }
            if commitMeasuredHold(input, native: native, ink: ink) {
                committedShape = true
                refreshDrawing = true
            } else if template.tool != .pencil, host.practiceCommit == nil, input.held,
                      StrokeTessellator.approximateArcLength(of: ink.segments) >= 30,
               let shape = HoldToSnapRecognizer.recognize(stroke: ink) {
                refreshDrawing = true
                ink.baseWidth = template.baseWidth
                committedShape = true
                host.snappedTool = template.tool
                host.snappedInk = input.snapStyle()
                defer { host.snappedInk = nil; host.snappedTool = nil }
                if case .line(let start, let end) = shape {
                    host.interactionDelegate?.canvasDidCommitHoldSnappedLine(start: start, end: end, color: ink.color,
                        width: ink.baseWidth, dashPattern: ink.dashPattern, pageIndex: ink.pageIndex)
                } else {
                    host.interactionDelegate?.canvasDidRequestHoldShapeSnap(for: ink)
                }
            } else {
                host.commitWritingInk(ink)
                if let renderer = host.renderer {
                    // Adopt the final color metadata written by the editor.
                    // Otherwise the first redraw can invalidate the live batch.
                    display.adopted(host.spatialIndex?.stroke(for: ink.id) ?? ink, renderer: renderer)
                    if let clip {
                        let bounds = native.renderBounds
                        if !clip.contains(input.viewport.viewToCanvas(CGPoint(x: bounds.minX, y: bounds.minY))) ||
                            !clip.contains(input.viewport.viewToCanvas(CGPoint(x: bounds.maxX, y: bounds.maxY))) {
                            display.invalidatePreview()
                            refreshDrawing = true
                        }
                    }
                }
            }
        }
        if pending.isEmpty && (committedShape || holdPatch != nil) && !active {
            // A late publication can arrive after the last viewport update.
            // Retire its original even when no synthetic patch was drawn.
            if refreshDrawing { synchronizeDrawing() }
            removeHoldPatch()
        }
        if pending.isEmpty && !guidePoints.isEmpty && !active {
            // Install the document projection before dropping the visible
            // guide. The regular adoption path assumes unmodified canvas ink.
            refreshDrawing = true
            synchronizeDrawing()
            clearGuide()
        }
        if pending.isEmpty && consumed > 0 {
            host.mtkView.setNeedsDisplay()
            if needsConfiguration { configure() }
        }
    }

    func finishErase(force: Bool = true) {
        guard eraseEnded, !active, let host else { return }
        let started = CACurrentMediaTime()
        // Publish the final raster and remove its cutout in one layer
        // transaction. Never expose the unmasked pre-erase bitmap.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        eraserFootprint.path = nil
        var removed: [UUID] = []
        var added: [InkStroke] = []
        if !cancelled, !originals.isEmpty, let index = host.spatialIndex {
            if eraseMode == .whole && lastEraseSample != nil {
                removed = eraseKeys.compactMap { key in
                    guard let original = originals[key], wholeHits.contains(original.id),
                          index.stroke(for: original.id) == original else { return nil }
                    return original.id
                }
                // Reset the hidden vector tool even on a miss. Its built-in
                // hit radius may disagree with the tilted cursor.
                refreshDrawing = true
            } else if eraseMode == .partial, let liveMask {
                // Test the swept footprint against each projected stroke, including
                // broad textured edges that a centerline test can miss.
                var sweep: CGPath?
                for key in eraseKeys {
                    // Shape-only sweeps need neither a path union nor a deep
                    // comparison of every archived stroke in the viewport.
                    guard let path = erasePaths[key], liveMask.intersectsInk(path.renderBounds),
                          let original = originals[key], index.stroke(for: original.id) == original else { continue }
                    if sweep == nil { sweep = liveMask.footprint() }
                    guard let footprint = sweep else { continue }
                    if let survivors = maskedSurvivors(original, footprint: footprint) {
                        if survivors.count == 1, survivors[0].id == original.id { continue }
                        added.append(contentsOf: survivors)
                    }
                    removed.append(original.id)
                }
            } else {
                collectErase(removed: &removed, added: &added)
                if removed.isEmpty && !force { return }
            }
        }
        eraseDeadline?.cancel()
        eraseDeadline = nil
        eraseEnded = false
        originals.removeAll()
        lastEraseSample = nil
        host.flushPendingEraseBatch()
        if cancelled {
            host.interactionDelegate?.canvasDidCancelEraseGesture()
        } else if !removed.isEmpty, let index = host.spatialIndex {
            for id in removed {
                index.remove(id: id)
                host.renderer?.invalidateCache(for: id)
            }
            for stroke in added { index.insert(stroke) }
            host.interactionDelegate?.canvasDidFlushStrokeEraseBatch(removedIDs: removed, addedStrokes: added)
        }
        let cutFinished = CACurrentMediaTime()
        host.interactionDelegate?.canvasDidEndEraseGesture()
        let shapesFinished = CACurrentMediaTime()
        if cancelled || !removed.isEmpty || refreshDrawing || eraseMode == .partial {
            refreshDrawing = true
            synchronizeDrawing()
        }
        // A mixed cut still needs its live gap until the matching shape
        // revision takes over. Input and the spatial index are already current.
        if preview.awaitingShapes, let liveMask {
            finishingShapeMask = liveMask
        } else {
            clearErasePreview()
        }
        if needsConfiguration { configure() }
        host.resumeEraserHover()
        let finished = CACurrentMediaTime()
        AppLogManager.shared.log(.info, category: "ERASE",
            "PencilKit transaction=\(gestureID) removed=\(removed.count) fragments=\(added.count) cancelled=\(cancelled) cutMs=\(Int((cutFinished - started) * 1000)) shapeMs=\(Int((shapesFinished - cutFinished) * 1000)) refreshMs=\(Int((finished - shapesFinished) * 1000)) processingMs=\(Int((finished - started) * 1000))")
    }

    // Restrict the visible region in the original PKStroke coordinate space and
    // split disconnected mask islands into independent InkStrokes. Each piece
    // keeps the complete spline, ink, transform and seed for exact texture and opacity.
    private func maskedSurvivors(_ original: InkStroke, footprint: CGPath) -> [InkStroke]? {
        guard let payload = original.nativeInk,
              let edit = NativeInkPlacement(payload, segments: original.segments),
              var path = display.archivedStroke(for: original) else { return [original] }
        let placement = CGAffineTransform(a: edit.a, b: edit.b, c: edit.c, d: edit.d, tx: edit.tx, ty: edit.ty)
        let transform = path.transform.concatenating(placement)
        let screen = transform.concatenating(eraseViewport.inkTransform)
        guard abs(screen.a * screen.d - screen.b * screen.c) > 0 else { return [original] }
        var inverse = screen.inverted()
        guard let sweep = footprint.copy(using: &inverse) else { return [original] }
        let local = path.renderBounds.applying(path.transform.inverted()).insetBy(dx: -1, dy: -1)
        let previous: CGPath
        if let existing = path.mask?.cgPath {
            previous = existing
        } else {
            // Initialize from a tight ribbon around the centerline so a short cut
            // through a loop or fallback shape separates into distinct pieces.
            let centerline = CanvasInkGeometry.inkPath(original)
            var toLocal = transform.inverted()
            let nib = path.path.reduce(CGFloat.zero) { max($0, $1.size.width, $1.size.height) }
            let scaleFactor = max(hypot(toLocal.a, toLocal.b), hypot(toLocal.c, toLocal.d))
            let pad: CGFloat = original.tool == .pencil ? 3.5 : 2.0
            let factor: CGFloat = original.tool == .pencil ? 0.65 : 0.55
            let docReach = max(CGFloat(original.baseWidth), nib * max(hypot(transform.a, transform.b), hypot(transform.c, transform.d))) * factor + pad
            let localWidth = max(1.0, 2.0 * docReach * scaleFactor)
            if scaleFactor.isFinite, localWidth.isFinite,
               let strokeLocal = centerline.copy(using: &toLocal), !strokeLocal.isEmpty {
                previous = strokeLocal.copy(strokingWithWidth: localWidth, lineCap: .round, lineJoin: .round, miterLimit: 1)
            } else {
                previous = CGPath(rect: local, transform: nil)
            }
        }
        guard !previous.intersection(sweep).isEmpty else { return [original] }
        let mask = previous.subtracting(sweep)
        guard !mask.isEmpty else { return nil }
        let pieces = CanvasInkGeometry.splitMaskedStroke(original, stroke: path, transform: transform, mask: mask)
        return pieces.isEmpty ? nil : pieces
    }

    private func collectErase(removed: inout [UUID], added: inout [InkStroke]) {
        guard let index = host?.spatialIndex else { return }
        let drawing = canvas.drawing.strokes
        // A late publication can contain entire deleted paths. Never match
        // them by proximity to new ink. Fall back to the recorded sweep
        // against the current originals when projection identities disagree.
        if drawing.contains(where: { display.isPastProjection($0.path.creationDate, firstCurrent: eraseKeys.first) }) {
            AppLogManager.shared.log(.warning, category: "ERASE", "Ignoring stale PencilKit projection")
            refreshDrawing = true
            return
        }
        var matches = NativeEraseMatches()
        for (offset, piece) in drawing.enumerated() {
            // A fully masked path can remain in the drawing with no visible
            // bounds. It must not bring the original curve back on rebuild.
            guard !piece.renderBounds.isEmpty else { continue }
            let date = piece.path.creationDate
            if erasePaths[date] != nil {
                matches.record(offset, candidates: [date])
                continue
            }
            // PencilKit can split a bitmap-erased path, changing its date,
            // point count and endpoints. Match in the installed viewport.
            let sameBrush = eraseKeys.filter { erasePaths[$0]?.ink.inkType == piece.ink.inkType }
            let candidates = sameBrush.filter { key in
                guard let before = erasePaths[key] else { return false }
                return before.renderBounds.insetBy(dx: -2, dy: -2).intersects(piece.renderBounds)
            }
            if candidates.isEmpty {
                // Without spatial evidence, do not delete a potential parent
                // or assign this piece to an unrelated page.
                let sameSeed = sameBrush.filter { erasePaths[$0]?.randomSeed == piece.randomSeed }
                matches.record(offset, candidates: [], uncertainParents: sameSeed.isEmpty ? sameBrush : sameSeed)
                continue
            }
            let seeded = candidates.filter { erasePaths[$0]?.randomSeed == piece.randomSeed }
            let possible = seeded.isEmpty ? candidates : seeded
            let exact = possible.filter { key in
                guard let before = erasePaths[key] else { return false }
                return before.transform == piece.transform && before.path.count == piece.path.count &&
                    before.path.first?.location == piece.path.first?.location &&
                    before.path.last?.location == piece.path.last?.location
            }
            matches.record(offset, candidates: exact.isEmpty ? possible : exact)
        }
        if matches.unmatched > 0 {
            AppLogManager.shared.log(.warning, category: "ERASE",
                "Unmatched native pieces=\(matches.unmatched) protected=\(matches.protected.count) originals=\(originals.count)")
        }
        for date in eraseKeys where !matches.protected.contains(date) {
            guard let original = originals[date], index.stroke(for: original.id) == original else { continue }
            if let offsets = matches.survivors[date] {
                guard eraseMode == .partial else { continue }
                let pieces = offsets.map { drawing[$0] }
                if pieces.count == 1, originalMasks[date] == pieces[0].mask?.cgPath,
                   let before = erasePaths[date], before.path.count == pieces[0].path.count,
                   before.renderBounds == pieces[0].renderBounds,
                   before.maskedPathRanges == pieces[0].maskedPathRanges,
                   before.path.first?.location == pieces[0].path.first?.location,
                   before.path.last?.location == pieces[0].path.last?.location { continue }
                var replacements: [InkStroke] = []
                for piece in pieces {
                    if let fragment = PencilKitStrokeBridge.convert(piece, viewport: eraseViewport, template: original) {
                        if let payload = fragment.nativeInk,
                           let saved = (try? PKDrawing(data: payload.data))?.strokes.first,
                           let mask = saved.mask?.cgPath {
                            let split = CanvasInkGeometry.splitMaskedStroke(fragment, stroke: saved, transform: saved.transform, mask: mask)
                            if !split.isEmpty {
                                replacements.append(contentsOf: split)
                                continue
                            }
                        }
                        replacements.append(fragment)
                    }
                }
                // A shallow bite can leave visible ink without a surviving centerline.
                guard !replacements.isEmpty else { continue }
                added.append(contentsOf: replacements)
            }
            removed.append(original.id)
        }
    }
}
