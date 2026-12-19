import Foundation
import CoreGraphics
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
        let startX: CGFloat = offset.x + CGFloat(translation.x) * zoom
        let startY: CGFloat = offset.y + CGFloat(translation.y) * zoom
        origin = CGPoint(x: startX, y: startY)
        let topLeft = CGPoint(x: -startX / zoom, y: -startY / zoom)
        let extent = CGSize(width: size.width / zoom, height: size.height / zoom)
        visible = CGRect(origin: topLeft, size: extent)
    }

    public func frame(for crop: CGRect) -> CGRect {
        let x: CGFloat = origin.x + crop.minX * zoom
        let y: CGFloat = origin.y + crop.minY * zoom
        let extent = CGSize(width: crop.width * zoom, height: crop.height * zoom)
        return CGRect(origin: CGPoint(x: x, y: y), size: extent)
    }

    public func rasterScale(for crop: CGRect, displayScale: CGFloat) -> CGFloat {
        let area: CGFloat = max(1, crop.width * crop.height)
        let longestEdge: CGFloat = max(1, max(crop.width, crop.height))
        let areaLimit: CGFloat = (4_000_000 / area).squareRoot()
        let edgeLimit: CGFloat = 3072 / longestEdge
        let requested: CGFloat = zoom * max(1, displayScale)
        return min(requested, min(areaLimit, edgeLimit))
    }
}
