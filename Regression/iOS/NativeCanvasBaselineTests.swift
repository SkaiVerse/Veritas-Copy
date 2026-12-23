import XCTest
import PencilKit
import UIKit
@testable import Veritas

final class NativeCanvasBaselineTests: XCTestCase {
    // PF-14. Tool changes must leave the actual canvas and its drawing alone.
    @MainActor
    func testToolChangesKeepNativeInkAndNavigation() throws {
        let controller = NativeCanvasTestController()
        controller.loadViewIfNeeded()
        let canvas = controller.canvas
        XCTAssertTrue(canvas.isScrollEnabled)
        XCTAssertEqual(canvas.drawingPolicy, .pencilOnly)
        XCTAssertLessThan(canvas.minimumZoomScale, 1)
        XCTAssertGreaterThan(canvas.maximumZoomScale, 1)
        let points = [CGPoint(x: 20, y: 40), CGPoint(x: 80, y: 40)].map {
            PKStrokePoint(location: $0, timeOffset: Double($0.x) / 100,
                          size: CGSize(width: 4, height: 4), opacity: 1,
                          force: 0.5, azimuth: 0, altitude: 1)
        }
        let stroke = PKStroke(ink: PKInk(.pencil, color: .black),
                              path: PKStrokePath(controlPoints: points, creationDate: Date()))
        canvas.drawing = PKDrawing(strokes: [stroke])
        let seed = try XCTUnwrap(canvas.drawing.strokes.first).randomSeed
        XCTAssertFalse(controller.snapEnabled)
        controller.setSnap(true)
        let recognitionAvailable = controller.snapEnabled
        let brushes: [(NativeCanvasTestController.Tool, PKInkingTool.InkType)] = [
            (.pen, .pen), (.monoline, .monoline), (.fountain, .fountainPen),
            (.pencil, .pencil), (.marker, .marker)
        ]
        for (tool, type) in brushes {
            controller.select(tool)
            XCTAssertEqual(controller.snapEnabled, recognitionAvailable)
            XCTAssertEqual((canvas.tool as? PKInkingTool)?.inkType, type)
            controller.select(.partial)
            XCTAssertFalse(controller.snapEnabled)
            XCTAssertEqual((canvas.tool as? PKEraserTool)?.eraserType, .bitmap)
            controller.select(.whole)
            XCTAssertFalse(controller.snapEnabled)
            XCTAssertEqual((canvas.tool as? PKEraserTool)?.eraserType, .vector)
            XCTAssertTrue(controller.canvas === canvas)
            XCTAssertEqual(canvas.drawing.strokes.count, 1)
            XCTAssertEqual(canvas.drawing.strokes.first?.randomSeed, seed)
        }
        let next = NativeCanvasTestController()
        next.loadViewIfNeeded()
        controller.select(.pencil)
        XCTAssertEqual(controller.snapEnabled, recognitionAvailable)
        XCTAssertFalse(next.snapEnabled)
        controller.setSnap(false)
        XCTAssertFalse(controller.snapEnabled)
        XCTAssertTrue(next.canvas.drawing.strokes.isEmpty)
        XCTAssertFalse(next.undoManager === controller.undoManager)
    }
}
