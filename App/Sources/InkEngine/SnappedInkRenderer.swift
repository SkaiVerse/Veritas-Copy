import SwiftUI
import UIKit
import PencilKit
import DocumentModel

/// Keep shape geometry, handles and masks editable. Only the outline is a
/// PencilKit image. Normalize translation and zoom before caching the texture.
enum SnappedInkRenderer {
    private static let images: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 24 * 1024 * 1024
        cache.countLimit = 48
        return cache
    }()

    // Check once on cache miss. A transparent image needs the editor's
    // fallback outline, never a second pass beneath a valid texture.
    static func hasCoverage(_ image: CGImage) -> Bool {
        let width = min(image.width, 256), height = min(image.height, 256)
        guard let context = CGContext(data: nil, width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue),
              let pixels = context.data?.assumingMemoryBound(to: UInt8.self) else { return true }
        context.interpolationQuality = .high
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
        for offset in stride(from: 3, to: width * height * 4, by: 4) {
            if pixels[offset] > 0 { return true }
        }
        return false
    }

    // One sampler for display and erasure. Always measure the brush profile
    // against the entire uncut, unrotated outline, including its closing seam.
    static func outlineStrokes(_ path: Path, template: InkStroke, sample: ShapeObject.SnappedInk) -> [PKStroke] {
        var strokes: [PKStroke] = []
        var points: [CGPoint] = []
        var cursor = CGPoint.zero, start = CGPoint.zero
        func append(_ p: CGPoint) {
            points.append(p)
            cursor = p
        }
        func finish() {
            guard points.count > 1 else { points.removeAll(); return }
            if let stroke = PencilKitStrokeBridge.referenceStroke(points, template: template,
                    sample: sample, date: Date(timeIntervalSinceReferenceDate: 1), component: strokes.count) {
                strokes.append(stroke)
            }
            points.removeAll(keepingCapacity: true)
        }
        func segment(to end: CGPoint, c1: CGPoint? = nil, c2: CGPoint? = nil) {
            let from = cursor
            let n = Int(min(512, max(2, ceil(hypot(end.x - from.x, end.y - from.y) / 2))))
            func blend(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint {
                CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            }
            for i in 1...n {
                let t = CGFloat(i) / CGFloat(n)
                if let a = c1, let b = c2 {
                    let mid = blend(a, b, t)
                    append(blend(blend(blend(from, a, t), mid, t), blend(mid, blend(b, end, t), t), t))
                } else if let a = c1 {
                    append(blend(blend(from, a, t), blend(a, end, t), t))
                } else {
                    append(blend(from, end, t))
                }
            }
        }
        path.forEach { element in
            switch element {
            case .move(let p): finish(); start = p; append(start)
            case .line(let p): segment(to: p)
            case .quadCurve(let p, let a): segment(to: p, c1: a)
            case .curve(let p, let a, let b): segment(to: p, c1: a, c2: b)
            case .closeSubpath: segment(to: start)
            }
        }
        finish()
        return strokes
    }

    // Page PDFs and annotation overlays use the editor's graphite profile.
    // Crop in document coordinates, with one pixel of source beyond tile
    // boundaries so filtering at a join can sample the neighboring pixels.
    static func paintReaderDrawing(_ drawing: PKDrawing, in cg: CGContext,
                                   clip: CGRect, scale: CGFloat) -> Bool {
        guard scale.isFinite, scale > 0 else { return false }
        let area = drawing.bounds.integral.intersection(clip)
        guard !area.isEmpty, !area.isInfinite else { return true }
        let side = 2048 / scale
        cg.saveGState()
        defer { cg.restoreGState() }
        cg.interpolationQuality = .high
        UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
            for y in stride(from: area.minY, to: area.maxY, by: side) {
                for x in stride(from: area.minX, to: area.maxX, by: side) {
                    autoreleasepool {
                        let tile = CGRect(x: x, y: y, width: side, height: side).intersection(area)
                        let crop = tile.insetBy(dx: -1 / scale, dy: -1 / scale)
                        cg.saveGState()
                        cg.clip(to: tile)
                        drawing.image(from: crop, scale: scale).draw(in: crop)
                        cg.restoreGState()
                    }
                }
            }
        }
        return true
    }

    static func paintReaderPencil(_ path: CGPath, shape: ShapeObject, color: ColorRGBA,
                                  in cg: CGContext) -> Bool {
        guard shape.toolKind == .pencil, shape.dashPattern == .solid else { return false }
        let sample = shape.snappedInk ?? ShapeObject.SnappedInk()
        let template = InkStroke(tool: .pencil, color: color, baseWidth: shape.strokeWidth, segments: [])
        let paths = outlineStrokes(Path(path), template: template, sample: sample)
        guard !paths.isEmpty else { return false }
        UIGraphicsPushContext(cg)
        defer { UIGraphicsPopContext() }
        return paintReaderDrawing(PKDrawing(strokes: paths), in: cg, clip: cg.boundingBoxOfClipPath,
                                  scale: max(2, hypot(cg.ctm.a, cg.ctm.b)))
    }

    static func draw(_ path: Path, shape: ShapeObject, color: ColorRGBA, zoom: CGFloat,
                     in layer: inout GraphicsContext) -> Bool {
        guard let sample = shape.snappedInk, shape.dashPattern == .solid, zoom > 0 else { return false }
        let box = path.boundingRect
        let width = CGFloat(shape.strokeWidth)
        let extent = max(box.width, box.height) / zoom
        guard extent > 0, extent.isFinite, width > 0 else { return false }
        let peak = sample.profile?.map { max($0.width, $0.height) }.max() ?? 1
        let margin = width * max(2, min(8, CGFloat(peak))) + 2
        let bounds = CGRect(x: 0, y: 0, width: box.width / zoom, height: box.height / zoom)
            .insetBy(dx: -margin, dy: -margin)
        let pixels = max(1, bounds.width * bounds.height)
        let graphite = shape.toolKind == .pencil
        let displayScale = max(1, layer.environment.displayScale)
        // Cache graphite at quarter-octave resolution steps during a pinch.
        // Only texture resolution is rounded. Placement uses the exact zoom.
        let textureZoom = graphite ? CGFloat(pow(2.0, ceil(log2(Double(zoom)) * 4) / 4)) : zoom
        let target = graphite ? textureZoom * displayScale : max(2, ceil(zoom * displayScale))
        let scale = min(target, 4096 / max(bounds.width, bounds.height), (4_000_000 / pixels).squareRoot())
        guard scale.isFinite, scale > 0 else { return false }
        let destination = box.insetBy(dx: -margin * zoom, dy: -margin * zoom)
        // Include control points so a reshaped arrow with identical bounds
        // cannot reuse a previous outline.
        var hash = Hasher()
        hash.combine(shape.id)
        hash.combine(shape.toolKind)
        if graphite {
            hash.combine(color)
            hash.combine(textureZoom)
            hash.combine(displayScale)
        }
        hash.combine(sample)
        hash.combine(width)
        hash.combine(scale)
        let normalized = path.applying(CGAffineTransform(a: 1 / zoom, b: 0, c: 0, d: 1 / zoom,
                                                          tx: -box.minX / zoom, ty: -box.minY / zoom))
        normalized.cgPath.applyWithBlock { element in
            let kind = element.pointee.type
            hash.combine(kind.rawValue)
            let count = kind == .addCurveToPoint ? 3 : kind == .addQuadCurveToPoint ? 2 : kind == .closeSubpath ? 0 : 1
            for i in 0..<count {
                let point = element.pointee.points[i]
                hash.combine((point.x * 100).rounded())
                hash.combine((point.y * 100).rounded())
            }
        }
        let key = String(hash.finalize()) as NSString
        // Graphite retains its rendered pixels. Other tools continue using
        // coverage tinted with the editor's resolved paper color.
        func composite(_ image: UIImage, in context: inout GraphicsContext) {
            if graphite {
                // Preserve PencilKit's actual color and alpha. Template shading
                // would replace every graphite particle with the same color.
                context.draw(Image(uiImage: image).renderingMode(.original).interpolation(.none),
                             in: destination)
                return
            }
            let paint = GraphicsContext.Shading.color(Color(rgba: color))
            // Composite the brush exactly once. A solid underlay fills in
            // pencil grain and adds a second round line through the nib.
            var texture = context.resolve(Image(uiImage: image).renderingMode(.template))
            texture.shading = paint
            context.draw(texture, in: destination)
        }
        if let cached = images.object(forKey: key) {
            composite(cached, in: &layer)
            return true
        }
        let template = InkStroke(tool: shape.toolKind, color: graphite ? color : .black,
                                 baseWidth: shape.strokeWidth, segments: [])
        let strokes = outlineStrokes(normalized, template: template, sample: sample)
        guard !strokes.isEmpty else { return false }
        let image: UIImage
        if graphite {
            let projection = CGAffineTransform(scaleX: textureZoom, y: textureZoom)
            let projected = strokes.map { original -> PKStroke in
                var stroke = original
                stroke.transform = original.transform.concatenating(projection)
                return stroke
            }
            let drawing = PKDrawing(strokes: projected)
            let crop = bounds.applying(projection)
            // Match the light-style writing canvas, including white ink on
            // dark paper. Use display pixels with the existing raster budget.
            var rendered: UIImage?
            UITraitCollection(userInterfaceStyle: .light).performAsCurrent {
                rendered = drawing.image(from: crop, scale: scale / textureZoom)
            }
            guard let rendered else { return false }
            image = rendered
        } else {
            image = PKDrawing(strokes: strokes).image(from: bounds, scale: scale)
        }
        guard let cg = image.cgImage, hasCoverage(cg) else { return false }
        images.setObject(image, forKey: key, cost: cg.bytesPerRow * cg.height)
        composite(image, in: &layer)
        return true
    }
}
