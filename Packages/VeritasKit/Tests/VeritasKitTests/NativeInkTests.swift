import XCTest
import DocumentModel
import InkEngineMath

final class NativeInkTests: XCTestCase {
    private func stroke(_ points: [Vec2]) -> InkStroke {
        let segments = zip(points, points.dropFirst()).map { a, b in
            CubicInkSegment(p0: a, cp1: a, cp2: b, p1: b, width0: 3, width1: 3)
        }
        return InkStroke(tool: .pencil, baseWidth: 3, segments: segments)
    }

    private let points = [Vec2(6, -9), Vec2(12, 7), Vec2(13, 8), Vec2(-12, -2), Vec2(6, -9)]

    func testLegacyAndArchivedInkRoundTrip() throws {
        var ink = stroke(points)
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        let old = try encoder.encode(ink)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("nativeInk"))
        XCTAssertEqual(try decoder.decode(InkStroke.self, from: old), ink)

        // Opaque bytes stand in for a single PencilKit stroke. The package has no UIKit dependency.
        ink.nativeInk = try XCTUnwrap(NativeInkPayload(data: Data([1, 2, 3]), width: 3, segments: ink.segments))
        let data = try encoder.encode(ink)
        XCTAssertEqual(try decoder.decode(InkStroke.self, from: data), ink)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["nativeInk"] = ["data": "invalid"]
        let fallback = try decoder.decode(InkStroke.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(fallback.nativeInk)
        XCTAssertEqual(fallback.segments, ink.segments)
        XCTAssertEqual(fallback.id, ink.id)
    }

    func testLassoAndInsertSpacePlacement() throws {
        try check(points) { Vec2($0.x + 150, $0.y - 500) }
        try check(points) { Vec2(-$0.y * 3 + 55, $0.x * 0.7 + 10) }
        try check(points) { Vec2(-$0.x, $0.y) }
        try check([Vec2(7, 3), Vec2(14, 6)]) { Vec2(-$0.y * 2, $0.x * 2) }
        try check([Vec2(12, 12), Vec2(12, 12)]) { $0 + Vec2(-25, 8) }
    }

    private func check(_ original: [Vec2], edit: (Vec2) -> Vec2) throws {
        let payload = try XCTUnwrap(NativeInkPayload(data: Data([1]), width: 3, segments: stroke(original).segments))
        let moved = stroke(original.map(edit))
        let t = try XCTUnwrap(NativeInkPlacement(payload, segments: moved.segments))
        for p in original {
            XCTAssertEqual(t.a * p.x + t.c * p.y + t.tx, edit(p).x, accuracy: 1e-8)
            XCTAssertEqual(t.b * p.x + t.d * p.y + t.ty, edit(p).y, accuracy: 1e-8)
        }
        XCTAssertNil(NativeInkPlacement(payload, segments: []))
    }
}
