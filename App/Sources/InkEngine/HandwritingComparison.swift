import SwiftUI
import MetalKit
import DocumentModel
import InkEngineMath

/// Scratch space only. This pad has no persistent storage and does not use the editor undo history.
struct HandwritingPractice: View {
    @Environment(\.dismiss) private var dismiss
    @State private var tool: InkToolKind = .pen
    @State private var width = 3.0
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
                .onChange(of: tool) { _, _ in erasing = false }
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
                    Slider(value: $width, in: 1...20, step: 0.5)
                    Text(width, format: .number.precision(.fractionLength(1))).monospacedDigit()
                }
                PracticeCanvas(tool: tool, width: width, eraser: erasing ? eraseMode : nil)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.secondary.opacity(0.35)))
                    .id(clearID)
                Text("Try dots, loops, pressure and tilt. Watch the ink as you lift the Pencil. These samples disappear when you close this screen.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
            .navigationTitle("Try PencilKit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Clear") { clearID = UUID() } }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

private struct PracticeCanvas: UIViewRepresentable {
    let tool: InkToolKind
    let width: Double
    let eraser: EraserMode?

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
        view.practiceCommit = { [weak view] ink in
            index.insert(ink)
            view?.mtkView.setNeedsDisplay()
        }
        return view
    }

    func updateUIView(_ view: InkCanvasView, context: Context) {
        view.activeTool = eraser == nil ? (ActiveEditorTool(rawValue: tool.rawValue) ?? .pen) : .eraser
        view.eraserMode = eraser ?? .partial
        view.eraserRadius = width
        view.activeColor = tool == .highlighter ? ColorRGBA(hex: "#E59B18").withAlpha(0.45) : .black
        view.activeBaseWidth = width
        view.nativeAdjustment = ToolbarToolStyleState.loadPersisted().nativeAdjustments[tool.rawValue] ?? NativeInkAdjustment()
        view.updateWritingSurface(documentID: context.coordinator.identifier)
    }
}
