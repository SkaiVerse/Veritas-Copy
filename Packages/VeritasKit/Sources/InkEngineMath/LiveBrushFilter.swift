import Foundation
import DocumentModel

/// Append-only filtering in screen points. Only position is stabilized.
/// Width always uses the raw path and measured force, never filtered speed.
public struct LiveBrushFilter {
    private let response: BrushResponse
    private var last: Vec2?
    private var filtered: Vec2?
    private var direction = Vec2.zero
    private var time = 0.0
    private var speed = 0.0

    public init(response: BrushResponse) { self.response = response }

    public mutating func append(_ position: Vec2, timestamp: Double, pressure: Double,
                                monoline: Bool) -> (position: Vec2, scale: Double) {
        let dt = max(1 / 480.0, timestamp - time)
        let delta = position - (last ?? position)
        let distance = delta.length
        let strength = min(1, max(0, response.stabilization))
        var result = position
        if let filtered, dt < 0.08 {
            speed += (distance / dt - speed) * (1 - exp(-dt / 0.025))
            let alignment = direction.x * delta.x + direction.y * delta.y
            let corner = distance > 0.75 && direction.length > 0.75 &&
                alignment < 0.25 * direction.length * distance
            if !corner && strength > 0 {
                let lag = filtered - position
                let decay = exp(-dt / (0.024 * strength))
                result = position + lag * min(decay, 5 * strength / max(0.001, lag.length))
            }
        } else { speed = 0 }
        if distance > 0.75 { direction = delta }
        last = position
        filtered = result
        time = timestamp
        if monoline { return (result, 1) }
        let force = min(1, max(0, pressure))
        let forceScale = 1 + response.pressure * (sqrt(force) * 1.5 - 0.75)
        let speedScale = response.speedWidth ? 1 / (1 + 0.22 * min(1, speed / 1200)) : 1
        return (result, forceScale * speedScale)
    }
}
