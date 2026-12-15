import Foundation
import CoreGraphics
import SwiftUI
import DocumentModel

/// Geometry for Freeform-style orthogonal (90° elbow) connectors.
///
/// A route is a full polyline including both endpoints (`[start, ...interior bends..., end]`).
/// Every consecutive pair is axis-aligned. Manual edits are stored as the interior bends only
/// (`ShapeObject.orthogonalWaypoints`) so endpoints always stay authoritative and attached
/// connectors keep following their shapes.
public enum OrthogonalConnectorRouter {
    public static let defaultCornerRadius: Double = 12.0
    private static let epsilon: Double = 0.5

    // MARK: - Routing

    /// Free-drawn elbow: a simple two-segment L (horizontal then vertical, matching the
    /// reference tool) that collapses to a straight line when the drag is axis-aligned.
    public static func freeRoute(start: Vec2, end: Vec2, preferHorizontalFirst: Bool = true) -> [Vec2] {
        if abs(end.x - start.x) < epsilon || abs(end.y - start.y) < epsilon {
            return cleaned([start, end])
        }
        let corner = preferHorizontalFirst
            ? Vec2(end.x, start.y)
            : Vec2(start.x, end.y)
        return cleaned([start, corner, end])
    }

    /// Attached elbow: a three-segment Z that leaves the source edge and enters the target
    /// edge along the dominant axis. `horizontalFirst` is derived from the source edge so a
    /// right/left chain exits horizontally and a top/bottom chain exits vertically.
    public static func anchoredRoute(start: Vec2, end: Vec2, horizontalFirst: Bool) -> [Vec2] {
        if horizontalFirst {
            if abs(end.y - start.y) < epsilon { return cleaned([start, end]) }
            let midX = (start.x + end.x) * 0.5
            return cleaned([start, Vec2(midX, start.y), Vec2(midX, end.y), end])
        } else {
            if abs(end.x - start.x) < epsilon { return cleaned([start, end]) }
            let midY = (start.y + end.y) * 0.5
            return cleaned([start, Vec2(start.x, midY), Vec2(end.x, midY), end])
        }
    }

    /// Resolves a full route, preferring validated manual interior bends and falling back
    /// to an automatic route when they no longer describe an orthogonal path.
    public static func route(
        start: Vec2,
        end: Vec2,
        manualInterior: [Vec2]?,
        horizontalFirst: Bool = true,
        usesAnchoredRoute: Bool = false
    ) -> [Vec2] {
        if let interior = manualInterior, let valid = validatedRoute(start: start, end: end, interior: interior) {
            return valid
        }
        if usesAnchoredRoute {
            return anchoredRoute(start: start, end: end, horizontalFirst: horizontalFirst)
        }
        return freeRoute(start: start, end: end, preferHorizontalFirst: horizontalFirst)
    }

    /// Rebuilds an orthogonal route for the same bend pattern when the endpoints move.
    ///
    /// Used when a connector is part of a chain: moving/resizing an attached shape must
    /// *stretch* the existing bends rather than collapse them back to the default route.
    /// The original interior bends keep their stored positions; only the final horizontal
    /// and vertical runs extend to reach `newEnd`. Returns `nil` when the pattern cannot
    /// be preserved (for example a straight one-segment route that now needs a corner).
    public static func reorthogonalizedRoute(
        oldRoute: [Vec2],
        newStart: Vec2,
        newEnd: Vec2
    ) -> [Vec2]? {
        guard oldRoute.count >= 2 else { return nil }
        guard newStart.x.isFinite, newStart.y.isFinite, newEnd.x.isFinite, newEnd.y.isFinite else { return nil }
        let k = oldRoute.count - 1
        if k == 1 {
            // A single straight run can only stay straight while it remains axis-aligned.
            if abs(newStart.y - newEnd.y) < epsilon || abs(newStart.x - newEnd.x) < epsilon {
                return cleaned([newStart, newEnd])
            }
            return nil
        }

        // Orientation of each old segment (`true` = horizontal). `cleaned()` guarantees
        // strict H/V alternation, so anything else is not attributable to a pattern.
        var horizontal: [Bool] = []
        horizontal.reserveCapacity(k)
        for i in 0..<k {
            let a = oldRoute[i], b = oldRoute[i + 1]
            horizontal.append(abs(a.y - b.y) <= abs(a.x - b.x))
        }
        for i in 1..<k where horizontal[i] == horizontal[i - 1] { return nil }

        // Each segment carries one free coordinate (the destination's coordinate along the
        // segment axis). Keeping them preserves the drawn shape.
        var freeX = [Double](repeating: .nan, count: k)
        var freeY = [Double](repeating: .nan, count: k)
        for i in 0..<k {
            let dst = oldRoute[i + 1]
            if horizontal[i] { freeX[i] = dst.x } else { freeY[i] = dst.y }
        }
        // Absorb the endpoint delta on the last run of each axis so the route terminates
        // exactly on `newEnd` while every earlier bend keeps its position.
        if let lastH = (0..<k).last(where: { horizontal[$0] }) { freeX[lastH] = newEnd.x }
        if let lastV = (0..<k).last(where: { !horizontal[$0] }) { freeY[lastV] = newEnd.y }

        var pts: [Vec2] = [newStart]
        var cur = newStart
        for i in 0..<k {
            if horizontal[i] {
                let x = freeX[i].isNaN ? cur.x : freeX[i]
                cur = Vec2(x, cur.y)
            } else {
                let y = freeY[i].isNaN ? cur.y : freeY[i]
                cur = Vec2(cur.x, y)
            }
            pts.append(cur)
        }
        guard let last = pts.last, last.distance(to: newEnd) < 1.0 else { return nil }
        let result = cleaned(pts)
        guard result.count >= 2, isOrthogonal(result) else { return nil }
        return result
    }

    public static func validatedRoute(start: Vec2, end: Vec2, interior: [Vec2]) -> [Vec2]? {
        let full = cleaned([start] + interior + [end])
        guard full.count >= 2 else { return nil }
        guard full.first!.distance(to: start) < 1.0,
              full.last!.distance(to: end) < 1.0 else { return nil }
        guard isOrthogonal(full) else { return nil }
        return full
    }

    public static func isOrthogonal(_ points: [Vec2], tolerance: Double = 0.6) -> Bool {
        guard points.count >= 2 else { return false }
        for p in points where !p.x.isFinite || !p.y.isFinite { return false }
        for i in 1..<points.count {
            let a = points[i - 1], b = points[i]
            if abs(a.x - b.x) > tolerance && abs(a.y - b.y) > tolerance { return false }
        }
        return true
    }

    public static func interiorPoints(from route: [Vec2]) -> [Vec2] {
        guard route.count > 2 else { return [] }
        return Array(route.dropFirst().dropLast())
    }

    /// Edge-based route orientation: left/right anchors exit horizontally, top/bottom vertically.
    public static func horizontalFirst(for anchor: ConnectorAnchorEdge) -> Bool {
        switch anchor {
        case .left, .right: return true
        case .top, .bottom: return false
        case .auto: return true
        }
    }

    public static func shifted(_ points: [Vec2], by delta: Vec2) -> [Vec2] {
        points.map { $0 + delta }
    }

    // MARK: - Segment handles

    public static func segmentMidpoints(_ points: [Vec2]) -> [Vec2] {
        guard points.count >= 2 else { return [] }
        return (0..<(points.count - 1)).map { i in
            (points[i] + points[i + 1]) * 0.5
        }
    }

    /// Slides straight segment `index` along its own perpendicular by `delta`.
    /// Interior segments move their two bends; segments touching an anchored endpoint
    /// insert a perpendicular jog near that endpoint so both ends stay connected.
    public static func slideSegment(_ points: [Vec2], index: Int, delta: Vec2) -> [Vec2] {
        guard points.count >= 2, index >= 0, index < points.count - 1 else { return points }
        let a = points[index]
        let b = points[index + 1]
        let isHorizontal = abs(a.y - b.y) <= abs(a.x - b.x)
        let shift = isHorizontal ? Vec2(0, delta.y) : Vec2(delta.x, 0)
        guard abs(shift.x) > 1e-6 || abs(shift.y) > 1e-6 else { return points }

        let n = points.count
        var out: [Vec2] = []

        if n == 2 {
            // Straight segment: insert a jog so both endpoints remain anchored.
            out = [a, a + shift, b + shift, b]
        } else if index > 0 && index + 1 < n - 1 {
            // Interior segment: slide both bends; neighbours are perpendicular so stay valid.
            out = points
            out[index] = a + shift
            out[index + 1] = b + shift
        } else if index == 0 {
            // First segment touches the anchored start.
            out = [a, a + shift, b + shift]
            out.append(contentsOf: points.dropFirst(2))
        } else {
            // Last segment touches the anchored end.
            out = Array(points.prefix(n - 2))
            out.append(a)
            out.append(a + shift)
            out.append(b + shift)
            out.append(b)
        }
        return cleaned(out)
    }

    /// Drops duplicate and collinear vertices so hand-dragging never leaves zero-length
    /// segments or redundant bends behind.
    public static func cleaned(_ points: [Vec2]) -> [Vec2] {
        var out: [Vec2] = []
        for p in points {
            if let last = out.last, last.distance(to: p) < 0.25 { continue }
            out.append(p)
        }
        guard out.count > 2 else { return out }
        var i = 1
        while i < out.count - 1 {
            let a = out[i - 1], b = out[i], c = out[i + 1]
            let horizontal = abs(a.y - b.y) < epsilon && abs(b.y - c.y) < epsilon
            let vertical = abs(a.x - b.x) < epsilon && abs(b.x - c.x) < epsilon
            if horizontal || vertical {
                out.remove(at: i)
            } else {
                i += 1
            }
        }
        return out
    }

    // MARK: - Path building

    public static func roundedPath(
        _ points: [Vec2],
        radius: CGFloat,
        transform: (Vec2) -> CGPoint
    ) -> Path {
        var path = Path()
        let pts = points.map(transform)
        guard pts.count >= 2 else { return path }
        path.move(to: pts[0])
        guard pts.count > 2 else {
            path.addLine(to: pts[1])
            return path
        }
        for i in 1..<(pts.count - 1) {
            let prev = pts[i - 1], cur = pts[i], next = pts[i + 1]
            let dPrev = hypot(cur.x - prev.x, cur.y - prev.y)
            let dNext = hypot(next.x - cur.x, next.y - cur.y)
            guard dPrev > 0.001, dNext > 0.001 else { continue }
            let r = min(radius, dPrev * 0.5, dNext * 0.5)
            if r < 0.5 {
                path.addLine(to: cur)
                continue
            }
            let p1 = CGPoint(
                x: cur.x + (prev.x - cur.x) / dPrev * r,
                y: cur.y + (prev.y - cur.y) / dPrev * r
            )
            let p2 = CGPoint(
                x: cur.x + (next.x - cur.x) / dNext * r,
                y: cur.y + (next.y - cur.y) / dNext * r
            )
            path.addLine(to: p1)
            path.addQuadCurve(to: p2, control: cur)
        }
        path.addLine(to: pts[pts.count - 1])
        return path
    }

    public static func roundedCGPath(
        _ points: [Vec2],
        radius: CGFloat,
        transform: (Vec2) -> CGPoint
    ) -> CGPath {
        let path = CGMutablePath()
        let pts = points.map(transform)
        guard pts.count >= 2 else { return path }
        path.move(to: pts[0])
        guard pts.count > 2 else {
            path.addLine(to: pts[1])
            return path
        }
        for i in 1..<(pts.count - 1) {
            let prev = pts[i - 1], cur = pts[i], next = pts[i + 1]
            let dPrev = hypot(cur.x - prev.x, cur.y - prev.y)
            let dNext = hypot(next.x - cur.x, next.y - cur.y)
            guard dPrev > 0.001, dNext > 0.001 else { continue }
            let r = min(radius, dPrev * 0.5, dNext * 0.5)
            if r < 0.5 {
                path.addLine(to: cur)
                continue
            }
            let p1 = CGPoint(
                x: cur.x + (prev.x - cur.x) / dPrev * r,
                y: cur.y + (prev.y - cur.y) / dPrev * r
            )
            let p2 = CGPoint(
                x: cur.x + (next.x - cur.x) / dNext * r,
                y: cur.y + (next.y - cur.y) / dNext * r
            )
            path.addLine(to: p1)
            path.addQuadCurve(to: p2, control: cur)
        }
        path.addLine(to: pts[pts.count - 1])
        return path
    }

    public static func polylinePath(_ points: [Vec2], transform: (Vec2) -> CGPoint) -> Path {
        var path = Path()
        let pts = points.map(transform)
        guard let first = pts.first else { return path }
        path.move(to: first)
        for p in pts.dropFirst() { path.addLine(to: p) }
        return path
    }

    public static func polylineCGPath(_ points: [Vec2], transform: (Vec2) -> CGPoint) -> CGPath {
        let path = CGMutablePath()
        let pts = points.map(transform)
        guard let first = pts.first else { return path }
        path.move(to: first)
        for p in pts.dropFirst() { path.addLine(to: p) }
        return path
    }
}