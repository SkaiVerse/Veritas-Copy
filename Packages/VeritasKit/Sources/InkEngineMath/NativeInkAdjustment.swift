import Foundation
import DocumentModel

/// Optional refinements of PencilKit's finished control points. Zero on both
/// sliders leaves the original PKStroke intact, including its native dynamics.
public struct NativeInkAdjustment: Codable, Equatable, Sendable {
    public var stabilization: Double
    public var pressure: Double

    public init(stabilization: Double = 0, pressure: Double = 0) {
        self.stabilization = stabilization
        self.pressure = pressure
    }

    public var enabled: Bool { stabilization > 0 || pressure > 0 }

    public func widthMultiplier(force: Double) -> Double {
        guard force.isFinite, force >= 0, pressure > 0 else { return 1 }
        let response = (force - 1) / (force + 1)
        return 1 + min(1, pressure) * max(-0.55, min(0.75, response))
    }

    /// Symmetric filtering avoids a trailing tip. Preserve endpoints, sharp
    /// corners and repeated points. Limit displacement in input-view points.
    public func stabilized(_ input: [Vec2]) -> [Vec2] {
        guard stabilization > 0, input.count > 2 else { return input }
        let strength = min(1, stabilization)
        var points = input
        for _ in 0..<(strength > 0.55 ? 3 : 2) {
            let source = points
            for i in 1..<(source.count - 1) {
                let a = source[i - 1], b = source[i], c = source[i + 1]
                let incoming = b - a, outgoing = c - b
                let left = incoming.length, right = outgoing.length
                guard left > 0.001, right > 0.001 else { continue }
                let dot = incoming.x * outgoing.x + incoming.y * outgoing.y
                let corner = min(1, max(0, dot / (left * right) * 2))
                let target = a + (c - a) * (left / (left + right))
                let candidate = b + (target - b) * (0.6 * strength * corner)
                let delta = candidate - input[i]
                let limit = 2.5 * strength
                points[i] = input[i] + delta * min(1, limit / max(0.001, delta.length))
            }
        }
        return points
    }
}
