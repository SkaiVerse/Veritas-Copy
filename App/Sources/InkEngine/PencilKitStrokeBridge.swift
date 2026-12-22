import UIKit
import PencilKit
import DocumentModel
import InkEngineMath

/// No PencilKit types cross the document or package boundary.
enum PencilKitStrokeBridge {
    static func geometryWidth(_ template: InkStroke, zoom: CGFloat) -> CGFloat {
        let limits = inkType(template.tool).validWidthRange
        return min(limits.upperBound, max(limits.lowerBound, CGFloat(template.baseWidth) * zoom))
    }

    static func generatedGeometry(_ points: [CGPoint], template: InkStroke, zoom: CGFloat) -> PKStroke? {
        let width = geometryWidth(template, zoom: zoom)
        let data = points.withUnsafeBufferPointer { buffer -> Data? in
            guard let base = buffer.baseAddress else { return nil }
            return VeritasGenerateGeometryInk(template.tool.rawValue, color(template.color), width, base, buffer.count)
        }
        guard let data, let drawing = try? PKDrawing(data: data), drawing.strokes.count == 1,
              let stroke = drawing.strokes.first, !stroke.path.isEmpty,
              stroke.ink.inkType == inkType(template.tool) else { return nil }
        return stroke
    }

    // A fixed straight path gives both geometry tools a native brush sample
    // without importing the user's gesture force, speed, or tilt.
    static func geometryReference(template: InkStroke, zoom: CGFloat) -> ShapeObject.SnappedInk {
        var style = ShapeObject.SnappedInk()
        style.seed = UInt32.random(in: .min ... .max)
        guard zoom.isFinite, zoom > 0, template.baseWidth.isFinite, template.baseWidth > 0 else { return style }
        style.referenceZoom = Double(zoom)
        defer {
            let count = style.profile?.count ?? 0
            AppLogManager.shared.log(.info, category: "CANVAS",
                "Geometry reference tool=\(template.tool.rawValue) width=\(template.baseWidth) zoom=\(zoom) samples=\(count)")
        }
        guard let source = generatedGeometry(referencePoints, template: template, zoom: zoom),
              source.path.count > 1 else { return style }
        let path = source.path
        let distance = StrokeDistanceMap(path.map {
            Vec2(Double($0.location.x), Double($0.location.y))
        })
        let scale = hypot(source.transform.a, source.transform.b) / zoom / CGFloat(template.baseWidth)
        guard scale.isFinite, scale > 0 else { return style }
        var profile: [ShapeObject.SnappedInk.Nib] = []
        for index in 0..<path.count {
            let fraction = Double(index) / Double(path.count - 1)
            let p = path.interpolatedPoint(at: CGFloat(distance.index(at: fraction)))
            guard p.size.width > 0, p.size.height > 0, p.opacity > 0,
                  [p.size.width, p.size.height, p.opacity, p.force, p.altitude, p.azimuth,
                   p.secondaryScale].allSatisfy({ $0.isFinite }) else { continue }
            profile.append(.init(width: Double(p.size.width * scale), height: Double(p.size.height * scale),
                                 opacity: Double(p.opacity), force: Double(p.force),
                                 altitude: Double(p.altitude), azimuth: Double(p.azimuth),
                                 secondaryScale: Double(p.secondaryScale)))
        }
        guard let first = profile.first else { return style }
        if profile.count == 1 { profile.append(first) }
        style.profile = profile
        style.seed = source.randomSeed
        return style
    }

    private static let referencePoints = [0, 2, 4, 6, 8, 10].map { CGPoint(x: CGFloat($0), y: 0) }

    // Guide preview and fallback for systems without the reference generator.
    static func outline(_ points: [CGPoint], template: InkStroke, seed: UInt32? = nil) -> PKStroke? {
        func stable(_ stroke: PKStroke) -> PKStroke {
            guard let seed else { return stroke }
            return PKStroke(ink: stroke.ink, path: stroke.path, transform: stroke.transform,
                            mask: stroke.mask, randomSeed: seed)
        }
        guard let first = points.first, points.contains(where: { $0 != first }) else { return nil }
        if let native = generatedGeometry(points, template: template, zoom: 1),
           let start = native.path.first, !native.renderBounds.isEmpty, !native.renderBounds.isInfinite,
           native.path.contains(where: { $0.location != start.location }),
           native.path.contains(where: { $0.opacity > 0 && $0.size.width > 0 && $0.size.height > 0 }) {
            return stable(native)
        }
        // Unsupported generator or empty path. Keep the fallback inside PencilKit.
        let nib = GuideNib(template: template, zoom: 1)
        let controls = points.enumerated().map { index, point in
            PKStrokePoint(location: point, timeOffset: Double(index) / 120, size: nib.size,
                          opacity: nib.opacity, force: nib.sample?.force ?? 1,
                          azimuth: nib.sample?.azimuth ?? 0, altitude: nib.sample?.altitude ?? .pi / 2,
                          secondaryScale: nib.secondary)
        }
        return stable(PKStroke(ink: PKInk(inkType(template.tool), color: color(template.color)),
                               path: PKStrokePath(controlPoints: controls, creationDate: Date())))
    }

    // Sample the published PencilKit stroke by distance, so a long stationary
    // hold does not stretch the final pressure reading over the whole shape.
    static func heldInkStyle(_ stroke: PKStroke, width: Double, zoom: CGFloat,
                                detected: PKDrawing? = nil) -> ShapeObject.SnappedInk? {
        let path = stroke.path
        let type = stroke.ink.inkType
        guard type == .pencil || type == .monoline || type == .fountainPen || type == .pen,
              path.count > 1, width.isFinite, width > 0,
              zoom.isFinite, zoom > 0 else { return nil }
        let scale = Double(hypot(stroke.transform.a, stroke.transform.b) / zoom) / width
        guard scale.isFinite, scale > 0 else { return nil }
        let distances = StrokeDistanceMap(path.map { Vec2(Double($0.location.x), Double($0.location.y)) })
        let count = min(path.count, 512)
        var samples: [ShapeObject.SnappedInk.Nib] = []
        samples.reserveCapacity(count)
        for i in 0..<count {
            let fraction = Double(i) / Double(count - 1)
            let p = path.interpolatedPoint(at: CGFloat(distances.index(at: fraction)))
            guard [p.size.width, p.size.height, p.opacity, p.force, p.altitude, p.azimuth,
                   p.secondaryScale].allSatisfy({ $0.isFinite }) else { return nil }
            samples.append(.init(width: Double(p.size.width) * scale, height: Double(p.size.height) * scale,
                                 opacity: Double(p.opacity), force: Double(p.force),
                                 altitude: Double(p.altitude), azimuth: Double(p.azimuth),
                                 secondaryScale: Double(p.secondaryScale)))
        }
        guard samples.contains(where: { $0.width > 0 && $0.height > 0 && $0.opacity > 0 }) else { return nil }
        var style = ShapeObject.SnappedInk()
        style.profile = samples
        style.seed = stroke.randomSeed
        style.referenceZoom = Double(zoom)
        style.literalNib = true
        if stroke.ink.inkType == .pencil {
            style.pencilTemplates = (detected ?? PKDrawing(strokes: [stroke])).dataRepresentation()
            style.templateWidth = width
        }
        return style
    }

    // Build 973, 0x94abc and 0x9a98c. Copy the template and replace its
    // path. Interpolate the native channels at normalized point indices.
    private static func replacingPath(_ points: [CGPoint], source: PKStroke, component: Int,
                                      template: InkStroke, sample: ShapeObject.SnappedInk) -> PKStroke? {
        guard let originalWidth = sample.templateWidth, originalWidth > 0,
              let zoom = sample.referenceZoom, zoom > 0, zoom.isFinite,
              source.path.count > 1, source.ink.inkType == .pencil else { return nil }
        let path = source.path
        let last = path.count - 1
        let duration = path[last].timeOffset - path[0].timeOffset
        let total = duration > 0 ? duration : Double(points.count - 1) / 120
        let transform = source.transform.concatenating(CGAffineTransform(scaleX: 1 / zoom, y: 1 / zoom))
        guard abs(transform.a * transform.d - transform.b * transform.c) > 0 else { return nil }
        let inverse = transform.inverted()
        let ratio = CGFloat(template.baseWidth / originalWidth)
        var copy = source
        // Keep the original seed, transform and ink. Only take the path
        // from the bridge, including the additional native texture channels.
        if let archive = sample.pencilTemplates,
           let data = points.map({ $0.applying(inverse) }).withUnsafeBufferPointer({ buffer -> Data? in
               guard let start = buffer.baseAddress else { return nil }
               return VeritasTexturePath(archive, component, start, buffer.count, ratio, CGFloat(sample.azimuth), total)
           }), let carrier = try? PKDrawing(data: data), let result = carrier.strokes.first,
           result.path.count == points.count {
            copy.path = result.path
        } else {
            let controls = points.indices.map { i -> PKStrokePoint in
                let fraction = Double(i) / Double(points.count - 1)
                let p = path.interpolatedPoint(at: CGFloat(fraction * Double(last)))
                let size = CGSize(width: p.size.width * ratio, height: p.size.height * ratio)
                return PKStrokePoint(location: points[i].applying(inverse), timeOffset: fraction * total,
                                     size: size, opacity: p.opacity, force: p.force,
                                     azimuth: p.azimuth + CGFloat(sample.azimuth), altitude: p.altitude,
                                     secondaryScale: p.secondaryScale)
            }
            copy.path = PKStrokePath(controlPoints: controls, creationDate: path.creationDate)
        }
        copy.transform = transform
        let resolved = color(template.color)
        if !source.ink.color.isEqual(resolved) { copy.ink = PKInk(.pencil, color: resolved) }
        return copy
    }

    /// Recreate the reference at its original sampling scale. The inverse
    /// transform returns the path and its Pencil texture to document units.
    static func referenceStroke(_ points: [CGPoint], template: InkStroke,
                                sample: ShapeObject.SnappedInk, date: Date, component: Int = 0) -> PKStroke? {
        guard points.count > 1 else { return nil }
        if template.tool == .pencil, let data = sample.pencilTemplates,
           let native = try? PKDrawing(data: data), !native.strokes.isEmpty,
           let copy = replacingPath(points, source: native.strokes[min(component, native.strokes.count - 1)],
                                    component: min(component, native.strokes.count - 1),
                                    template: template, sample: sample) {
            return copy
        }
        if sample.literalNib == true && sample.profile == nil {
            // Generate in document space. Preserve native opacity, texture and
            // nib proportions without applying a second width or zoom curve.
            let width = CGFloat(template.baseWidth)
            guard width.isFinite, width > 0 else { return nil }
            let source = generatedGeometry(points, template: template, zoom: 1)
            let controls = points.enumerated().map { index, point -> PKStrokePoint in
                let fraction = CGFloat(index) / CGFloat(points.count - 1)
                let nib = source.map { $0.path.interpolatedPoint(at: fraction * CGFloat($0.path.count - 1)) }
                let ratio: CGFloat
                if let nib, nib.size.width > 0, nib.size.height > 0 {
                    ratio = nib.size.height / nib.size.width
                } else {
                    ratio = 1
                }
                return PKStrokePoint(location: point, timeOffset: Double(index) / 120,
                    size: CGSize(width: width, height: width * ratio),
                    opacity: nib?.opacity ?? 1, force: nib?.force ?? CGFloat(sample.force),
                    azimuth: CGFloat(sample.azimuth), altitude: CGFloat(sample.altitude),
                    secondaryScale: nib?.secondaryScale ?? 1)
            }
            let ink = source?.ink ?? PKInk(inkType(template.tool), color: color(template.color))
            return PKStroke(ink: ink, path: PKStrokePath(controlPoints: controls, creationDate: date),
                            transform: .identity, mask: nil, randomSeed: sample.seed ?? 0)
        }
        let zoom = CGFloat(sample.referenceZoom ?? 1)
        guard zoom.isFinite, zoom > 0 else { return nil }
        let toView = CGAffineTransform(scaleX: zoom, y: zoom)
        let width = CGFloat(template.baseWidth) * zoom
        // A six-point profile cannot encode all of PencilKit's graphite
        // texture. Keep the complete generated pencil path when available.
        if template.tool == .pencil, sample.literalNib != true, sample.referenceZoom != nil,
           let original = generatedGeometry(points.map { $0.applying(toView) }, template: template, zoom: zoom),
           original.path.count > 1, !original.renderBounds.isEmpty, !original.renderBounds.isInfinite,
           original.path.contains(where: { $0.opacity > 0 && $0.size.width > 0 && $0.size.height > 0 }) {
            return PKStroke(ink: original.ink, path: original.path,
                            transform: original.transform.concatenating(toView.inverted()),
                            mask: original.mask, randomSeed: sample.seed ?? original.randomSeed)
        }
        guard sample.profile != nil else {
            // Some narrow tools return no visible points for the short probe.
            // Try the complete path at the same scale as the ruler.
            guard sample.referenceZoom != nil else {
                return outline(points, template: template, seed: sample.seed)
            }
            var scaled = template
            scaled.baseWidth = Double(width)
            guard var fallback = outline(points.map { $0.applying(toView) }, template: scaled,
                                         seed: sample.seed) else { return nil }
            fallback.transform = fallback.transform.concatenating(toView.inverted())
            return fallback
        }
        let ink = PKInk(inkType(template.tool), color: color(template.color))
        var distance = [CGFloat](repeating: 0, count: points.count)
        for i in 1..<points.count {
            distance[i] = distance[i-1] + hypot(points[i].x - points[i-1].x, points[i].y - points[i-1].y)
        }
        let total = max(0.001, distance.last ?? 0)
        let controls = points.indices.map { i -> PKStrokePoint in
            let time = Double(i) / 120
            guard let profile = sample.profile, profile.count > 1 else {
                return PKStrokePoint(location: points[i].applying(toView), timeOffset: time,
                    size: CGSize(width: width, height: width), opacity: 1, force: CGFloat(sample.force),
                    azimuth: CGFloat(sample.azimuth), altitude: CGFloat(sample.altitude))
            }
            let position = Double(distance[i] / total) * Double(profile.count - 1)
            let lower = min(profile.count - 2, Int(position))
            let a = profile[lower], b = profile[lower + 1]
            let fraction = position - Double(lower)
            func mix(_ x: Double, _ y: Double) -> CGFloat { CGFloat(x + (y - x) * fraction) }
            let turn = atan2(sin(b.azimuth - a.azimuth), cos(b.azimuth - a.azimuth))
            let size = CGSize(width: width * mix(a.width, b.width), height: width * mix(a.height, b.height))
            let offset = sample.literalNib == true ? sample.azimuth : 0
            return PKStrokePoint(location: points[i].applying(toView), timeOffset: time, size: size,
                opacity: mix(a.opacity, b.opacity), force: mix(a.force, b.force),
                azimuth: CGFloat(a.azimuth + turn * fraction + offset), altitude: mix(a.altitude, b.altitude),
                secondaryScale: mix(a.secondaryScale, b.secondaryScale))
        }
        let path = PKStrokePath(controlPoints: controls, creationDate: date)
        return PKStroke(ink: ink, path: path, transform: toView.inverted(), mask: nil,
                        randomSeed: sample.seed ?? 17)
    }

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

    /// Evaluate the B-spline itself. Running this through LiveInkStrokeBuilder
    /// would filter and taper an already finished line a second time.
    static func convert(_ stroke: PKStroke, viewport: CanvasViewportTransform,
                        template: InkStroke, clip: RectD? = nil,
                        range: ClosedRange<CGFloat>? = nil) -> InkStroke? {
        let path = stroke.path
        guard !path.isEmpty, viewport.zoom > 0 else { return nil }
        let interval = range ?? (CGFloat.zero...CGFloat(path.count - 1))
        var segments: [CubicInkSegment] = []
        var clipped = false
        let scale = hypot(stroke.transform.a, stroke.transform.b) / viewport.zoom
        func sample(_ t: CGFloat) -> (position: Vec2, width: Double, point: PKStrokePoint) {
            let point = path.interpolatedPoint(at: t)
            var p = viewport.viewToCanvas(point.location.applying(stroke.transform))
            if let clip {
                if !clip.contains(p) { clipped = true }
                p.x = min(clip.maxX, max(clip.minX, p.x))
                p.y = min(clip.maxY, max(clip.minY, p.y))
            }
            let width = max(0.05, Double(point.size.width * scale))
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
        result.nativeInk?.guidedPencil = template.nativeInk?.guidedPencil
        return result
    }

    struct GuideNib {
        let nominal: Double
        let zoom: CGFloat
        let size: CGSize
        let opacity: CGFloat
        let secondary: CGFloat
        let color: ColorRGBA
        let sample: PKStrokePoint?
        let seed: UInt32?

        init(template: InkStroke, zoom: CGFloat) {
            nominal = template.baseWidth
            color = template.color
            self.zoom = zoom
            // ProDrafts 973 compass probe. No handwriting or pressure samples.
            let stroke = PencilKitStrokeBridge.generatedGeometry(PencilKitStrokeBridge.referencePoints,
                                                                  template: template, zoom: zoom)
            let point = stroke.flatMap { native -> PKStrokePoint? in
                let path = native.path
                guard path.count >= 2 else { return nil }
                let p = path.interpolatedPoint(at: CGFloat(path.count) / 2)
                guard p.size.width > 0, p.size.height > 0, p.opacity > 0,
                      [p.size.width, p.size.height, p.opacity, p.force, p.altitude,
                       p.azimuth, p.secondaryScale].allSatisfy({ $0.isFinite }) else { return nil }
                return p
            }
            let fallback = PencilKitStrokeBridge.geometryWidth(template, zoom: zoom)
            size = CGSize(width: (point?.size.width ?? fallback) / zoom,
                          height: (point?.size.height ?? fallback) / zoom)
            opacity = point?.opacity ?? 1
            secondary = point?.secondaryScale ?? 1
            sample = point
            seed = point == nil ? nil : stroke?.randomSeed
        }
    }

    static func archiveGuidedStroke(_ fragment: InkStroke, nib: GuideNib?) -> InkStroke {
        var result = fragment
        let native = reconstructedPath(fragment, creationDate: Date(), nib: nib)
        result.nativeInk = NativeInkPayload(data: PKDrawing(strokes: [native]).dataRepresentation(),
                                            width: fragment.baseWidth, segments: fragment.segments)
        return result
    }

    static func reconstructedPath(_ stroke: InkStroke, creationDate: Date, nib: GuideNib? = nil) -> PKStroke {
        let viewport = CanvasViewportTransform()
        var points: [PKStrokePoint] = []
        func add(_ p: Vec2, _ width: Double, _ force: Double, _ altitude: Double, _ azimuth: Double) {
            let diameter = max(0.05, CGFloat(width) * viewport.zoom)
            let ratio = diameter / max(0.01, CGFloat(stroke.baseWidth))
            let size = nib.map { CGSize(width: $0.size.width * ratio, height: $0.size.height * ratio) }
                ?? CGSize(width: diameter, height: diameter)
            let time = Double(points.count) / 120
            points.append(PKStrokePoint(location: viewport.canvasToView(p), timeOffset: time,
                                        size: size, opacity: nib?.opacity ?? 1, force: CGFloat(force),
                                        azimuth: CGFloat(azimuth), altitude: CGFloat(altitude),
                                        secondaryScale: nib?.secondary ?? 1))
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
        // Keep the texture stable across preview frames and commit.
        let seed = stroke.id.uuid.0
        let bytes = stroke.id.uuid
        let randomSeed = UInt32(seed) | (UInt32(bytes.1) << 8) | (UInt32(bytes.2) << 16) | (UInt32(bytes.3) << 24)
        return PKStroke(ink: ink, path: PKStrokePath(controlPoints: points, creationDate: creationDate),
                        transform: .identity, mask: nil, randomSeed: randomSeed)
    }
}

extension CanvasViewportTransform {
    var inkTransform: CGAffineTransform {
        CGAffineTransform(a: zoom, b: 0, c: 0, d: zoom, tx: offset.x, ty: offset.y)
    }
}
