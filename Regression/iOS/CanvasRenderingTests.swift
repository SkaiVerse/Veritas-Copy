import XCTest
import UIKit
import PencilKit
import DocumentModel
@testable import Veritas

// No library writes. XCTest attachments are disposable test documents.
final class CanvasRenderingTests: XCTestCase {
    @MainActor
    private func mark(_ kind: InkToolKind, x: CGFloat, y: CGFloat,
                      width: CGFloat = 6, force: CGFloat = 0.6) -> PKStroke {
        let points = (0...12).map { i in
            PKStrokePoint(location: CGPoint(x: x + CGFloat(i) * 4, y: y),
                          timeOffset: Double(i) / 120, size: CGSize(width: width, height: width),
                          opacity: kind == .highlighter ? 0.4 : 1, force: force,
                          azimuth: 0.5, altitude: 1)
        }
        let path = PKStrokePath(controlPoints: points, creationDate: Date(timeIntervalSince1970: 1))
        return PKStroke(ink: PKInk(PencilKitStrokeBridge.inkType(kind), color: .black), path: path)
    }

    private func keep(_ data: Data, name: String, type: String) {
        let attachment = XCTAttachment(data: data, uniformTypeIdentifier: type)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // IN-01, IN-02, IN-08, IN-11, BK-08. Generate real PencilKit archives.
    @MainActor
    func testBrushReferenceDocuments() throws {
        var fixture = VeritasDocument(title: "Veritas brush reference")
        let rows: [(InkToolKind, PKInkingTool.InkType)] = [
            (.applePen, .pen), (.pen, .monoline), (.fountain, .fountainPen),
            (.pencil, .pencil), (.highlighter, .marker)
        ]
        var marks: [PKStroke] = []
        for (row, pair) in rows.enumerated() {
            let (kind, type) = pair
            XCTAssertEqual(PencilKitStrokeBridge.inkType(kind), type)
            let limits = type.validWidthRange
            let widths = [limits.lowerBound, (limits.lowerBound + limits.upperBound) / 2, limits.upperBound]
            for (column, width) in widths.enumerated() {
                for force: CGFloat in [0.2, 0.9] {
                    let y = CGFloat(row * 110 + (force < 0.5 ? 40 : 76))
                    let stroke = mark(kind, x: CGFloat(column * 160 + 60), y: y, width: width, force: force)
                    let template = InkStroke(tool: kind, baseWidth: Double(width), segments: [])
                    let ink = try XCTUnwrap(PencilKitStrokeBridge.convert(stroke, viewport: .init(), template: template))
                    XCTAssertEqual(ink.tool, kind)
                    XCTAssertEqual(stroke.ink.inkType, type)
                    XCTAssertNotNil(ink.nativeInk)
                    fixture.strokes.append(ink)
                    marks.append(stroke)
                }
            }
        }
        fixture.shapes = [ShapeObject(kind: .rectangle, rect: RectD(x: 50, y: 570, width: 150, height: 90),
                                      strokeColor: .black)]
        for paper in [PaperThemeColor.white, .dark] {
            fixture.paperColor = paper
            let bytes = try JSONEncoder().encode(fixture)
            let restored = try JSONDecoder().decode(VeritasDocument.self, from: bytes)
            XCTAssertEqual(restored.strokes.map(\.nativeInk), fixture.strokes.map(\.nativeInk))
            XCTAssertEqual(restored.strokes.map(\.tool), fixture.strokes.map(\.tool))
            XCTAssertEqual(restored.strokes.count, marks.count)
            for (ink, original) in zip(restored.strokes, marks) {
                let drawing = try PKDrawing(data: XCTUnwrap(ink.nativeInk?.data))
                XCTAssertEqual(drawing.strokes.count, 1)
                var saved = try XCTUnwrap(drawing.strokes.first)
                // Compare raw archives to the OS's own round trip, then verify
                // the actual displayed tool against the unarchived source.
                let control = try PKDrawing(data: PKDrawing(strokes: [original]).dataRepresentation())
                let carrier = try XCTUnwrap(control.strokes.first)
                XCTAssertEqual(saved.ink.inkType, carrier.ink.inkType)
                PencilKitDisplay.restoreBrush(&saved, tool: ink.tool, displayColor: ink.color)
                XCTAssertEqual(saved.ink.inkType, original.ink.inkType)
                let sample = try XCTUnwrap(saved.path.dropFirst(5).first)
                XCTAssertEqual(sample.size.width, original.path[5].size.width, accuracy: 0.01)
                XCTAssertEqual(sample.opacity, original.path[5].opacity, accuracy: 0.01)
            }
            keep(bytes, name: "\(paper.rawValue).veritas.json", type: "public.json")
        }
        let page = CGRect(x: 0, y: 0, width: 540, height: 720)
        let image = PKDrawing(strokes: marks).image(from: page, scale: 2)
        let pdf = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            image.draw(in: page)
            ("Lasso text control" as NSString).draw(at: CGPoint(x: 40, y: 580), withAttributes: [
                .font: UIFont.systemFont(ofSize: 16), .foregroundColor: UIColor.black
            ])
        }
        keep(pdf, name: "Text-picture-blank.pdf", type: "com.adobe.pdf")
    }

    // LS-06 through LS-11, CH-04. Check the actual grip table and commit functions.
    @MainActor
    func testAllGripsKeepTheOppositePointFixed() throws {
        let grips = VeritasCanvasPaneView.resizeSpecs
        let indices = Set(grips.map { Int($0.0 * 2) + 3 * Int($0.1 * 2) })
        XCTAssertEqual(grips.count, 8)
        XCTAssertEqual(indices, Set([0, 1, 2, 3, 5, 6, 7, 8]))
        let original = try XCTUnwrap(PencilKitStrokeBridge.convert(mark(.pen, x: 40, y: 60),
            viewport: .init(), template: InkStroke(tool: .pen, segments: [])))
        var doc = VeritasDocument(title: "Selection fixture")
        doc.strokes = [original, InkStroke(tool: .pen, segments: original.segments)]
        let untouched = doc.strokes[1]
        let snapshot = CanvasSelectionTransforms.captureScaleSnapshot(of: doc,
            selection: CanvasSelectionSets(strokes: [original.id]))
        let point = try XCTUnwrap(original.segments.first?.p0)
        for grip in grips {
            let sx = grip.0 == 0.5 ? 1.0 : 1.5
            let sy = grip.1 == 0.5 ? 1.0 : 0.75
            let anchor = Vec2(100 * (1 - Double(grip.0)), 100 * (1 - Double(grip.1)))
            CanvasSelectionTransforms.applyScale(snapshot, scaleX: sx, scaleY: sy, anchor: anchor, into: &doc)
            let moved = try XCTUnwrap(doc.strokes[0].segments.first?.p0)
            XCTAssertEqual(moved.x - anchor.x, (point.x - anchor.x) * sx, accuracy: 1e-6)
            XCTAssertEqual(moved.y - anchor.y, (point.y - anchor.y) * sy, accuracy: 1e-6)
            XCTAssertEqual(doc.strokes[1], untouched)
            XCTAssertEqual(doc.strokes[0].nativeInk, original.nativeInk)
        }
        CanvasSelectionTransforms.applyRotation(snapshot, radians: .pi / 2, pivot: .zero, into: &doc)
        XCTAssertEqual(doc.strokes[0].segments[0].p0.x, -point.y, accuracy: 1e-6)
        XCTAssertEqual(doc.strokes[1], untouched)
    }

    // CH-13, FL-11. Inspect the image actually displayed by the selected patch.
    @MainActor
    func testMaskedSelectionFiltersOneAxisAndRefreshesDuringZoom() throws {
        let preview = PencilKitMotionPreview(frame: CGRect(x: 0, y: 0, width: 512, height: 512))
        let stroke = mark(.pen, x: 8, y: 24)
        let cut = PKStroke(ink: stroke.ink, path: stroke.path, transform: .identity,
                           mask: UIBezierPath(rect: CGRect(x: 4, y: 8, width: 32, height: 32)),
                           randomSeed: stroke.randomSeed)
        preview.install(base: PKDrawing(), selection: PKDrawing(strokes: [cut]))
        @MainActor func visibleImage(_ view: UIView) -> UIImage? {
            if view.isHidden { return nil }
            if let image = (view as? UIImageView)?.image { return image }
            for child in view.subviews {
                if let result = visibleImage(child) { return result }
            }
            return nil
        }
        preview.update(viewport: .init(), translation: .zero, navigating: false)
        let original = try XCTUnwrap(visibleImage(preview))
        let full = try XCTUnwrap(original.cgImage)
        for degree in stride(from: 0, through: 360, by: 5) {
            let edit = CGAffineTransform(translationX: 32, y: 24)
                .rotated(by: CGFloat(degree) * .pi / 180).translatedBy(x: -32, y: -24)
            preview.update(viewport: .init(), translation: .zero, navigating: false, affine: edit)
            XCTAssertTrue(visibleImage(preview) === original, "Replaced bitmap at \(degree) degrees")
        }
        for horizontal in [true, false] {
            let edit = CGAffineTransform(scaleX: horizontal ? 0.0625 : 1, y: horizontal ? 1 : 0.0625)
            preview.update(viewport: .init(), translation: .zero, navigating: false, affine: edit)
            let filtered = try XCTUnwrap(visibleImage(preview)?.cgImage)
            if horizontal {
                XCTAssertLessThan(filtered.width, full.width)
                XCTAssertEqual(filtered.height, full.height)
            } else {
                XCTAssertLessThan(filtered.height, full.height)
                XCTAssertEqual(filtered.width, full.width)
            }
            preview.update(viewport: .init(), translation: .zero, navigating: false)
            XCTAssertTrue(visibleImage(preview) === original)
        }
        preview.update(viewport: CanvasViewportTransform(zoom: 10), translation: .zero, navigating: true)
        let zoomed = try XCTUnwrap(visibleImage(preview)?.cgImage)
        XCTAssertGreaterThan(zoomed.height, full.height)
    }

    // CH-01, CH-02, CH-03, ER-18, LS-04, LS-05.
    // A closed rectangle cut at bottom then top must split into two independent
    // InkStrokes with distinct bounds/UUIDs and identical original PencilKit data.
    @MainActor
    func testMaskedStrokeSplitProducesIndependentFragments() throws {
        let shape = ShapeObject(
            kind: .rectangle,
            rect: RectD(x: 40, y: 40, width: 120, height: 80),
            strokeColor: .black,
            strokeWidth: 4,
            toolKind: .pen
        )
        var firstCut = shape
        firstCut.erasedPaths = [ErasedMaskPath(points: [Vec2(100, 108), Vec2(100, 132)], radius: 8)]
        let afterFirst = try XCTUnwrap(CanvasInkGeometry.fragments(firstCut))
        XCTAssertEqual(afterFirst.count, 1)
        let onceCut = afterFirst[0]
        let payload = try XCTUnwrap(onceCut.nativeInk)
        let firstDrawing = try PKDrawing(data: payload.data)
        let firstStroke = try XCTUnwrap(firstDrawing.strokes.first)
        let priorMask = try XCTUnwrap(firstStroke.mask?.cgPath)

        // Second cut across the top edge (mirrors RPReplay_Final1797953812.mp4).
        let topCutDoc = CanvasInkGeometry.band([Vec2(100, 28), Vec2(100, 52)], radius: 8)
        var inverse = firstStroke.transform.inverted()
        let topCutLocal = try XCTUnwrap(topCutDoc.copy(using: &inverse))
        let splitMask = priorMask.subtracting(topCutLocal)
        let pieces = CanvasInkGeometry.splitMaskedStroke(
            onceCut,
            stroke: firstStroke,
            transform: firstStroke.transform,
            mask: splitMask
        )
        XCTAssertEqual(pieces.count, 2)
        XCTAssertNotEqual(pieces[0].id, pieces[1].id)
        let ordered = pieces.sorted { $0.bounds.midX < $1.bounds.midX }
        XCTAssertLessThan(ordered[0].bounds.maxX, 100)
        XCTAssertGreaterThan(ordered[1].bounds.minX, 100)

        for piece in ordered {
            let pPayload = try XCTUnwrap(piece.nativeInk)
            let pStroke = try XCTUnwrap(try PKDrawing(data: pPayload.data).strokes.first)
            XCTAssertEqual(pStroke.randomSeed, firstStroke.randomSeed)
            XCTAssertEqual(pStroke.path.count, firstStroke.path.count)
            XCTAssertEqual(pStroke.ink.inkType, firstStroke.ink.inkType)
            XCTAssertEqual(piece.tool, onceCut.tool)
            XCTAssertEqual(piece.baseWidth, onceCut.baseWidth, accuracy: 1e-6)
        }

        let leftProbe = CGPath(ellipseIn: CGRect(x: 34, y: 74, width: 12, height: 12), transform: nil)
        let rightProbe = CGPath(ellipseIn: CGRect(x: 154, y: 74, width: 12, height: 12), transform: nil)
        let topGapProbe = CGPath(ellipseIn: CGRect(x: 98, y: 38, width: 4, height: 4), transform: nil)
        XCTAssertTrue(CanvasInkGeometry.hits(ordered[0], region: leftProbe))
        XCTAssertFalse(CanvasInkGeometry.hits(ordered[1], region: leftProbe))
        XCTAssertTrue(CanvasInkGeometry.hits(ordered[1], region: rightProbe))
        XCTAssertFalse(CanvasInkGeometry.hits(ordered[0], region: rightProbe))
        XCTAssertFalse(CanvasInkGeometry.hits(ordered[0], region: topGapProbe))
        XCTAssertFalse(CanvasInkGeometry.hits(ordered[1], region: topGapProbe))
    }

    // FL-05/10/11/16, ER-08. Sample the actual preview's model layer.
    // This does not observe the display server or live PencilKit tiles.
    @MainActor
    func testFrameSequenceAndDeletedGap() throws {
        let preview = PencilKitMotionPreview(frame: CGRect(x: 0, y: 0, width: 256, height: 256))
        let viewport = CanvasViewportTransform(offset: CGPoint(x: 8, y: 8), zoom: 1.25)
        let base = PKDrawing(strokes: [mark(.pen, x: 12, y: 16)])
        let pieces = PKDrawing(strokes: [mark(.pen, x: 24, y: 96), mark(.pen, x: 120, y: 96)])
        preview.install(base: base, selection: PKDrawing(strokes: [mark(.pen, x: 72, y: 96)]))
        preview.update(viewport: viewport, translation: .zero, navigating: false)
        preview.install(base: nil, selection: pieces)
        var reference: [UInt8]?
        for frame in 0...24 {
            let theta = CGFloat(frame) * .pi / 12
            let scale = 1 + sin(theta) * 0.15
            let edit = CGAffineTransform(translationX: 96, y: 96).rotated(by: theta)
                .scaledBy(x: scale, y: scale).translatedBy(x: -96, y: -96)
            preview.update(viewport: viewport, translation: .zero, navigating: false, affine: edit)
            let context = try XCTUnwrap(CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8,
                bytesPerRow: 1024, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.clear(preview.bounds)
            context.translateBy(x: 0, y: 256)
            context.scaleBy(x: 1, y: -1)
            preview.layer.render(in: context)
            let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            func alpha(_ x: Int, _ y: Int) -> UInt8 { pixels[4 * (256*y + x) + 3] }
            let stationary = (0..<(12*40)).map { alpha(30 + $0 % 40, 22 + $0 / 40) }
            XCTAssertTrue(stationary.contains { $0 > 0 })
            if let previous = reference { XCTAssertEqual(stationary, previous, "Frame \(frame)") }
            else { reference = stationary }
            for x: CGFloat in [48, 96, 144] {
                let p = CGPoint(x: x, y: 96).applying(edit)
                let center = viewport.canvasToView(Vec2(Double(p.x), Double(p.y)))
                var filled = false
                for dy in -3...3 {
                    for dx in -3...3 where alpha(Int(center.x)+dx, Int(center.y)+dy) > 0 { filled = true }
                }
                XCTAssertEqual(filled, x != 96, "Frame \(frame), source x \(x)")
            }
            if frame % 6 == 0 || (testRun?.failureCount ?? 0) > 0 {
                let image = UIImage(cgImage: try XCTUnwrap(context.makeImage()))
                keep(try XCTUnwrap(image.pngData()), name: "frame-\(frame).png", type: "public.png")
            }
        }
    }
}
