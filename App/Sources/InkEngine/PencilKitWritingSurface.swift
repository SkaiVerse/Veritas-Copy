import UIKit
import MetalKit
import PencilKit
import DocumentModel
import InkEngineMath

enum WritingPreferences {
    static let enabled = "veritas.pencilKit.enabled"
    static let classicEraser = "veritas.pencilKit.classicEraser"
    static let classicNib = "veritas.pencilKit.classicNib"
}

private final class TemporaryInkCanvas: PKCanvasView {
    // Only the document's ink deltas and erase snapshots should respond to undo.
    override var undoManager: UndoManager? { nil }
}

/// One live surface per pane. Metal owns all persisted ink.
@MainActor
final class PencilKitWritingSurface: NSObject, PKCanvasViewDelegate {
    private weak var host: InkCanvasView?
    private let canvas = TemporaryInkCanvas(frame: .zero)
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

    func configure() {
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
            // Keep the proxy drawing out of the normal Metal presentation.
            canvas.layer.mask = CALayer()
            eraseReady = false
        } else if let kind = InkToolKind(rawValue: host.activeTool.rawValue) {
            if erasing {
                originals.removeAll()
                replaceDrawing(PKDrawing())
                canvas.layer.mask = nil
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
        consumed = 0
    }

    /// Hit testing occurs before the drawing recognizer starts. Defer rebuilding
    /// eraser targets until a touch, never on every SwiftUI or audio update.
    func prepareTouch() {
        guard !active, !eraseEnded, let host, let renderer = host.renderer, let index = host.spatialIndex else { return }
        if writingScale != renderer.viewport.zoom { configure() }
        guard erasing else { return }
        let vp = renderer.viewport
        if eraseReady && eraseViewport == vp { return }
        eraseViewport = vp
        originals.removeAll(keepingCapacity: true)
        var strokes: [PKStroke] = []
        for s in index.queryStrokes(in: vp.visibleCanvasRect(viewSize: host.bounds.size)) where s.isRenderableInk {
            let key = Date(timeIntervalSinceReferenceDate: Double(strokes.count + 1))
            let color = s.displayColor(isDarkPaper: renderer.isDarkPaper, contentMatchesTheme: renderer.contentMatchesTheme,
                                       isPDFPage: renderer.pdfPageIndices.contains(s.pageIndex))
            originals[key] = s
            strokes.append(PencilKitStrokeBridge.target(s, viewport: vp, key: key, displayColor: color))
        }
        replaceDrawing(PKDrawing(strokes: strokes))
        eraseReady = canvas.drawing.strokes.count == originals.count
    }

    @objc private func trackMotion(_ recognizer: UIGestureRecognizer) {
        if recognizer.state == .cancelled || recognizer.state == .failed {
            cancelled = true
            return
        }
        guard recognizer.state == .began || recognizer.state == .changed else { return }
        let p = recognizer.location(in: canvas)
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
            canvas.layer.mask = nil
            host.mtkView.isHidden = true
        } else {
            let ink = InkStroke(tool: style, color: host.activeColor, baseWidth: host.activeBaseWidth,
                                nibAngle: host.activeNibAngle, audioOffsetSeconds: host.activeAudioOffsetProvider?(),
                                segments: [])
            pending.append(Pending(viewport: renderer.viewport, template: ink))
        }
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
        }
    }

    private func commitAvailable() {
        guard let host, !active, !pending.isEmpty else { return }
        let strokes = canvas.drawing.strokes
        while consumed < strokes.count && !pending.isEmpty {
            let native = strokes[consumed]
            consumed += 1
            let input = pending.removeFirst()
            guard let first = native.path.first else { continue }
            let start = input.viewport.viewToCanvas(first.location.applying(native.transform))
            var template = input.template
            template.pageIndex = host.pageHeightProvider?(start) ?? 0
            let sheet = host.layoutMode == .whiteboard ? nil : host.pageBoundsForPoint?(start)
            if host.layoutMode != .whiteboard && host.pageBoundsForPoint != nil && sheet == nil { continue }
            let clip = sheet.map { host.drawingClampBounds(forSheet: $0) }
            guard let ink = PencilKitStrokeBridge.convert(native, viewport: input.viewport, template: template,
                                                          clip: clip) else { continue }
            if host.practiceCommit == nil, input.held, StrokeTessellator.approximateArcLength(of: ink.segments) >= 30,
               let shape = HoldToSnapRecognizer.recognize(stroke: ink) {
                if case .line(let start, let end) = shape {
                    host.interactionDelegate?.canvasDidCommitHoldSnappedLine(start: start, end: end, color: ink.color,
                        width: ink.baseWidth, dashPattern: ink.dashPattern, pageIndex: ink.pageIndex)
                } else {
                    host.interactionDelegate?.canvasDidRequestHoldShapeSnap(for: ink)
                }
            } else {
                host.commitWritingInk(ink)
            }
        }
        if pending.isEmpty && consumed > 0 {
            replaceDrawing(PKDrawing())
            host.mtkView.setNeedsDisplay()
            if needsConfiguration { configure() }
        }
    }

    private func finishErase() {
        guard eraseEnded, !active, let host, let index = host.spatialIndex else { return }
        eraseEnded = false
        defer {
            canvas.layer.mask = CALayer()
            host.mtkView.isHidden = false
            host.mtkView.setNeedsDisplay()
            eraseReady = false
            host.interactionDelegate?.canvasDidEndEraseGesture()
            if needsConfiguration { configure() }
        }
        guard eraseReady, !cancelled, changeAfterBegin else { return }
        let survivors = Dictionary(grouping: canvas.drawing.strokes, by: { $0.path.creationDate })
        // Never infer destruction if the framework changed a temporary path identity.
        guard survivors.keys.allSatisfy({ originals[$0] != nil }) else { return }
        var removed: [UUID] = []
        var added: [InkStroke] = []
        for (date, original) in originals {
            guard index.stroke(for: original.id) == original else { continue }
            if let pieces = survivors[date] {
                guard eraseMode == .partial, pieces.contains(where: { $0.mask != nil }) else { continue }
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
