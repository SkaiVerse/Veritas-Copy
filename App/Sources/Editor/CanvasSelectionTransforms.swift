import Foundation
import struct SwiftUI.Path
import DocumentModel
import InkEngineMath

/// Which way the Insert Space tool opens a gap.
///
/// `.row` places a horizontal rail and pushes content **down** (a row of space).
/// `.column` places a vertical rail and pushes content **right** (a column of space).
///
/// Column mode is only offered on the Infinite Canvas; Pages notes keep the row-only tool
/// that predates it, reached through the press-and-hold capsule.
public enum InsertSpaceAxis: String, CaseIterable, Sendable {
    case row
    case column

    /// Translation that opens a gap of `delta` along this axis.
    func translation(delta: Double) -> Vec2 {
        switch self {
        case .row: return Vec2(0, delta)
        case .column: return Vec2(delta, 0)
        }
    }

    var isVertical: Bool { self == .column }
}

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
public struct CanvasSelectionSets: Equatable {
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
    let groupID: UUID?
}

private struct AlignUnit {
    let id: UUID
    let rect: RectD
    let memberIDs: [UUID]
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

    /// Live (mid-drag) bounding rect for the current selection.
    ///
    /// Ordinary elements translate uniformly by `translation`, but connector-like shapes
    /// that are part of a chain resolve against their (optionally also moving) targets so
    /// the box hugs the real route and never drifts away from an attached line/arrow while
    /// its connected shapes stay put.
    public static func liveSelectionBounds(
        of doc: VeritasDocument,
        selection: CanvasSelectionSets,
        translation: Vec2,
        overrides: CanvasConnectorLiveOverrides? = nil,
        liveOrthogonalRoute: (id: UUID, points: [Vec2])? = nil,
        liveArrowOverride: (id: UUID, start: Vec2, end: Vec2, control: Vec2?)? = nil,
        rectOverrides: [UUID: RectD] = [:]
    ) -> RectD? {
        let refs = elementRefs(of: doc, selection: selection)
        guard !refs.isEmpty else { return nil }
        func shifted(_ r: RectD) -> RectD {
            RectD(x: r.x + translation.x, y: r.y + translation.y, width: r.width, height: r.height)
        }
        var union: RectD?
        for ref in refs {
            let rect: RectD
            if ref.kind == .shape,
               let s = doc.shapes.first(where: { $0.id == ref.id }),
               s.isConnectorLike,
               s.startAttachment != nil || s.endAttachment != nil {
                rect = resolvedConnectorRect(
                    for: s,
                    in: doc,
                    overrides: overrides,
                    liveOrthogonalRoute: liveOrthogonalRoute,
                    liveArrowOverride: liveArrowOverride
                )
            } else if ref.kind == .shape,
                      let s = doc.shapes.first(where: { $0.id == ref.id }),
                      s.isConnectorLike,
                      let lor = liveOrthogonalRoute, lor.id == s.id, lor.points.count >= 2 {
                let routeRect = RectD.bounding(points: lor.points, padding: max(4.0, s.strokeWidth * 0.6))
                rect = shifted(routeRect)
            } else if let override = rectOverrides[ref.id] {
                rect = shifted(override)
            } else if ref.kind == .shape, let ovShape = overrides?.committedShapeOverrides[ref.id] {
                rect = tightBoundingRect(for: ovShape)
            } else if ref.kind == .textBox, let ovBox = overrides?.committedTextBoxOverrides[ref.id] {
                let rot = doc.textBoxes.first(where: { $0.id == ref.id })?.rotation ?? 0
                rect = ovBox.rotatedBounds(by: rot)
            } else if ref.kind == .image, let ovImg = overrides?.committedImageOverrides[ref.id] {
                let rot = doc.images.first(where: { $0.id == ref.id })?.rotation ?? 0
                rect = ovImg.rotatedBounds(by: rot)
            } else if ref.kind == .sticker, let ovSt = overrides?.committedStickerOverrides[ref.id] {
                let rot = doc.stickers.first(where: { $0.id == ref.id })?.rotation ?? 0
                rect = ovSt.rotatedBounds(by: rot)
            } else if ref.kind == .mediaEmbed, let ovMed = overrides?.committedMediaOverrides[ref.id] {
                let rot = doc.mediaEmbeds.first(where: { $0.id == ref.id })?.rotation ?? 0
                rect = ovMed.rotatedBounds(by: rot)
            } else if ref.kind == .table, let ovTbl = overrides?.committedTableOverrides[ref.id] {
                let rot = doc.tables.first(where: { $0.id == ref.id })?.rotation ?? 0
                rect = ovTbl.rotatedBounds(by: rot)
            } else if ref.kind == .pdfPage, let ovPDF = overrides?.committedWhiteboardPDFOverrides[ref.id] {
                let rot = doc.pages.first(where: { $0.id == ref.id })?.rotation ?? 0
                rect = ovPDF.rotatedBounds(by: rot)
            } else {
                rect = shifted(ref.rect)
            }
            union = union.map { $0.union(rect) } ?? rect
        }
        return union
    }

    /// Tight route rect of a chained connector after resolving its attachments (including
    /// a live midpoint slide or endpoint/anchor drag that has not been committed yet).
    private static func resolvedConnectorRect(
        for shape: ShapeObject,
        in doc: VeritasDocument,
        overrides: CanvasConnectorLiveOverrides?,
        liveOrthogonalRoute: (id: UUID, points: [Vec2])?,
        liveArrowOverride: (id: UUID, start: Vec2, end: Vec2, control: Vec2?)?
    ) -> RectD {
        if let lor = liveOrthogonalRoute, lor.id == shape.id, lor.points.count >= 2 {
            return RectD.bounding(points: lor.points, padding: max(4.0, shape.strokeWidth * 0.6))
        }
        if let arrow = liveArrowOverride, arrow.id == shape.id {
            if shape.kind == .orthogonalArrow {
                let oldRoute = UniversalConnectorHelper.orthogonalRoute(for: shape)
                let route = OrthogonalConnectorRouter.reorthogonalizedRoute(
                    oldRoute: oldRoute,
                    newStart: arrow.start,
                    newEnd: arrow.end
                ) ?? UniversalConnectorHelper.reroutedOrthogonal(for: shape, newStart: arrow.start, newEnd: arrow.end)
                return RectD.bounding(points: route, padding: max(4.0, shape.strokeWidth * 0.6))
            }
            return UniversalConnectorHelper.arrowBoundingRect(start: arrow.start, end: arrow.end, control: arrow.control)
        }
        let resolved = UniversalConnectorHelper.resolvedEndpoints(for: shape, in: doc, overrides: overrides)
        if shape.kind == .orthogonalArrow {
            let route = UniversalConnectorHelper.reroutedOrthogonal(
                for: shape,
                newStart: resolved.start,
                newEnd: resolved.end
            )
            return RectD.bounding(points: route, padding: max(4.0, shape.strokeWidth * 0.6))
        }
        return UniversalConnectorHelper.arrowBoundingRect(
            start: resolved.start,
            end: resolved.end,
            control: resolved.control
        )
    }

    /// IDs and rects of all selected elements (ordered smallest-area-last so
    /// overlays / hit-testers can put smaller nested items on top).
    public static func selectedElementRects(of doc: VeritasDocument, selection: CanvasSelectionSets) -> [(id: UUID, rect: RectD)] {
        elementRefs(of: doc, selection: selection).map { ($0.id, $0.rect) }
    }

    /// Bounding rect of a specific selected element (or its entire composite
    /// group when grouped, e.g. for highlighting a locked Key Object).
    public static func rectForSelectedElement(id: UUID, in doc: VeritasDocument, selection: CanvasSelectionSets) -> RectD? {
        let refs = elementRefs(of: doc, selection: selection)
        if let hit = refs.first(where: { $0.id == id }) {
            if let gid = hit.groupID {
                let members = refs.filter { $0.groupID == gid }
                if var u = members.first?.rect {
                    for m in members.dropFirst() { u = u.union(m.rect) }
                    return u
                }
            }
            return hit.rect
        }
        return alignUnits(from: refs).first(where: { $0.id == id || $0.memberIDs.contains(id) })?.rect
    }

    /// Number of independent alignment units in `selection` (elements sharing a
    /// `groupID` count as 1 unit).
    public static func alignmentUnitCount(in doc: VeritasDocument, selection: CanvasSelectionSets) -> Int {
        guard !selection.isEmpty else { return 0 }
        return alignUnits(from: elementRefs(of: doc, selection: selection)).count
    }

    private static func alignUnits(from refs: [SelectionElementRef]) -> [AlignUnit] {
        var ungrouped: [AlignUnit] = []
        var groupedOrder: [UUID] = []
        var groupedRects: [UUID: RectD] = [:]
        var groupedIDs: [UUID: [UUID]] = [:]
        for ref in refs {
            if let gid = ref.groupID {
                if let existing = groupedRects[gid] {
                    groupedRects[gid] = existing.union(ref.rect)
                    groupedIDs[gid, default: []].append(ref.id)
                } else {
                    groupedOrder.append(gid)
                    groupedRects[gid] = ref.rect
                    groupedIDs[gid] = [ref.id]
                }
            } else {
                ungrouped.append(AlignUnit(id: ref.id, rect: ref.rect, memberIDs: [ref.id]))
            }
        }
        var units = ungrouped
        units.reserveCapacity(ungrouped.count + groupedOrder.count)
        for gid in groupedOrder {
            if let rect = groupedRects[gid], let ids = groupedIDs[gid] {
                units.append(AlignUnit(id: gid, rect: rect, memberIDs: ids))
            }
        }
        return units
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
                refs.append(SelectionElementRef(kind: .stroke, id: s.id, rect: s.bounds, groupID: s.groupID))
            }
        }
        if !selection.shapes.isEmpty {
            for s in doc.shapes where selection.shapes.contains(s.id) {
                refs.append(SelectionElementRef(kind: .shape, id: s.id, rect: tightBoundingRect(for: s), groupID: s.groupID))
            }
        }
        if !selection.textBoxes.isEmpty {
            for b in doc.textBoxes where selection.textBoxes.contains(b.id) {
                // Selection bounds use the rotated AABB so a rotated (e.g. sticker-attached) text
                // box stays fully enclosed and selectable.
                refs.append(SelectionElementRef(kind: .textBox, id: b.id, rect: b.rect.rotatedBounds(by: b.rotation), groupID: b.groupID))
            }
        }
        if !selection.images.isEmpty {
            for im in doc.images where selection.images.contains(im.id) {
                refs.append(SelectionElementRef(kind: .image, id: im.id, rect: im.rect.rotatedBounds(by: im.rotation), groupID: im.groupID))
            }
        }
        if !selection.stickers.isEmpty {
            for st in doc.stickers where selection.stickers.contains(st.id) {
                refs.append(SelectionElementRef(kind: .sticker, id: st.id, rect: st.rect.rotatedBounds(by: st.rotation), groupID: st.groupID))
            }
        }
        if !selection.mediaEmbeds.isEmpty {
            for m in doc.mediaEmbeds where selection.mediaEmbeds.contains(m.id) {
                refs.append(SelectionElementRef(kind: .mediaEmbed, id: m.id, rect: m.rect.rotatedBounds(by: m.rotation), groupID: m.groupID))
            }
        }
        if !selection.tapes.isEmpty {
            for t in doc.tapes where selection.tapes.contains(t.id) {
                refs.append(SelectionElementRef(kind: .tape, id: t.id, rect: tapeBoundingRect(t), groupID: t.groupID))
            }
        }
        if !selection.mindMaps.isEmpty {
            for mm in doc.mindMaps where selection.mindMaps.contains(mm.id) {
                refs.append(SelectionElementRef(kind: .mindMap, id: mm.id, rect: mindMapBoundingRect(mm), groupID: mm.groupID))
            }
        }
        if !selection.pins.isEmpty {
            for p in doc.pins where selection.pins.contains(p.id) {
                refs.append(SelectionElementRef(kind: .pin, id: p.id, rect: pinBoundingRect(p), groupID: p.groupID))
            }
        }
        if !selection.tables.isEmpty {
            for t in doc.tables where selection.tables.contains(t.id) {
                refs.append(SelectionElementRef(kind: .table, id: t.id, rect: t.rect.rotatedBounds(by: t.rotation), groupID: t.groupID))
            }
        }
        if !selection.whiteboardPDFPages.isEmpty {
            for pg in doc.pages where selection.whiteboardPDFPages.contains(pg.id) {
                let r = RectD(x: pg.originX ?? 0.0, y: pg.originY ?? 0.0, width: pg.width, height: pg.height)
                refs.append(SelectionElementRef(
                    kind: .pdfPage,
                    id: pg.id,
                    rect: r.rotatedBounds(by: pg.rotation),
                    groupID: pg.groupID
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
        let units = alignUnits(from: refs)
        guard !units.isEmpty else { return false }

        var bbox = units[0].rect
        for u in units.dropFirst() { bbox = u.rect.union(bbox) }

        var deltas: [UUID: Vec2] = [:]

        func setUnitDelta(_ unit: AlignUnit, _ dx: Double, _ dy: Double) {
            guard dx != 0 || dy != 0 else { return }
            let delta = Vec2(dx, dy)
            for memberID in unit.memberIDs {
                deltas[memberID] = delta
            }
        }

        if command.needsPageAnchor, let page = pageRect {
            // Selection (including any grouped items) moves together relative to page.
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
            for u in units { setUnitDelta(u, dx, dy) }
        } else if command.needsKeyObject {
            // Key-object alignment: grouped items act as one rigid unit.
            guard units.count >= 2 else { return false }
            let key: AlignUnit
            if let keyObjectID, let explicitKey = units.first(where: { $0.id == keyObjectID || $0.memberIDs.contains(keyObjectID) }) {
                key = explicitKey
            } else if let largest = units.max(by: { lhs, rhs in
                lhs.rect.width * lhs.rect.height < rhs.rect.width * rhs.rect.height
            }) {
                // No explicit key: the largest unit is the natural visual
                // anchor, so it stays locked while the rest align to it.
                key = largest
            } else {
                return false
            }
            let anchor = key.rect
            for u in units where u.id != key.id {
                switch command {
                case .keyObjectLeft: setUnitDelta(u, anchor.x - u.rect.x, 0)
                case .keyObjectHCenter: setUnitDelta(u, anchor.midX - u.rect.midX, 0)
                case .keyObjectRight: setUnitDelta(u, anchor.maxX - u.rect.maxX, 0)
                case .keyObjectTop: setUnitDelta(u, 0, anchor.y - u.rect.y)
                case .keyObjectVCenter: setUnitDelta(u, 0, anchor.midY - u.rect.midY)
                case .keyObjectBottom: setUnitDelta(u, 0, anchor.maxY - u.rect.maxY)
                default: break
                }
            }
        } else if command.isDistributeCommand {
            let horizontal = (command == .distributeHorizontally)
            let fixedGap = fixedSpacing.map { max(0, $0) }
            guard units.count >= (fixedGap == nil ? 3 : 2) else { return false }
            // First/last units stay fixed for equal-gap distribution; a fixed gap
            // anchors on the first unit and lays the rest out from there.
            let sorted = units.sorted {
                horizontal ? $0.rect.x < $1.rect.x : $0.rect.y < $1.rect.y
            }
            let first = sorted.first!

            if let gapValue = fixedGap {
                var cursor = horizontal ? first.rect.maxX : first.rect.maxY
                for u in sorted.dropFirst() {
                    let size = horizontal ? u.rect.width : u.rect.height
                    let target = cursor + gapValue
                    if horizontal {
                        setUnitDelta(u, target - u.rect.x, 0)
                    } else {
                        setUnitDelta(u, 0, target - u.rect.y)
                    }
                    cursor = target + size
                }
            } else {
                let last = sorted.last!
                let span = horizontal
                    ? (last.rect.maxX - first.rect.x)
                    : (last.rect.maxY - first.rect.y)
                // Equal gaps consume the span minus every unit's own size.
                let allSizes = sorted.reduce(0.0) {
                    horizontal ? $0 + $1.rect.width : $0 + $1.rect.height
                }
                let slotCount = sorted.count - 1
                guard slotCount > 1 else { return false }
                let gap = max(0.0, (span - allSizes) / Double(slotCount))
                var cursor = horizontal ? first.rect.maxX : first.rect.maxY
                for u in sorted.dropFirst().dropLast() {
                    let size = horizontal ? u.rect.width : u.rect.height
                    let target = cursor + gap
                    if horizontal {
                        setUnitDelta(u, target - u.rect.x, 0)
                    } else {
                        setUnitDelta(u, 0, target - u.rect.y)
                    }
                    cursor = target + size
                }
            }
        } else {
            // Object alignment: line each unit up against the selection bounds.
            guard units.count >= 2 else { return false }
            for u in units {
                switch command {
                case .objectsLeft: setUnitDelta(u, bbox.x - u.rect.x, 0)
                case .objectsHCenter: setUnitDelta(u, bbox.midX - u.rect.midX, 0)
                case .objectsRight: setUnitDelta(u, bbox.maxX - u.rect.maxX, 0)
                case .objectsTop: setUnitDelta(u, 0, bbox.y - u.rect.y)
                case .objectsVCenter: setUnitDelta(u, 0, bbox.midY - u.rect.midY)
                case .objectsBottom: setUnitDelta(u, 0, bbox.maxY - u.rect.maxY)
                default: break
                }
            }
        }

        guard !deltas.isEmpty else { return false }
        applyDeltas(deltas, to: &doc, pageIndexForPoint: pageIndexForPoint)
        return true
    }

    // MARK: - Insert Space

    /// Translates every document element whose top edge sits at or below `lineY`
    /// (canvas Y) vertically by `deltaY`, reusing the lasso translation path so
    /// every element type (strokes, shapes, text boxes, images, stickers, embeds,
    /// tapes, mind maps, pins, tables, and — on Infinite Canvas — page sheets) plus
    /// attached connector arrows stay in sync. Returns `true` when anything moved.
    ///
    /// This powers the Apple-Notes-style Insert Space tool: a horizontal insertion
    /// line is placed on the page, and dragging it opens (positive `deltaY`) or
    /// closes (negative `deltaY`) a vertical gap by pushing the content underneath.
    /// Collects the connected atomic IDs that must move together when Insert Space runs:
    /// - any paper sticker and all elements attached to it (`parentStickerID`) move as one unit
    /// - any `groupID` moves as one unit
    /// Any atomic unit moves iff its leading edge (`minY` for `.row`, `minX` for `.column`) sits
    /// at or past `line - epsilon`, preventing Insert Space from tearing sticker notes or groups apart.
    private static func atomicInsertSpaceMovedIDs(
        in doc: VeritasDocument,
        axis: InsertSpaceAxis,
        line: Double,
        epsilon: Double = 0.5
    ) -> Set<UUID> {
        var boxByID: [UUID: RectD] = [:]
        var groupByID: [UUID: UUID] = [:]
        var membersByGroup: [UUID: [UUID]] = [:]
        var parentStickerByChild: [UUID: UUID] = [:]
        var childrenBySticker: [UUID: [UUID]] = [:]

        func register(_ id: UUID, _ rect: RectD, groupID: UUID? = nil, parentStickerID: UUID? = nil) {
            boxByID[id] = rect
            if let g = groupID {
                groupByID[id] = g
                membersByGroup[g, default: []].append(id)
            }
            if let pid = parentStickerID {
                parentStickerByChild[id] = pid
                childrenBySticker[pid, default: []].append(id)
            }
        }

        for s in doc.strokes { register(s.id, s.bounds, groupID: s.groupID, parentStickerID: s.parentStickerID) }
        for sh in doc.shapes { register(sh.id, sh.rect, groupID: sh.groupID, parentStickerID: sh.parentStickerID) }
        for b in doc.textBoxes { register(b.id, b.rect, groupID: b.groupID, parentStickerID: b.parentStickerID) }
        for img in doc.images { register(img.id, img.rect, groupID: img.groupID) }
        for st in doc.stickers { register(st.id, st.rect, groupID: st.groupID) }
        for em in doc.mediaEmbeds { register(em.id, em.rect, groupID: em.groupID) }
        for t in doc.tapes { register(t.id, tapeBoundingRect(t), groupID: t.groupID) }
        for m in doc.mindMaps { register(m.id, mindMapBoundingRect(m), groupID: m.groupID) }
        for p in doc.pins { register(p.id, pinBoundingRect(p), groupID: p.groupID) }
        for tb in doc.tables { register(tb.id, tb.rect, groupID: tb.groupID) }
        if doc.layoutMode == .whiteboard {
            for pg in doc.pages {
                register(pg.id, RectD(x: pg.originX ?? 0.0, y: pg.originY ?? 0.0, width: pg.width, height: pg.height), groupID: pg.groupID)
            }
        }

        func leadingCoord(_ rect: RectD) -> Double {
            axis == .row ? rect.y : rect.x
        }

        var visited: Set<UUID> = []
        var moved: Set<UUID> = []

        for id in boxByID.keys where !visited.contains(id) {
            let hasNeighbors = groupByID[id] != nil || parentStickerByChild[id] != nil || childrenBySticker[id] != nil
            if !hasNeighbors {
                visited.insert(id)
                if let r = boxByID[id], leadingCoord(r) >= line - epsilon {
                    moved.insert(id)
                }
                continue
            }

            var component: [UUID] = []
            var queue: [UUID] = [id]
            visited.insert(id)
            var minLeading = Double.infinity

            while !queue.isEmpty {
                let cur = queue.removeFirst()
                component.append(cur)
                if let r = boxByID[cur] {
                    minLeading = min(minLeading, leadingCoord(r))
                }
                if let g = groupByID[cur], let peers = membersByGroup[g] {
                    for p in peers where visited.insert(p).inserted {
                        queue.append(p)
                    }
                }
                if let pid = parentStickerByChild[cur], boxByID[pid] != nil, visited.insert(pid).inserted {
                    queue.append(pid)
                }
                if let kids = childrenBySticker[cur] {
                    for k in kids where visited.insert(k).inserted {
                        queue.append(k)
                    }
                }
            }

            if minLeading.isFinite && minLeading >= line - epsilon {
                for m in component { moved.insert(m) }
            }
        }

        return moved
    }

    @discardableResult
    public static func insertVerticalSpace(
        in doc: inout VeritasDocument,
        lineY: Double,
        deltaY: Double,
        includeStrokes: Bool = true,
        pageIndexForPoint: ((Vec2) -> Int)? = nil
    ) -> Bool {
        guard abs(deltaY) > 0.0001 else { return false }
        let movedIDs = atomicInsertSpaceMovedIDs(in: doc, axis: .row, line: lineY)
        guard !movedIDs.isEmpty else { return false }
        var deltas: [UUID: Vec2] = [:]
        let shift = Vec2(0, deltaY)
        for id in movedIDs {
            if !includeStrokes && doc.strokes.contains(where: { $0.id == id }) {
                continue
            }
            deltas[id] = shift
        }
        guard !deltas.isEmpty else { return false }
        applyDeltas(deltas, to: &doc, pageIndexForPoint: pageIndexForPoint)
        return true
    }

    @discardableResult
    public static func insertHorizontalSpace(
        in doc: inout VeritasDocument,
        lineX: Double,
        deltaX: Double,
        includeStrokes: Bool = true,
        pageIndexForPoint: ((Vec2) -> Int)? = nil
    ) -> Bool {
        guard abs(deltaX) > 0.0001 else { return false }
        let movedIDs = atomicInsertSpaceMovedIDs(in: doc, axis: .column, line: lineX)
        guard !movedIDs.isEmpty else { return false }
        var deltas: [UUID: Vec2] = [:]
        let shift = Vec2(deltaX, 0)
        for id in movedIDs {
            if !includeStrokes && doc.strokes.contains(where: { $0.id == id }) {
                continue
            }
            deltas[id] = shift
        }
        guard !deltas.isEmpty else { return false }
        applyDeltas(deltas, to: &doc, pageIndexForPoint: pageIndexForPoint)
        return true
    }

    /// IDs of every stroke whose top edge (or atomic sticker/group) sits at or below `lineY`.
    public static func strokeIDsBelow(lineY: Double, in doc: VeritasDocument, epsilon: Double = 0.5) -> Set<UUID> {
        let movedIDs = atomicInsertSpaceMovedIDs(in: doc, axis: .row, line: lineY, epsilon: epsilon)
        return Set(doc.strokes.lazy.filter { movedIDs.contains($0.id) }.map(\.id))
    }

    /// Column-axis counterpart of `strokeIDsBelow`.
    public static func strokeIDsRight(lineX: Double, in doc: VeritasDocument, epsilon: Double = 0.5) -> Set<UUID> {
        let movedIDs = atomicInsertSpaceMovedIDs(in: doc, axis: .column, line: lineX, epsilon: epsilon)
        return Set(doc.strokes.lazy.filter { movedIDs.contains($0.id) }.map(\.id))
    }

    /// Axis-agnostic stroke lookup used by the Insert Space rail.
    public static func strokeIDs(atOrBeyond line: Double, axis: InsertSpaceAxis, in doc: VeritasDocument, epsilon: Double = 0.5) -> Set<UUID> {
        switch axis {
        case .row: return strokeIDsBelow(lineY: line, in: doc, epsilon: epsilon)
        case .column: return strokeIDsRight(lineX: line, in: doc, epsilon: epsilon)
        }
    }

    /// Vertical extent (`minY` … `maxY`) of every element that the Insert Space tool
    /// would push when the rail sits at `lineY`. Used to clamp the rail against the very
    /// top edge and to grow the page stack when content is pushed past the last page.
    /// Returns `nil` when nothing sits below the rail.
    public static func verticalExtentBelow(lineY: Double, in doc: VeritasDocument, epsilon: Double = 0.5) -> (minY: Double, maxY: Double)? {
        var minY = Double.infinity
        var maxY = -Double.infinity
        func consider(_ rect: RectD) {
            guard rect.y >= lineY - epsilon else { return }
            minY = min(minY, rect.y)
            maxY = max(maxY, rect.maxY)
        }
        for s in doc.strokes { consider(s.bounds) }
        for sh in doc.shapes { consider(sh.rect) }
        for b in doc.textBoxes { consider(b.rect) }
        for img in doc.images { consider(img.rect) }
        for st in doc.stickers { consider(st.rect) }
        for em in doc.mediaEmbeds { consider(em.rect) }
        for t in doc.tapes { consider(tapeBoundingRect(t)) }
        for m in doc.mindMaps { consider(mindMapBoundingRect(m)) }
        for p in doc.pins { consider(pinBoundingRect(p)) }
        for tb in doc.tables { consider(tb.rect) }
        guard minY.isFinite else { return nil }
        return (minY, maxY)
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
                if let way = doc.shapes[i].orthogonalWaypoints { doc.shapes[i].orthogonalWaypoints = way.map { $0 + d } }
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
                if let pg = reassignPage(mindMapBoundingRect(doc.mindMaps[i])) { doc.mindMaps[i].pageIndex = pg }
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
            UniversalConnectorHelper.syncAttachedArrows(in: &doc, pageIndexForPoint: pageIndexForPoint)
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
        public var mindMaps: [VeritasMindMapObject] = []
        public var pins: [VeritasPinObject] = []
        public var tables: [VeritasTableObject] = []
        public var pages: [VeritasPage] = []

        public var isEmpty: Bool {
            strokes.isEmpty && shapes.isEmpty && textBoxes.isEmpty &&
            images.isEmpty && stickers.isEmpty && mediaEmbeds.isEmpty &&
            tapes.isEmpty && mindMaps.isEmpty && pins.isEmpty &&
            tables.isEmpty && pages.isEmpty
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
        if !selection.mindMaps.isEmpty {
            snap.mindMaps = doc.mindMaps.filter { selection.mindMaps.contains($0.id) }
        }
        if !selection.pins.isEmpty {
            snap.pins = doc.pins.filter { selection.pins.contains($0.id) }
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
            let byID = Dictionary(snapshot.strokes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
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
            let byID = Dictionary(snapshot.shapes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.shapes.indices {
                guard let base = byID[doc.shapes[i].id] else { continue }
                var shape = base
                shape.rect = map(base.rect)
                if let ls = base.lineStart { shape.lineStart = map(ls) }
                if let le = base.lineEnd { shape.lineEnd = map(le) }
                if let cp = base.controlPoint { shape.controlPoint = map(cp) }
                if let way = base.orthogonalWaypoints { shape.orthogonalWaypoints = way.map { map($0) } }
                // Scale each eraser cutout with the shape: the points and the cut width must
                // shrink/grow together, otherwise the mask balloons on a resize and eats the
                // shape (the "glitching while transforming" bug).
                let radiusScale = (abs(scaleX) + abs(scaleY)) * 0.5
                for eIdx in shape.erasedPaths.indices {
                    shape.erasedPaths[eIdx].points = shape.erasedPaths[eIdx].points.map { map($0) }
                    shape.erasedPaths[eIdx].radius = max(0.5, shape.erasedPaths[eIdx].radius * radiusScale)
                }
                doc.shapes[i] = shape
                if let pg = reassignPage(shape.rect) { doc.shapes[i].pageIndex = pg }
            }
        }
        if !snapshot.textBoxes.isEmpty {
            let byID = Dictionary(snapshot.textBoxes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.textBoxes.indices {
                guard let base = byID[doc.textBoxes[i].id] else { continue }
                doc.textBoxes[i].rect = map(base.rect)
                if let pg = reassignPage(doc.textBoxes[i].rect) { doc.textBoxes[i].pageIndex = pg }
            }
        }
        if !snapshot.images.isEmpty {
            let byID = Dictionary(snapshot.images.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.images.indices {
                guard let base = byID[doc.images[i].id] else { continue }
                doc.images[i].rect = map(base.rect)
                if let pg = reassignPage(doc.images[i].rect) { doc.images[i].pageIndex = pg }
            }
        }
        if !snapshot.stickers.isEmpty {
            let byID = Dictionary(snapshot.stickers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.stickers.indices {
                guard let base = byID[doc.stickers[i].id] else { continue }
                doc.stickers[i].rect = map(base.rect)
                if let pg = reassignPage(doc.stickers[i].rect) { doc.stickers[i].pageIndex = pg }
            }
        }
        if !snapshot.mediaEmbeds.isEmpty {
            let byID = Dictionary(snapshot.mediaEmbeds.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.mediaEmbeds.indices {
                guard let base = byID[doc.mediaEmbeds[i].id] else { continue }
                doc.mediaEmbeds[i].rect = map(base.rect)
                if let pg = reassignPage(doc.mediaEmbeds[i].rect) { doc.mediaEmbeds[i].pageIndex = pg }
            }
        }
        if !snapshot.tapes.isEmpty {
            let byID = Dictionary(snapshot.tapes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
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
        if !snapshot.mindMaps.isEmpty {
            let byID = Dictionary(snapshot.mindMaps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.mindMaps.indices {
                guard let base = byID[doc.mindMaps[i].id] else { continue }
                var mapObject = base
                for n in mapObject.nodes.indices {
                    mapObject.nodes[n].position = map(mapObject.nodes[n].position)
                }
                doc.mindMaps[i] = mapObject
                if let pg = reassignPage(mindMapBoundingRect(mapObject)) { doc.mindMaps[i].pageIndex = pg }
            }
        }
        if !snapshot.pins.isEmpty {
            let byID = Dictionary(snapshot.pins.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.pins.indices {
                guard let base = byID[doc.pins[i].id] else { continue }
                var pin = base
                pin.position = map(base.position)
                doc.pins[i] = pin
                if let pg = reassignPage(pinBoundingRect(pin)) { doc.pins[i].pageIndex = pg }
            }
        }
        if !snapshot.tables.isEmpty {
            let byID = Dictionary(snapshot.tables.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.tables.indices {
                guard let base = byID[doc.tables[i].id] else { continue }
                doc.tables[i].rect = map(base.rect)
                if let pg = reassignPage(doc.tables[i].rect) { doc.tables[i].pageIndex = pg }
            }
        }
        if !snapshot.pages.isEmpty {
            let byID = Dictionary(snapshot.pages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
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
        UniversalConnectorHelper.syncAttachedArrows(in: &doc, pageIndexForPoint: pageIndexForPoint)
    }

    /// Rotates every captured element in `snapshot` by `radians` about `pivot` and writes
    /// the result into `doc`. Used by the group/lasso live rotation handle so multi-element
    /// selections rotate smoothly from a fixed snapshot without cumulative drift.
    public static func applyRotation(
        _ snapshot: ScaleSnapshot,
        radians: Double,
        pivot: Vec2,
        into doc: inout VeritasDocument,
        pageIndexForPoint: ((Vec2) -> Int)? = nil
    ) {
        let c = cos(radians)
        let s = sin(radians)
        @inline(__always)
        func rotPt(_ p: Vec2) -> Vec2 {
            let dx = p.x - pivot.x
            let dy = p.y - pivot.y
            return Vec2(pivot.x + dx * c - dy * s, pivot.y + dx * s + dy * c)
        }
        func reassignPage(_ rect: RectD) -> Int? {
            guard let f = pageIndexForPoint else { return nil }
            return f(Vec2(rect.midX, rect.midY))
        }

        if !snapshot.strokes.isEmpty {
            let byID = Dictionary(snapshot.strokes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.strokes.indices {
                guard let base = byID[doc.strokes[i].id] else { continue }
                var stroke = base
                for j in stroke.segments.indices {
                    stroke.segments[j].p0 = rotPt(base.segments[j].p0)
                    stroke.segments[j].cp1 = rotPt(base.segments[j].cp1)
                    stroke.segments[j].cp2 = rotPt(base.segments[j].cp2)
                    stroke.segments[j].p1 = rotPt(base.segments[j].p1)
                }
                stroke.recomputeBounds()
                if let pg = reassignPage(stroke.bounds) { stroke.pageIndex = pg }
                doc.strokes[i] = stroke
            }
        }
        if !snapshot.shapes.isEmpty {
            let byID = Dictionary(snapshot.shapes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.shapes.indices {
                guard let base = byID[doc.shapes[i].id], !base.isLocked else { continue }
                var sh = base
                let oldCenter = Vec2(base.rect.midX, base.rect.midY)
                let newCenter = rotPt(oldCenter)
                sh.rect.x = newCenter.x - base.rect.width * 0.5
                sh.rect.y = newCenter.y - base.rect.height * 0.5
                if let ls = base.lineStart, let le = base.lineEnd {
                    sh.lineStart = rotPt(ls)
                    sh.lineEnd = rotPt(le)
                }
                if let cp = base.controlPoint { sh.controlPoint = rotPt(cp) }
                if sh.kind == .orthogonalArrow { sh.orthogonalWaypoints = nil }
                for eIdx in sh.erasedPaths.indices {
                    sh.erasedPaths[eIdx].points = base.erasedPaths[eIdx].points.map { rotPt($0) }
                }
                sh.rotation = base.rotation + radians
                if let pg = reassignPage(sh.rect) { sh.pageIndex = pg }
                doc.shapes[i] = sh
            }
        }
        if !snapshot.textBoxes.isEmpty {
            let byID = Dictionary(snapshot.textBoxes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.textBoxes.indices {
                guard let base = byID[doc.textBoxes[i].id], !base.isLocked else { continue }
                var box = base
                let newCenter = rotPt(Vec2(base.rect.midX, base.rect.midY))
                box.rect.x = newCenter.x - base.rect.width * 0.5
                box.rect.y = newCenter.y - base.rect.height * 0.5
                box.rotation = base.rotation + radians
                if let pg = reassignPage(box.rect) { box.pageIndex = pg }
                doc.textBoxes[i] = box
            }
        }
        if !snapshot.images.isEmpty {
            let byID = Dictionary(snapshot.images.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.images.indices {
                guard let base = byID[doc.images[i].id] else { continue }
                var img = base
                let newCenter = rotPt(Vec2(base.rect.midX, base.rect.midY))
                img.rect.x = newCenter.x - base.rect.width * 0.5
                img.rect.y = newCenter.y - base.rect.height * 0.5
                img.rotation = base.rotation + radians
                if let pg = reassignPage(img.rect) { img.pageIndex = pg }
                doc.images[i] = img
            }
        }
        if !snapshot.stickers.isEmpty {
            let byID = Dictionary(snapshot.stickers.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.stickers.indices {
                guard let base = byID[doc.stickers[i].id], !base.isLocked else { continue }
                var st = base
                let newCenter = rotPt(Vec2(base.rect.midX, base.rect.midY))
                st.rect.x = newCenter.x - base.rect.width * 0.5
                st.rect.y = newCenter.y - base.rect.height * 0.5
                st.rotation = base.rotation + radians
                if let pg = reassignPage(st.rect) { st.pageIndex = pg }
                doc.stickers[i] = st
            }
        }
        if !snapshot.mediaEmbeds.isEmpty {
            let byID = Dictionary(snapshot.mediaEmbeds.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.mediaEmbeds.indices {
                guard let base = byID[doc.mediaEmbeds[i].id], !base.isLocked else { continue }
                var em = base
                let newCenter = rotPt(Vec2(base.rect.midX, base.rect.midY))
                em.rect.x = newCenter.x - base.rect.width * 0.5
                em.rect.y = newCenter.y - base.rect.height * 0.5
                em.rotation = base.rotation + radians
                if let pg = reassignPage(em.rect) { em.pageIndex = pg }
                doc.mediaEmbeds[i] = em
            }
        }
        if !snapshot.tapes.isEmpty {
            let byID = Dictionary(snapshot.tapes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.tapes.indices {
                guard let base = byID[doc.tapes[i].id] else { continue }
                var t = base
                t.start = rotPt(base.start)
                t.end = rotPt(base.end)
                t.points = base.points.map { rotPt($0) }
                if let pg = reassignPage(tapeBoundingRect(t)) { t.pageIndex = pg }
                doc.tapes[i] = t
            }
        }
        if !snapshot.mindMaps.isEmpty {
            let byID = Dictionary(snapshot.mindMaps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.mindMaps.indices {
                guard let base = byID[doc.mindMaps[i].id] else { continue }
                var mm = base
                for n in mm.nodes.indices {
                    mm.nodes[n].position = rotPt(base.nodes[n].position)
                }
                if let pg = reassignPage(mindMapBoundingRect(mm)) { mm.pageIndex = pg }
                doc.mindMaps[i] = mm
            }
        }
        if !snapshot.pins.isEmpty {
            let byID = Dictionary(snapshot.pins.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.pins.indices {
                guard let base = byID[doc.pins[i].id] else { continue }
                var pin = base
                pin.position = rotPt(base.position)
                if let pg = reassignPage(pinBoundingRect(pin)) { pin.pageIndex = pg }
                doc.pins[i] = pin
            }
        }
        if !snapshot.tables.isEmpty {
            let byID = Dictionary(snapshot.tables.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.tables.indices {
                guard let base = byID[doc.tables[i].id], !base.isLocked else { continue }
                var tb = base
                let newCenter = rotPt(Vec2(base.rect.midX, base.rect.midY))
                tb.rect.x = newCenter.x - base.rect.width * 0.5
                tb.rect.y = newCenter.y - base.rect.height * 0.5
                tb.rotation = base.rotation + radians
                if let pg = reassignPage(tb.rect) { tb.pageIndex = pg }
                doc.tables[i] = tb
            }
        }
        if !snapshot.pages.isEmpty {
            let byID = Dictionary(snapshot.pages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.pages.indices {
                guard let base = byID[doc.pages[i].id] else { continue }
                var pg = base
                let baseRect = RectD(x: base.originX ?? 0.0, y: base.originY ?? 0.0, width: base.width, height: base.height)
                let newCenter = rotPt(Vec2(baseRect.midX, baseRect.midY))
                pg.originX = newCenter.x - baseRect.width * 0.5
                pg.originY = newCenter.y - baseRect.height * 0.5
                pg.rotation = base.rotation + radians
                doc.pages[i] = pg
            }
        }
        UniversalConnectorHelper.syncAttachedArrows(in: &doc, pageIndexForPoint: pageIndexForPoint)
    }

    /// Scales strokes, shapes, and textBoxes attached to a sticker inside the sticker's
    /// local coordinate frame so resizing a rotated OR unrotated sticker scales its attached
    /// content around the same fixed corner cleanly.
    public static func applyStickerLocalScale(
        _ snapshot: ScaleSnapshot,
        fromRect: RectD,
        toRect: RectD,
        rotation: Double,
        anchorCornerX: Double,
        anchorCornerY: Double,
        into doc: inout VeritasDocument,
        pageIndexForPoint: ((Vec2) -> Int)? = nil
    ) {
        let sx = toRect.width / max(1.0, fromRect.width)
        let sy = toRect.height / max(1.0, fromRect.height)
        let oldCenter = Vec2(fromRect.midX, fromRect.midY)
        let newCenter = Vec2(toRect.midX, toRect.midY)
        let oldAnchorLocal = Vec2(
            anchorCornerX == 0 ? fromRect.width * 0.5 : -fromRect.width * 0.5,
            anchorCornerY == 0 ? fromRect.height * 0.5 : -fromRect.height * 0.5
        )
        let newAnchorLocal = Vec2(
            anchorCornerX == 0 ? toRect.width * 0.5 : -toRect.width * 0.5,
            anchorCornerY == 0 ? toRect.height * 0.5 : -toRect.height * 0.5
        )
        let cosNeg = cos(-rotation), sinNeg = sin(-rotation)
        let cosPos = cos(rotation), sinPos = sin(rotation)
        @inline(__always)
        func mapPt(_ p: Vec2) -> Vec2 {
            let rel = p - oldCenter
            let lx = rel.x * cosNeg - rel.y * sinNeg
            let ly = rel.x * sinNeg + rel.y * cosNeg
            let scaledX = (lx - oldAnchorLocal.x) * sx + newAnchorLocal.x
            let scaledY = (ly - oldAnchorLocal.y) * sy + newAnchorLocal.y
            return Vec2(
                newCenter.x + scaledX * cosPos - scaledY * sinPos,
                newCenter.y + scaledX * sinPos + scaledY * cosPos
            )
        }
        func mapCenter(_ r: RectD) -> RectD {
            let c = mapPt(Vec2(r.midX, r.midY))
            let nw = max(4.0, r.width * abs(sx))
            let nh = max(4.0, r.height * abs(sy))
            return RectD(x: c.x - nw * 0.5, y: c.y - nh * 0.5, width: nw, height: nh)
        }
        func reassignPage(_ rect: RectD) -> Int? {
            guard let f = pageIndexForPoint else { return nil }
            return f(Vec2(rect.midX, rect.midY))
        }

        if !snapshot.strokes.isEmpty {
            let byID = Dictionary(snapshot.strokes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.strokes.indices {
                guard let base = byID[doc.strokes[i].id] else { continue }
                var st = base
                for j in st.segments.indices {
                    st.segments[j].p0 = mapPt(base.segments[j].p0)
                    st.segments[j].cp1 = mapPt(base.segments[j].cp1)
                    st.segments[j].cp2 = mapPt(base.segments[j].cp2)
                    st.segments[j].p1 = mapPt(base.segments[j].p1)
                }
                st.recomputeBounds()
                if let pg = reassignPage(st.bounds) { st.pageIndex = pg }
                doc.strokes[i] = st
            }
        }
        if !snapshot.shapes.isEmpty {
            let byID = Dictionary(snapshot.shapes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            let radScale = (abs(sx) + abs(sy)) * 0.5
            for i in doc.shapes.indices {
                guard let base = byID[doc.shapes[i].id], !base.isLocked else { continue }
                var sh = base
                sh.rect = mapCenter(base.rect)
                if let ls = base.lineStart { sh.lineStart = mapPt(ls) }
                if let le = base.lineEnd { sh.lineEnd = mapPt(le) }
                if let cp = base.controlPoint { sh.controlPoint = mapPt(cp) }
                if let way = base.orthogonalWaypoints { sh.orthogonalWaypoints = way.map { mapPt($0) } }
                for eIdx in sh.erasedPaths.indices {
                    sh.erasedPaths[eIdx].points = base.erasedPaths[eIdx].points.map { mapPt($0) }
                    sh.erasedPaths[eIdx].radius = max(0.5, base.erasedPaths[eIdx].radius * radScale)
                }
                if let pg = reassignPage(sh.rect) { sh.pageIndex = pg }
                doc.shapes[i] = sh
            }
        }
        if !snapshot.textBoxes.isEmpty {
            let byID = Dictionary(snapshot.textBoxes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for i in doc.textBoxes.indices {
                guard let base = byID[doc.textBoxes[i].id], !base.isLocked else { continue }
                var tb = base
                tb.rect = mapCenter(base.rect)
                if let pg = reassignPage(tb.rect) { tb.pageIndex = pg }
                doc.textBoxes[i] = tb
            }
        }
        UniversalConnectorHelper.syncAttachedArrows(in: &doc, pageIndexForPoint: pageIndexForPoint)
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

    /// Tight axis-aligned canvas bounding rect for any shape, accounting for
    /// connector endpoints/elbow waypoints (plus quadratic bend extremum) and closed-shape rotation.
    public static func tightBoundingRect(for shape: ShapeObject) -> RectD {
        if shape.kind == .orthogonalArrow {
            let route = UniversalConnectorHelper.orthogonalRoute(for: shape)
            let pad = max(4.0, shape.strokeWidth * 0.6)
            return RectD.bounding(points: route, padding: pad)
        }
        if shape.kind == .arrow || shape.kind == .connector {
            let s = shape.lineStart ?? Vec2(shape.rect.x, shape.rect.y)
            let e = shape.lineEnd ?? Vec2(shape.rect.maxX, shape.rect.maxY)
            var pts = [s, e]
            if let cp = shape.controlPoint {
                // Evaluate exact quadratic Bezier extrema in x and y so the box hugs the rendered curve tightly.
                let denomX = s.x - 2.0 * cp.x + e.x
                if abs(denomX) > 1e-6 {
                    let tx = (s.x - cp.x) / denomX
                    if tx > 0 && tx < 1 {
                        let omt = 1.0 - tx
                        let x = omt * omt * s.x + 2 * omt * tx * cp.x + tx * tx * e.x
                        let y = omt * omt * s.y + 2 * omt * tx * cp.y + tx * tx * e.y
                        pts.append(Vec2(x, y))
                    }
                }
                let denomY = s.y - 2.0 * cp.y + e.y
                if abs(denomY) > 1e-6 {
                    let ty = (s.y - cp.y) / denomY
                    if ty > 0 && ty < 1 {
                        let omt = 1.0 - ty
                        let x = omt * omt * s.x + 2 * omt * ty * cp.x + ty * ty * e.x
                        let y = omt * omt * s.y + 2 * omt * ty * cp.y + ty * ty * e.y
                        pts.append(Vec2(x, y))
                    }
                }
                // Include midpoint on curve as well
                let mid = (cp * 2.0 + s + e) * 0.25
                pts.append(mid)
            }
            let pad = max(4.0, shape.strokeWidth * 0.6)
            return RectD.bounding(points: pts, padding: pad)
        }
        guard abs(shape.rotation) > 1e-4 else { return shape.rect }
        let cx = shape.rect.midX
        let cy = shape.rect.midY
        let hw = shape.rect.width * 0.5
        let hh = shape.rect.height * 0.5
        let cosR = cos(shape.rotation)
        let sinR = sin(shape.rotation)
        let corners = [(-hw, -hh), (hw, -hh), (hw, hh), (-hw, hh)].map { (lx, ly) in
            Vec2(cx + lx * cosR - ly * sinR, cy + lx * sinR + ly * cosR)
        }
        return RectD.bounding(points: corners)
    }
}

/// Live (uncommitted) geometry overrides passed into rendering and connector resolution
/// so arrows attached to moving, resizing, or rotating elements follow at 120Hz.
public struct CanvasConnectorLiveOverrides: Equatable {
    public static func == (lhs: CanvasConnectorLiveOverrides, rhs: CanvasConnectorLiveOverrides) -> Bool {
        func eq3(_ a: (id: UUID, rect: RectD, rotation: Double)?, _ b: (id: UUID, rect: RectD, rotation: Double)?) -> Bool {
            switch (a, b) {
            case (.none, .none): return true
            case let (.some(x), .some(y)): return x.id == y.id && x.rect == y.rect && x.rotation == y.rotation
            default: return false
            }
        }
        func eq2(_ a: (id: UUID, rect: RectD)?, _ b: (id: UUID, rect: RectD)?) -> Bool {
            switch (a, b) {
            case (.none, .none): return true
            case let (.some(x), .some(y)): return x.id == y.id && x.rect == y.rect
            default: return false
            }
        }
        return eq3(lhs.shapeOverride, rhs.shapeOverride)
            && lhs.committedShapeOverrides == rhs.committedShapeOverrides
            && eq2(lhs.liveTextBoxOverride, rhs.liveTextBoxOverride)
            && lhs.committedTextBoxOverrides == rhs.committedTextBoxOverrides
            && eq2(lhs.liveImageOverride, rhs.liveImageOverride)
            && lhs.committedImageOverrides == rhs.committedImageOverrides
            && eq3(lhs.liveStickerOverride, rhs.liveStickerOverride)
            && lhs.committedStickerOverrides == rhs.committedStickerOverrides
            && eq3(lhs.liveMediaOverride, rhs.liveMediaOverride)
            && lhs.committedMediaOverrides == rhs.committedMediaOverrides
            && eq3(lhs.liveTableOverride, rhs.liveTableOverride)
            && lhs.committedTableOverrides == rhs.committedTableOverrides
            && eq3(lhs.liveWhiteboardPDFOverride, rhs.liveWhiteboardPDFOverride)
            && lhs.committedWhiteboardPDFOverrides == rhs.committedWhiteboardPDFOverrides
            && lhs.directDraggedStickerID == rhs.directDraggedStickerID
            && lhs.directStickerDragDelta == rhs.directStickerDragDelta
            && lhs.lassoSelection == rhs.lassoSelection
            && lhs.lassoTranslation == rhs.lassoTranslation
    }
    public var shapeOverride: (id: UUID, rect: RectD, rotation: Double)? = nil
    public var committedShapeOverrides: [UUID: ShapeObject] = [:]
    public var liveTextBoxOverride: (id: UUID, rect: RectD)? = nil
    public var committedTextBoxOverrides: [UUID: RectD] = [:]
    public var liveImageOverride: (id: UUID, rect: RectD)? = nil
    public var committedImageOverrides: [UUID: RectD] = [:]
    public var liveStickerOverride: (id: UUID, rect: RectD, rotation: Double)? = nil
    public var committedStickerOverrides: [UUID: RectD] = [:]
    public var liveMediaOverride: (id: UUID, rect: RectD, rotation: Double)? = nil
    public var committedMediaOverrides: [UUID: RectD] = [:]
    public var liveTableOverride: (id: UUID, rect: RectD, rotation: Double)? = nil
    public var committedTableOverrides: [UUID: RectD] = [:]
    public var liveWhiteboardPDFOverride: (id: UUID, rect: RectD, rotation: Double)? = nil
    public var committedWhiteboardPDFOverrides: [UUID: RectD] = [:]
    public var directDraggedStickerID: UUID? = nil
    public var directStickerDragDelta: Vec2 = .zero
    public var lassoSelection: CanvasSelectionSets = CanvasSelectionSets()
    public var lassoTranslation: Vec2 = .zero

    public init(
        shapeOverride: (id: UUID, rect: RectD, rotation: Double)? = nil,
        committedShapeOverrides: [UUID: ShapeObject] = [:],
        liveTextBoxOverride: (id: UUID, rect: RectD)? = nil,
        committedTextBoxOverrides: [UUID: RectD] = [:],
        liveImageOverride: (id: UUID, rect: RectD)? = nil,
        committedImageOverrides: [UUID: RectD] = [:],
        liveStickerOverride: (id: UUID, rect: RectD, rotation: Double)? = nil,
        committedStickerOverrides: [UUID: RectD] = [:],
        liveMediaOverride: (id: UUID, rect: RectD, rotation: Double)? = nil,
        committedMediaOverrides: [UUID: RectD] = [:],
        liveTableOverride: (id: UUID, rect: RectD, rotation: Double)? = nil,
        committedTableOverrides: [UUID: RectD] = [:],
        liveWhiteboardPDFOverride: (id: UUID, rect: RectD, rotation: Double)? = nil,
        committedWhiteboardPDFOverrides: [UUID: RectD] = [:],
        directDraggedStickerID: UUID? = nil,
        directStickerDragDelta: Vec2 = .zero,
        lassoSelection: CanvasSelectionSets = CanvasSelectionSets(),
        lassoTranslation: Vec2 = .zero
    ) {
        self.shapeOverride = shapeOverride
        self.committedShapeOverrides = committedShapeOverrides
        self.liveTextBoxOverride = liveTextBoxOverride
        self.committedTextBoxOverrides = committedTextBoxOverrides
        self.liveImageOverride = liveImageOverride
        self.committedImageOverrides = committedImageOverrides
        self.liveStickerOverride = liveStickerOverride
        self.committedStickerOverrides = committedStickerOverrides
        self.liveMediaOverride = liveMediaOverride
        self.committedMediaOverrides = committedMediaOverrides
        self.liveTableOverride = liveTableOverride
        self.committedTableOverrides = committedTableOverrides
        self.liveWhiteboardPDFOverride = liveWhiteboardPDFOverride
        self.committedWhiteboardPDFOverrides = committedWhiteboardPDFOverrides
        self.directDraggedStickerID = directDraggedStickerID
        self.directStickerDragDelta = directStickerDragDelta
        self.lassoSelection = lassoSelection
        self.lassoTranslation = lassoTranslation
    }
}

/// Resolves universal arrow/connector endpoint attachments across all 7 canvas element kinds.
public enum UniversalConnectorHelper {
    public struct SnapCandidate {
        public let attachment: ArrowEndpointAttachment
        public let snappedPoint: Vec2
        public let targetRect: RectD
        public let targetRotation: Double
        public let anchorEdgePoints: [(edge: ConnectorAnchorEdge, point: Vec2)]
        public let cornerPoints: [(normalized: Vec2, point: Vec2)]

        public init(
            attachment: ArrowEndpointAttachment,
            snappedPoint: Vec2,
            targetRect: RectD,
            targetRotation: Double,
            anchorEdgePoints: [(edge: ConnectorAnchorEdge, point: Vec2)],
            cornerPoints: [(normalized: Vec2, point: Vec2)] = []
        ) {
            self.attachment = attachment
            self.snappedPoint = snappedPoint
            self.targetRect = targetRect
            self.targetRotation = targetRotation
            self.anchorEdgePoints = anchorEdgePoints
            self.cornerPoints = cornerPoints
        }
    }

    public static func whiteboardPDFRect(for page: VeritasPage) -> RectD {
        RectD(
            x: page.originX ?? 0.0,
            y: page.originY ?? 0.0,
            width: max(120.0, page.width),
            height: max(120.0, page.height)
        )
    }

    public static func targetGeometry(
        id: UUID,
        kind: ConnectorTargetKind,
        in doc: VeritasDocument,
        overrides: CanvasConnectorLiveOverrides? = nil
    ) -> (rect: RectD, rotation: Double)? {
        switch kind {
        case .shape:
            if let ov = overrides?.shapeOverride, ov.id == id {
                return (ov.rect, ov.rotation)
            }
            guard let sh = overrides?.committedShapeOverrides[id] ?? doc.shapes.first(where: { $0.id == id }) else {
                return nil
            }
            var r = sh.rect
            if let o = overrides {
                if sh.parentStickerID != nil, sh.parentStickerID == o.directDraggedStickerID {
                    r.x += o.directStickerDragDelta.x
                    r.y += o.directStickerDragDelta.y
                } else if o.lassoSelection.shapes.contains(id) && !sh.isLocked && o.committedShapeOverrides[id] == nil {
                    r.x += o.lassoTranslation.x
                    r.y += o.lassoTranslation.y
                }
            }
            return (r, sh.rotation)

        case .textBox:
            if let ov = overrides?.liveTextBoxOverride, ov.id == id {
                return (ov.rect, 0)
            }
            guard let box = doc.textBoxes.first(where: { $0.id == id }) else { return nil }
            var r = overrides?.committedTextBoxOverrides[id] ?? box.rect
            if let o = overrides {
                if box.parentStickerID != nil, box.parentStickerID == o.directDraggedStickerID {
                    r.x += o.directStickerDragDelta.x
                    r.y += o.directStickerDragDelta.y
                } else if o.lassoSelection.textBoxes.contains(id) && !box.isLocked && o.committedTextBoxOverrides[id] == nil {
                    r.x += o.lassoTranslation.x
                    r.y += o.lassoTranslation.y
                }
            }
            return (r, box.rotation)

        case .image:
            if let ov = overrides?.liveImageOverride, ov.id == id {
                guard let img = doc.images.first(where: { $0.id == id }) else { return (ov.rect, 0) }
                return (ov.rect, img.rotation)
            }
            guard let img = doc.images.first(where: { $0.id == id }) else { return nil }
            var r = overrides?.committedImageOverrides[id] ?? img.rect
            if let o = overrides, o.lassoSelection.images.contains(id) && o.committedImageOverrides[id] == nil {
                r.x += o.lassoTranslation.x
                r.y += o.lassoTranslation.y
            }
            return (r, img.rotation)

        case .sticker:
            if let ov = overrides?.liveStickerOverride, ov.id == id {
                return (ov.rect, ov.rotation)
            }
            guard let st = doc.stickers.first(where: { $0.id == id }) else { return nil }
            var r = overrides?.committedStickerOverrides[id] ?? st.rect
            if let o = overrides {
                if o.directDraggedStickerID == id {
                    r.x += o.directStickerDragDelta.x
                    r.y += o.directStickerDragDelta.y
                } else if o.lassoSelection.stickers.contains(id) && !st.isLocked && o.committedStickerOverrides[id] == nil {
                    r.x += o.lassoTranslation.x
                    r.y += o.lassoTranslation.y
                }
            }
            return (r, st.rotation)

        case .mediaEmbed:
            if let ov = overrides?.liveMediaOverride, ov.id == id {
                return (ov.rect, ov.rotation)
            }
            guard let media = doc.mediaEmbeds.first(where: { $0.id == id }) else { return nil }
            var r = overrides?.committedMediaOverrides[id] ?? media.rect
            if let o = overrides, o.lassoSelection.mediaEmbeds.contains(id) && !media.isLocked && o.committedMediaOverrides[id] == nil {
                r.x += o.lassoTranslation.x
                r.y += o.lassoTranslation.y
            }
            return (r, media.rotation)

        case .table:
            if let ov = overrides?.liveTableOverride, ov.id == id {
                return (ov.rect, ov.rotation)
            }
            guard let tbl = doc.tables.first(where: { $0.id == id }) else { return nil }
            var r = overrides?.committedTableOverrides[id] ?? tbl.rect
            if let o = overrides, o.lassoSelection.tables.contains(id) && !tbl.isLocked && o.committedTableOverrides[id] == nil {
                r.x += o.lassoTranslation.x
                r.y += o.lassoTranslation.y
            }
            return (r, tbl.rotation)

        case .whiteboardPDF:
            guard doc.layoutMode == .whiteboard else { return nil }
            if let ov = overrides?.liveWhiteboardPDFOverride, ov.id == id {
                return (ov.rect, ov.rotation)
            }
            guard let page = doc.pages.first(where: { $0.id == id && $0.pdfAssetFilename != nil }) else { return nil }
            var r = overrides?.committedWhiteboardPDFOverrides[id] ?? whiteboardPDFRect(for: page)
            if let o = overrides, o.lassoSelection.whiteboardPDFPages.contains(id) && o.committedWhiteboardPDFOverrides[id] == nil {
                r.x += o.lassoTranslation.x
                r.y += o.lassoTranslation.y
            }
            return (r, page.rotation)
        }
    }

    public static func edgeAnchorPoints(for rect: RectD, rotation: Double = 0) -> [(edge: ConnectorAnchorEdge, point: Vec2)] {
        let cx = rect.midX
        let cy = rect.midY
        let hw = rect.width * 0.5
        let hh = rect.height * 0.5
        let localOffsets: [(ConnectorAnchorEdge, Double, Double)] = [
            (.top, 0, -hh),
            (.right, hw, 0),
            (.bottom, 0, hh),
            (.left, -hw, 0)
        ]
        if abs(rotation) < 1e-4 {
            return localOffsets.map { ($0.0, Vec2(cx + $0.1, cy + $0.2)) }
        }
        let cosR = cos(rotation)
        let sinR = sin(rotation)
        return localOffsets.map { (edge, lx, ly) in
            (edge, Vec2(cx + lx * cosR - ly * sinR, cy + lx * sinR + ly * cosR))
        }
    }

    /// Four rotated corners expressed as normalized local anchors (`±0.5` on each axis).
    public static func cornerAnchorPoints(for rect: RectD, rotation: Double = 0) -> [(normalized: Vec2, point: Vec2)] {
        let corners: [Vec2] = [
            Vec2(-0.5, -0.5),
            Vec2(0.5, -0.5),
            Vec2(0.5, 0.5),
            Vec2(-0.5, 0.5)
        ]
        return corners.map { ($0, worldPoint(on: rect, rotation: rotation, normalized: $0)) }
    }

    /// Converts a normalized local anchor (`-0.5...0.5`) into world space, honoring rotation.
    public static func worldPoint(on rect: RectD, rotation: Double, normalized: Vec2) -> Vec2 {
        let lx = normalized.x * rect.width
        let ly = normalized.y * rect.height
        let cx = rect.midX
        let cy = rect.midY
        guard abs(rotation) > 1e-4 else { return Vec2(cx + lx, cy + ly) }
        let cosR = cos(rotation)
        let sinR = sin(rotation)
        return Vec2(cx + lx * cosR - ly * sinR, cy + lx * sinR + ly * cosR)
    }

    public static func anchorPoint(
        on rect: RectD,
        rotation: Double = 0,
        anchor: ConnectorAnchorEdge,
        normalizedAnchor: Vec2? = nil,
        towards oppositePoint: Vec2? = nil
    ) -> Vec2 {
        if let normalized = normalizedAnchor {
            return worldPoint(on: rect, rotation: rotation, normalized: normalized)
        }
        let anchors = edgeAnchorPoints(for: rect, rotation: rotation)
        switch anchor {
        case .top, .right, .bottom, .left:
            return anchors.first(where: { $0.edge == anchor })?.point ?? Vec2(rect.midX, rect.midY)
        case .auto:
            guard let target = oppositePoint else { return Vec2(rect.midX, rect.midY) }
            return anchors.min(by: { $0.point.distance(to: target) < $1.point.distance(to: target) })?.point ?? Vec2(rect.midX, rect.midY)
        }
    }

    public static func resolveEndpoint(
        _ attachment: ArrowEndpointAttachment,
        towards oppositePoint: Vec2?,
        in doc: VeritasDocument,
        overrides: CanvasConnectorLiveOverrides? = nil
    ) -> Vec2? {
        guard let geom = targetGeometry(id: attachment.targetID, kind: attachment.targetKind, in: doc, overrides: overrides) else {
            return nil
        }
        return anchorPoint(
            on: geom.rect,
            rotation: geom.rotation,
            anchor: attachment.anchor,
            normalizedAnchor: attachment.normalizedAnchor,
            towards: oppositePoint
        )
    }

    /// Full orthogonal route for an `.orthogonalArrow` using its already-resolved endpoints.
    public static func orthogonalRoute(for shape: ShapeObject) -> [Vec2] {
        let start = shape.lineStart ?? Vec2(shape.rect.x, shape.rect.y)
        let end = shape.lineEnd ?? Vec2(shape.rect.maxX, shape.rect.maxY)
        let horizontalFirst = shape.startAttachment
            .map { OrthogonalConnectorRouter.horizontalFirst(for: $0.anchor) } ?? true
        return OrthogonalConnectorRouter.route(
            start: start,
            end: end,
            manualInterior: shape.orthogonalWaypoints,
            horizontalFirst: horizontalFirst,
            usesAnchoredRoute: shape.startAttachment != nil || shape.endAttachment != nil
        )
    }

    /// Full orthogonal route for a connector whose endpoints resolved to `newStart`/`newEnd`,
    /// preserving the existing bend pattern (stretched) instead of collapsing back to the
    /// default route. Falls back to a fresh automatic route when the pattern can't be kept.
    public static func reroutedOrthogonal(
        for shape: ShapeObject,
        newStart: Vec2,
        newEnd: Vec2
    ) -> [Vec2] {
        let oldRoute = orthogonalRoute(for: shape)
        if let reortho = OrthogonalConnectorRouter.reorthogonalizedRoute(
            oldRoute: oldRoute,
            newStart: newStart,
            newEnd: newEnd
        ) {
            return reortho
        }
        let horizontalFirst = shape.startAttachment
            .map { OrthogonalConnectorRouter.horizontalFirst(for: $0.anchor) } ?? true
        return OrthogonalConnectorRouter.route(
            start: newStart,
            end: newEnd,
            manualInterior: nil,
            horizontalFirst: horizontalFirst,
            usesAnchoredRoute: shape.startAttachment != nil || shape.endAttachment != nil
        )
    }

    /// Removes connector-like shapes that belong to a chain (they carried at least one
    /// endpoint attachment) whose attached target no longer exists, so deleting or
    /// erasing a connected element takes its arrows with it. Free-standing arrows with no
    /// attachments are preserved. Returns `true` when anything was removed.
    @discardableResult
    public static func removeConnectorsWithMissingTargets(in doc: inout VeritasDocument) -> Bool {
        let shapeIDs = Set(doc.shapes.map(\.id))
        let textBoxIDs = Set(doc.textBoxes.map(\.id))
        let imageIDs = Set(doc.images.map(\.id))
        let stickerIDs = Set(doc.stickers.map(\.id))
        let mediaIDs = Set(doc.mediaEmbeds.map(\.id))
        let tableIDs = Set(doc.tables.map(\.id))
        let pdfPageIDs = Set(doc.pages.filter { $0.pdfAssetFilename != nil }.map(\.id))

        func targetExists(_ attachment: ArrowEndpointAttachment) -> Bool {
            switch attachment.targetKind {
            case .shape: return shapeIDs.contains(attachment.targetID)
            case .textBox: return textBoxIDs.contains(attachment.targetID)
            case .image: return imageIDs.contains(attachment.targetID)
            case .sticker: return stickerIDs.contains(attachment.targetID)
            case .mediaEmbed: return mediaIDs.contains(attachment.targetID)
            case .table: return tableIDs.contains(attachment.targetID)
            case .whiteboardPDF: return pdfPageIDs.contains(attachment.targetID)
            }
        }

        let before = doc.shapes.count
        doc.shapes.removeAll { shape in
            guard shape.isConnectorLike else { return false }
            guard shape.startAttachment != nil || shape.endAttachment != nil else { return false }
            if let s = shape.startAttachment, !targetExists(s) { return true }
            if let e = shape.endAttachment, !targetExists(e) { return true }
            return false
        }
        return doc.shapes.count != before
    }

    public static func resolvedEndpoints(
        for shape: ShapeObject,
        in doc: VeritasDocument,
        overrides: CanvasConnectorLiveOverrides? = nil
    ) -> (start: Vec2, end: Vec2, control: Vec2?) {
        let rawStart = shape.lineStart ?? Vec2(shape.rect.x, shape.rect.y)
        let rawEnd = shape.lineEnd ?? Vec2(shape.rect.maxX, shape.rect.maxY)
        let rawCtrl = shape.controlPoint

        let isLassoMoved: Bool = {
            guard let o = overrides else { return false }
            if shape.parentStickerID != nil, shape.parentStickerID == o.directDraggedStickerID {
                return true
            }
            return o.lassoSelection.shapes.contains(shape.id) && !shape.isLocked && o.committedShapeOverrides[shape.id] == nil
        }()
        let selfShift: Vec2 = {
            guard isLassoMoved, let o = overrides else { return .zero }
            if shape.parentStickerID != nil, shape.parentStickerID == o.directDraggedStickerID {
                return o.directStickerDragDelta
            }
            return o.lassoTranslation
        }()

        let unattachedStart = rawStart + selfShift
        let unattachedEnd = rawEnd + selfShift

        var outStart = shape.startAttachment.flatMap {
            resolveEndpoint($0, towards: unattachedEnd, in: doc, overrides: overrides)
        } ?? unattachedStart
        let outEnd = shape.endAttachment.flatMap {
            resolveEndpoint($0, towards: outStart, in: doc, overrides: overrides)
        } ?? unattachedEnd
        if let startAtt = shape.startAttachment,
           let resolvedAutoStart = resolveEndpoint(startAtt, towards: outEnd, in: doc, overrides: overrides) {
            outStart = resolvedAutoStart
        }

        let outCtrl: Vec2? = rawCtrl.map { cp in
            if isLassoMoved {
                return cp + selfShift
            }
            let dStart = outStart - rawStart
            let dEnd = outEnd - rawEnd
            return cp + (dStart + dEnd) * 0.5
        }
        return (outStart, outEnd, outCtrl)
    }

    // Project onto the same outline used to paint the shape. Work in the
    // unrotated target space and persist a local fraction for resize/rotation.
    @MainActor
    static func outlineCandidate(_ shape: ShapeObject, at point: Vec2,
                                         tolerance: Double) -> SnapCandidate? {
        let r = shape.rect
        guard r.width > 0, r.height > 0 else { return nil }
        let path = PaperCanvasUnderlayView.shapePath(for: shape,
            in: CGRect(x: r.x, y: r.y, width: r.width, height: r.height))
        var best = Vec2.zero
        var distance = Double.infinity
        func segment(_ a: Vec2, _ b: Vec2) {
            let d = b - a
            guard d.lengthSquared > 0 else { return }
            let v = point - a
            let t = min(1, max(0, (v.x * d.x + v.y * d.y) / d.lengthSquared))
            let p = a + d * t
            let error = (point - p).lengthSquared
            if error < distance { distance = error; best = p }
        }
        // Subdivide only curved portions, stopping at subpixel flatness.
        func cubic(_ a: Vec2, _ b: Vec2, _ c: Vec2, _ d: Vec2, depth: Int = 0) {
            if depth >= 12 || (HoldToSnapRecognizer.pointToSegmentDistance(b, a, d) <= tolerance &&
                              HoldToSnapRecognizer.pointToSegmentDistance(c, a, d) <= tolerance) {
                segment(a, d)
                return
            }
            let ab = (a + b) * 0.5, bc = (b + c) * 0.5, cd = (c + d) * 0.5
            let left = (ab + bc) * 0.5, right = (bc + cd) * 0.5
            let mid = (left + right) * 0.5
            cubic(a, ab, left, mid, depth: depth + 1)
            cubic(mid, right, cd, d, depth: depth + 1)
        }
        func vec(_ p: CGPoint) -> Vec2 { Vec2(Double(p.x), Double(p.y)) }
        var cursor = Vec2.zero, first = Vec2.zero
        path.forEach { element in
            switch element {
            case .move(let p): first = vec(p); cursor = first
            case .line(let p): segment(cursor, vec(p)); cursor = vec(p)
            case .quadCurve(let p, let control):
                let end = vec(p), q = vec(control)
                cubic(cursor, cursor + (q - cursor) * (2.0 / 3), end + (q - end) * (2.0 / 3), end)
                cursor = end
            case .curve(let p, let a, let b):
                cubic(cursor, vec(a), vec(b), vec(p))
                cursor = vec(p)
            case .closeSubpath: segment(cursor, first); cursor = first
            }
        }
        guard distance.isFinite else { return nil }
        let fraction = Vec2((best.x - r.midX) / r.width, (best.y - r.midY) / r.height)
        let edge: ConnectorAnchorEdge = abs(fraction.x) >= abs(fraction.y)
            ? (fraction.x < 0 ? .left : .right) : (fraction.y < 0 ? .top : .bottom)
        let snapped = worldPoint(on: r, rotation: shape.rotation, normalized: fraction)
        let attachment = ArrowEndpointAttachment(targetID: shape.id, targetKind: .shape,
                                                 anchor: edge, normalizedAnchor: fraction)
        return SnapCandidate(attachment: attachment, snappedPoint: snapped, targetRect: r,
                             targetRotation: shape.rotation, anchorEdgePoints: [],
                             cornerPoints: [(fraction, snapped)])
    }

    /// Finds the highest-priority canvas element under or near `point` to snap an arrow endpoint to.
    @MainActor
    public static func findSnapCandidate(
        at point: Vec2,
        in doc: VeritasDocument,
        excludingShapeID: UUID? = nil,
        oppositeEndpoint: Vec2? = nil,
        edgeSnapRadius: Double = 14.0,
        bodyMargin: Double = 12.0
    ) -> SnapCandidate? {
        if let id = excludingShapeID,
           let connector = doc.shapes.first(where: { $0.id == id }),
           !connector.canParticipateInChain { return nil }

        func unrotate(_ p: Vec2, rect: RectD, rotation: Double) -> Vec2 {
            guard abs(rotation) > 1e-4 else { return p }
            let cx = rect.midX
            let cy = rect.midY
            let dx = p.x - cx
            let dy = p.y - cy
            let cosR = cos(-rotation)
            let sinR = sin(-rotation)
            return Vec2(cx + dx * cosR - dy * sinR, cy + dx * sinR + dy * cosR)
        }

        var items: [(id: UUID, kind: ConnectorTargetKind, rect: RectD, rotation: Double, z: Double)] = []
        for tbl in doc.tables {
            items.append((tbl.id, .table, tbl.rect, tbl.rotation, tbl.zOrder))
        }
        for med in doc.mediaEmbeds {
            items.append((med.id, .mediaEmbed, med.rect, med.rotation, med.zOrder))
        }
        for st in doc.stickers {
            items.append((st.id, .sticker, st.rect, st.rotation, st.zOrder))
        }
        for box in doc.textBoxes {
            items.append((box.id, .textBox, box.rect, box.rotation, box.zOrder))
        }
        for img in doc.images {
            items.append((img.id, .image, img.rect, img.rotation, img.zOrder))
        }
        for sh in doc.shapes where sh.id != excludingShapeID && sh.canStartChain {
            items.append((sh.id, .shape, sh.rect, sh.rotation, sh.zOrder))
        }
        if doc.layoutMode == .whiteboard {
            for pg in doc.pages where pg.pdfAssetFilename != nil {
                items.append((pg.id, .whiteboardPDF, whiteboardPDFRect(for: pg), pg.rotation, -50.0))
            }
        }

        // Check foreground elements first, breaking ties by smaller area so nested items win over containers.
        let ordered = items.sorted { a, b in
            if abs(a.z - b.z) > 1e-3 { return a.z > b.z }
            return (a.rect.width * a.rect.height) < (b.rect.width * b.rect.height)
        }

        for item in ordered {
            let localPt = unrotate(point, rect: item.rect, rotation: item.rotation)
            let margin = item.kind == .shape ? max(bodyMargin, edgeSnapRadius) : bodyMargin
            let hitRect = item.rect.insetBy(dx: -margin, dy: -margin)
            guard hitRect.contains(localPt) else { continue }

            if item.kind == .shape {
                guard let shape = doc.shapes.first(where: { $0.id == item.id }),
                      let candidate = outlineCandidate(shape, at: localPt, tolerance: edgeSnapRadius / 64)
                else { continue }
                // Empty corners of a triangle or ellipse are not part of its edge.
                if candidate.snappedPoint.distance(to: point) <= edgeSnapRadius { return candidate }
                if excludingShapeID != nil { continue }
                // Preserve body attachment when initially drawing into a shape.
                if PaperCanvasUnderlayView.shapePath(for: shape, in: CGRect(x: item.rect.x, y: item.rect.y,
                    width: item.rect.width, height: item.rect.height)).contains(CGPoint(x: localPt.x, y: localPt.y)) {
                    return candidate
                }
                continue
            }
            let anchors = edgeAnchorPoints(for: item.rect, rotation: item.rotation)
            let corners = cornerAnchorPoints(for: item.rect, rotation: item.rotation)
            let nearestEdge = anchors.min(by: { $0.point.distance(to: point) < $1.point.distance(to: point) })
            let nearestCorner = corners.min(by: { $0.point.distance(to: point) < $1.point.distance(to: point) })
            let edgeDist = nearestEdge?.point.distance(to: point) ?? .greatestFiniteMagnitude
            let cornerDist = nearestCorner?.point.distance(to: point) ?? .greatestFiniteMagnitude
            if min(edgeDist, cornerDist) <= edgeSnapRadius {
                if cornerDist < edgeDist, let corner = nearestCorner {
                    let att = ArrowEndpointAttachment(
                        targetID: item.id,
                        targetKind: item.kind,
                        anchor: .auto,
                        normalizedAnchor: corner.normalized
                    )
                    return SnapCandidate(
                        attachment: att,
                        snappedPoint: corner.point,
                        targetRect: item.rect,
                        targetRotation: item.rotation,
                        anchorEdgePoints: anchors,
                        cornerPoints: corners
                    )
                }
                if let edge = nearestEdge {
                    let att = ArrowEndpointAttachment(targetID: item.id, targetKind: item.kind, anchor: edge.edge)
                    return SnapCandidate(
                        attachment: att,
                        snappedPoint: edge.point,
                        targetRect: item.rect,
                        targetRotation: item.rotation,
                        anchorEdgePoints: anchors,
                        cornerPoints: corners
                    )
                }
            }

            let autoPt = anchorPoint(on: item.rect, rotation: item.rotation, anchor: .auto, towards: oppositeEndpoint ?? point)
            let att = ArrowEndpointAttachment(targetID: item.id, targetKind: item.kind, anchor: .auto)
            return SnapCandidate(
                attachment: att,
                snappedPoint: autoPt,
                targetRect: item.rect,
                targetRotation: item.rotation,
                anchorEdgePoints: anchors,
                cornerPoints: corners
            )
        }
        return nil
    }

    public static func arrowBoundingRect(start: Vec2, end: Vec2, control: Vec2?) -> RectD {
        let pts = control.map { [start, end, $0] } ?? [start, end]
        let b = RectD.bounding(points: pts, padding: 6.0)
        return RectD(x: b.x, y: b.y, width: max(16.0, b.width), height: max(16.0, b.height))
    }

    public static func arrowBoundingRect(points: [Vec2]) -> RectD {
        let b = RectD.bounding(points: points, padding: 6.0)
        return RectD(x: b.x, y: b.y, width: max(16.0, b.width), height: max(16.0, b.height))
    }

    /// Recomputes coordinates & bounding rects for all attached arrows in `doc`,
    /// preserving attachment links while detaching if the referenced target was removed.
    public static func syncAttachedArrows(
        in doc: inout VeritasDocument,
        pageIndexForPoint: ((Vec2) -> Int)? = nil
    ) {
        for i in doc.shapes.indices {
            guard doc.shapes[i].isConnectorLike else { continue }
            var shape = doc.shapes[i]
            var didChangeAttachment = false

            if let sAtt = shape.startAttachment,
               targetGeometry(id: sAtt.targetID, kind: sAtt.targetKind, in: doc) == nil {
                shape.startAttachment = nil
                didChangeAttachment = true
            }
            if let eAtt = shape.endAttachment,
               targetGeometry(id: eAtt.targetID, kind: eAtt.targetKind, in: doc) == nil {
                shape.endAttachment = nil
                didChangeAttachment = true
            }
            guard shape.startAttachment != nil || shape.endAttachment != nil || didChangeAttachment else { continue }

            let oldStart = shape.lineStart ?? Vec2(shape.rect.x, shape.rect.y)
            let oldEnd = shape.lineEnd ?? Vec2(shape.rect.maxX, shape.rect.maxY)
            let oldRoute = shape.kind == .orthogonalArrow ? orthogonalRoute(for: shape) : []
            let resolved = resolvedEndpoints(for: shape, in: doc, overrides: nil)
            let d = ((resolved.start - oldStart) + (resolved.end - oldEnd)) * 0.5

            shape.lineStart = resolved.start
            shape.lineEnd = resolved.end
            shape.controlPoint = resolved.control
            if shape.kind == .orthogonalArrow {
                // Keep the user's bends: stretch the existing route to the new endpoints
                // instead of resetting to a default Z whenever an attached shape moves.
                if shape.orthogonalWaypoints?.isEmpty == false,
                   let reortho = OrthogonalConnectorRouter.reorthogonalizedRoute(
                       oldRoute: oldRoute,
                       newStart: resolved.start,
                       newEnd: resolved.end
                   ) {
                    shape.orthogonalWaypoints = OrthogonalConnectorRouter.interiorPoints(from: reortho)
                } else {
                    shape.orthogonalWaypoints = nil
                }
                let route = orthogonalRoute(for: shape)
                shape.rect = arrowBoundingRect(points: route)
            } else {
                shape.rect = arrowBoundingRect(start: resolved.start, end: resolved.end, control: resolved.control)
            }
            if let pIdxFn = pageIndexForPoint {
                let mid = (resolved.start + resolved.end) * 0.5
                shape.pageIndex = pIdxFn(mid)
            }
            if !shape.erasedPaths.isEmpty {
                if abs(d.x) > 1e-4 || abs(d.y) > 1e-4 {
                    for eIdx in shape.erasedPaths.indices {
                        shape.erasedPaths[eIdx].points = shape.erasedPaths[eIdx].points.map { $0 + d }
                    }
                }
            }
            doc.shapes[i] = shape
        }
    }
}

private extension SelectionAlignmentCommand {
    var isDistributeCommand: Bool {
        self == .distributeHorizontally || self == .distributeVertically
    }
}
