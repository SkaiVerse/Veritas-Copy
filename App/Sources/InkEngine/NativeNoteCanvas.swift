import UIKit
import MetalKit
import PencilKit
import DocumentModel
import InkEngineMath

@MainActor
protocol PaneWritingSurface: AnyObject {
    var inputEnabled: Bool { get }
    var active: Bool { get }
    func setInputEnabled(_ enabled: Bool)
    func detach(finishing: Bool)
    func flush()
    func refreshHistory()
    func finishErase(force: Bool)
    func viewportDidChange()
    func metalStrokes(in strokes: [InkStroke]) -> [InkStroke]
    func recoverEndedGesture()
    func allowsSimultaneousNavigation(with gesture: UIGestureRecognizer) -> Bool
    func guideNib(for stroke: InkStroke) -> PencilKitStrokeBridge.GuideNib?
    func expectShapeInk(revision: UUID)
    func presentShapeInk(revision: UUID)
    func selectionDidMove()
    func acceptEraserHover() -> Bool
    func clearIdleCursor()
    func updateEraserHover(at point: CGPoint?, altitude: CGFloat)
}

extension PencilKitWritingSurface: PaneWritingSurface {}

/// The pane owns navigation and mixed undo. One visible PKCanvasView owns
/// both the live and finished ink, including native shape and eraser previews.
@MainActor
final class NativeNoteCanvas: NSObject, PaneWritingSurface, PKCanvasViewDelegate {
    static func supports(_ host: InkCanvasView) -> Bool {
        host.practiceCommit == nil &&
            (UserDefaults.standard.object(forKey: "nativeNoteCanvas") as? Bool) != false
    }

    private weak var host: InkCanvasView?
    let canvas = PaneInkCanvas(frame: .zero)
    private let observer = ObjectEraseObserver(target: nil, action: nil)
    private let display = PencilKitDisplay()
    private let moving = PencilKitMotionPreview(frame: .zero)
    private var movingEntries: [PencilKitDisplay.Entry] = []
    private var entries: [PencilKitDisplay.Entry] = []
    private var ids = Set<UUID>()
    private var installed = PKDrawing()
    private var window = CGRect.null
    private var region = CGRect.null
    private var applying = false
    private var writing: InkStroke?
    private var snappedContact = false
    private var erasing = false
    struct EraseReceipt {
        let revision: UInt64
        let mode: EraserMode
        let index: ObjectIdentifier

        func accepts(_ current: SpatialStrokeIndex) -> Bool {
            index == ObjectIdentifier(current) && revision == current.revision
        }
    }
    private var awaitingErasePublication: EraseReceipt?
    private var eraseMode: EraserMode = .partial
    private var hasOtherInk = false
    private var lastErase: Vec2?
    private var lastRadius: Double?
    private var dirty = true
    private var pageOrderPending = false
    private struct Revision: Equatable {
        let index: ObjectIdentifier
        let revision: UInt64
        let dark, adaptive, markerBehind: Bool
        let pdf: Set<Int>
        let audio: Double?
        let selection: Set<UUID>
    }
    private var revision: Revision?
    private var erasedOrder: [UUID]?
    private var tool: Configuration?
    private var nativeContact = false
    private var guide: PencilKitWritingSurface?
    var active: Bool { nativeContact || guide?.active == true }
    private(set) var inputEnabled = false

    private struct Configuration: Equatable {
        let kind: ActiveEditorTool
        let width: Double
        let color: ColorRGBA
        let mode: EraserMode
        let radius: Double
        let tilt: Bool
        let response: BrushResponse
        let snap: Bool
    }

    init(host: InkCanvasView) {
        self.host = host
        super.init()
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.overrideUserInterfaceStyle = .light
        canvas.contentInsetAdjustmentBehavior = .never
        canvas.isScrollEnabled = false
        canvas.panGestureRecognizer.isEnabled = false
        canvas.pinchGestureRecognizer?.isEnabled = false
        canvas.minimumZoomScale = 0.01
        canvas.maximumZoomScale = 100
        canvas.delegate = self
        observer.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]
        observer.cancelsTouchesInView = false
        observer.delaysTouchesEnded = false
        observer.moved = { [weak self] touch, event in
            guard let self, let host = self.host else { return }
            host.rememberPencilContact(touch)
            guard self.active, self.erasing, touch.phase != .cancelled else { return }
            for sample in event.coalescedTouches(for: touch) ?? [touch] {
                self.eraseObjects(sample)
            }
        }
        canvas.addGestureRecognizer(observer)
        host.insertSubview(canvas, aboveSubview: host.mtkView)
        moving.isUserInteractionEnabled = false
        host.insertSubview(moving, aboveSubview: canvas)
    }

    func setInputEnabled(_ enabled: Bool) {
        guard let host else { return }
        if active && !enabled { flush() }
        inputEnabled = enabled
        if canvas.isUserInteractionEnabled != enabled { canvas.isUserInteractionEnabled = enabled }
        let useGuide = enabled && host.activeTool != .eraser &&
            (host.activeRulerGeometry != nil || host.activeCompassGeometry != nil)
        if useGuide && guide == nil {
            guide = PencilKitWritingSurface(host: host, guideFor: self)
        }
        if useGuide || guide?.inputEnabled == true { guide?.setInputEnabled(useGuide) }
        viewportDidChange()
        guard enabled, !active else { return }
        if host.settings.fingerPansOnly {
            if canvas.drawingPolicy != .pencilOnly { canvas.drawingPolicy = .pencilOnly }
        } else if canvas.drawingPolicy != .anyInput {
            canvas.drawingPolicy = .anyInput
        }
        let next = Configuration(kind: host.activeTool, width: host.activeBaseWidth,
            color: host.activeColor, mode: host.eraserMode, radius: host.eraserRadius,
            tilt: host.eraserTiltToSize, response: host.brushResponse,
            snap: UserDefaults.standard.object(forKey: "nativeNoteHold") as? Bool != false)
        guard next != tool else { return }
        settlePublishedErase()
        let reset = tool?.response.hasNativeAdjustment == true
        tool = next
        VeritasConfigureSnap(canvas, next.snap && next.kind != .eraser)
        if next.kind == .eraser {
            if next.mode == .whole {
                canvas.tool = PKEraserTool(.vector)
            } else if next.tilt {
                // The scratchpad leaves the variable eraser's width to PencilKit.
                canvas.tool = PKEraserTool(.bitmap)
            } else {
                let type: PKEraserTool.EraserType = .fixedWidthBitmap
                let limits = type.validWidthRange
                let diameter = CGFloat(host.tiltAdjustedEraserRadius(baseRadius: next.radius, altitude: .pi / 2) * 2)
                canvas.tool = PKEraserTool(type, width: min(limits.upperBound, max(limits.lowerBound, diameter)))
            }
        } else if let kind = InkToolKind(rawValue: next.kind.rawValue) {
            let type = PencilKitStrokeBridge.inkType(kind)
            let limits = type.validWidthRange
            canvas.tool = PKInkingTool(type, color: PencilKitStrokeBridge.color(next.color),
                width: min(limits.upperBound, max(limits.lowerBound, CGFloat(next.width))))
            let response = next.response
            if type != .marker && (reset || response.hasNativeAdjustment) {
                let pressure = type == .pen || type == .pencil ? response.nativePressureStep : 0
                if !VeritasApplyNativeInk(canvas, response.nativeSmoothingStep, pressure,
                                          type == .pen && !response.nativeSpeedWidth, type == .pencil) {
                    AppLogManager.shared.log(.warning, category: "CANVAS", "Native brush adjustment unavailable or partial")
                }
            }
        }
    }

    // Keep document points in a positive local scroll region even for negative
    // whiteboard positions. Rebase only when the viewport leaves that region.
    static func scrollRegion(visible: CGRect, previous: CGRect) -> CGRect {
        if !previous.isNull && previous.contains(visible) { return previous }
        let padding = max(4096, max(visible.width, visible.height))
        return visible.insetBy(dx: -padding, dy: -padding).integral
    }

    private var local: CanvasViewportTransform {
        CanvasViewportTransform(offset: CGPoint(x: -region.minX, y: -region.minY))
    }

    static func scrollOffset(region: CGRect, viewport: CanvasViewportTransform) -> CGPoint {
        CGPoint(x: -region.minX * viewport.zoom - viewport.offset.x,
                y: -region.minY * viewport.zoom - viewport.offset.y)
    }

    func viewportDidChange() {
        if guide?.inputEnabled == true { guide?.viewportDidChange() }
        updateDocumentViewport()
    }

    func updateDocumentViewport() {
        guard let host, let renderer = host.renderer, !active, !applying,
              !host.bounds.isEmpty else { return }
        let v = renderer.viewport
        let visible = CGRect(origin: .zero, size: host.bounds.size).applying(v.inkTransform.inverted())
        // A tool-end delegate can precede PencilKit's final publication.
        // Consume a completed append before changing the visible window.
        if writing != nil, canvas.drawing.strokes.count > entries.count {
            publishWriting()
        }
        let next = Self.scrollRegion(visible: visible, previous: region)
        if region != next {
            region = next
            window = .null
            dirty = true
        }
        UIView.performWithoutAnimation {
            if canvas.frame != host.bounds { canvas.frame = host.bounds }
            let size = CGSize(width: region.width * v.zoom, height: region.height * v.zoom)
            if canvas.zoomScale != v.zoom { canvas.zoomScale = v.zoom }
            if canvas.contentSize != size { canvas.contentSize = size }
            let offset = Self.scrollOffset(region: region, viewport: v)
            if canvas.contentOffset != offset { canvas.contentOffset = offset }
            sync(visible)
            selectionDidMove()
        }
    }

    private func sync(_ visible: CGRect) {
        guard !active, !applying, !region.isNull, let host,
              let renderer = host.renderer, let index = host.spatialIndex else { return }
        if pageOrderPending && visible.isEmpty { return }
        if !window.contains(visible) {
            window = visible.insetBy(dx: -visible.width, dy: -visible.height).intersection(region)
            revision = nil
        }
        let selection: Set<UUID> = host.activeTool == .eraser ? [] : renderer.selectedStrokeIDs
        let current = Revision(index: ObjectIdentifier(index), revision: index.revision,
            dark: renderer.isDarkPaper, adaptive: renderer.contentMatchesTheme,
            markerBehind: renderer.isHighlighterBehindText, pdf: renderer.pdfPageIndices,
            audio: renderer.audioPlaybackHighlightTime, selection: selection)
        guard dirty || current != revision else { return }
        revision = current
        let rect = RectD(x: Double(window.minX), y: Double(window.minY),
                         width: Double(window.width), height: Double(window.height))
        var source = index.queryStrokes(in: rect)
        display.separateLasso = !selection.isEmpty
        if !selection.isEmpty {
            let present = Set(source.map(\.id))
            for id in selection.subtracting(present).sorted(by: { $0.uuidString < $1.uuidString }) {
                if let stroke = index.stroke(for: id) { source.append(stroke) }
            }
        }
        var next = source.compactMap { display.entry($0, renderer: renderer) }
        hasOtherInk = source.count != next.count
        if next.contains(where: { $0.tool == .highlighter }) {
            let markers = next.filter { $0.tool == .highlighter }
            let pens = next.filter { $0.tool != .highlighter }
            next = renderer.isHighlighterBehindText ? markers + pens : pens + markers
        }
        // PencilKit appends a new marker above pens. Only reorder native tiles
        // when the requested layering actually changes overlapping ink.
        if !dirty, selection.isEmpty, movingEntries.isEmpty, next != entries,
           next.count == entries.count, next.contains(where: { $0.tool == .highlighter }),
           Self.equivalentOrder(entries, next, paths: installed.strokes) { return }
        // Overlapping markers do need a stacking change. Move the existing
        // PencilKit paths without decoding or reconstructing untouched ink.
        if !dirty, erasedOrder == nil, awaitingErasePublication == nil,
           selection.isEmpty, movingEntries.isEmpty, next != entries,
           next.count == entries.count, installed.strokes.count == entries.count,
           next.contains(where: { $0.tool == .highlighter }) {
            let slots = Dictionary(entries.indices.map { (entries[$0].id, $0) },
                                   uniquingKeysWith: { a, _ in a })
            let order = next.compactMap { slots[$0.id] }
            if order.count == next.count, Set(order).count == next.count,
               zip(order, next).allSatisfy({ entries[$0.0] == $0.1 }) {
                let paths = installed.strokes
                entries = next
                erasedOrder = nil
                applying = true
                installed = PKDrawing(strokes: order.map { paths[$0] })
                canvas.drawing = installed
                applying = false
                return
            }
        }
        let selected = next.filter { $0.movesWithLasso }
        if selected != movingEntries {
            var paths = [PKStroke]()
            movingEntries = selected.filter { item in
                guard let path = display.render(item) else { return false }
                paths.append(path)
                return true
            }
            moving.install(base: nil, selection: paths.isEmpty ? nil : PKDrawing(strokes: paths),
                           nativeSelection: movingEntries.contains { $0.payload.guidedPencil == true })
            ids = Set(entries.map(\.id)).union(movingEntries.map(\.id))
            selectionDidMove()
        }
        next.removeAll { $0.movesWithLasso }
        if !dirty {
            if next == entries { return }
            // The editor appends fragment IDs, while PencilKit retains each
            // survivor's slot. Preserve the native drawing for that exact edit.
            if let order = erasedOrder, next.map(\.id) == order, next.count == entries.count {
                let byID = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
                if next.allSatisfy({ byID[$0.id] == $0 }) { return }
            }
        }
        // A tap without ink can end without a drawing callback. It must
        // never reserve a slot in a newly installed document projection.
        writing = nil
        erasedOrder = nil
        awaitingErasePublication = nil
        dirty = false
        var paths = [PKStroke]()
        entries = next.filter { entry in
            guard var path = display.render(entry) else { return false }
            path.transform = path.transform.concatenating(local.inkTransform)
            // A page permutation can preserve every archive, seed and slot.
            // Give PencilKit fresh display strokes for this installation only,
            // retaining the original path, masks and texture in document space.
            if pageOrderPending {
                path = PKStroke(ink: path.ink, path: path.path, transform: path.transform,
                                mask: path.mask, randomSeed: path.randomSeed)
            }
            paths.append(path)
            return true
        }
        ids = Set(entries.map(\.id)).union(movingEntries.map(\.id))
        hasOtherInk = ids.count != source.count
        display.retainDecoded(ids)
        applying = true
        installed = PKDrawing(strokes: paths)
        canvas.drawing = installed
        if pageOrderPending {
            pageOrderPending = false
            canvas.layoutIfNeeded()
            AppLogManager.shared.log(.info, category: "INK",
                "Page move installed revision=\(index.revision) queried=\(source.count) native=\(canvas.drawing.strokes.count) selected=\(movingEntries.count)")
        }
        applying = false
    }

    func metalStrokes(in strokes: [InkStroke]) -> [InkStroke] {
        if let host, let renderer = host.renderer, !host.bounds.isEmpty {
            let visible = CGRect(origin: .zero, size: host.bounds.size).applying(renderer.viewport.inkTransform.inverted())
            if !host.isActivelyNavigating || !window.contains(visible) { sync(visible) }
        }
        return strokes.filter { !ids.contains($0.id) }
    }

    func canvasViewDidBeginUsingTool(_ canvasView: PKCanvasView) {
        guard !applying, !active, inputEnabled, let host, let tool else { return }
        if writing != nil { publishWriting() }
        _ = VeritasConsumeSnap(canvas)
        snappedContact = false
        settlePublishedErase()
        awaitingErasePublication = nil
        nativeContact = true
        host.beginNativeInteraction()
        erasing = tool.kind == .eraser
        if erasing {
            eraseMode = tool.mode
            writing = nil
            lastErase = nil
            lastRadius = nil
            host.interactionDelegate?.canvasDidBeginEraseGesture()
            if let touch = observer.pencil { eraseObjects(touch) }
        } else if let kind = InkToolKind(rawValue: tool.kind.rawValue) {
            writing = InkStroke(tool: kind, color: tool.color, baseWidth: tool.width,
                nibAngle: host.activeNibAngle, audioOffsetSeconds: host.activeAudioOffsetProvider?(), segments: [])
        }
    }

    private func eraseObjects(_ touch: UITouch) {
        guard let host, hasOtherInk || host.hasErasableShapesOrTapes,
              let viewport = host.renderer?.viewport else { return }
        let point = viewport.viewToCanvas(touch.preciseLocation(in: host))
        let altitude = Double(touch.altitudeAngle)
        let radius = host.tiltAdjustedEraserRadius(baseRadius: host.eraserRadius, altitude: altitude)
        let effective = radius / Double(viewport.zoom)
        if let lastErase, let lastRadius, abs(lastRadius - radius) < 1,
           lastErase.distance(to: point) < min(effective * 0.35, 2 / Double(viewport.zoom)),
           touch.phase == .moved { return }
        host.performErase(from: lastErase ?? point, to: point, altitude: altitude,
                          excluding: ids, capturedRadius: effective)
        lastErase = point
        lastRadius = radius
    }

    private var drawingChanged: Bool {
        let paths = canvas.drawing.strokes
        let before = installed.strokes
        return paths.count != before.count ||
            !zip(before, paths).allSatisfy { Self.samePath($0.0, $0.1) }
    }

    // A tool selection alone does not supersede the last physical contact.
    // Read the live drawing before changing tools, leaving the receipt valid
    // for a late publication until the next contact or document mutation.
    @discardableResult
    func settlePublishedErase() -> Bool {
        guard !active, !applying, let receipt = awaitingErasePublication,
              let host, let index = host.spatialIndex, receipt.accepts(index),
              drawingChanged else { return false }
        // An append is never an eraser result, even if the first pen tap
        // was published before its tool-begin callback.
        let current = canvas.drawing.strokes
        if current.count > installed.strokes.count &&
            zip(installed.strokes, current).allSatisfy({ Self.samePath($0.0, $0.1) }) { return false }
        awaitingErasePublication = nil
        eraseMode = receipt.mode
        nativeContact = true
        erasing = true
        host.interactionDelegate?.canvasDidBeginEraseGesture()
        finishErase(force: true)
        return true
    }

    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard canvasView === canvas, !applying, !active, host != nil else { return }
        if writing != nil {
            publishWriting()
            return
        }
        guard !settlePublishedErase(), drawingChanged else { return }
        // Leave PencilKit's callback stack before reconciling a stale drawing.
        // Recheck ownership in case this was a tool-begin callback arriving early.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.active, !self.applying, self.writing == nil,
                  !self.settlePublishedErase(), self.drawingChanged else { return }
            self.dirty = true
            self.viewportDidChange()
        }
    }

    func canvasViewDidEndUsingTool(_ canvasView: PKCanvasView) {
        guard nativeContact, !applying, let host else { return }
        let state = canvas.drawingGestureRecognizer.state
        if erasing && drawingChanged {
            finishErase(force: true)
        } else if !erasing, writing != nil, canvas.drawing.strokes.count > entries.count {
            // Even a cancellation can arrive after the final stroke was installed.
            // publishWriting validates the whole prefix before accepting a suffix.
            snappedContact = VeritasConsumeSnap(canvas)
            publishWriting()
            nativeContact = false
        } else if state == .cancelled || state == .failed {
            applying = true
            writing = nil
            if erasing {
                host.flushPendingEraseBatch()
                host.interactionDelegate?.canvasDidCancelEraseGesture()
                host.interactionDelegate?.canvasDidEndEraseGesture()
            }
            erasing = false
            nativeContact = false
            dirty = true
            applying = false
        } else if erasing {
            finishErase(force: true)
        } else {
            snappedContact = VeritasConsumeSnap(canvas)
            publishWriting()
            nativeContact = false
        }
        host.finishNativeContact(on: self)
        setInputEnabled(inputEnabled)
    }

    // A native arrow may append several strokes in one publication. Consume
    // only the suffix of the drawing that was installed for this contact.
    private func publishWriting() {
        guard var template = writing, let host, let renderer = host.renderer else { return }
        let drawing = canvas.drawing
        let paths = drawing.strokes
        guard paths.count > entries.count else { return }
        writing = nil
        guard entries.count == installed.strokes.count,
              zip(installed.strokes, paths).allSatisfy({ Self.samePath($0.0, $0.1) }) else {
            AppLogManager.shared.log(.error, category: "INK", "Rejected native append after prefix mismatch")
            dirty = true
            host.mtkView.setNeedsDisplay()
            return
        }
        applying = true
        defer { applying = false }
        var batch = [InkStroke]()
        for path in paths.dropFirst(entries.count) {
            guard let first = path.path.first else { dirty = true; break }
            let start = local.viewToCanvas(first.location.applying(path.transform))
            let sheet = host.layoutMode == .whiteboard ? nil : host.pageBoundsForPoint?(start)
            if host.layoutMode != .whiteboard && host.pageBoundsForPoint != nil && sheet == nil {
                dirty = true
                break
            }
            template.pageIndex = host.pageHeightProvider?(start) ?? 0
            let clip = sheet.map { host.drawingClampBounds(forSheet: $0) }
            guard let stroke = PencilKitStrokeBridge.convert(path, viewport: local,
                template: template, clip: clip) else { dirty = true; break }
            batch.append(stroke)
        }
        guard batch.count == paths.count - entries.count else {
            AppLogManager.shared.log(.error, category: "INK", "Native append failed page or path conversion")
            host.mtkView.setNeedsDisplay()
            return
        }
        if snappedContact || VeritasConsumeSnap(canvas) {
            let snapID = UUID()
            let count = batch.count
            for i in batch.indices {
                batch[i].nativeInk?.snapID = snapID
                batch[i].nativeInk?.snapCount = count
            }
        }
        host.interactionDelegate?.canvasDidCommitNativeGesture(batch)
        for stroke in batch {
            guard let saved = host.spatialIndex?.stroke(for: stroke.id),
                  let entry = display.entry(saved, renderer: renderer) else { dirty = true; continue }
            entries.append(entry)
            ids.insert(entry.id)
            erasedOrder?.append(entry.id)
        }
        installed = drawing
        host.mtkView.setNeedsDisplay()
    }

    static func equivalentOrder(_ old: [PencilKitDisplay.Entry], _ next: [PencilKitDisplay.Entry],
                                paths: [PKStroke]) -> Bool {
        guard !old.isEmpty, paths.count == old.count, next.count == old.count,
              old.filter({ $0.tool == .highlighter }) == next.filter({ $0.tool == .highlighter }),
              old.filter({ $0.tool != .highlighter }) == next.filter({ $0.tool != .highlighter }) else { return false }
        // Both sequences preserve order within each class. The target is
        // partitioned. Test each crossing against a conservative bounds union.
        let behind = next.first?.tool == .highlighter
        let firstGroup = next.prefix { ($0.tool == .highlighter) == behind }
        guard next.dropFirst(firstGroup.count).allSatisfy({ ($0.tool == .highlighter) != behind }) else { return false }
        // A single union of separate strokes covers the blank space
        // between them. Only an actual order crossing needs new tiles.
        var prior = [CGRect]()
        var extent = CGRect.null
        for (entry, path) in zip(old, paths) {
            let bounds = path.renderBounds
            if (entry.tool == .highlighter) == behind {
                if extent.intersects(bounds), prior.contains(where: { $0.intersects(bounds) }) { return false }
            } else {
                prior.append(bounds)
                extent = extent.union(bounds)
            }
        }
        return true
    }

    static func samePath(_ a: PKStroke, _ b: PKStroke) -> Bool {
        a.randomSeed == b.randomSeed && a.path.creationDate == b.path.creationDate &&
        a.transform == b.transform && a.path.count == b.path.count &&
        a.ink.inkType == b.ink.inkType && a.renderBounds == b.renderBounds &&
        a.path.first?.location == b.path.first?.location && a.path.last?.location == b.path.last?.location &&
        a.mask?.cgPath == b.mask?.cgPath && a.maskedPathRanges == b.maskedPathRanges
    }

    // Match unchanged paths first. A duplicate or pasted stroke can have
    // the same seed and creation date, so neither alone is a document ID.
    static func eraseParents(before: [PKStroke], after: [PKStroke]) -> [Int]? {
        let seeds = Dictionary(grouping: before.indices, by: { before[$0].randomSeed })
        var available = Set(before.indices)
        var parents = Array(repeating: -1, count: after.count)
        for (i, path) in after.enumerated() {
            if let j = seeds[path.randomSeed]?.first(where: { available.contains($0) && samePath(before[$0], path) }) {
                parents[i] = j
                available.remove(j)
            }
        }
        for (i, path) in after.enumerated() where parents[i] < 0 {
            let candidates = available.filter { j in
                before[j].ink.inkType == path.ink.inkType &&
                before[j].renderBounds.intersects(path.renderBounds)
            }
            let seeded = candidates.filter { before[$0].randomSeed == path.randomSeed }
            let pool = seeded.isEmpty ? candidates : seeded
            let dated = pool.filter { before[$0].path.creationDate == path.path.creationDate }
            let matches = dated.isEmpty ? pool : dated
            guard matches.count == 1, let parent = matches.first else { return nil }
            parents[i] = parent
        }
        return parents
    }

    func finishErase(force: Bool) {
        guard erasing, active, !applying, let host else { return }
        applying = true
        erasing = false
        host.flushPendingEraseBatch()
        if !commitErase(on: host) { dirty = true }
        host.interactionDelegate?.canvasDidEndEraseGesture()
        nativeContact = false
        applying = false
        // The native view owns its tiles. Metal may have no visible geometry
        // and therefore never ask us for another set of committed strokes.
        viewportDidChange()
        host.mtkView.setNeedsDisplay()
    }

    private func commitErase(on host: InkCanvasView) -> Bool {
        guard let index = host.spatialIndex, let renderer = host.renderer else { return false }
        let drawing = canvas.drawing
        let before = Array(installed.strokes)
        let after = drawing.strokes.filter { !$0.renderBounds.isEmpty }
        guard before.count == entries.count,
              let parents = Self.eraseParents(before: before, after: after) else { return false }
        var removed = Set(entries.map(\.id))
        var added = [InkStroke]()
        var survivors = [PencilKitDisplay.Entry]()
        for (path, parent) in zip(after, parents) {
            let old = entries[parent]
            if Self.samePath(before[parent], path) {
                removed.remove(old.id)
                survivors.append(old)
                continue
            }
            guard eraseMode == .partial, let original = index.stroke(for: old.id),
                  let fragment = PencilKitStrokeBridge.convert(path, viewport: local, template: original)
                  else { return false }
            var fragments = [fragment]
            if let payload = fragment.nativeInk, let saved = (try? PKDrawing(data: payload.data))?.strokes.first,
               let mask = saved.mask?.cgPath {
                let split = CanvasInkGeometry.splitMaskedStroke(fragment, stroke: saved,
                    transform: saved.transform, mask: mask)
                if !split.isEmpty { fragments = split }
            }
            for piece in fragments {
                guard let entry = display.entry(piece, renderer: renderer) else { return false }
                survivors.append(entry)
                added.append(piece)
            }
        }
        let deleted = entries.filter { removed.contains($0.id) }
        guard deleted.allSatisfy({ old in
            guard let current = index.stroke(for: old.id) else { return false }
            return display.entry(current, renderer: renderer) == old
        }) else { return false }
        awaitingErasePublication = removed.isEmpty && added.isEmpty && !entries.isEmpty
            ? EraseReceipt(revision: index.revision, mode: eraseMode, index: ObjectIdentifier(index)) : nil
        let priorOrder = erasedOrder ?? entries.map(\.id)
        erasedOrder = priorOrder.filter { !removed.contains($0) } + added.map(\.id)
        installed = drawing
        entries = survivors
        ids = Set(entries.map(\.id))
        dirty = drawing.strokes.count != entries.count
        guard !removed.isEmpty else { return added.isEmpty }
        let ordered = deleted.map(\.id)
        for id in ordered {
            index.remove(id: id)
            renderer.invalidateCache(for: id)
        }
        for piece in added { index.insert(piece) }
        host.interactionDelegate?.canvasDidFlushStrokeEraseBatch(removedIDs: ordered, addedStrokes: added)
        return true
    }

    func refreshPageOrder() {
        // A move changes the meaning of the visible window even at fixed zoom.
        // Keep the invalidation until sync can install it, including during layout.
        pageOrderPending = true
        window = .null
        dirty = true
        refreshHistory()
    }

    func refreshHistory() {
        awaitingErasePublication = nil
        writing = nil
        revision = nil
        erasedOrder = nil
        // A model match alone cannot validate a delayed UIKit publication.
        if !active && !applying && drawingChanged { dirty = true }
        viewportDidChange()
        if let host, let renderer = host.renderer {
            sync(CGRect(origin: .zero, size: host.bounds.size).applying(renderer.viewport.inkTransform.inverted()))
        }
    }

    func flush() {
        guide?.flush()
        settlePublishedErase()
        if active && erasing && drawingChanged { canvasViewDidEndUsingTool(canvas) }
        if active {
            canvas.drawingGestureRecognizer.isEnabled = false
            canvas.drawingGestureRecognizer.isEnabled = true
            if active { canvasViewDidEndUsingTool(canvas) }
        }
        publishWriting()
    }

    func detach(finishing: Bool) {
        if finishing { flush() }
        guide?.detach(finishing: false)
        guide = nil
        canvas.delegate = nil
        VeritasConfigureSnap(canvas, false)
        canvas.removeFromSuperview()
        moving.removeFromSuperview()
        host = nil
    }

    func recoverEndedGesture() {
        if guide?.active == true { guide?.recoverEndedGesture(); return }
        let g = canvas.drawingGestureRecognizer
        if active && PencilKitWritingSurface.contactFinished(phase: observer.pencil?.phase,
            attached: observer.pencil?.window != nil, state: g.state, touches: g.numberOfTouches) {
            canvasViewDidEndUsingTool(canvas)
        }
    }

    func allowsSimultaneousNavigation(with gesture: UIGestureRecognizer) -> Bool {
        guide?.allowsSimultaneousNavigation(with: gesture) == true ||
            (gesture !== canvas.drawingGestureRecognizer && gesture.view?.isDescendant(of: canvas) == true)
    }

    // The system draws its own cursor.
    func acceptEraserHover() -> Bool { false }
    func clearIdleCursor() {}
    func updateEraserHover(at point: CGPoint?, altitude: CGFloat) {}
    func guideNib(for stroke: InkStroke) -> PencilKitStrokeBridge.GuideNib? {
        if let nib = guide?.guideNib(for: stroke) { return nib }
        guard let zoom = host?.renderer?.viewport.zoom, zoom > 0 else { return nil }
        return PencilKitStrokeBridge.GuideNib(template: stroke, zoom: zoom)
    }
    func expectShapeInk(revision: UUID) {}
    func presentShapeInk(revision: UUID) {}
    func selectionDidMove() {
        guard !movingEntries.isEmpty, let host, let renderer = host.renderer else { return }
        if moving.frame != host.bounds { moving.frame = host.bounds }
        let delta = renderer.selectedStrokeTranslation
        let rail = host.activeTool == .insertSpace
        let edit = rail ? CGAffineTransform(translationX: delta.x, y: delta.y) : renderer.selectedStrokeAffine
        moving.update(viewport: renderer.viewport, translation: rail ? .zero : delta,
                      navigating: host.isActivelyNavigating, affine: edit)
    }
}
