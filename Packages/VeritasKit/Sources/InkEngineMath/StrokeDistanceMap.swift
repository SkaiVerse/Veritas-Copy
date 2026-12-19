import DocumentModel

/// Maps distance along a polyline to a fractional source index. Time spent
/// stationary should not expand into a wide band on a snapped outline.
public struct StrokeDistanceMap {
    private let distances: [Double]

    public init(_ positions: [Vec2]) {
        var accumulated = [Double]()
        accumulated.reserveCapacity(positions.count)
        var total = 0.0
        for i in positions.indices {
            if i > 0 { total += positions[i].distance(to: positions[i-1]) }
            accumulated.append(total)
        }
        distances = accumulated
    }

    public func index(at fraction: Double) -> Double {
        guard let length = distances.last, length.isFinite, length > 0, fraction > 0 else { return 0 }
        if fraction >= 1 { return Double(distances.count - 1) }
        let target = length * fraction
        var low = 0, high = distances.count - 1
        while high - low > 1 {
            let mid = low + (high - low) / 2
            if distances[mid] < target { low = mid } else { high = mid }
        }
        let span = distances[high] - distances[low]
        guard span > 0 else { return Double(low) }
        return Double(low) + (target - distances[low]) / span
    }
}
