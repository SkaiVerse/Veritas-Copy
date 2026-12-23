import PencilKit
import SwiftUI
import UIKit

/// PF-14. A disposable control for device comparisons. Never bind the
/// drawing to SwiftUI or pass the library, renderer or editor into this view.
struct NativeCanvasTestView: UIViewControllerRepresentable {
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> NativeCanvasTestController {
        let controller = NativeCanvasTestController()
        controller.close = { dismiss() }
        return controller
    }

    func updateUIViewController(_ controller: NativeCanvasTestController, context: Context) {}
}

@MainActor
final class NativeCanvasTestController: UIViewController {
    enum Tool: String, CaseIterable {
        case pen = "Pen"
        case monoline = "Monoline"
        case fountain = "Fountain"
        case pencil = "Pencil"
        case marker = "Highlighter"
        case partial = "Partial eraser"
        case whole = "Whole eraser"

        var native: PKTool {
            switch self {
            case .pen: return PKInkingTool(.pen, color: .black)
            case .monoline: return PKInkingTool(.monoline, color: .black)
            case .fountain: return PKInkingTool(.fountainPen, color: .black)
            case .pencil: return PKInkingTool(.pencil, color: .black)
            case .marker: return PKInkingTool(.marker, color: .systemOrange)
            case .partial: return PKEraserTool(.bitmap)
            case .whole: return PKEraserTool(.vector)
            }
        }
    }

    var close: (() -> Void)?
    let canvas = PKCanvasView()
    private let history = UndoManager()
    override var undoManager: UndoManager? { history }
    private let tools = UISegmentedControl(items: Tool.allCases.map(\.rawValue))
    private let paper = UISegmentedControl(items: ["Light", "Dark"])
    private let snap = UISwitch()
    private let snapLabel = UILabel()
    var snapEnabled: Bool { VeritasSnapEnabled(canvas) }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .secondarySystemBackground
        canvas.backgroundColor = .systemBackground
        canvas.drawingPolicy = .pencilOnly
        canvas.minimumZoomScale = 0.5
        canvas.maximumZoomScale = 8
        canvas.contentSize = CGSize(width: 4096, height: 4096)
        canvas.contentInsetAdjustmentBehavior = .never
        select(.pen)
        tools.apportionsSegmentWidthsByContent = true
        tools.setContentCompressionResistancePriority(.required, for: .horizontal)
        tools.addTarget(self, action: #selector(changeTool), for: .valueChanged)
        paper.selectedSegmentIndex = traitCollection.userInterfaceStyle == .dark ? 1 : 0
        paper.addTarget(self, action: #selector(changePaper), for: .valueChanged)
        changePaper()

        let bar = UIStackView(arrangedSubviews: [
            button("Close", action: #selector(exitTest)),
            UIView(),
            paper,
            button("Undo", action: #selector(undoDrawing)),
            button("Redo", action: #selector(redoDrawing))
        ])
        bar.spacing = 8
        bar.alignment = .center
        let strip = UIScrollView()
        strip.addSubview(tools)
        tools.translatesAutoresizingMaskIntoConstraints = false
        let hint = UILabel()
        hint.font = .preferredFont(forTextStyle: .footnote)
        hint.textColor = .secondaryLabel
        hint.text = "Native PencilKit  ·  Draw with Pencil, pan or pinch with fingers. Closing discards this test."
        hint.numberOfLines = 0
        snapLabel.text = "Hold to Snap"
        snapLabel.font = .preferredFont(forTextStyle: .subheadline)
        snapLabel.numberOfLines = 0
        snap.accessibilityLabel = "Hold to Snap"
        snap.addTarget(self, action: #selector(changeSnap), for: .valueChanged)
        let options = UIStackView(arrangedSubviews: [snap, snapLabel, hint])
        options.spacing = 10
        options.alignment = .center
        snapLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for item in [bar, strip, options, canvas] as [UIView] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
        }
        let safe = view.safeAreaLayoutGuide
        let margins = view.layoutMarginsGuide
        let content = strip.contentLayoutGuide
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: safe.topAnchor),
            bar.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            bar.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            strip.topAnchor.constraint(equalTo: bar.bottomAnchor),
            strip.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            strip.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            strip.heightAnchor.constraint(equalToConstant: 44),
            tools.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            tools.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            tools.topAnchor.constraint(equalTo: content.topAnchor),
            tools.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            tools.heightAnchor.constraint(equalTo: strip.frameLayoutGuide.heightAnchor),
            tools.widthAnchor.constraint(greaterThanOrEqualTo: strip.frameLayoutGuide.widthAnchor),
            options.leadingAnchor.constraint(equalTo: margins.leadingAnchor),
            options.trailingAnchor.constraint(equalTo: margins.trailingAnchor),
            options.topAnchor.constraint(equalTo: strip.bottomAnchor, constant: 4),
            canvas.topAnchor.constraint(equalTo: options.bottomAnchor, constant: 8),
            canvas.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        canvas.becomeFirstResponder()
    }

    private func button(_ title: String, action: Selector) -> UIButton {
        let button = UIButton(type: .system)
        button.setTitle(title, for: .normal)
        button.addTarget(self, action: action, for: .touchUpInside)
        return button
    }

    func select(_ tool: Tool) {
        tools.selectedSegmentIndex = Tool.allCases.firstIndex(of: tool) ?? 0
        canvas.tool = tool.native
        updateRecognition()
    }

    @objc private func changeSnap() { setSnap(snap.isOn) }

    func setSnap(_ enabled: Bool) {
        snap.isOn = enabled
        updateRecognition()
    }

    private func updateRecognition() {
        // Enable only PencilKit's recognition switch. Leave preview, commit
        // and undo to the system without arming the editor's capture callback.
        let requested = snap.isOn && canvas.tool is PKInkingTool
        VeritasConfigureSnap(canvas, requested)
        if requested && !snapEnabled {
            snap.isOn = false
            snap.isEnabled = false
            snapLabel.text = "Hold to Snap unavailable"
        }
    }

    @objc private func changeTool() {
        let index = tools.selectedSegmentIndex
        guard Tool.allCases.indices.contains(index) else { return }
        select(Tool.allCases[index])
    }

    @objc private func changePaper() {
        canvas.overrideUserInterfaceStyle = paper.selectedSegmentIndex == 1 ? .dark : .light
    }

    @objc private func undoDrawing() { canvas.undoManager?.undo() }
    @objc private func redoDrawing() { canvas.undoManager?.redo() }
    @objc private func exitTest() { close?() }
}
