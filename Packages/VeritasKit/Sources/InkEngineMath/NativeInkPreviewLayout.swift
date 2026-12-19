import Foundation
import DocumentModel

/// Screen placement of a PencilKit image whose crop is in document points.
/// Panning, pinching and dragging never change the stored crop's origin.
public struct NativeInkPreviewLayout {
    private let origin: CGPoint
    private let zoom: CGFloat
    public let visible: CGRect

    public init(size: CGSize, offset: CGPoint, zoom: CGFloat, translation: Vec2 = .zero) {
        precondition(zoom > 0)
        self.zoom = zoom
        let start = CGPoint(x: offset.x + CGFloat(translation.x) * zoom,
                            y: offset.y + CGFloat(translation.y) * zoom)
        origin = start
        visible = CGRect(x: -start.x / zoom, y: -start.y / zoom,
                         width: size.width / zoom, height: size.height / zoom)
    }

    public func frame(for crop: CGRect) -> CGRect {
        CGRect(x: origin.x + crop.minX * zoom, y: origin.y + crop.minY * zoom,
               width: crop.width * zoom, height: crop.height * zoom)
    }

    public func rasterScale(for crop: CGRect, displayScale: CGFloat) -> CGFloat {
        let pixelBudget = sqrt(4_000_000 / max(1, crop.width * crop.height))
        return min(zoom * max(1, displayScale), pixelBudget, 3072 / max(1, max(crop.width, crop.height)))
    }
}
