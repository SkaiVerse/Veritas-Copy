import XCTest
import DocumentModel
import InkEngineMath

final class CubicSpanFitTests: XCTestCase {
    func testWholeAndPartiallyErasedSpans() {
        func original(_ t: Double) -> Vec2 {
            StrokeTessellator.evalCubic(Vec2(-26, 200), Vec2(48, -10), Vec2(12, 130), Vec2(1, -9), t: t)
        }
        for range in [0.0...1.0, 0.12...0.64, 0.999...1.0] {
            func sample(_ t: Double) -> Vec2 {
                original(range.lowerBound + t * (range.upperBound - range.lowerBound))
            }
            let (c1, c2) = CubicSpanFit.controls(start: sample(0), firstThird: sample(1.0 / 3),
                                                secondThird: sample(2.0 / 3), end: sample(1))
            for i in 0...20 {
                let t = Double(i) / 20
                let p = StrokeTessellator.evalCubic(sample(0), c1, c2, sample(1), t: t)
                XCTAssertLessThan(p.distance(to: sample(t)), 1e-9)
            }
        }
    }

    func testDotAndPageEdges() {
        let dot = Vec2(7, 4)
        let (a, b) = CubicSpanFit.controls(start: dot, firstThird: dot, secondThird: dot, end: dot)
        XCTAssertEqual(a, dot)
        XCTAssertEqual(b, dot)
        let sheet = RectD(x: 0, y: 0, width: 10, height: 10)
        let (p, q) = CubicSpanFit.controls(start: dot, firstThird: Vec2(10, 0),
                                          secondThird: Vec2(0, 10), end: dot, clip: sheet)
        XCTAssertTrue(sheet.contains(p))
        XCTAssertTrue(sheet.contains(q))
    }
}
