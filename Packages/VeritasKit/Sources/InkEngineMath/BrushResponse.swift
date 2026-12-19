import Foundation
import DocumentModel

/// Estimate how this stroke's width varies with measured force and speed.
/// Never invent variation when the brush or stylus reports constant data.
public struct BrushResponse: Codable, Equatable, Sendable {
    public var pressure = 1.0
    public var stabilization = 0.0
    public var speedWidth = true
    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pressure = min(1, max(0, try c.decodeIfPresent(Double.self, forKey: .pressure) ?? 1))
        stabilization = min(1, max(0, try c.decodeIfPresent(Double.self, forKey: .stabilization) ?? 0))
        speedWidth = try c.decodeIfPresent(Bool.self, forKey: .speedWidth) ?? true
    }

    public struct Sample {
        public let p: Vec2
        let time: Double
        let force: Double
        public let width: Double
        public init(_ p: Vec2, time: Double, force: Double, width: Double) {
            self.p = p
            self.time = time
            self.force = force
            self.width = width
        }
    }

    /// A tool's nominal size is not a PKStrokePoint diameter. Stay in the
    /// captured brush's own units and keep a constant-width brush unchanged.
    public func adjustedNative(_ points: [Sample], monoline: Bool) -> [Sample] {
        var response = self
        if monoline {
            response.pressure = 1
            response.speedWidth = true
        }
        if response.pressure == 1 {
            return response.adjusted(points, baseWidth: 0, preserveTapers: true)
        }
        let widths = points.map(\.width).filter { $0.isFinite && $0 > 0 }.sorted()
        guard !widths.isEmpty else { return points }
        let middle = widths.count / 2
        let typical = (widths[(widths.count - 1) / 2] + widths[middle]) * 0.5
        return response.adjusted(points, baseWidth: typical, preserveTapers: true)
    }

    public func adjusted(_ points: [Sample], baseWidth: Double? = nil) -> [Sample] {
        adjusted(points, baseWidth: baseWidth, preserveTapers: false)
    }

    private func adjusted(_ points: [Sample], baseWidth: Double?, preserveTapers: Bool) -> [Sample] {
        guard self != BrushResponse(), !points.isEmpty else { return points }
        var output = points
        let n = points.count
        let strength = min(1, max(0, stabilization))
        if strength > 0 && n > 2 {
            for i in 1..<(n - 1) {
                let a = points[i-1].p, b = points[i].p, c = points[i+1].p
                let u = b - a, v = c - b
                let length = u.length * v.length
                guard length > 0.0001 else { continue }
                let alignment = min(1, max(0, (u.x * v.x + u.y * v.y) / length))
                let target = a + (c - a) * (u.length / (u.length + v.length))
                let offset = target - b
                let delta = offset * (strength * alignment * min(0.85, 2 / max(0.001, offset.length)))
                let s = points[i]
                output[i] = Sample(b + delta, time: s.time, force: s.force, width: s.width)
            }
        }
        let sensitivity = min(1, max(0, pressure))
        if sensitivity == 1 && speedWidth { return output }
        let reference = baseWidth ?? points.map(\.width).reduce(0, +) / Double(n)
        if sensitivity == 0 || speedWidth {
            // No speed estimation is needed for ordinary pressure control.
            // A fixed reference also handles dots and uniform-force strokes.
            return output.map {
                let width = reference + sensitivity * ($0.width - reference)
                return Sample($0.p, time: $0.time, force: $0.force, width: width)
            }
        }
        // PencilKit tapers tips and tight reversals. Their very low speed
        // isn't evidence of a wider nib. Fade out speed compensation over
        // the adjacent spline spans, keeping pressure independent.
        var weight = Array(repeating: 1.0, count: n)
        if preserveTapers {
            for i in points.indices {
                if i > 0 && i < n - 1 {
                    let a = points[i].p - points[i-1].p
                    let b = points[i+1].p - points[i].p
                    if a.x * b.x + a.y * b.y > 0.5 * a.length * b.length { continue }
                }
                for j in max(0, i-3)...min(n-1, i+3) {
                    weight[j] = min(weight[j], Double(max(0, abs(i-j)-1)) / 3)
                }
            }
        }
        let totalWeight = max(0.0001, weight.reduce(0, +))
        func centered(_ values: [Double]) -> [Double] {
            var sum = 0.0
            for i in values.indices { sum += weight[i] * values[i] }
            let mean = sum / totalWeight
            return values.map { $0 - mean }
        }
        func dot(_ a: [Double], _ b: [Double]) -> Double {
            var sum = 0.0
            for i in a.indices { sum += weight[i] * a[i] * b[i] }
            return sum
        }
        let f = centered(points.map { log1p(max(0, $0.force)) })
        let w = centered(points.map { log(max(0.001, $0.width)) })
        var speeds = [Double]()
        for i in points.indices {
            let a = points[max(0, i-1)], b = points[min(n-1, i+1)]
            let dt = b.time - a.time
            if dt <= 0 { speeds.removeAll(); break }
            speeds.append(log1p(a.p.distance(to: b.p) / dt))
        }
        var s = centered(speeds.count == n ? speeds : Array(repeating: 0, count: n))
        // Remove speed variation explained by force first. Near-collinear
        // signals cannot be reliably separated, so favor the Pencil pressure.
        let ff = dot(f, f)
        let overlap = dot(f, s) / (ff + 0.0001)
        for i in s.indices { s[i] -= overlap * f[i] }
        let speedSlope = dot(s, w) / (dot(s, s) + 0.001)
        for i in points.indices {
            let difference = -speedSlope * s[i]
            let scale = exp(weight[i] * min(log(2.0), max(log(0.5), difference)))
            let point = points[i]
            // Don't grow thin native marks into beads after lift. Remove
            // speed-related excess width relative to the narrower samples.
            let corrected = preserveTapers ? point.width * min(1, scale) : point.width * scale
            let width = reference + sensitivity * (corrected - reference)
            output[i] = Sample(output[i].p, time: point.time, force: point.force, width: width)
        }
        return output
    }
}
