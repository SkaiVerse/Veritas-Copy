import UIKit
import PencilKit
import DocumentModel
import InkEngineMath

/// Document-space display of saved PencilKit ink. The pen surface above
/// it holds only the current batch of screen-space strokes.
@MainActor
final class PencilKitMotionPreview: UIView {
    @MainActor private final class Patch: NSObject, PKCanvasViewDelegate {
        let view = UIView()
        private let bitmap = UIImageView()

        override init() {
            super.init()
            view.isUserInteractionEnabled = false
            view.addSubview(bitmap)
        }
        private var tiles: PKCanvasView?
        private var tileRegion = CGRect.null
        private var tileScale: CGFloat = 0
        private var useTiles = false
        private var tilesReady = false
        private var wantsTiles = false
        var drawing = PKDrawing()
        private var cachedImage: UIImage?
        var region = CGRect.null
        var inkBounds = CGRect.null
        var resolution: CGFloat = 0

        private var previousVisible = CGRect.null
        private var eraseRegion = CGRect.null

        func replace(_ next: PKDrawing, native: Bool, preserveGrid: Bool = false) {
            eraseRegion = preserveGrid && !next.strokes.isEmpty ? region : .null
            useTiles = native && !next.strokes.isEmpty
            // A late render callback must never expose older ink after an
            // erase, undo or document replacement.
            discardTiles()
            cachedImage = nil
            drawing = next
            inkBounds = next.strokes.isEmpty ? .null : next.bounds.insetBy(dx: -2, dy: -2)
            region = .null
            // Keep the previous image until position installs the replacement
            // in the same transaction. Empty drawings must clear immediately.
            if next.strokes.isEmpty { bitmap.image = nil; view.isHidden = true }
        }

        private func discardTiles() {
            tiles?.delegate = nil
            tiles?.removeFromSuperview()
            tiles = nil
            tilesReady = false
            tileRegion = .null
        }

        func canvasViewDidFinishRendering(_ canvasView: PKCanvasView) {
            guard canvasView === tiles, !canvasView.drawing.strokes.isEmpty else { return }
            tilesReady = true
            if wantsTiles { revealTiles(canvasView) }
        }

        private func revealTiles(_ canvas: PKCanvasView) {
            UIView.performWithoutAnimation {
                canvas.alpha = 1
                bitmap.isHidden = true
            }
        }

        // PKDrawing.image is a useful navigation cache, but a scaled bitmap
        // can smooth away the grain visible on the input canvas. Reproject
        // the archived strokes on a non-interactive PencilKit canvas at rest.
        private func showTiles(_ layout: NativeInkPreviewLayout, needed: CGRect) {
            let scale = layout.zoom
            guard scale.isFinite, scale > 0 else { return }
            // The tile view belongs to a document rect, not the entire screen.
            // Moving the rect moves its ink even if PencilKit reuses cached tiles.
            if let canvas = tiles, tileRegion.contains(needed), tileScale == scale {
                canvas.frame = layout.frame(for: tileRegion)
                if tilesReady { revealTiles(canvas) }
                return
            }
            discardTiles()
            tileRegion = needed
            tileScale = scale
            let canvas = PKCanvasView(frame: layout.frame(for: tileRegion))
            canvas.isUserInteractionEnabled = false
            canvas.isScrollEnabled = false
            canvas.contentInsetAdjustmentBehavior = .never
            canvas.overrideUserInterfaceStyle = .light
            canvas.backgroundColor = .clear
            canvas.isOpaque = false
            canvas.alpha = 0
            canvas.contentSize = canvas.bounds.size
            tiles = canvas
            view.addSubview(canvas)
            canvas.delegate = self
            let projection = CGAffineTransform(a: scale, b: 0, c: 0, d: scale,
                tx: -tileRegion.minX * scale, ty: -tileRegion.minY * scale)
            canvas.drawing = PKDrawing(strokes: drawing.strokes.map { original in
                var projected = original
                projected.transform = original.transform.concatenating(projection)
                return projected
            })
        }

        func position(_ layout: NativeInkPreviewLayout, displayScale: CGFloat, moving: Bool,
                      sourceVisible: CGRect? = nil) {
            let visible = sourceVisible ?? layout.visible
            defer {
                previousVisible = visible
                eraseRegion = .null
            }
            let needed = visible.intersection(inkBounds)
            wantsTiles = useTiles && layout.usesNativeTiles(moving: moving)
            guard !needed.isNull, !needed.isEmpty else {
                wantsTiles = false
                view.isHidden = true
                return
            }
            view.frame = layout.frame(for: layout.visible)
            view.isHidden = false
            // If the selection is already showing finished PencilKit tiles,
            // carry those exact pixels with the wrapper. Never reveal a late
            // tile over a moving bitmap or request new tiles mid-gesture.
            let carryingTiles = sourceVisible != nil && tiles?.alpha == 1 && bitmap.isHidden
            if (wantsTiles || carryingTiles) && tilesReady && tileRegion.contains(needed) && tileScale == layout.zoom {
                showTiles(layout, needed: needed)
                return
            }
            // Keep one visible copy throughout the handoff. Use the exact
            // same crop during motion and while a new tile set is pending.
            tiles?.alpha = 0
            // Bound both the captured area and the pixel dimensions. A long
            // whiteboard stroke must never allocate a document-sized image.
            let padded = visible.insetBy(dx: -visible.width * 0.25, dy: -visible.height * 0.25)
            // At rest reserve the pixel budget for visible ink. During
            // motion, overscan to avoid rerendering on every small pan.
            let crop = moving ? inkBounds.intersection(padded)
                : layout.eraseCrop(needed: needed, previous: eraseRegion, previousVisible: previousVisible)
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
                cachedImage = image
                region = crop
                resolution = requested
            }
            if bitmap.image !== cachedImage { bitmap.image = cachedImage }
            bitmap.frame = layout.frame(for: region)
            bitmap.isHidden = false
            if wantsTiles { showTiles(layout, needed: needed) }
        }
    }

    private let stationary = Patch()
    private let selected = Patch()
    // Zero-origin wrapper so the patch can keep laying out its untransformed
    // bitmap and tiles. Only the wrapper moves during a lasso transform.
    private let selectionContainer = UIView(frame: .zero)
    private struct Projection: Equatable {
        let viewport: CanvasViewportTransform
        let translation: Vec2
        let affine: CGAffineTransform?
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
        addSubview(selectionContainer)
        selectionContainer.addSubview(selected.view)
    }

    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    func install(base: PKDrawing?, selection: PKDrawing?,
                 nativeBase: Bool = false, nativeSelection: Bool = false,
                 preserveEraseGrid: Bool = false) {
        lastProjection = nil
        if let base { stationary.replace(base, native: nativeBase, preserveGrid: preserveEraseGrid) }
        selected.replace(selection ?? PKDrawing(), native: nativeSelection)
    }

    func update(viewport: CanvasViewportTransform, translation: Vec2, navigating: Bool, affine: CGAffineTransform? = nil) {
        let next = Projection(viewport: viewport, translation: translation, affine: affine, size: bounds.size,
                              scale: traitCollection.displayScale, navigating: navigating)
        guard next != lastProjection else { return }
        let updateBase = lastProjection?.viewport != viewport || lastProjection?.size != bounds.size ||
            lastProjection?.scale != next.scale || lastProjection?.navigating != navigating
        lastProjection = next
        let base = NativeInkPreviewLayout(size: bounds.size, offset: viewport.offset, zoom: viewport.zoom)
        let selection = NativeInkPreviewLayout(size: bounds.size, offset: viewport.offset,
                                               zoom: viewport.zoom, translation: translation)
        let scale = traitCollection.displayScale
        UIView.performWithoutAnimation {
            traitCollection.performAsCurrent {
                if updateBase { stationary.position(base, displayScale: scale, moving: navigating) }
                let screen = viewport.inkTransform
                selectionContainer.transform = affine.map {
                    screen.inverted().concatenating($0).concatenating(screen)
                } ?? .identity
                let source = affine.map { selection.visible.applying($0.inverted()) }
                selected.position(selection, displayScale: scale, moving: navigating || translation != .zero || affine != nil,
                                  sourceVisible: source)
            }
        }
    }
}
