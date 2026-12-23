import Foundation
import CoreGraphics
import DocumentModel

/// Radius is always measured in screen points. Convert once at the
/// gesture's captured viewport for both the live mask and replay.
public enum NativeEraserSize {
    public static let range: ClosedRange<Double> = 3...80

    public static func radius(manual: Double, tilt: Bool, altitude: Double) -> Double {
        guard tilt else { return manual }
        let normalized = min(1, max(0, (0.94 - altitude) / 0.68))
        return range.lowerBound + (range.upperBound - range.lowerBound) * pow(normalized, 1.1)
    }
}

/// Reconcile the pieces returned by PencilKit with the installed drawing.
/// An ambiguous piece protects only its possible parents. Other missing
/// originals still represent real deletions.
public struct NativeEraseMatches {
    public private(set) var survivors: [Date: [Int]] = [:]
    public private(set) var protected = Set<Date>()
    public private(set) var unmatched = 0

    public init() {}

    public mutating func record(_ piece: Int, candidates: [Date], uncertainParents: [Date] = []) {
        if candidates.count == 1, let parent = candidates.first {
            survivors[parent, default: []].append(piece)
        } else {
            protected.formUnion(candidates.isEmpty ? uncertainParents : candidates)
            unmatched += 1
        }
    }
}

/// Decide which layer owns previously committed ink. A pen canvas only
/// contains strokes made since the last document redraw, in one viewport.
public enum NativeInkPresentation: Equatable, Sendable {
    case document, writing, erasing

    public init(inputEnabled: Bool, eraser: Bool, navigating: Bool) {
        if navigating || !inputEnabled {
            self = .document
        } else {
            self = eraser ? .erasing : .writing
        }
    }

    public var usesDocumentLayer: Bool { self != .erasing }

    /// A screen-space view is safe only for a published, one-to-one batch
    /// on the same viewport. Document edits are validated separately.
    public func canKeepWritingView(from previous: Self, viewportChanged: Bool,
                                   committed: Int, published: Int, adopted: Int) -> Bool {
        self == .erasing && previous == .writing && !viewportChanged &&
            committed > 0 && committed == published && published == adopted
    }

    public func needsInkRefresh(from previous: Self, viewportChanged: Bool, hasLiveInk: Bool) -> Bool {
        if usesDocumentLayer != previous.usesDocumentLayer { return true }
        if self == .erasing { return viewportChanged }
        return hasLiveInk && (self != .writing || viewportChanged)
    }
}

/// Screen placement of a PencilKit image whose crop is in document points.
/// Panning, pinching and dragging never change the stored crop's origin.
public struct NativeInkPreviewLayout {
    private let origin: CGPoint
    public let zoom: CGFloat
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

    /// Keep overview ink and moving ink in the same document-space crop as
    /// the paper. Only use live tiles at rest at actual size or larger.
    public func usesNativeTiles(moving: Bool) -> Bool {
        !moving && zoom >= 1
    }

    public func frame(for crop: CGRect) -> CGRect {
        let x: CGFloat = origin.x + crop.minX * zoom
        let y: CGFloat = origin.y + crop.minY * zoom
        let extent = CGSize(width: crop.width * zoom, height: crop.height * zoom)
        return CGRect(origin: CGPoint(x: x, y: y), size: extent)
    }

    /// Removing edge ink can change both the pixel origin and budget-limited
    /// scale. Keep the previous grid only for an unchanged, stationary view.
    public func eraseCrop(needed: CGRect, previous: CGRect, previousVisible: CGRect) -> CGRect {
        guard previousVisible == visible, !previous.isNull, !previous.isEmpty,
              !needed.isNull, !needed.isEmpty, previous.contains(needed) else { return needed }
        return previous
    }

    /// A stationary image is downsampled again when presented. Align its
    /// edges to complete view points (whole groups of backing pixels) so
    /// growing a crop cannot shift the sampling phase of untouched ink.
    public func stationaryCrop(_ crop: CGRect, resolution: CGFloat, previous: CGRect = .null) -> CGRect {
        // After a pan, the previous bitmap may sit at a fractional view
        // position. Extend relative to that bitmap, preserving its phase.
        let anchor = previous.isNull ? visible.origin : previous.origin
        let relative = crop.offsetBy(dx: -anchor.x, dy: -anchor.y)
        let samples = resolution / zoom
        if samples >= 1, samples == samples.rounded() {
            let points = CGAffineTransform(scaleX: zoom, y: zoom)
            let aligned = relative.applying(points).integral.applying(points.inverted())
                .offsetBy(dx: anchor.x, dy: anchor.y)
            if rasterScale(for: aligned, displayScale: samples) >= resolution {
                return aligned
            }
        }
        let grid = CGAffineTransform(scaleX: resolution, y: resolution)
        if previous.isNull { return crop.applying(grid).integral.applying(grid.inverted()) }
        return relative.applying(grid).integral.applying(grid.inverted())
            .offsetBy(dx: anchor.x, dy: anchor.y)
    }

    // During pure translation a newly exposed strip changes the crop but
    // must not change the sample spacing of all the ink already on screen.
    public func translationScale(ink: CGRect, paddedViewport: CGRect, displayScale: CGFloat) -> CGFloat {
        let largestCrop = CGRect(x: 0, y: 0, width: min(ink.width, paddedViewport.width),
                                 height: min(ink.height, paddedViewport.height))
        return rasterScale(for: largestCrop, displayScale: displayScale)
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
