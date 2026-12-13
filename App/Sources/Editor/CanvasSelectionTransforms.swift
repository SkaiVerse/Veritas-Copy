import Foundation
import DocumentModel
import InkEngineMath

/// Which alignment operation to run on the current selection.
/// `page*` commands align the whole selection against the current page/canvas
/// bounds; `objects*` commands line elements up against each other;
/// `keyObject*` commands lock one key object in place and align every other
/// selected element to it; the distribute commands spread elements with equal
/// spacing between the first and last element (first/last stay put), or with an
/// exact fixed gap when one is supplied.
public enum SelectionAlignmentCommand: String, CaseIterable {
    case pageLeft
    case pageHCenter
    case pageRight
    case pageTop
    case pageVCenter
    case pageBottom
    case objectsLeft
    case objectsHCenter
    case objectsRight
    case objectsTop
    case objectsVCenter
    case objectsBottom
    case keyObjectLeft
    case keyObjectHCenter
    case keyObjectRight
    case keyObjectTop
    case keyObjectVCenter
    case keyObjectBottom
    case distributeHorizontally
    case distributeVertically

    /// Page commands need a page/canvas anchor rect (hidden on Infinite Canvas).
    public var needsPageAnchor: Bool {
        switch self {
        case .pageLeft, .pageHCenter, .pageRight, .pageTop, .pageVCenter, .pageBottom:
            return true
        default:
            return false
        }
    }

    /// Object alignment needs at least two selected elements.
    public var needsMultipleElements: Bool {
        switch self {
        case .objectsLeft, .objectsHCenter, .objectsRight,
             .objectsTop, .objectsVCenter, .objectsBottom,
             .keyObjectLeft, .keyObjectHCenter, .keyObjectRight,
             .keyObjectTop, .keyObjectVCenter, .keyObjectBottom,
             .distributeHorizontally, .distributeVertically:
            return true
        default:
            return false
        }
    }

    /// Key-object commands anchor on a single locked element.
    public var needsKeyObject: Bool {
        switch self {
        case .keyObjectLeft, .keyObjectHCenter, .keyObjectRight,
             .keyObjectTop, .keyObjectVCenter, .keyObjectBottom:
            return true
        default:
            return false
        }
    }
}

/// Which elements the current lasso/finger selection covers.
public struct CanvasSelectionSets {
    public var strokes: Set<UUID> = []
    public var shapes: Set<UUID> = []
    public var textBoxes: Set<UUID> = []
    public var images: Set<UUID> = []
    public var stickers: Set<UUID> = []
    public var mediaEmbeds: Set<UUID> = []
    public var tapes: Set<UUID> = []
    public var mindMaps: Set<UUID> = []
    public var pins: Set<UUID> = []
    public var tables: Set<UUID> = []
    public var whiteboardPDFPages: Set<UUID> = []

    public init(
        strokes: Set<UUID> = [],
        shapes: Set<UUID> = [],
        textBoxes: Set<UUID> = [],
        images: Set<UUID> = [],
        stickers: Set<UUID> = [],
        mediaEmbeds: Set<UUID> = [],
        tapes: Set<UUID> = [],
        mindMaps: Set<UUID> = [],
        pins: Set<UUID> = [],
        tables: Set<UUID> = [],
        whiteboardPDFPages: Set<UUID> = []
    ) {
        self.strokes = strokes
        self.shapes = shapes
        self.textBoxes = textBoxes
        self.images = images
        self.stickers = stickers
        self.mediaEmbeds = mediaEmbeds
        self.tapes = tapes
        self.mindMaps = mindMaps
        self.pins = pins
        self.tables = tables
        self.whiteboardPDFPages = whiteboardPDFPages
    }

    public var isEmpty: Bool { count == 0 }

    public var count: Int {
        strokes.count + shapes.count + textBoxes.count + images.count +
        stickers.count + mediaEmbeds.count + tapes.count + mindMaps.count +
        pins.count + tables.count + whiteboardPDFPages.count
    }
}

/// Element geometry kinds the transforms operate on.
private enum SelectionElementKind: Int {
    case stroke, shape, textBox, image, sticker, mediaEmbed, tape, mindMap, pin, table, pdfPage
}

private struct SelectionElementRef {
    let kind: SelectionElementKind
    let id: UUID
    let rect: RectD
}

/// Shared translate/scale math for multi-element selections (lasso selection).
/// Both the Alignment tool and the Lasso resize handles apply transforms here so
/// every element kind moves/zooms identically.
public enum CanvasSelectionTransforms {

    // MARK: - Bounds

    /// Union rect of every selected element, or nil when nothing is selected.
    public static func selectionBounds(of doc: VeritasDocument, selection: CanvasSelectionSets) -> RectD? {
        let refs = elementRefs(of: doc, selection: selection)
        guard let first = refs.first?.rect else { return nil }
        var u = first
        for r in refs.dropFirst() { u = u.union(r.rect) }
        return u
    }

    /// IDs and rects of all selected elements (ordered smallest-area-last so
    /// overlays / hit-testers can put smaller nested items on top).
    public static func selectedElementRects(of doc: VeritasDocument, selection: CanvasSelectionSets) -> [(id: UUID, rect: RectD)] {
        elementRefs(of: doc, selection: selection).map { ($0.id, $0.rect) }
    }

    /// Bounding rect of a specific selected element (e.g. locked Key Object).
    public static func rectForSelectedElement(id: UUID, in doc: VeritasDocument, selection: CanvasSelectionSets) -> RectD? {
        elementRefs(of: doc, selection: selection).first(where: { $0.id == id })?.rect
    }

    /// Hit-tests all selected elements at `point`, preferring smaller enclosed
    /// items first (so small objects inside larger containers remain clickable).
    public static func hitTestSelectedElement(
        at point: Vec2,
        in doc: VeritasDocument,
        selection: CanvasSelectionSets,
        tolerance: Double = 10.0
    ) -> UUID? {
        let refs = elementRefs(of: doc, selection: selection)
        let matches = refs.reversed().filter {
            $0.rect.insetBy(dx: -tolerance, dy: -tolerance).contains(point)
        }
        return matches.min(by: {
            ($0.rect.width * $0.rect.height) < ($1.rect.width * $1.rect.height)
        })?.id
    }

    private static func elementRefs(of doc: VeritasDocument, selection: CanvasSelectionSets) -> [SelectionElementRef] {
        var refs: [SelectionElementRef] = []
        refs.reserveCapacity(selection.count)
        if !selection.strokes.isEmpty {
            for s in doc.strokes where selection.strokes.contains(s.id) {
                refs.append(SelectionElementRef(kind: .stroke, id: s.id, rect: s.bounds))
            }
        }
        if !selection.shapes.isEmpty {
            for s in doc.shapes where selection.shapes.contains(s.id) {
                refs.append(SelectionElementRef(kind: .shape, id: s.id, rect: s.rect))
            }
        }
        if !selection.textBoxes.isEmpty {
            for b in doc.textBoxes where selection.textBoxes.contains(b.id) {
                refs.append(SelectionElementRef(kind: .textBox, id: b.id, rect: b.rect))
            }
        }
        if !selection.images.isEmpty {
            for im in doc.images where selection.images.contains(im.id) {
                refs.append(SelectionElementRef(kind: .image, id: im.id, rect: im.rect))
            }
        }
        if !selection.stickers.isEmpty {
            for st in doc.stickers where selection.stickers.contains(st.id) {
                refs.append(SelectionElementRef(kind: .sticker, id: st.id, rect: st.rect))
            }
        }
        if !selection.mediaEmbeds.isEmpty {
            for m in doc.mediaEmbeds where selection.mediaEmbeds.contains(m.id) {
                refs.append(SelectionElementRef(kind: .mediaEmbed, id: m.id, rect: m.rect))
            }
        }
        if !selection.tapes.isEmpty {
            for t in doc.tapes where selection.tapes.contains(t.id) {
                refs.append(SelectionElementRef(kind: .tape, id: t.id, rect: tapeBoundingRect(t)))
            }
        }
        if !selection.mindMaps.isEmpty {
            for mm in doc.mindMaps where selection.mindMaps.contains(mm.id) {
                refs.append(SelectionElementRef(kind: .mindMap, id: mm.id, rect: mindMapBoundingRect(mm)))
            }
        }
        if !selection.pins.isEmpty {
            for p in doc.pins where selection.pins.contains(p.id) {
                refs.append(SelectionElementRef(kind: .pin, id: p.id, rect: pinBoundingRect(p)))
            }
        }
        if !selection.tables.isEmpty {
            for t in doc.tables where selection.tables.contains(t.id) {
                refs.append(SelectionElementRef(kind: .table, id: t.id, rect: t.rect))
            }
        }
        if !selection.whiteboardPDFPages.isEmpty {
            for pg in doc.pages where selection.whiteboardPDFPages.contains(pg.id) {
                refs.append(SelectionElementRef(
                    kind: .pdfPage,
                    id: pg.id,
                    rect: RectD(x: pg.originX ?? 0.0, y: pg.originY ?? 0.0, width: pg.width, height: pg.height)
                ))
            }
        }
        return refs
    }

    // MARK: - Alignment (translate only)

    /// Applies an alignment command by translating the selected elements.
    /// Returns `true` when the document changed.
    ///
    /// - Parameters:
    ///   - keyObjectID: Explicit key object for the `keyObject*` commands. When
    ///     nil the largest selected element acts as the key object.
    ///   - fixedSpacing: Optional exact gap (points) for the distribute
    ///     commands. Nil equalizes the gaps between the first and last object.
    @discardableResult
    public static func align(
        _ command: SelectionAlignmentCommand,
        to doc: inout VeritasDocument,
        selection: CanvasSelectionSets,
        pageRect: RectD?,
        keyObjectID: UUID? = nil,
        fixedSpacing: Double? = nil,
        pageIndexForPoint: ((Vec2) -> Int)? = nil
    ) -> Bool {
        guard !selection.isEmpty else { return false }
        if command.needsPageAnchor && pageRect == nil { return false }
        let refs = elementRefs(of: doc, selection: selection)
        guard !refs.isEmpty else { return false }

        var bbox = refs[0].rect
        for r in refs.dropFirst() { bbox = r.rect.union(bbox) }

        var deltas: [UUID: Vec2] = [:]

        func setDelta(_ ref: SelectionElementRef, _ dx: Double, _ dy: Double) {
            guard dx != 0 || dy != 0 else { return }
            deltas[ref.id] = Vec2(dx, dy)
        }

        if command.needsPageAnchor, let page = pageRect {
            // Group moves as one unit: identical delta for every element.
            let dx: Double
            let dy: Double
            switch command {
            case .pageLeft: dx = page.x - bbox.x; dy = 0
            case .pageHCenter: dx = page.midX - bbox.midX; dy = 0
            case .pageRight: dx = page.maxX - bbox.maxX; dy = 0
            case .pageTop: dx = 0; dy = page.y - bbox.y
            case .pageVCenter: dx = 0; dy = page.midY - bbox.midY
            case .pageBottom: dx = 0; dy = page.maxY - bbox.maxY
            default: return false
            }
            if dx == 0, dy == 0 { return false }
            for r in refs { deltas[r.id] = Vec2(dx, dy) }
        } else if command.needsKeyObject {
            // Key-object alignment: the key element stays put and every other
            // selected element lines up against its edges/centers.
            guard refs.count >= 2 else { return false }
            let key: SelectionElementRef
            if let keyObjectID, let explicitKey = refs.first(where: { $0.id == keyObjectID }) {
                key = explicitKey
            } else if let largest = refs.max(by: { lhs, rhs in
                lhs.rect.width * lhs.rect.height < rhs.rect.width * rhs.rect.height
            }) {
                // No explicit key: the largest object is the natural visual
                // anchor, so it stays locked while the rest align to it.
                key = largest
            } else {
                return false
            }
            let anchor = key.rect
            for r in refs where r.id != key.id {
                switch command {
                case .keyObjectLeft: setDelta(r, anchor.x - r.rect.x, 0)
                case .keyObjectHCenter: setDelta(r, anchor.midX - r.rect.midX, 0)
                case .keyObjectRight: setDelta(r, anchor.maxX - r.rect.maxX, 0)
                case .keyObjectTop: setDelta(r, 0, anchor.y - r.rect.y)
                case .keyObjectVCenter: setDelta(r, 0, anchor.midY - r.rect.midY)
                case .keyObjectBottom: setDelta(r, 0, anchor.maxY - r.rect.maxY)
                default: break
                }
            }
        } else if command.isDistributeCommand {
            let horizontal = (command == .distributeHorizontally)
            let fixedGap = fixedSpacing.map { max(0, $0) }
            guard refs.count >= (fixedGap == nil ? 3 : 2) else { return false }
            // First/last stay fixed for equal-gap distribution; a fixed gap
            // anchors on the first element and lays the rest out from there.
            let sorted = refs.sorted {
                horizontal ? $0.rect.x < $1.rect.x : $0.rect.y < $1.rect.y
            }
            let first = sorted.first!

            if let gapValue = fixedGap {
                var cursor = horizontal ? first.rect.maxX : first.rect.maxY
                for r in sorted.dropFirst() {
                    let size = horizontal ? r.rect.width : r.rect.height
                    let target = cursor + gapValue
                    if horizontal {
                        setDelta(r, target - r.rect.x, 0)
                    } else {
                        setDelta(r, 0, target - r.rect.y)
                    }
                    cursor = target + size
                }
            } else {
                let last = sorted.last!
                let span = horizontal
                    ? (last.rect.maxX - first.rect.x)
                    : (last.rect.maxY - first.rect.y)
                // Equal gaps consume the span minus every element's own size.
                let allSizes = sorted.reduce(0.0) {
                    horizontal ? $0 + $1.rect.width : $0 + $1.rect.height
                }
                let slotCount = sorted.count - 1
                guard slotCount > 1 else { return false }
                let gap = max(0.0, (span - allSizes) / Double(slotCount))
                var cursor = horizontal ? first.rect.maxX : first.rect.maxY
                for r in sorted.dropFirst().dropLast() {
                    let size = horizontal ? r.rect.width : r.rect.height
                    let target = cursor + gap
                    if horizontal {
                        setDelta(r, target - r.rect.x, 0)
                    } else {
                        setDelta(r, 0, target - r.rect.y)
                    }
                    cursor = target + size
                }
            }
        } else {
            // Object alignment: line each element up against the selection bounds.
            for r in refs {
                switch command {
                case .objectsLeft: setDelta(r, bbox.x - r.rect.x, 0)
                case .objectsHCenter: setDelta(r, bbox.midX - r.rect.midX, 0)
                case .objectsRight: setDelta(r, bbox.maxX - r.rect.maxX, 0)
                case .objectsTop: setDelta(r, 0, bbox.y - r.rect.y)
                case .objectsVCenter: setDelta(r, 0, bbox.midY - r.rect.midY)
                case .objectsBottom: setDelta(r, 0, bbox.maxY - r.rect.maxY)
                default: break
                }
            }
        }

        guard !deltas.isEmpty else { return false }
        applyDeltas(deltas, to: &doc, pageIndexForPoint: pageIndexForPoint)
        return true
    }

    /// Translates every selected element by its own delta.
    private static func applyDeltas(
        _ deltas: [UUID: Vec2],
        to doc: inout VeritasDocument,
        pageIndexForPoint: ((Vec2) -> Int)?
    ) {
        func reassignPage(_ rect: RectD) -> Int? {
            guard let f = pageIndexForPoint else { return nil }
            return f(Vec2(rect.midX, rect.midY))
        }

        if !deltas.isEmpty {
            for i in doc.strokes.indices {
                guard let d = deltas[doc.strokes[i].id] else { continue }
                translateStroke(&doc.strokes[i], d)
                if let pg = reassignPage(doc.strokes[i].bounds) { doc.strokes[i].pageIndex = pg }
            }
            for i in doc.shapes.indices {
                guard let d = deltas[doc.shapes[i].id] else { continue }
                doc.shapes[i].rect.x += d.x
                doc.shapes[i].rect.y += d.y
                if let ls = doc.shapes[i].lineStart { doc.shapes[i].lineStart = ls + d }
                if let le = doc.shapes[i].lineEnd { doc.shapes[i].lineEnd = le + d }
                if let cp = doc.shapes[i].controlPoint { doc.shapes[i].controlPoint = cp + d }
                for eIdx in doc.shapes[i].erasedPaths.indices {
                    doc.shapes[i].erasedPaths[eIdx].points = doc.shapes[i].erasedPaths[eIdx].points.map { $0 + d }
                }
                if let pg = reassignPage(doc.shapes[i].rect) { doc.shapes[i].pageIndex = pg }
            }
            for i in doc.textBoxes.indices {
                guard let d = deltas[doc.textBoxes[i].id] else { continue }
                doc.textBoxes[i].rect.x += d.x
                doc.textBoxes[i].rect.y += d.y
                if let pg = reassignPage(doc.textBoxes[i].rect) { doc.textBoxes[i].pageIndex = pg }
            }
            for i in doc.images.indices {
                guard let d = deltas[doc.images[i].id] else { continue }
                doc.images[i].rect.x += d.x
                doc.images[i].rect.y += d.y
                if let pg = reassignPage(doc.images[i].rect) { doc.images[i].pageIndex = pg }
            }
            for i in doc.stickers.indices {
                guard let d = deltas[doc.stickers[i].id] else { continue }
                doc.stickers[i].rect.x += d.x
                doc.stickers[i].rect.y += d.y
                if let pg = reassignPage(doc.stickers[i].rect) { doc.stickers[i].pageIndex = pg }
            }
            for i in doc.mediaEmbeds.indices {
                guard let d = deltas[doc.mediaEmbeds[i].id] else { continue }
                doc.mediaEmbeds[i].rect.x += d.x
                doc.mediaEmbeds[i].rect.y += d.y
                if let pg = reassignPage(doc.mediaEmbeds[i].rect) { doc.mediaEmbeds[i].pageIndex = pg }
            }
            for i in doc.tapes.indices {
                guard let d = deltas[doc.tapes[i].id] else { continue }
                doc.tapes[i].start = doc.tapes[i].start + d
                doc.tapes[i].end = doc.tapes[i].end + d
                doc.tapes[i].points = doc.tapes[i].points.map { $0 + d }
                if let pg = reassignPage(tapeBoundingRect(doc.tapes[i])) { doc.tapes[i].pageIndex = pg }
            }
            for i in doc.mindMaps.indices {
                guard let d = deltas[doc.mindMaps[i].id] else { continue }
                for n in doc.mindMaps[i].nodes.indices {
                    doc.mindMaps[i].nodes[n].position = doc.mindMaps[i].nodes[n].position + d
                }
            }
            for i in doc.pins.indices {
                guard let d = deltas[doc.pins[i].id] else { continue }
                doc.pins[i].position = doc.pins[i].position + d
                if let pg = reassignPage(pinBoundingRect(doc.pins[i])) { doc.pins[i].pageIndex = pg }
            }
            for i in doc.tables.indices {
                guard let d = deltas[doc.tables[i].id] else { continue }
                doc.tables[i].rect.x += d.x
                doc.tables[i].rect.y += d.y
                if let pg = reassignPage(doc.tables[i].rect) { doc.tables[i].pageIndex = pg }
            }
            if doc.layoutMode == .whiteboard {
                for i in doc.pages.indices {
                    guard let d = deltas[doc.pages[i].id] else { continue }
                    doc.pages[i].originX = (doc.pages[i].originX ?? 0.0) + d.x
                    doc.pages[i].originY = (doc.pages[i].originY ?? 0.0) + d.y
                }
            }
        }
    }

    private static func translateStroke(_ stroke: inout InkStroke, _ d: Vec2) {
        for j in stroke.segments.indices {
            stroke.segments[j].p0 = stroke.segments[j].p0 + d
            stroke.segments[j].cp1 = stroke.segments[j].cp1 + d
            stroke.segments[j].cp2 = stroke.segments[j].cp2 + d
            stroke.segments[j].p1 = stroke.segments[j].p1 + d
        }
        // Exact translation: bounds move with the segments.
        stroke.bounds.x += d.x
        stroke.bounds.y += d.y
    }

    // MARK: - Scale (lasso resize)

    /// Base geometry of the selected elements captured at resize start.
    public struct ScaleSnapshot {
        public var strokes: [InkStroke] = []
        public var shapes: [ShapeObject] = []
        public var textBoxes: [NoteTextBox] = []
        public var images: [VeritasImageObject] = []
        public var stickers: [StickerObject] = []
        public var mediaEmbeds: [MediaEmbedObject] = []
        public var tapes: [TapeStrip] = []
        public var tables: [VeritasTableObject] = []
        public var pages: [VeritasPage] = []

        public var isEmpty: Bool {
            strokes.isEmpty && shapes.isEmpty && textBoxes.isEmpty &&
            images.isEmpty && stickers.isEmpty && mediaEmbeds.isEmpty &&
            tapes.isEmpty && tables.isEmpty && pages.isEmpty
        }

        public init() {}
    }

    public static func captureScaleSnapshot(of doc: VeritasDocument, selection: CanvasSelectionSets) -> ScaleSnapshot {
        var snap = ScaleSnapshot()

        if !selection.strokes.isEmpty {
            snap.strokes = doc.strokes.filter { selection.strokes.contains($0.id) }
        }
        if !selection.shapes.isEmpty {
            snap.shapes = doc.shapes.filter { selection.shapes.contains($0.id) }
        }
        if !selection.textBoxes.isEmpty {
            snap.textBoxes = doc.textBoxes.filter { selection.textBoxes.contains($0.id) }
        }
        if !selection.images.isEmpty {
            snap.images = doc.images.filter { selection.images.contains($0.id) }
        }
        if !selection.stickers.isEmpty {
            snap.stickers = doc.stickers.filter { selection.stickers.contains($0.id) }
        }
        if !selection.mediaEmbeds.isEmpty {
            snap.mediaEmbeds = doc.mediaEmbeds.filter { selection.mediaEmbeds.contains($0.id) }
        }
        if !selection.tapes.isEmpty {
            snap.tapes = doc.tapes.filter { selection.tapes.contains($0.id) }
        }
        if !selection.tables.isEmpty {
            snap.tables = doc.tables.filter { selection.tables.contains($0.id) }
        }
        if !selection.whiteboardPDFPages.isEmpty {
            snap.pages = doc.pages.filter { selection.whiteboardPDFPages.contains($0.id) }
        }
        return snap
    }

    /// Scales every captured element about `anchor` by (`scaleX`, `scaleY`) and
    /// writes the result into the document (matched by element id).
    public static func applyScale(
        _ snapshot: ScaleSnapshot,
        scaleX: Double,
        scaleY: Double,
        anchor: Vec2,
        into doc: inout VeritasDocument,
        pageIndexForPoint: ((Vec2) -> Int)? = nil
    ) {
        func map(_ p: Vec2) -> Vec2 {
            Vec2(anchor.x + (p.x - anchor.x) * scaleX, anchor.y + (p.y - anchor.y) * scaleY)
        }
        func map(_ r: RectD) -> RectD {
            let tl = map(Vec2(r.x, r.y))
            let br = map(Vec2(r.maxX, r.maxY))
            return RectD(
                x: min(tl.x, br.x),
                y: min(tl.y, br.y),
                width: abs(br.x - tl.x),
                height: abs(br.y - tl.y)
            )
        }
        func reassignPage(_ rect: RectD) -> Int? {
            guard let f = pageIndexForPoint else { return nil }
            return f(Vec2(rect.midX, rect.midY))
        }

        if !snapshot.strokes.isEmpty {
            let byID = Dictionary(uniqueKeysWithValues: snapshot.strokes.map { ($0.id, $0) })
            for i in doc.strokes.indices {
                guard let base = byID[doc.strokes[i].id] else { continue }
                var stroke = base
                for j in stroke.segments.indices {
                    stroke.segments[j].p0 = map(stroke.segments[j].p0)
                    stroke.segments[j].cp1 = map(stroke.segments[j].cp1)
                    stroke.segments[j].cp2 = map(stroke.segments[j].cp2)
                    stroke.segments[j].p1 = map(stroke.segments[j].p1)
                }
                stroke.bounds = map(base.bounds)
                doc.strokes[i] = stroke
                if let pg = reassignPage(stroke.bounds) { doc.strokes[i].pageIndex = pg }
            }
        }
        if !snapshot.shapes.isEmpty {
            let byID = Dictionary(uniqueKeysWithValues: snapshot.shapes.map { ($0.id, $0) })
            for i in doc.shapes.indices {
                guard let base = byID[doc.shapes[i].id] else { continue }
                var shape = base
                shape.rect = map(base.rect)
                if let ls = base.lineStart { shape.lineStart = map(ls) }
                if let le = base.lineEnd { shape.lineEnd = map(le) }
                if let cp = base.controlPoint { shape.controlPoint = map(cp) }
                for eIdx in shape.erasedPaths.indices {
                    shape.erasedPaths[eIdx].points = shape.erasedPaths[eIdx].points.map { map($0) }
                }
                doc.shapes[i] = shape
                if let pg = reassignPage(shape.rect) { doc.shapes[i].pageIndex = pg }
            }
        }
        if !snapshot.textBoxes.isEmpty {
            let byID = Dictionary(uniqueKeysWithValues: snapshot.textBoxes.map { ($0.id, $0) })
            for i in doc.textBoxes.indices {
                guard let base = byID[doc.textBoxes[i].id] else { continue }
                doc.textBoxes[i].rect = map(base.rect)
                if let pg = reassignPage(doc.textBoxes[i].rect) { doc.textBoxes[i].pageIndex = pg }
            }
        }
        if !snapshot.images.isEmpty {
            let byID = Dictionary(uniqueKeysWithValues: snapshot.images.map { ($0.id, $0) })
            for i in doc.images.indices {
                guard let base = byID[doc.images[i].id] else { continue }
                doc.images[i].rect = map(base.rect)
                if let pg = reassignPage(doc.images[i].rect) { doc.images[i].pageIndex = pg }
            }
        }
        if !snapshot.stickers.isEmpty {
            let byID = Dictionary(uniqueKeysWithValues: snapshot.stickers.map { ($0.id, $0) })
            for i in doc.stickers.indices {
                guard let base = byID[doc.stickers[i].id] else { continue }
                doc.stickers[i].rect = map(base.rect)
                if let pg = reassignPage(doc.stickers[i].rect) { doc.stickers[i].pageIndex = pg }
            }
        }
        if !snapshot.mediaEmbeds.isEmpty {
            let byID = Dictionary(uniqueKeysWithValues: snapshot.mediaEmbeds.map { ($0.id, $0) })
            for i in doc.mediaEmbeds.indices {
                guard let base = byID[doc.mediaEmbeds[i].id] else { continue }
                doc.mediaEmbeds[i].rect = map(base.rect)
                if let pg = reassignPage(doc.mediaEmbeds[i].rect) { doc.mediaEmbeds[i].pageIndex = pg }
            }
        }
        if !snapshot.tapes.isEmpty {
            let byID = Dictionary(uniqueKeysWithValues: snapshot.tapes.map { ($0.id, $0) })
            for i in doc.tapes.indices {
                guard let base = byID[doc.tapes[i].id] else { continue }
                var tape = base
                tape.start = map(base.start)
                tape.end = map(base.end)
                tape.points = base.points.map { map($0) }
                doc.tapes[i] = tape
                if let pg = reassignPage(tapeBoundingRect(tape)) { doc.tapes[i].pageIndex = pg }
            }
        }
        if !snapshot.tables.isEmpty {
            let byID = Dictionary(uniqueKeysWithValues: snapshot.tables.map { ($0.id, $0) })
            for i in doc.tables.indices {
                guard let base = byID[doc.tables[i].id] else { continue }
                doc.tables[i].rect = map(base.rect)
                if let pg = reassignPage(doc.tables[i].rect) { doc.tables[i].pageIndex = pg }
            }
        }
        if !snapshot.pages.isEmpty {
            let byID = Dictionary(uniqueKeysWithValues: snapshot.pages.map { ($0.id, $0) })
            for i in doc.pages.indices {
                guard let base = byID[doc.pages[i].id] else { continue }
                let baseRect = RectD(
                    x: base.originX ?? 0.0,
                    y: base.originY ?? 0.0,
                    width: base.width,
                    height: base.height
                )
                let scaled = map(baseRect)
                doc.pages[i].originX = scaled.x
                doc.pages[i].originY = scaled.y
                doc.pages[i].width = max(1.0, scaled.width)
                doc.pages[i].height = max(1.0, scaled.height)
            }
        }
    }

    // MARK: - Geometry helpers

    public static func tapeBoundingRect(_ tape: TapeStrip) -> RectD {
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

    public static func mindMapBoundingRect(_ map: VeritasMindMapObject) -> RectD {
        guard !map.nodes.isEmpty else { return .zero }
        var u = RectD(x: map.nodes[0].position.x - 62, y: map.nodes[0].position.y - 22, width: 124, height: 44)
        for node in map.nodes.dropFirst() {
            u = u.union(RectD(x: node.position.x - 62, y: node.position.y - 22, width: 124, height: 44))
        }
        return u
    }

    public static func pinBoundingRect(_ pin: VeritasPinObject) -> RectD {
        RectD(x: pin.position.x - 20, y: pin.position.y - 20, width: 40, height: 40)
    }

    // MARK: - Group / Ungroup Helpers

    public static func distinctGroupIDs(in doc: VeritasDocument, selection: CanvasSelectionSets) -> Set<UUID> {
        var ids = Set<UUID>()
        for el in doc.strokes where selection.strokes.contains(el.id) { if let g = el.groupID { ids.insert(g) } }
        for el in doc.shapes where selection.shapes.contains(el.id) { if let g = el.groupID { ids.insert(g) } }
        for el in doc.textBoxes where selection.textBoxes.contains(el.id) { if let g = el.groupID { ids.insert(g) } }
        for el in doc.images where selection.images.contains(el.id) { if let g = el.groupID { ids.insert(g) } }
        for el in doc.stickers where selection.stickers.contains(el.id) { if let g = el.groupID { ids.insert(g) } }
        for el in doc.mediaEmbeds where selection.mediaEmbeds.contains(el.id) { if let g = el.groupID { ids.insert(g) } }
        for el in doc.tapes where selection.tapes.contains(el.id) { if let g = el.groupID { ids.insert(g) } }
        for el in doc.mindMaps where selection.mindMaps.contains(el.id) { if let g = el.groupID { ids.insert(g) } }
        for el in doc.pins where selection.pins.contains(el.id) { if let g = el.groupID { ids.insert(g) } }
        for el in doc.tables where selection.tables.contains(el.id) { if let g = el.groupID { ids.insert(g) } }
        for el in doc.pages where selection.whiteboardPDFPages.contains(el.id) { if let g = el.groupID { ids.insert(g) } }
        return ids
    }

    public static func allElementsInSelectionShareSingleGroup(in doc: VeritasDocument, selection: CanvasSelectionSets) -> Bool {
        guard selection.count >= 2 else { return false }
        var sharedGroup: UUID? = nil
        var checked = 0
        func visit(_ gid: UUID?) -> Bool {
            guard let gid else { return false }
            checked += 1
            if let existing = sharedGroup { return existing == gid }
            sharedGroup = gid
            return true
        }
        for el in doc.strokes where selection.strokes.contains(el.id) { if !visit(el.groupID) { return false } }
        for el in doc.shapes where selection.shapes.contains(el.id) { if !visit(el.groupID) { return false } }
        for el in doc.textBoxes where selection.textBoxes.contains(el.id) { if !visit(el.groupID) { return false } }
        for el in doc.images where selection.images.contains(el.id) { if !visit(el.groupID) { return false } }
        for el in doc.stickers where selection.stickers.contains(el.id) { if !visit(el.groupID) { return false } }
        for el in doc.mediaEmbeds where selection.mediaEmbeds.contains(el.id) { if !visit(el.groupID) { return false } }
        for el in doc.tapes where selection.tapes.contains(el.id) { if !visit(el.groupID) { return false } }
        for el in doc.mindMaps where selection.mindMaps.contains(el.id) { if !visit(el.groupID) { return false } }
        for el in doc.pins where selection.pins.contains(el.id) { if !visit(el.groupID) { return false } }
        for el in doc.tables where selection.tables.contains(el.id) { if !visit(el.groupID) { return false } }
        for el in doc.pages where selection.whiteboardPDFPages.contains(el.id) { if !visit(el.groupID) { return false } }
        return checked == selection.count && sharedGroup != nil
    }

    public static func selectionForGroupIDs(_ groupIDs: Set<UUID>, in doc: VeritasDocument) -> CanvasSelectionSets {
        guard !groupIDs.isEmpty else { return CanvasSelectionSets() }
        return CanvasSelectionSets(
            strokes: Set(doc.strokes.filter { $0.groupID.map { groupIDs.contains($0) } == true }.map(\.id)),
            shapes: Set(doc.shapes.filter { !$0.isLocked && $0.groupID.map { groupIDs.contains($0) } == true }.map(\.id)),
            textBoxes: Set(doc.textBoxes.filter { !$0.isLocked && $0.groupID.map { groupIDs.contains($0) } == true }.map(\.id)),
            images: Set(doc.images.filter { $0.groupID.map { groupIDs.contains($0) } == true }.map(\.id)),
            stickers: Set(doc.stickers.filter { !$0.isLocked && $0.groupID.map { groupIDs.contains($0) } == true }.map(\.id)),
            mediaEmbeds: Set(doc.mediaEmbeds.filter { !$0.isLocked && $0.groupID.map { groupIDs.contains($0) } == true }.map(\.id)),
            tapes: Set(doc.tapes.filter { $0.groupID.map { groupIDs.contains($0) } == true }.map(\.id)),
            mindMaps: Set(doc.mindMaps.filter { !$0.isLocked && $0.groupID.map { groupIDs.contains($0) } == true }.map(\.id)),
            pins: Set(doc.pins.filter { $0.groupID.map { groupIDs.contains($0) } == true }.map(\.id)),
            tables: Set(doc.tables.filter { !$0.isLocked && $0.groupID.map { groupIDs.contains($0) } == true }.map(\.id)),
            whiteboardPDFPages: doc.layoutMode == .whiteboard
                ? Set(doc.pages.filter { $0.pdfAssetFilename != nil && $0.groupID.map { groupIDs.contains($0) } == true }.map(\.id))
                : []
        )
    }

    public static func expandedSelectionByGroups(in doc: VeritasDocument, selection: CanvasSelectionSets) -> CanvasSelectionSets {
        let gIDs = distinctGroupIDs(in: doc, selection: selection)
        guard !gIDs.isEmpty else { return selection }
        let groupMembers = selectionForGroupIDs(gIDs, in: doc)
        return CanvasSelectionSets(
            strokes: selection.strokes.union(groupMembers.strokes),
            shapes: selection.shapes.union(groupMembers.shapes),
            textBoxes: selection.textBoxes.union(groupMembers.textBoxes),
            images: selection.images.union(groupMembers.images),
            stickers: selection.stickers.union(groupMembers.stickers),
            mediaEmbeds: selection.mediaEmbeds.union(groupMembers.mediaEmbeds),
            tapes: selection.tapes.union(groupMembers.tapes),
            mindMaps: selection.mindMaps.union(groupMembers.mindMaps),
            pins: selection.pins.union(groupMembers.pins),
            tables: selection.tables.union(groupMembers.tables),
            whiteboardPDFPages: selection.whiteboardPDFPages.union(groupMembers.whiteboardPDFPages)
        )
    }

    public static func assignGroupID(_ groupID: UUID?, to selection: CanvasSelectionSets, in doc: inout VeritasDocument) {
        for i in doc.strokes.indices where selection.strokes.contains(doc.strokes[i].id) { doc.strokes[i].groupID = groupID }
        for i in doc.shapes.indices where selection.shapes.contains(doc.shapes[i].id) { doc.shapes[i].groupID = groupID }
        for i in doc.textBoxes.indices where selection.textBoxes.contains(doc.textBoxes[i].id) { doc.textBoxes[i].groupID = groupID }
        for i in doc.images.indices where selection.images.contains(doc.images[i].id) { doc.images[i].groupID = groupID }
        for i in doc.stickers.indices where selection.stickers.contains(doc.stickers[i].id) { doc.stickers[i].groupID = groupID }
        for i in doc.mediaEmbeds.indices where selection.mediaEmbeds.contains(doc.mediaEmbeds[i].id) { doc.mediaEmbeds[i].groupID = groupID }
        for i in doc.tapes.indices where selection.tapes.contains(doc.tapes[i].id) { doc.tapes[i].groupID = groupID }
        for i in doc.mindMaps.indices where selection.mindMaps.contains(doc.mindMaps[i].id) { doc.mindMaps[i].groupID = groupID }
        for i in doc.pins.indices where selection.pins.contains(doc.pins[i].id) { doc.pins[i].groupID = groupID }
        for i in doc.tables.indices where selection.tables.contains(doc.tables[i].id) { doc.tables[i].groupID = groupID }
        for i in doc.pages.indices where selection.whiteboardPDFPages.contains(doc.pages[i].id) { doc.pages[i].groupID = groupID }
    }
}

private extension SelectionAlignmentCommand {
    var isDistributeCommand: Bool {
        self == .distributeHorizontally || self == .distributeVertically
    }
}
