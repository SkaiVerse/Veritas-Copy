import Foundation
import DocumentModel

/// Turns a partially-erased shape into real geometry.
///
/// - **Filled closed shapes (`fillColor != nil`):** subtracts the swept eraser band along the
///   eraser's own path using 2D planar polygon difference, yielding 2+ pieces for a full cut,
///   1 notched piece for an edge/corner bite, or `[]` when completely erased.
/// - **Unfilled closed or open shapes (`fillColor == nil`):** clips the outline polyline against
///   the swept eraser capsules, yielding open `ShapeObject` outline piece(s) (`isOpenOutline = true`)
///   with no phantom closing edges, or `[]` when completely erased.
/// - **Straight & orthogonal connectors/arrows:** splits along the route at every eraser
///   intersection, or removes the connector (`[]`) if nothing survives.
public enum ShapeEraseSplitter {

    public enum SplitOutcome {
        case unchanged
        case replaced([ShapeObject])
    }

    /// Backwards-compatible wrapper returning `nil` when unchanged and `[ShapeObject]` when replaced.
    public static func split(shape: ShapeObject, eraserPath: [Vec2], radius: Double) -> [ShapeObject]? {
        switch splitOutcome(shape: shape, eraserPath: eraserPath, radius: radius) {
        case .unchanged:
            return nil
        case .replaced(let pieces):
            return pieces
        }
    }

    /// Splits or trims `shape` by `eraserPath`. Returns `.replaced([])` when the shape was
    /// completely erased so the caller can delete it and leave zero ghost shapes.
    public static func splitOutcome(shape: ShapeObject, eraserPath: [Vec2], radius: Double) -> SplitOutcome {
        guard !shape.isLocked, !shape.isEraseProtected else { return .unchanged }
        guard !eraserPath.isEmpty else { return .unchanged }
        if shape.isConnectorLike {
            return splitConnector(shape: shape, eraserPath: eraserPath, radius: radius)
        }
        if shape.fillColor == nil || shape.isOpenOutline == true {
            return splitOutlineShape(shape: shape, eraserPath: eraserPath, radius: radius)
        }
        return splitFilledShape(shape: shape, eraserPath: eraserPath, radius: radius)
    }

    // MARK: - Filled Closed Shapes

    private static func splitFilledShape(shape: ShapeObject, eraserPath: [Vec2], radius: Double) -> SplitOutcome {
        guard let polygon = outlinePolygon(for: shape), polygon.count >= 3 else { return .unchanged }
        let effRadius = max(1.0, radius)
        let polyBounds = boundingRect(of: polygon).insetBy(dx: -(effRadius + 4.0), dy: -(effRadius + 4.0))
        let segments = relevantSimplifiedSegments(from: eraserPath, overlapping: polyBounds, radius: effRadius)
        guard !segments.isEmpty else { return .unchanged }

        let capsules = segments.map { makeCapsulePolygon(from: $0.0, to: $0.1, radius: effRadius) }
        var currentPolys: [[Vec2]] = [ensurePositiveOrientation(polygon)]
        var holePolys: [[Vec2]] = worldHolePolygons(for: shape)
        var pending = capsules
        var didBoundaryModify = false

        // Iterate so swipes that start inside the shape and exit an edge carve from the boundary inward.
        var maxPasses = min(8, pending.count + 1)
        while !pending.isEmpty && maxPasses > 0 {
            maxPasses -= 1
            var nextPending: [[Vec2]] = []
            var madeProgress = false

            for capsule in pending {
                var nextPolys: [[Vec2]] = []
                var capsuleTouchedBoundaryOrSwallowed = false

                for poly in currentPolys {
                    switch subtractConvexClip(capsule, from: poly) {
                    case .disjoint:
                        nextPolys.append(poly)
                    case .interiorHole:
                        nextPolys.append(poly)
                    case .modified(let pieces):
                        capsuleTouchedBoundaryOrSwallowed = true
                        didBoundaryModify = true
                        madeProgress = true
                        nextPolys.append(contentsOf: pieces)
                    }
                }
                currentPolys = nextPolys
                if !capsuleTouchedBoundaryOrSwallowed {
                    nextPending.append(capsule)
                }
            }

            if !madeProgress { break }
            pending = nextPending
        }

        if currentPolys.isEmpty {
            return .replaced([])
        }

        // Remaining `pending` capsules stayed strictly inside one of `currentPolys` without crossing
        // an outer boundary. Convert them into real stroked vector holes (`customHoles`) instead of
        // keeping an unstroked bitmap mask.
        var interiorCapsules: [[Vec2]] = []
        for capsule in pending {
            let insideAny = currentPolys.contains { poly in
                capsule.contains { pointInPolygon($0, poly) && distanceToPolygonBoundary($0, poly) > 1e-4 }
            }
            if insideAny {
                interiorCapsules.append(capsule)
            }
        }

        guard didBoundaryModify || !interiorCapsules.isEmpty else {
            return .unchanged
        }

        for ic in interiorCapsules {
            mergeHolePolygon(ic, into: &holePolys)
        }

        // Assign holes strictly inside each outer piece; any hole breached by an outer cut (or crossed
        // by the outer boundary) is subtracted out of that outer piece into its notched boundary.
        var finalShapes: [ShapeObject] = []
        for outerPoly in currentPolys {
            var workingOuters: [[Vec2]] = [ensurePositiveOrientation(outerPoly)]
            var survivingHoles: [[Vec2]] = []

            for hole in holePolys {
                var nextOuters: [[Vec2]] = []
                var keptInsideAny = false
                for wo in workingOuters {
                    if polygonStrictlyInside(hole, outer: wo) {
                        nextOuters.append(wo)
                        keptInsideAny = true
                    } else {
                        switch subtractConvexClip(hole, from: wo) {
                        case .disjoint:
                            nextOuters.append(wo)
                        case .interiorHole:
                            nextOuters.append(wo)
                            keptInsideAny = true
                        case .modified(let cutPieces):
                            nextOuters.append(contentsOf: cutPieces)
                        }
                    }
                }
                workingOuters = nextOuters
                if keptInsideAny {
                    survivingHoles.append(hole)
                }
            }

            for wo in workingOuters {
                let pieceHoles = survivingHoles.filter { h in
                    let hBounds = boundingRect(of: h)
                    let woBounds = boundingRect(of: wo)
                    guard woBounds.intersects(hBounds) else { return false }
                    return polygonStrictlyInside(h, outer: wo)
                }
                if let built = makeClosedPiece(
                    from: shape,
                    polygon: simplifyPolygon(wo, tolerance: 0.25),
                    holes: pieceHoles.map { simplifyPolygon($0, tolerance: 0.25) }
                ) {
                    finalShapes.append(built)
                }
            }
        }

        return .replaced(finalShapes)
    }

    // MARK: - Unfilled / Open Outline Shapes

    private static func splitOutlineShape(shape: ShapeObject, eraserPath: [Vec2], radius: Double) -> SplitOutcome {
        let isOpen = (shape.isOpenOutline == true)
        let vertices: [Vec2]?
        if isOpen {
            vertices = outlinePolyline(for: shape)
        } else {
            vertices = outlinePolygon(for: shape)
        }
        guard let verts = vertices, verts.count >= (isOpen ? 2 : 3) else { return .unchanged }

        let effRadius = max(1.0, radius) + max(shape.strokeWidth * 0.5, 2.0)
        let shapeBounds = boundingRect(of: verts).insetBy(dx: -(effRadius + 4.0), dy: -(effRadius + 4.0))
        let eraserSegs = relevantSimplifiedSegments(from: eraserPath, overlapping: shapeBounds, radius: effRadius)
        guard !eraserSegs.isEmpty else { return .unchanged }

        let edgeCount = isOpen ? (verts.count - 1) : verts.count
        var runs: [[Vec2]] = []
        var currentRun: [Vec2] = []
        var anyClipped = false

        for edgeIdx in 0..<edgeCount {
            let a = verts[edgeIdx]
            let b = verts[(edgeIdx + 1) % verts.count]
            let segLen = a.distance(to: b)
            guard segLen > 1e-4 else { continue }

            var surviving: [(Double, Double)] = [(0.0, 1.0)]
            for (q0, q1) in eraserSegs {
                guard let cutRange = segmentCapsuleIntersectionRange(a: a, b: b, q0: q0, q1: q1, radius: effRadius) else {
                    continue
                }
                if cutRange.0 > 1e-5 || cutRange.1 < 1.0 - 1e-5 || (cutRange.0 <= 1e-5 && cutRange.1 >= 1.0 - 1e-5) {
                    let updated = subtractInterval(cutRange, from: surviving, minLength: 0.5 / segLen)
                    if updated.count != surviving.count || !intervalsEqual(updated, surviving) {
                        anyClipped = true
                    }
                    surviving = updated
                    if surviving.isEmpty { break }
                }
            }

            if surviving.isEmpty {
                if currentRun.count >= 2 { runs.append(currentRun) }
                currentRun.removeAll(keepingCapacity: true)
                continue
            }

            for (idx, interval) in surviving.enumerated() {
                let pStart = a + (b - a) * interval.0
                let pEnd = a + (b - a) * interval.1
                if idx == 0, let last = currentRun.last, last.distance(to: pStart) <= 0.5 {
                    if last.distance(to: pEnd) > 0.25 {
                        currentRun.append(pEnd)
                    }
                } else {
                    if currentRun.count >= 2 { runs.append(currentRun) }
                    currentRun = [pStart, pEnd]
                }
            }
        }
        if currentRun.count >= 2 { runs.append(currentRun) }

        guard anyClipped else { return .unchanged }

        // If a closed outline was bitten in only one spot, stitch the wrap-around seam at vertex 0
        // so it stays a single continuous open shape instead of splitting at an arbitrary corner.
        if !isOpen && runs.count >= 2,
           let firstStart = runs.first?.first,
           let lastEnd = runs.last?.last,
           firstStart.distance(to: lastEnd) <= 0.5 {
            var stitched = runs.removeLast()
            stitched.append(contentsOf: runs.removeFirst().dropFirst())
            runs.insert(stitched, at: 0)
        }

        let pieces = runs.compactMap { makeOpenPiece(from: shape, polyline: simplifyOpenPolyline($0, tolerance: 0.25)) }
        return .replaced(pieces)
    }

    // MARK: - Lines & Arrows

    /// A straight shaft with a uniform nib can be shortened without
    /// stretching its texture. Use the recorded tilt radii, and only cut
    /// where the eraser covers the entire cross-section of the shaft.
    static func splitMeasuredArrow(_ shape: ShapeObject) -> SplitOutcome {
        guard shape.kind == .arrow, shape.controlPoint == nil,
              !shape.isLocked, !shape.isEraseProtected,
              shape.snappedInk?.pencilTemplates == nil,
              let profile = shape.snappedInk?.profile, profile.count == 2, profile[0] == profile[1],
              let a = shape.lineStart, let b = shape.lineEnd else { return .unchanged }
        let length = a.distance(to: b)
        guard length > 0 else { return .unchanged }
        let nib = profile[0]
        let half = shape.strokeWidth * max(nib.width, nib.height) * 0.5
        var runs = [(0.0, 1.0)]
        for mask in shape.erasedPaths where mask.radius > half {
            for j in mask.points.indices {
                let p = mask.points[j]
                let q = mask.points[max(0, j - 1)]
                if let cut = segmentCapsuleIntersectionRange(a: a, b: b, q0: q, q1: p, radius: mask.radius - half) {
                    runs = subtractInterval(cut, from: runs, minLength: 0)
                }
            }
        }
        // Keep the masked original if a cut would move or shrink the head.
        guard let tail = runs.last, tail.1 == 1, tail.0 > 0,
              (1 - tail.0) * length * 0.45 >= max(12, shape.arrowOutlineWidth * 3.8)
        else { return .unchanged }
        var pieces: [ShapeObject] = []
        for (lo, hi) in runs where hi > lo {
            var piece = makeStraightPiece(from: shape, start: a + (b - a) * lo, end: a + (b - a) * hi)
            if hi < 1 { piece.kind = .connector } else { piece.endAttachment = shape.endAttachment }
            if lo == 0 { piece.startAttachment = shape.startAttachment }
            piece.erasedPaths = shape.erasedPaths
            if !CanvasShapeEraserHelper.isShapeFullyMasked(piece) { pieces.append(piece) }
        }
        return .replaced(pieces)
    }

    private static func splitConnector(shape: ShapeObject, eraserPath: [Vec2], radius: Double) -> SplitOutcome {
        // Curved arrows (with quadratic controlPoint) retain mask-based erasing, unless 100% masked
        // (handled by CanvasShapeEraserHelper.isShapeFullyMasked on gesture end).
        if shape.kind != .orthogonalArrow && shape.controlPoint != nil {
            return .unchanged
        }

        let effRadius = max(1.0, radius) + max(shape.strokeWidth * 0.5, 2.0)
        let route: [Vec2]
        if shape.kind == .orthogonalArrow {
            route = UniversalConnectorHelper.orthogonalRoute(for: shape)
        } else {
            let s = shape.lineStart ?? Vec2(shape.rect.x, shape.rect.y)
            let e = shape.lineEnd ?? Vec2(shape.rect.maxX, shape.rect.maxY)
            route = [s, e]
        }
        guard route.count >= 2 else { return .unchanged }

        let routeBounds = boundingRect(of: route).insetBy(dx: -(effRadius + 4.0), dy: -(effRadius + 4.0))
        let eraserSegs = relevantSimplifiedSegments(from: eraserPath, overlapping: routeBounds, radius: effRadius)
        guard !eraserSegs.isEmpty else { return .unchanged }

        var runs: [[Vec2]] = []
        var currentRun: [Vec2] = []
        var anyClipped = false

        for edgeIdx in 0..<(route.count - 1) {
            let a = route[edgeIdx]
            let b = route[edgeIdx + 1]
            let segLen = a.distance(to: b)
            guard segLen > 1e-4 else { continue }

            var surviving: [(Double, Double)] = [(0.0, 1.0)]
            for (q0, q1) in eraserSegs {
                guard let cutRange = segmentCapsuleIntersectionRange(a: a, b: b, q0: q0, q1: q1, radius: effRadius) else {
                    continue
                }
                let updated = subtractInterval(cutRange, from: surviving, minLength: 0.5 / segLen)
                if updated.count != surviving.count || !intervalsEqual(updated, surviving) {
                    anyClipped = true
                }
                surviving = updated
                if surviving.isEmpty { break }
            }

            if surviving.isEmpty {
                if currentRun.count >= 2 { runs.append(currentRun) }
                currentRun.removeAll(keepingCapacity: true)
                continue
            }

            for (idx, interval) in surviving.enumerated() {
                let pStart = a + (b - a) * interval.0
                let pEnd = a + (b - a) * interval.1
                if idx == 0, let last = currentRun.last, last.distance(to: pStart) <= 0.5 {
                    if last.distance(to: pEnd) > 0.25 {
                        currentRun.append(pEnd)
                    }
                } else {
                    if currentRun.count >= 2 { runs.append(currentRun) }
                    currentRun = [pStart, pEnd]
                }
            }
        }
        if currentRun.count >= 2 { runs.append(currentRun) }

        guard anyClipped else { return .unchanged }

        if shape.kind == .orthogonalArrow {
            let pieces = runs.compactMap { makeOrthoPiece(from: shape, route: $0) }
            return .replaced(pieces)
        } else {
            let pieces: [ShapeObject] = runs.compactMap { run in
                guard let s = run.first, let e = run.last, s.distance(to: e) > 1.5 else { return nil }
                return makeStraightPiece(from: shape, start: s, end: e)
            }
            return .replaced(pieces)
        }
    }

    // MARK: - Shape Outlines & Piece Builders

    private static func outlinePolyline(for shape: ShapeObject) -> [Vec2]? {
        let r = shape.rect
        guard r.width > 0.1 || r.height > 0.1 else { return nil }
        guard let local = shape.customVertices, local.count >= 2 else { return nil }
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
            case .cloud, .speechBubble:
                local = CanvasInkGeometry.polygon(CanvasInkGeometry.symbolPath(shape.kind, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))).map { Vec2($0.x / r.width, $0.y / r.height) }
            case .hexagon:
                if let sides = shape.polygonSides, (5...8).contains(sides) {
                    local = regularPolygon(sides: sides)
                } else {
                    let dx = 0.25
                    local = [Vec2(dx, 0), Vec2(1 - dx, 0), Vec2(1, 0.5), Vec2(1 - dx, 1), Vec2(dx, 1), Vec2(0, 0.5)]
                }
            case .star:
                let outerR = 0.5
                let innerR = 0.5 * 0.42
                local = (0..<10).map { i in
                    let rad = (i % 2 == 0) ? outerR : innerR
                    let a = -Double.pi * 0.5 + Double(i) * (.pi / 5.0)
                    return Vec2(0.5 + cos(a) * rad, 0.5 + sin(a) * rad)
                }
            case .connector, .arrow, .orthogonalArrow:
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

    private static func worldHolePolygons(for shape: ShapeObject) -> [[Vec2]] {
        guard let rawHoles = shape.customHoles, !rawHoles.isEmpty else { return [] }
        let r = shape.rect
        guard r.width > 0.5, r.height > 0.5 else { return [] }
        let cx = r.midX, cy = r.midY
        let cosR = cos(shape.rotation), sinR = sin(shape.rotation)
        return rawHoles.compactMap { local in
            guard local.count >= 3 else { return nil }
            let world = local.map { v in
                let px = r.x + v.x * r.width
                let py = r.y + v.y * r.height
                if abs(shape.rotation) < 1e-6 { return Vec2(px, py) }
                let dx = px - cx, dy = py - cy
                return Vec2(cx + dx * cosR - dy * sinR, cy + dx * sinR + dy * cosR)
            }
            let oriented = ensurePositiveOrientation(world)
            return abs(signedArea(oriented)) > 4.0 ? oriented : nil
        }
    }

    private static func makeClosedPiece(from shape: ShapeObject, polygon: [Vec2], holes: [[Vec2]] = []) -> ShapeObject? {
        guard polygon.count >= 3, abs(signedArea(polygon)) > 12.0 else { return nil }
        let b = boundingRect(of: polygon)
        let w = max(1.0, b.width)
        let h = max(1.0, b.height)
        var piece = shape
        piece.id = UUID()
        piece.rect = RectD(x: b.x, y: b.y, width: w, height: h)
        piece.rotation = 0
        piece.cornerRadius = 0
        piece.isLocked = false
        piece.groupID = nil
        piece.parentStickerID = nil
        piece.startAttachment = nil
        piece.endAttachment = nil
        piece.isOpenOutline = nil
        piece.isPartiallyErased = true
        piece.customVertices = polygon.map { Vec2(($0.x - b.x) / w, ($0.y - b.y) / h) }
        let normHoles: [[Vec2]] = holes.compactMap { ring in
            guard ring.count >= 3, abs(signedArea(ring)) > 4.0 else { return nil }
            return ring.map { Vec2(($0.x - b.x) / w, ($0.y - b.y) / h) }
        }
        piece.customHoles = normHoles.isEmpty ? nil : normHoles
        piece.lineStart = nil
        piece.lineEnd = nil
        piece.controlPoint = nil
        piece.orthogonalWaypoints = nil
        piece.erasedPaths = []
        return piece.isRenderableShape ? piece : nil
    }

    private static func makeOpenPiece(from shape: ShapeObject, polyline: [Vec2]) -> ShapeObject? {
        guard polyline.count >= 2, polylineLength(polyline) >= 3.0 else { return nil }
        let b = boundingRect(of: polyline)
        let padX = b.width < 1.0 ? (1.0 - b.width) * 0.5 : 0.0
        let padY = b.height < 1.0 ? (1.0 - b.height) * 0.5 : 0.0
        let rx = b.x - padX
        let ry = b.y - padY
        let w = max(1.0, b.width)
        let h = max(1.0, b.height)
        var piece = shape
        piece.id = UUID()
        piece.rect = RectD(x: rx, y: ry, width: w, height: h)
        piece.rotation = 0
        piece.cornerRadius = 0
        piece.isLocked = false
        piece.groupID = nil
        piece.parentStickerID = nil
        piece.startAttachment = nil
        piece.endAttachment = nil
        piece.fillColor = nil
        piece.isOpenOutline = true
        piece.isPartiallyErased = true
        piece.customVertices = polyline.map { Vec2(($0.x - rx) / w, ($0.y - ry) / h) }
        piece.customHoles = nil
        piece.lineStart = nil
        piece.lineEnd = nil
        piece.controlPoint = nil
        piece.orthogonalWaypoints = nil
        piece.erasedPaths = []
        return piece.isRenderableShape ? piece : nil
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
        piece.parentStickerID = nil
        piece.startAttachment = nil
        piece.endAttachment = nil
        piece.isPartiallyErased = true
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
        piece.parentStickerID = nil
        piece.startAttachment = nil
        piece.endAttachment = nil
        piece.isPartiallyErased = true
        piece.orthogonalWaypoints = OrthogonalConnectorRouter.interiorPoints(from: cleaned)
        piece.rect = UniversalConnectorHelper.arrowBoundingRect(points: cleaned)
        piece.erasedPaths = []
        return piece
    }

    // MARK: - Eraser Path Simplification & Capsule Generation

    private static func relevantSimplifiedSegments(
        from rawPath: [Vec2],
        overlapping bounds: RectD,
        radius: Double
    ) -> [(Vec2, Vec2)] {
        guard !rawPath.isEmpty else { return [] }
        var deduped: [Vec2] = [rawPath[0]]
        for p in rawPath.dropFirst() {
            if let last = deduped.last, last.distance(to: p) >= 0.5 {
                deduped.append(p)
            }
        }
        let simplified = simplifyOpenPolyline(deduped, tolerance: max(0.75, radius * 0.08))
        if simplified.count == 1 {
            let p = simplified[0]
            return bounds.contains(p) ? [(p, p)] : []
        }
        var out: [(Vec2, Vec2)] = []
        for i in 0..<(simplified.count - 1) {
            let a = simplified[i], b = simplified[i + 1]
            let segRect = RectD(
                x: min(a.x, b.x) - radius,
                y: min(a.y, b.y) - radius,
                width: abs(b.x - a.x) + radius * 2.0,
                height: abs(b.y - a.y) + radius * 2.0
            )
            if segRect.intersects(bounds) {
                out.append((a, b))
            }
        }
        return out
    }

    private static func simplifyOpenPolyline(_ points: [Vec2], tolerance: Double) -> [Vec2] {
        guard points.count > 2 else { return points }
        var keep = Array(repeating: false, count: points.count)
        keep[0] = true
        keep[points.count - 1] = true
        var stack: [(Int, Int)] = [(0, points.count - 1)]
        while let (s, e) = stack.popLast() {
            guard e - s > 1 else { continue }
            var maxDist = 0.0
            var maxIdx = s
            let a = points[s], b = points[e]
            for i in (s + 1)..<e {
                let d = pointToSegmentDistance(points[i], a, b)
                if d > maxDist {
                    maxDist = d
                    maxIdx = i
                }
            }
            if maxDist > tolerance {
                keep[maxIdx] = true
                stack.append((s, maxIdx))
                stack.append((maxIdx, e))
            }
        }
        return points.indices.compactMap { keep[$0] ? points[$0] : nil }
    }

    private static func simplifyPolygon(_ polygon: [Vec2], tolerance: Double) -> [Vec2] {
        guard polygon.count > 4 else { return polygon }
        var out: [Vec2] = []
        let n = polygon.count
        for i in 0..<n {
            let prev = out.last ?? polygon[(i + n - 1) % n]
            let cur = polygon[i]
            let next = polygon[(i + 1) % n]
            if prev.distance(to: cur) < 0.25 { continue }
            if pointToSegmentDistance(cur, prev, next) < tolerance { continue }
            out.append(cur)
        }
        return out.count >= 3 ? out : polygon
    }

    /// Convex stadium polygon approximating the swept disk of radius `radius` from `a` to `b`.
    private static func makeCapsulePolygon(from a: Vec2, to b: Vec2, radius: Double) -> [Vec2] {
        let arcSteps = 5
        let dist = a.distance(to: b)
        if dist < 1e-3 {
            return (0..<(arcSteps * 2)).map { i in
                let ang = Double(i) * (2.0 * .pi) / Double(arcSteps * 2)
                return Vec2(a.x + radius * cos(ang), a.y + radius * sin(ang))
            }
        }
        let dir = (b - a).normalized()
        let baseAngle = atan2(dir.y, dir.x)
        var pts: [Vec2] = []
        pts.reserveCapacity((arcSteps + 1) * 2)
        // Semicircle around `b` from -pi/2 to +pi/2 relative to `dir`
        for s in 0...arcSteps {
            let ang = baseAngle - .pi * 0.5 + Double(s) / Double(arcSteps) * .pi
            pts.append(Vec2(b.x + radius * cos(ang), b.y + radius * sin(ang)))
        }
        // Semicircle around `a` from +pi/2 to +3pi/2 relative to `dir`
        for s in 0...arcSteps {
            let ang = baseAngle + .pi * 0.5 + Double(s) / Double(arcSteps) * .pi
            pts.append(Vec2(a.x + radius * cos(ang), a.y + radius * sin(ang)))
        }
        return pts
    }

    // MARK: - 2D Planar Arrangement Polygon Boolean Difference (Subject \ ConvexClip)

    private enum ClipDifferenceResult {
        case disjoint
        case interiorHole
        case modified([[Vec2]])
    }

    private struct DirectedSeg {
        let u: Int
        let v: Int
    }

    private static func subtractConvexClip(_ rawClip: [Vec2], from rawSubject: [Vec2]) -> ClipDifferenceResult {
        let subject = ensurePositiveOrientation(rawSubject)
        let clip = ensureNegativeOrientation(rawClip)
        let sBounds = boundingRect(of: subject)
        let cBounds = boundingRect(of: clip)
        if !sBounds.insetBy(dx: -1e-3, dy: -1e-3).intersects(cBounds) {
            return .disjoint
        }

        let sn = subject.count
        let cn = clip.count
        var sParams: [[Double]] = Array(repeating: [0.0, 1.0], count: sn)
        var cParams: [[Double]] = Array(repeating: [0.0, 1.0], count: cn)
        var hadBoundaryCrossing = false

        for i in 0..<sn {
            let a1 = subject[i], a2 = subject[(i + 1) % sn]
            for j in 0..<cn {
                let b1 = clip[j], b2 = clip[(j + 1) % cn]
                if let (t, u) = segmentIntersectionParams(a1, a2, b1, b2) {
                    sParams[i].append(t)
                    cParams[j].append(u)
                    if (t > 1e-5 && t < 1.0 - 1e-5) || (u > 1e-5 && u < 1.0 - 1e-5) {
                        hadBoundaryCrossing = true
                    }
                } else {
                    // Check collinear / endpoint-on-edge touches so vertices match exactly.
                    if let t = pointParamOnSegment(b1, a1, a2) { sParams[i].append(t); hadBoundaryCrossing = true }
                    if let t = pointParamOnSegment(b2, a1, a2) { sParams[i].append(t); hadBoundaryCrossing = true }
                    if let u = pointParamOnSegment(a1, b1, b2) { cParams[j].append(u); hadBoundaryCrossing = true }
                    if let u = pointParamOnSegment(a2, b1, b2) { cParams[j].append(u); hadBoundaryCrossing = true }
                }
            }
        }

        if !hadBoundaryCrossing {
            let anySubjectInsideClip = subject.contains { pointInPolygon($0, clip) && distanceToPolygonBoundary($0, clip) > 1e-4 }
            if anySubjectInsideClip {
                return .modified([])
            }
            let anyClipInsideSubject = clip.contains { pointInPolygon($0, subject) && distanceToPolygonBoundary($0, subject) > 1e-4 }
            if anyClipInsideSubject {
                return .interiorHole
            }
            return .disjoint
        }

        var rawEdges: [(Vec2, Vec2)] = []

        // 1. Sub-segments of `subject` that stay outside `clip` (or share boundary with opposite interior)
        for i in 0..<sn {
            let a = subject[i], b = subject[(i + 1) % sn]
            let params = sortedUniqueParams(sParams[i])
            for k in 0..<(params.count - 1) {
                let p0 = lerp(a, b, params[k])
                let p1 = lerp(a, b, params[k + 1])
                guard p0.distance(to: p1) > 1e-4 else { continue }
                let mid = (p0 + p1) * 0.5
                let bDist = distanceToPolygonBoundary(mid, clip)
                if bDist > 1e-4 {
                    if !pointInPolygon(mid, clip) {
                        rawEdges.append((p0, p1))
                    }
                } else if hasCoincidentClipEdgeSameDirection(p0: p0, p1: p1, clip: clip) {
                    rawEdges.append((p0, p1))
                }
            }
        }

        // 2. Sub-segments of `clip` (negative orientation) that lie strictly inside `subject`
        for j in 0..<cn {
            let a = clip[j], b = clip[(j + 1) % cn]
            let params = sortedUniqueParams(cParams[j])
            for k in 0..<(params.count - 1) {
                let p0 = lerp(a, b, params[k])
                let p1 = lerp(a, b, params[k + 1])
                guard p0.distance(to: p1) > 1e-4 else { continue }
                let mid = (p0 + p1) * 0.5
                if distanceToPolygonBoundary(mid, subject) > 1e-4 && pointInPolygon(mid, subject) {
                    rawEdges.append((p0, p1))
                }
            }
        }

        if rawEdges.isEmpty {
            return .modified([])
        }

        // 3. Snap vertices into canonical indices and build directed edge graph
        var vertices: [Vec2] = []
        func vertexIndex(for p: Vec2) -> Int {
            for idx in vertices.indices {
                if vertices[idx].distance(to: p) <= 1e-3 {
                    return idx
                }
            }
            vertices.append(p)
            return vertices.count - 1
        }

        var edges: [DirectedSeg] = []
        for (p0, p1) in rawEdges {
            let u = vertexIndex(for: p0)
            let v = vertexIndex(for: p1)
            if u != v {
                edges.append(DirectedSeg(u: u, v: v))
            }
        }

        // Cancel opposite pairs if snapping created any degenerate overlap
        var keepEdge = Array(repeating: true, count: edges.count)
        for i in edges.indices where keepEdge[i] {
            for j in (i + 1)..<edges.count where keepEdge[j] {
                if edges[i].u == edges[j].v && edges[i].v == edges[j].u {
                    keepEdge[i] = false
                    keepEdge[j] = false
                    break
                }
            }
        }
        edges = edges.indices.compactMap { keepEdge[$0] ? edges[$0] : nil }
        if edges.isEmpty {
            return .modified([])
        }

        var outgoing: [[Int]] = Array(repeating: [], count: vertices.count)
        var inDeg = Array(repeating: 0, count: vertices.count)
        for (idx, e) in edges.enumerated() {
            outgoing[e.u].append(idx)
            inDeg[e.v] += 1
        }
        for v in vertices.indices {
            if outgoing[v].count != inDeg[v] {
                return .disjoint
            }
        }

        // 4. Walk simple cycles by hugging the positive-area interior at any shared vertex
        var used = Array(repeating: false, count: edges.count)
        var loops: [[Vec2]] = []

        for startEdgeIdx in edges.indices where !used[startEdgeIdx] {
            var cycle: [Vec2] = []
            var currEdgeIdx = startEdgeIdx
            var guardCount = 0
            var closed = false

            while guardCount <= edges.count {
                guardCount += 1
                used[currEdgeIdx] = true
                let e = edges[currEdgeIdx]
                cycle.append(vertices[e.u])
                if e.v == edges[startEdgeIdx].u {
                    closed = true
                    break
                }
                let inDir = (vertices[e.v] - vertices[e.u]).normalized()
                let candidates = outgoing[e.v].filter { !used[$0] }
                guard let nextEdgeIdx = pickSharpestInteriorEdge(
                    from: e.v,
                    inDir: inDir,
                    candidates: candidates,
                    edges: edges,
                    vertices: vertices
                ) else {
                    break
                }
                currEdgeIdx = nextEdgeIdx
            }

            if closed, cycle.count >= 3, signedArea(cycle) > 12.0 {
                loops.append(cycle)
            }
        }

        return .modified(loops)
    }

    private static func polygonStrictlyInside(_ inner: [Vec2], outer: [Vec2]) -> Bool {
        guard inner.count >= 3, outer.count >= 3 else { return false }
        for pt in inner {
            if !pointInPolygon(pt, outer) || distanceToPolygonBoundary(pt, outer) <= 1e-3 {
                return false
            }
        }
        for i in 0..<inner.count {
            let a1 = inner[i], a2 = inner[(i + 1) % inner.count]
            for j in 0..<outer.count {
                if segmentIntersectionParams(a1, a2, outer[j], outer[(j + 1) % outer.count]) != nil {
                    return false
                }
            }
        }
        return true
    }

    private static func mergeHolePolygon(_ rawNew: [Vec2], into holes: inout [[Vec2]]) {
        var current = ensurePositiveOrientation(rawNew)
        guard abs(signedArea(current)) > 4.0 else { return }
        var mergedAny = true
        while mergedAny {
            mergedAny = false
            var remaining: [[Vec2]] = []
            for existing in holes {
                if let combined = unionPolygons(existing, current) {
                    current = ensurePositiveOrientation(combined)
                    mergedAny = true
                } else {
                    remaining.append(existing)
                }
            }
            holes = remaining
        }
        holes.append(current)
    }

    /// Computes planar union of two overlapping simple polygons (positive orientation).
    /// Returns `nil` when disjoint; returns the outer positive-area union boundary when overlapping.
    private static func unionPolygons(_ rawA: [Vec2], _ rawB: [Vec2]) -> [Vec2]? {
        let polyA = ensurePositiveOrientation(rawA)
        let polyB = ensurePositiveOrientation(rawB)
        let aBounds = boundingRect(of: polyA)
        let bBounds = boundingRect(of: polyB)
        if !aBounds.insetBy(dx: -1e-2, dy: -1e-2).intersects(bBounds) {
            return nil
        }

        let an = polyA.count
        let bn = polyB.count
        var aParams: [[Double]] = Array(repeating: [0.0, 1.0], count: an)
        var bParams: [[Double]] = Array(repeating: [0.0, 1.0], count: bn)
        var hadCrossing = false

        for i in 0..<an {
            let a1 = polyA[i], a2 = polyA[(i + 1) % an]
            for j in 0..<bn {
                let b1 = polyB[j], b2 = polyB[(j + 1) % bn]
                if let (t, u) = segmentIntersectionParams(a1, a2, b1, b2) {
                    aParams[i].append(t)
                    bParams[j].append(u)
                    if (t > 1e-5 && t < 1.0 - 1e-5) || (u > 1e-5 && u < 1.0 - 1e-5) {
                        hadCrossing = true
                    }
                } else {
                    if let t = pointParamOnSegment(b1, a1, a2) { aParams[i].append(t); hadCrossing = true }
                    if let t = pointParamOnSegment(b2, a1, a2) { aParams[i].append(t); hadCrossing = true }
                    if let u = pointParamOnSegment(a1, b1, b2) { bParams[j].append(u); hadCrossing = true }
                    if let u = pointParamOnSegment(a2, b1, b2) { bParams[j].append(u); hadCrossing = true }
                }
            }
        }

        if !hadCrossing {
            if polyA.allSatisfy({ pointInPolygon($0, polyB) }) { return polyB }
            if polyB.allSatisfy({ pointInPolygon($0, polyA) }) { return polyA }
            return nil
        }

        var rawEdges: [(Vec2, Vec2)] = []
        for i in 0..<an {
            let a = polyA[i], b = polyA[(i + 1) % an]
            let params = sortedUniqueParams(aParams[i])
            for k in 0..<(params.count - 1) {
                let p0 = lerp(a, b, params[k])
                let p1 = lerp(a, b, params[k + 1])
                guard p0.distance(to: p1) > 1e-4 else { continue }
                let mid = (p0 + p1) * 0.5
                let bDist = distanceToPolygonBoundary(mid, polyB)
                if bDist > 1e-4 {
                    if !pointInPolygon(mid, polyB) { rawEdges.append((p0, p1)) }
                } else if hasCoincidentClipEdgeSameDirection(p0: p0, p1: p1, clip: polyB) {
                    rawEdges.append((p0, p1))
                }
            }
        }
        for j in 0..<bn {
            let a = polyB[j], b = polyB[(j + 1) % bn]
            let params = sortedUniqueParams(bParams[j])
            for k in 0..<(params.count - 1) {
                let p0 = lerp(a, b, params[k])
                let p1 = lerp(a, b, params[k + 1])
                guard p0.distance(to: p1) > 1e-4 else { continue }
                let mid = (p0 + p1) * 0.5
                if distanceToPolygonBoundary(mid, polyA) > 1e-4 && !pointInPolygon(mid, polyA) {
                    rawEdges.append((p0, p1))
                }
            }
        }
        guard !rawEdges.isEmpty else { return nil }

        var vertices: [Vec2] = []
        func vertexIndex(for p: Vec2) -> Int {
            for idx in vertices.indices where vertices[idx].distance(to: p) <= 1e-3 {
                return idx
            }
            vertices.append(p)
            return vertices.count - 1
        }
        var edges: [DirectedSeg] = []
        for (p0, p1) in rawEdges {
            let u = vertexIndex(for: p0)
            let v = vertexIndex(for: p1)
            if u != v { edges.append(DirectedSeg(u: u, v: v)) }
        }
        var keepEdge = Array(repeating: true, count: edges.count)
        for i in edges.indices where keepEdge[i] {
            for j in (i + 1)..<edges.count where keepEdge[j] {
                if edges[i].u == edges[j].v && edges[i].v == edges[j].u {
                    keepEdge[i] = false
                    keepEdge[j] = false
                    break
                }
            }
        }
        edges = edges.indices.compactMap { keepEdge[$0] ? edges[$0] : nil }
        guard !edges.isEmpty else { return nil }

        var outgoing: [[Int]] = Array(repeating: [], count: vertices.count)
        var inDeg = Array(repeating: 0, count: vertices.count)
        for (idx, e) in edges.enumerated() {
            outgoing[e.u].append(idx)
            inDeg[e.v] += 1
        }
        for v in vertices.indices where outgoing[v].count != inDeg[v] {
            return nil
        }

        var used = Array(repeating: false, count: edges.count)
        var bestOuter: [Vec2]?
        var bestArea = 4.0

        for startEdgeIdx in edges.indices where !used[startEdgeIdx] {
            var cycle: [Vec2] = []
            var currEdgeIdx = startEdgeIdx
            var guardCount = 0
            var closed = false
            while guardCount <= edges.count {
                guardCount += 1
                used[currEdgeIdx] = true
                let e = edges[currEdgeIdx]
                cycle.append(vertices[e.u])
                if e.v == edges[startEdgeIdx].u {
                    closed = true
                    break
                }
                let inDir = (vertices[e.v] - vertices[e.u]).normalized()
                let candidates = outgoing[e.v].filter { !used[$0] }
                guard let nextEdgeIdx = pickSharpestInteriorEdge(
                    from: e.v,
                    inDir: inDir,
                    candidates: candidates,
                    edges: edges,
                    vertices: vertices
                ) else { break }
                currEdgeIdx = nextEdgeIdx
            }
            if closed, cycle.count >= 3 {
                let a = signedArea(cycle)
                if a > bestArea {
                    bestArea = a
                    bestOuter = cycle
                }
            }
        }
        return bestOuter
    }

    private static func pickSharpestInteriorEdge(
        from vertex: Int,
        inDir: Vec2,
        candidates: [Int],
        edges: [DirectedSeg],
        vertices: [Vec2]
    ) -> Int? {
        if candidates.count <= 1 { return candidates.first }
        let backDir = Vec2(-inDir.x, -inDir.y)
        var bestIdx: Int?
        var bestScore = Double.greatestFiniteMagnitude
        for edgeIdx in candidates {
            let outDir = (vertices[edges[edgeIdx].v] - vertices[vertex]).normalized()
            let cross = backDir.x * outDir.y - backDir.y * outDir.x
            let dot = backDir.x * outDir.x + backDir.y * outDir.y
            // Clockwise angle from backDir in (0, 2pi]; smallest angle hugs the +area interior.
            var ang = atan2(cross, dot)
            if ang < 0 { ang += 2.0 * .pi }
            let cw = 2.0 * .pi - ang
            let score = cw <= 1e-9 ? 2.0 * .pi : cw
            if score < bestScore {
                bestScore = score
                bestIdx = edgeIdx
            }
        }
        return bestIdx
    }

    private static func hasCoincidentClipEdgeSameDirection(p0: Vec2, p1: Vec2, clip: [Vec2]) -> Bool {
        let dir = (p1 - p0).normalized()
        let mid = (p0 + p1) * 0.5
        for j in 0..<clip.count {
            let c0 = clip[j], c1 = clip[(j + 1) % clip.count]
            if pointToSegmentDistance(mid, c0, c1) <= 1e-4 {
                let cDir = (c1 - c0).normalized()
                if dir.x * cDir.x + dir.y * cDir.y > 0.9 {
                    return true
                }
            }
        }
        return false
    }

    // MARK: - Segment-Capsule Analytical Interval Subtraction

    private static func segmentCapsuleIntersectionRange(
        a: Vec2,
        b: Vec2,
        q0: Vec2,
        q1: Vec2,
        radius: Double
    ) -> (Double, Double)? {
        let d = b - a
        let dLenSq = d.lengthSquared
        guard dLenSq > 1e-9 else {
            return pointToSegmentDistance(a, q0, q1) <= radius ? (0.0, 1.0) : nil
        }

        var tMin = Double.greatestFiniteMagnitude
        var tMax = -Double.greatestFiniteMagnitude
        var hitAny = false

        func include(_ range: (Double, Double)?) {
            guard let (s, e) = range else { return }
            let cs = max(0.0, min(1.0, s))
            let ce = max(0.0, min(1.0, e))
            if ce >= cs {
                tMin = min(tMin, cs)
                tMax = max(tMax, ce)
                hitAny = true
            }
        }

        include(segmentDiskIntersectionRange(a: a, d: d, dLenSq: dLenSq, center: q0, radius: radius))
        if q0.distance(to: q1) > 1e-4 {
            include(segmentDiskIntersectionRange(a: a, d: d, dLenSq: dLenSq, center: q1, radius: radius))
            include(segmentSlabIntersectionRange(a: a, d: d, q0: q0, q1: q1, radius: radius))
        }

        return hitAny ? (tMin, tMax) : nil
    }

    private static func segmentDiskIntersectionRange(
        a: Vec2,
        d: Vec2,
        dLenSq: Double,
        center: Vec2,
        radius: Double
    ) -> (Double, Double)? {
        let f = a - center
        let bCoef = 2.0 * (f.x * d.x + f.y * d.y)
        let cCoef = f.lengthSquared - radius * radius
        let disc = bCoef * bCoef - 4.0 * dLenSq * cCoef
        guard disc >= 0 else { return nil }
        let sqrtDisc = sqrt(disc)
        let t0 = (-bCoef - sqrtDisc) / (2.0 * dLenSq)
        let t1 = (-bCoef + sqrtDisc) / (2.0 * dLenSq)
        guard t1 >= 0.0 && t0 <= 1.0 else { return nil }
        return (t0, t1)
    }

    private static func segmentSlabIntersectionRange(
        a: Vec2,
        d: Vec2,
        q0: Vec2,
        q1: Vec2,
        radius: Double
    ) -> (Double, Double)? {
        let q = q1 - q0
        let len = q.length
        guard len > 1e-6 else { return nil }
        let u = Vec2(q.x / len, q.y / len)
        let n = Vec2(-u.y, u.x)
        let rel = a - q0

        var t0 = 0.0
        var t1 = 1.0

        func clipLinear(pVal: Double, pSlope: Double, minBound: Double, maxBound: Double) -> Bool {
            if abs(pSlope) < 1e-12 {
                return pVal >= minBound && pVal <= maxBound
            }
            var lo = (minBound - pVal) / pSlope
            var hi = (maxBound - pVal) / pSlope
            if lo > hi { swap(&lo, &hi) }
            t0 = max(t0, lo)
            t1 = min(t1, hi)
            return t0 <= t1
        }

        let u0 = rel.x * u.x + rel.y * u.y
        let du = d.x * u.x + d.y * u.y
        guard clipLinear(pVal: u0, pSlope: du, minBound: 0.0, maxBound: len) else { return nil }

        let n0 = rel.x * n.x + rel.y * n.y
        let dn = d.x * n.x + d.y * n.y
        guard clipLinear(pVal: n0, pSlope: dn, minBound: -radius, maxBound: radius) else { return nil }

        return (t0, t1)
    }

    private static func subtractInterval(
        _ cut: (Double, Double),
        from intervals: [(Double, Double)],
        minLength: Double
    ) -> [(Double, Double)] {
        var out: [(Double, Double)] = []
        for (s, e) in intervals {
            if cut.1 <= s || cut.0 >= e {
                out.append((s, e))
                continue
            }
            if cut.0 > s + minLength {
                out.append((s, cut.0))
            }
            if cut.1 < e - minLength {
                out.append((cut.1, e))
            }
        }
        return out
    }

    private static func intervalsEqual(_ a: [(Double, Double)], _ b: [(Double, Double)]) -> Bool {
        guard a.count == b.count else { return false }
        for i in a.indices {
            if abs(a[i].0 - b[i].0) > 1e-6 || abs(a[i].1 - b[i].1) > 1e-6 { return false }
        }
        return true
    }

    // MARK: - Low-Level Geometry Helpers

    private static func ensurePositiveOrientation(_ polygon: [Vec2]) -> [Vec2] {
        signedArea(polygon) < 0 ? Array(polygon.reversed()) : polygon
    }

    private static func ensureNegativeOrientation(_ polygon: [Vec2]) -> [Vec2] {
        signedArea(polygon) > 0 ? Array(polygon.reversed()) : polygon
    }

    private static func boundingRect(of points: [Vec2]) -> RectD {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points.dropFirst() {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return RectD(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private static func polylineLength(_ points: [Vec2]) -> Double {
        guard points.count >= 2 else { return 0 }
        var acc = 0.0
        for i in 0..<(points.count - 1) {
            acc += points[i].distance(to: points[i + 1])
        }
        return acc
    }

    private static func lerp(_ a: Vec2, _ b: Vec2, _ t: Double) -> Vec2 {
        Vec2(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
    }

    private static func sortedUniqueParams(_ raw: [Double]) -> [Double] {
        let sorted = raw.map { max(0.0, min(1.0, $0)) }.sorted()
        var out: [Double] = []
        for t in sorted {
            if let last = out.last, abs(last - t) <= 1e-6 { continue }
            out.append(t)
        }
        if out.first != 0.0 { out.insert(0.0, at: 0) }
        if out.last != 1.0 { out.append(1.0) }
        return out
    }

    private static func segmentIntersectionParams(_ p1: Vec2, _ p2: Vec2, _ p3: Vec2, _ p4: Vec2) -> (Double, Double)? {
        let d1 = p2 - p1, d2 = p4 - p3
        let denom = d1.x * d2.y - d1.y * d2.x
        if abs(denom) < 1e-10 { return nil }
        let t = ((p3.x - p1.x) * d2.y - (p3.y - p1.y) * d2.x) / denom
        let u = ((p3.x - p1.x) * d1.y - (p3.y - p1.y) * d1.x) / denom
        if t < -1e-6 || t > 1.0 + 1e-6 || u < -1e-6 || u > 1.0 + 1e-6 { return nil }
        return (max(0.0, min(1.0, t)), max(0.0, min(1.0, u)))
    }

    private static func pointParamOnSegment(_ p: Vec2, _ a: Vec2, _ b: Vec2) -> Double? {
        let ab = b - a
        let lenSq = ab.lengthSquared
        guard lenSq > 1e-10 else { return nil }
        let t = ((p.x - a.x) * ab.x + (p.y - a.y) * ab.y) / lenSq
        guard t > 1e-5 && t < 1.0 - 1e-5 else { return nil }
        let proj = Vec2(a.x + ab.x * t, a.y + ab.y * t)
        return proj.distance(to: p) <= 1e-4 ? t : nil
    }

    private static func distanceToPolygonBoundary(_ p: Vec2, _ polygon: [Vec2]) -> Double {
        guard polygon.count >= 2 else { return .greatestFiniteMagnitude }
        var best = Double.greatestFiniteMagnitude
        for i in 0..<polygon.count {
            best = min(best, pointToSegmentDistance(p, polygon[i], polygon[(i + 1) % polygon.count]))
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
