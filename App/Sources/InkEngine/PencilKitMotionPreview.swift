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
        private struct Cell: Hashable {
            let x: Int
            let y: Int
        }
        private var cells: [Cell: CALayer] = [:]
        private var cellImages: [Cell: CGImage] = [:]
        private var cellOrigin = CGPoint.zero
        private var cellScale: CGFloat = 0
        private let cellPixels: CGFloat = 256
        private var needsCellUpdate = false
        private var cellFilter: CALayerContentsFilter?
        private let isSelection: Bool
        private var containsCuts = false
        private var reducedSize = CGSize.zero

        init(selection: Bool) {
            isSelection = selection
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
        private var patchPixels: CGRect?
        private var sampledRaster: CGImage?
        var raster: (image: CGImage, region: CGRect)? {
            // Diagnostic readback only. Normal editing never assembles a
            // page-sized copy of the cell pixels for a local cut.
            guard !region.isNull, !cellImages.isEmpty else { return nil }
            if sampledRaster == nil {
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                let size = CGSize(width: (region.width * resolution).rounded(),
                                  height: (region.height * resolution).rounded())
                sampledRaster = UIGraphicsImageRenderer(size: size, format: format).image { context in
                    context.cgContext.interpolationQuality = .none
                    for (key, pixels) in cellImages {
                        guard let cell = cells[key] else { continue }
                        UIImage(cgImage: pixels).draw(in: cell.frame, blendMode: .copy, alpha: 1)
                    }
                }.cgImage
            }
            guard let image = sampledRaster else { return nil }
            return (image, region)
        }
        var region = CGRect.null
        var inkBounds = CGRect.null
        var resolution: CGFloat = 0

        private var previousVisible = CGRect.null
        private var eraseRegion = CGRect.null

        private(set) var lastDamage: CGRect?
        private(set) var redrawReason = ""
        private var identities: [PencilKitDisplay.Entry]?
        private var patchSource: CGRect?

        // Compare ordered strokes, including masks, style and placement. An
        // insertion or deletion can shift every subsequent array index.
        private func changedBounds(_ next: PKDrawing, keys: [PencilKitDisplay.Entry]?) -> CGRect? {
            // A freshly serialized PKDrawing is not a stable stroke key.
            // Without matching document metadata, redraw from current ink.
            guard let identities, let keys else { return nil }
            let old = drawing.strokes
            let new = next.strokes
            guard identities.count == old.count, keys.count == new.count else { return nil }
            // Cut fragments are appended, so a prefix/suffix diff treated every
            // intervening stroke as edited. Match survivors by ID and verify
            // their relative paint order before preserving any pixels.
            var oldIndex: [UUID: Int] = [:]
            for (index, entry) in identities.enumerated() {
                guard oldIndex.updateValue(index, forKey: entry.id) == nil else { return nil }
            }
            var seen = Set<UUID>()
            var last = -1
            var dirty = CGRect.null
            for (index, entry) in keys.enumerated() {
                guard seen.insert(entry.id).inserted else { return nil }
                if let prior = oldIndex.removeValue(forKey: entry.id) {
                    if identities[prior] == entry {
                        guard prior > last else { return nil }
                        last = prior
                        continue
                    }
                    dirty = dirty.union(old[prior].renderBounds)
                }
                dirty = dirty.union(new[index].renderBounds)
            }
            for index in oldIndex.values { dirty = dirty.union(old[index].renderBounds) }
            guard last >= 0, !dirty.isNull, !dirty.isInfinite else { return nil }
            return dirty.insetBy(dx: -2, dy: -2)
        }

        func replace(_ next: PKDrawing, native: Bool, preserveGrid: Bool = false,
                     entries: [PencilKitDisplay.Entry]? = nil) {
            let keys = entries?.count == next.strokes.count ? entries : nil
            lastDamage = nil
            patchSource = nil
            redrawReason = "no previous raster"
            if preserveGrid, !isSelection, !cellImages.isEmpty, !region.isNull {
                if let damage = changedBounds(next, keys: keys) {
                    patchSource = damage
                    redrawReason = "no visible damage"
                } else {
                    redrawReason = "no isolated edit or mismatched stroke entries"
                }
            }
            identities = keys
            eraseRegion = preserveGrid && !next.strokes.isEmpty ? region : .null
            useTiles = native && !next.strokes.isEmpty
            // A late render callback must never expose older ink after an
            // erase, undo or document replacement.
            discardTiles()
            cachedImage = nil
            drawing = next
            containsCuts = next.strokes.contains { $0.mask != nil }
            reducedSize = .zero
            inkBounds = next.strokes.isEmpty ? .null : next.bounds.insetBy(dx: -2, dy: -2)
            region = .null
            // Keep the previous image until position installs the replacement
            // in the same transaction. Empty drawings must clear immediately.
            if next.strokes.isEmpty {
                bitmap.image = nil
                clearCells()
                view.isHidden = true
            }
        }

        private func clearCells() {
            for layer in cells.values { layer.removeFromSuperlayer() }
            cells.removeAll()
            cellImages.removeAll()
            sampledRaster = nil
            cellScale = 0
            cellFilter = nil
        }

        // A variable-sized UIImageView resamples even identical source pixels
        // differently as its bounds grow. Present the stationary raster in
        // non-overlapping, fixed-size pieces. Edge cells have transparent
        // padding so a change to the crop cannot change their sampling.
        private func displayCells(_ layout: NativeInkPreviewLayout, filter: CALayerContentsFilter) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            // The container carries pan and pinch. Cell coordinates stay in
            // backing pixels, so a viewport tick never relays out each cell.
            let frame = layout.frame(for: region)
            let scale = layout.zoom / resolution
            bitmap.bounds = CGRect(origin: .zero, size: CGSize(width: region.width * resolution,
                                                               height: region.height * resolution))
            bitmap.center = CGPoint(x: frame.midX, y: frame.midY)
            bitmap.transform = CGAffineTransform(scaleX: scale, y: scale)
            if cellFilter != filter {
                for layer in cells.values { layer.minificationFilter = filter }
                cellFilter = filter
            }
            let side = cellPixels / resolution
            if needsCellUpdate, let image = cachedImage {
                needsCellUpdate = false
                sampledRaster = nil
                let reuse = patchPixels != nil && cellScale == resolution && !cells.isEmpty
                if !reuse {
                    // Anchor to this raster's actual pixel grid, including
                    // budget-limited scales and fractional viewport offsets.
                    cellOrigin = region.origin
                    cellScale = resolution
                }
                let left = ((region.minX - cellOrigin.x) * resolution).rounded()
                let top = ((region.minY - cellOrigin.y) * resolution).rounded()
                let size = CGSize(width: (region.width * resolution).rounded(),
                                  height: (region.height * resolution).rounded())
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.opaque = false
                let renderer = UIGraphicsImageRenderer(size: CGSize(width: cellPixels, height: cellPixels),
                                                       format: format)
                var remaining = cells
                for y in Int(floor(top / cellPixels))..<Int(ceil((top + size.height) / cellPixels)) {
                    for x in Int(floor(left / cellPixels))..<Int(ceil((left + size.width) / cellPixels)) {
                        let key = Cell(x: x, y: y)
                        let existing = remaining.removeValue(forKey: key)
                        let rect = CGRect(x: cellOrigin.x + CGFloat(x) * side,
                                          y: cellOrigin.y + CGFloat(y) * side, width: side, height: side)
                        let layer = existing ?? CALayer()
                        if existing == nil {
                            bitmap.layer.addSublayer(layer)
                            cells[key] = layer
                        }
                        let offset = CGPoint(x: left - CGFloat(x) * cellPixels,
                                             y: top - CGFloat(y) * cellPixels)
                        layer.frame = CGRect(x: -offset.x, y: -offset.y, width: cellPixels, height: cellPixels)
                        layer.minificationFilter = filter
                        if reuse, let pixels = patchPixels {
                            if existing != nil, let lastDamage, !lastDamage.intersects(rect) { continue }
                            let local = pixels.offsetBy(dx: offset.x, dy: offset.y)
                            let previous = cellImages[key]
                            let updated = renderer.image { context in
                                context.cgContext.interpolationQuality = .none
                                if let previous {
                                    UIImage(cgImage: previous).draw(at: .zero, blendMode: .copy, alpha: 1)
                                }
                                context.cgContext.clear(local)
                                image.draw(in: local, blendMode: .copy, alpha: 1)
                            }.cgImage
                            layer.contents = updated
                            cellImages[key] = updated
                            continue
                        }
                        // A full refresh can share one backing image across
                        // all complete cells. Copy edits independently so
                        // successive cuts never retain a history of rasters.
                        if !reuse, image.imageOrientation == .up, let source = image.cgImage,
                           CGFloat(source.width) == size.width, CGFloat(source.height) == size.height,
                           CGRect(origin: .zero, size: size).contains(layer.frame),
                           let crop = source.cropping(to: layer.frame) {
                            layer.contents = crop
                            cellImages[key] = crop
                            continue
                        }
                        let rendered = renderer.image { context in
                            context.cgContext.interpolationQuality = .none
                            image.draw(in: CGRect(origin: offset, size: size), blendMode: .copy, alpha: 1)
                        }.cgImage
                        cellImages[key] = rendered
                        layer.contents = rendered
                    }
                }
                for (key, layer) in remaining {
                    layer.removeFromSuperlayer()
                    cells.removeValue(forKey: key)
                    cellImages.removeValue(forKey: key)
                }
                cachedImage = nil
                patchPixels = nil
            }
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
        // selected graphite on a non-interactive PencilKit canvas at rest.
        private func showTiles(_ layout: NativeInkPreviewLayout, needed: CGRect) {
            let scale = layout.zoom
            guard scale.isFinite, scale > 0 else { return }
            // The tile view belongs to a document rect, not the entire screen.
            // Moving the rect moves its ink even if PencilKit reuses cached tiles.
            if let canvas = tiles, tileRegion.contains(needed), tileScale == scale {
                canvas.transform = .identity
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

        // For a narrow horizontal or vertical resize, filter only the compressed
        // direction. Always sample the original patch, never a previous reduction.
        private func displayBitmap(edit: CGAffineTransform?) {
            guard let original = cachedImage else { return }
            let pixels = CGSize(width: original.size.width * original.scale,
                                height: original.size.height * original.scale)
            var target = pixels
            if let edit, isSelection {
                let sx = hypot(edit.a, edit.b), sy = hypot(edit.c, edit.d)
                if sx > 0, sy > 0 {
                    while target.width > 2 && target.width >= pixels.width * sx * 2 {
                        target.width = ceil(target.width / 2)
                    }
                    while target.height > 2 && target.height >= pixels.height * sy * 2 {
                        target.height = ceil(target.height / 2)
                    }
                }
            }
            guard reducedSize != target else { return }
            reducedSize = target
            guard target != pixels else { bitmap.image = original; return }
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            bitmap.image = UIGraphicsImageRenderer(size: target, format: format).image { context in
                context.cgContext.interpolationQuality = .high
                original.draw(in: CGRect(origin: .zero, size: target))
            }
        }

        func position(_ layout: NativeInkPreviewLayout, displayScale: CGFloat, moving: Bool,
                      edit: CGAffineTransform? = nil) {
            let sourceVisible = edit.map { layout.visible.applying($0.inverted()) }
            let visible = sourceVisible ?? layout.visible
            defer {
                patchSource = nil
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
            // During a pinch keep the already-rendered native pixels in
            // document coordinates. A drawing replacement discards this
            // canvas synchronously, so erased content cannot ride along.
            if moving, tilesReady, let canvas = tiles, canvas.alpha == 1,
               bitmap.isHidden, tileRegion.contains(needed), tileScale > 0 {
                let destination = layout.frame(for: tileRegion)
                let scale = layout.zoom / tileScale
                canvas.transform = CGAffineTransform(scaleX: scale, y: scale)
                canvas.center = CGPoint(x: destination.midX, y: destination.midY)
                return
            }
            if wantsTiles && tilesReady && tileRegion.contains(needed) && tileScale == layout.zoom {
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
            // The first partial cut must not switch the sampling density of
            // every other stroke on the page.
            let detail = displayScale * 2
            let fits = isSelection && layout.rasterScale(for: inkBounds, displayScale: detail) >= layout.zoom * displayScale
            var crop = fits ? inkBounds : (moving ? inkBounds.intersection(padded)
                : layout.eraseCrop(needed: needed, previous: eraseRegion, previousVisible: previousVisible))
            // A mask or restored stroke can extend the drawing's reported
            // bounds. Grow the backing store on the existing pixel grid when
            // the viewport and sampling budget still allow a 1:1 copy.
            if !moving, patchSource != nil, previousVisible == visible, resolution > 0 {
                let expanded = eraseRegion.union(needed)
                if layout.rasterScale(for: expanded, displayScale: detail) == resolution {
                    crop = expanded
                }
            }
            // A cut in a single stroke must not trigger page-wide refinement
            // mid-pinch. Only the isolated selection needs live mask detail.
            let translating = isSelection && !fits && moving && edit?.a == 1 && edit?.d == 1 &&
                edit?.b == 0 && edit?.c == 0
            let requested = translating
                ? layout.translationScale(ink: inkBounds, paddedViewport: padded, displayScale: detail)
                : layout.rasterScale(for: crop, displayScale: detail)
            guard requested.isFinite, requested > 0 else { return }
            let refine = moving ? (isSelection && edit == nil && containsCuts && requested >= resolution * 2)
                                : requested > resolution * 1.15
            if region.isNull || !region.contains(needed) || refine {
                // A new raster after navigation must never inherit an older
                // edit's damage rectangle, even at the same resolution.
                lastDamage = nil
                let started = CACurrentMediaTime()
                // Quantize both edges to a document pixel grid. A different
                // extremal stroke after undo must not shift every other sample.
                let grid = CGAffineTransform(scaleX: requested, y: requested)
                let previous = patchSource != nil && previousVisible == visible && resolution == requested
                    ? eraseRegion : CGRect.null
                var aligned = isSelection || moving
                    ? crop.applying(grid).integral.applying(grid.inverted())
                    : layout.stationaryCrop(crop, resolution: requested, previous: previous)
                let image: UIImage
                patchPixels = nil
                if let damage = patchSource, !moving, previousVisible == visible,
                   resolution == requested, cellScale == requested, !cells.isEmpty,
                   !eraseRegion.isNull, crop.contains(eraseRegion),
                   damage.intersects(aligned), !damage.contains(aligned) {
                    if crop == eraseRegion { aligned = eraseRegion }
                    let origin = aligned.origin
                    let area = damage.intersection(aligned)
                    let pixels = area.offsetBy(dx: -origin.x, dy: -origin.y).applying(grid).integral
                    let rect = pixels.applying(grid.inverted()).offsetBy(dx: origin.x, dy: origin.y)
                    lastDamage = rect
                    patchPixels = pixels
                    image = drawing.image(from: rect, scale: requested)
                } else {
                    if patchSource != nil {
                        redrawReason = "moving=\(moving) sameView=\(previousVisible == visible) scale=\(resolution)->\(requested) old=\(eraseRegion) crop=\(crop) damage=\(String(describing: patchSource))"
                    }
                    image = drawing.image(from: aligned, scale: requested)
                }
                let elapsed = CACurrentMediaTime() - started
                if elapsed >= 0.1 {
                    AppLogManager.shared.log(.warning, category: "PERF",
                        "PencilKit image took \(Int(elapsed * 1000))ms, strokes=\(drawing.strokes.count) moving=\(moving)")
                }
                view.layer.removeAllAnimations()
                cachedImage = image
                needsCellUpdate = !isSelection
                reducedSize = .zero
                region = aligned
                resolution = requested
            }
            // A trilinear mip chain depends on the dimensions of the entire
            // texture. Growing an odd-sized crop can change the filtered
            // edge of a distant stroke. Sample the base directly at normal
            // density. Keep mip filtering for selections and zoomed-out caches.
            // Starting a pan alone must never toggle the filter.
            let needsMipmaps = isSelection || resolution > layout.zoom * max(1, detail)
            bitmap.layer.minificationFilter = needsMipmaps ? .trilinear : .linear
            if isSelection {
                bitmap.frame = layout.frame(for: region)
                displayBitmap(edit: edit)
            } else {
                displayCells(layout, filter: bitmap.layer.minificationFilter)
            }
            bitmap.isHidden = false
            if wantsTiles { showTiles(layout, needed: needed) }
        }
    }

    private let stationary = Patch(selection: false)
    var stationaryDamage: CGRect? { stationary.lastDamage }
    var stationaryRaster: (image: CGImage, region: CGRect)? { stationary.raster }
    var stationaryRedrawReason: String { stationary.redrawReason }
    private let selected = Patch(selection: true)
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
    // The editor's shape layer and the document ink are separate views.
    // Publish only the latest replacement in the matching SwiftUI update.
    private struct PendingInk {
        let base: PKDrawing?
        let selection: PKDrawing?
        let nativeSelection: Bool
        let preserveGrid: Bool
        let entries: [PencilKitDisplay.Entry]?
    }
    private var shapeRevision: UUID?
    private var pendingInk: PendingInk?
    var awaitingShapes: Bool { shapeRevision != nil }
    // Preserve the original view in place. Moving it into the preview
    // would change its mask and coordinate space during the transition.
    private var retiringSnap: UIView?

    func keepSnapUntilPresentation(_ view: UIView) {
        releaseSnap()
        guard awaitingShapes else { view.removeFromSuperview(); return }
        view.isUserInteractionEnabled = false
        retiringSnap = view
    }

    func releaseSnap() {
        retiringSnap?.removeFromSuperview()
        retiringSnap = nil
    }

    func expectShapeInk(revision: UUID) {
        if shapeRevision != revision { pendingInk = nil }
        shapeRevision = revision
    }

    func presentShapeInk(revision: UUID) -> Bool {
        guard revision == shapeRevision else { return false }
        shapeRevision = nil
        // The first shape often has no preceding native batch to install.
        releaseSnap()
        guard let ink = pendingInk else { return false }
        pendingInk = nil
        install(base: ink.base, selection: ink.selection, nativeSelection: ink.nativeSelection,
                preserveEraseGrid: ink.preserveGrid, entries: ink.entries)
        return true
    }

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
                 nativeSelection: Bool = false,
                 preserveEraseGrid: Bool = false, entries: [PencilKitDisplay.Entry]? = nil) {
        if awaitingShapes {
            pendingInk = PendingInk(base: base ?? pendingInk?.base, selection: selection,
                                    nativeSelection: nativeSelection, preserveGrid: preserveEraseGrid,
                                    entries: base == nil ? pendingInk?.entries : entries)
            return
        }
        lastProjection = nil
        // A single guided Pencil fragment must never turn the entire page
        // into a new PKCanvasView after every cut. Keep one owner for the
        // stationary PKDrawing, including its masks, texture and random seeds.
        if let base { stationary.replace(base, native: false, preserveGrid: preserveEraseGrid, entries: entries) }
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
                selected.position(selection, displayScale: scale, moving: navigating || translation != .zero || affine != nil,
                                  edit: affine)
            }
        }
    }
}
