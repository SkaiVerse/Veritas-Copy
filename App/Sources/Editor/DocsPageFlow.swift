import UIKit
import DocumentModel

/// A pane-local projection. All text, links, history and attachment offsets
/// continue to address the complete, editable UTF-16 store.
struct DocsPageRoute: Equatable {
    var path = [UUID]()
    var folded = Set<UUID>()
    var current: UUID? { path.last }

    static func ancestors(of row: Int, in index: TextBlockIndex) -> [Int] {
        var path = [Int]()
        var cursor = index.parent(of: row)
        while let next = cursor {
            path.append(next)
            cursor = index.parent(of: next)
        }
        return path.reversed()
    }

    mutating func reveal(_ id: UUID, in index: TextBlockIndex, enter: Bool) {
        guard let row = index.blocks.firstIndex(where: { $0.id == id }) else { return }
        let parents = Self.ancestors(of: row, in: index).map { index.blocks[$0] }
        folded.subtract(parents.map(\.id))
        path = parents.filter { $0.kind == .page }.map(\.id)
        if enter && index.blocks[row].kind == .page { path.append(id) }
    }

    mutating func reconcile(_ index: TextBlockIndex) -> Bool {
        guard let old = current else { return false }
        let live = Set(index.blocks.filter { $0.kind == .page }.map(\.id))
        if let id = path.last(where: live.contains) { reveal(id, in: index, enter: true) }
        else { path.removeAll() }
        return current != old
    }
}

struct DocsPageFlow: Equatable {
    var hidden = IndexSet()
    var previews = IndexSet()
    var heights = [Int: CGFloat]()
    var insets = [Int: CGFloat]()
    var suppressed = IndexSet()
    var current: Int?
    var visible = [Int]()

    init() {}

    init(_ index: TextBlockIndex, route: DocsPageRoute, enabled: Bool = true) {
        guard enabled else { return }
        let blocks = index.blocks
        if let id = route.current { current = blocks.firstIndex { $0.id == id && $0.kind == .page } }
        let start = current ?? 0
        let limit = current.map { index.end(of: $0) } ?? blocks.count
        let depth = current.map { blocks[$0].depth + 1 } ?? 0
        var i = start
        while i < limit {
            let block = blocks[i]
            if block.kind == .page && block.isCellPage == true && i != current {
                i = index.end(of: i)
                continue
            }
            visible.append(i)
            let indent = min(6, max(0, block.depth - depth))
            if indent > 0 || block.kind == .section {
                insets[i] = CGFloat(indent + (block.kind == .section ? 1 : 0)) * 21
            }
            if block.kind == .page && i != current {
                previews.insert(i)
                heights[i] = block.card?.rowHeight ?? 56
                i = index.end(of: i)
            } else if block.kind == .section && route.folded.contains(block.id) {
                i = index.end(of: i)
            } else { i += 1 }
        }
        hidden = IndexSet(integersIn: blocks.indices).subtracting(IndexSet(visible))
        for run in hidden.union(previews).rangeView {
            let upper = run.upperBound < blocks.count ? index.starts[run.upperBound] : index.length
            suppressed.insert(integersIn: index.starts[run.lowerBound]..<upper)
        }
    }

    func allows(_ range: NSRange, in index: TextBlockIndex) -> Bool {
        guard range.location >= 0, range.location <= index.length, range.length <= index.length - range.location else { return false }
        let first = index.index(at: range.location), last = index.index(at: NSMaxRange(range))
        let rows = IndexSet(integersIn: first..<(last + 1))
        return hidden.intersection(rows).isEmpty && previews.intersection(rows).isEmpty
    }
}

extension TextPageCard {
    var rowHeight: CGFloat {
        switch shape {
        case .small: return 144
        case .tile: return 190
        case .tall: return 246
        case .wide: return 134
        case .banner: return 210
        }
    }
    var wide: Bool { shape == .wide || shape == .banner }
}

struct DocsPageRow: Identifiable, Equatable {
    let block: TextBlock
    let title: String
    let excerpt: String
    let rect: CGRect
    let images: [String]
    var id: UUID { block.id }
}

/// Skip glyph runs represented by a page tile or a closed subtree, without
/// replacing their attributes, layout indices or clipboard representation.
final class DocsFlowManager: NSLayoutManager {
    var suppressed = IndexSet()

    private func visibleRuns(_ glyphs: NSRange) -> [NSRange] {
        guard !suppressed.isEmpty, glyphs.length > 0 else { return [glyphs] }
        let chars = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let region = IndexSet(integersIn: chars.location..<NSMaxRange(chars))
        return region.subtracting(suppressed).rangeView.compactMap { run in
            let part = glyphRange(forCharacterRange: NSRange(run), actualCharacterRange: nil)
            let clipped = NSIntersectionRange(part, glyphs)
            return clipped.length > 0 ? clipped : nil
        }
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        for run in visibleRuns(glyphsToShow) { super.drawGlyphs(forGlyphRange: run, at: origin) }
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        for run in visibleRuns(glyphsToShow) { super.drawBackground(forGlyphRange: run, at: origin) }
    }
}

/// A UTF-16 point inside a stable paragraph, with distance from the pane's visible top.
struct DocsViewportAnchor {
    let block: UUID
    let offset: Int
    let screenY: CGFloat

    init?(location: Int, index: TextBlockIndex, screenY: CGFloat) {
        guard !index.blocks.isEmpty, (0...index.length).contains(location), screenY.isFinite else { return nil }
        let row = index.index(at: location)
        block = index.blocks[row].id
        offset = location - index.starts[row]
        self.screenY = screenY
    }

    func resolve(_ index: TextBlockIndex) -> Int? {
        guard let start = index.location(of: block) else { return nil }
        let position = start + offset
        guard position <= index.length, index.blocks[index.index(at: position)].id == block else { return nil }
        return position
    }

    func delta(_ rect: CGRect, _ visible: CGRect, _ keyboard: CGRect, reflow: Bool) -> CGFloat {
        let shift = reflow ? rect.minY - visible.minY - screenY : 0
        return shift + DocsInsertionReveal.displacement(target: rect.offsetBy(dx: 0, dy: -shift),
                                                        visible: visible, keyboard: keyboard)
    }
}

struct DocsPagePosition {
    let note: UUID
    let block: UUID
    private struct Endpoint {
        let id: UUID
        let distance: Int

        init(_ location: Int, in index: TextBlockIndex) {
            let row = index.index(at: location)
            id = index.blocks[row].id
            distance = location - index.starts[row]
        }

        func resolve(in index: TextBlockIndex) -> Int? {
            guard let start = index.location(of: id) else { return nil }
            let row = index.index(at: start)
            let last = row + 1 < index.starts.count ? index.starts[row + 1] - 1 : index.length
            return min(last, start + distance)
        }
    }
    private let endpoints: (Endpoint, Endpoint)?
    let y: CGFloat

    @MainActor static func pane(_ body: UITextView) -> UIScrollView? {
        var next = body.superview
        while let view = next {
            if let scroll = view as? UIScrollView { return scroll }
            next = view.superview
        }
        return nil
    }

    @MainActor init(note: UUID, block: UUID, body: UITextView, index: TextBlockIndex?) {
        self.note = note
        self.block = block
        let range = body.selectedRange
        if let index, range.location != NSNotFound, NSMaxRange(range) <= index.length {
            endpoints = (Endpoint(range.location, in: index), Endpoint(NSMaxRange(range), in: index))
        } else { endpoints = nil }
        y = Self.pane(body)?.contentOffset.y ?? 0
    }

    @MainActor func restore(_ body: UITextView, index: TextBlockIndex?, route: DocsPageRoute) {
        if let index, index.length == body.textStorage.length, let endpoints,
           let start = endpoints.0.resolve(in: index), let end = endpoints.1.resolve(in: index), start <= end {
            let range = NSRange(location: start, length: end - start)
            if DocsPageFlow(index, route: route).allows(range, in: index) { body.selectedRange = range }
        }
        if let pane = Self.pane(body) {
            pane.layoutIfNeeded()
            let end = pane.contentSize.height - pane.bounds.height + pane.adjustedContentInset.bottom
            pane.contentOffset.y = max(-pane.adjustedContentInset.top, min(y, end))
        }
    }
}
