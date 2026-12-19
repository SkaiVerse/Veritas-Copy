import Foundation
import DocumentModel

/// Recover the lasso's affine edit from the same segment landmarks that
/// accompanied the original PencilKit drawing. No changes to editing tools.
public struct NativeInkPlacement: Equatable, Sendable {
    public let a, b, c, d, tx, ty: Double

    public init?(_ source: NativeInkPayload, segments: [CubicInkSegment]) {
        guard let start = segments.first?.p0, segments.count == source.segmentCount,
              segments.indices.contains(source.axisIndex), segments.indices.contains(source.sideIndex) else { return nil }
        let u = source.axis, v = source.side
        let x = segments[source.axisIndex].p1 - start
        let y = segments[source.sideIndex].p1 - start
        let det = u.x * v.y - u.y * v.x
        if u == x && v == y || u.lengthSquared < 1e-12 {
            a = 1; b = 0; c = 0; d = 1
        } else if abs(det) > 1e-7 * u.lengthSquared {
            a = (x.x * v.y - y.x * u.y) / det
            b = (x.y * v.y - y.y * u.y) / det
            c = (u.x * y.x - v.x * x.x) / det
            d = (u.x * y.y - v.x * x.y) / det
        } else {
            // Straight line: only its direction and length are observable.
            let dot = (u.x * x.x + u.y * x.y) / u.lengthSquared
            let cross = (u.x * x.y - u.y * x.x) / u.lengthSquared
            a = dot; b = cross; c = -cross; d = dot
        }
        tx = start.x - (a * source.origin.x + c * source.origin.y)
        ty = start.y - (b * source.origin.x + d * source.origin.y)
        guard [a, b, c, d, tx, ty].allSatisfy({ $0.isFinite }), abs(a * d - b * c) > 1e-12 else { return nil }
    }
}
