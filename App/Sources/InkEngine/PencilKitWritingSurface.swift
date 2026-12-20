import UIKit
import UIKit.UIGestureRecognizerSubclass
import MetalKit
import PencilKit
import DocumentModel
import InkEngineMath

private final class PaneInkCanvas: PKCanvasView {
    // Hover belongs to the parent while tilt supplies the variable cursor.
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
private final class ObjectEraseObserver: UIGestureRecognizer {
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

    func extend(to point: CGPoint, radius: CGFloat) {
        let start = previous ?? point
        previous = point
        let box = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                         width: abs(start.x - point.x), height: abs(start.y - point.y))
            .insetBy(dx: -radius - 1, dy: -radius - 1)
        cuts.append((start, point, radius, box))
        setNeedsDisplay(box)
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

/// The document layer owns saved ink. The input canvas owns new strokes
/// at one viewport, or editable targets while the eraser is selected.
@MainActor
final class PencilKitWritingSurface: NSObject, PKCanvasViewDelegate {
    private weak var host: InkCanvasView?
    private let clipView = UIView()
    private let preview = PencilKitMotionPreview(frame: .zero)
    private var canvas = PaneInkCanvas(frame: .zero)
    private let display = PencilKitDisplay()
    private var refreshDrawing = true
    private var originalMasks: [Date: CGPath] = [:]
    private var erasePaths: [Date: PKStroke] = [:]
    private var eraseKeys: [Date] = []
    private var reconciledIdleErase = false
    private var hasGeometryInk = false
    private var lastErasePoint: Vec2?
    private var eraseSamples: [(point: Vec2, radius: Double)] = []
    private var eraseSampleRadius = 0.0
    private let eraserFootprint = CAShapeLayer()
    private var liveMask: LiveEraseMask?
    private var needsExtendedCut = false
    private var nativeRadius = 0.0
    private var eraseDeadline: DispatchWorkItem?
    private let objectObserver = ObjectEraseObserver(target: nil, action: nil)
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
    }
    private var pending: [Pending] = []
    private var consumed = 0
    private var lastResponseLog: String?
    private var lastNativeLog: String?
    private var nibSamples: [InkToolKind: PencilKitStrokeBridge.GuideNib] = [:]

    func guideNib(for stroke: InkStroke) -> PencilKitStrokeBridge.GuideNib? {
        guard let sample = nibSamples[stroke.tool], sample.nominal == stroke.baseWidth,
              sample.zoom == host?.renderer?.viewport.zoom else { return nil }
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

    init(host: InkCanvasView) {
        self.host = host
        super.init()
        clipView.clipsToBounds = true
        clipView.frame = host.bounds
        clipView.addSubview(preview)
        setupInput()
        clipView.addSubview(canvas)
        eraserFootprint.fillColor = UIColor.systemGray.withAlphaComponent(0.10).cgColor
        eraserFootprint.strokeColor = UIColor.systemGray.cgColor
        eraserFootprint.zPosition = 2
        clipView.layer.addSublayer(eraserFootprint)
        host.insertSubview(clipView, aboveSubview: host.mtkView)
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
            guard let self, self.active else { return }
            if touch.phase != .moved {
                if self.erasing {
                    self.eraseOtherObjects(at: touch.preciseLocation(in: self.canvas), altitude: Double(touch.altitudeAngle))
                }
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
            self?.finishIfUnreported(cancelled: cancelled, pencilEnded: true)
        }
        canvas.addGestureRecognizer(objectObserver)
        canvas.delegate = self
    }

    func detach(finishing: Bool) {
        cancelHold()
        if finishing { flush() }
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
        let selection: Set<UUID> = host.activeTool == .lasso ? (host.renderer?.selectedStrokeIDs ?? []) : []
        let selectionChanged = selection != lastSelection
        let dragEnded = lastTranslation != .zero && host.renderer?.selectedStrokeTranslation == Vec2.zero
        display.separateLasso = !selection.isEmpty
        lastSelection = selection
        if selectionChanged || dragEnded || changed { bufferedArea = .null }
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
    private var bufferedArea = CGRect.null
    private var presentation: NativeInkPresentation = .document
    private var inputViewport: CanvasViewportTransform?
    private var retiredCanvas = false
    // Keep the projected drawing visible while the editable tiles render.
    // Never snapshot a Metal layer or put a zero-sized mask over live input.
    private var renderToken: UInt = 0
    private var revealing = false
    private var armedRender: UInt?
    private var retiringMask: LiveEraseMask?

    private func revealInput() {
        guard revealing else { return }
        renderToken &+= 1
        revealing = false
        armedRender = nil
        UIView.performWithoutAnimation {
            if let retiringMask, canvas.mask === retiringMask { canvas.mask = nil }
            retiringMask = nil
            canvas.alpha = retiredCanvas ? 0 : 1
            preview.isHidden = !presentation.usesDocumentLayer
        }
    }

    private func stageProjection(_ drawing: PKDrawing) {
        revealInput()
        // The mask is the last frame of a partial erase. Keep it over the
        // old tiles until their replacements are ready, including clear-all.
        let finishingCut = liveMask != nil
        guard finishingCut || !drawing.strokes.isEmpty else { return }
        renderToken &+= 1
        let token = renderToken
        revealing = true
        if finishingCut {
            retiringMask = liveMask
            liveMask = nil
        } else {
            // The projected drawing already uses screen coordinates.
            preview.install(base: drawing, selection: nil)
            preview.update(viewport: CanvasViewportTransform(), translation: .zero, navigating: false)
            preview.isHidden = false
            // UIKit excludes fully transparent views from hit testing.
            canvas.alpha = 0.02
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.renderToken == token else { return }
            self.armedRender = token
        }
        // An erasure mask hides only pixels that are already gone. Give
        // slower tile redraws more time without delaying the next gesture.
        let timeout = finishingCut ? 0.6 : 0.12
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            guard let self, self.renderToken == token else { return }
            self.revealInput()
        }
    }

    func canvasViewDidFinishRendering(_ canvasView: PKCanvasView) {
        guard canvasView === canvas, !retiredCanvas, armedRender == renderToken else { return }
        let token = renderToken
        DispatchQueue.main.async { [weak self] in
            guard let self, self.renderToken == token else { return }
            self.revealInput()
        }
    }

    private func retireInput(preservingUnpublished: Bool = false) {
        guard !retiredCanvas else { return }
        revealInput()
        clearErasePreview()
        retiredCanvas = true
        gestureID &+= 1
        canvas.isUserInteractionEnabled = false
        canvas.alpha = 0
        // The projected canvas may still publish an old bitmap edit.
        // Detach its delegate before enabling the next writing surface.
        // A clear on a reused canvas can leave its old screen-space tiles
        // visible after an undo or viewport change. Retire the actual view.
        if preservingUnpublished || presentation == .erasing || consumed > 0 || !canvas.drawing.strokes.isEmpty {
            canvas.delegate = nil
            canvas.drawingGestureRecognizer.removeTarget(self, action: #selector(trackMotion(_:)))
            canvas.removeGestureRecognizer(objectObserver)
            canvas.removeFromSuperview()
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
        if !revealing { canvas.alpha = 1 }
        canvas.frame = clipView.bounds
        canvas.contentSize = clipView.bounds.size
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
            revealInput()
            if eraseEnded { finishErase() }
            if !pending.isEmpty { flush() }
            let hasInk = !retiredCanvas && (consumed > 0 || !canvas.drawing.strokes.isEmpty)
            let rebuild = next.needsInkRefresh(from: presentation, viewportChanged: moved, hasLiveInk: hasInk)
            if next == .document || rebuild { retireInput() }
            if rebuild {
                bufferedArea = .null
                refreshDrawing = true
            }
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
            preview.isHidden = !next.usesDocumentLayer && !revealing
            clipView.isUserInteractionEnabled = inputEnabled && next != .document
        }
        if presentation.usesDocumentLayer {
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
                       navigating: host.isActivelyNavigating)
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
    }

    private func synchronizeDrawing() {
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
        let reuse = (navigating || translating) && bufferedArea.contains(visible)
        if !active && !eraseEnded && pending.isEmpty && (refreshDrawing || !reuse) {
            var source = strokes
            if usesDocumentLayer, let index = host.spatialIndex {
                if bufferedArea.isNull || !bufferedArea.contains(visible) || !navigating && !display.separateLasso {
                    bufferedArea = visible.insetBy(dx: -visible.width / 4, dy: -visible.height / 4)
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
                                                      erasing: presentation == .erasing) {
                originals.removeAll()
                if usesDocumentLayer {
                    preview.install(base: drawing.base, selection: drawing.selection)
                    // An undo, recolor, marker reorder or clipped stroke can
                    // fold the current pen batch into the document image.
                    if !retiredCanvas && (consumed > 0 || !canvas.drawing.strokes.isEmpty) {
                        retireInput()
                        if presentation == .writing { prepareInput() }
                    }
                } else if let base = drawing.base {
                    if !active { stageProjection(base) }
                    recordErasePaths(base)
                    replaceDrawing(base)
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
        eraseViewport = display.drawingViewport
        let ids = display.orderedIDs
        guard let index = host?.spatialIndex else { return }
        for (id, key) in zip(ids, eraseKeys) {
            // A stale entry must not disable erasing every other visible stroke.
            originals[key] = index.stroke(for: id)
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
        guard configuration != appliedTool else { return }
        let previousResponse = appliedTool?.response
        eraserFootprint.path = nil
        appliedTool = configuration
        canvas.parentHandlesHover = host.activeTool == .eraser && host.eraserMode == .partial && host.eraserTiltToSize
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
        } else if let kind = InkToolKind(rawValue: host.activeTool.rawValue) {
            style = kind
            let type = PencilKitStrokeBridge.inkType(kind)
            let width = CGFloat(host.activeBaseWidth) * zoom
            let limits = type.validWidthRange
            canvas.tool = PKInkingTool(type, color: PencilKitStrokeBridge.color(host.activeColor),
                                       width: min(limits.upperBound, max(limits.lowerBound, width)))
            // Equal public tools can leave the prior inner ink installed. Explicitly
            // restore it on reset or when switching to the custom point sampler.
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

    private func cancelHold() {
        holdTimer?.cancel()
        holdTimer = nil
        holdPoints.removeAll(keepingCapacity: true)
    }

    private func sampleHold(_ point: CGPoint) {
        guard active, !erasing, !cancelled, let input = pending.last,
              let host, host.practiceCommit == nil else { return }
        let position = input.viewport.viewToCanvas(point)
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

    // Native input may publish its control points only on lift. Sample a
    // few cross sections after recognition, never on every movement.
    private func liveMark(in viewport: CanvasViewportTransform, index: Double) -> (width: Double, opacity: Double)? {
        guard holdPoints.count >= 4, viewport.zoom > 0 else { return nil }
        let i = min(holdPoints.count - 2, max(1, Int(index.rounded())))
        let center = viewport.canvasToView(holdPoints[i])
        let tangent = holdPoints[i+1] - holdPoints[i-1]
        guard tangent.length > 0, canvas.bounds.contains(center) else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.opaque = false
        format.scale = 2
        let size = CGSize(width: 8, height: 96)
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            let c = context.cgContext
            c.translateBy(x: size.width / 2, y: size.height / 2)
            c.rotate(by: -CGFloat(atan2(tangent.y, tangent.x)))
            c.translateBy(x: -center.x, y: -center.y)
            canvas.drawHierarchy(in: canvas.bounds, afterScreenUpdates: false)
        }
        guard let cg = image.cgImage,
              let rgba = CGContext(data: nil, width: cg.width, height: cg.height,
                                   bitsPerComponent: 8, bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = rgba.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        rgba.draw(cg, in: CGRect(x: 0, y: 0, width: CGFloat(cg.width), height: CGFloat(cg.height)))
        var rows = [Int]()
        for y in 0..<cg.height {
            var sum = 0
            for x in 0..<cg.width { sum += Int(bytes[y * rgba.bytesPerRow + 4 * x + 3]) }
            rows.append(sum)
        }
        let middle = rows.count / 2
        let centerRows = (middle - 6)...(middle + 6)
        let peak = rows[centerRows].max() ?? 0
        guard peak > cg.width * 2 else { return nil }
        let threshold = max(1, peak / 6)
        guard let seed = centerRows.filter({ rows[$0] >= threshold })
            .min(by: { abs($0 - middle) < abs($1 - middle) }) else { return nil }
        var low = seed, high = seed
        while low > 0 && rows[low-1] >= threshold { low -= 1 }
        while high+1 < rows.count && rows[high+1] >= threshold { high += 1 }
        guard low > 0, high+1 < rows.count else { return nil }
        // A pencil's translucent fringe contributes partial coverage.
        // Counting every faint edge pixel at full width thickens the snap.
        let coverage = rows[low...high].reduce(0) { $0 + min(peak, $1) }
        let diameter = Double(coverage) / Double(peak) / Double(format.scale * viewport.zoom)
        return (diameter, Double(peak) / Double(cg.width * 255))
    }

    private func snappedProfile(_ stroke: PKStroke, viewport: CanvasViewportTransform)
        -> (width: Double, ink: ShapeObject.SnappedInk)? {
        guard !stroke.path.isEmpty, viewport.zoom > 0 else { return nil }
        // The shape renderer interpolates by distance. Measure the source
        // spline in that same domain rather than by touch sample count.
        let last = CGFloat(stroke.path.count - 1)
        let steps = max(1, min(512, stroke.path.count * 2))
        let step = last / CGFloat(steps)
        let distance = StrokeDistanceMap((0...steps).map { i -> Vec2 in
            let point = stroke.path.interpolatedPoint(at: min(last, CGFloat(i) * step))
            return Vec2(Double(point.location.x), Double(point.location.y))
        })
        func atDistance(_ fraction: Double) -> PKStrokePoint {
            let t = CGFloat(distance.index(at: fraction)) * step
            return stroke.path.interpolatedPoint(at: min(last, t))
        }
        let pathScale = hypot(stroke.transform.a, stroke.transform.b) / viewport.zoom
        let widths = (1...5).compactMap { i -> Double? in
            let diameter = atDistance(Double(i) / 6).size.width * pathScale
            return diameter.isFinite && diameter > 0 ? Double(diameter) : nil
        }.sorted()
        guard !widths.isEmpty else { return nil }
        let width = widths[widths.count / 2]
        let middle = atDistance(0.5)
        var result = ShapeObject.SnappedInk(force: Double(middle.force), altitude: Double(middle.altitude),
                                             azimuth: Double(middle.azimuth))
        let scale = Double(pathScale) / max(0.01, width)
        result.seed = stroke.randomSeed
        result.profile = (0...24).map { i in
            let p = atDistance(Double(i) / 24)
            return ShapeObject.SnappedInk.Nib(width: max(0.01, Double(p.size.width) * scale),
                height: max(0.01, Double(p.size.height) * scale), opacity: Double(p.opacity),
                force: Double(p.force), altitude: Double(p.altitude), azimuth: Double(p.azimuth),
                secondaryScale: Double(p.secondaryScale))
        }
        return (width, result)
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
        var source = "tool"
        let paths = canvas.drawing.strokes
        if paths.count == consumed + pending.count, let path = paths.last,
           let profile = snappedProfile(path, viewport: input.viewport) {
            ink.baseWidth = profile.width
            host.snappedInk = profile.ink
            source = "profile"
        } else if let touch = objectObserver.pencil {
            var sampled = ShapeObject.SnappedInk(force: Double(touch.force),
                altitude: Double(touch.altitudeAngle), azimuth: Double(touch.azimuthAngle(in: canvas)))
            let distance = StrokeDistanceMap(holdPoints)
            let marks = [0.06, 0.28, 0.5, 0.72, 0.94].compactMap {
                liveMark(in: input.viewport, index: distance.index(at: $0))
            }
            if !marks.isEmpty {
                let widths = marks.map { $0.width }.sorted()
                let width = widths[widths.count / 2]
                ink.baseWidth = width
                let peak = marks.map { $0.opacity }.max() ?? 1
                if ink.tool == .pencil { ink.color.a = min(ink.color.a, peak) }
                let force = sampled.force, altitude = sampled.altitude, azimuth = sampled.azimuth
                let nib = guideNib(for: template)
                let aspect = nib.map { Double($0.size.height / $0.size.width) } ?? 1
                sampled.profile = marks.map { mark in
                    let ratio = min(3, max(0.1, mark.width / width))
                    return ShapeObject.SnappedInk.Nib(width: ratio, height: ratio * aspect, opacity: mark.opacity / peak,
                        force: force, altitude: altitude, azimuth: azimuth,
                        secondaryScale: Double(nib?.secondary ?? 1))
                }
                source = "live"
            }
            host.snappedInk = sampled
        }
        AppLogManager.shared.log(.info, category: "CANVAS",
            "Hold \(ink.tool.rawValue) widthSource=\(source) tool=\(template.baseWidth) snap=\(ink.baseWidth)")

        // Consume the freehand transaction before cancelling its recognizer.
        // Neither cancellation nor a delayed tool-up can insert a second stroke.
        defer { host.snappedInk = nil }
        active = false
        gestureID &+= 1
        cancelHold()
        _ = pending.popLast()
        if !pending.isEmpty { commitAvailable() }
        gesture.isEnabled = false
        retireInput()
        refreshDrawing = true
        prepareInput()
        synchronizeDrawing()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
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

    func recoverEndedGesture() {
        guard inputEnabled, active, !retiredCanvas else { return }
        let gesture = canvas.drawingGestureRecognizer
        if let touch = objectObserver.pencil {
            guard touch.window == nil || touch.phase == .ended || touch.phase == .cancelled else { return }
            cancelled = cancelled || touch.phase == .cancelled
        } else if gesture.numberOfTouches > 0 && (gesture.state == .began || gesture.state == .changed) {
            return
        }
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
        revealInput()
        commitAvailable()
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
            eraseSamples.removeAll(keepingCapacity: true)
            needsExtendedCut = false
            // Capture the installed tool and original viewport. On a double
            // tap the host may already have switched to the next tool.
            let zoom = Double(eraseViewport.zoom)
            eraseSampleRadius = host.tiltAdjustedEraserRadius(baseRadius: host.eraserRadius, altitude: .pi / 2) / zoom
            nativeRadius = eraseSampleRadius
            if let tool = canvas.tool as? PKEraserTool, eraseMode == .partial {
                nativeRadius = Double(tool.width) / (2 * zoom)
            }
            if let touch = objectObserver.pencil {
                eraseOtherObjects(at: touch.preciseLocation(in: canvas), altitude: Double(touch.altitudeAngle))
            } else if canvas.drawingGestureRecognizer.numberOfTouches > 0 {
                eraseOtherObjects(at: canvas.drawingGestureRecognizer.location(in: canvas))
            }
        } else {
            let ink = InkStroke(tool: style, color: host.activeColor, baseWidth: host.activeBaseWidth,
                                nibAngle: host.activeNibAngle, audioOffsetSeconds: host.activeAudioOffsetProvider?(),
                                segments: [])
            pending.append(Pending(viewport: renderer.viewport, template: ink, response: host.brushResponse))
            if let start = objectObserver.start { sampleHold(start) }
            else if canvas.drawingGestureRecognizer.numberOfTouches > 0 {
                sampleHold(canvas.drawingGestureRecognizer.location(in: canvas))
            }
        }
    }

    private func clearErasePreview() {
        if let liveMask, canvas.mask === liveMask { canvas.mask = nil }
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
        eraserFootprint.path = CGPath(ellipseIn: CGRect(x: point.x - radius, y: point.y - radius,
                                                       width: 2 * radius, height: 2 * radius), transform: nil)
        CATransaction.commit()
    }

    func updateEraserHover(at point: CGPoint?, altitude: CGFloat) {
        guard !active else { return }
        guard let point, let host, inputEnabled, erasing, eraseMode == .partial,
              presentation == .erasing, !retiredCanvas, host.settings.applePencilHoverEnabled else {
            eraserFootprint.path = nil
            return
        }
        let radius = host.tiltAdjustedEraserRadius(baseRadius: host.eraserRadius, altitude: Double(altitude))
        guard canvas.parentHandlesHover else {
            eraserFootprint.path = nil
            return
        }
        showFootprint(at: clipView.convert(point, from: host), radius: CGFloat(radius))
    }

    private func eraseOtherObjects(at point: CGPoint, altitude: Double = .pi / 2) {
        guard let host else { return }
        let p = eraseViewport.viewToCanvas(point)
        let radius = eraseMode == .partial
            ? host.tiltAdjustedEraserRadius(baseRadius: host.eraserRadius, altitude: altitude) / Double(eraseViewport.zoom)
            : eraseSampleRadius
        if radius > nativeRadius + 0.001 { needsExtendedCut = true }
        if eraseMode == .partial && canvas.parentHandlesHover {
            showFootprint(at: point, radius: CGFloat(radius) * eraseViewport.zoom)
        }
        if !originals.isEmpty && eraseSampleRadius > 0 {
            let spacing = min(radius * 0.35, 10 / Double(eraseViewport.zoom))
            if eraseSamples.last.map({ $0.point.distance(to: p) >= spacing || abs($0.radius - radius) > spacing }) ?? true {
                if eraseMode == .partial {
                    if liveMask == nil {
                        let mask = LiveEraseMask(frame: canvas.bounds)
                        mask.isOpaque = false
                        mask.backgroundColor = .clear
                        mask.contentScaleFactor = 1
                        mask.isUserInteractionEnabled = false
                        mask.setNeedsDisplay()
                        canvas.mask = mask
                        liveMask = mask
                    }
                    liveMask?.extend(to: point, radius: CGFloat(radius) * eraseViewport.zoom)
                }
                eraseSamples.append((p, radius))
            }
        }
        guard hasGeometryInk || host.hasErasableShapesOrTapes else { return }
        if let lastErasePoint, lastErasePoint.distance(to: p) < 2 { return }
        // Only shapes, tape and Veritas guide/pattern geometry need a second pass.
        host.performErase(from: lastErasePoint ?? p, to: p, altitude: altitude, excluding: display.ids,
                          capturedRadius: radius)
        lastErasePoint = p
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard canvasView === canvas, !retiredCanvas, !applying else { return }
        if erasing {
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
        if !active { commitAvailable() }
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        guard canvasView === canvas, !retiredCanvas, active else { return }
        cancelHold()
        active = false
        if erasing {
            eraserFootprint.path = nil
            eraseEnded = true
            // Bitmap erasures can be published hundreds of milliseconds after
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
            if cancelled && canvas.drawing.strokes.count < consumed + pending.count {
                _ = pending.popLast()
            } else if !pending.isEmpty {
                pending[pending.count - 1].held = CACurrentMediaTime() - lastMotion >= holdDelay
            }
            // PencilKit can deliver the last pressure update after tool-up.
            DispatchQueue.main.async { [weak self, weak canvasView] in
                guard let self, self.canvas === canvasView else { return }
                self.commitAvailable()
                self.viewportDidChange()
            }
            if needsConfiguration { configure() }
        }
    }

    func flush() {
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
    private func retainUnpublishedInk() {
        let source = canvas
        let firstIndex = consumed
        let waiting = pending
        pending.removeAll()
        retireInput(preservingUnpublished: true)
        refreshDrawing = true
        if presentation != .document { prepareInput() }
        let deadline = CACurrentMediaTime() + 0.6
        readUnpublishedInk(source, from: firstIndex, inputs: waiting, deadline: deadline)
    }

    private func readUnpublishedInk(_ source: PKCanvasView, from start: Int, inputs: [Pending],
                                    deadline: CFTimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self, let host = self.host, self.canvas !== source else { return }
            let paths = source.drawing.strokes
            var ready = 0
            while ready < inputs.count, start + ready < paths.count, !paths[start + ready].path.isEmpty {
                ready += 1
            }
            for i in 0..<ready {
                let input = inputs[i]
                let native = paths[start + i]
                guard let first = native.path.first else { continue }
                let point = input.viewport.viewToCanvas(first.location.applying(native.transform))
                var template = input.template
                template.pageIndex = host.pageHeightProvider?(point) ?? 0
                let sheet = host.layoutMode == .whiteboard ? nil : host.pageBoundsForPoint?(point)
                if host.layoutMode != .whiteboard && host.pageBoundsForPoint != nil && sheet == nil { continue }
                let clip = sheet.map { host.drawingClampBounds(forSheet: $0) }
                if let ink = PencilKitStrokeBridge.convert(native, viewport: input.viewport, template: template, clip: clip) {
                    host.commitWritingInk(ink)
                    self.refreshDrawing = true
                    host.mtkView.setNeedsDisplay()
                }
            }
            if ready < inputs.count {
                if CACurrentMediaTime() < deadline {
                    self.readUnpublishedInk(source, from: start + ready, inputs: Array(inputs.dropFirst(ready)), deadline: deadline)
                } else {
                    AppLogManager.shared.log(.warning, category: "CANVAS", "PencilKit unpublished paths=\(inputs.count - ready)")
                }
            }
        }
    }

    private func commitAvailable() {
        guard let host, !active, !pending.isEmpty else { return }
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
            let native = strokes[index]
            // A tool's nominal size is not its PKStrokePoint diameter. Use a
            // real middle-of-stroke sample for constrained paths at this zoom.
            if native.path.count >= 8, input.viewport.zoom > 0 {
                let stride = CGFloat(native.path.count - 1) / 10
                let points: [PKStrokePoint] = (1...9).map { i in
                    native.path.interpolatedPoint(at: stride * CGFloat(i))
                }.sorted { $0.size.width < $1.size.width }
                let point = points[4]
                let scale = hypot(native.transform.a, native.transform.b) / input.viewport.zoom
                if point.size.width > 0, point.size.height > 0, point.opacity > 0 {
                    nibSamples[input.template.tool] = PencilKitStrokeBridge.GuideNib(
                        nominal: input.template.baseWidth, zoom: input.viewport.zoom,
                        size: CGSize(width: point.size.width * scale, height: point.size.height * scale),
                        opacity: point.opacity, secondary: point.secondaryScale)
                }
            }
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
            if host.practiceCommit == nil, input.held, StrokeTessellator.approximateArcLength(of: ink.segments) >= 30,
               let shape = HoldToSnapRecognizer.recognize(stroke: ink) {
                refreshDrawing = true
                let profile = snappedProfile(native, viewport: input.viewport)
                ink.baseWidth = profile?.width ?? ink.baseWidth
                AppLogManager.shared.log(.info, category: "CANVAS",
                    "Hold \(ink.tool.rawValue) on lift tool=\(template.baseWidth) snap=\(ink.baseWidth)")
                host.snappedInk = profile?.ink
                defer { host.snappedInk = nil }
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
                            refreshDrawing = true
                        }
                    }
                }
            }
        }
        if pending.isEmpty && consumed > 0 {
            host.mtkView.setNeedsDisplay()
            if needsConfiguration { configure() }
        }
    }

    func finishErase(force: Bool = true) {
        guard eraseEnded, !active, let host else { return }
        let started = CACurrentMediaTime()
        eraserFootprint.path = nil
        var removed: [UUID] = []
        var added: [InkStroke] = []
        var recovered = false
        if !cancelled, !originals.isEmpty, let index = host.spatialIndex {
            collectErase(removed: &removed, added: &added)
            if removed.isEmpty || needsExtendedCut {
                // Keep the mask visible until PencilKit publishes, or the
                // existing deadline/navigation path commits the sampled cut.
                guard force || !removed.isEmpty else { return }
                // Navigation, history and tool changes cannot wait for a
                // callback on a retired canvas. For tilt, extend only the
                // surviving paths, never restore a native deletion.
                let gone = Set(removed)
                let live = eraseKeys.compactMap { originals[$0] }.filter {
                    !gone.contains($0.id) && index.stroke(for: $0.id) == $0
                }
                if !eraseSamples.isEmpty {
                    let candidates = live + added
                    // Only request hit IDs. Partial survivors are masked below,
                    // so avoid recursively splitting and discarding the cubics.
                    let edit = SpatialStrokeIndex.replayErase(originals: candidates, samples: eraseSamples,
                                                              whole: true)
                    let cut = Set(edit.removedStrokeIDs)
                    removed += live.map(\.id).filter { cut.contains($0) }
                    added.removeAll { cut.contains($0.id) }
                    if eraseMode == .partial {
                        // Geometry establishes hits only. Do not turn a broad
                        // nib into an all-or-nothing centerline deletion.
                        for stroke in (candidates) where cut.contains(stroke.id) {
                            if let survivor = maskedSurvivor(stroke) { added.append(survivor) }
                        }
                    }
                    recovered = !cut.isEmpty
                }
            }
        }
        eraseDeadline?.cancel()
        eraseDeadline = nil
        eraseEnded = false
        originals.removeAll()
        eraseSamples.removeAll(keepingCapacity: true)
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
        AppLogManager.shared.log(.info, category: "ERASE",
            "PencilKit transaction=\(gestureID) removed=\(removed.count) fragments=\(added.count) recovered=\(recovered) cancelled=\(cancelled) processingMs=\(Int((CACurrentMediaTime() - started) * 1000))")
        host.interactionDelegate?.canvasDidEndEraseGesture()
        if cancelled { clearErasePreview() }
        if cancelled || !removed.isEmpty || refreshDrawing {
            refreshDrawing = true
            synchronizeDrawing()
        }
        clearErasePreview()
        if needsConfiguration { configure() }
    }

    // Restrict the visible region in the original PKStroke coordinate space.
    // Keep the complete spline and seed, including prior cuts, for later edits.
    private func maskedSurvivor(_ original: InkStroke) -> InkStroke? {
        guard let payload = original.nativeInk,
              let edit = NativeInkPlacement(payload, segments: original.segments),
              var path = (try? PKDrawing(data: payload.data))?.strokes.first else { return original }
        let placement = CGAffineTransform(a: edit.a, b: edit.b, c: edit.c, d: edit.d, tx: edit.tx, ty: edit.ty)
        let transform = path.transform.concatenating(placement)
        let scale = hypot(transform.a, transform.b)
        guard scale > 0 else { return original }
        let inverse = transform.inverted()
        let local = path.renderBounds.applying(path.transform.inverted()).insetBy(dx: -1, dy: -1)
        var mask = path.mask?.cgPath ?? CGPath(rect: local, transform: nil)
        var last: CGPoint?
        let sweep = CGMutablePath()
        for sample in eraseSamples {
            let p = CGPoint(x: sample.point.x, y: sample.point.y).applying(inverse)
            let radius = CGFloat(sample.radius) / scale
            let start = last ?? p
            last = p
            let rect = CGRect(origin: p, size: .zero).union(CGRect(origin: start, size: .zero))
                .insetBy(dx: -radius, dy: -radius)
            guard rect.intersects(local) else { continue }
            if start == p {
                sweep.addEllipse(in: rect)
            } else {
                let line = CGMutablePath()
                line.move(to: start)
                line.addLine(to: p)
                sweep.addPath(line.copy(strokingWithWidth: radius * 2, lineCap: .round,
                                        lineJoin: .round, miterLimit: 1))
            }
        }
        guard !sweep.isEmpty else { return original }
        mask = mask.subtracting(sweep)
        guard !mask.isEmpty else { return nil }
        // The replacement payload's landmarks describe today's geometry.
        // Bake in the previous lasso placement exactly once.
        path = PKStroke(ink: path.ink, path: path.path, transform: transform,
                        mask: UIBezierPath(cgPath: mask), randomSeed: path.randomSeed)
        guard !path.renderBounds.isEmpty else { return nil }
        var result = original
        result.id = UUID()
        result.nativeInk = NativeInkPayload(data: PKDrawing(strokes: [path]).dataRepresentation(),
                                            width: payload.width, segments: original.segments)
        return result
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
                    // Preserve all islands as one native masked stroke. Splitting
                    // and rebuilding the spline loses its nib, taper and seed.
                    if let fragment = PencilKitStrokeBridge.convert(piece, viewport: eraseViewport, template: original) {
                        replacements.append(fragment)
                    }
                }
                // A shallow bite can leave visible ink without a surviving centerline.
                guard !replacements.isEmpty else { continue }
                added.append(contentsOf: replacements)
            } else if eraseMode == .partial, !eraseSamples.isEmpty {
                // A missing callback piece is not proof that a whole stroke
                // was covered by the sample sweep.
                if let survivor = maskedSurvivor(original) {
                    if survivor.id == original.id { continue }
                    added.append(survivor)
                }
            }
            removed.append(original.id)
        }
    }
}
