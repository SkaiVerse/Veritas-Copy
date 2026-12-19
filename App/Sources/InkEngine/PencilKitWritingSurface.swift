import UIKit
import UIKit.UIGestureRecognizerSubclass
import MetalKit
import PencilKit
import DocumentModel
import InkEngineMath

private final class PaneInkCanvas: PKCanvasView {
    // Only the document's ink deltas and erase snapshots should respond to undo.
    override var undoManager: UndoManager? { nil }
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
    private let canvas = PaneInkCanvas(frame: .zero)
    private let display = PencilKitDisplay()
    private var refreshDrawing = true
    private var originalMasks: [Date: CGPath] = [:]
    private var lastErasePoint: Vec2?
    private let objectObserver = ObjectEraseObserver(target: nil, action: nil)
    private(set) var inputEnabled = false
    private var applying = false
    private(set) var active = false
    private var erasing = false
    private var eraseMode: EraserMode = .partial
    private var eraseViewport = CanvasViewportTransform()
    private var originals: [Date: InkStroke] = [:]
    private var eraseReady = false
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
    private var changeAfterBegin = false
    private var cancelled = false
    private var needsConfiguration = false
    private var writingScale: CGFloat = 1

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
        canvas.frame = host.bounds
        canvas.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.insertSubview(canvas, aboveSubview: host.mtkView)
    }

    func detach(finishing: Bool) {
        if finishing { flush() }
        canvas.delegate = nil
        canvas.removeFromSuperview()
        host?.mtkView.isHidden = false
        // A deferred tool-up callback must never write through a reused pane.
        host = nil
    }

    func setInputEnabled(_ enabled: Bool) {
        if inputEnabled && !enabled { flush() }
        inputEnabled = enabled
        canvas.isUserInteractionEnabled = enabled
        objectObserver.isEnabled = enabled && host?.activeTool == .eraser && host?.hasErasableShapesOrTapes == true
        if !enabled {
            if erasing { resetEraseTargets() }
            erasing = false
            return
        }
        configure()
    }

    /// Called with the same spatial query Metal uses, including lasso preview
    /// translations, so every visible stroke has exactly one renderer.
    func metalStrokes(in strokes: [InkStroke]) -> [InkStroke] {
        guard let renderer = host?.renderer else { return strokes }
        if !active && !eraseEnded && pending.isEmpty {
            if eraseReady && erasing && renderer.viewport == eraseViewport {
                // A queued Metal frame between hit testing and tool-down must
                // not replace the eraser's path identities.
                return []
            }
            if eraseReady { resetEraseTargets() }
            if let drawing = display.drawingIfChanged(strokes, renderer: renderer, force: refreshDrawing) {
                replaceDrawing(drawing)
            }
            refreshDrawing = false
        }
        return strokes.filter { !display.ids.contains($0.id) }
    }

    private func resetEraseTargets() {
        originals.removeAll()
        originalMasks.removeAll()
        eraseReady = false
        refreshDrawing = true
        host?.mtkView.setNeedsDisplay()
    }

    private func configure() {
        guard inputEnabled else { return }
        guard let host, let renderer = host.renderer else { return }
        guard !active, !eraseEnded, pending.isEmpty else {
            needsConfiguration = true
            return
        }
        needsConfiguration = false
        let zoom = renderer.viewport.zoom
        writingScale = zoom
        canvas.drawingPolicy = host.settings.fingerPansOnly ? .pencilOnly : .anyInput
        if host.activeTool == .eraser {
            erasing = true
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
            if erasing {
                resetEraseTargets()
                _ = metalStrokes(in: host.spatialIndex?.queryStrokes(in: renderer.viewport.visibleCanvasRect(viewSize: host.bounds.size)) ?? [])
            }
            erasing = false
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

    /// Hit testing occurs before the drawing recognizer starts. Defer rebuilding
    /// eraser targets until a touch, never on every SwiftUI or audio update.
    func prepareTouch() {
        guard inputEnabled, !active, !eraseEnded, let host, let renderer = host.renderer, let index = host.spatialIndex else { return }
        if writingScale != renderer.viewport.zoom { configure() }
        guard erasing else { return }
        let vp = renderer.viewport
        if eraseReady && eraseViewport == vp { return }
        eraseViewport = vp
        originals.removeAll(keepingCapacity: true)
        originalMasks.removeAll(keepingCapacity: true)
        var strokes: [PKStroke] = []
        for s in index.queryStrokes(in: vp.visibleCanvasRect(viewSize: host.bounds.size)) where s.isRenderableInk {
            let key = Date(timeIntervalSinceReferenceDate: Double(strokes.count + 1))
            let color = s.displayColor(isDarkPaper: renderer.isDarkPaper, contentMatchesTheme: renderer.contentMatchesTheme,
                                       isPDFPage: renderer.pdfPageIndices.contains(s.pageIndex))
            originals[key] = s
            let target = display.eraserTarget(s, renderer: renderer, key: key) ??
                PencilKitStrokeBridge.target(s, viewport: vp, key: key, displayColor: color)
            originalMasks[key] = target.mask?.cgPath
            strokes.append(target)
        }
        replaceDrawing(PKDrawing(strokes: strokes))
        eraseReady = canvas.drawing.strokes.count == originals.count
        refreshDrawing = true
        // A finger can hit-test this surface without beginning a Pencil stroke.
        // Drop the temporary targets if the input went to a navigation gesture.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.active, !self.eraseEnded, self.eraseReady,
                  self.canvas.drawingGestureRecognizer.numberOfTouches == 0 else { return }
            self.resetEraseTargets()
        }
    }

    @objc private func trackMotion(_ recognizer: UIGestureRecognizer) {
        if recognizer.state == .cancelled || recognizer.state == .failed {
            cancelled = true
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
        guard !applying, !active, let host, let renderer = host.renderer else { return }
        active = true
        cancelled = false
        lastMotion = CACurrentMediaTime()
        lastLocation = nil
        changeAfterBegin = false
        host.beginNativeInteraction()
        if erasing {
            eraseEnded = false
            host.interactionDelegate?.canvasDidBeginEraseGesture()
            lastErasePoint = nil
            if let touch = objectObserver.pencil {
                eraseOtherObjects(at: touch.preciseLocation(in: canvas), altitude: Double(touch.altitudeAngle))
            } else if canvas.drawingGestureRecognizer.numberOfTouches > 0 {
                eraseOtherObjects(at: canvas.drawingGestureRecognizer.location(in: canvas))
            }
            host.mtkView.isHidden = true
        } else {
            let ink = InkStroke(tool: style, color: host.activeColor, baseWidth: host.activeBaseWidth,
                                nibAngle: host.activeNibAngle, audioOffsetSeconds: host.activeAudioOffsetProvider?(),
                                segments: [])
            pending.append(Pending(viewport: renderer.viewport, template: ink))
        }
    }

    private func eraseOtherObjects(at point: CGPoint, altitude: Double = .pi / 2) {
        guard eraseReady, let host, host.hasErasableShapesOrTapes else { return }
        let p = eraseViewport.viewToCanvas(point)
        if let lastErasePoint, lastErasePoint.distance(to: p) < 2 { return }
        let tilted = host.tiltAdjustedEraserRadius(baseRadius: host.eraserRadius, altitude: altitude)
        let radius = max(2.5, tilted / min(2.4, max(0.7, Double(eraseViewport.zoom))))
        host.interactionDelegate?.canvasDidEraseShapesAndTapes(from: lastErasePoint ?? p, to: p,
                                                              radius: radius, mode: eraseMode)
        lastErasePoint = p
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard !applying else { return }
        if erasing {
            changeAfterBegin = true
            if eraseEnded { finishErase() }
            return
        }
        guard !pending.isEmpty, canvas.drawing.strokes.count > consumed else { return }
        changeAfterBegin = true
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
            if changeAfterBegin { DispatchQueue.main.async { [weak self] in self?.commitAvailable() } }
            if pending.isEmpty && needsConfiguration { configure() }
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
            finishErase()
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
        guard eraseEnded, !active, let host, let index = host.spatialIndex else { return }
        eraseEnded = false
        defer {
            host.mtkView.isHidden = false
            resetEraseTargets()
            host.interactionDelegate?.canvasDidEndEraseGesture()
            if needsConfiguration { configure() }
        }
        if cancelled {
            host.interactionDelegate?.canvasDidCancelEraseGesture()
            return
        }
        guard eraseReady, changeAfterBegin else { return }
        let survivors = Dictionary(grouping: canvas.drawing.strokes, by: { $0.path.creationDate })
        // Never infer destruction if the framework changed a temporary path identity.
        guard survivors.keys.allSatisfy({ originals[$0] != nil }) else { return }
        var removed: [UUID] = []
        var added: [InkStroke] = []
        for (date, original) in originals {
            guard index.stroke(for: original.id) == original else { continue }
            if let pieces = survivors[date] {
                guard eraseMode == .partial, pieces.contains(where: { $0.mask != nil }) else { continue }
                if pieces.count == 1, let before = originalMasks[date], let after = pieces[0].mask?.cgPath,
                   before == after { continue }
                var replacements: [InkStroke] = []
                for piece in pieces {
                    for interval in piece.maskedPathRanges {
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
        for id in removed {
            index.remove(id: id)
            host.renderer?.invalidateCache(for: id)
        }
        for stroke in added { index.insert(stroke) }
        host.interactionDelegate?.canvasDidFlushStrokeEraseBatch(removedIDs: removed, addedStrokes: added)
    }
}
