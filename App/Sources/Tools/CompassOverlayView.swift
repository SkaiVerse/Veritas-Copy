import SwiftUI
import PencilKit
import DocumentModel
import InkEngineMath

public struct ActiveCompassGeometry: Equatable {
    public let center: Vec2
    public let radius: Double
    public let snapThresholdCanvas: Double

    public init(center: Vec2, radius: Double, snapThresholdCanvas: Double) {
        self.center = center
        self.radius = radius
        self.snapThresholdCanvas = snapThresholdCanvas
    }
}

/// Interactive precision compass overlay matching `Compass option in Pages.mp4`.
/// - Blue Pivot Center: drag outer handle to adjust radius cleanly (or tap radius badge to type an exact value).
/// - Tap Pivot Center to toggle Orange Sweep Mode: drag outer handle to sweep a live circular arc (`0°..360°`)
///   and commit a crisp geometric `InkStroke` right into the document using the active ink style.
public struct CompassOverlayView: View {
    @Binding public var isPresented: Bool
    @Binding public var centerCanvas: Vec2
    @Binding public var radiusCanvas: Double
    public let viewport: CanvasViewportTransform
    public let strokeTool: InkToolKind
    public let strokeColor: ColorRGBA
    public let strokeWidth: Double
    public let dashPattern: InkDashPattern
    public let isDarkPaper: Bool
    public let contentMatchesTheme: Bool
    public let pageIndex: Int
    public let palette: VeritasThemePalette
    public var coordinateSpaceName: String = "EditorCanvasSpace"
    public var onInteraction: (() -> Void)? = nil
    public let onCommitArcStroke: (InkStroke) -> Void

    @State private var isPivotLockedForSweep = false
    @State private var handleAngle: Double = 0.0
    @State private var dragStartCenter: Vec2?
    @State private var sweepInk: PKStroke?
    @State private var sweepReference: ShapeObject.SnappedInk?
    @State private var sweepDate = Date()
    @State private var isSweepingArc = false
    @State private var sweepStartAngle: Double = 0.0
    @State private var sweepAccumulatedRadians: Double = 0.0
    @State private var lastDragAngle: Double = 0.0
    @State private var showRadiusInputAlert = false
    @State private var radiusInputDraft = ""

    public init(
        isPresented: Binding<Bool>,
        centerCanvas: Binding<Vec2>,
        radiusCanvas: Binding<Double>,
        viewport: CanvasViewportTransform,
        strokeTool: InkToolKind,
        strokeColor: ColorRGBA,
        strokeWidth: Double,
        dashPattern: InkDashPattern,
        isDarkPaper: Bool,
        contentMatchesTheme: Bool,
        pageIndex: Int,
        palette: VeritasThemePalette,
        coordinateSpaceName: String = "EditorCanvasSpace",
        onInteraction: (() -> Void)? = nil,
        onCommitArcStroke: @escaping (InkStroke) -> Void
    ) {
        self._isPresented = isPresented
        self._centerCanvas = centerCanvas
        self._radiusCanvas = radiusCanvas
        self.viewport = viewport
        self.strokeTool = strokeTool
        self.strokeColor = strokeColor
        self.strokeWidth = strokeWidth
        self.dashPattern = dashPattern
        self.isDarkPaper = isDarkPaper
        self.contentMatchesTheme = contentMatchesTheme
        self.pageIndex = pageIndex
        self.palette = palette
        self.coordinateSpaceName = coordinateSpaceName
        self.onInteraction = onInteraction
        self.onCommitArcStroke = onCommitArcStroke
    }

    private var pointsPerCm: Double { RulerUnit.cm.pointsPerUnit }
    private var minRadiusCanvas: Double { pointsPerCm * 1.0 }
    private var maxRadiusCanvas: Double { pointsPerCm * 45.0 }

    private var clampedRadiusCanvas: Double {
        max(minRadiusCanvas, min(maxRadiusCanvas, radiusCanvas))
    }

    private var radiusCm: Double {
        clampedRadiusCanvas / pointsPerCm
    }

    public var body: some View {
        let activeRCanvas = clampedRadiusCanvas
        let centerScreen = viewport.canvasToView(centerCanvas)
        let rScreen = max(4.0, CGFloat(activeRCanvas) * viewport.zoom)
        let handleScreen = CGPoint(
            x: centerScreen.x + CGFloat(cos(handleAngle)) * rScreen,
            y: centerScreen.y + CGFloat(sin(handleAngle)) * rScreen
        )
        let midScreen = CGPoint(
            x: (centerScreen.x + handleScreen.x) * 0.5,
            y: (centerScreen.y + handleScreen.y) * 0.5
        )
        // The compass is a live drawing tool on the current paper, so preview the literal ink.
        let displayInkRGBA: ColorRGBA = strokeColor

        ZStack(alignment: .topLeading) {
            // Dashed circle perimeter preview (non-blocking pass-through outside handles)
            Circle()
                .stroke(
                    Color.gray.opacity(0.75),
                    style: StrokeStyle(lineWidth: 1.75, dash: [5, 5])
                )
                .frame(width: rScreen * 2, height: rScreen * 2)
                .position(centerScreen)
                .allowsHitTesting(false)

            // Radius arm connecting center pivot and outer handle
            Path { p in
                p.move(to: centerScreen)
                p.addLine(to: handleScreen)
            }
            .stroke(Color.gray.opacity(0.65), lineWidth: 1.5)
            .allowsHitTesting(false)

            // Live Sweep Arc preview + angle measurement wedge while drawing
            if isSweepingArc && abs(sweepAccumulatedRadians) > 0.01 {
                let startPts = CGPoint(
                    x: centerScreen.x + CGFloat(cos(sweepStartAngle)) * rScreen,
                    y: centerScreen.y + CGFloat(sin(sweepStartAngle)) * rScreen
                )
                Path { p in
                    p.move(to: centerScreen)
                    p.addLine(to: startPts)
                    p.move(to: centerScreen)
                    p.addLine(to: handleScreen)
                }
                .stroke(palette.accentBlue.opacity(0.75), lineWidth: 1.5)
                .allowsHitTesting(false)

                Path { p in
                    let innerR = max(14.0, rScreen * 0.28)
                    p.addArc(
                        center: centerScreen,
                        radius: innerR,
                        startAngle: .radians(sweepStartAngle),
                        endAngle: .radians(sweepStartAngle + sweepAccumulatedRadians),
                        clockwise: sweepAccumulatedRadians < 0
                    )
                }
                .stroke(palette.accentBlue, lineWidth: 1.6)
                .allowsHitTesting(false)

                let deg = Int(min(360, abs(sweepAccumulatedRadians * 180.0 / .pi)).rounded())
                if dashPattern == .solid {
                    if let sweepInk {
                        CompassInkPreview(stroke: sweepInk, viewport: viewport)
                            .allowsHitTesting(false)
                    }
                } else {
                    arcPath(center: centerScreen, radius: rScreen, start: sweepStartAngle,
                            delta: sweepAccumulatedRadians)
                        .stroke(Color(rgba: displayInkRGBA),
                                style: StrokeStyle(lineWidth: max(2.0, CGFloat(strokeWidth) * viewport.zoom),
                                                   lineCap: .round, lineJoin: .round))
                        .allowsHitTesting(false)
                }

                Text("\(deg)°")
                    .font(.system(size: 12, weight: .bold).monospacedDigit())
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.accentBlue, in: Capsule())
                    .position(x: centerScreen.x, y: centerScreen.y - max(28, rScreen * 0.35))
                    .allowsHitTesting(false)
            }

            // Radius readout pill in cm (synced with Ruler 72/2.54 pt per cm, min 1 cm)
            if !isSweepingArc {
                Button {
                    radiusInputDraft = String(format: "%.1f", radiusCm)
                    showRadiusInputAlert = true
                } label: {
                    Text(String(format: "R %.1f cm", radiusCm))
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(.ultraThickMaterial, in: Capsule())
                        .overlay(Capsule().stroke(Color.gray.opacity(0.35), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .position(midScreen)
            }

            // Center Pivot Handle (drag to move, tap to toggle Blue Adjust vs Orange Sweep)
            ZStack {
                Color.clear.frame(width: 44, height: 44).contentShape(Rectangle())
                Circle()
                    .fill(isPivotLockedForSweep ? Color.orange : palette.accentBlue)
                    .frame(width: 14, height: 14)
                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                    .shadow(color: .black.opacity(0.25), radius: 3)
            }
            .position(centerScreen)
            .onTapGesture {
                onInteraction?()
                withAnimation(.easeInOut(duration: 0.14)) {
                    isPivotLockedForSweep.toggle()
                }
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 3, coordinateSpace: .named(coordinateSpaceName))
                    .onChanged { val in
                        // Orange Sweep Mode pins the pivot: never move the compass center mid-sweep.
                        guard !isPivotLockedForSweep else { return }
                        onInteraction?()
                        if dragStartCenter == nil {
                            dragStartCenter = centerCanvas
                        }
                        if let base = dragStartCenter {
                            centerCanvas = Vec2(
                                base.x + Double(val.translation.width / viewport.zoom),
                                base.y + Double(val.translation.height / viewport.zoom)
                            )
                        }
                    }
                    .onEnded { _ in
                        dragStartCenter = nil
                    },
                including: isPivotLockedForSweep ? .subviews : .all
            )

            // Outer Handle (Blue mode = resize radius & orient; Orange mode = sweep inked arc!)
            ZStack {
                Color.clear.frame(width: 48, height: 48).contentShape(Rectangle())
                if isPivotLockedForSweep {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 16, height: 16)
                        .overlay(Circle().stroke(Color.gray.opacity(0.6), lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.25), radius: 3)
                } else {
                    Image(systemName: "arrow.left.and.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(palette.accentBlue, in: Circle())
                        .overlay(Circle().stroke(Color.white, lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.22), radius: 3)
                }
            }
            .position(handleScreen)
            .onTapGesture {
                onInteraction?()
                withAnimation(.easeInOut(duration: 0.14)) {
                    isPivotLockedForSweep.toggle()
                }
            }
            .highPriorityGesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(coordinateSpaceName))
                    .onChanged { val in
                        onInteraction?()
                        let locCanvas = viewport.viewToCanvas(val.location)
                        let dx = locCanvas.x - centerCanvas.x
                        let dy = locCanvas.y - centerCanvas.y
                        let angle = atan2(dy, dx)

                        if isPivotLockedForSweep {
                            if !isSweepingArc {
                                sweepInk = nil
                                sweepDate = Date()
                                if dashPattern == .solid {
                                    sweepReference = PencilKitStrokeBridge.geometryReference(
                                        template: sweepTemplate, zoom: viewport.zoom)
                                }
                                isSweepingArc = true
                                sweepStartAngle = angle
                                lastDragAngle = angle
                                sweepAccumulatedRadians = 0
                            } else {
                                var delta = angle - lastDragAngle
                                while delta > .pi { delta -= 2 * .pi }
                                while delta < -.pi { delta += 2 * .pi }
                                sweepAccumulatedRadians += delta
                                if sweepAccumulatedRadians > 2 * .pi { sweepAccumulatedRadians = 2 * .pi }
                                if sweepAccumulatedRadians < -2 * .pi { sweepAccumulatedRadians = -2 * .pi }
                                lastDragAngle = angle
                                if dashPattern == .solid { sweepInk = makeSweepInk() }
                            }
                            handleAngle = angle
                        } else {
                            let newR = max(minRadiusCanvas, min(maxRadiusCanvas, hypot(dx, dy)))
                            radiusCanvas = newR
                            handleAngle = angle
                        }
                    }
                    .onEnded { _ in
                        if isPivotLockedForSweep && isSweepingArc {
                            commitSweptArcStroke()
                        }
                        isSweepingArc = false
                        sweepInk = nil
                        sweepReference = nil
                        sweepAccumulatedRadians = 0
                    }
            )
        }
        .onAppear {
            if radiusCanvas < minRadiusCanvas {
                radiusCanvas = minRadiusCanvas
            }
        }
        .alert("Set Radius (cm)", isPresented: $showRadiusInputAlert) {
            TextField("Radius in cm (min 1 cm)", text: $radiusInputDraft)
                .keyboardType(.decimalPad)
            Button("Cancel", role: .cancel) {}
            Button("OK") {
                let normalized = radiusInputDraft
                    .replacingOccurrences(of: ",", with: ".")
                    .replacingOccurrences(of: "cm", with: "", options: .caseInsensitive)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if let valCm = Double(normalized), valCm.isFinite {
                    let clampedCm = max(1.0, min(45.0, valCm))
                    radiusCanvas = clampedCm * pointsPerCm
                }
            }
        } message: {
            Text("Enter compass radius in centimeters (minimum 1 cm). Scale matches Ruler cm.")
        }
    }

    private func arcPath(center: CGPoint, radius: CGFloat, start: Double, delta: Double) -> Path {
        var p = Path()
        p.addArc(
            center: center,
            radius: radius,
            startAngle: .radians(start),
            endAngle: .radians(start + delta),
            clockwise: delta < 0
        )
        return p
    }

    private var sweepTemplate: InkStroke {
        var ink = InkStroke(tool: strokeTool, color: strokeColor, baseWidth: strokeWidth,
                            pageIndex: pageIndex, segments: [])
        ink.authoredPaperDark = isDarkPaper
        return ink
    }

    private func makeSweepInk() -> PKStroke? {
        let angle = sweepAccumulatedRadians
        guard angle != 0 else { return nil }
        let radius = clampedRadiusCanvas
        // Use the same document-space spacing as the PencilKit outline sampler.
        let count = max(1, Int(ceil(abs(angle) * radius / 2)))
        let points = (0...count).map { index -> CGPoint in
            let theta = sweepStartAngle + angle * Double(index) / Double(count)
            return CGPoint(x: centerCanvas.x + radius * cos(theta),
                           y: centerCanvas.y + radius * sin(theta))
        }
        guard let reference = sweepReference else { return nil }
        return PencilKitStrokeBridge.referenceStroke(points, template: sweepTemplate,
                                                      sample: reference, date: sweepDate)
    }

    private func commitSweptArcStroke() {
        let total = sweepAccumulatedRadians
        guard abs(total) > 0.04 else { return }
        if dashPattern == .solid {
            // Archive the same document-space PencilKit stroke the handle displayed.
            guard let native = sweepInk ?? makeSweepInk(),
                  var ink = PencilKitStrokeBridge.convert(native, viewport: CanvasViewportTransform(),
                                                          template: sweepTemplate) else { return }
            if ink.tool == .pencil { ink.nativeInk?.guidedPencil = true }
            onCommitArcStroke(ink)
            AppLogManager.shared.log(.info, category: "CANVAS",
                "Compass sweep PencilKit tool=\(strokeTool.rawValue) width=\(strokeWidth) points=\(native.path.count) page=\(pageIndex)")
            return
        }
        let clampedTotal = total >= 0 ? min(total, 2 * .pi) : max(total, -2 * .pi)
        let steps = max(8, Int((abs(clampedTotal) / (.pi / 16.0)).rounded()))
        let dt = clampedTotal / Double(steps)
        let k = (4.0 / 3.0) * tan(dt * 0.25)

        var segs: [CubicInkSegment] = []
        let w = max(1.0, strokeWidth)
        let r = clampedRadiusCanvas
        for i in 0..<steps {
            let a0 = sweepStartAngle + Double(i) * dt
            let a1 = a0 + dt
            let p0 = Vec2(centerCanvas.x + r * cos(a0), centerCanvas.y + r * sin(a0))
            let p1 = Vec2(centerCanvas.x + r * cos(a1), centerCanvas.y + r * sin(a1))
            let cp1 = Vec2(p0.x - k * r * sin(a0), p0.y + k * r * cos(a0))
            let cp2 = Vec2(p1.x + k * r * sin(a1), p1.y - k * r * cos(a1))
            segs.append(CubicInkSegment(p0: p0, cp1: cp1, cp2: cp2, p1: p1, width0: w, width1: w))
        }
        let toolToCommit: InkToolKind = strokeTool
        let stroke = InkStroke(
            tool: toolToCommit,
            dashPattern: dashPattern,
            color: strokeColor,
            baseWidth: w,
            pageIndex: pageIndex,
            segments: segs
        )
        onCommitArcStroke(stroke)
    }
}

private struct CompassInkPreview: UIViewRepresentable {
    let stroke: PKStroke
    let viewport: CanvasViewportTransform

    func makeUIView(context: Context) -> PKCanvasView {
        let view = PKCanvasView()
        view.isUserInteractionEnabled = false
        view.overrideUserInterfaceStyle = .light
        view.backgroundColor = .clear
        view.isOpaque = false
        return view
    }

    func updateUIView(_ view: PKCanvasView, context: Context) {
        var projected = stroke
        projected.transform = stroke.transform.concatenating(viewport.inkTransform)
        view.drawing = PKDrawing(strokes: [projected])
    }
}
