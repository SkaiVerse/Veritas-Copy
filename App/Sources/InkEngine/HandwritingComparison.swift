import SwiftUI
import MetalKit
import PencilKit
import DocumentModel
import InkEngineMath

/// Scratch space only. This pad has no persistent storage and does not use the editor undo history.
struct HandwritingPractice: View {
    @Environment(\.dismiss) private var dismiss
    @State private var tool: InkToolKind = .applePen
    @State private var width = NativeBrushWidths.standard(.applePen)
    @State private var radius = ToolbarToolStyleState.loadPersistedEraserRadius()
    @State private var reading = ""
    @State private var erasing = false
    @State private var eraseMode: EraserMode = .partial
    @State private var clearID = UUID()

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Picker("Tool", selection: $tool) {
                    Text("Ballpoint").tag(InkToolKind.pen)
                    Text("Fountain").tag(InkToolKind.fountain)
                    Text("Pencil").tag(InkToolKind.pencil)
                    Text("Pen").tag(InkToolKind.applePen)
                    Text("Marker").tag(InkToolKind.highlighter)
                }
                .pickerStyle(.segmented)
                .onChange(of: tool) { _, kind in
                    erasing = false
                    reading = ""
                    width = NativeBrushWidths.standard(kind)
                }
                HStack {
                    Toggle("Eraser", isOn: $erasing).fixedSize()
                    if erasing {
                        Picker("Eraser mode", selection: $eraseMode) {
                            Text("Partial").tag(EraserMode.partial)
                            Text("Whole").tag(EraserMode.whole)
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 170)
                    }
                    Text(erasing ? "Radius" : "Width")
                    if erasing {
                        Slider(value: $radius, in: NativeBrushWidths.eraserRange, step: 0.5)
                    } else {
                        let limits = PencilKitStrokeBridge.inkType(tool).validWidthRange
                        Slider(value: $width, in: Double(limits.lowerBound)...Double(limits.upperBound))
                    }
                    Text(erasing ? radius : width, format: .number.precision(.fractionLength(1))).monospacedDigit()
                }
                PracticeCanvas(tool: tool, width: width, radius: radius, eraser: erasing ? eraseMode : nil,
                               reading: $reading)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.35)))
                    .id(clearID)
                Text(reading.isEmpty ? "Try a light-to-firm line with Pen or Fountain. These samples disappear when you close this screen." : reading)
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle("Try PencilKit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Clear") { reading = ""; clearID = UUID() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

private struct PracticeCanvas: UIViewRepresentable {
    let tool: InkToolKind
    let width: Double
    let radius: Double
    let eraser: EraserMode?
    @Binding var reading: String

    final class Coordinator {
        let identifier = UUID()
        let index = SpatialStrokeIndex()
    }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> InkCanvasView {
        let view = InkCanvasView(frame: .zero)
        view.layoutMode = .whiteboard
        view.settings.fingerPansOnly = true
        view.isActiveSplitPane = false
        view.hasErasableShapesOrTapes = false
        let index = context.coordinator.index
        view.spatialIndex = index
        view.renderer?.committedStrokesProvider = { [weak view] rect in
            let strokes = index.queryStrokes(in: rect)
            return view?.metalStrokes(in: strokes) ?? strokes
        }
        let feedback = $reading
        view.practiceCommit = { [weak view] ink in
            index.insert(ink)
            view?.mtkView.setNeedsDisplay()
            // Read the native stroke after capture. Never use these values
            // to alter the live brush or to infer hardware capabilities.
            guard let first = ink.segments.first else { return }
            var low = first.force0, high = first.force0
            var thin = first.width0, thick = first.width0
            for segment in ink.segments {
                low = min(low, segment.force1)
                high = max(high, segment.force1)
                thin = min(thin, segment.width1)
                thick = max(thick, segment.width1)
            }
            feedback.wrappedValue = String(format: "Last PencilKit stroke    Force %.2f–%.2f    Width %.2f–%.2f pt",
                                           low, high, thin, thick)
        }
        return view
    }

    func updateUIView(_ view: InkCanvasView, context: Context) {
        view.activeTool = eraser == nil ? (ActiveEditorTool(rawValue: tool.rawValue) ?? .pen) : .eraser
        view.eraserMode = eraser ?? .partial
        view.eraserRadius = radius
        view.activeColor = tool == .highlighter ? ColorRGBA(hex: "#E59B18").withAlpha(0.45) : .black
        view.activeBaseWidth = width
        view.brushResponse = ToolbarToolStyleState.loadPersisted().brushResponses[tool.rawValue] ?? BrushResponse()
        view.updateWritingSurface(documentID: context.coordinator.identifier)
    }
}
