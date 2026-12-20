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
            // Keep the previous image until position installs the replacement
            // in the same transaction. Empty drawings must clear immediately.
            if next.strokes.isEmpty { view.image = nil; view.isHidden = true }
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
                let started = CACurrentMediaTime()
                let image = drawing.image(from: crop, scale: requested)
                let elapsed = CACurrentMediaTime() - started
                if elapsed >= 0.1 {
                    AppLogManager.shared.log(.warning, category: "PERF",
                        "PencilKit image took \(Int(elapsed * 1000))ms, strokes=\(drawing.strokes.count) moving=\(moving)")
                }
                view.layer.removeAllAnimations()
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
    private struct Projection: Equatable {
        let viewport: CanvasViewportTransform
        let translation: Vec2
        let size: CGSize
        let scale: CGFloat
        let navigating: Bool
    }
    private var lastProjection: Projection?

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
        lastProjection = nil
        if let base { stationary.replace(base) }
        selected.replace(selection ?? PKDrawing())
    }

    func update(viewport: CanvasViewportTransform, translation: Vec2, navigating: Bool) {
        let next = Projection(viewport: viewport, translation: translation, size: bounds.size,
                              scale: traitCollection.displayScale, navigating: navigating)
        guard next != lastProjection else { return }
        lastProjection = next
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
