import UIKit
import UIKit.UIGestureRecognizerSubclass
import MetalKit
import PencilKit
import DocumentModel
import InkEngineMath

private final class PaneInkCanvas: PKCanvasView {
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
            if gesture is UILongPressGestureRecognizer || gesture is UITapGestureRecognizer {
                gesture.isEnabled = false
            }
        }
        for child in view.subviews { suppressEditing(in: child) }
    }
}

/// Observe the Pencil without competing for the gesture. PencilKit erases ink,
/// while the existing shape/tape handler still receives tilt and coalesced points.
private final class ObjectEraseObserver: UIGestureRecognizer {
    weak var pencil: UITouch?
    var moved: ((UITouch, UIEvent) -> Void)?
    override func canPrevent(_ other: UIGestureRecognizer) -> Bool { false }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        pencil = touches.first(where: { $0.type == .pencil })
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if let pencil, touches.contains(pencil) { moved?(pencil, event) }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = .failed }
    override func reset() { pencil = nil; super.reset() }
}

/// One native drawing per viewport, kept visible even when another tool owns input.
@MainActor
final class PencilKitWritingSurface: NSObject, PKCanvasViewDelegate {
    private weak var host: InkCanvasView?
    private let clipView = UIView()
    private let stage = UIView()
    private let canvas = PaneInkCanvas(frame: .zero)
    private var selectionCanvas: PaneInkCanvas?
    private let display = PencilKitDisplay()
    private var refreshDrawing = true
    private var originalMasks: [Date: CGPath] = [:]
    private var erasePaths: [Date: PKStroke] = [:]
    private var eraseKeys: [Date] = []
    private var hasGeometryInk = false
    private var lastErasePoint: Vec2?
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
        var held = false
    }
    private var pending: [Pending] = []
    private var consumed = 0
    private var cancelled = false
    private var needsConfiguration = false

    init(host: InkCanvasView) {
        self.host = host
        super.init()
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
            guard let self, self.active, self.erasing else { return }
            for sample in event.coalescedTouches(for: touch) ?? [touch] {
                self.eraseOtherObjects(at: sample.preciseLocation(in: self.canvas), altitude: Double(sample.altitudeAngle))
            }
        }
        canvas.addGestureRecognizer(objectObserver)
        canvas.delegate = self
        clipView.clipsToBounds = true
        clipView.frame = host.bounds
        clipView.addSubview(stage)
        stage.addSubview(canvas)
        host.insertSubview(clipView, aboveSubview: host.mtkView)
    }

    func detach(finishing: Bool) {
        if finishing { flush() }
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
        if switching { flush() }
        inputEnabled = enabled
        clipView.isUserInteractionEnabled = enabled
        canvas.isUserInteractionEnabled = enabled
        objectObserver.isEnabled = wantsEraser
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
        viewportDidChange()
        configure()
        if changed || selectionChanged || dragEnded {
            navigationBuffered = false
            synchronizeDrawing()
        }
    }

    // Keep PencilKit's scroll origin fixed. Both native drawings live in a
    // clipped UIView that follows the same world-to-pane transform as Metal.
    private var paneSize = CGSize.zero
    private var navigationBuffered = false
    private var lastSelection = Set<UUID>()
    private var lastTranslation = Vec2.zero

    func viewportDidChange() {
        guard let host, let viewport = host.renderer?.viewport else { return }
        let size = host.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let anchor = display.drawingViewport
        let scale = viewport.zoom / anchor.zoom
        let origin = CGPoint(x: viewport.offset.x - anchor.offset.x * scale,
                             y: viewport.offset.y - anchor.offset.y * scale)
        let projected = CGRect(origin: origin, size: CGSize(width: stage.bounds.width * scale,
                                                           height: stage.bounds.height * scale))
        let needsRebase = paneSize != size || !projected.contains(CGRect(origin: .zero, size: size)) ||
            (scale != 1 && !host.isActivelyNavigating)
        UIView.performWithoutAnimation {
            clipView.frame = host.bounds
            if !host.isActivelyNavigating { navigationBuffered = false }
            if needsRebase && !active {
                navigationBuffered = false
                if eraseEnded { finishErase() }
                if !pending.isEmpty { flush() }
                paneSize = size
                // Leave room for small pans and pinch gestures without having
                // to change the drawing or its coordinate system each frame.
                let pad = CGPoint(x: ceil(size.width / 4), y: ceil(size.height / 4))
                stage.transform = .identity
                stage.frame = CGRect(x: -pad.x, y: -pad.y, width: size.width + 2 * pad.x,
                                     height: size.height + 2 * pad.y)
                canvas.frame = stage.bounds
                canvas.contentSize = stage.bounds.size
                selectionCanvas?.bounds = stage.bounds
                selectionCanvas?.contentSize = stage.bounds.size
                display.drawingViewport = CanvasViewportTransform(
                    offset: CGPoint(x: viewport.offset.x + pad.x, y: viewport.offset.y + pad.y), zoom: viewport.zoom)
                refreshDrawing = true
                configure()
                synchronizeDrawing()
            } else {
                let transform = CGAffineTransform(scaleX: scale, y: scale)
                let center = CGPoint(x: projected.midX, y: projected.midY)
                if stage.transform != transform { stage.transform = transform }
                if stage.center != center { stage.center = center }
            }
            selectionDidMove()
        }
    }

    // Called directly from UIKit drags as well as SwiftUI selection updates.
    func selectionDidMove() {
        guard let renderer = host?.renderer, let selectionCanvas else { return }
        let delta = renderer.selectedStrokeTranslation - display.selectionOrigin
        let zoom = display.drawingViewport.zoom
        UIView.performWithoutAnimation {
            selectionCanvas.center = CGPoint(x: stage.bounds.midX + CGFloat(delta.x) * zoom,
                                             y: stage.bounds.midY + CGFloat(delta.y) * zoom)
        }
        lastTranslation = renderer.selectedStrokeTranslation
    }

    private func installSelection(_ drawing: PKDrawing?) {
        guard let drawing else {
            selectionCanvas?.removeFromSuperview()
            selectionCanvas = nil
            lastTranslation = .zero
            return
        }
        if selectionCanvas == nil {
            let view = PaneInkCanvas(frame: stage.bounds)
            view.isUserInteractionEnabled = false
            view.isScrollEnabled = false
            view.backgroundColor = .clear
            view.isOpaque = false
            view.overrideUserInterfaceStyle = .light
            view.contentInsetAdjustmentBehavior = .never
            view.contentSize = stage.bounds.size
            stage.addSubview(view)
            selectionCanvas = view
        }
        selectionCanvas?.drawing = drawing
        selectionDidMove()
    }

    private func synchronizeDrawing() {
        guard let host, let renderer = host.renderer, let index = host.spatialIndex else { return }
        let rect = renderer.viewport.visibleCanvasRect(viewSize: host.bounds.size)
        _ = metalStrokes(in: index.queryStrokes(in: rect))
        host.mtkView.setNeedsDisplay()
    }

    func metalStrokes(in strokes: [InkStroke]) -> [InkStroke] {
        guard let host, let renderer = host.renderer else { return strokes }
        let navigating = host.isActivelyNavigating
        let delta = display.separateLasso ? renderer.selectedStrokeTranslation : Vec2.zero
        let previousOrigin = display.selectionOrigin
        let travel = delta - previousOrigin
        let zoom = Double(display.drawingViewport.zoom)
        let beyondMargin = abs(travel.x) * zoom > Double(paneSize.width) / 4 ||
            abs(travel.y) * zoom > Double(paneSize.height) / 4
        let movingSelection = display.separateLasso && selectionCanvas != nil &&
            delta != .zero && !beyondMargin && lastSelection == renderer.selectedStrokeIDs
        // The Metal query expands during a lasso drag. Do not interpret each
        // newly queried offscreen stroke as an edit to the stationary drawing.
        let movingViews = navigating ? navigationBuffered : movingSelection
        if !active && !eraseEnded && pending.isEmpty && (refreshDrawing || !movingViews) {
            var visible = strokes
            if delta == .zero || beyondMargin || refreshDrawing {
                display.selectionOrigin = delta
            }
            if (navigating || display.separateLasso), let index = host.spatialIndex {
                let area = display.drawingViewport.visibleCanvasRect(viewSize: stage.bounds.size)
                visible = index.queryStrokes(in: area)
                // A long drag can bring initially clipped ink into the pane.
                // Recenter the selection independently at each margin crossing.
                let shift = display.selectionOrigin
                if shift != .zero {
                    var source = area
                    source.x -= shift.x
                    source.y -= shift.y
                    visible.removeAll { lastSelection.contains($0.id) }
                    visible += index.queryStrokes(in: source).filter { lastSelection.contains($0.id) }
                }
                navigationBuffered = navigating
            }
            if let drawing = display.drawingIfChanged(visible, renderer: renderer, force: refreshDrawing, erasing: erasing) {
                originals.removeAll()
                if let base = drawing.base { replaceDrawing(base) }
                installSelection(drawing.selection)
                if erasing { recordErasePaths() }
            }
            refreshDrawing = false
        }
        if previousOrigin != display.selectionOrigin || lastTranslation != renderer.selectedStrokeTranslation {
            selectionDidMove()
        }
        let geometry = strokes.filter { !display.ids.contains($0.id) }
        hasGeometryInk = !geometry.isEmpty
        return geometry
    }

    // Capture the unmodified paths on installation. A tap may already have
    // removed a stroke by the time the begin callback is delivered.
    private func recordErasePaths() {
        erasePaths.removeAll(keepingCapacity: true)
        originalMasks.removeAll(keepingCapacity: true)
        eraseKeys.removeAll(keepingCapacity: true)
        for path in canvas.drawing.strokes {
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
        guard erasePaths.count == ids.count, let index = host?.spatialIndex else { return }
        for (id, key) in zip(ids, eraseKeys) {
            guard let stroke = index.stroke(for: id) else {
                originals.removeAll()
                return
            }
            originals[key] = stroke
        }
    }

    private func configure() {
        guard inputEnabled else { return }
        guard let host, let renderer = host.renderer else { return }
        guard !active, !eraseEnded else {
            needsConfiguration = true
            return
        }
        needsConfiguration = false
        let zoom = renderer.viewport.zoom
        canvas.drawingPolicy = host.settings.fingerPansOnly ? .pencilOnly : .anyInput
        if host.activeTool == .eraser {
            eraseMode = host.eraserMode
            let diameter = CGFloat(host.eraserRadius * 2) * zoom / min(2.4, max(0.7, zoom))
            if eraseMode == .whole {
                canvas.tool = PKEraserTool(.vector)
            } else {
                let type: PKEraserTool.EraserType = host.eraserTiltToSize ? .bitmap : .fixedWidthBitmap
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
        }
    }

    private func replaceDrawing(_ drawing: PKDrawing) {
        applying = true
        canvas.drawing = drawing
        applying = false
        consumed = drawing.strokes.count
    }


    @objc private func trackMotion(_ recognizer: UIGestureRecognizer) {
        if recognizer.state == .cancelled || recognizer.state == .failed {
            guard active else { return }
            cancelled = true
            DispatchQueue.main.async { [weak self] in
                guard let self, self.cancelled, self.active else { return }
                self.canvasViewDidEndUsingTool(self.canvas)
            }
            return
        }
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        let p = recognizer.location(in: canvas)
        if erasing && active && objectObserver.pencil == nil { eraseOtherObjects(at: p) }
        if recognizer.state == .began || lastLocation == nil ||
            hypot(p.x - (lastLocation?.x ?? p.x), p.y - (lastLocation?.y ?? p.y)) > 4.5 {
            lastMotion = CACurrentMediaTime()
            lastLocation = p
        }
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        guard !applying, !active, inputEnabled, let host else { return }
        if eraseEnded { finishErase() }
        commitAvailable()
        // An empty, cancelled pen gesture must not consume the next stroke.
        pending.removeAll()
        active = true
        cancelled = false
        lastMotion = CACurrentMediaTime()
        lastLocation = nil
        host.beginNativeInteraction()
        if erasing {
            snapshotEraser()
            host.interactionDelegate?.canvasDidBeginEraseGesture()
            lastErasePoint = nil
            if let touch = objectObserver.pencil {
                eraseOtherObjects(at: touch.preciseLocation(in: canvas), altitude: Double(touch.altitudeAngle))
            } else if canvas.drawingGestureRecognizer.numberOfTouches > 0 {
                eraseOtherObjects(at: canvas.drawingGestureRecognizer.location(in: canvas))
            }
        } else {
            let ink = InkStroke(tool: style, color: host.activeColor, baseWidth: host.activeBaseWidth,
                                nibAngle: host.activeNibAngle, audioOffsetSeconds: host.activeAudioOffsetProvider?(),
                                segments: [])
            pending.append(Pending(viewport: display.drawingViewport, template: ink))
        }
    }

    private func eraseOtherObjects(at point: CGPoint, altitude: Double = .pi / 2) {
        guard let host, hasGeometryInk || host.hasErasableShapesOrTapes else { return }
        let p = eraseViewport.viewToCanvas(point)
        if let lastErasePoint, lastErasePoint.distance(to: p) < 2 { return }
        // Only shapes, tape and Veritas guide/pattern geometry need a second pass.
        host.performErase(from: lastErasePoint ?? p, to: p, altitude: altitude, excluding: display.ids)
        lastErasePoint = p
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !applying else { return }
        if erasing {
            if eraseEnded { finishErase() }
            else if !active && !originals.isEmpty { applyErase(late: true) }
            return
        }
        if !active { commitAvailable() }
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        guard active else { return }
        active = false
        if erasing {
            eraseEnded = true
            // Allow the drawing-change notification for this gesture to arrive.
            DispatchQueue.main.async { [weak self] in self?.finishErase() }
        } else {
            if cancelled && canvas.drawing.strokes.count < consumed + pending.count {
                _ = pending.popLast()
            } else if !pending.isEmpty {
                pending[pending.count - 1].held = CACurrentMediaTime() - lastMotion >= 0.56
            }
            // PencilKit can deliver the last pressure update after tool-up.
            DispatchQueue.main.async { [weak self] in self?.commitAvailable() }
            if needsConfiguration { configure() }
        }
    }

    func flush() {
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
            else if !originals.isEmpty { applyErase(late: true) }
        } else {
            active = false
            commitAvailable()
            // A cancelled gesture may produce no path. Its style must not
            // survive into another tool's first stroke.
            if !pending.isEmpty {
                pending.removeAll()
                refreshDrawing = true
                host?.mtkView.setNeedsDisplay()
            }
        }
    }

    private func commitAvailable() {
        guard let host, !active, !pending.isEmpty else { return }
        let strokes = canvas.drawing.strokes
        while consumed < strokes.count && !pending.isEmpty {
            let native = strokes[consumed]
            consumed += 1
            let input = pending.removeFirst()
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
            guard let ink = PencilKitStrokeBridge.convert(native, viewport: input.viewport, template: template,
                                                          clip: clip) else { refreshDrawing = true; continue }
            if host.practiceCommit == nil, input.held, StrokeTessellator.approximateArcLength(of: ink.segments) >= 30,
               let shape = HoldToSnapRecognizer.recognize(stroke: ink) {
                refreshDrawing = true
                if case .line(let start, let end) = shape {
                    host.interactionDelegate?.canvasDidCommitHoldSnappedLine(start: start, end: end, color: ink.color,
                        width: ink.baseWidth, dashPattern: ink.dashPattern, pageIndex: ink.pageIndex)
                } else {
                    host.interactionDelegate?.canvasDidRequestHoldShapeSnap(for: ink)
                }
            } else {
                if let renderer = host.renderer {
                    display.adopted(ink, renderer: renderer)
                    if let clip {
                        let bounds = native.renderBounds
                        if !clip.contains(input.viewport.viewToCanvas(CGPoint(x: bounds.minX, y: bounds.minY))) ||
                            !clip.contains(input.viewport.viewToCanvas(CGPoint(x: bounds.maxX, y: bounds.maxY))) {
                            refreshDrawing = true
                        }
                    }
                }
                host.commitWritingInk(ink)
            }
        }
        if pending.isEmpty && consumed > 0 {
            host.mtkView.setNeedsDisplay()
            if needsConfiguration { configure() }
        }
    }

    private func finishErase() {
        guard eraseEnded, !active, let host else { return }
        eraseEnded = false
        host.flushPendingEraseBatch()
        if cancelled {
            originals.removeAll()
            host.interactionDelegate?.canvasDidCancelEraseGesture()
            refreshDrawing = true
            synchronizeDrawing()
        } else {
            applyErase(late: false)
        }
        host.interactionDelegate?.canvasDidEndEraseGesture()
        if needsConfiguration { configure() }
    }

    // Tool-up and drawing changes can arrive in either order. If no change
    // is visible yet, retain the snapshot until the next edit or redraw.
    private func applyErase(late: Bool) {
        guard !originals.isEmpty, let host, let index = host.spatialIndex else { return }
        var survivors: [Date: [PKStroke]] = [:]
        for piece in canvas.drawing.strokes {
            var key = piece.path.creationDate
            if originals[key] == nil {
                // Some edits replace the path. Only accept a unique match,
                // never infer deletion from an ambiguous pasted copy.
                let matches = erasePaths.filter { _, before in
                    before.transform == piece.transform && before.path.count == piece.path.count &&
                    before.path.first?.location == piece.path.first?.location &&
                    before.path.last?.location == piece.path.last?.location
                }
                guard matches.count == 1, let match = matches.first else { return }
                key = match.key
            }
            survivors[key, default: []].append(piece)
        }
        var removed: [UUID] = []
        var added: [InkStroke] = []
        for (date, original) in originals {
            guard index.stroke(for: original.id) == original else { continue }
            if let pieces = survivors[date] {
                guard eraseMode == .partial else { continue }
                if pieces.count == 1, originalMasks[date] == pieces[0].mask?.cgPath,
                   let before = erasePaths[date], before.path.count == pieces[0].path.count,
                   before.path.first?.location == pieces[0].path.first?.location,
                   before.path.last?.location == pieces[0].path.last?.location { continue }
                var replacements: [InkStroke] = []
                for piece in pieces {
                    let ranges = piece.maskedPathRanges
                    if ranges.isEmpty, let fragment = PencilKitStrokeBridge.convert(
                        piece, viewport: eraseViewport, template: original) {
                        replacements.append(fragment)
                    }
                    for interval in ranges {
                        if let fragment = PencilKitStrokeBridge.convert(piece, viewport: eraseViewport,
                                                                      template: original, range: interval) {
                            replacements.append(fragment)
                        }
                    }
                }
                // A shallow bite can leave visible ink without a surviving centerline.
                guard !replacements.isEmpty else { continue }
                added.append(contentsOf: replacements)
            }
            removed.append(original.id)
        }
        guard !removed.isEmpty else { return }
        originals.removeAll()
        if late { host.interactionDelegate?.canvasDidBeginEraseGesture() }
        for id in removed {
            index.remove(id: id)
            host.renderer?.invalidateCache(for: id)
        }
        for stroke in added { index.insert(stroke) }
        host.interactionDelegate?.canvasDidFlushStrokeEraseBatch(removedIDs: removed, addedStrokes: added)
        if late { host.interactionDelegate?.canvasDidEndEraseGesture() }
        refreshDrawing = true
        synchronizeDrawing()
    }
}
