import DocumentModel

/// Recover a cubic from samples at t = 0, 1/3, 2/3, 1. Keeps native path
/// interpolation independent of the Classic engine's stabilization and taper.
public enum CubicSpanFit {
    public static func controls(start: Vec2, firstThird: Vec2, secondThird: Vec2, end: Vec2,
                                clip: RectD? = nil) -> (Vec2, Vec2) {
        let f = firstThird * 27 - start * 8 - end
        let g = secondThird * 27 - start - end * 8
        func clipped(_ p: Vec2) -> Vec2 {
            guard let clip else { return p }
            return Vec2(min(clip.maxX, max(clip.minX, p.x)), min(clip.maxY, max(clip.minY, p.y)))
        }
        return (clipped((f * 2 - g) * (1.0 / 18)), clipped((g * 2 - f) * (1.0 / 18)))
    }
}
