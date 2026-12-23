import SwiftUI
import PencilKit
import DocumentModel
import InkEngineMath

/// Paths here are in document coordinates. Bounding boxes only reject candidates.
enum CanvasInkGeometry {
    // Only offer connector editing for an intact, confirmed PencilKit hold.
    static func snapConnector(_ strokes: [InkStroke], measured: Bool = false) -> ShapeObject? {
        guard let first = strokes.first, let snap = first.nativeInk?.snapID,
              strokes.allSatisfy({ $0.nativeInk?.snapID == snap &&
                  $0.nativeInk?.snapCount == strokes.count && $0.groupID == nil }),
              let shaft = strokes.max(by: {
                  hypot($0.bounds.width, $0.bounds.height) < hypot($1.bounds.width, $1.bounds.height)
              }), let payload = shaft.nativeInk else { return nil }
        let kind: GeometricShapeKind
        var a: Vec2
        var b: Vec2
        var bend: Vec2?
        // A native straight hold can be one cubic. The freehand recognizer
        // needs at least four samples, so also accept a straight stored path.
        var recognition = HoldToSnapRecognizer.recognize(stroke: shaft)
        if recognition == nil, let start = shaft.segments.first?.p0, let end = shaft.segments.last?.p1 {
            let length = start.distance(to: end)
            let axis = end - start
            guard length > shaft.baseWidth, shaft.segments.allSatisfy({ segment in
                [segment.p0, segment.cp1, segment.cp2, segment.p1].allSatisfy { point in
                    let delta = point - start
                    let along = axis.x * delta.x + axis.y * delta.y
                    return along >= 0 && along <= axis.x * axis.x + axis.y * axis.y &&
                        abs(axis.x * delta.y - axis.y * delta.x) <= length * shaft.baseWidth / 2
                }
            }) else { return nil }
            recognition = .line(start: start, end: end)
        }
        switch recognition {
        case .line(let start, let end):
            a = start
            b = end
            kind = strokes.count == 1 ? .connector : .arrow
            if strokes.count > 1 {
                let head = strokes.filter { $0.id != shaft.id }.flatMap { $0.segments.flatMap { [$0.p0, $0.p1] } }
                guard !head.isEmpty else { return nil }
                func distance(_ point: Vec2) -> Double {
                    head.map { $0.distance(to: point) }.min() ?? .infinity
                }
                if distance(a) < distance(b) { swap(&a, &b) }
                guard distance(b) < distance(a), distance(b) <= shaft.baseWidth else { return nil }
            }
        case .arrow(let start, let end, let control):
            a = start
            b = end
            kind = .arrow
            bend = control
        default: return nil
        }
        let rect = UniversalConnectorHelper.arrowBoundingRect(start: a, end: b, control: bend)
        var shape = ShapeObject(id: shaft.id, kind: kind, rect: rect, strokeColor: shaft.color,
            strokeWidth: shaft.baseWidth, dashPattern: shaft.dashPattern, pageIndex: shaft.pageIndex,
            lineStart: a, lineEnd: b, controlPoint: bend, toolKind: shaft.tool,
            parentStickerID: shaft.parentStickerID, authoredPaperDark: shaft.authoredPaperDark)
        if measured {
            guard let path = (try? PKDrawing(data: payload.data))?.strokes.first,
                  path.mask == nil else { return nil }
            shape.snappedInk = PencilKitStrokeBridge.heldInkStyle(path, width: payload.width, zoom: 1)
                ?? ShapeObject.SnappedInk()
        }
        return shape
    }

    static func snapNode(_ ink: InkStroke, measured: Bool = false) -> ShapeObject? {
        guard let payload = ink.nativeInk, payload.snapID != nil, payload.snapCount == 1,
              ink.groupID == nil, let first = ink.segments.first?.p0,
              let last = ink.segments.last?.p1 else { return nil }
        let kind: GeometricShapeKind
        let box: RectD
        var angle = 0.0
        var vertices: [Vec2]?
        switch HoldToSnapRecognizer.recognize(stroke: ink) {
        case .circle(let center, let radius):
            kind = .circle
            box = RectD(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        case .ellipse(let rect, let rotation):
            kind = .circle
            box = rect
            angle = rotation
        case .rectangle(let rect, let rotation):
            kind = .rectangle
            box = rect
            angle = rotation
        case .triangle(let points):
            kind = .triangle
            box = RectD.bounding(points: points)
            vertices = points
        case .line, .arrow: return nil
        case nil:
            guard first.distance(to: last) <= ink.baseWidth, ink.segments.count >= 3 else { return nil }
            let points = ink.segments.map(\.p0)
            kind = .rectangle
            box = RectD.bounding(points: points)
            vertices = points
        }
        guard box.width > 0, box.height > 0 else { return nil }
        // Keep the actual confirmed contour, even if the coarse classifier
        // calls a bubble a rectangle or a cloud an ellipse.
        var frame = box
        if measured {
            let contour = polygon(inkPath(ink))
            if contour.count >= 3 {
                // Normalize in the recognized local axes so rotated boxes
                // keep their original controls as well as their outline.
                let c = cos(angle), s = sin(angle)
                let local = contour.map { p -> Vec2 in
                    let dx = p.x - box.midX, dy = p.y - box.midY
                    return Vec2(dx * c + dy * s, dy * c - dx * s)
                }
                let extent = RectD.bounding(points: local)
                let cx = box.midX + extent.midX * c - extent.midY * s
                let cy = box.midY + extent.midX * s + extent.midY * c
                frame = RectD(x: cx - extent.width / 2, y: cy - extent.height / 2,
                              width: extent.width, height: extent.height)
                vertices = local.map { Vec2($0.x + cx, $0.y + cy) }
            }
        }
        guard frame.width > 0, frame.height > 0 else { return nil }
        let normalized = vertices?.map { Vec2(($0.x - frame.x) / frame.width, ($0.y - frame.y) / frame.height) }
        var shape = ShapeObject(id: ink.id, kind: kind, rect: frame, rotation: angle,
            strokeColor: ink.color, strokeWidth: ink.baseWidth, dashPattern: ink.dashPattern,
            pageIndex: ink.pageIndex, customVertices: normalized, toolKind: ink.tool,
            parentStickerID: ink.parentStickerID, authoredPaperDark: ink.authoredPaperDark)
        if measured {
            guard let path = (try? PKDrawing(data: payload.data))?.strokes.first,
                  path.mask == nil else { return nil }
            var nib = PencilKitStrokeBridge.heldInkStyle(path, width: payload.width, zoom: 1)
                ?? ShapeObject.SnappedInk()
            nib.azimuth -= angle
            shape.snappedInk = nib
        }
        return shape
    }

    // One normalized outline for the tray, preview, editor, cutter and PDF.
    static func symbolPath(_ kind: GeometricShapeKind, in rect: CGRect) -> CGPath {
        let path = CGMutablePath()
        if kind == .cloud {
            path.move(to: CGPoint(x: 0.22, y: 0.98))
            path.addCurve(to: CGPoint(x: 0.16, y: 0.43), control1: CGPoint(x: -0.06, y: 0.98), control2: CGPoint(x: -0.07, y: 0.51))
            path.addCurve(to: CGPoint(x: 0.72, y: 0.23), control1: CGPoint(x: 0.16, y: 0), control2: CGPoint(x: 0.57, y: -0.15))
            path.addCurve(to: CGPoint(x: 0.89, y: 0.49), control1: CGPoint(x: 0.84, y: 0.19), control2: CGPoint(x: 0.9, y: 0.32))
            path.addCurve(to: CGPoint(x: 0.81, y: 0.98), control1: CGPoint(x: 1.08, y: 0.55), control2: CGPoint(x: 1.04, y: 0.98))
        } else {
            path.move(to: CGPoint(x: 0.2, y: 0.8))
            path.addQuadCurve(to: CGPoint(x: 0, y: 0.6), control: CGPoint(x: 0, y: 0.8))
            path.addLine(to: CGPoint(x: 0, y: 0.2))
            path.addQuadCurve(to: CGPoint(x: 0.2, y: 0), control: .zero)
            path.addLine(to: CGPoint(x: 0.8, y: 0))
            path.addQuadCurve(to: CGPoint(x: 1, y: 0.2), control: CGPoint(x: 1, y: 0))
            path.addLine(to: CGPoint(x: 1, y: 0.6))
            path.addQuadCurve(to: CGPoint(x: 0.8, y: 0.8), control: CGPoint(x: 1, y: 0.8))
            path.addLine(to: CGPoint(x: 0.46, y: 0.8))
            path.addLine(to: CGPoint(x: 0.18, y: 1))
            path.addLine(to: CGPoint(x: 0.24, y: 0.8))
        }
        path.closeSubpath()
        let b = path.boundingBoxOfPath
        var map = CGAffineTransform(translationX: rect.minX, y: rect.minY)
            .scaledBy(x: rect.width / b.width, y: rect.height / b.height)
            .translatedBy(x: -b.minX, y: -b.minY)
        return path.copy(using: &map) ?? path
    }

    /// A straight stroke has no off-axis landmark. Capture the full grip
    /// transform once on release, including changes normal to a line.
    static func resizedSnap(_ original: InkStroke, segments: [CubicInkSegment],
                            by matrix: CGAffineTransform) -> NativeInkPayload? {
        guard let payload = original.nativeInk, payload.snapID != nil,
              let prior = NativeInkPlacement(payload, segments: original.segments),
              var path = (try? PKDrawing(data: payload.data))?.strokes.first else { return nil }
        let placement = CGAffineTransform(a: prior.a, b: prior.b, c: prior.c, d: prior.d,
                                          tx: prior.tx, ty: prior.ty)
        path.transform = path.transform.concatenating(placement).concatenating(matrix)
        var next = NativeInkPayload(data: PKDrawing(strokes: [path]).dataRepresentation(),
                                    width: payload.width, segments: segments)
        next?.snapID = payload.snapID
        next?.snapCount = payload.snapCount
        next?.guidedPencil = payload.guidedPencil
        return next
    }

    static func point(_ p: Vec2) -> CGPoint { CGPoint(x: p.x, y: p.y) }

    static func lassoRegion(_ points: [Vec2]) -> CGPath {
        var contour = points
        while contour.count > 1 && contour.last == contour.first { contour.removeLast() }
        guard contour.count >= 3 else { return CGMutablePath() }
        return line(contour, closed: true).normalized(using: .evenOdd)
    }

    static func line(_ points: [Vec2], closed: Bool = false) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points.map(point))
        if closed { path.closeSubpath() }
        return path
    }

    // Encode multiple contours in the existing even-odd lasso polygon. Each
    // bridge is retraced, so holes and disconnected regions stay transparent.
    static func polygon(_ area: CGPath) -> [Vec2] {
        var points: [Vec2] = []
        var start: Vec2?
        area.flattened(threshold: 0.1).applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint, .addLineToPoint:
                let p = Vec2(e.points[0].x, e.points[0].y)
                if e.type == .moveToPoint { start = p }
                points.append(p)
            case .closeSubpath:
                if let start, let first = points.first {
                    points.append(start)
                    if first != start { points.append(first) }
                }
            default: break
            }
        }
        return points
    }

    static func band(_ points: [Vec2], radius: Double) -> CGPath {
        guard let first = points.first else { return CGMutablePath() }
        if points.allSatisfy({ $0 == first }) {
            return CGPath(ellipseIn: CGRect(x: first.x-radius, y: first.y-radius,
                                            width: 2*radius, height: 2*radius), transform: nil)
        }
        return line(points).copy(strokingWithWidth: 2*radius, lineCap: .round, lineJoin: .round, miterLimit: 1)
    }

    static func rotated(_ rect: RectD, angle: Double, shape: ShapeObject? = nil) -> CGPath {
        let box = CGRect(x: -rect.width/2, y: -rect.height/2, width: rect.width, height: rect.height)
        let path = shape.map { PaperCanvasUnderlayView.shapePath(for: $0, in: box) } ?? Path(box)
        return path.applying(CGAffineTransform(translationX: rect.midX, y: rect.midY).rotated(by: angle)).cgPath
    }

    static func outline(_ shape: ShapeObject) -> CGPath {
        guard shape.isConnectorLike else { return rotated(shape.rect, angle: shape.rotation, shape: shape) }
        let r = shape.rect
        let a = point(shape.lineStart ?? Vec2(r.x, r.y))
        var b = point(shape.lineEnd ?? Vec2(r.maxX, r.maxY))
        var ref = shape.controlPoint.map(point) ?? a
        var path = Path()
        let elbow = shape.kind == .orthogonalArrow
        if elbow {
            let route = UniversalConnectorHelper.orthogonalRoute(for: shape)
            guard route.count >= 2 else { return path.cgPath }
            path = OrthogonalConnectorRouter.roundedPath(route, radius: max(0, shape.cornerRadius), transform: point)
            b = point(route[route.count-1])
            ref = point(route[route.count-2])
        } else {
            path.move(to: a)
            if shape.controlPoint != nil { path.addQuadCurve(to: b, control: ref) }
            else { path.addLine(to: b) }
            if hypot(b.x-ref.x, b.y-ref.y) < 2 { ref = a }
        }
        let length = elbow ? hypot(b.x-ref.x, b.y-ref.y) : hypot(b.x-a.x, b.y-a.y)
        if (elbow || shape.kind == .arrow), length > 4, hypot(b.x-ref.x, b.y-ref.y) > 2 {
            let angle = atan2(b.y-ref.y, b.x-ref.x)
            let head = min(max(elbow ? 0 : 12, CGFloat(shape.arrowOutlineWidth)*3.8), length*0.45)
            if head > 1 {
                path.move(to: CGPoint(x: b.x-head*cos(angle-0.52), y: b.y-head*sin(angle-0.52)))
                path.addLine(to: b)
                path.addLine(to: CGPoint(x: b.x-head*cos(angle+0.52), y: b.y-head*sin(angle+0.52)))
            }
        }
        return path.cgPath
    }

    static func dashed(_ path: CGPath, _ pattern: InkDashPattern, width: CGFloat) -> CGPath {
        switch pattern {
        case .solid: return path
        case .dashed: return path.copy(dashingWithPhase: 0, lengths: [max(width*2.6, 5.2), max(width*2.2, 5)])
        case .dotted: return path.copy(dashingWithPhase: 0, lengths: [0.001, max(width*2.6, 5.5)])
        }
    }

    static func hits(_ shape: ShapeObject, region: CGPath) -> Bool {
        let path = outline(shape)
        let w = CGFloat(shape.arrowOutlineWidth)
        var area = region
        for mask in shape.erasedPaths {
            area = area.subtracting(band(mask.points, radius: mask.radius), using: .winding)
        }
        if (shape.fillColor?.a ?? 0) > 0, !path.intersection(area, using: .evenOdd).isEmpty { return true }
        guard w > 0, shape.strokeColor.a > 0 else { return false }
        let edge = dashed(path, shape.dashPattern, width: w)
            .copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 1)
        return !edge.intersection(area, using: .winding).isEmpty
    }

    static func inkPath(_ ink: InkStroke) -> CGPath {
        let path = CGMutablePath()
        for s in ink.segments {
            if path.isEmpty || path.currentPoint != point(s.p0) { path.move(to: point(s.p0)) }
            path.addCurve(to: point(s.p1), control1: point(s.cp1), control2: point(s.cp2))
        }
        return path
    }

    static func hits(_ ink: InkStroke, region: CGPath) -> Bool {
        guard ink.color.a > 0, ink.bounds.intersects(rect(region.boundingBoxOfPath)) else { return false }
        if ink.fillColor != nil, !inkPath(ink).intersection(region, using: .evenOdd).isEmpty { return true }
        if ink.dashPattern == .solid, let payload = ink.nativeInk, let edit = NativeInkPlacement(payload, segments: ink.segments),
           var stroke = (try? PKDrawing(data: payload.data))?.strokes.first {
            stroke.transform = stroke.transform.concatenating(CGAffineTransform(
                a: edit.a, b: edit.b, c: edit.c, d: edit.d, tx: edit.tx, ty: edit.ty))
            if payload.width > 0, ink.baseWidth != payload.width {
                let factor = CGFloat(ink.baseWidth / payload.width)
                let controls = stroke.path.map { p in
                    PKStrokePoint(location: p.location, timeOffset: p.timeOffset,
                        size: CGSize(width: p.size.width * factor, height: p.size.height * factor),
                        opacity: p.opacity, force: p.force, azimuth: p.azimuth,
                        altitude: p.altitude, secondaryScale: p.secondaryScale)
                }
                stroke.path = PKStrokePath(controlPoints: controls, creationDate: stroke.path.creationDate)
            }
            // A PencilKit erasure can leave the entire original spline under a mask.
            // Sample the actual composited alpha inside the lasso for masked ink.
            if let mask = stroke.mask {
                var inverse = stroke.transform.inverted()
                guard let local = region.copy(using: &inverse),
                      !mask.cgPath.intersection(local, using: .winding).isEmpty else { return false }
            }
            guard !stroke.renderBounds.isEmpty, !stroke.renderBounds.isInfinite else { return false }
            if stroke.mask == nil && CGPath(rect: stroke.renderBounds, transform: nil)
                .subtracting(region, using: .winding).isEmpty { return true }
            do {
                let box = region.boundingBoxOfPath.intersection(stroke.renderBounds)
                guard !box.isEmpty, !region.intersection(CGPath(rect: box, transform: nil), using: .winding).isEmpty else { return false }
                let scale = min(3, 768 / max(box.width, box.height))
                let image = PKDrawing(strokes: [stroke]).image(from: box, scale: scale)
                let format = UIGraphicsImageRendererFormat()
                format.scale = scale
                let crop = UIGraphicsImageRenderer(size: box.size, format: format).image { context in
                    context.cgContext.setShouldAntialias(false)
                    context.cgContext.translateBy(x: -box.minX, y: -box.minY)
                    context.cgContext.addPath(region)
                    context.cgContext.clip(using: .evenOdd)
                    image.draw(in: box)
                }
                return crop.cgImage.map(SnappedInkRenderer.hasCoverage) ?? false
            }
        }
        let path = inkPath(ink)
        let w = CGFloat(ink.baseWidth)
        guard w > 0 else { return false }
        let edge = dashed(path, ink.dashPattern, width: w)
            .copy(strokingWithWidth: w, lineCap: .round, lineJoin: .round, miterLimit: 1)
        return !edge.intersection(region, using: .winding).isEmpty
    }

    static func rect(_ r: CGRect) -> RectD {
        RectD(x: r.minX, y: r.minY, width: r.width, height: r.height)
    }

    // Also handle documents saved before single-island cuts clipped their
    // selection geometry. Map the mask through all subsequent lasso edits.
    static func visibleBounds(_ ink: InkStroke) -> RectD {
        guard let payload = ink.nativeInk, payload.snapID == nil,
              let placement = NativeInkPlacement(payload, segments: ink.segments),
              let path = (try? PKDrawing(data: payload.data))?.strokes.first,
              let mask = path.mask else { return ink.bounds }
        var transform = path.transform.concatenating(CGAffineTransform(a: placement.a,
            b: placement.b, c: placement.c, d: placement.d, tx: placement.tx, ty: placement.ty))
        guard let visible = mask.cgPath.copy(using: &transform) else { return ink.bounds }
        let b = ink.bounds
        let box = visible.boundingBoxOfPath.intersection(CGRect(x: b.x, y: b.y, width: b.width, height: b.height))
        return box.isEmpty || box.isInfinite ? b : rect(box)
    }

    static func hasVisibleCoverage(_ stroke: PKStroke, in bounds: CGRect) -> Bool {
        guard !bounds.isEmpty, !bounds.isInfinite, bounds.width > 0.05, bounds.height > 0.05 else { return false }
        let scale = min(2.0, 256.0 / max(bounds.width, bounds.height))
        guard scale.isFinite, scale > 0 else { return false }
        let image = PKDrawing(strokes: [stroke]).image(from: bounds, scale: scale)
        return image.cgImage.map(SnappedInkRenderer.hasCoverage) ?? false
    }

    static func clippedSegments(of original: InkStroke, centerline: CGPath, to docIsland: CGPath, width: Double) -> [CubicInkSegment] {
        let clipped = centerline.lineIntersection(docIsland, using: .winding)
        guard !clipped.isEmpty else { return [] }
        var runs: [[CGPoint]] = []
        var run: [CGPoint] = []
        func flush() {
            if run.count > 1 { runs.append(run) }
            run = []
        }
        clipped.flattened(threshold: 0.25).applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint:
                flush()
                run.append(e.points[0])
            case .addLineToPoint:
                if run.last != e.points[0] { run.append(e.points[0]) }
            case .closeSubpath:
                if let start = run.first, run.last != start { run.append(start) }
                flush()
            default: break
            }
        }
        flush()
        if runs.count > 1, let start = runs.first?.first, let end = runs.last?.last,
           hypot(start.x - end.x, start.y - end.y) < 0.01 {
            let tail = runs.removeLast()
            runs[0] = tail + Array(runs[0].dropFirst())
        }
        var segments: [CubicInkSegment] = []
        for pts in runs {
            for (a, b) in zip(pts, pts.dropFirst()) {
                let va = Vec2(Double(a.x), Double(a.y))
                let vb = Vec2(Double(b.x), Double(b.y))
                guard va != vb else { continue }
                segments.append(CubicInkSegment(p0: va, cp1: va, cp2: vb, p1: vb, width0: width, width1: width))
            }
        }
        return segments
    }

    /// Splits a native masked `PKStroke` into one independent `InkStroke` per
    /// disconnected region of `mask`. Each piece keeps the exact original
    /// `PKStroke` (`ink`, `path`, `transform`, `randomSeed`), preserving
    /// texture, graphite grain, pressure, taper, and opacity while restricting
    /// its editable `segments`, `bounds`, and `nativeInk` landmarks to that piece.
    static func splitMaskedStroke(
        _ original: InkStroke,
        stroke: PKStroke,
        transform: CGAffineTransform,
        mask: CGPath
    ) -> [InkStroke] {
        let islands = mask.componentsSeparated(using: .winding)
        guard !islands.isEmpty else { return [] }
        let centerline = inkPath(original)
        let width = max(0.05, original.baseWidth)
        let hasMultiple = islands.count > 1
        var results: [InkStroke] = []
        for island in islands {
            guard !island.isEmpty else { continue }
            let pieceStroke = PKStroke(
                ink: stroke.ink,
                path: stroke.path,
                transform: transform,
                mask: UIBezierPath(cgPath: island),
                randomSeed: stroke.randomSeed
            )
            let rBounds = pieceStroke.renderBounds
            guard !rBounds.isEmpty, !rBounds.isInfinite, rBounds.width > 0.05, rBounds.height > 0.05 else {
                continue
            }
            var docTransform = transform
            let docIsland = island.copy(using: &docTransform)
            let pieceSegments: [CubicInkSegment]
            if let docIsland, hasMultiple || original.segments.isEmpty ||
                !centerline.lineSubtracting(docIsland, using: .winding).isEmpty {
                let clipped = clippedSegments(of: original, centerline: centerline, to: docIsland, width: width)
                if clipped.isEmpty {
                    guard hasVisibleCoverage(pieceStroke, in: rBounds) else { continue }
                    let edge = rBounds.intersection(docIsland.boundingBoxOfPath)
                    guard !edge.isEmpty else { continue }
                    let a = Vec2(Double(edge.minX), Double(edge.midY))
                    let b = Vec2(Double(edge.maxX), Double(edge.midY))
                    let end = a == b ? Vec2(a.x + 0.1, a.y) : b
                    pieceSegments = [CubicInkSegment(p0: a, cp1: a, cp2: end, p1: end, width0: width, width1: width)]
                } else {
                    pieceSegments = clipped
                }
            } else {
                // A shallow edge nibble left the entire centerline intact.
                pieceSegments = original.segments
            }
            let data = PKDrawing(strokes: [pieceStroke]).dataRepresentation()
            guard let payload = NativeInkPayload(
                data: data,
                width: original.nativeInk?.width ?? original.baseWidth,
                segments: pieceSegments
            ) else { continue }
            var piece = original
            piece.id = UUID()
            piece.segments = pieceSegments
            piece.recomputeBounds()
            piece.nativeInk = payload
            piece.nativeInk?.guidedPencil = original.nativeInk?.guidedPencil
            results.append(piece)
        }
        return results
    }

    // Keep each connected filled island in one ordinary InkStroke. A break
    // between its subpaths denotes a hole, never a diagonal across the fill.
    static func filledFragments(_ shape: ShapeObject, fill: ColorRGBA) -> [InkStroke]? {
        let hasEdge = shape.strokeWidth > 0 && shape.strokeColor.a > 0
        let width = hasEdge ? shape.strokeWidth : 0.05
        let template = InkStroke(tool: shape.toolKind, dashPattern: shape.dashPattern,
            color: hasEdge ? shape.strokeColor : fill, fillColor: fill, baseWidth: width,
            pageIndex: shape.pageIndex, parentStickerID: shape.parentStickerID,
            segments: [], authoredPaperDark: shape.authoredPaperDark)
        return cutFill(outline(shape), template: template, masks: shape.erasedPaths)
    }

    static func cutFill(_ path: CGPath, template: InkStroke, masks: [ErasedMaskPath]) -> [InkStroke]? {
        let width = template.baseWidth
        var area = path.normalized(using: .evenOdd)
        guard !area.isEmpty else { return nil }
        var touched = false
        for mask in masks {
            let sweep = band(mask.points, radius: mask.radius + width/2)
            guard !area.intersection(sweep, using: .winding).isEmpty else { continue }
            area = area.subtracting(sweep, using: .winding)
            touched = true
        }
        guard touched else { return nil }
        if area.isEmpty { return [] }
        var pieces: [InkStroke] = []
        for part in area.componentsSeparated(using: .winding) {
            var segments: [CubicInkSegment] = []
            var first = Vec2.zero, last = Vec2.zero
            func append(_ p: Vec2) {
                guard last != p else { return }
                segments.append(CubicInkSegment(p0: last, cp1: last, cp2: p, p1: p,
                                                width0: width, width1: width))
                last = p
            }
            part.flattened(threshold: 0.1).applyWithBlock { item in
                let entry = item.pointee
                switch entry.type {
                case .moveToPoint:
                    let p = entry.points[0]
                    first = Vec2(p.x, p.y)
                    last = first
                case .addLineToPoint:
                    let p = entry.points[0]
                    append(Vec2(p.x, p.y))
                case .closeSubpath: append(first)
                default: break
                }
            }
            var ink = template
            ink.id = UUID()
            ink.nativeInk = nil
            ink.segments = segments
            ink.recomputeBounds()
            guard ink.isRenderableInk else { return nil }
            pieces.append(ink)
        }
        return pieces.isEmpty ? nil : pieces
    }

    // Keep the complete PencilKit spline, brush samples and texture seed.
    // The editable segments and bounds describe only the selected island.
    // A shaft and its wings can be different PencilKit paths. A cut through
    // one must never force a resampling of all the others.
    private static func nativeIslands(_ shape: ShapeObject) -> [InkStroke]? {
        guard shape.dashPattern == .solid else { return nil }
        let sample: ShapeObject.SnappedInk
        if let measured = shape.snappedInk {
            sample = measured
        } else {
            // Toolbar shapes have a constant-width outline and no measured nib.
            var uniform = ShapeObject.SnappedInk()
            uniform.literalNib = true
            sample = uniform
        }
        let r = shape.rect
        let local = shape.isConnectorLike ? Path(outline(shape)) :
            PaperCanvasUnderlayView.shapePath(for: shape, in: CGRect(x: 0, y: 0, width: r.width, height: r.height))
        let box = local.boundingRect
        let normalized = local.applying(CGAffineTransform(translationX: -box.minX, y: -box.minY))
        let template = InkStroke(tool: shape.toolKind, color: shape.toolKind == .pencil ? shape.strokeColor : .black,
                                 baseWidth: shape.strokeWidth, segments: [])
        let sources = SnappedInkRenderer.outlineStrokes(normalized, template: template, sample: sample)
        guard !sources.isEmpty else { return nil }
        let toCanvas = shape.isConnectorLike ? CGAffineTransform.identity :
            CGAffineTransform(translationX: r.midX, y: r.midY)
                .rotated(by: shape.rotation).translatedBy(x: -r.width/2, y: -r.height/2)
        let placement = toCanvas.translatedBy(x: box.minX, y: box.minY)
        var result: [InkStroke] = []
        let cuts = shape.erasedPaths.filter { !$0.points.isEmpty && $0.radius > 0 }
            .map { band($0.points, radius: $0.radius) }
        for source in sources {
            let transform = source.transform.concatenating(placement)
            guard abs(transform.a * transform.d - transform.b * transform.c) > 0 else { return nil }
            var inverse = transform.inverted()
            let points = source.path.map { $0.location.applying(transform) }
            guard points.count > 1 else { return nil }
            let centerline = CGMutablePath()
            centerline.addLines(between: points)
            let nib = source.path.reduce(CGFloat.zero) { max($0, $1.size.width, $1.size.height) }
            let reachPad: CGFloat = shape.toolKind == .pencil ? 3.5 : 1.5
            let reach = max(CGFloat(shape.strokeWidth), nib * max(hypot(transform.a, transform.b), hypot(transform.c, transform.d))) * 0.55 + reachPad
            guard reach.isFinite, reach > 0 else { return nil }
            var coverage = centerline.copy(strokingWithWidth: reach * 2, lineCap: .round,
                                            lineJoin: .round, miterLimit: 1)
            for cut in cuts { coverage = coverage.subtracting(cut, using: .winding) }
            guard var mask = coverage.copy(using: &inverse) else { return nil }
            if let prior = source.mask { mask = mask.intersection(prior.cgPath, using: .winding) }
            if mask.isEmpty { continue }
            var original = InkStroke(tool: shape.toolKind, color: shape.strokeColor, baseWidth: shape.strokeWidth,
                pageIndex: shape.pageIndex, parentStickerID: shape.parentStickerID,
                segments: [], authoredPaperDark: shape.authoredPaperDark)
            original.segments = clippedSegments(of: original, centerline: centerline, to: coverage, width: shape.strokeWidth)
            original.recomputeBounds()
            let pieces = splitMaskedStroke(original, stroke: source, transform: transform, mask: mask)
            for var piece in pieces {
                if shape.toolKind == .pencil { piece.nativeInk?.guidedPencil = true }
                result.append(piece)
            }
        }
        return result
    }

    // Clip open centrelines, including every earlier mask. A path's arbitrary
    // start point must not split an otherwise continuous arc in two.
    static func fragments(_ shape: ShapeObject) -> [InkStroke]? {
        if let fill = shape.fillColor, fill.a > 0, !shape.isConnectorLike, shape.isOpenOutline != true {
            return filledFragments(shape, fill: fill)
        }
        guard !shape.erasedPaths.isEmpty, shape.strokeWidth > 0 else { return nil }
        let width = shape.snappedInk == nil ? shape.arrowOutlineWidth : shape.strokeWidth
        var path = outline(shape)
        guard !path.isEmpty else { return nil }
        let painted = path.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 1)
        let cuts = shape.erasedPaths.filter { !$0.points.isEmpty && $0.radius > 0 }
        guard cuts.contains(where: { !painted.intersection(band($0.points, radius: $0.radius), using: .winding).isEmpty })
        else { return nil }
        if let originals = nativeIslands(shape) { return originals }
        // Geometry-only fallback needs room for round caps. The native
        // path above always uses the literal sweep, without this expansion.
        for mask in cuts {
            path = path.lineSubtracting(band(mask.points, radius: mask.radius + width/2), using: .winding)
        }
        guard !path.isEmpty else { return [] }
        var runs: [[CGPoint]] = []
        var run: [CGPoint] = []
        func flush() {
            if run.count > 1 { runs.append(run) }
            run = []
        }
        path.flattened(threshold: 0.1).applyWithBlock { element in
            let e = element.pointee
            switch e.type {
            case .moveToPoint: flush(); run.append(e.points[0])
            case .addLineToPoint:
                if run.last != e.points[0] { run.append(e.points[0]) }
            case .closeSubpath:
                if let start = run.first, run.last != start { run.append(start) }
                flush()
            default: break
            }
        }
        flush()
        if !shape.isConnectorLike, runs.count > 1, let start = runs.first?.first,
           let end = runs.last?.last, hypot(start.x-end.x, start.y-end.y) < 0.0001 {
            let tail = runs.removeLast()
            runs[0] = tail + Array(runs[0].dropFirst())
        }
        var result: [InkStroke] = []
        for points in runs {
            let vertices = points.map { Vec2(Double($0.x), Double($0.y)) }
            let segments = zip(vertices, vertices.dropFirst()).map { a, b in
                CubicInkSegment(p0: a, cp1: a, cp2: b, p1: b, width0: width, width1: width)
            }
            var ink = InkStroke(tool: shape.toolKind, dashPattern: shape.dashPattern,
                color: shape.strokeColor, baseWidth: width, pageIndex: shape.pageIndex,
                parentStickerID: shape.parentStickerID, segments: segments, authoredPaperDark: shape.authoredPaperDark)
            ink.recomputeBounds()
            guard ink.isRenderableInk else { continue }
            if shape.dashPattern == .solid {
                // As in SnappedInkRenderer, give PencilKit intermediate controls
                // on long straights so a rectangle corner cannot bow into an arc.
                var controls = [points[0]]
                for (a, b) in zip(points, points.dropFirst()) {
                    let count = Int(min(512, max(2, ceil(hypot(b.x-a.x, b.y-a.y)/2))))
                    for step in 1...count {
                        let t = CGFloat(step) / CGFloat(count)
                        controls.append(CGPoint(x: a.x + t*(b.x-a.x), y: a.y + t*(b.y-a.y)))
                    }
                }
                if let sample = shape.snappedInk,
                   let native = PencilKitStrokeBridge.referenceStroke(controls, template: ink, sample: sample, date: Date()),
                   let converted = PencilKitStrokeBridge.convert(native, viewport: CanvasViewportTransform(), template: ink) {
                    ink = converted
                } else {
                    ink = PencilKitStrokeBridge.archiveGuidedStroke(ink, nib: nil)
                }
            }
            result.append(ink)
        }
        return result.isEmpty ? nil : result
    }
}
