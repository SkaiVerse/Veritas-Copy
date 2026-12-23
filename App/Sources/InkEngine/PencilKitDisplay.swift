import UIKit
import PencilKit
import DocumentModel
import InkEngineMath

/// Pane-local cache. Only visible native strokes participate in the drawing.
/// A failed decode always leaves the editable curve in the Metal pass.
@MainActor
final class PencilKitDisplay {
    struct Entry: Equatable {
        let id: UUID
        let payload: NativeInkPayload
        let transform: CGAffineTransform
        let color: ColorRGBA
        let width: Double
        let tool: InkToolKind
        let movesWithLasso: Bool
    }
    var drawingViewport = CanvasViewportTransform()
    var separateLasso = false
    private var entries: [Entry] = []
    var stationaryEntries: [Entry] { entries.filter { !$0.movesWithLasso } }
    var wholeEraseEntries: [Entry]? { stagedSurvivors }
    // A live pen batch or in-progress whole erase can differ from the
    // installed document layer even when the stroke IDs are unchanged.
    private var previewMatchesEntries = false
    private(set) var liveCount = 0
    private var stagedSurvivors: [Entry]?
    func stageWholeErase(removing hits: Set<UUID>) -> PKDrawing? {
        // Project directly from the document, never the editable screen
        // copy whose path and creation date were rewritten for hit tracking.
        let survivors = entries.filter { !hits.contains($0.id) }
        let paths = survivors.compactMap { render($0) }
        guard paths.count == survivors.count else { return nil }
        invalidatePreview()
        stagedSurvivors = survivors
        return PKDrawing(strokes: paths)
    }

    func invalidatePreview() {
        stagedSurvivors = nil
        previewMatchesEntries = false
        liveCount = 0
    }

    private var nextEraseKey: TimeInterval = 1
    func isPastProjection(_ date: Date, firstCurrent: Date?) -> Bool {
        let value = date.timeIntervalSinceReferenceDate
        let end = firstCurrent?.timeIntervalSinceReferenceDate ?? nextEraseKey
        return value >= 1 && value < end && value.rounded() == value
    }
    private var decoded: [UUID: (Data, PKStroke)] = [:]
    func archivedStroke(for ink: InkStroke) -> PKStroke? {
        guard let payload = ink.nativeInk else { return nil }
        if let cached = decoded[ink.id], cached.0 == payload.data { return cached.1 }
        return (try? PKDrawing(data: payload.data))?.strokes.first
    }
    private(set) var ids = Set<UUID>()
    var orderedIDs: [UUID] { entries.map(\.id) }

    func entry(_ s: InkStroke, renderer: MetalInkRenderer) -> Entry? {
        guard s.dashPattern == .solid, let payload = s.nativeInk,
              let edit = NativeInkPlacement(payload, segments: s.segments) else { return nil }
        let selected = renderer.selectedStrokeIDs.contains(s.id)
        // The selected view follows the drag. Its drawing stays in the original
        // coordinates until the document commits the new geometry.
        let translation = selected && !separateLasso ? renderer.selectedStrokeTranslation : .zero
        let transform = CGAffineTransform(a: CGFloat(edit.a), b: CGFloat(edit.b), c: CGFloat(edit.c), d: CGFloat(edit.d),
                                          tx: CGFloat(edit.tx + translation.x), ty: CGFloat(edit.ty + translation.y))
        var color = s.displayColor(isDarkPaper: renderer.isDarkPaper, contentMatchesTheme: renderer.contentMatchesTheme,
                                   isPDFPage: renderer.pdfPageIndices.contains(s.pageIndex))
        if let play = renderer.audioPlaybackHighlightTime, let time = s.audioOffsetSeconds, time > play + 0.15 {
            color.a *= 0.24
        }
        return Entry(id: s.id, payload: payload, transform: transform, color: color, width: s.baseWidth,
                     tool: s.tool, movesWithLasso: selected && separateLasso)
    }

    // The document distinguishes Apple Pen and Monoline even when PencilKit
    // decodes both archive carriers as .pen.
    static func restoreBrush(_ stroke: inout PKStroke, tool: InkToolKind, displayColor: ColorRGBA) {
        let type = PencilKitStrokeBridge.inkType(tool)
        let color = PencilKitStrokeBridge.color(displayColor)
        if stroke.ink.inkType != type || !stroke.ink.color.isEqual(color) {
            stroke.ink = PKInk(type, color: color)
        }
    }

    func retainDecoded(_ ids: Set<UUID>) {
        decoded = decoded.filter { ids.contains($0.key) }
    }

    func render(_ item: Entry) -> PKStroke? {
        var stroke: PKStroke
        if let cached = decoded[item.id], cached.0 == item.payload.data {
            stroke = cached.1
        } else {
            guard let drawing = try? PKDrawing(data: item.payload.data), drawing.strokes.count == 1,
                  let original = drawing.strokes.first else { return nil }
            stroke = original
            decoded[item.id] = (item.payload.data, original)
        }
        stroke.transform = stroke.transform.concatenating(item.transform)
        Self.restoreBrush(&stroke, tool: item.tool, displayColor: item.color)
        if item.width != item.payload.width && item.payload.width > 0 {
            let factor = CGFloat(item.width / item.payload.width)
            let points = stroke.path.map { point in
                PKStrokePoint(location: point.location, timeOffset: point.timeOffset,
                              size: CGSize(width: point.size.width * factor, height: point.size.height * factor),
                              opacity: point.opacity, force: point.force, azimuth: point.azimuth, altitude: point.altitude,
                              secondaryScale: point.secondaryScale)
            }
            stroke.path = PKStrokePath(controlPoints: points, creationDate: stroke.path.creationDate)
        }
        return stroke
    }

    // Move only published entries into the document projection when a
    // guide hides the input canvas. Never read the provisional freehand path.
    func guideBackground() -> PKDrawing? {
        guard liveCount > 0, !separateLasso else { return nil }
        let paths = entries.compactMap { render($0) }
        guard paths.count == entries.count else { return nil }
        return PKDrawing(strokes: paths)
    }

    /// Register a live stroke already on the PKCanvasView. No redraw on lift.
    func adopted(_ s: InkStroke, renderer: MetalInkRenderer) {
        guard let item = entry(s, renderer: renderer) else { return }
        previewMatchesEntries = false
        liveCount += 1
        entries.append(item)
        ids.insert(s.id)
    }

    // The pen may have prefetched strokes outside the eraser's viewport.
    // Ignore omissions only if they still exist outside the visible rect.
    private func matchesVisibleBatch(_ next: [Entry], index: SpatialStrokeIndex?, visible: RectD) -> Bool {
        guard let index, liveCount > 0, next.count < entries.count else { return false }
        let visibleIDs = Set(next.map { $0.id })
        guard entries.suffix(liveCount).allSatisfy({ visibleIDs.contains($0.id) }) else { return false }
        for old in entries where !visibleIDs.contains(old.id) {
            guard let stroke = index.stroke(for: old.id), !stroke.bounds.intersects(visible) else { return false }
        }
        return entries.lazy.filter { visibleIDs.contains($0.id) }.elementsEqual(next)
    }

    func drawingIfChanged(_ strokes: [InkStroke], renderer: MetalInkRenderer, force: Bool,
                          erasing: Bool, heldIndex: SpatialStrokeIndex?, visible: RectD) -> (base: PKDrawing?, selection: PKDrawing?,
                                             eraseInput: PKDrawing?, installPreview: Bool)? {
        var next = strokes.compactMap { entry($0, renderer: renderer) }
        if next.contains(where: { $0.tool == .highlighter }) {
            let markers = next.filter { $0.tool == .highlighter }
            let pens = next.filter { $0.tool != .highlighter }
            next = renderer.isHighlighterBehindText ? markers + pens : pens + markers
        }
        let unchanged = next == entries
        guard force || !unchanged else { return nil }
        // The original view already displays exactly these paths. Prepare
        // editable copies as usual without also drawing them into the bitmap.
        // The preview alone stays invalid until the held view is retired.
        let keepLive = erasing && heldIndex != nil &&
            (unchanged || matchesVisibleBatch(next, index: heldIndex, visible: visible))
        // Compare every entry (including transforms, colors and order).
        // Rebuild the editable copy, but retain the exact live whole-erase
        // preview when the final document matches it.
        let alreadyVisible = erasing && stagedSurvivors == next
        stagedSurvivors = nil
        let installPreview = !keepLive && !alreadyVisible && (!unchanged || !previewMatchesEntries)
        var eraseInput: [PKStroke] = []
        if !installPreview && !erasing { return (nil, nil, nil, false) }
        let reuseBase = previewMatchesEntries && !force && separateLasso && !erasing &&
            next.lazy.filter { !$0.movesWithLasso }.elementsEqual(entries.lazy.filter { !$0.movesWithLasso })
        var drawing: [PKStroke] = []
        var selection: [PKStroke] = []
        entries.removeAll(keepingCapacity: true)
        ids.removeAll(keepingCapacity: true)
        for item in next {
            if reuseBase && !item.movesWithLasso {
                entries.append(item)
                ids.insert(item.id)
                continue
            }
            guard let stroke = render(item) else { continue }
            if erasing {
                var projected = stroke
                projected.transform = stroke.transform.concatenating(drawingViewport.inkTransform)
                // Pasted copies may share a date. Assign distinct identities once
                // per visible drawing, before the gesture recognizer starts.
                // A late piece from the previous projection must not share
                // a key with an unrelated stroke at the same array offset.
                let key = Date(timeIntervalSinceReferenceDate: nextEraseKey)
                nextEraseKey += 1
                projected.path = PKStrokePath(controlPoints: Array(stroke.path), creationDate: key)
                eraseInput.append(projected)
            }
            entries.append(item)
            ids.insert(item.id)
            guard installPreview else { continue }
            if item.movesWithLasso { selection.append(stroke) }
            else { drawing.append(stroke) }
        }
        decoded = decoded.filter { ids.contains($0.key) }
        previewMatchesEntries = !keepLive
        liveCount = 0
        return (reuseBase || !installPreview ? nil : PKDrawing(strokes: drawing),
                selection.isEmpty ? nil : PKDrawing(strokes: selection),
                erasing ? PKDrawing(strokes: eraseInput) : nil, installPreview)
    }

}
