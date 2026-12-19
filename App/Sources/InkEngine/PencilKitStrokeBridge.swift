import UIKit
import PencilKit
import DocumentModel
import InkEngineMath

/// No PencilKit types cross the document or package boundary.
enum PencilKitStrokeBridge {
    static func inkType(_ kind: InkToolKind) -> PKInkingTool.InkType {
        switch kind {
        case .pen: return .monoline
        case .applePen: return .pen
        case .fountain, .calligraphy: return .fountainPen
        case .pencil: return .pencil
        case .highlighter: return .marker
        }
    }

    static func color(_ c: ColorRGBA) -> UIColor {
        UIColor(red: CGFloat(c.r), green: CGFloat(c.g), blue: CGFloat(c.b), alpha: CGFloat(c.a))
    }

    // PKInkingTool controls the live stroke. Refine a fresh path once,
    // before the native archive and editable geometry are generated together.
    static func adjusted(_ stroke: PKStroke, settings: NativeInkAdjustment,
                         pencilForces: [(time: TimeInterval, force: Double)]) -> PKStroke? {
        guard settings.enabled, !stroke.path.isEmpty else { return nil }
        let points = Array(stroke.path)
        let locations = points.map { Vec2(Double($0.location.x), Double($0.location.y)) }
        let smoothed = settings.stabilized(locations)
        let hasPressure = settings.pressure > 0 && pencilForces.contains { $0.force > 0 }
        let firstTime = pencilForces.first?.time ?? 0
        var cursor = 0
        var changed = false
        var result: [PKStrokePoint] = []
        result.reserveCapacity(points.count)
        for (i, point) in points.enumerated() {
            var multiplier: CGFloat = 1
            if hasPressure {
                // Match the coalesced Pencil samples by time, including on
                // brushes whose stored point force is constant.
                let time = firstTime + point.timeOffset
                while cursor + 1 < pencilForces.count && pencilForces[cursor + 1].time <= time {
                    cursor += 1
                }
                let a = pencilForces[cursor]
                let b = pencilForces[min(cursor + 1, pencilForces.count - 1)]
                let fraction = min(1, max(0, (time - a.time) / max(0.000001, b.time - a.time)))
                let force = a.force + (b.force - a.force) * fraction
                multiplier = CGFloat(settings.widthMultiplier(force: force))
            }
            let position = CGPoint(x: CGFloat(smoothed[i].x), y: CGFloat(smoothed[i].y))
            if position == point.location && multiplier == 1 {
                result.append(point)
                continue
            }
            changed = true
            let size = CGSize(width: point.size.width * multiplier, height: point.size.height * multiplier)
            result.append(PKStrokePoint(location: position, timeOffset: point.timeOffset, size: size,
                opacity: point.opacity, force: point.force, azimuth: point.azimuth, altitude: point.altitude,
                secondaryScale: point.secondaryScale))
        }
        guard changed else { return nil }
        let path = PKStrokePath(controlPoints: result, creationDate: stroke.path.creationDate)
        return PKStroke(ink: stroke.ink, path: path, transform: stroke.transform,
                        mask: stroke.mask, randomSeed: stroke.randomSeed)
    }

    /// Evaluate the B-spline itself. Running this through LiveInkStrokeBuilder
    /// would filter and taper an already finished line a second time.
    static func convert(_ stroke: PKStroke, viewport: CanvasViewportTransform,
                        template: InkStroke, clip: RectD? = nil,
                        range: ClosedRange<CGFloat>? = nil, variableWidth: Bool = false) -> InkStroke? {
        let path = stroke.path
        guard !path.isEmpty, viewport.zoom > 0 else { return nil }
        let interval = range ?? (CGFloat.zero...CGFloat(path.count - 1))
        var segments: [CubicInkSegment] = []
        var clipped = false
        let scale = hypot(stroke.transform.a, stroke.transform.b) / viewport.zoom
        let uniform = (template.tool == .pen || template.tool == .highlighter) && !variableWidth &&
            !template.segments.contains { $0.width0 != template.baseWidth || $0.width1 != template.baseWidth }
        func sample(_ t: CGFloat) -> (position: Vec2, width: Double, point: PKStrokePoint) {
            let point = path.interpolatedPoint(at: t)
            var p = viewport.viewToCanvas(point.location.applying(stroke.transform))
            if let clip {
                if !clip.contains(p) { clipped = true }
                p.x = min(clip.maxX, max(clip.minX, p.x))
                p.y = min(clip.maxY, max(clip.minY, p.y))
            }
            let width = uniform ? template.baseWidth : max(0.05, Double(point.size.width * scale))
            return (p, width, point)
        }
        var t = interval.lowerBound
        var a = sample(t)
        repeat {
            let end = min(interval.upperBound, floor(t) + 1)
            let b = sample(end)
            let dt = end - t
            // Fit one cubic to each span, including fractional eraser boundaries.
            let u = sample(t + dt / 3).position
            let v = sample(t + dt * 2 / 3).position
            let (c1, c2) = CubicSpanFit.controls(start: a.position, firstThird: u, secondThird: v,
                                                 end: b.position, clip: clip)
            segments.append(CubicInkSegment(
                p0: a.position, cp1: c1, cp2: c2, p1: b.position,
                width0: a.width, width1: b.width,
                force0: Double(a.point.force), force1: Double(b.point.force),
                altitude0: Double(a.point.altitude), altitude1: Double(b.point.altitude),
                azimuth0: Double(a.point.azimuth), azimuth1: Double(b.point.azimuth)))
            t = end
            a = b
        } while t < interval.upperBound
        var result = template
        result.id = UUID()
        result.segments = segments
        result.recomputeBounds()
        guard result.isRenderableInk else { return nil }
        result.nativeInk = nil
        // Keep the actual PencilKit path, texture seed, opacity and mask. The
        // archive is independent of the viewport in which the user drew it.
        var saved = stroke
        if clipped || (range != nil && stroke.maskedPathRanges.count > 1) {
            // Do not resurrect out-of-page ink or adjoining masked fragments.
            saved = reconstructedPath(result, creationDate: path.creationDate)
        } else {
            saved.transform = stroke.transform.concatenating(viewport.inkTransform.inverted())
        }
        let data = PKDrawing(strokes: [saved]).dataRepresentation()
        result.nativeInk = NativeInkPayload(data: data, width: result.baseWidth, segments: segments)
        return result
    }

    /// Only reconstruct when page clipping or separating masked islands
    /// makes it unsafe to archive the entire original path.
    private static func reconstructedPath(_ stroke: InkStroke, creationDate: Date) -> PKStroke {
        let viewport = CanvasViewportTransform()
        var points: [PKStrokePoint] = []
        func add(_ p: Vec2, _ width: Double, _ force: Double, _ altitude: Double, _ azimuth: Double) {
            let size = max(0.1, CGFloat(width) * viewport.zoom)
            let time = Double(points.count) / 120
            points.append(PKStrokePoint(location: viewport.canvasToView(p), timeOffset: time,
                                        size: CGSize(width: size, height: size), opacity: 1,
                                        force: CGFloat(force), azimuth: CGFloat(azimuth), altitude: CGFloat(altitude)))
        }
        for s in stroke.segments {
            if points.isEmpty { add(s.p0, s.width0, s.force0, s.altitude0, s.azimuth0) }
            let length = s.p0.distance(to: s.cp1) + s.cp1.distance(to: s.cp2) + s.cp2.distance(to: s.p1)
            let steps = Int(min(64, max(1, ceil(length * Double(viewport.zoom) / 3))))
            for i in 1...steps {
                let t = Double(i) / Double(steps)
                func blend(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
                add(StrokeTessellator.evalCubic(s.p0, s.cp1, s.cp2, s.p1, t: t),
                    blend(s.width0, s.width1), blend(s.force0, s.force1),
                    blend(s.altitude0, s.altitude1), blend(s.azimuth0, s.azimuth1))
            }
        }
        let ink = PKInk(inkType(stroke.tool), color: color(stroke.color))
        return PKStroke(ink: ink, path: PKStrokePath(controlPoints: points, creationDate: creationDate))
    }
}

extension CanvasViewportTransform {
    var inkTransform: CGAffineTransform {
        CGAffineTransform(a: zoom, b: 0, c: 0, d: zoom, tx: offset.x, ty: offset.y)
    }
}
