import Foundation

/// Canonical paged-canvas layout shared by every page-aware subsystem
/// (underlay rendering, hit-testing, OCR indexing, page manager, export, and
/// the editor viewport).
///
/// Paged notes (`.seamless` / `.singlePage`) stack their pages top-to-bottom in
/// one continuous canvas coordinate space. `gap` is the vertical space *between*
/// adjacent page sheets. It is `0` so pages sit edge-to-edge like a continuous
/// document: each page's own 1 pt border draws the seam between pages, matching
/// Notability's joined-page presentation.
public enum VeritasPageLayout {
    /// Vertical gap between consecutive pages in paged layouts.
    public static let gap: Double = 0.0

    /// The gap older builds inserted between pages. Kept only so the one-time
    /// coordinate migration of existing notes remains correct.
    public static let legacyGap: Double = 16.0

    /// Current on-disk page-layout schema. Documents written by builds that
    /// still used `legacyGap` decode as `nil`/`0`; `1` means stored coordinates
    /// already match the zero-gap layout.
    public static let currentSchemaVersion: Int = 1

    /// Fraction of the viewport height allowed as vertical overscroll past the
    /// top/bottom of the page stack. This is the "writing-space" headroom that
    /// keeps the page on screen instead of scrolling away entirely.
    public static let scrollOverscrollFraction: Double = 0.40

    /// Y position of a page's top-left corner in canvas space (paged layouts).
    public static func pageTopY(pages: [VeritasPage], index: Int) -> Double {
        guard index > 0 else { return 0 }
        var y = 0.0
        for i in 0..<min(index, pages.count) {
            y += pages[i].height + gap
        }
        return y
    }

    /// Total height of the stacked pages in canvas space.
    public static func contentHeight(pages: [VeritasPage]) -> Double {
        guard !pages.isEmpty else { return 0 }
        var total = 0.0
        for (i, page) in pages.enumerated() {
            total += page.height
            if i < pages.count - 1 { total += gap }
        }
        return total
    }

    /// Exact page sheet rect in canvas space (paged layouts).
    public static func pageRect(pages: [VeritasPage], index: Int) -> RectD {
        guard pages.indices.contains(index) else {
            return RectD(x: 0, y: 0, width: 612, height: 792)
        }
        let page = pages[index]
        return RectD(x: 0, y: pageTopY(pages: pages, index: index), width: page.width, height: page.height)
    }

    /// Page index whose vertical span contains `y` (clamped to the last page
    /// below the bottom edge).
    public static func pageIndex(pages: [VeritasPage], atY y: Double) -> Int {
        guard !pages.isEmpty else { return 0 }
        var top = 0.0
        for idx in pages.indices {
            let nextY = top + pages[idx].height + gap
            if y < nextY || idx == pages.count - 1 { return idx }
            top = nextY
        }
        return pages.count - 1
    }

    /// Clamps a vertical canvas offset so the page stack always stays on screen.
    ///
    /// `offset` is the view-space y of canvas y = 0. The stack may be nudged
    /// past its top/bottom edge by `scrollOverscrollFraction` of the viewport
    /// (writing-space headroom) but never further, so the page can no longer
    /// scroll entirely off screen.
    public static func clampedVerticalOffset(
        _ offset: Double,
        contentHeight: Double,
        zoom: Double,
        viewportHeight: Double
    ) -> Double {
        guard contentHeight > 0, viewportHeight > 0, zoom > 0 else { return offset }
        let scaledHeight = contentHeight * zoom
        let overscroll = viewportHeight * scrollOverscrollFraction
        let lower = viewportHeight - scaledHeight - overscroll
        let upper = overscroll
        if lower <= upper {
            return min(max(offset, lower), upper)
        }
        // Content is shorter than the viewport plus both overscroll bands:
        // centre it rather than snapping to one extreme.
        return (lower + upper) * 0.5
    }
}