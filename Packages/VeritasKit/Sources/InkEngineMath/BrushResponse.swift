import Foundation
import DocumentModel

/// Estimate how this stroke's width varies with measured force and speed.
/// Never invent variation when the brush or stylus reports constant data.
public struct BrushResponse: Codable, Equatable, Sendable {
    public var pressure = 1.0
    public var stabilization = 0.0
    public var speedWidth = true
    public init() {}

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

    public func adjusted(_ points: [Sample]) -> [Sample] {
        guard self != BrushResponse(), points.count > 2 else { return points }
        var output = points
        let n = points.count
        let strength = min(1, max(0, stabilization))
        if strength > 0 {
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
        guard pressure != 1 || !speedWidth else { return output }
        func centered(_ values: [Double]) -> [Double] {
            let mean = values.reduce(0, +) / Double(n)
            return values.map { $0 - mean }
        }
        func dot(_ a: [Double], _ b: [Double]) -> Double {
            var sum = 0.0
            for i in a.indices { sum += a[i] * b[i] }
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
        let speedSlope = speedWidth ? 0 : dot(s, w) / (dot(s, s) + 0.001)
        let forceSlope = max(0, dot(f, w) / (ff + 0.0001))
        let gain = min(2, max(0, pressure)) - 1
        for i in points.indices {
            let difference = gain * forceSlope * f[i] - speedSlope * s[i]
            let scale = exp(min(log(2.0), max(log(0.5), difference)))
            let point = points[i]
            output[i] = Sample(output[i].p, time: point.time, force: point.force, width: point.width * scale)
        }
        return output
    }
}
