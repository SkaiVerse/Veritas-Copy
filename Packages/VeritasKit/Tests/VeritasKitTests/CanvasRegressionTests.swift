import Foundation
import XCTest
import DocumentModel
import InkEngineMath

final class CanvasRegressionTests: XCTestCase {
    // PF-15. A viewport cache cannot rely on count or document identity.
    func testPaneRevisionTracksSameCountEditsAndEmptyRebuild() {
        let index = SpatialStrokeIndex()
        var stroke = line(.pencil)
        let initial = index.revision
        index.insert(stroke)
        let inserted = index.revision
        XCTAssertNotEqual(initial, inserted)
        stroke.baseWidth = 8
        index.updatePreservingOrder(stroke)
        XCTAssertNotEqual(index.revision, inserted)
        let updated = index.revision
        index.rebuild(from: [])
        XCTAssertNotEqual(index.revision, updated)
        XCTAssertNil(index.stroke(for: stroke.id))
    }

    // EL-11. Pre-lock images have no isLocked key.
    func testImageLockSurvivesReloadAndLegacyDefaultsToUnlocked() throws {
        var image = VeritasImageObject(assetFilename: "fixture.png",
            rect: RectD(x: 10, y: 20, width: 120, height: 90))
        image.isLocked = true
        let data = try JSONEncoder().encode(image)
        XCTAssertEqual(try JSONDecoder().decode(VeritasImageObject.self, from: data), image)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        legacy.removeValue(forKey: "isLocked")
        let decoded = try JSONDecoder().decode(VeritasImageObject.self,
            from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertFalse(decoded.isLocked)
        XCTAssertEqual(decoded.rect, image.rect)
    }

    private func line(_ tool: InkToolKind, y: Double = 50) -> InkStroke {
        let a = Vec2(0, y), b = Vec2(200, y)
        return InkStroke(tool: tool, baseWidth: 4, createdAtMs: 42, segments: [
            CubicInkSegment(p0: a, cp1: a, cp2: b, p1: b, width0: 4, width1: 4)
        ])
    }

    private func box(_ x: Double, _ y: Double) -> [Vec2] {
        [Vec2(x-3,y-3), Vec2(x+3,y-3), Vec2(x+3,y+3), Vec2(x-3,y+3)]
    }

    // ER-01/02/11/12, LS-02/05, CH-01/03, UN-10. Exercise geometry ink.
    func testCutSurvivorsStayIndependentAcrossHistoryAndReload() throws {
        for tool in [InkToolKind.applePen, .pen, .fountain, .pencil, .highlighter] {
            let original = line(tool), other = line(tool, y: 110)
            let index = SpatialStrokeIndex()
            index.rebuild(from: [original, other])
            let cut = index.erasePartial(from: Vec2(100, 30), to: Vec2(100, 70), radius: 12)
            XCTAssertEqual(cut.removedStrokeIDs, [original.id])
            let pieces = cut.replacementStrokes
            XCTAssertEqual(Set(pieces.map(\.id)).count, 2)
            XCTAssertEqual(pieces.count, 2)
            for piece in pieces {
                XCTAssertNotEqual(piece.id, original.id)
                XCTAssertEqual(piece.tool, tool)
                XCTAssertEqual(piece.color, original.color)
                XCTAssertEqual(piece.baseWidth, original.baseWidth)
            }
            var doc = VeritasDocument(title: "Cut fixture")
            doc.strokes = pieces + [other]
            let bytes = try JSONEncoder().encode(doc)
            let restored = try JSONDecoder().decode(VeritasDocument.self, from: bytes)
            for state in [doc.strokes, [original, other], doc.strokes, restored.strokes] {
                index.rebuild(from: state)
                XCTAssertEqual(index.stroke(for: other.id), other)
                if state.first?.id == original.id {
                    XCTAssertEqual(index.strokesInsidePolygon(box(100, 50)).map(\.id), [original.id])
                    continue
                }
                XCTAssertNil(index.stroke(for: original.id))
                XCTAssertTrue(index.strokesInsidePolygon(box(100, 50)).isEmpty)
                let left = index.strokesInsidePolygon(box(40, 50))
                let right = index.strokesInsidePolygon(box(160, 50))
                XCTAssertEqual(left.count, 1)
                XCTAssertEqual(right.count, 1)
                XCTAssertNotEqual(left.first?.id, right.first?.id)
            }
        }
    }

    // LS-01/03/04 and ER-17
    func testOnlyVisibleCrossingsSurviveIndexChanges() {
        let index = SpatialStrokeIndex()
        let marker = line(.highlighter)
        index.insert(marker)
        XCTAssertTrue(index.strokesInsidePolygon(box(50, 57)).isEmpty)
        XCTAssertEqual(index.strokesInsidePolygon(box(50, 50)).map(\.id), [marker.id])
        index.remove(id: marker.id)
        XCTAssertTrue(index.strokesInsidePolygon(box(50, 50)).isEmpty)
        XCTAssertTrue(index.wholeEraseHits(from: Vec2(50, 0), to: Vec2(50, 100),
                                           radius: 3, excluding: []).isEmpty)
    }

    // ER-12/13, PF-02. Native ink has its own eraser and must not be cut twice.
    func testNativeExclusionAndRepeatSweeps() {
        let index = SpatialStrokeIndex()
        let native = line(.pencil), neighbour = line(.pen, y: 150)
        index.rebuild(from: [native, neighbour])
        for _ in 0..<100 {
            let result = index.erasePartial(from: Vec2(100, 0), to: Vec2(100, 90),
                                            radius: 5, excluding: [native.id])
            XCTAssertTrue(result.removedStrokeIDs.isEmpty)
            XCTAssertTrue(result.replacementStrokes.isEmpty)
        }
        XCTAssertEqual(index.stroke(for: native.id), native)
        XCTAssertEqual(index.stroke(for: neighbour.id), neighbour)
    }

    // CH-05/11, BK-08
    func testBrokenShapeDoesNotRegainChainAfterReload() throws {
        var shape = ShapeObject(kind: .triangle, rect: RectD(x: 0, y: 0, width: 80, height: 60),
                                strokeColor: .black)
        XCTAssertTrue(shape.canStartChain)
        shape.erasedPaths = [ErasedMaskPath(points: [Vec2(40, 0), Vec2(40, 60)], radius: 4)]
        let stored = try JSONEncoder().encode(shape)
        let loaded = try JSONDecoder().decode(ShapeObject.self, from: stored)
        XCTAssertFalse(loaded.canStartChain)
    }
}
