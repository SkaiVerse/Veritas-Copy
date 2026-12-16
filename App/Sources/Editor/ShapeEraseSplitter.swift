import Foundation
import DocumentModel

/// Turns a partially-erased shape into independently selectable pieces.
///
/// The rendered look is deliberately preserved: every piece keeps the original
/// `ShapeObject.erasedPaths` masks, so the cut band stays exactly where it was. The pieces
/// only add a boundary along the eraser's centre line, which the mask already hides — so
/// the union of the pieces is pixel-identical to the single masked shape, yet each region
/// can now be selected, moved, and deleted on its own.
public enum ShapeEraseSplitter {

    /// Returns replacement pieces when `shape` was cut cleanly across by `eraserPath`,
    /// or `nil` to leave the masked shape untouched (locked / protected / not a clean cut).
    public static func split(shape: ShapeObject, eraserPath: [Vec2], radius: Double) -> [ShapeObject]? {
        guard !shape.isLocked, !shape.isEraseProtected else { return nil }
        guard eraserPath.count >= 2 else { return nil }
        if shape.isConnectorLike {
            return splitConnector(shape: shape, eraserPath: eraserPath)
        }
        return splitClosedShape(shape: shape, eraserPath: eraserPath, radius: radius)
    }

    // MARK: - Closed shapes

    private static func splitClosedShape(shape: ShapeObject, eraserPath: [Vec2], radius: Double) -> [ShapeObject]? {
        guard let polygon = convexOutlinePolygon(for: shape), polygon.count >= 3 else { return nil }
        let crossings = orderedCrossings(polyline: polygon, path: eraserPath, closed: true)
        guard crossings.count >= 2,
              let first = crossings.first,
              let last = crossings.last,
              first.distance(to: last) > 2.0 else { return nil }
        // Fail-safe: only split when the straight cut line stays inside the erased band,
        // otherwise the new piece edge would show as an un-erased straight line.
        guard isChordCoveredByBand(from: first, to: last, path: eraserPath, radius: radius) else { return nil }
        guard let pieces = splitConvexPolygon(polygon, byLineThrough: first, b: last) else { return nil }
        let shapes = pieces.compactMap { makeClosedPiece(from: shape, polygon: $0) }
        return shapes.count >= 2 ? shapes : nil
    }

    /// Convex canvas-space outline of a closed shape (nil for non-convex or line-like kinds).
    private static func convexOutlinePolygon(for shape: ShapeObject) -> [Vec2]? {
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
        guard local.count >= 3, isConvex(local) else { return nil }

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
        return piece.isRenderableShape ? piece : nil
    }

    // MARK: - Lines & arrows

    private static func splitConnector(shape: ShapeObject, eraserPath: [Vec2]) -> [ShapeObject]? {
        if shape.kind == .orthogonalArrow {
            let route = UniversalConnectorHelper.orthogonalRoute(for: shape)
            guard route.count >= 2 else { return nil }
            let cuts = sortedAlongRoute(orderedCrossings(polyline: route, path: eraserPath, closed: false), route: route)
            guard !cuts.isEmpty else { return nil }
            var segments: [[Vec2]] = []
            var current: [Vec2] = [route[0]]
            for cut in cuts where current.last!.distance(to: cut) > 0.5 {
                current.append(cut)
                segments.append(current)
                current = [cut]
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
        var pieces: [ShapeObject] = []
        var current = s
        for cut in cuts where current.distance(to: cut) > 1.0 {
            pieces.append(makeStraightPiece(from: shape, start: current, end: cut))
            current = cut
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

    private static func orderedCrossings(polyline: [Vec2], path: [Vec2], closed: Bool) -> [Vec2] {        guard polyline.count >= 2, path.count >= 2 else { return [] }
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

    /// Splits a convex polygon into the two halves on either side of the infinite line
    /// through `a` and `b`.
    private static func splitConvexPolygon(_ polygon: [Vec2], byLineThrough a: Vec2, b: Vec2) -> [[Vec2]]? {
        guard a.distance(to: b) > 0.5 else { return nil }
        let left = clipHalfPlane(polygon, a: a, b: b, keepPositive: true)
        let right = clipHalfPlane(polygon, a: a, b: b, keepPositive: false)
        let result = [left, right].filter { $0.count >= 3 && abs(signedArea($0)) > 12.0 }
        return result.count >= 2 ? result : nil
    }

    private static func clipHalfPlane(_ polygon: [Vec2], a: Vec2, b: Vec2, keepPositive: Bool) -> [Vec2] {
        let n = Vec2(-(b.y - a.y), b.x - a.x)
        func side(_ p: Vec2) -> Double { (p.x - a.x) * n.x + (p.y - a.y) * n.y }
        var out: [Vec2] = []
        let m = polygon.count
        for i in 0..<m {
            let cur = polygon[i], nxt = polygon[(i + 1) % m]
            let dc = side(cur), dn = side(nxt)
            let curIn = keepPositive ? dc >= -1e-7 : dc <= 1e-7
            let nxtIn = keepPositive ? dn >= -1e-7 : dn <= 1e-7
            if curIn { out.append(cur) }
            if curIn != nxtIn {
                let denom = dc - dn
                if abs(denom) > 1e-12 {
                    let t = dc / denom
                    out.append(Vec2(cur.x + (nxt.x - cur.x) * t, cur.y + (nxt.y - cur.y) * t))
                }
            }
        }
        return out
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

    /// True when every point of the straight chord lies within `radius` of the eraser path,
    /// i.e. the chord is hidden inside the erased band and will not leave a stray edge.
    private static func isChordCoveredByBand(from a: Vec2, to b: Vec2, path: [Vec2], radius: Double) -> Bool {
        let limit = max(radius * 1.05, 1.0)
        let samples = max(2, Int(ceil(a.distance(to: b) / max(1.0, limit * 0.4))))
        for s in 0...samples {
            let t = Double(s) / Double(samples)
            let p = Vec2(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
            if minDistanceToPath(p, path) > limit { return false }
        }
        return true
    }

    private static func minDistanceToPath(_ p: Vec2, _ path: [Vec2]) -> Double {
        guard path.count >= 2 else {
            return path.first?.distance(to: p) ?? .greatestFiniteMagnitude
        }
        var best = Double.greatestFiniteMagnitude
        for i in 0..<(path.count - 1) {
            best = min(best, pointToSegmentDistance(p, path[i], path[i + 1]))
        }
        return best
    }

    private static func pointToSegmentDistance(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Double {
        let abx = b.x - a.x, aby = b.y - a.y
        let lenSq = abx * abx + aby * aby
        if lenSq < 1e-12 { return p.distance(to: a) }
        var t = ((p.x - a.x) * abx + (p.y - a.y) * aby) / lenSq
        t = max(0, min(1, t))
        return p.distance(to: Vec2(a.x + abx * t, a.y + aby * t))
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

    private static func isConvex(_ polygon: [Vec2]) -> Bool {
        let n = polygon.count
        guard n >= 3 else { return false }
        var sign = 0
        for i in 0..<n {
            let a = polygon[i], b = polygon[(i + 1) % n], c = polygon[(i + 2) % n]
            let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
            if abs(cross) < 1e-9 { continue }
            let s = cross > 0 ? 1 : -1
            if sign == 0 { sign = s } else if s != sign { return false }
        }
        return true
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
