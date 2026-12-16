import Foundation
import DocumentModel

/// Turns a partially-erased shape into real geometry.
///
/// The erased band is cut out along the eraser's **own centre line** (offset by the band
/// half-width on each side), so each piece keeps the swipe's actual, imperfect edge instead of
/// a flattened straight chord, and carries no cut mask. A swipe that separates the shape yields
/// two pieces; a bite out of one outline edge yields the single notched piece. Masks from
/// earlier non-splitting gestures are preserved.
public enum ShapeEraseSplitter {

    /// Returns the replacement piece(s) when `shape` was cut by `eraserPath`, or `nil` to leave
    /// the masked shape untouched (locked / protected / no clean crossing).
    public static func split(shape: ShapeObject, eraserPath: [Vec2], radius: Double) -> [ShapeObject]? {
        guard !shape.isLocked, !shape.isEraseProtected else { return nil }
        guard eraserPath.count >= 2 else { return nil }
        if shape.isConnectorLike {
            return splitConnector(shape: shape, eraserPath: eraserPath, radius: radius)
        }
        return splitClosedShape(shape: shape, eraserPath: eraserPath, radius: radius)
    }

    // MARK: - Closed shapes

    private static func splitClosedShape(shape: ShapeObject, eraserPath: [Vec2], radius: Double) -> [ShapeObject]? {
        guard let polygon = outlinePolygon(for: shape), polygon.count >= 3 else { return nil }
        guard let bandCut = bandCutPath(polygon: polygon, path: eraserPath) else { return nil }
        // Cut the whole erased band out along the eraser's own centre line (not a straight
        // chord), so each piece keeps the eraser's real, imperfect edge and needs no mask.
        guard let pieces = subtractBand(
            from: polygon,
            cutPath: eraserPath,
            bandCut: bandCut,
            radius: max(1.0, radius)
        ) else { return nil }
        let shapes = pieces.compactMap { makeClosedPiece(from: shape, polygon: $0) }
        // A cut yields two pieces; a band that enters and leaves through the same outline edge
        // leaves one piece with the bite baked in.
        return shapes.isEmpty ? nil : shapes
    }

    /// Canvas-space outline of a closed shape (nil for line-like kinds). No convexity
    /// requirement: pieces produced by an earlier cut are concave and must stay erasable, and
    /// the band subtraction below works on any simple outline.
    private static func outlinePolygon(for shape: ShapeObject) -> [Vec2]? {
        let r = shape.rect
        guard r.width > 0.5, r.height > 0.5 else { return nil }

        let local: [Vec2]
        if let verts = shape.customVertices, verts.count >= 3 {
            local = verts
        } else {
            switch shape.kind {
            case .rectangle:
                if shape.cornerRadius > 0.5 {
                    local = roundedRectPolygon(cornerRadiusFraction: min(0.49, shape.cornerRadius / max(1.0, min(r.width, r.height))))
                } else {
                    local = [Vec2(0, 0), Vec2(1, 0), Vec2(1, 1), Vec2(0, 1)]
                }
            case .circle:
                local = (0..<48).map { i in
                    let a = Double(i) / 48.0 * 2.0 * .pi
                    return Vec2(0.5 + 0.5 * cos(a), 0.5 + 0.5 * sin(a))
                }
            case .triangle:
                local = [Vec2(0.5, 0), Vec2(1, 1), Vec2(0, 1)]
            case .diamond:
                local = [Vec2(0.5, 0), Vec2(1, 0.5), Vec2(0.5, 1), Vec2(0, 0.5)]
            case .hexagon:
                if let sides = shape.polygonSides, (5...8).contains(sides) {
                    local = regularPolygon(sides: sides)
                } else {
                    let dx = 0.25
                    local = [Vec2(dx, 0), Vec2(1 - dx, 0), Vec2(1, 0.5), Vec2(1 - dx, 1), Vec2(dx, 1), Vec2(0, 0.5)]
                }
            case .star, .connector, .arrow, .orthogonalArrow:
                return nil
            }
        }
        guard local.count >= 3 else { return nil }

        let cx = r.midX, cy = r.midY
        let cosR = cos(shape.rotation), sinR = sin(shape.rotation)
        return local.map { v in
            let px = r.x + v.x * r.width
            let py = r.y + v.y * r.height
            if abs(shape.rotation) < 1e-6 { return Vec2(px, py) }
            let dx = px - cx, dy = py - cy
            return Vec2(cx + dx * cosR - dy * sinR, cy + dx * sinR + dy * cosR)
        }
    }

    private static func makeClosedPiece(from shape: ShapeObject, polygon: [Vec2]) -> ShapeObject? {
        guard polygon.count >= 3, abs(signedArea(polygon)) > 12.0 else { return nil }
        var minX = polygon[0].x, minY = polygon[0].y, maxX = polygon[0].x, maxY = polygon[0].y
        for p in polygon {
            minX = min(minX, p.x); minY = min(minY, p.y)
            maxX = max(maxX, p.x); maxY = max(maxY, p.y)
        }
        let w = max(1.0, maxX - minX)
        let h = max(1.0, maxY - minY)
        var piece = shape
        piece.id = UUID()
        piece.rect = RectD(x: minX, y: minY, width: w, height: h)
        piece.rotation = 0
        piece.cornerRadius = 0
        piece.isLocked = false
        piece.groupID = nil
        piece.customVertices = polygon.map { Vec2(($0.x - minX) / w, ($0.y - minY) / h) }
        // Keep line endpoints/waypoints out of play for a filled piece.
        piece.lineStart = nil
        piece.lineEnd = nil
        piece.controlPoint = nil
        piece.orthogonalWaypoints = nil
        // The new cut is baked into the polygon, so the pieces carry no mask of their own.
        piece.erasedPaths = []
        return piece.isRenderableShape ? piece : nil
    }

    // MARK: - Lines & arrows

    private static func splitConnector(shape: ShapeObject, eraserPath: [Vec2], radius: Double) -> [ShapeObject]? {
        let half = max(1.0, radius)
        if shape.kind == .orthogonalArrow {
            let route = UniversalConnectorHelper.orthogonalRoute(for: shape)
            guard route.count >= 2 else { return nil }
            let cuts = sortedAlongRoute(orderedCrossings(polyline: route, path: eraserPath, closed: false), route: route)
            guard !cuts.isEmpty else { return nil }
            var segments: [[Vec2]] = []
            var current: [Vec2] = [route[0]]
            for cut in cuts {
                let (back, forward) = bandEnds(route: route, cut: cut, half: half)
                if current.last!.distance(to: back) > 0.5 {
                    current.append(back)
                    segments.append(current)
                }
                current = [forward]
            }
            current.append(route[route.count - 1])
            if current.count >= 2, current[0].distance(to: current[current.count - 1]) > 0.5 {
                segments.append(current)
            }
            let pieces = segments.compactMap { makeOrthoPiece(from: shape, route: $0) }
            return pieces.count >= 2 ? pieces : nil
        }

        // Straight connectors and straight arrows only — a bent (controlPoint) arrow keeps
        // its mask rather than being approximated.
        guard shape.controlPoint == nil else { return nil }
        let s = shape.lineStart ?? Vec2(shape.rect.x, shape.rect.y)
        let e = shape.lineEnd ?? Vec2(shape.rect.maxX, shape.rect.maxY)
        let cuts = orderedCrossings(polyline: [s, e], path: eraserPath, closed: false)
            .sorted { $0.distance(to: s) < $1.distance(to: s) }
        guard !cuts.isEmpty else { return nil }
        let dir = (e - s).normalized()
        var pieces: [ShapeObject] = []
        var current = s
        for cut in cuts {
            let halfGap = cutHalfGap(connectorDir: dir, cut: cut, eraserPath: eraserPath, radius: half)
            let before = cut - dir * halfGap
            let after = cut + dir * halfGap
            if current.distance(to: before) > 1.0 {
                pieces.append(makeStraightPiece(from: shape, start: current, end: before))
            }
            current = after
        }
        if current.distance(to: e) > 1.0 {
            pieces.append(makeStraightPiece(from: shape, start: current, end: e))
        }
        return pieces.count >= 2 ? pieces : nil
    }

    private static func makeStraightPiece(from shape: ShapeObject, start: Vec2, end: Vec2) -> ShapeObject {
        var piece = shape
        piece.id = UUID()
        piece.lineStart = start
        piece.lineEnd = end
        piece.controlPoint = nil
        piece.orthogonalWaypoints = nil
        piece.rotation = 0
        piece.groupID = nil
        piece.rect = UniversalConnectorHelper.arrowBoundingRect(start: start, end: end, control: nil)
        piece.erasedPaths = []
        return piece
    }

    private static func makeOrthoPiece(from shape: ShapeObject, route: [Vec2]) -> ShapeObject? {
        let cleaned = OrthogonalConnectorRouter.cleaned(route)
        guard cleaned.count >= 2,
              let start = cleaned.first,
              let end = cleaned.last,
              start.distance(to: end) > 1.0 else { return nil }
        var piece = shape
        piece.id = UUID()
        piece.lineStart = start
        piece.lineEnd = end
        piece.controlPoint = nil
        piece.rotation = 0
        piece.groupID = nil
        piece.orthogonalWaypoints = OrthogonalConnectorRouter.interiorPoints(from: cleaned)
        piece.rect = UniversalConnectorHelper.arrowBoundingRect(points: cleaned)
        piece.erasedPaths = []
        return piece
    }

    // MARK: - Geometry helpers

    /// Orders cut points by their position along `route` (arc length), so connectors split
    /// into segments that follow the line from start to end.
    private static func sortedAlongRoute(_ cuts: [Vec2], route: [Vec2]) -> [Vec2] {
        cuts.sorted { arcLength(of: $0, along: route) < arcLength(of: $1, along: route) }
    }

    private static func arcLength(of p: Vec2, along route: [Vec2]) -> Double {
        guard route.count >= 2 else { return 0 }
        var acc = 0.0
        var best = Double.greatestFiniteMagnitude
        var bestLen = 0.0
        for i in 0..<(route.count - 1) {
            let a = route[i], b = route[i + 1]
            let d = pointToSegmentDistance(p, a, b)
            if d < best {
                best = d
                bestLen = acc + p.distance(to: a)
            }
            acc += a.distance(to: b)
        }
        return bestLen
    }

    /// Returns the two points `half` before and after `cut` along `route`, so a connector
    /// piece stops at the near edge of the erased band on each side (a real gap, no mask).
    private static func bandEnds(route: [Vec2], cut: Vec2, half: Double) -> (Vec2, Vec2) {
        guard route.count >= 2 else { return (cut, cut) }
        var bestIdx = 0
        var bestD = Double.greatestFiniteMagnitude
        for i in 0..<(route.count - 1) {
            let d = pointToSegmentDistance(cut, route[i], route[i + 1])
            if d < bestD { bestD = d; bestIdx = i }
        }
        let a = route[bestIdx], b = route[bestIdx + 1]
        let segLen = max(1e-6, a.distance(to: b))
        let dir = (b - a).normalized()
        let offset = cut - a
        let t = max(0.0, min(segLen, offset.x * dir.x + offset.y * dir.y))
        let tBack = max(0.0, t - half)
        let tForward = min(segLen, t + half)
        return (a + dir * tBack, a + dir * tForward)
    }

    /// Half the length of the erased band measured *along* the connector, using the angle
    /// between the connector and the eraser stroke (an oblique swipe removes more line).
    private static func cutHalfGap(connectorDir: Vec2, cut: Vec2, eraserPath: [Vec2], radius: Double) -> Double {
        guard eraserPath.count >= 2 else { return radius }
        var bestIdx = 0
        var bestD = Double.greatestFiniteMagnitude
        for i in 0..<(eraserPath.count - 1) {
            let d = pointToSegmentDistance(cut, eraserPath[i], eraserPath[i + 1])
            if d < bestD { bestD = d; bestIdx = i }
        }
        let ed = (eraserPath[bestIdx + 1] - eraserPath[bestIdx]).normalized()
        let sinT = abs(connectorDir.x * ed.y - connectorDir.y * ed.x)
        return min(radius / max(0.2, sinT), radius * 4.0)
    }

    private static func orderedCrossings(polyline: [Vec2], path: [Vec2], closed: Bool) -> [Vec2] {
        guard polyline.count >= 2, path.count >= 2 else { return [] }
        let edgeCount = closed ? polyline.count : polyline.count - 1
        guard edgeCount >= 1 else { return [] }
        var out: [Vec2] = []
        for i in 0..<(path.count - 1) {
            let a = path[i], b = path[i + 1]
            for j in 0..<edgeCount {
                let c = polyline[j], d = polyline[(j + 1) % polyline.count]
                if let p = segmentIntersection(a, b, c, d) {
                    if let last = out.last, last.distance(to: p) < 0.5 { continue }
                    out.append(p)
                }
            }
        }
        return out
    }

    /// A point where a polyline crosses the shape's outline, with enough bookkeeping
    /// (edge + parameter) to walk the outline from one crossing to the next.
    private struct PathHit {
        let t: Double
        let point: Vec2
        let edge: Int
        let u: Double
    }

    /// Locates where the eraser's centre line runs across the shape: exactly two crossings.
    /// Returns nil when the gesture only grazes the outline (no clean crossing), in which case
    /// the shape keeps its mask rather than being cut apart.
    private static func bandCutPath(polygon: [Vec2], path: [Vec2]) -> (start: PathHit, end: PathHit)? {
        let hits = polylineEdgeIntersections(path, polygon: polygon)
        guard hits.count == 2,
              hits[0].point.distance(to: hits[1].point) > 2.0 else { return nil }
        return (hits[0], hits[1])
    }

    /// Cuts the erased band out of `polygon` as real geometry and returns the remaining pieces.
    ///
    /// The band edges are traced by offsetting the eraser's actual centre line by ±`radius`, so
    /// the resulting cut follows the swipe exactly (wobbles, kinks and all) instead of being
    /// flattened into a straight chord. A swipe that separates the shape yields two pieces; a
    /// bite out of a single edge yields one piece with the notch baked into its outline.
    private static func subtractBand(
        from polygon: [Vec2],
        cutPath: [Vec2],
        bandCut: (start: PathHit, end: PathHit),
        radius: Double
    ) -> [[Vec2]]? {
        let outlineArea = abs(signedArea(polygon))
        guard outlineArea > 24.0, cutPath.count >= 2 else { return nil }
        let start = bandCut.start.point
        let end = bandCut.end.point
        let axis = (end - start).normalized()
        let normal = Vec2(-axis.y, axis.x)

        var pieces: [[Vec2]] = []
        for side in [1.0, -1.0] {
            let edge = offsetPolyline(cutPath, by: side * radius)
            let hits = polylineEdgeIntersections(edge, polygon: polygon)
            guard hits.count >= 2,
                  let firstHit = hits.first,
                  let lastHit = hits.last,
                  firstHit.point.distance(to: lastHit.point) > 2.0 else { continue }

            // Both crossings on one outline edge means the band bit into that edge without
            // separating the shape: the surviving piece owns the long way round the outline.
            let sameEdgeCrossing = (firstHit.edge == lastHit.edge)
            let slice = offsetSlice(edge, hits: hits)
            var piece: [Vec2]?
            if sameEdgeCrossing {
                // Walk the way that *skips* the short segment between the crossings.
                let forward = firstHit.u > lastHit.u
                var arc = boundaryArc(polygon, from: firstHit, to: lastHit, forward: forward)
                appendCutEdge(to: &arc, slice: slice, reversed: true)
                piece = arc
            } else {
                // Keep the arc that actually lies on this band edge's side of the cut.
                let forwardArc = boundaryArc(polygon, from: firstHit, to: lastHit, forward: true)
                if arcSign(forwardArc, origin: start, normal: normal) * side > 0 {
                    var arc = forwardArc
                    appendCutEdge(to: &arc, slice: slice, reversed: true)
                    piece = arc
                } else {
                    let backwardArc = boundaryArc(polygon, from: firstHit, to: lastHit, forward: false)
                    if arcSign(backwardArc, origin: start, normal: normal) * side > 0 {
                        var arc = backwardArc
                        appendCutEdge(to: &arc, slice: slice, reversed: true)
                        piece = arc
                    }
                }
            }
            guard let piece, piece.count >= 3, abs(signedArea(piece)) > 12.0,
                  isSimplePolygon(piece) else { continue }
            pieces.append(piece)
        }
        guard !pieces.isEmpty else { return nil }
        // A true cut must produce both halves; otherwise fall back to the mask.
        if bandCut.start.edge != bandCut.end.edge, pieces.count != 2 { return nil }
        // The erased band's centre line must end up *outside* both pieces. If any of it is
        // still covered the cut did not line up with the swipe, so keep the mask rather than
        // silently restore erased content.
        var probes: [Vec2] = []
        let step = max(1, cutPath.count / 24)
        for i in stride(from: 0, to: cutPath.count, by: step) where pointInPolygon(cutPath[i], polygon) {
            probes.append(cutPath[i])
        }
        guard !probes.isEmpty else { return nil }
        for piece in pieces {
            for p in probes where pointInPolygon(p, piece) { return nil }
        }
        let total = pieces.reduce(0.0) { $0 + abs(signedArea($1)) }
        guard total <= outlineArea + 1.0, total >= outlineArea * 0.2 else { return nil }
        return pieces
    }

    /// Offsets a polyline sideways by `d` (mitred at each vertex), tracing one edge of the
    /// erased band from the eraser's centre line.
    private static func offsetPolyline(_ points: [Vec2], by d: Double) -> [Vec2] {
        guard points.count >= 2, abs(d) > 1e-9 else { return points }
        var out: [Vec2] = []
        out.reserveCapacity(points.count)
        for i in points.indices {
            var dx = 0.0, dy = 0.0
            if i > 0 {
                let v = points[i] - points[i - 1]
                let len = hypot(v.x, v.y)
                if len > 1e-9 { dx += v.x / len; dy += v.y / len }
            }
            if i < points.count - 1 {
                let v = points[i + 1] - points[i]
                let len = hypot(v.x, v.y)
                if len > 1e-9 { dx += v.x / len; dy += v.y / len }
            }
            let magnitude = hypot(dx, dy)
            guard magnitude > 1e-6 else { out.append(points[i]); continue }
            // 2 / |uIn + uOut| == 1 / cos(turn/2): the mitre keeps the band edge `d` away.
            let mitre = min(3.0, 2.0 / magnitude)
            let nx = -dy / magnitude, ny = dx / magnitude
            out.append(Vec2(points[i].x + nx * d * mitre, points[i].y + ny * d * mitre))
        }
        return out
    }

    /// Crossings between a polyline and the polygon outline, ordered along the polyline.
    private static func polylineEdgeIntersections(_ polyline: [Vec2], polygon: [Vec2]) -> [PathHit] {
        guard polyline.count >= 2, polygon.count >= 3 else { return [] }
        var hits: [PathHit] = []
        let n = polygon.count
        for i in 0..<(polyline.count - 1) {
            let a = polyline[i], b = polyline[i + 1]
            let segLen = a.distance(to: b)
            for j in 0..<n {
                let c = polygon[j], d = polygon[(j + 1) % n]
                guard let hit = segmentIntersection(a, b, c, d) else { continue }
                if let last = hits.last, last.point.distance(to: hit) < 0.5 { continue }
                let edgeLen = c.distance(to: d)
                hits.append(PathHit(
                    t: segLen > 1e-9 ? Double(i) + a.distance(to: hit) / segLen : Double(i),
                    point: hit,
                    edge: j,
                    u: edgeLen > 1e-9 ? c.distance(to: hit) / edgeLen : 0
                ))
            }
        }
        hits.sort { $0.t < $1.t }
        return hits
    }

    /// Walks the polygon outline from one boundary point to another, in increasing (`forward`)
    /// or decreasing vertex order. Two points on the same edge hop straight across only when
    /// that direction actually reaches the other point first (so the caller can pick the long
    /// way round for a bite that never separated the shape).
    private static func boundaryArc(
        _ polygon: [Vec2],
        from start: PathHit,
        to end: PathHit,
        forward: Bool
    ) -> [Vec2] {
        let n = polygon.count
        var pts: [Vec2] = [start.point]
        let sameEdge = (start.edge == end.edge)
        if sameEdge {
            if (forward && end.u > start.u) || (!forward && end.u < start.u) {
                pts.append(end.point)
                return pts
            }
        }
        var appended = 0
        if forward {
            var idx = (start.edge + 1) % n
            while appended < n {
                pts.append(polygon[idx])
                appended += 1
                if idx == end.edge && (!sameEdge || appended == n) { break }
                idx = (idx + 1) % n
            }
        } else {
            var idx = start.edge
            while appended < n {
                pts.append(polygon[idx])
                appended += 1
                if idx == end.edge && !sameEdge { break }
                idx = (idx + n - 1) % n
            }
        }
        pts.append(end.point)
        return pts
    }

    /// The portion of an offset curve that runs inside the shape (between its first and last
    /// outline crossings), used as a piece's cut edge.
    private static func offsetSlice(_ edge: [Vec2], hits: [PathHit]) -> [Vec2] {
        guard let first = hits.first, let last = hits.last else { return [] }
        var pts: [Vec2] = [first.point]
        let i0 = Int(floor(first.t)), i1 = Int(floor(last.t))
        if i1 > i0 {
            for i in (i0 + 1)...i1 where i < edge.count {
                if pts.last?.distance(to: edge[i]) ?? 0 > 0.25 { pts.append(edge[i]) }
            }
        }
        if pts.last?.distance(to: last.point) ?? 1 > 0.25 { pts.append(last.point) }
        return pts
    }

    /// Appends the band edge between the arc's two ends (its end points coincide with the
    /// arc's end points, so they are dropped) to close a piece's outline.
    private static func appendCutEdge(to polygon: inout [Vec2], slice: [Vec2], reversed: Bool) {
        let points: [Vec2] = reversed ? Array(slice.reversed()) : slice
        for p in points.dropFirst().dropLast() {
            if polygon.last?.distance(to: p) ?? 1 > 0.25 { polygon.append(p) }
        }
    }

    /// A cheap simple-polygon test: rejects a piece whose outline crosses itself, which would
    /// otherwise render as a self-overlapping blob. Very long outlines are trusted as-is.
    private static func isSimplePolygon(_ polygon: [Vec2], limit: Int = 400) -> Bool {
        let n = polygon.count
        guard n >= 3 else { return false }
        guard n <= limit else { return true }
        for i in 0..<n {
            let a1 = polygon[i], a2 = polygon[(i + 1) % n]
            for j in (i + 1)..<n where j != (i + 1) % n && (j + 1) % n != i {
                let b1 = polygon[j], b2 = polygon[(j + 1) % n]
                if segmentIntersection(a1, a2, b1, b2) != nil { return false }
            }
        }
        return true
    }

    /// Which side of the cut plane an arc sits on (positive == the +normal side).
    private static func arcSign(_ arc: [Vec2], origin: Vec2, normal: Vec2) -> Double {
        guard !arc.isEmpty else { return 0 }
        var cx = 0.0, cy = 0.0
        for p in arc {
            cx += p.x
            cy += p.y
        }
        cx /= Double(arc.count)
        cy /= Double(arc.count)
        return (cx - origin.x) * normal.x + (cy - origin.y) * normal.y
    }

    private static func segmentIntersection(_ p1: Vec2, _ p2: Vec2, _ p3: Vec2, _ p4: Vec2) -> Vec2? {
        let d1 = p2 - p1, d2 = p4 - p3
        let denom = d1.x * d2.y - d1.y * d2.x
        if abs(denom) < 1e-12 { return nil }
        let t = ((p3.x - p1.x) * d2.y - (p3.y - p1.y) * d2.x) / denom
        let u = ((p3.x - p1.x) * d1.y - (p3.y - p1.y) * d1.x) / denom
        if t < -1e-6 || t > 1.0 + 1e-6 || u < -1e-6 || u > 1.0 + 1e-6 { return nil }
        return Vec2(p1.x + d1.x * t, p1.y + d1.y * t)
    }

    private static func pointToSegmentDistance(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Double {
        let abx = b.x - a.x, aby = b.y - a.y
        let lenSq = abx * abx + aby * aby
        if lenSq < 1e-12 { return p.distance(to: a) }
        var t = ((p.x - a.x) * abx + (p.y - a.y) * aby) / lenSq
        t = max(0, min(1, t))
        return p.distance(to: Vec2(a.x + abx * t, a.y + aby * t))
    }

    /// Standard ray-cast point-in-polygon test.
    private static func pointInPolygon(_ p: Vec2, _ polygon: [Vec2]) -> Bool {
        guard polygon.count >= 3 else { return false }
        var inside = false
        let n = polygon.count
        var j = n - 1
        for i in 0..<n {
            let a = polygon[i], b = polygon[j]
            if (a.y > p.y) != (b.y > p.y) {
                let t = (b.x - a.x) * (p.y - a.y) / (b.y - a.y) + a.x
                if p.x < t { inside.toggle() }
            }
            j = i
        }
        return inside
    }

    private static func signedArea(_ polygon: [Vec2]) -> Double {
        guard polygon.count >= 3 else { return 0 }
        var area = 0.0
        for i in 0..<polygon.count {
            let a = polygon[i], b = polygon[(i + 1) % polygon.count]
            area += a.x * b.y - b.x * a.y
        }
        return area * 0.5
    }

    private static func regularPolygon(sides: Int) -> [Vec2] {
        (0..<sides).map { i in
            let a = Double(i) * 2.0 * .pi / Double(sides) - .pi * 0.5
            return Vec2(0.5 + 0.5 * cos(a), 0.5 + 0.5 * sin(a))
        }
    }

    private static func roundedRectPolygon(cornerRadiusFraction cr: Double) -> [Vec2] {
        let radius = max(0.02, min(0.49, cr))
        let steps = 6
        var pts: [Vec2] = []
        // Corner centres, then sample each quarter arc clockwise from top-right.
        let corners: [(Vec2, Double)] = [
            (Vec2(1 - radius, radius), -Double.pi / 2),
            (Vec2(1 - radius, 1 - radius), 0),
            (Vec2(radius, 1 - radius), Double.pi / 2),
            (Vec2(radius, radius), Double.pi)
        ]
        for (center, startAngle) in corners {
            for s in 0...steps {
                let a = startAngle + Double(s) / Double(steps) * (Double.pi / 2)
                pts.append(Vec2(center.x + radius * cos(a), center.y + radius * sin(a)))
            }
        }
        return pts
    }
}
