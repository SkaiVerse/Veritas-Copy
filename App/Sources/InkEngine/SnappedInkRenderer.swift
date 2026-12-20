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
    private static func hasCoverage(_ image: CGImage) -> Bool {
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
        let target = max(2, ceil(zoom * layer.environment.displayScale))
        let scale = min(target, 4096 / max(bounds.width, bounds.height), (4_000_000 / pixels).squareRoot())
        guard scale.isFinite, scale > 0 else { return false }
        let destination = box.insetBy(dx: -margin * zoom, dy: -margin * zoom)
        // Include control points so a reshaped arrow with identical bounds
        // cannot reuse a previous outline.
        var hash = Hasher()
        hash.combine(shape.id)
        hash.combine(shape.toolKind)
        hash.combine(sample)
        hash.combine(width)
        hash.combine(scale)
        func local(_ p: CGPoint) -> CGPoint {
            CGPoint(x: (p.x - box.minX) / zoom, y: (p.y - box.minY) / zoom)
        }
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
        // Use PencilKit only for coverage. The canvas already resolved the
        // correct paper color. A second dark-mode conversion can invert it.
        func composite(_ image: UIImage, in context: inout GraphicsContext) {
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
        let template = InkStroke(tool: shape.toolKind, color: .black,
                                 baseWidth: shape.strokeWidth, segments: [])
        let ink = PKInk(PencilKitStrokeBridge.inkType(shape.toolKind), color: .black)
        var strokes: [PKStroke] = []
        var points: [CGPoint] = []
        var cursor = CGPoint.zero, start = CGPoint.zero
        func append(_ p: CGPoint) {
            points.append(p)
            cursor = p
        }
        func finish() {
            guard points.count > 1 else { points.removeAll(); return }
            if sample.profile == nil {
                defer { points.removeAll(keepingCapacity: true) }
                guard let native = PencilKitStrokeBridge.outline(points, template: template,
                                                                  seed: sample.seed) else { return }
                strokes.append(native)
                return
            }
            // Previously saved shapes retain their original stored profiles.
            var distance = [CGFloat](repeating: 0, count: points.count)
            for i in 1..<points.count {
                distance[i] = distance[i-1] + hypot(points[i].x - points[i-1].x, points[i].y - points[i-1].y)
            }
            let total = max(0.001, distance.last ?? 0)
            let controls = points.indices.map { i -> PKStrokePoint in
                let time = Double(i) / 120
                guard let profile = sample.profile, profile.count > 1 else {
                    return PKStrokePoint(location: points[i], timeOffset: time,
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
                return PKStrokePoint(location: points[i], timeOffset: time, size: size,
                    opacity: mix(a.opacity, b.opacity), force: mix(a.force, b.force),
                    azimuth: CGFloat(a.azimuth + turn * fraction), altitude: mix(a.altitude, b.altitude),
                    secondaryScale: mix(a.secondaryScale, b.secondaryScale))
            }
            let curve = PKStrokePath(controlPoints: controls, creationDate: Date(timeIntervalSinceReferenceDate: 1))
            strokes.append(PKStroke(ink: ink, path: curve, transform: .identity, mask: nil, randomSeed: sample.seed ?? 17))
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
            case .move(let p): finish(); start = local(p); append(start)
            case .line(let p): segment(to: local(p))
            case .quadCurve(let p, let a): segment(to: local(p), c1: local(a))
            case .curve(let p, let a, let b): segment(to: local(p), c1: local(a), c2: local(b))
            case .closeSubpath: segment(to: start)
            }
        }
        finish()
        guard !strokes.isEmpty else { return false }
        let image = PKDrawing(strokes: strokes).image(from: bounds, scale: scale)
        guard let cg = image.cgImage, hasCoverage(cg) else { return false }
        images.setObject(image, forKey: key, cost: cg.bytesPerRow * cg.height)
        composite(image, in: &layer)
        return true
    }
}
