import XCTest
import UIKit
import PencilKit
import DocumentModel
import InkEngineMath
@testable import Veritas

// No library writes. XCTest attachments are disposable test documents.
final class CanvasRenderingTests: XCTestCase {
    @MainActor
    func testReorderFollowsDestinationUsingNewPageHeights() throws {
        let tall = VeritasPage(index: 0, width: 700, height: 1100)
        let short = VeritasPage(index: 1, width: 700, height: 600)
        let last = VeritasPage(index: 2, width: 700, height: 900)
        let offset = try XCTUnwrap(PageManagerDrawer.destinationOffset(
            pages: [short, tall, last], index: 1, zoom: 1.5, height: 800))
        XCTAssertEqual(offset, 76 - (600 + VeritasPageLayout.gap) * 1.5, accuracy: 0.001)
        XCTAssertNil(PageManagerDrawer.destinationOffset(pages: [], index: 0, zoom: 1, height: 800))
    }

    @MainActor
    func testPageSwapPublishesInkWithoutZoomOrReopen() throws {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: "nativeNoteCanvas")
        defaults.set(true, forKey: "nativeNoteCanvas")
        defer {
            if let previous { defaults.set(previous, forKey: "nativeNoteCanvas") }
            else { defaults.removeObject(forKey: "nativeNoteCanvas") }
        }
        let host = InkCanvasView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let index = SpatialStrokeIndex()
        host.spatialIndex = index
        host.layoutMode = .seamless
        let viewport = CanvasViewportTransform(offset: .zero, zoom: 1)
        let renderer = try XCTUnwrap(host.renderer)
        renderer.viewport = viewport
        var pages = (0...1).map { VeritasPage(index: $0, width: 612, height: 792) }
        let strideY = 792.0 + VeritasPageLayout.gap
        let path = mark(.pencil, x: 20, y: 50)
        let original = try XCTUnwrap(PencilKitStrokeBridge.convert(path, viewport: viewport,
            template: InkStroke(tool: .pencil, baseWidth: 6, segments: [])))
        var strokes = [original]
        index.rebuild(from: strokes)
        host.updateWritingSurface(documentID: UUID())
        let canvas = try XCTUnwrap(host.subviews.compactMap { $0 as? PKCanvasView }.first)
        let initial = try XCTUnwrap(canvas.drawing.strokes.first)
        let point = try XCTUnwrap(initial.path.first).location
        let initialOffsetY = canvas.contentOffset.y
        let startY = point.applying(initial.transform).y - initialOffsetY
        for destination in [1, 0, 1, 0] {
            pages.swapAt(0, 1)
            for i in pages.indices { pages[i].index = i }
            PageManagerDrawer.remapInk(&strokes) { old in
                (index: destination, delta: Double(destination - old) * strideY)
            }
            index.rebuild(from: strokes)
            host.applyPageReorder(pages: pages, index: index, viewport: viewport)
            XCTAssertTrue(canvas.superview === host)
            XCTAssertEqual(renderer.viewport.zoom, 1)
            XCTAssertEqual(strokes[0].nativeInk?.data, original.nativeInk?.data)
            if destination == 1 {
                // The second page lies beyond this pane's prefetched window.
                XCTAssertTrue(canvas.drawing.strokes.isEmpty)
            } else {
                XCTAssertEqual(canvas.drawing.strokes.count, 1)
                let returned = try XCTUnwrap(canvas.drawing.strokes.first)
                XCTAssertEqual(returned.randomSeed, initial.randomSeed)
                let y = try XCTUnwrap(returned.path.first).location.applying(returned.transform).y
                XCTAssertEqual(y - canvas.contentOffset.y, startY, accuracy: 0.01)
            }
        }

        // Both pages now fit. The visible count, IDs and archive stay identical.
        let overview = CanvasViewportTransform(offset: .zero, zoom: 0.15)
        // At 15% the same native region still contains both pages. UIKit
        // aligns fractional scroll offsets to the display grid. Measure that
        // independently of the tested canvas, including on detached simulators.
        let reference = UIScrollView(frame: host.bounds)
        reference.contentInsetAdjustmentBehavior = .never
        reference.contentSize = canvas.contentSize
        reference.contentOffset = CGPoint(x: 0, y: initialOffsetY * overview.zoom)
        for destination in [0, 1, 0] {
            if destination != strokes[0].pageIndex {
                pages.swapAt(0, 1)
                for i in pages.indices { pages[i].index = i }
                PageManagerDrawer.remapInk(&strokes) { old in
                    (index: destination, delta: Double(destination - old) * strideY)
                }
                index.rebuild(from: strokes)
            }
            host.applyPageReorder(pages: pages, index: index, viewport: overview)
            XCTAssertEqual(canvas.drawing.strokes.count, 1)
            let visible = try XCTUnwrap(canvas.drawing.strokes.first)
            let y = try XCTUnwrap(visible.path.first).location.applying(visible.transform).y
            let expected = startY + CGFloat(Double(destination) * strideY)
            XCTAssertEqual(renderer.viewport.offset.y, 0, accuracy: 0.01)
            XCTAssertEqual(canvas.zoomScale, overview.zoom, accuracy: 0.0001)
            XCTAssertEqual(y - initialOffsetY, expected, accuracy: 0.01)
            XCTAssertEqual(canvas.contentOffset.y, reference.contentOffset.y, accuracy: 0.01)
            XCTAssertEqual(y * canvas.zoomScale - canvas.contentOffset.y,
                           (expected + initialOffsetY) * overview.zoom - reference.contentOffset.y,
                           accuracy: 0.01)
            XCTAssertEqual(visible.randomSeed, initial.randomSeed)
        }
    }

    @MainActor
    func testReaderPencilShapeHasVisibleGraphite() throws {
        let frame = CGRect(x: 10, y: 10, width: 160, height: 110)
        var shape = ShapeObject(kind: .rectangle, rect: RectD(x: 10, y: 10, width: 160, height: 110),
                                strokeColor: .black, strokeWidth: 6, toolKind: .pencil)
        shape.snappedInk = ShapeObject.SnappedInk()
        let image = UIGraphicsImageRenderer(size: CGSize(width: 190, height: 140)).image { ctx in
            XCTAssertTrue(SnappedInkRenderer.paintReaderPencil(CGPath(rect: frame, transform: nil),
                          shape: shape, color: .black, in: ctx.cgContext))
        }
        XCTAssertTrue(SnappedInkRenderer.hasCoverage(try XCTUnwrap(image.cgImage)))
    }

    @MainActor
    func testBuild211NativeReaderForwardsPencilInk() throws {
        var doc = VeritasDocument(title: "Reader")
        doc.pages = [VeritasPage(index: 0, width: 220, height: 200)]
        let path = mark(.pencil, x: 20, y: 50)
        let ink = try XCTUnwrap(PencilKitStrokeBridge.convert(path, viewport: CanvasViewportTransform(),
            template: InkStroke(tool: .pencil, baseWidth: 6, segments: [])))
        doc.strokes = [ink]
        var seen = [UUID]()
        let pdf = PDFAndExportManager.renderSingleNativePagePDFData(pageIndex: 0, in: doc,
            assetDirectory: FileManager.default.temporaryDirectory, readerInk: { _, batch, _, _ in
                seen.append(contentsOf: batch.map(\.id))
                return true
            })
        XCTAssertFalse(pdf.isEmpty)
        XCTAssertEqual(seen, [ink.id])
    }

    @MainActor
    func testBuild211PinEditorFitsPane() {
        for size in [CGSize(width: 1210, height: 834), CGSize(width: 280, height: 380)] {
            for position in [CGPoint.zero, CGPoint(x: size.width, y: size.height), CGPoint(x: 624, y: 656)] {
                for expanded in [false, true] {
                    let card = PinCardLayout.frame(in: size, around: position, expanded: expanded)
                    XCTAssertTrue(CGRect(origin: .zero, size: size).contains(card))
                    XCTAssertLessThanOrEqual(card.maxY, size.height - 16)
                    XCTAssertGreaterThanOrEqual(card.minY, 62)
                }
            }
        }
    }

    @MainActor
    func testBuild211ClosedLassoSelectsPresentObjects() throws {
        let start = Vec2(10, 10)
        let region = CanvasInkGeometry.lassoRegion([start, Vec2(110, 10), Vec2(110, 110),
            Vec2(10, 110), start, start])
        let rect = RectD(x: 20, y: 20, width: 60, height: 60)
        let shape = ShapeObject(kind: .rectangle, rect: rect, strokeColor: .black, strokeWidth: 4)
        XCTAssertTrue(CanvasInkGeometry.hits(shape, region: region))
        XCTAssertFalse(CanvasInkGeometry.rotated(rect, angle: 0).intersection(region, using: .winding).isEmpty)
        let path = mark(.applePen, x: 20, y: 50)
        var ink = try XCTUnwrap(PencilKitStrokeBridge.convert(path, viewport: CanvasViewportTransform(),
            template: InkStroke(tool: .applePen, baseWidth: 6, segments: [])))
        XCTAssertTrue(CanvasInkGeometry.hits(ink, region: region))
        XCTAssertFalse(CanvasInkGeometry.hits(ink, region: CanvasInkGeometry.band([Vec2(20, 100)], radius: 2)))
        XCTAssertNil(CanvasInkGeometry.snapConnector([ink]))
        ink.nativeInk?.snapID = UUID()
        ink.nativeInk?.snapCount = 1
        let connector = try XCTUnwrap(CanvasInkGeometry.snapConnector([ink], measured: true))
        XCTAssertEqual(connector.kind, .connector)
        XCTAssertEqual(connector.id, ink.id)
        XCTAssertNotNil(connector.snappedInk)
        ink.nativeInk?.snapCount = 2
        XCTAssertNil(CanvasInkGeometry.snapConnector([ink]))
    }

    @MainActor
    func testBuild210TextScaleAndFixedPin() throws {
        let base = RectD(x: 10, y: 20, width: 100, height: 50)
        let box = NoteTextBox(rect: base, text: "Veritas", fontSize: 14)
        var doc = VeritasDocument(title: "Transform")
        doc.textBoxes = [box]
        let pin = VeritasPinObject(title: "Pin", showTitle: false, iconName: "pin.fill",
            color: .black, position: Vec2(120, 150), zoomLock: false, savedZoom: 1, pageIndex: 0)
        doc.pins = [pin]
        var snapshot = CanvasSelectionTransforms.ScaleSnapshot()
        snapshot.textBoxes = [box]
        snapshot.pins = [pin]
        CanvasSelectionTransforms.applyScale(snapshot, scaleX: 2, scaleY: 2, anchor: .zero, into: &doc)
        XCTAssertEqual(doc.textBoxes.first?.fontSize, 28)
        CanvasSelectionTransforms.applyScale(snapshot, scaleX: 0.5, scaleY: 0.5, anchor: .zero, into: &doc)
        XCTAssertEqual(doc.textBoxes.first?.fontSize, 7)
        XCTAssertTrue(CanvasSelectionTransforms.insertVerticalSpace(in: &doc, lineY: 0, deltaY: 80))
        XCTAssertEqual(doc.pins.first?.position, pin.position)
    }

    @MainActor
    func testBuild210OnlySkipDisjointMarkerReordering() throws {
        @MainActor func entry(_ path: PKStroke, _ tool: InkToolKind) throws -> PencilKitDisplay.Entry {
            let ink = try XCTUnwrap(PencilKitStrokeBridge.convert(path, viewport: CanvasViewportTransform(),
                template: InkStroke(tool: tool, baseWidth: 6, segments: [])))
            return .init(id: ink.id, payload: try XCTUnwrap(ink.nativeInk), transform: .identity,
                         color: .black, width: 6, tool: tool, movesWithLasso: false)
        }
        let pen = mark(.applePen, x: 20, y: 50)
        let ink = try entry(pen, .applePen)
        let lower = mark(.applePen, x: 20, y: 250)
        let second = try entry(lower, .applePen)
        let between = mark(.highlighter, x: 20, y: 150)
        let middle = try entry(between, .highlighter)
        XCTAssertTrue(NativeNoteCanvas.equivalentOrder([ink, second, middle], [middle, ink, second],
                                                       paths: [pen, lower, between]))
        for y: CGFloat in [50, 250] {
            let marker = mark(.highlighter, x: 20, y: y)
            let stripe = try entry(marker, .highlighter)
            XCTAssertEqual(NativeNoteCanvas.equivalentOrder([ink, stripe], [stripe, ink], paths: [pen, marker]),
                           y == 250)
        }
    }

    @MainActor
    func testBuild210LineNormalScalePersists() throws {
        let original = mark(.applePen, x: 10, y: 50)
        var ink = try XCTUnwrap(PencilKitStrokeBridge.convert(original, viewport: CanvasViewportTransform(),
            template: InkStroke(tool: .applePen, baseWidth: 5, segments: [])))
        ink.nativeInk?.snapID = UUID()
        ink.nativeInk?.snapCount = 1
        let matrix = CGAffineTransform(a: 1, b: 0, c: 0, d: 3, tx: 0, ty: -100)
        let payload = try XCTUnwrap(CanvasInkGeometry.resizedSnap(ink, segments: ink.segments, by: matrix))
        let saved = try JSONDecoder().decode(NativeInkPayload.self, from: JSONEncoder().encode(payload))
        XCTAssertEqual(saved.snapID, ink.nativeInk?.snapID)
        let drawing = try PKDrawing(data: saved.data)
        let line = try XCTUnwrap(drawing.strokes.first)
        XCTAssertEqual(line.transform.d, 3, accuracy: 0.001)
        XCTAssertEqual(line.transform.ty, -100, accuracy: 0.001)
        let placement = try XCTUnwrap(NativeInkPlacement(saved, segments: ink.segments))
        XCTAssertEqual(placement.d, 1, accuracy: 0.001)
    }

    @MainActor
    func testBuild210ClosedSymbolsKeepContourAndText() throws {
        let rect = CGRect(x: 10, y: 20, width: 180, height: 110)
        for kind in [GeometricShapeKind.cloud, .speechBubble] {
            let outline = CanvasInkGeometry.symbolPath(kind, in: rect)
            XCTAssertEqual(outline.boundingBoxOfPath.width, rect.width, accuracy: 0.01)
            XCTAssertEqual(outline.boundingBoxOfPath.height, rect.height, accuracy: 0.01)
            XCTAssertTrue(outline.contains(CGPoint(x: rect.midX, y: rect.midY)))
            let shape = ShapeObject(kind: kind, rect: CanvasInkGeometry.rect(rect),
                                    strokeColor: .black, strokeWidth: 2)
            XCTAssertTrue(shape.canStartChain)
            XCTAssertTrue(shape.canHoldShapeLabelText)
            XCTAssertEqual(try JSONDecoder().decode(ShapeObject.self, from: JSONEncoder().encode(shape)).kind, kind)
        }
    }

    @MainActor
    func testNativeEraseReceiptCannotOutliveItsDocumentOrUndo() {
        let index = SpatialStrokeIndex()
        let receipt = NativeNoteCanvas.EraseReceipt(revision: index.revision, mode: .partial,
                                                    index: ObjectIdentifier(index))
        XCTAssertTrue(receipt.accepts(index))
        XCTAssertFalse(receipt.accepts(SpatialStrokeIndex()))
        index.rebuild(from: [])
        XCTAssertFalse(receipt.accepts(index))
    }

    @MainActor
    func testLateEraseSurvivesPenSwitchAndStopsAtHistory() throws {
        let host = InkCanvasView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let index = SpatialStrokeIndex()
        host.spatialIndex = index
        host.layoutMode = .whiteboard
        host.activeTool = .eraser
        host.eraserMode = .whole
        let path = mark(.pencil, x: 20, y: 40)
        let original = try XCTUnwrap(PencilKitStrokeBridge.convert(path, viewport: CanvasViewportTransform(),
            template: InkStroke(tool: .pencil, baseWidth: 6, segments: [])))
        index.insert(original)
        let pane = NativeNoteCanvas(host: host)
        defer { pane.detach(finishing: false) }
        pane.setInputEnabled(true)
        let canvas = pane.canvas
        XCTAssertEqual(canvas.drawing.strokes.count, 1)
        pane.canvasViewDidBeginUsingTool(canvas)
        pane.canvasViewDidEndUsingTool(canvas)
        host.activeTool = .applePen
        pane.setInputEnabled(true)
        canvas.drawing = PKDrawing()
        pane.canvasViewDrawingDidChange(canvas)
        XCTAssertNil(index.stroke(for: original.id))
        XCTAssertTrue(canvas.drawing.strokes.isEmpty)
        index.insert(original)
        pane.refreshHistory()
        XCTAssertEqual(canvas.drawing.strokes.count, 1)
        pane.canvasViewDrawingDidChange(canvas)
        XCTAssertNotNil(index.stroke(for: original.id))
    }

    @MainActor
    func testNativeSnapReloadAndSingleIslandCut() throws {
        let corners = [CGPoint(x: 20, y: 20), CGPoint(x: 200, y: 20),
                       CGPoint(x: 200, y: 120), CGPoint(x: 20, y: 120), CGPoint(x: 20, y: 20)]
        let points = corners.enumerated().map { i, p in
            PKStrokePoint(location: p, timeOffset: Double(i) / 60, size: CGSize(width: 5, height: 5),
                          opacity: 1, force: 0.6, azimuth: 0.5, altitude: 1)
        }
        let path = PKStroke(ink: PKInk(.pencil, color: .black),
                            path: PKStrokePath(controlPoints: points, creationDate: Date()))
        let segments = zip(corners, corners.dropFirst()).map { a, b -> CubicInkSegment in
            let p = Vec2(Double(a.x), Double(a.y)), q = Vec2(Double(b.x), Double(b.y))
            return CubicInkSegment(p0: p, cp1: p, cp2: q, p1: q, width0: 5, width1: 5)
        }
        var ink = InkStroke(tool: .pencil, baseWidth: 5, segments: segments)
        ink.nativeInk = NativeInkPayload(data: PKDrawing(strokes: [path]).dataRepresentation(),
                                         width: 5, segments: segments)
        XCTAssertNil(CanvasInkGeometry.snapNode(ink))
        ink.nativeInk?.snapID = UUID()
        ink.nativeInk?.snapCount = 1
        let saved = try JSONDecoder().decode(InkStroke.self, from: JSONEncoder().encode(ink))
        let node = try XCTUnwrap(CanvasInkGeometry.snapNode(saved, measured: true))
        XCTAssertTrue(node.canStartChain)
        XCTAssertEqual(node.id, ink.id)
        XCTAssertNotNil(node.snappedInk?.pencilTemplates)
        XCTAssertGreaterThanOrEqual(node.customVertices?.count ?? 0, 3)
        let mask = CGPath(rect: CGRect(x: 5, y: 5, width: 65, height: 140), transform: nil)
        let pieces = CanvasInkGeometry.splitMaskedStroke(saved, stroke: path, transform: .identity, mask: mask)
        XCTAssertEqual(pieces.count, 1)
        let piece = try XCTUnwrap(pieces.first)
        XCTAssertNil(piece.nativeInk?.snapID)
        XCTAssertNil(CanvasInkGeometry.snapNode(piece))
        XCTAssertLessThan(piece.bounds.maxX, 100)
        XCTAssertLessThanOrEqual(CanvasInkGeometry.visibleBounds(piece).maxX, 70.001)
    }

    @MainActor
    func testNativePaneRetainsCanvasForObjectsSelectionAndGuides() throws {
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: "nativeNoteCanvas")
        defaults.set(true, forKey: "nativeNoteCanvas")
        defer {
            if let previous { defaults.set(previous, forKey: "nativeNoteCanvas") }
            else { defaults.removeObject(forKey: "nativeNoteCanvas") }
        }
        let host = InkCanvasView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        host.spatialIndex = SpatialStrokeIndex()
        let documentID = UUID()
        host.updateWritingSurface(documentID: documentID)
        let canvas = try XCTUnwrap(host.subviews.compactMap { $0 as? PKCanvasView }.first)
        for tool in ActiveEditorTool.allCases {
            host.activeTool = tool
            let draws = tool == .eraser || InkToolKind(rawValue: tool.rawValue) != nil
            host.updateWritingSurface(documentID: documentID)
            XCTAssertTrue(canvas.superview === host)
            XCTAssertEqual(canvas.isUserInteractionEnabled, draws)
        }
        host.activeTool = .pencil
        host.activeCompassGeometry = ActiveCompassGeometry(center: Vec2(100, 100), radius: 60, snapThresholdCanvas: 5)
        host.updateWritingSurface(documentID: documentID)
        XCTAssertTrue(canvas.superview === host)
        XCTAssertNotNil(host.inkGuide(at: Vec2(160, 100)))
        XCTAssertNil(host.inkGuide(at: Vec2(100, 100)))
        host.activeCompassGeometry = nil
        host.activeRulerGeometry = ActiveRulerGeometry(edgeAStart: Vec2(0, 50), edgeAEnd: Vec2(200, 50),
            edgeBStart: Vec2(0, 100), edgeBEnd: Vec2(200, 100), snapThresholdCanvas: 5)
        host.updateWritingSurface(documentID: documentID)
        XCTAssertTrue(canvas.superview === host)
        XCTAssertNotNil(host.inkGuide(at: Vec2(80, 50)))
        host.activeRulerGeometry = nil
        host.updateWritingSurface(documentID: documentID)
        XCTAssertTrue(canvas.superview === host)
        XCTAssertNil(canvas.mask)
    }

    @MainActor
    func testEditorKeepsVisibleCanvasAcrossEraserAndPan() {
        let host = InkCanvasView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let pane = NativeNoteCanvas(host: host)
        defer { pane.detach(finishing: false) }
        host.activeTool = .pencil
        pane.setInputEnabled(true)
        let canvas = pane.canvas
        XCTAssertTrue(canvas.superview === host)
        XCTAssertEqual((canvas.tool as? PKInkingTool)?.inkType, .pencil)
        host.activeTool = .eraser
        host.eraserTiltToSize = true
        host.eraserMode = .partial
        pane.setInputEnabled(true)
        XCTAssertEqual((canvas.tool as? PKEraserTool)?.eraserType, .bitmap)
        XCTAssertFalse(canvas.parentHandlesHover)
        XCTAssertNil(canvas.mask)
        host.eraserTiltToSize = false
        pane.setInputEnabled(true)
        XCTAssertEqual((canvas.tool as? PKEraserTool)?.eraserType, .fixedWidthBitmap)
        host.eraserMode = .whole
        pane.setInputEnabled(true)
        XCTAssertEqual((canvas.tool as? PKEraserTool)?.eraserType, .vector)
        host.activeTool = .pan
        pane.setInputEnabled(false)
        XCTAssertFalse(canvas.isUserInteractionEnabled)
        host.activeTool = .fountain
        pane.setInputEnabled(true)
        XCTAssertTrue(canvas === pane.canvas)
        XCTAssertFalse(canvas.isHidden)
        XCTAssertNil(canvas.mask)
        XCTAssertEqual((canvas.tool as? PKInkingTool)?.inkType, .fountainPen)
    }

    // PF-15, ER-01. Pasted paths share their time and texture seed.
    @MainActor
    func testNativeNoteEraseIdentifiesMovedCopyAndRejectsForeignInk() {
        let a = mark(.pencil, x: 36, y: 80)
        var copy = a
        copy.transform = CGAffineTransform(translationX: 0, y: 100)
        let before = [a, copy]
        XCTAssertEqual(NativeNoteCanvas.eraseParents(before: before, after: [copy]), [1])
        XCTAssertEqual(NativeNoteCanvas.eraseParents(before: before, after: [a]), [0])
        XCTAssertEqual(NativeNoteCanvas.eraseParents(before: before, after: []), [])
        let cut = PKStroke(ink: copy.ink, path: copy.path, transform: copy.transform,
            mask: UIBezierPath(rect: CGRect(x: 40, y: 60, width: 20, height: 40)), randomSeed: copy.randomSeed)
        XCTAssertFalse(NativeNoteCanvas.samePath(copy, cut))
        XCTAssertEqual(NativeNoteCanvas.eraseParents(before: before, after: [a, cut]), [0, 1])
        let foreign = mark(.pencil, x: 700, y: 420)
        XCTAssertNil(NativeNoteCanvas.eraseParents(before: before, after: [foreign]))
        XCTAssertNil(NativeNoteCanvas.eraseParents(before: [copy, copy], after: [cut]))
    }

    // PF-15, NV-04, NV-05. Do not rebase during ordinary motion.
    @MainActor
    func testNativeWhiteboardScrollRegionAndZoomRoundTrip() {
        let visible = CGRect(x: -800, y: -200, width: 1280, height: 720)
        let region = NativeNoteCanvas.scrollRegion(visible: visible, previous: .null)
        XCTAssertEqual(NativeNoteCanvas.scrollRegion(visible: visible.offsetBy(dx: 80, dy: 20),
                                                     previous: region), region)
        let distant = visible.offsetBy(dx: -50000, dy: 90000)
        let rebased = NativeNoteCanvas.scrollRegion(visible: distant, previous: region)
        XCTAssertTrue(rebased.contains(distant))
        XCTAssertNotEqual(region, rebased)
        for zoom in [CGFloat(0.12), 1, 2.17, 10] {
            let v = CanvasViewportTransform(offset: CGPoint(x: -distant.minX * zoom, y: -distant.minY * zoom),
                                            zoom: zoom)
            let offset = NativeNoteCanvas.scrollOffset(region: rebased, viewport: v)
            let point = CGPoint(x: distant.midX, y: distant.midY)
            let view = point.applying(v.inkTransform)
            XCTAssertEqual((point.x - rebased.minX) * zoom - offset.x, view.x, accuracy: 0.000001)
            XCTAssertEqual((point.y - rebased.minY) * zoom - offset.y, view.y, accuracy: 0.000001)
        }
    }

    // AR-01, ER-05, LS-01. Neither drag tool may replay the down point
    // after moving away. The next real sample must be accepted immediately.
    @MainActor
    func testCursorResumeAfterDragTapAndClosedLoop() {
        var contact = InkCanvasView.PencilCursorContact()
        let start = CGPoint(x: 64, y: 128)
        let finish = CGPoint(x: 325, y: 410)
        contact.record(start, began: true)
        contact.record(finish, began: false)
        XCTAssertFalse(contact.accepts(CGPoint(x: 64.1, y: 128.1), scale: 2))
        XCTAssertTrue(contact.replaysOrigin(start, scale: 2))
        XCTAssertFalse(contact.accepts(start, scale: 2))
        XCTAssertTrue(contact.accepts(finish, scale: 2))
        XCTAssertTrue(contact.accepts(start, scale: 2))
        contact.record(start, began: true)
        XCTAssertTrue(contact.accepts(start, scale: 2))
        contact.record(start, began: true)
        contact.record(finish, began: false)
        contact.record(start, began: false)
        XCTAssertTrue(contact.accepts(start, scale: 2))
        contact.record(start, began: true)
        contact.record(finish, began: false)
        XCTAssertTrue(contact.accepts(finish, scale: 2))
    }

    // FL-15, SH-01. With no previous writing batch the first shape has
    // no replacement raster. Its revision must still end the handoff.
    @MainActor
    func testFirstPencilSnapCompletesWithoutPriorInk() {
        let preview = PencilKitMotionPreview(frame: CGRect(x: 0, y: 0, width: 256, height: 256))
        let pane = UIView(frame: preview.bounds)
        let original = PKCanvasView(frame: pane.bounds)
        pane.addSubview(preview)
        pane.addSubview(original)
        let revision = UUID()
        preview.expectShapeInk(revision: revision)
        preview.keepSnapUntilPresentation(original)
        XCTAssertFalse(original.isUserInteractionEnabled)
        XCTAssertFalse(preview.presentShapeInk(revision: UUID()))
        XCTAssertTrue(preview.awaitingShapes)
        XCTAssertTrue(original.superview === pane)
        XCTAssertFalse(original.isHidden)
        XCTAssertEqual(original.alpha, 1)
        XCTAssertFalse(preview.presentShapeInk(revision: revision))
        XCTAssertNil(original.superview)
        XCTAssertFalse(preview.awaitingShapes)
        XCTAssertNil(preview.stationaryRaster)
    }

    // AR-01, ER-04, ER-05. A motionless Pencil is still in contact even if
    // the gesture has no samples. After lift, the recognizer can lag behind.
    @MainActor
    func testHoverRequiresContactRelease() {
        for phase in [UITouch.Phase.began, .moved, .stationary] {
            XCTAssertFalse(PencilKitWritingSurface.contactFinished(
                phase: phase, attached: true, state: .possible, touches: 0))
        }
        for phase in [UITouch.Phase.ended, .cancelled] {
            XCTAssertTrue(PencilKitWritingSurface.contactFinished(
                phase: phase, attached: true, state: .changed, touches: 1))
        }
        XCTAssertTrue(PencilKitWritingSurface.contactFinished(
            phase: .stationary, attached: false, state: .changed, touches: 1))
        XCTAssertFalse(PencilKitWritingSurface.contactFinished(
            phase: nil, attached: false, state: .changed, touches: 1))
        XCTAssertTrue(PencilKitWritingSurface.contactFinished(
            phase: nil, attached: false, state: .changed, touches: 0))
    }

    // FL-11, FL-14, FL-16, ER-16. While SwiftUI still owns the original
    // outline the native layer must not paint another copy of its edges.
    @MainActor
    func testShapeInkWaitsForMatchingPaneUpdate() throws {
        let preview = PencilKitMotionPreview(frame: CGRect(x: 0, y: 0, width: 256, height: 256))
        let fragment = mark(.pencil, x: 40, y: 90)
        let drawing = PKDrawing(strokes: [fragment])
        @MainActor func update() {
            preview.update(viewport: .init(), translation: .zero, navigating: false)
        }
        let cut = UUID(), undo = UUID(), redo = UUID()
        preview.expectShapeInk(revision: cut)
        preview.install(base: drawing, selection: nil)
        update()
        XCTAssertNil(preview.stationaryRaster)
        XCTAssertFalse(preview.presentShapeInk(revision: UUID()))
        XCTAssertTrue(preview.presentShapeInk(revision: cut))
        update()
        let visible = try XCTUnwrap(preview.stationaryRaster)
        XCTAssertTrue(visible.region.intersects(fragment.renderBounds))

        preview.expectShapeInk(revision: undo)
        preview.install(base: PKDrawing(), selection: nil)
        update()
        XCTAssertTrue(try XCTUnwrap(preview.stationaryRaster).image === visible.image)
        XCTAssertTrue(preview.presentShapeInk(revision: undo))
        update()
        XCTAssertNil(preview.stationaryRaster)

        // A superseded redo must never flash the fragment over the shape,
        // even if the replacement arrives after the old view update.
        preview.expectShapeInk(revision: redo)
        preview.install(base: drawing, selection: nil)
        let latest = UUID()
        preview.expectShapeInk(revision: latest)
        XCTAssertFalse(preview.presentShapeInk(revision: redo))
        preview.install(base: PKDrawing(), selection: nil)
        XCTAssertTrue(preview.presentShapeInk(revision: latest))
        XCTAssertFalse(preview.presentShapeInk(revision: redo))
        update()
        XCTAssertNil(preview.stationaryRaster)
        XCTAssertFalse(preview.awaitingShapes)
    }

    // AR-04 through AR-08. A squeeze may end after hover moved or stopped.
    @MainActor
    func testArchUsesLatestLocalEvidence() {
        let pane = CGRect(x: 0, y: 0, width: 360, height: 600)
        let start = CGPoint(x: 110, y: 150)
        let end = CGPoint(x: 315, y: 525)
        let outside = CGPoint(x: 370, y: 155)
        let live = InkCanvasView.squeezePoint(pose: start, live: end, updated: nil,
                                              start: start, recent: start, bounds: pane)
        XCTAssertEqual(live, end)
        let interrupted = InkCanvasView.squeezePoint(pose: nil, live: nil, updated: end,
                                                     start: start, recent: start, bounds: pane)
        XCTAssertEqual(interrupted, end)
        let paused = InkCanvasView.squeezePoint(pose: outside, live: .zero, updated: nil,
                                                start: start, recent: end, bounds: pane)
        XCTAssertEqual(paused, start)
        let invalid = InkCanvasView.squeezePoint(pose: nil, live: outside, updated: nil,
                                                 start: nil, recent: .zero, bounds: pane)
        XCTAssertNil(invalid)
    }

    // FL-05/06/14/16, CH-02. Removing an early stroke and appending its
    // masked fragment must preserve intervening strokes and their display.
    @MainActor
    func testAppendedPencilFragmentPreservesStationaryInk() throws {
        let preview = PencilKitMotionPreview(frame: CGRect(x: 0, y: 0, width: 256, height: 256))
        let original = mark(.pencil, x: 12, y: 22)
        let control = mark(.pen, x: 168, y: 135)
        let cut = PKStroke(ink: original.ink, path: original.path, transform: .identity,
            mask: UIBezierPath(rect: CGRect(x: 34, y: 10, width: 36, height: 24)), randomSeed: original.randomSeed)
        @MainActor func key(_ stroke: PKStroke, tool: InkToolKind) throws -> PencilKitDisplay.Entry {
            let template = InkStroke(tool: tool, baseWidth: 6, segments: [])
            let ink = try XCTUnwrap(PencilKitStrokeBridge.convert(stroke, viewport: .init(), template: template))
            var payload = try XCTUnwrap(ink.nativeInk)
            if tool == .pencil { payload.guidedPencil = true }
            return PencilKitDisplay.Entry(id: UUID(), payload: payload, transform: .identity,
                color: .black, width: 6, tool: tool, movesWithLasso: false)
        }
        let a = try key(original, tool: .pencil)
        let b = try key(control, tool: .pen)
        let c = try key(cut, tool: .pencil)
        for step in 0...3 {
            let erased = step % 2 == 1
            preview.install(base: PKDrawing(strokes: erased ? [control, cut] : [original, control]),
                            selection: nil, preserveEraseGrid: true, entries: erased ? [b, c] : [a, b])
            preview.update(viewport: .init(), translation: .zero, navigating: false)
            if step > 0 {
                let changed = try XCTUnwrap(preview.stationaryDamage)
                XCTAssertFalse(changed.intersects(control.renderBounds))
            }
            let before = try XCTUnwrap(preview.stationaryRaster)
            for i in 1...12 {
                let offset = CGPoint(x: CGFloat(i) / 4, y: CGFloat(i) / 8)
                preview.update(viewport: .init(offset: offset, zoom: i == 12 ? 2.2 : 1.05), translation: .zero, navigating: true)
                let during = try XCTUnwrap(preview.stationaryRaster)
                XCTAssertTrue(before.image === during.image, "Covered pan should carry the current raster")
            }
            preview.update(viewport: .init(), translation: .zero, navigating: false)
        }
        // Changing paint order cannot reuse an unchanged drawing by ID alone.
        preview.install(base: PKDrawing(strokes: [cut, control]), selection: nil,
                        preserveEraseGrid: true, entries: [c, b])
        preview.update(viewport: .init(), translation: .zero, navigating: false)
        XCTAssertNil(preview.stationaryDamage)
    }

    // EL-11. Group expansion, stale handles and Insert Space must respect a lock.
    @MainActor
    func testMediaLockExcludesGroupTransforms() {
        let group = UUID()
        let box = RectD(x: 20, y: 40, width: 80, height: 60)
        var doc = VeritasDocument()
        var image = VeritasImageObject(assetFilename: "fixture.png", rect: box, groupID: group)
        image.isLocked = true
        let card = MediaEmbedObject(kind: .videoFile, title: "Fixture", rect: box, isLocked: true, groupID: group)
        doc.images = [image]
        doc.mediaEmbeds = [card]
        let selection = CanvasSelectionSets(images: [image.id], mediaEmbeds: [card.id])
        XCTAssertTrue(CanvasSelectionTransforms.selectionForGroupIDs([group], in: doc).isEmpty)
        XCTAssertTrue(CanvasSelectionTransforms.captureScaleSnapshot(of: doc, selection: selection).isEmpty)
        CanvasSelectionTransforms.insertVerticalSpace(in: &doc, lineY: 0, deltaY: 40)
        XCTAssertEqual(doc.images.first, image)
        XCTAssertEqual(doc.mediaEmbeds.first, card)
        doc.images[0].isLocked = false
        doc.mediaEmbeds[0].isLocked = false
        XCTAssertEqual(CanvasSelectionTransforms.selectionForGroupIDs([group], in: doc), selection)
    }

    // CH-08. No attraction to a target body or the old 14-point halo.
    @MainActor
    func testArrowEndpointRequiresContact() throws {
        let box = RectD(x: 40, y: 40, width: 120, height: 80)
        let target = ShapeObject(kind: .rectangle, rect: box, strokeColor: .black, strokeWidth: 2)
        let arrow = ShapeObject(kind: .arrow, rect: box, strokeColor: .black, strokeWidth: 2)
        var doc = VeritasDocument()
        doc.shapes = [target, arrow]
        @MainActor func hit(_ x: Double) -> UniversalConnectorHelper.SnapCandidate? {
            UniversalConnectorHelper.findSnapCandidate(at: Vec2(x, 61), in: doc,
                excludingShapeID: arrow.id, edgeSnapRadius: 1)
        }
        XCTAssertNil(hit(90))
        XCTAssertNil(hit(37))
        XCTAssertEqual(try XCTUnwrap(hit(39)).snappedPoint, Vec2(40, 61))
        doc.shapes.removeFirst()
        doc.images = [VeritasImageObject(assetFilename: "fixture.png", rect: box)]
        XCTAssertNil(hit(90))
        let edge = try XCTUnwrap(hit(40))
        XCTAssertEqual(UniversalConnectorHelper.resolveEndpoint(edge.attachment, towards: nil, in: doc), Vec2(40, 61))
    }

    // CH-01, CH-02. A separate head must not force the shaft through resampling.
    @MainActor
    func testCutArrowPreservesMaskedNativePaths() throws {
        let arrow = ShapeObject(kind: .arrow, rect: RectD(x: 20, y: 35, width: 160, height: 30),
            strokeColor: .black, strokeWidth: 4, lineStart: Vec2(20, 50), lineEnd: Vec2(180, 50),
            erasedPaths: [ErasedMaskPath(points: [Vec2(90, 25), Vec2(90, 75)], radius: 8)])
        let pieces = try XCTUnwrap(CanvasInkGeometry.fragments(arrow))
        XCTAssertGreaterThanOrEqual(pieces.count, 3)
        XCTAssertEqual(Set(pieces.map(\.id)).count, pieces.count)
        let gap = CGPath(rect: CGRect(x: 88, y: 48, width: 4, height: 4), transform: nil)
        for piece in pieces {
            let payload = try XCTUnwrap(piece.nativeInk)
            let archive = try PKDrawing(data: payload.data)
            XCTAssertNotNil(archive.strokes.first?.mask)
            XCTAssertFalse(CanvasInkGeometry.hits(piece, region: gap))
        }
    }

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

    // FL-14/16. A first cut, undo and redo must leave the unrelated
    // control on the same pixel grid, without retaining the deleted mark.
    @MainActor
    func testEraseAndHistoryKeepStationaryGrid() throws {
        let preview = PencilKitMotionPreview(frame: CGRect(x: 0, y: 0, width: 256, height: 256))
        let control = mark(.pen, x: 120.25, y: 92.75)
        let source = mark(.pen, x: 16.5, y: 42)
        let cut = PKStroke(ink: source.ink, path: source.path, transform: .identity,
            mask: UIBezierPath(rect: CGRect(x: 32, y: 32, width: 48, height: 20)), randomSeed: source.randomSeed)
        // The editor passes stored render entries, including the original
        // archive. Keep the source ID across the cut to exercise mask changes.
        @MainActor func entry(_ stroke: PKStroke, id: UUID) throws -> PencilKitDisplay.Entry {
            let template = InkStroke(tool: .pen, baseWidth: 6, segments: [])
            let ink = try XCTUnwrap(PencilKitStrokeBridge.convert(stroke, viewport: .init(), template: template))
            return PencilKitDisplay.Entry(id: id, payload: try XCTUnwrap(ink.nativeInk), transform: .identity,
                color: .black, width: 6, tool: .pen, movesWithLasso: false)
        }
        let sourceID = UUID()
        let original = try entry(source, id: sourceID)
        let masked = try entry(cut, id: sourceID)
        let stationaryKey = try entry(control, id: UUID())
        // Force a top-left expansion even on OS versions where a mask
        // leaves the original drawing bounds unchanged.
        let edge = mark(.pen, x: 6, y: 12)
        let edgeKey = try entry(edge, id: UUID())
        XCTAssertNotEqual(original, masked)
        let frames: [([PKStroke], [PencilKitDisplay.Entry])] = [
            ([source, control], [original, stationaryKey]),
            ([cut, control], [masked, stationaryKey]),
            ([control], [stationaryKey]),
            ([source, control], [original, stationaryKey]),
            ([control], [stationaryKey]),
            ([edge, control], [edgeKey, stationaryKey]),
            ([control], [stationaryKey])
        ]
        var reference: [UInt8]?
        var backingReference: [UInt8]?
        for (index, frame) in frames.enumerated() {
            preview.install(base: PKDrawing(strokes: frame.0), selection: nil,
                            preserveEraseGrid: true, entries: frame.1)
            preview.update(viewport: .init(), translation: .zero, navigating: false)
            if index > 0 {
                let damage = try XCTUnwrap(preview.stationaryDamage,
                    "Full redraw at step \(index) - \(preview.stationaryRedrawReason)")
                XCTAssertFalse(damage.intersects(control.renderBounds), "Control included in step \(index)")
            }
            // Probe the same document rectangle in the actual cache before
            // UIImageView or CALayer samples it. Keep out-of-crop pixels clear.
            let raster = try XCTUnwrap(preview.stationaryRaster)
            let density = CGFloat(raster.image.width) / raster.region.width
            let width = Int((40 * density).rounded())
            let height = Int((12 * density).rounded())
            let backing = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
                bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            backing.clear(CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height)))
            backing.interpolationQuality = .none
            let offsetX = ((raster.region.minX - 124) * density).rounded()
            let offsetY = ((99 - raster.region.maxY) * density).rounded()
            backing.draw(raster.image, in: CGRect(x: offsetX, y: offsetY,
                width: CGFloat(raster.image.width), height: CGFloat(raster.image.height)))
            let raw = try XCTUnwrap(backing.data).assumingMemoryBound(to: UInt8.self)
            let samples = (0..<(width * height)).map { raw[4 * $0 + 3] }
            XCTAssertTrue(samples.contains { $0 > 0 }, "Empty backing probe at step \(index)")
            if let backingReference {
                XCTAssertTrue(samples == backingReference, "Backing pixels changed at step \(index), region \(raster.region), density \(density)")
            } else {
                backingReference = samples
            }
            let context = try XCTUnwrap(CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8,
                bytesPerRow: 1024, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.clear(preview.bounds)
            context.translateBy(x: 0, y: 256)
            context.scaleBy(x: 1, y: -1)
            preview.layer.render(in: context)
            let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            let stationary: [UInt8] = (0..<480).map { n in
                let offset = 256 * (87 + n / 40) + 124 + n % 40
                return pixels[4 * offset + 3]
            }
            XCTAssertTrue(stationary.contains { $0 > 0 })
            if let reference {
                let changed = stationary.indices.filter { stationary[$0] != reference[$0] }
                if let first = changed.first {
                    XCTFail("Step \(index): \(changed.count) stationary bytes changed, first index \(first) alpha \(reference[first])->\(stationary[first]), region \(raster.region), density \(density)")
                }
            }
            else { reference = stationary }
            XCTAssertEqual(pixels[4 * (256 * 42 + 24) + 3] > 0, index == 0 || index == 3,
                           "Unexpected left segment at step \(index)")
            XCTAssertEqual(pixels[4 * (256 * 42 + 48) + 3] > 0, [0, 1, 3].contains(index),
                           "Unexpected retained or missing segment at step \(index)")
            XCTAssertEqual(pixels[4 * (256 * 12 + 24) + 3] > 0, index == 5,
                           "Unexpected edge ink at step \(index)")
        }

        // Force a fresh presentation at the same viewport, then empty it.
        // Neither the previously untouched control nor an old edge cell
        // may survive replacement when there is no matching stroke identity.
        for strokes in [[edge], [PKStroke]()] {
            preview.install(base: PKDrawing(strokes: strokes), selection: nil, preserveEraseGrid: true)
            preview.update(viewport: .init(), translation: .zero, navigating: false)
            XCTAssertNil(preview.stationaryDamage)
            let context = try XCTUnwrap(CGContext(data: nil, width: 256, height: 256, bitsPerComponent: 8,
                bytesPerRow: 1024, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.clear(preview.bounds)
            context.translateBy(x: 0, y: 256)
            context.scaleBy(x: 1, y: -1)
            preview.layer.render(in: context)
            let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
            XCTAssertEqual(pixels[4 * (256 * 12 + 24) + 3] > 0, !strokes.isEmpty)
            XCTAssertFalse((0..<(256 * 256)).contains { index in
                (strokes.isEmpty || index / 256 > 24) && pixels[4 * index + 3] != 0
            }, "Stale display cells survived drawing replacement")
        }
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
