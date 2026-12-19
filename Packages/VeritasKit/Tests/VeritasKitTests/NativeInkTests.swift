import Foundation
import CoreGraphics
import XCTest
import DocumentModel
import InkEngineMath

final class NativeInkTests: XCTestCase {
    func testNativeAdjustmentDefaultsAndPersistence() throws {
        let defaults = NativeInkAdjustment()
        XCTAssertFalse(defaults.enabled)
        XCTAssertEqual(defaults.widthMultiplier(force: 3), 1)
        let samples = [Vec2(0, 0), Vec2(4, 1), Vec2(8, 0)]
        XCTAssertEqual(defaults.stabilized(samples), samples)
        let settings = ["applePen": NativeInkAdjustment(stabilization: 0.8, pressure: 0.4)]
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode([String: NativeInkAdjustment].self, from: data), settings)
    }

    func testExtraPressureIsBoundedAndNeutralAtNormalForce() {
        let settings = NativeInkAdjustment(pressure: 1)
        XCTAssertEqual(settings.widthMultiplier(force: -1), 1)
        XCTAssertEqual(settings.widthMultiplier(force: .nan), 1)
        XCTAssertEqual(settings.widthMultiplier(force: 0), 0.45, accuracy: 0.0001)
        XCTAssertLessThan(settings.widthMultiplier(force: 0.5), 1)
        XCTAssertEqual(settings.widthMultiplier(force: 1), 1)
        XCTAssertGreaterThan(settings.widthMultiplier(force: 2), 1)
        XCTAssertEqual(settings.widthMultiplier(force: 20), 1.75)
    }

    func testStabilizationPreservesCornersAndLimitsMovement() {
        let settings = NativeInkAdjustment(stabilization: 1)
        let corner = [Vec2(0, 0), Vec2(5, 0), Vec2(5, 5)]
        XCTAssertEqual(settings.stabilized(corner), corner)
        let repeated = [Vec2(0, 0), Vec2(0, 0), Vec2(5, 5)]
        XCTAssertEqual(settings.stabilized(repeated), repeated)
        for height in [1.0, 15.0] {
            let input = [Vec2(0, 0), Vec2(4 * height, height), Vec2(8 * height, 0)]
            let output = settings.stabilized(input)
            XCTAssertEqual(output.first, input.first)
            XCTAssertEqual(output.last, input.last)
            XCTAssertLessThan(output[1].y, height)
            XCTAssertLessThanOrEqual((output[1] - input[1]).length, 2.500001)
        }
    }

    func testApplePenIsDistinctFromBallpointAndLegacyCalligraphy() throws {
        let stroke = InkStroke(tool: .applePen, segments: [])
        let data = try JSONEncoder().encode(stroke)
        XCTAssertEqual(try JSONDecoder().decode(InkStroke.self, from: data).tool, .applePen)
        XCTAssertEqual(InkToolKind(rawValue: "pen"), .pen)
        XCTAssertEqual(InkToolKind(rawValue: "calligraphy"), .calligraphy)
    }

    func testLiveHoldUsesClampedPathBeforePencilKitCommits() throws {
        let template = InkStroke(tool: .applePen, baseWidth: 4, pageIndex: 2, segments: [])
        let sheet = RectD(x: 0, y: 0, width: 100, height: 100)
        let line = try XCTUnwrap(HoldToSnapRecognizer.liveCandidate(
            points: [Vec2(10, 20), Vec2(30, 20), Vec2(70, 20), Vec2(105, 20)],
            template: template, clip: sheet))
        XCTAssertEqual(line.pageIndex, 2)
        XCTAssertEqual(line.tool, .applePen)
        guard case .line(let start, let end)? = HoldToSnapRecognizer.recognize(stroke: line) else {
            return XCTFail("Expected a straight line during the hold")
        }
        XCTAssertEqual(start, Vec2(10, 20))
        XCTAssertEqual(end, Vec2(100, 20))
        let loop = (0...64).map { index -> Vec2 in
            let angle = Double(index) * Double.pi / 32
            return Vec2(50 + 35 * cos(angle), 50 + 35 * sin(angle))
        }
        let circle = try XCTUnwrap(HoldToSnapRecognizer.liveCandidate(
            points: loop, template: template, clip: sheet))
        guard case .circle? = HoldToSnapRecognizer.recognize(stroke: circle) else {
            return XCTFail("Expected a circle during the hold")
        }
        XCTAssertNil(HoldToSnapRecognizer.liveCandidate(
            points: [Vec2(1, 1), Vec2(2, 1), Vec2(3, 1), Vec2(4, 1)], template: template, clip: nil))
    }

    func testPenPinchReleaseKeepsDocumentInkAndDiscardsOldScreenPixels() {
        let pen = NativeInkPresentation(inputEnabled: true, eraser: false, navigating: false)
        let pinch = NativeInkPresentation(inputEnabled: true, eraser: false, navigating: true)
        XCTAssertEqual(pen, .writing)
        XCTAssertEqual(pinch, .document)
        // A gesture can begin before the first viewport change. Even then
        // the last pen batch must join the document image before it moves.
        XCTAssertTrue(pinch.needsInkRefresh(from: pen, viewportChanged: false, hasLiveInk: true))
        XCTAssertTrue(pinch.usesDocumentLayer)
        XCTAssertFalse(pinch.needsInkRefresh(from: pinch, viewportChanged: true, hasLiveInk: false))
        // The recording showed the old zoom returning here, on release.
        XCTAssertTrue(pen.usesDocumentLayer)
        XCTAssertFalse(pen.needsInkRefresh(from: pinch, viewportChanged: false, hasLiveInk: false))
        XCTAssertFalse(pen.needsInkRefresh(from: pinch, viewportChanged: true, hasLiveInk: false))
        XCTAssertTrue(pen.needsInkRefresh(from: pen, viewportChanged: true, hasLiveInk: true))
        XCTAssertFalse(pen.needsInkRefresh(from: pen, viewportChanged: false, hasLiveInk: true))
    }

    func testEraserOnlyReceivesEditableTargetsAtRest() {
        let eraser = NativeInkPresentation(inputEnabled: true, eraser: true, navigating: false)
        let pan = NativeInkPresentation(inputEnabled: true, eraser: true, navigating: true)
        let lasso = NativeInkPresentation(inputEnabled: false, eraser: false, navigating: false)
        XCTAssertEqual(eraser, .erasing)
        XCTAssertFalse(eraser.usesDocumentLayer)
        XCTAssertEqual(pan, .document)
        XCTAssertEqual(lasso, .document)
        XCTAssertTrue(pan.needsInkRefresh(from: eraser, viewportChanged: false, hasLiveInk: true))
        XCTAssertTrue(eraser.needsInkRefresh(from: pan, viewportChanged: false, hasLiveInk: false))
        XCTAssertTrue(eraser.needsInkRefresh(from: eraser, viewportChanged: true, hasLiveInk: true))
        XCTAssertTrue(lasso.needsInkRefresh(from: eraser, viewportChanged: false, hasLiveInk: true))
    }

    func testLassoCrossesQuarterPaneWithoutResettingInk() {
        let size = CGSize(width: 1200, height: 800)
        let crop = CGRect(x: 120, y: 50, width: 90, height: 26)
        for travel in [0.0, 299, 300, 301, 620, -440] {
            let delta = Vec2(travel / 2, 35)
            let layout = NativeInkPreviewLayout(size: size, offset: CGPoint(x: -20, y: 10),
                                                zoom: 2, translation: delta)
            let frame = layout.frame(for: crop)
            XCTAssertEqual(frame.minX, 220 + CGFloat(travel))
            XCTAssertEqual(frame.minY, 180)
            // Moving the actual stroke on release must keep the exact last preview frame.
            let dropped = NativeInkPreviewLayout(size: size, offset: CGPoint(x: -20, y: 10), zoom: 2)
            XCTAssertEqual(frame, dropped.frame(for: crop.offsetBy(dx: CGFloat(delta.x), dy: 35)))
        }
    }

    func testInkAndPaperShareZoomAcrossPaneSizes() {
        let crop = CGRect(x: -100, y: -60, width: 200, height: 120)
        for zoom: CGFloat in [4, 2, 1, 0.5, 0.125, 0.1, 10] {
            for width: CGFloat in [390, 810, 1210] {
                let center = CGPoint(x: width / 2, y: 350)
                let layout = NativeInkPreviewLayout(size: CGSize(width: width, height: 700),
                                                    offset: center, zoom: zoom)
                let frame = layout.frame(for: crop)
                XCTAssertEqual(frame.midX, center.x, accuracy: 0.00001)
                XCTAssertEqual(frame.midY, center.y, accuracy: 0.00001)
                XCTAssertEqual(frame.width, 200 * zoom, accuracy: 0.00001)
                XCTAssertEqual(layout.frame(for: layout.visible).width, width, accuracy: 0.00001)
                let scale = layout.rasterScale(for: layout.visible, displayScale: 3)
                let pixelWidth: CGFloat = layout.visible.width * scale
                let pixelHeight: CGFloat = layout.visible.height * scale
                XCTAssertLessThanOrEqual(pixelWidth * pixelHeight, 4_000_001)
                XCTAssertLessThanOrEqual(max(pixelWidth, pixelHeight), 3072.001)
            }
        }
    }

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
