import Foundation
import DocumentModel

/// Quadtree-based spatial stroke index for fast viewport culling, lasso hit-testing, and vector erasing at 10,000+ strokes.
public final class SpatialStrokeIndex {
    private final class Node {
        let bounds: RectD
        let depth: Int
        var items: [(id: UUID, bounds: RectD)] = []
        var children: [Node]?

        init(bounds: RectD, depth: Int) {
            self.bounds = bounds
            self.depth = depth
        }
    }

    private let maxItemsPerNode = 16
    private let maxDepth = 12
    private let worldBounds: RectD
    private var root: Node
    private var strokesById: [UUID: InkStroke] = [:]
    /// Strokes whose bounds never intersect `root.bounds` (e.g. pages beyond the fixed world height) so ink never vanishes.
    private var overflowItems: [(id: UUID, bounds: RectD)] = []
    /// Monotonic draw order so overlapping strokes keep exact Z-order across pan/zoom/subdivide.
    private var insertionOrder: [UUID: Int] = [:]
    private var nextOrder: Int = 0

    public init(worldBounds: RectD = RectD(x: -100_000, y: -100_000, width: 200_000, height: 1_200_000)) {
        self.worldBounds = worldBounds
        self.root = Node(bounds: worldBounds, depth: 0)
    }

    public var count: Int { strokesById.count }
    /// Pane caches must also notice same-count replacements and empty rebuilds.
    public private(set) var revision: UInt64 = 0
    private var filledIDs = Set<UUID>()
    public var hasFilledInk: Bool { !filledIDs.isEmpty }

    public func rebuild(from strokes: [InkStroke]) {
        revision &+= 1
        // Expand the root to enclose every stroke (with generous padding) before inserting so deep pages are never dropped.
        var bounds = worldBounds
        if !strokes.isEmpty {
            var minX = Double.infinity
            var minY = Double.infinity
            var maxX = -Double.infinity
            var maxY = -Double.infinity
            for s in strokes {
                let b = s.bounds
                minX = min(minX, b.minX)
                minY = min(minY, b.minY)
                maxX = max(maxX, b.maxX)
                maxY = max(maxY, b.maxY)
            }
            if minX.isFinite && minY.isFinite && maxX.isFinite && maxY.isFinite {
                let padding = max(max(maxX - minX, maxY - minY) * 0.10, 4_096.0)
                let strokeBounds = RectD(
                    x: minX - padding,
                    y: minY - padding,
                    width: (maxX - minX) + padding * 2.0,
                    height: (maxY - minY) + padding * 2.0
                )
                bounds = bounds.union(strokeBounds)
            }
        }

        root = Node(bounds: bounds, depth: 0)
        strokesById.removeAll(keepingCapacity: true)
        filledIDs.removeAll(keepingCapacity: true)
        overflowItems.removeAll(keepingCapacity: true)
        insertionOrder.removeAll(keepingCapacity: true)
        nextOrder = 0
        for s in strokes {
            insert(s)
        }
    }

    public func insert(_ stroke: InkStroke) {
        revision &+= 1
        strokesById[stroke.id] = stroke
        if stroke.fillColor != nil { filledIDs.insert(stroke.id) }
        else if !filledIDs.isEmpty { filledIDs.remove(stroke.id) }
        insertionOrder[stroke.id] = nextOrder
        nextOrder += 1
        overflowItems.removeAll { $0.id == stroke.id }
        if root.bounds.intersects(stroke.bounds) {
            insert(id: stroke.id, itemBounds: stroke.bounds, into: root)
        } else {
            // Never silently drop out-of-world ink; keep it queryable outside the tree
            overflowItems.append((stroke.id, stroke.bounds))
        }
    }

    public func remove(id: UUID) {
        revision &+= 1
        let existing = strokesById.removeValue(forKey: id)
        filledIDs.remove(id)
        insertionOrder.removeValue(forKey: id)
        overflowItems.removeAll { $0.id == id }
        if let bounds = existing?.bounds {
            remove(id: id, bounds: bounds, from: root)
        } else {
            remove(id: id, from: root)
        }
    }

    public func remove(id: UUID, bounds: RectD) {
        revision &+= 1
        strokesById.removeValue(forKey: id)
        filledIDs.remove(id)
        insertionOrder.removeValue(forKey: id)
        overflowItems.removeAll { $0.id == id }
        remove(id: id, bounds: bounds, from: root)
    }

    /// Updates a stroke's cached geometry/bounds **without changing its draw order**.
    /// Used for live previews (e.g. rotating a paper sticker's attached ink) so the
    /// Metal renderer reflects the movement immediately instead of after the next
    /// commit/reload, while overlapping strokes keep their exact Z-order.
    public func updatePreservingOrder(_ stroke: InkStroke) {
        revision &+= 1
        guard let existing = strokesById[stroke.id] else {
            insert(stroke)
            return
        }
        strokesById[stroke.id] = stroke
        if stroke.fillColor != nil { filledIDs.insert(stroke.id) }
        else if !filledIDs.isEmpty { filledIDs.remove(stroke.id) }
        overflowItems.removeAll { $0.id == stroke.id }
        remove(id: stroke.id, bounds: existing.bounds, from: root)
        if root.bounds.intersects(stroke.bounds) {
            insert(id: stroke.id, itemBounds: stroke.bounds, into: root)
        } else {
            overflowItems.append((stroke.id, stroke.bounds))
        }
    }

    public func stroke(for id: UUID) -> InkStroke? {
        strokesById[id]
    }

    public func queryIDs(in rect: RectD) -> [UUID] {
        var result: [UUID] = []
        var seen: Set<UUID> = []
        query(rect: rect, node: root, result: &result, seen: &seen)
        for item in overflowItems where item.bounds.intersects(rect) {
            if seen.insert(item.id).inserted {
                result.append(item.id)
            }
        }
        // Restore exact chronological draw order so overlapping strokes never swap Z-order
        let ordered = result.enumerated().map { (order: insertionOrder[$1] ?? 0, index: $0, id: $1) }
        return ordered
            .sorted { $0.order == $1.order ? $0.index < $1.index : $0.order < $1.order }
            .map { $0.id }
    }

    public func queryStrokes(in rect: RectD, pageIndex: Int? = nil) -> [InkStroke] {
        queryIDs(in: rect).compactMap { id in
            guard let stroke = strokesById[id] else { return nil }
            if let pageIndex, stroke.pageIndex != pageIndex { return nil }
            return stroke
        }
    }

    /// Whole-stroke eraser hit test against an eraser circle path.
    public func strokesIntersecting(point: Vec2, radius: Double, pageIndex: Int? = nil) -> [InkStroke] {
        let queryRect = RectD(x: point.x - radius * 2.5, y: point.y - radius * 2.5, width: radius * 5.0, height: radius * 5.0)
        return queryStrokes(in: queryRect, pageIndex: pageIndex).filter { stroke in
            stroke.segments.contains { seg in
                let hitDist = radius + max(seg.width0, seg.width1) * 0.45
                return segmentDistanceToCubic(seg, point, point) <= hitDist
            }
        }
    }

    /// Continuous whole-eraser sweep. A fast drag can cross a narrow line
    /// even when neither touch sample lands on that line.
    public func wholeEraseHits(from a: Vec2, to b: Vec2, radius: Double,
                               excluding: Set<UUID>) -> [UUID] {
        let box = RectD(x: min(a.x, b.x) - radius, y: min(a.y, b.y) - radius,
                        width: abs(b.x - a.x) + 2 * radius, height: abs(b.y - a.y) + 2 * radius)
        return queryIDs(in: box).filter { id in
            guard !excluding.contains(id), let stroke = strokesById[id] else { return false }
            return stroke.segments.contains { segment in
                let padding = max(segment.width0, segment.width1) * 0.45
                return segmentDistanceToCubic(segment, a, b) <= radius + padding
            }
        }
    }

    /// Partial eraser: splits intersecting strokes cleanly using De Casteljau cubic bisection so untouched curve regions stay intact.
    public struct PartialEraseResult: Sendable {
        public var removedStrokeIDs: [UUID]
        public var replacementStrokes: [InkStroke]
    }

    /// Recover a gesture whose native canvas must go away before the bitmap
    /// edit is published. Only the captured originals participate. Intermediate
    /// fragments stay private so history sees one edit for the entire swipe.
    public static func replayErase(originals: [InkStroke], samples: [(point: Vec2, radius: Double)],
                                   whole: Bool) -> PartialEraseResult {
        let scratch = SpatialStrokeIndex()
        scratch.rebuild(from: originals)
        // Bin the swept capsules once. Walking the same long curve and
        // rebuilding its fragments at every Pencil sample stalls tool changes.
        typealias Sweep = (a: Vec2, b: Vec2, radius: Double, bounds: RectD)
        var sweeps: [UUID: [Sweep]] = [:]
        var last: Vec2?
        for sample in samples {
            let a = last ?? sample.point, b = sample.point, r = sample.radius
            last = b
            let box = RectD(x: min(a.x, b.x) - r, y: min(a.y, b.y) - r,
                            width: abs(a.x - b.x) + 2*r, height: abs(a.y - b.y) + 2*r)
            for id in scratch.queryIDs(in: box) {
                sweeps[id, default: []].append((a, b, r, box))
            }
        }
        var result = PartialEraseResult(removedStrokeIDs: [], replacementStrokes: [])
        for stroke in originals {
            guard let nearby = sweeps[stroke.id] else { continue }
            var hit = false
            var run: [CubicInkSegment] = []
            var runs: [[CubicInkSegment]] = []
            for segment in stroke.segments {
                let padding = max(segment.width0, segment.width1) * 0.45
                let x0 = min(segment.p0.x, segment.cp1.x, segment.cp2.x, segment.p1.x) - padding
                let x1 = max(segment.p0.x, segment.cp1.x, segment.cp2.x, segment.p1.x) + padding
                let y0 = min(segment.p0.y, segment.cp1.y, segment.cp2.y, segment.p1.y) - padding
                let y1 = max(segment.p0.y, segment.cp1.y, segment.cp2.y, segment.p1.y) + padding
                var pieces = [segment]
                for sweep in nearby {
                    let box = sweep.bounds
                    if box.maxX < x0 || box.minX > x1 || box.maxY < y0 || box.minY > y1 { continue }
                    let radius = sweep.radius + padding
                    if scratch.segmentDistanceToCubic(segment, sweep.a, sweep.b) > radius { continue }
                    hit = true
                    if whole { break }
                    pieces = pieces.flatMap {
                        scratch.splitCubicExcludingEraser($0, pointA: sweep.a, pointB: sweep.b,
                                                          hitRadius: radius, depth: 0)
                    }
                    if pieces.isEmpty { break }
                }
                if whole && hit { break }
                if pieces.isEmpty && !run.isEmpty { runs.append(run); run = [] }
                for piece in pieces {
                    if let previous = run.last, previous.p1.distance(to: piece.p0) > 0.001 {
                        runs.append(run)
                        run = []
                    }
                    run.append(piece)
                }
            }
            guard hit else { continue }
            result.removedStrokeIDs.append(stroke.id)
            if whole { continue }
            if !run.isEmpty { runs.append(run) }
            for segments in runs {
                var fragment = stroke
                fragment.id = UUID()
                fragment.nativeInk = nil
                fragment.segments = segments
                fragment.recomputeBounds()
                if fragment.isRenderableInk { result.replacementStrokes.append(fragment) }
            }
        }
        return result
    }

    public func erasePartial(from pointA: Vec2, to pointB: Vec2, radius: Double, pageIndex: Int? = nil,
                             excluding nativeIDs: Set<UUID> = []) -> PartialEraseResult {
        let minX = min(pointA.x, pointB.x) - radius * 3.0
        let minY = min(pointA.y, pointB.y) - radius * 3.0
        let maxX = max(pointA.x, pointB.x) + radius * 3.0
        let maxY = max(pointA.y, pointB.y) + radius * 3.0
        let candidates = queryStrokes(in: RectD(x: minX, y: minY, width: maxX - minX, height: maxY - minY), pageIndex: pageIndex)

        var removed: [UUID] = []
        var added: [InkStroke] = []

        for stroke in candidates where !nativeIDs.contains(stroke.id) {
            var currentRun: [CubicInkSegment] = []
            var newRuns: [[CubicInkSegment]] = []
            var hitAny = false

            for seg in stroke.segments {
                let hitRadius = radius + max(seg.width0, seg.width1) * 0.45
                let dist = segmentDistanceToCubic(seg, pointA, pointB)
                if dist <= hitRadius {
                    hitAny = true
                    let surviving = splitCubicExcludingEraser(seg, pointA: pointA, pointB: pointB, hitRadius: hitRadius, depth: 0)
                    for piece in surviving {
                        if let prev = currentRun.last, prev.p1.distance(to: piece.p0) > 1.5 {
                            newRuns.append(currentRun)
                            currentRun.removeAll(keepingCapacity: true)
                        }
                        currentRun.append(piece)
                    }
                    if surviving.isEmpty && !currentRun.isEmpty {
                        newRuns.append(currentRun)
                        currentRun.removeAll(keepingCapacity: true)
                    }
                } else {
                    currentRun.append(seg)
                }
            }
            if !currentRun.isEmpty {
                newRuns.append(currentRun)
            }

            if hitAny {
                removed.append(stroke.id)
                for run in newRuns where !run.isEmpty {
                    let sub = InkStroke(
                        id: UUID(),
                        tool: stroke.tool,
                        dashPattern: stroke.dashPattern,
                        color: stroke.color,
                        fillColor: stroke.fillColor,
                        baseWidth: stroke.baseWidth,
                        nibAngle: stroke.nibAngle,
                        pageIndex: stroke.pageIndex,
                        createdAtMs: stroke.createdAtMs,
                        audioOffsetSeconds: stroke.audioOffsetSeconds,
                        parentStickerID: stroke.parentStickerID,
                        groupID: stroke.groupID,
                        segments: run,
                        colorMode: stroke.colorMode,
                        authoredPaperDark: stroke.authoredPaperDark
                    )
                    if sub.isRenderableInk {
                        added.append(sub)
                    }
                }
            }
        }

        return PartialEraseResult(removedStrokeIDs: removed, replacementStrokes: added)
    }

    /// Recursively bisects a long cubic segment via De Casteljau so erasing 1 spot on a long line never deletes distant ink.
    private func splitCubicExcludingEraser(
        _ seg: CubicInkSegment,
        pointA: Vec2,
        pointB: Vec2,
        hitRadius: Double,
        depth: Int
    ) -> [CubicInkSegment] {
        let dist = segmentDistanceToCubic(seg, pointA, pointB)
        if dist > hitRadius {
            return [seg]
        }
        let chord = seg.p0.distance(to: seg.p1)
        guard depth < 6, chord > max(4.0, hitRadius * 0.65) else {
            return []
        }
        let (left, right) = bisectCubic(seg)
        return splitCubicExcludingEraser(left, pointA: pointA, pointB: pointB, hitRadius: hitRadius, depth: depth + 1)
            + splitCubicExcludingEraser(right, pointA: pointA, pointB: pointB, hitRadius: hitRadius, depth: depth + 1)
    }

    private func bisectCubic(_ s: CubicInkSegment) -> (CubicInkSegment, CubicInkSegment) {
        let m01 = (s.p0 + s.cp1) * 0.5
        let m12 = (s.cp1 + s.cp2) * 0.5
        let m23 = (s.cp2 + s.p1) * 0.5
        let m012 = (m01 + m12) * 0.5
        let m123 = (m12 + m23) * 0.5
        let mid = (m012 + m123) * 0.5
        let midW = (s.width0 + s.width1) * 0.5
        let midF = (s.force0 + s.force1) * 0.5
        let midAlt = (s.altitude0 + s.altitude1) * 0.5
        let midAz = (s.azimuth0 + s.azimuth1) * 0.5

        let left = CubicInkSegment(
            p0: s.p0, cp1: m01, cp2: m012, p1: mid,
            width0: s.width0, width1: midW,
            force0: s.force0, force1: midF,
            altitude0: s.altitude0, altitude1: midAlt,
            azimuth0: s.azimuth0, azimuth1: midAz
        )
        let right = CubicInkSegment(
            p0: mid, cp1: m123, cp2: m23, p1: s.p1,
            width0: midW, width1: s.width1,
            force0: midF, force1: s.force1,
            altitude0: midAlt, altitude1: s.altitude1,
            azimuth0: midAz, azimuth1: s.azimuth1
        )
        return (left, right)
    }

    private func segmentDistanceToCubic(_ seg: CubicInkSegment, _ pointA: Vec2, _ pointB: Vec2) -> Double {
        let p25 = StrokeTessellator.evalCubic(seg.p0, seg.cp1, seg.cp2, seg.p1, t: 0.25)
        let p50 = StrokeTessellator.evalCubic(seg.p0, seg.cp1, seg.cp2, seg.p1, t: 0.50)
        let p75 = StrokeTessellator.evalCubic(seg.p0, seg.cp1, seg.cp2, seg.p1, t: 0.75)
        let d0 = segmentToSegmentDistance(seg.p0, p25, pointA, pointB)
        let d1 = segmentToSegmentDistance(p25, p50, pointA, pointB)
        let d2 = segmentToSegmentDistance(p50, p75, pointA, pointB)
        let d3 = segmentToSegmentDistance(p75, seg.p1, pointA, pointB)
        return min(min(d0, d1), min(d2, d3))
    }

    /// Polygon point-in-lasso test for lasso tool selection (samples cubic curve & tight edge intersections).
    public func strokesInsidePolygon(_ polygon: [Vec2], pageIndex: Int? = nil) -> [InkStroke] {
        guard polygon.count >= 3 else { return [] }
        let polyBounds = RectD.bounding(points: polygon, padding: 4)
        return queryStrokes(in: polyBounds, pageIndex: pageIndex).filter { stroke in
            guard stroke.bounds.intersects(polyBounds) else { return false }
            return stroke.segments.contains { seg in
                let p25 = StrokeTessellator.evalCubic(seg.p0, seg.cp1, seg.cp2, seg.p1, t: 0.25)
                let p50 = StrokeTessellator.evalCubic(seg.p0, seg.cp1, seg.cp2, seg.p1, t: 0.50)
                let p75 = StrokeTessellator.evalCubic(seg.p0, seg.cp1, seg.cp2, seg.p1, t: 0.75)
                let pts = [seg.p0, p25, p50, p75, seg.p1]
                if pts.contains(where: { pointInPolygon($0, polygon) }) {
                    return true
                }
                for idx in 0..<(pts.count - 1) {
                    if polylineIntersectsPolygonEdges(a: pts[idx], b: pts[idx + 1], polygon: polygon) {
                        return true
                    }
                }
                return false
            }
        }
    }

    /// Also check shapes / text boxes against lasso polygon without false-triggering when lasso sits purely inside an empty container.
    public func rectIntersectsPolygon(_ rect: RectD, polygon: [Vec2]) -> Bool {
        guard polygon.count >= 3 else { return false }
        let polyBounds = RectD.bounding(points: polygon, padding: 2)
        guard polyBounds.intersects(rect) else { return false }
        let corners = [
            Vec2(rect.minX, rect.minY),
            Vec2(rect.maxX, rect.minY),
            Vec2(rect.maxX, rect.maxY),
            Vec2(rect.minX, rect.maxY),
            Vec2(rect.midX, rect.midY)
        ]
        if corners.contains(where: { pointInPolygon($0, polygon) }) {
            return true
        }
        // Only match if lasso actually crosses at least one border edge of the shape/text rect
        let edges: [(Vec2, Vec2)] = [
            (corners[0], corners[1]),
            (corners[1], corners[2]),
            (corners[2], corners[3]),
            (corners[3], corners[0])
        ]
        return edges.contains { polylineIntersectsPolygonEdges(a: $0.0, b: $0.1, polygon: polygon) }
    }

    private func polylineIntersectsPolygonEdges(a: Vec2, b: Vec2, polygon: [Vec2]) -> Bool {
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            if segmentsIntersect(a, b, polygon[j], polygon[i]) {
                return true
            }
            j = i
        }
        return false
    }

    private func segmentsIntersect(_ p1: Vec2, _ p2: Vec2, _ q1: Vec2, _ q2: Vec2) -> Bool {
        func orient(_ a: Vec2, _ b: Vec2, _ c: Vec2) -> Double {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        let d1 = orient(p1, p2, q1)
        let d2 = orient(p1, p2, q2)
        let d3 = orient(q1, q2, p1)
        let d4 = orient(q1, q2, p2)
        return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) && ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0))
    }

    /// Returns true if `pt` lies inside `polygon` (or within `padding` distance of any edge).
    public func polygonContains(_ pt: Vec2, in polygon: [Vec2], padding: Double = 0) -> Bool {
        guard polygon.count >= 3 else { return false }
        if pointInPolygon(pt, polygon) { return true }
        guard padding > 0 else { return false }
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            if HoldToSnapRecognizer.pointToSegmentDistance(pt, polygon[j], polygon[i]) <= padding {
                return true
            }
            j = i
        }
        return false
    }

    private func pointInPolygon(_ pt: Vec2, _ polygon: [Vec2]) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let pi = polygon[i], pj = polygon[j]
            if ((pi.y > pt.y) != (pj.y > pt.y)) &&
                (pt.x < (pj.x - pi.x) * (pt.y - pi.y) / ((pj.y - pi.y) + 1e-12) + pi.x) {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    private func segmentToSegmentDistance(_ a1: Vec2, _ a2: Vec2, _ b1: Vec2, _ b2: Vec2) -> Double {
        if segmentsIntersect(a1, a2, b1, b2) { return 0.0 }
        let d1 = HoldToSnapRecognizer.pointToSegmentDistance(a1, b1, b2)
        let d2 = HoldToSnapRecognizer.pointToSegmentDistance(a2, b1, b2)
        let d3 = HoldToSnapRecognizer.pointToSegmentDistance(b1, a1, a2)
        let d4 = HoldToSnapRecognizer.pointToSegmentDistance(b2, a1, a2)
        return min(min(d1, d2), min(d3, d4))
    }

    // MARK: - Internal Quadtree Ops

    private func insert(id: UUID, itemBounds: RectD, into node: Node) {
        if !node.bounds.intersects(itemBounds) { return }
        if node.children == nil {
            node.items.append((id, itemBounds))
            if node.items.count > maxItemsPerNode && node.depth < maxDepth {
                subdivide(node)
            }
            return
        }
        // Mirror subdivide's exact rule: never duplicate a wide item into 3-4 subtrees
        let matching = node.children!.filter { $0.bounds.intersects(itemBounds) }
        if matching.count > 2 || matching.isEmpty {
            node.items.append((id, itemBounds))
        } else {
            for child in matching {
                insert(id: id, itemBounds: itemBounds, into: child)
            }
        }
    }

    private func subdivide(_ node: Node) {
        let hw = node.bounds.width * 0.5
        let hh = node.bounds.height * 0.5
        let x = node.bounds.x
        let y = node.bounds.y
        let d = node.depth + 1
        let children = [
            Node(bounds: RectD(x: x, y: y, width: hw, height: hh), depth: d),
            Node(bounds: RectD(x: x + hw, y: y, width: hw, height: hh), depth: d),
            Node(bounds: RectD(x: x, y: y + hh, width: hw, height: hh), depth: d),
            Node(bounds: RectD(x: x + hw, y: y + hh, width: hw, height: hh), depth: d)
        ]
        node.children = children
        let existing = node.items
        node.items.removeAll()
        for item in existing {
            let matching = children.filter { $0.bounds.intersects(item.bounds) }
            if matching.count > 2 || matching.isEmpty {
                node.items.append(item)
            } else {
                for child in matching {
                    insert(id: item.id, itemBounds: item.bounds, into: child)
                }
            }
        }
    }

    private func remove(id: UUID, from node: Node) {
        node.items.removeAll { $0.id == id }
        if let children = node.children {
            for c in children { remove(id: id, from: c) }
        }
    }

    private func remove(id: UUID, bounds: RectD, from node: Node) {
        guard node.bounds.intersects(bounds) else { return }
        node.items.removeAll { $0.id == id }
        if let children = node.children {
            for c in children { remove(id: id, bounds: bounds, from: c) }
        }
    }

    private func query(rect: RectD, node: Node, result: inout [UUID], seen: inout Set<UUID>) {
        guard node.bounds.intersects(rect) else { return }
        for item in node.items where item.bounds.intersects(rect) {
            if seen.insert(item.id).inserted {
                result.append(item.id)
            }
        }
        if let children = node.children {
            for child in children {
                query(rect: rect, node: child, result: &result, seen: &seen)
            }
        }
    }
}
