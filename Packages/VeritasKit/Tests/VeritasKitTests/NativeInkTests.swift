import Foundation
import CoreGraphics
import XCTest
import DocumentModel
import InkEngineMath

final class NativeInkTests: XCTestCase {
    func testSpaceRailKeepsSamplingStableAcrossCrops() {
        let layout = NativeInkPreviewLayout(size: CGSize(width: 1200, height: 800), offset: .zero, zoom: 2)
        let ink = CGRect(x: 0, y: 0, width: 500, height: 8000)
        let padded = layout.visible.insetBy(dx: -150, dy: -100)
        let full = layout.translationScale(ink: ink, paddedViewport: padded, displayScale: 4)
        for dy: CGFloat in [-400, 0, 1200, 7800] {
            let view = padded.offsetBy(dx: 0, dy: dy)
            XCTAssertEqual(layout.translationScale(ink: ink, paddedViewport: view, displayScale: 4), full)
            XCTAssertLessThanOrEqual(full, layout.rasterScale(for: ink.intersection(view), displayScale: 4))
        }
    }

    func testFilledInkTrackingAcrossEraseAndUndo() {
        let index = SpatialStrokeIndex()
        let a = Vec2(0, 0), b = Vec2(100, 40)
        let segment = CubicInkSegment(p0: a, cp1: a, cp2: b, p1: b, width0: 2, width1: 2)
        var stroke = InkStroke(fillColor: .black, segments: [segment])
        index.insert(stroke)
        XCTAssertTrue(index.hasFilledInk)
        index.remove(id: stroke.id)
        XCTAssertFalse(index.hasFilledInk)
        index.rebuild(from: [stroke])
        XCTAssertTrue(index.hasFilledInk)
        stroke.fillColor = nil
        index.updatePreservingOrder(stroke)
        XCTAssertFalse(index.hasFilledInk)
        stroke.fillColor = .black
        index.updatePreservingOrder(stroke)
        XCTAssertTrue(index.hasFilledInk)
        index.remove(id: stroke.id, bounds: stroke.bounds)
        XCTAssertFalse(index.hasFilledInk)
        index.insert(stroke)
        index.rebuild(from: [])
        XCTAssertFalse(index.hasFilledInk)
    }

    func testRetracedArrowHeadDoesNotBendShaft() throws {
        let template = InkStroke(tool: .applePen, baseWidth: 6.7, segments: [])
        let shaft = (0...10).map { Vec2(Double($0) * 10, 40) }
        let head = [Vec2(87, 29), Vec2(75, 19), Vec2(88, 30), Vec2(102, 40), Vec2(78, 61)]
        for n in [2, 4, 5] {
            let points = shaft + Array(head.prefix(n))
            let input = try XCTUnwrap(HoldToSnapRecognizer.liveCandidate(points: points, template: template, clip: nil))
            guard case .arrow(let start, let tip, let bend)? = HoldToSnapRecognizer.recognize(stroke: input) else {
                return XCTFail("Expected arrow after wing sample \(n)")
            }
            XCTAssertEqual(start, Vec2(0, 40))
            XCTAssertEqual(tip, Vec2(100, 40))
            XCTAssertNil(bend)
        }
    }

    func testCutMovesWithBendAndStraightening() {
        let a = Vec2(0, 0), b = Vec2(100, 0), c = Vec2(50, 80)
        var arrow = ShapeObject(kind: .arrow, rect: RectD(x: 0, y: 0, width: 100, height: 1),
                                strokeColor: .black, strokeWidth: 2, lineStart: a, lineEnd: b)
        let original = ErasedMaskPath(points: [Vec2(50, 0)], radius: 9)
        arrow.erasedPaths = [original]
        let bent = ConnectorBend.masks(of: arrow, start: a, end: b, control: c)
        XCTAssertEqual(bent, [ErasedMaskPath(points: [Vec2(50, 40)], radius: 9)])
        arrow.controlPoint = c
        arrow.erasedPaths = bent
        XCTAssertEqual(ConnectorBend.masks(of: arrow, start: a, end: b, control: nil), [original])
        let shift = Vec2(13, 27)
        XCTAssertEqual(ConnectorBend.masks(of: arrow, start: a + shift, end: b + shift, control: c + shift),
                       [ErasedMaskPath(points: [Vec2(63, 67)], radius: 9)])
    }

    func testBendHandleCanReachPageEdgeWithoutClippingCurve() {
        let page = RectD(x: 0, y: 116, width: 100, height: 100)
        let start = Vec2(10, 166), end = Vec2(90, 166)
        let control = ConnectorBend.constrained(Vec2(50, 300), start: start, end: end, bounds: page)
        XCTAssertEqual(control, Vec2(50, 266))
        XCTAssertEqual(((start + end + control * 2) * 0.25).y, page.maxY, accuracy: 1e-8)
        let other = Vec2(85, 205)
        let limited = ConnectorBend.constrained(Vec2(-125, 342), start: start, end: other, bounds: page)
        for index in 0...100 {
            let t = Double(index) / 100
            let p = start * ((1-t)*(1-t)) + limited * (2*t*(1-t)) + other * (t*t)
            XCTAssertTrue(page.insetBy(dx: -1e-8, dy: -1e-8).contains(p))
        }
    }

    func testArrowUsesMeasuredNibWithoutReplayingTurnPressure() {
        var style = ShapeObject.SnappedInk()
        style.referenceZoom = 2.62
        style.seed = 41
        style.profile = [0.0, 0.4, 0.5, 0.45, 2.0, 0.45].map { width in
            ShapeObject.SnappedInk.Nib(width: width, height: width / 2, opacity: 0.8,
                                        force: 0.4, altitude: 1.3, azimuth: 0.2)
        }
        let result = style.uniformArrowProfile()
        XCTAssertEqual(result.profile?.map { $0.width }, [0.45, 0.45])
        XCTAssertEqual(result.profile?.first?.opacity, 0.8)
        XCTAssertEqual(result.seed, style.seed)
        XCTAssertEqual(result.referenceZoom, style.referenceZoom)
        var arrow = ShapeObject(kind: .arrow, rect: RectD(x: 0, y: 0, width: 200, height: 30),
                                strokeColor: .black, strokeWidth: 6.7, toolKind: .applePen)
        arrow.snappedInk = result
        XCTAssertEqual(arrow.arrowOutlineWidth, 6.7 * 0.45, accuracy: 1e-8)
        XCTAssertEqual(arrow.strokeWidth, 6.7)
        style.pencilTemplates = Data([1])
        XCTAssertEqual(style.uniformArrowProfile(), style)
    }

    func testHeldShallowEllipseKeepsItsTilt() {
        let angle = Double.pi / 36
        var points: [Vec2] = []
        for i in 0...90 {
            let t = 2 * Double.pi * Double(i) / 90
            let x = 100 * cos(t), y = 40 * sin(t)
            points.append(Vec2(x * cos(angle) - y * sin(angle), x * sin(angle) + y * cos(angle)))
        }
        guard case .ellipse(_, let rotation)? = HoldToSnapRecognizer.recognize(stroke: stroke(points)) else {
            return XCTFail("Expected an ellipse")
        }
        XCTAssertEqual(rotation, angle, accuracy: 0.02)
    }

    func testChainRequiresIntactShapeEvenWhenLabelRemainsEditable() {
        let original = ShapeObject(kind: .triangle, rect: RectD(x: 0, y: 0, width: 80, height: 60),
                                   strokeColor: .black, labelText: "A",
                                   customVertices: [Vec2(0, 1), Vec2(1, 1), Vec2(0.5, 0)])
        XCTAssertTrue(original.canStartChain)
        var shape = original
        shape.isPartiallyErased = true
        XCTAssertTrue(shape.canHoldShapeLabelText)
        XCTAssertFalse(shape.canStartChain)
        shape = original
        shape.erasedPaths = [ErasedMaskPath(points: [.zero], radius: 5)]
        XCTAssertFalse(shape.canStartChain)
        shape = original
        shape.customHoles = [[.zero, Vec2(0.2, 0), Vec2(0, 0.2)]]
        XCTAssertFalse(shape.canStartChain)
        shape = original
        shape.isOpenOutline = true
        XCTAssertFalse(shape.canStartChain)
        shape = original
        shape.kind = .arrow
        XCTAssertFalse(shape.canStartChain)
        XCTAssertTrue(shape.canParticipateInChain)
        shape.isPartiallyErased = true
        XCTAssertFalse(shape.canParticipateInChain)
    }

    func testEdgeAttachmentAndPencilProfileSurviveSave() throws {
        let fraction = Vec2(0.5, -0.173)
        let endpoint = ArrowEndpointAttachment(targetID: UUID(), targetKind: .shape,
                                               anchor: .right, normalizedAnchor: fraction)
        var connector = ShapeObject(kind: .arrow, rect: RectD(x: 5, y: 10, width: 80, height: 60),
                                    strokeColor: .black, strokeWidth: 2.6, toolKind: .pencil,
                                    startAttachment: endpoint)
        var style = ShapeObject.SnappedInk()
        style.literalNib = true
        style.referenceZoom = 3
        style.seed = 78
        style.pencilTemplates = Data([1, 2, 3])
        style.templateWidth = 2.6
        style.profile = [0.2, 0.8].map { pressure in
            .init(width: pressure, height: pressure, opacity: pressure, force: pressure,
                  altitude: 0.6, azimuth: 1.2)
        }
        connector.snappedInk = style
        let data = try JSONEncoder().encode(connector)
        let decoded = try JSONDecoder().decode(ShapeObject.self, from: data)
        XCTAssertEqual(decoded.startAttachment?.normalizedAnchor, fraction)
        XCTAssertEqual(decoded.strokeWidth, 2.6)
        XCTAssertEqual(decoded.snappedInk, style)
    }

    func testHeldRectanglePreservesDrawnAxes() {
        let corners = [Vec2(0, 0), Vec2(120, 0), Vec2(120, 60), Vec2(0, 60), Vec2(0, 0)]
        for angle in [0.0, Double.pi / 6, -Double.pi / 8] {
            let points = corners.map { p in
                Vec2(300 + p.x * cos(angle) - p.y * sin(angle),
                     200 + p.x * sin(angle) + p.y * cos(angle))
            }
            guard case .rectangle(let box, let rotation)? = HoldToSnapRecognizer.recognize(stroke: stroke(points)) else {
                return XCTFail("Expected a rectangle")
            }
            XCTAssertEqual(rotation, angle, accuracy: 0.04)
            XCTAssertEqual(box.width, 120, accuracy: 5)
            XCTAssertEqual(box.height, 60, accuracy: 5)
        }
    }

    func testLiteralNibRoundTripAndLegacyDecode() throws {
        var nib = ShapeObject.SnappedInk(altitude: 0.6, azimuth: 1.2)
        let encoder = JSONEncoder(), decoder = JSONDecoder()
        let legacy = try encoder.encode(nib)
        let previous = try decoder.decode(ShapeObject.SnappedInk.self, from: legacy)
        XCTAssertNil(previous.literalNib)
        XCTAssertNil(previous.pencilTemplates)
        XCTAssertNil(previous.templateWidth)
        nib.literalNib = true
        XCTAssertEqual(try decoder.decode(ShapeObject.SnappedInk.self, from: encoder.encode(nib)), nib)
    }

    func testOnlyMatchingStationaryPenBatchSurvivesEraserSwitch() {
        let eraser = NativeInkPresentation.erasing
        XCTAssertTrue(eraser.canKeepWritingView(from: .writing, viewportChanged: false,
                                                committed: 2, published: 2, adopted: 2))
        XCTAssertFalse(eraser.canKeepWritingView(from: .writing, viewportChanged: true,
                                                 committed: 2, published: 2, adopted: 2))
        XCTAssertFalse(eraser.canKeepWritingView(from: .writing, viewportChanged: false,
                                                 committed: 2, published: 3, adopted: 2))
        XCTAssertFalse(eraser.canKeepWritingView(from: .writing, viewportChanged: false,
                                                 committed: 2, published: 2, adopted: 1))
        for mode in [NativeInkPresentation.document, .writing] {
            XCTAssertFalse(mode.canKeepWritingView(from: .writing, viewportChanged: false,
                                                    committed: 2, published: 2, adopted: 2))
        }
    }

    func testWholeEraserSweepsBetweenSamplesAndSkipsPreviousHits() {
        let index = SpatialStrokeIndex()
        let line = stroke([Vec2(0, 20), Vec2(100, 20)])
        let other = stroke([Vec2(0, 60), Vec2(100, 60)])
        index.rebuild(from: [line, other])
        let a = Vec2(50, 0), b = Vec2(50, 40)
        XCTAssertEqual(index.wholeEraseHits(from: a, to: b, radius: 3, excluding: []), [line.id])
        XCTAssertTrue(index.wholeEraseHits(from: a, to: b, radius: 3, excluding: [line.id]).isEmpty)
        XCTAssertEqual(index.wholeEraseHits(from: b, to: b, radius: 22, excluding: [line.id]), [other.id])
        XCTAssertNotNil(index.stroke(for: line.id))
    }

    func testNativeStepsAreIndependentOfSavedCustomInput() throws {
        let decoder = JSONDecoder()
        let old = Data(#"{"liveControls":true,"pressure":0.25,"speedWidth":false}"#.utf8)
        var brush = try decoder.decode(BrushResponse.self, from: old)
        XCTAssertFalse(brush.hasNativeAdjustment)
        XCTAssertTrue(brush.usesLiveInput(monoline: false))
        brush.liveControls = false
        brush.nativeSmoothingStep = 3
        brush.nativePressureStep = 4
        brush.nativeSpeedWidth = false
        XCTAssertTrue(brush.hasNativeAdjustment)
        XCTAssertFalse(brush.usesLiveInput(monoline: false))
        XCTAssertEqual(try decoder.decode(BrushResponse.self, from: JSONEncoder().encode(brush)), brush)
        let malformed = Data(#"{"nativeSmoothingStep":99,"nativePressureStep":-1}"#.utf8)
        let clamped = try decoder.decode(BrushResponse.self, from: malformed)
        XCTAssertEqual(clamped.nativeSmoothingStep, 3)
        XCTAssertEqual(clamped.nativePressureStep, 0)
    }

    func testNativeSpeedCorrectionKeepsTaperedTipsAndReversals() {
        let x = [0.0, 1, 3, 6, 10, 16, 24, 27, 28, 27, 24, 16, 10, 6, 3, 1, 0]
        let samples = x.indices.map { i in
            BrushResponse.Sample(Vec2(x[i], 0), time: Double(i) / 120, force: 0.5,
                                 width: [0, 8, 16].contains(i) ? 0.2 : 1 + x[i] / 10)
        }
        var response = BrushResponse()
        response.speedWidth = false
        let result = response.adjustedNative(samples, monoline: false)
        for i in [0, 1, 7, 8, 9, 15, 16] {
            XCTAssertEqual(result[i].width, samples[i].width, accuracy: 0.0001)
        }
        for i in x.indices {
            XCTAssertLessThanOrEqual(result[i].width, 1.25 * samples[i].width + 0.0001)
        }
        XCTAssertEqual(result.map(\.width).reduce(0, +), samples.map(\.width).reduce(0, +), accuracy: 0.0001)
        XCTAssertTrue(x.indices.contains { result[$0].width > samples[$0].width + 0.0001 })
        XCTAssertLessThan(result[5].width, samples[5].width)
    }

    func testTiltUsesTheSameRangeAtBothManualExtremes() {
        for manual in [3.0, 80.0] {
            XCTAssertEqual(NativeEraserSize.radius(manual: manual, tilt: true, altitude: .pi / 2), 3)
            XCTAssertEqual(NativeEraserSize.radius(manual: manual, tilt: true, altitude: 0.22), 80)
            XCTAssertEqual(NativeEraserSize.radius(manual: manual, tilt: false, altitude: 0.22), manual)
        }
        let mid = NativeEraserSize.radius(manual: 3, tilt: true, altitude: 0.6)
        XCTAssertEqual(mid, NativeEraserSize.radius(manual: 80, tilt: true, altitude: 0.6))
        XCTAssertTrue(mid > 3 && mid < 80)
    }

    func testNeutralControlsKeepNativeInputUntilCustomResponseIsNeeded() {
        var response = BrushResponse()
        response.liveControls = true
        XCTAssertFalse(response.usesLiveInput(monoline: false))
        response.pressure = 0.5
        XCTAssertTrue(response.usesLiveInput(monoline: false))
        XCTAssertFalse(response.usesLiveInput(monoline: true))
        response.pressure = 1
        response.speedWidth = false
        XCTAssertTrue(response.usesLiveInput(monoline: false))
        XCTAssertFalse(response.usesLiveInput(monoline: true))
        response.stabilization = 0.01
        XCTAssertTrue(response.usesLiveInput(monoline: true))
        response.liveControls = false
        XCTAssertFalse(response.usesLiveInput(monoline: false))
    }

    func testProfileSamplesByDistanceDespitePausesAndUnevenSpeed() {
        let map = StrokeDistanceMap([Vec2.zero, Vec2(1, 0), Vec2(1, 0), Vec2(1, 0), Vec2(1, 9)])
        XCTAssertEqual(map.index(at: 0), 0)
        XCTAssertEqual(map.index(at: 0.05), 0.5, accuracy: 1e-8)
        XCTAssertEqual(map.index(at: 0.55), 3.5, accuracy: 1e-8)
        XCTAssertEqual(map.index(at: 1), 4)
        XCTAssertEqual(StrokeDistanceMap([.zero, .zero]).index(at: 0.5), 0)
        XCTAssertEqual(StrokeDistanceMap([]).index(at: 0.5), 0)
    }

    func testLiveControlsArePerBrushAndOlderSettingsKeepTheirValues() throws {
        let data = Data(#"{"pressure":0,"stabilization":1,"speedWidth":false,"applyOnLift":true}"#.utf8)
        var saved = try JSONDecoder().decode(BrushResponse.self, from: data)
        XCTAssertFalse(saved.liveControls)
        XCTAssertEqual(saved.pressure, 0)
        XCTAssertEqual(saved.stabilization, 1)
        XCTAssertFalse(saved.speedWidth)
        saved.liveControls = true
        XCTAssertEqual(try JSONDecoder().decode(BrushResponse.self, from: JSONEncoder().encode(saved)), saved)
    }

    func testLiveSmoothingDoesNotChangePressureOrVelocityWidths() {
        var settings = BrushResponse()
        var plain = LiveBrushFilter(response: settings)
        settings.stabilization = 1
        var smoothed = LiveBrushFilter(response: settings)
        var jitter = 0.0
        for i in 0..<80 {
            let p = Vec2(Double(i), i.isMultiple(of: 2) ? 0.25 : -0.25)
            let t = Double(i) / 120
            let pressure = Double(i % 10) / 10
            let a = plain.append(p, timestamp: t, pressure: pressure, monoline: false)
            let b = smoothed.append(p, timestamp: t, pressure: pressure, monoline: false)
            XCTAssertEqual(a.position, p)
            XCTAssertEqual(a.scale, b.scale, accuracy: 0.00001)
            jitter += abs(b.position.y)
        }
        XCTAssertLessThan(jitter, 10)
    }

    func testLiveForceAndCornerResponse() {
        var settings = BrushResponse()
        settings.speedWidth = false
        settings.stabilization = 1
        var pen = LiveBrushFilter(response: settings)
        let thin = pen.append(.zero, timestamp: 0, pressure: 0, monoline: false)
        let thick = pen.append(Vec2(4, 0), timestamp: 0.01, pressure: 1, monoline: false)
        XCTAssertGreaterThan(thick.scale, thin.scale)
        let turn = pen.append(Vec2(4, 4), timestamp: 0.02, pressure: 1, monoline: false)
        XCTAssertEqual(turn.position, Vec2(4, 4))
        settings.pressure = 0
        var flat = LiveBrushFilter(response: settings)
        for i in 0...10 {
            XCTAssertEqual(flat.append(Vec2(Double(i), 0), timestamp: Double(i) / 120,
                                       pressure: Double(i) / 10, monoline: false).scale, 1)
            XCTAssertEqual(pen.append(Vec2(3, 3), timestamp: 1 + Double(i) / 120,
                                      pressure: Double(i) / 10, monoline: true).scale, 1)
        }
    }

    func testBrushPresetsKeepContinuousSettings() {
        XCTAssertEqual(BrushLevel.allCases.map(\.rawValue), [0, 0.33, 0.66, 1])
        XCTAssertEqual(BrushLevel.nearest(0.61), .medium)
        var response = BrushResponse()
        XCTAssertTrue(response.isNativeDefault(monoline: false))
        response.pressure = 0.99
        XCTAssertFalse(response.isNativeDefault(monoline: false))
        XCTAssertTrue(response.isNativeDefault(monoline: true))
        response.stabilization = 0.01
        XCTAssertFalse(response.isNativeDefault(monoline: true))
    }

    func testArcSmoothingReducesWavesAndPinsCorners() {
        let wave = (0...60).map { i in
            BrushResponse.Sample(Vec2(Double(i), sin(Double(i) * .pi / 5)), time: Double(i) / 120,
                                 force: 0.5, width: 2)
        }
        var response = BrushResponse()
        response.stabilization = 1
        let smoothed = response.adjustedNative(wave, monoline: false)
        XCTAssertEqual(smoothed.first?.p, wave.first?.p)
        XCTAssertEqual(smoothed.last?.p, wave.last?.p)
        let before = wave.reduce(0.0) { $0 + abs($1.p.y) }
        let after = smoothed.reduce(0.0) { $0 + abs($1.p.y) }
        XCTAssertLessThan(after, before * 0.5)
        let turn = [Vec2(0, 0), Vec2(1, 0), Vec2(6, 0), Vec2(6, 3), Vec2(6, 7)]
            .map { BrushResponse.Sample($0, time: 0, force: 1, width: 1) }
        XCTAssertEqual(response.adjustedNative(turn, monoline: true).map(\.p), turn.map(\.p))
    }

    func testZeroPressureProtectsNativeTapers() {
        var response = BrushResponse()
        response.pressure = 0
        let widths = [0.1, 0.5, 1, 3, 2, 1, 1, 0.4, 0.1]
        let input = widths.indices.map { i in
            BrushResponse.Sample(Vec2(Double(i), 0), time: Double(i), force: 1, width: widths[i])
        }
        let output = response.adjustedNative(input, monoline: false)
        XCTAssertEqual(output.first?.width, 0.1)
        XCTAssertEqual(output.last?.width, 0.1)
        XCTAssertEqual(output[3].width, 1)
        XCTAssertEqual(output[4].width, 1)
    }

    func testMonolinePreservesCapturedWidthsAtBothEndsOfSlider() {
        var response = BrushResponse()
        response.pressure = 0
        response.speedWidth = false
        for width in [0.5, 4.0] {
            let marks = (0..<5).map { i in
                BrushResponse.Sample(Vec2(Double(i), 0), time: Double(i) / 120,
                                     force: Double(i) / 4, width: width)
            }
            let result = response.adjustedNative(marks, monoline: true)
            XCTAssertEqual(result.map(\.width), marks.map(\.width))
            XCTAssertEqual(result.map(\.p), marks.map(\.p))
        }
        let variable = [0.8, 1.1, 1.3].map { BrushResponse.Sample(.zero, time: 0, force: 0, width: $0) }
        XCTAssertEqual(response.adjustedNative(variable, monoline: true).map(\.width), variable.map(\.width))
    }

    func testZeroPressureUsesMeasuredFountainDiameterWithoutInflatingThinMarks() {
        let widths = [0.2, 0.8, 1.4, 1.8, 6.0]
        let points = widths.map { BrushResponse.Sample(.zero, time: 0, force: 0.4, width: $0) }
        var response = BrushResponse()
        XCTAssertEqual(response.adjustedNative(points, monoline: false).map(\.width), widths)
        response.pressure = 0
        XCTAssertEqual(response.adjustedNative(points, monoline: false).map(\.width), Array(repeating: 1.4, count: 5))
        XCTAssertEqual(response.adjustedNative([points[0]], monoline: false).first?.width, 0.2)
        response.pressure = 0.5
        XCTAssertEqual(response.adjustedNative(points, monoline: false)[0].width, 0.8, accuracy: 0.0001)
    }

    func testShapeWithoutSnapMetadataAndNewSnappedStrokeRoundTrip() throws {
        var shape = ShapeObject(kind: .rectangle, rect: RectD(x: 0, y: 0, width: 80, height: 40),
                                strokeColor: .black, toolKind: .pencil)
        let old = try JSONEncoder().encode(shape)
        XCTAssertNil(try JSONDecoder().decode(ShapeObject.self, from: old).snappedInk)
        shape.snappedInk = ShapeObject.SnappedInk(force: 0.75, altitude: 0.51, azimuth: 1.2)
        let legacy = try JSONEncoder().encode(shape)
        XCTAssertNil(try JSONDecoder().decode(ShapeObject.self, from: legacy).snappedInk?.profile)
        XCTAssertNil(try JSONDecoder().decode(ShapeObject.self, from: legacy).snappedInk?.referenceZoom)
        shape.snappedInk?.referenceZoom = 2.99
        shape.snappedInk?.seed = 123
        shape.snappedInk?.profile = [.init(width: 1, height: 0.6, opacity: 0.5, force: 0.8,
                                           altitude: 0.8, azimuth: 0.1, secondaryScale: 0.9)]
        let data = try JSONEncoder().encode(shape)
        XCTAssertEqual(try JSONDecoder().decode(ShapeObject.self, from: data).snappedInk, shape.snappedInk)
    }

    func testBrushResponseIsNeutralUntilAdjusted() throws {
        let stroke = [BrushResponse.Sample(Vec2(0, 0), time: 0, force: 0.1, width: 1),
                      BrushResponse.Sample(Vec2(5, 1), time: 0.1, force: 0.5, width: 2),
                      BrushResponse.Sample(Vec2(10, 0), time: 0.2, force: 1, width: 3)]
        var settings = BrushResponse()
        XCTAssertEqual(settings.adjusted(stroke).map(\.width), [1, 2, 3])
        settings.stabilization = 1
        let smooth = settings.adjusted(stroke)
        XCTAssertEqual(smooth[0].p, stroke[0].p)
        XCTAssertEqual(smooth[2].p, stroke[2].p)
        XCTAssertLessThan(smooth[1].p.y, 1)
        settings.pressure = 0.5
        let reduced = settings.adjusted(stroke, baseWidth: 2)
        XCTAssertEqual(reduced.map(\.width), [1.5, 2, 2.5])
        settings.pressure = 0
        XCTAssertEqual(settings.adjusted(stroke, baseWidth: 2).map(\.width), [2, 2, 2])
        XCTAssertEqual(settings.adjusted([stroke[0]], baseWidth: 3).first?.width, 3)
        XCTAssertEqual(settings.adjusted([stroke[0], stroke[2]], baseWidth: 3).map(\.width), [3, 3])
        let data = try JSONEncoder().encode(settings)
        XCTAssertEqual(try JSONDecoder().decode(BrushResponse.self, from: data), settings)
    }

    func testLegacyPressureClampedToOriginalResponse() throws {
        let data = Data(#"{"pressure":2,"stabilization":0,"speedWidth":true}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(BrushResponse.self, from: data), BrushResponse())
    }

    func testSpeedCompensationUsesTimestampsAndDoesNotInventPressure() {
        let stroke = [BrushResponse.Sample(Vec2(0, 0), time: 0, force: 1, width: 4),
                      BrushResponse.Sample(Vec2(1, 0), time: 0.1, force: 1, width: 2),
                      BrushResponse.Sample(Vec2(10, 0), time: 0.2, force: 1, width: 1)]
        var settings = BrushResponse()
        settings.pressure = 1
        XCTAssertEqual(settings.adjusted(stroke).map(\.width), [4, 2, 1])
        settings.speedWidth = false
        let balanced = settings.adjusted(stroke)
        XCTAssertLessThan(abs(balanced[0].width - balanced[2].width), 3)
        let corner = [BrushResponse.Sample(Vec2(0, 0), time: 0, force: 0, width: 1),
                      BrushResponse.Sample(Vec2(5, 0), time: 0, force: 0, width: 1),
                      BrushResponse.Sample(Vec2(5, 5), time: 0, force: 0, width: 1)]
        settings.stabilization = 1
        XCTAssertEqual(settings.adjusted(corner).map(\.p), corner.map(\.p))
        XCTAssertEqual(settings.adjusted(corner).map(\.width), [1, 1, 1])
    }

    func testMissingSpatialMatchCannotDeletePossibleParent() {
        let parent = Date(timeIntervalSinceReferenceDate: 1)
        var matches = NativeEraseMatches()
        matches.record(0, candidates: [], uncertainParents: [parent])
        XCTAssertTrue(matches.protected.contains(parent))
        XCTAssertTrue(matches.survivors.isEmpty)
    }

    func testAmbiguousEraserPieceDoesNotRestoreUnrelatedDeletedInk() {
        let keys = (1...4).map { Date(timeIntervalSinceReferenceDate: Double($0)) }
        var matches = NativeEraseMatches()
        matches.record(0, candidates: [keys[0]])
        matches.record(1, candidates: [keys[1], keys[2]])
        matches.record(2, candidates: [keys[0]])
        XCTAssertEqual(matches.survivors[keys[0]], [0, 2])
        XCTAssertEqual(matches.unmatched, 1)
        XCTAssertEqual(matches.protected, Set([keys[1], keys[2]]))
        let removed = keys.filter { !matches.protected.contains($0) && matches.survivors[$0] == nil }
        XCTAssertEqual(removed, [keys[3]])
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

    func testEraserLiftKeepsRasterGridOnlyForCoveredStationaryInk() {
        let size = CGSize(width: 1210, height: 834)
        let layout = NativeInkPreviewLayout(size: size, offset: CGPoint(x: -13, y: -24), zoom: 2.62)
        let previous = layout.visible.insetBy(dx: 1.25, dy: 2.75)
        let smaller = previous.insetBy(dx: 44, dy: 30)
        let kept = layout.eraseCrop(needed: smaller, previous: previous, previousVisible: layout.visible)
        XCTAssertEqual(kept, previous)
        XCTAssertEqual(layout.rasterScale(for: kept, displayScale: 3),
                       layout.rasterScale(for: previous, displayScale: 3))
        XCTAssertEqual(layout.eraseCrop(needed: layout.visible, previous: previous,
                                         previousVisible: layout.visible), layout.visible)
        XCTAssertEqual(layout.eraseCrop(needed: smaller, previous: previous,
                                         previousVisible: layout.visible.offsetBy(dx: 1, dy: 0)), smaller)
        XCTAssertEqual(layout.eraseCrop(needed: smaller, previous: .null,
                                         previousVisible: layout.visible), smaller)
    }

    func testStationaryExpansionPreservesViewAndBackingGrids() {
        let layout = NativeInkPreviewLayout(size: CGSize(width: 256, height: 256),
                                            offset: CGPoint(x: 0.25, y: -0.5), zoom: 1.25)
        let original = CGRect(x: 11.5, y: 37.25, width: 162, height: 60.5)
        let edge = CGRect(x: 1.25, y: 7, width: 60, height: 12)
        for samples in [CGFloat(2), CGFloat(4)] {
            let resolution = samples * layout.zoom
            let start = layout.stationaryCrop(original, resolution: resolution)
            let expanded = layout.stationaryCrop(start.union(edge), resolution: resolution, previous: start)
            XCTAssertTrue(start.contains(original))
            XCTAssertTrue(expanded.contains(original.union(edge)))
            let shifted = start.offsetBy(dx: 0.125, dy: -0.125)
            let grown = layout.stationaryCrop(shifted.union(edge), resolution: resolution, previous: shifted)
            for delta in [shifted.minX - grown.minX, shifted.minY - grown.minY] {
                XCTAssertEqual(delta * layout.zoom, (delta * layout.zoom).rounded(), accuracy: 1e-9)
            }
            for region in [start, expanded] {
                let frame = layout.frame(for: region)
                for value in [frame.minX, frame.minY, frame.width, frame.height] {
                    XCTAssertEqual(value, value.rounded(), accuracy: 1e-9)
                }
                XCTAssertEqual((region.minY - expanded.minY) * resolution,
                               (frame.minY - layout.frame(for: expanded).minY) * samples, accuracy: 1e-9)
            }
        }
    }

    func testOverviewUsesDocumentCropThroughPinchRelease() {
        let size = CGSize(width: 1210, height: 834)
        let offset = CGPoint(x: 567, y: 333)
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        for zoom: CGFloat in [0.1, 0.1213, 0.1337, 0.2988, 0.99, 1, 1.85, 4.22] {
            let layout = NativeInkPreviewLayout(size: size, offset: offset, zoom: zoom)
            XCTAssertFalse(layout.usesNativeTiles(moving: true))
            XCTAssertEqual(layout.usesNativeTiles(moving: false), zoom >= 1)
            let frame = layout.frame(for: page)
            XCTAssertEqual(frame.origin, offset)
            XCTAssertEqual(frame.width, 612 * zoom, accuracy: 0.0001)
            XCTAssertEqual(frame.height, 792 * zoom, accuracy: 0.0001)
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
        XCTAssertNil(try decoder.decode(InkStroke.self, from: data).nativeInk?.guidedPencil)
        ink.nativeInk?.guidedPencil = true
        let guided = try encoder.encode(ink)
        XCTAssertEqual(try decoder.decode(InkStroke.self, from: guided), ink)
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
