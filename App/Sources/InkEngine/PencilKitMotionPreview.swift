import UIKit
import PencilKit
import DocumentModel
import InkEngineMath

/// Document-space display of saved PencilKit ink. The pen surface above
/// it holds only the current batch of screen-space strokes.
@MainActor
final class PencilKitMotionPreview: UIView {
    @MainActor private final class Patch {
        let view = UIImageView()
        var drawing = PKDrawing()
        var region = CGRect.null
        var inkBounds = CGRect.null
        var resolution: CGFloat = 0

        func replace(_ next: PKDrawing) {
            drawing = next
            inkBounds = next.strokes.isEmpty ? .null : next.bounds.insetBy(dx: -2, dy: -2)
            region = .null
            view.image = nil
        }

        func position(_ layout: NativeInkPreviewLayout, displayScale: CGFloat, moving: Bool) {
            let visible = layout.visible
            let needed = visible.intersection(inkBounds)
            guard !needed.isNull, !needed.isEmpty else { view.isHidden = true; return }
            // Bound both the captured area and the pixel dimensions. A long
            // whiteboard stroke must never allocate a document-sized image.
            let padded = visible.insetBy(dx: -visible.width * 0.25, dy: -visible.height * 0.25)
            // At rest reserve the pixel budget for visible ink. During
            // motion, overscan to avoid rerendering on every small pan.
            let crop = moving ? inkBounds.intersection(padded) : needed
            let requested = layout.rasterScale(for: crop, displayScale: displayScale)
            if region.isNull || !region.contains(needed) || (!moving && requested > resolution * 1.15) {
                let image = drawing.image(from: crop, scale: requested)
                view.image = image
                region = crop
                resolution = requested
            }
            view.frame = layout.frame(for: region)
            view.isHidden = false
        }
    }

    private let stationary = Patch()
    private let selected = Patch()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        overrideUserInterfaceStyle = .light
        clipsToBounds = true
        addSubview(stationary.view)
        addSubview(selected.view)
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    func install(base: PKDrawing?, selection: PKDrawing?) {
        if let base { stationary.replace(base) }
        selected.replace(selection ?? PKDrawing())
    }

    func update(viewport: CanvasViewportTransform, translation: Vec2, navigating: Bool) {
        let base = NativeInkPreviewLayout(size: bounds.size, offset: viewport.offset, zoom: viewport.zoom)
        let selection = NativeInkPreviewLayout(size: bounds.size, offset: viewport.offset,
                                               zoom: viewport.zoom, translation: translation)
        let scale = traitCollection.displayScale
        UIView.performWithoutAnimation {
            traitCollection.performAsCurrent {
                stationary.position(base, displayScale: scale, moving: navigating)
                selected.position(selection, displayScale: scale, moving: navigating || translation != .zero)
            }
        }
    }
}
