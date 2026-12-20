import Foundation
import DocumentModel

public enum BrushLevel: Double, CaseIterable, Sendable {
    case zero = 0, low = 0.33, medium = 0.66, heavy = 1

    public static func nearest(_ value: Double) -> Self {
        allCases.min { abs($0.rawValue - value) < abs($1.rawValue - value) } ?? .zero
    }
}

/// Estimate how this stroke's width varies with measured force and speed.
/// Never invent variation when the brush or stylus reports constant data.
public struct BrushResponse: Codable, Equatable, Sendable {
    public var pressure = 1.0
    public var stabilization = 0.0
    public var speedWidth = true
    public var liveControls = false
    // Separate from the custom point sampler's continuous controls. Step zero
    // leaves Apple's response alone, including its built-in pressure curve.
    public var nativeSmoothingStep = 0
    public var nativePressureStep = 0
    public var nativeSpeedWidth = true
    public var hasNativeAdjustment: Bool {
        nativeSmoothingStep != 0 || nativePressureStep != 0 || !nativeSpeedWidth
    }
    public init() {}

    /// Showing the controls should not change the standard nib. Only
    /// intercept input when the brush has a non-neutral adjustment.
    public func usesLiveInput(monoline: Bool) -> Bool {
        liveControls && !isNativeDefault(monoline: monoline)
    }

    public func isNativeDefault(monoline: Bool) -> Bool {
        stabilization == 0 && (monoline || (pressure == 1 && speedWidth))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pressure = min(1, max(0, try c.decodeIfPresent(Double.self, forKey: .pressure) ?? 1))
        stabilization = min(1, max(0, try c.decodeIfPresent(Double.self, forKey: .stabilization) ?? 0))
        speedWidth = try c.decodeIfPresent(Bool.self, forKey: .speedWidth) ?? true
        liveControls = try c.decodeIfPresent(Bool.self, forKey: .liveControls) ?? false
        nativeSmoothingStep = min(3, max(0, try c.decodeIfPresent(Int.self, forKey: .nativeSmoothingStep) ?? 0))
        nativePressureStep = min(4, max(0, try c.decodeIfPresent(Int.self, forKey: .nativePressureStep) ?? 0))
        nativeSpeedWidth = try c.decodeIfPresent(Bool.self, forKey: .nativeSpeedWidth) ?? true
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
    public func adjustedNative(_ points: [Sample], monoline: Bool, screenScale: Double = 1) -> [Sample] {
        guard !isNativeDefault(monoline: monoline) else { return points }
        var response = self
        if monoline {
            response.pressure = 1
            response.speedWidth = true
        }
        if response.pressure == 1 {
            return response.adjusted(points, baseWidth: 0, preserveTapers: true, screenScale: screenScale)
        }
        let widths = points.map(\.width).filter { $0.isFinite && $0 > 0 }.sorted()
        guard !widths.isEmpty else { return points }
        let middle = widths.count / 2
        let typical = (widths[(widths.count - 1) / 2] + widths[middle]) * 0.5
        return response.adjusted(points, baseWidth: typical, preserveTapers: true, screenScale: screenScale)
    }

    public func adjusted(_ points: [Sample], baseWidth: Double? = nil) -> [Sample] {
        adjusted(points, baseWidth: baseWidth, preserveTapers: false)
    }

    private func adjusted(_ points: [Sample], baseWidth: Double?, preserveTapers: Bool, screenScale: Double = 1) -> [Sample] {
        guard self != BrushResponse(), !points.isEmpty else { return points }
        var output = points
        let n = points.count
        let strength = min(1, max(0, stabilization))
        if strength > 0 && n > 2 {
            // Measure in screen points. Weight by arc length so dense samples
            // at slow turns do not pull the rest of the stroke toward them.
            let radius = 15 * strength / max(0.001, screenScale)
            var arc = Array(repeating: 0.0, count: n)
            var pinned = Array(repeating: false, count: n)
            pinned[0] = true
            pinned[n-1] = true
            for i in 1..<n {
                let u = points[i].p - points[i-1].p
                arc[i] = arc[i-1] + u.length
                if i < n-1 {
                    let v = points[i+1].p - points[i].p
                    let product = u.length * v.length
                    pinned[i] = product > 0.0001 && u.x * v.x + u.y * v.y < 0.25 * product
                }
            }
            for i in 1..<(n-1) where !pinned[i] {
                var lo = i, hi = i
                while lo > 0 && !pinned[lo] && i-lo < 32 && arc[i]-arc[lo] < radius { lo -= 1 }
                while hi < n-1 && !pinned[hi] && hi-i < 32 && arc[hi]-arc[i] < radius { hi += 1 }
                guard lo < i, hi > i else { continue }
                let span = arc[hi] - arc[lo]
                guard span > 0.001 else { continue }
                let chord = points[hi].p - points[lo].p
                let window = radius * max(0.25, min(1, chord.length / span))
                var delta = Vec2.zero, total = 0.0
                for j in lo...hi {
                    let t = (arc[j]-arc[i]) / window
                    let k = max(0, 1 - t*t)
                    let length = arc[min(hi, j+1)] - arc[max(lo, j-1)]
                    let weight = k*k*k * length
                    // Subtract the local chord to prevent endpoint drift
                    // along a straight line with uneven sample spacing.
                    let offset = points[j].p - points[i].p - chord * ((arc[j]-arc[i]) / span)
                    delta = delta + offset * weight
                    total += weight
                }
                guard total > 0.0001 else { continue }
                let sample = points[i]
                let shift = delta * (strength / total)
                let p = sample.p + shift * min(1, window * 0.25 / max(0.001, shift.length))
                output[i] = Sample(p, time: sample.time, force: sample.force, width: sample.width)
            }
        }
        let sensitivity = min(1, max(0, pressure))
        if sensitivity == 1 && speedWidth { return output }
        let reference = baseWidth ?? points.map(\.width).reduce(0, +) / Double(n)
        func responseWidth(_ i: Int, _ measured: Double) -> Double {
            let flat = reference + sensitivity * (measured - reference)
            guard preserveTapers, sensitivity < 1, n >= 3, measured < reference else { return flat }
            let edge = min(i, n-1-i)
            guard edge < 3 else { return flat }
            let next = i < n/2 ? i+1 : i-1
            guard points[i].p != points[next].p else { return flat }
            return measured + (flat - measured) * (Double(edge) / 3)
        }
        if sensitivity == 0 || speedWidth {
            // No speed estimation is needed for ordinary pressure control.
            // A fixed reference also handles dots and uniform-force strokes.
            return output.enumerated().map { i, point in
                let width = responseWidth(i, point.width)
                return Sample(point.p, time: point.time, force: point.force, width: width)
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
        // Balance increases against reductions. A one-sided clamp thins
        // complete strokes. Limit changes on either side of the measured nib.
        var changes = Array(repeating: 0.0, count: n)
        var gains = 0.0, losses = 0.0
        for i in points.indices {
            let bound = preserveTapers ? log(1.25) : log(2.0)
            let scale = exp(weight[i] * min(bound, max(-bound, -speedSlope * s[i])))
            changes[i] = points[i].width * (scale - 1)
            if changes[i] > 0 { gains += changes[i] } else { losses -= changes[i] }
        }
        for i in points.indices {
            let point = points[i]
            let amount = changes[i] > 0 ? gains : losses
            let balance = amount > 0 ? min(gains, losses) / amount : 0
            let width = responseWidth(i, point.width + changes[i] * balance)
            output[i] = Sample(output[i].p, time: point.time, force: point.force, width: width)
        }
        return output
    }
}
