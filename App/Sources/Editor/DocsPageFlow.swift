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

    /// Local content points, shared by the visible tile, its pickup target and selection.
    /// The line reserves two points above and below the tile.
    func previewFrame(at index: Int, card: TextPageCard?, top: CGFloat, columnWidth: CGFloat) -> CGRect {
        let left = min(insets[index] ?? 0, max(0, columnWidth - 44))
        let available = max(0, columnWidth - left)
        let width = card?.wide == false ? min(252, available) : available
        return CGRect(x: left, y: top + 2, width: width, height: (heights[index] ?? 56) - 4)
    }

    /// A page title is editable, but explicit entry should land in its writing
    /// area. Never descend through a child card or select a hidden sibling.
    func entryOffset(in index: TextBlockIndex, page: UUID) -> Int? {
        guard let current, index.blocks.indices.contains(current),
              index.blocks[current].id == page else { return nil }
        let limit = index.end(of: current)
        for row in visible where row > current && row < limit {
            let block = index.blocks[row]
            if block.kind == .paragraph, block.content == nil, block.task == nil,
               block.depth == index.blocks[current].depth + 1 {
                return index.starts[row]
            }
        }
        // A title is never a fallback typing destination.
        return nil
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

enum DocsToggleState: Equatable {
    case empty(collapsed: Bool)
    case collapsed(hiddenCount: Int)
    case expanded(childCount: Int)

    var isCollapsed: Bool {
        switch self {
        case .empty(let collapsed): return collapsed
        case .collapsed: return true
        case .expanded: return false
        }
    }

    var isEmpty: Bool {
        if case .empty = self { return true }
        return false
    }
}

struct DocsSectionGuide: Identifiable, Equatable {
    let id: UUID
    let depth: Int
    let x: CGFloat
    let top: CGFloat
    let bottom: CGFloat
}

extension DocsPageFlow {
    /// Use the stored owners, including hidden rows omitted by the layout projection.
    static func mediaOwners(_ note: VeritasDocument) -> Set<UUID> {
        var ids = Set((note.docsFiles ?? []).compactMap(\.blockID))
        ids.formUnion((note.docsLinkCards ?? []).compactMap(\.blockID))
        ids.formUnion((note.docsSketches ?? []).compactMap(\.blockID))
        return ids
    }

    static func occupiedRows(in index: TextBlockIndex, offsets: [UUID: Int], owners: Set<UUID>) -> Set<Int> {
        var occupied = Set(offsets.values.map { index.index(at: $0) })
        if !owners.isEmpty {
            for (row, block) in index.blocks.enumerated() where owners.contains(block.id) {
                occupied.insert(row)
            }
        }
        return occupied
    }

    /// Distinguish empty prompt, folded branch, and expanded branch without
    /// treating a single blank placeholder child as populated content.
    static func toggleState(at row: Int, in index: TextBlockIndex, text: NSString,
                            folded: Set<UUID>, anchoredRows: Set<Int> = []) -> DocsToggleState {
        let block = index.blocks[row]
        let isFolded = folded.contains(block.id)
        let end = index.end(of: row)
        guard row + 1 < end else { return .empty(collapsed: isFolded) }
        let childRows = (row + 1)..<end
        let hasContent = childRows.contains { i in
            let child = index.blocks[i]
            if child.kind != .paragraph || child.content != nil || child.task != nil || anchoredRows.contains(i) {
                return true
            }
            let range = index.range(i)
            guard NSMaxRange(range) <= text.length else { return false }
            return !text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard hasContent else { return .empty(collapsed: isFolded) }
        return isFolded ? .collapsed(hiddenCount: childRows.count) : .expanded(childCount: childRows.count)
    }

    static func emptyPrompt(for row: Int, state: DocsToggleState?, in index: TextBlockIndex,
                            firstLines: [Int: CGRect], columnWidth: CGFloat) -> CGRect? {
        let child = row + 1
        guard state == .empty(collapsed: false), index.blocks.indices.contains(child),
              index.parent(of: child) == row, let line = firstLines[child],
              line.minY.isFinite, line.height > 0, columnWidth.isFinite else { return nil }
        let x = max(line.minX, firstLines[row]?.minX ?? 0)
        guard x.isFinite, columnWidth > x else { return nil }
        return CGRect(x: x, y: line.minY, width: columnWidth - x, height: min(30, line.height))
    }

    /// Derive vertical indent guides directly from the actual depth and measured
    /// bounds of expanded sections and their last visible descendant.
    static func sectionGuides(index: TextBlockIndex, flow: DocsPageFlow, folded: Set<UUID>,
                              firstLines: [Int: CGRect], bottoms: [Int: CGFloat],
                              columnWidth: CGFloat) -> [DocsSectionGuide] {
        guard columnWidth.isFinite, columnWidth > 0 else { return [] }
        var guides = [DocsSectionGuide]()
        let visibleSet = Set(flow.visible)
        for i in flow.visible where index.blocks[i].kind == .section {
            let block = index.blocks[i]
            guard !folded.contains(block.id), let header = firstLines[i] else { continue }
            let end = index.end(of: i)
            guard let lastVisible = ((i + 1)..<end).last(where: { visibleSet.contains($0) }),
                  let lastBottom = bottoms[lastVisible] else { continue }
            let top = header.maxY + 2
            let bottom = max(top, lastBottom - 2)
            guard top.isFinite, bottom.isFinite, bottom - top >= 4 else { continue }
            let inset = flow.insets[i] ?? 21
            let x = max(10, min(columnWidth - 10, inset - 11))
            guides.append(DocsSectionGuide(id: block.id, depth: block.depth, x: x, top: top, bottom: bottom))
        }
        return guides
    }

    /// True only when converting a toggle back off would leave a single blank,
    /// unowned placeholder paragraph that can safely be removed atomically.
    static func hasSingleEmptyPlaceholderChild(at row: Int, in index: TextBlockIndex,
                                               text: NSString, anchoredRows: Set<Int>) -> Bool {
        guard index.blocks.indices.contains(row), index.blocks[row].kind == .section,
              index.end(of: row) == row + 2 else { return false }
        let child = index.blocks[row + 1]
        guard child.kind == .paragraph, child.content == nil, child.task == nil,
              child.focusRule != true, !anchoredRows.contains(row + 1) else { return false }
        let range = index.range(row + 1)
        guard NSMaxRange(range) <= text.length else { return false }
        return text.substring(with: range).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Include both native handles. A range can cross a folded subtree even
    /// when its starting character and its final character are both outside.
    static func intersects(_ branch: Range<Int>, selection: NSRange, in index: TextBlockIndex) -> Bool {
        guard !branch.isEmpty, selection.location >= 0, selection.location <= index.length,
              selection.length >= 0, selection.length <= index.length - selection.location else { return false }
        let first = index.index(at: selection.location)
        let last = index.index(at: NSMaxRange(selection))
        return first < branch.upperBound && last >= branch.lowerBound
    }

    static func branchRange(for id: UUID, in index: TextBlockIndex) -> Range<Int>? {
        guard let row = index.blocks.firstIndex(where: { $0.id == id }) else { return nil }
        return (row + 1)..<index.end(of: row)
    }

    /// Toggling a parent disclosure must leave every nested descendant's own
    /// folded state intact (for example, Apple stays folded when Fruits reopens).
    static func togglingFold(_ folded: Set<UUID>, id: UUID) -> Set<UUID> {
        var next = folded
        if !next.insert(id).inserted { next.remove(id) }
        return next
    }
}

/// Pure, interruptible disclosure state matching Test 26: children clear once
/// folding begins while the arrow and following siblings animate together,
/// reversing cleanly mid-flight and jumping directly under Reduce Motion.
struct DocsFoldMotion: Equatable {
    static func sourceRect(for visible: CGRect, shift: CGFloat) -> CGRect {
        visible.offsetBy(dx: 0, dy: -shift)
    }

    enum Phase: Equatable {
        case expanded
        case folding
        case collapsed
        case expanding
    }

    static let duration: CFTimeInterval = 0.22

    static func remaining(delta: CGFloat, fraction: CGFloat) -> CGFloat {
        let p = min(1, max(0, fraction))
        return delta * (1 - p * p * (3 - 2 * p))
    }

    private(set) var phase: Phase

    init(isCollapsed: Bool) {
        phase = isCollapsed ? .collapsed : .expanded
    }

    var isCollapsedTarget: Bool {
        phase == .collapsed || phase == .folding
    }

    var showsChildren: Bool {
        phase == .expanded
    }

    var angleDegrees: Double {
        isCollapsedTarget ? 0 : 90
    }

    mutating func toggle(reduceMotion: Bool) {
        if reduceMotion {
            phase = isCollapsedTarget ? .expanded : .collapsed
            return
        }
        switch phase {
        case .expanded, .expanding: phase = .folding
        case .collapsed, .folding: phase = .expanding
        }
    }

    mutating func settle() {
        switch phase {
        case .folding: phase = .collapsed
        case .expanding: phase = .expanded
        case .expanded, .collapsed: break
        }
    }
}

/// Captures an explicit Find or Outline jump so closing a sidebar or changing
/// width keeps the target occurrence in view instead of drifting back to top.
struct DocsPinnedJump: Equatable, Sendable {
    let block: UUID
    var offset: Int
    var length: Int
    var screenY: CGFloat
    let owner: UUID
    let revision: Int
    let route: DocsPageRoute

    func matches(owner: UUID, revision: Int, route: DocsPageRoute) -> Bool {
        self.owner == owner && self.revision == revision && self.route == route
    }

    func resolve(in index: TextBlockIndex) -> NSRange? {
        guard let row = index.blocks.firstIndex(where: { $0.id == block }) else { return nil }
        let blockRange = index.range(row)
        let clampedOffset = min(max(0, offset), blockRange.length)
        let start = blockRange.location + clampedOffset
        let maxLen = max(0, blockRange.length - clampedOffset)
        return NSRange(location: start, length: min(max(0, length), maxLen))
    }

    func delta(targetRect: CGRect, viewport: CGRect, keyboard: CGRect) -> CGFloat {
        guard targetRect.minY.isFinite, viewport.height > 0 else { return 0 }
        let desiredMinY = viewport.minY + screenY
        let shift = targetRect.minY - desiredMinY
        return shift + DocsInsertionReveal.displacement(
            target: targetRect.offsetBy(dx: 0, dy: -shift),
            visible: viewport,
            keyboard: keyboard
        )
    }
}

/// Unified entry and return contract shared by child pages, card pages,
/// table cell pages, and record adapters without changing persisted schemas.
struct DocsPageEntryRoute: Equatable, Sendable {
    let parentID: UUID?
    let destinationID: UUID
    let sourceBlockID: UUID?
    let sourceTableID: UUID?
    let sourceCellID: UUID?
    let sourceCollectionLinkID: UUID?
    let sourceViewID: UUID?
    let routePath: [UUID]

    static func childPage(parentID: UUID?, destinationID: UUID, sourceBlockID: UUID? = nil,
                          routePath: [UUID]) -> Self {
        Self(parentID: parentID, destinationID: destinationID, sourceBlockID: sourceBlockID ?? destinationID,
             sourceTableID: nil, sourceCellID: nil, sourceCollectionLinkID: nil, sourceViewID: nil,
             routePath: routePath)
    }

    static func cellPage(parentID: UUID?, destinationID: UUID, tableID: UUID, cellID: UUID,
                         routePath: [UUID]) -> Self {
        Self(parentID: parentID, destinationID: destinationID, sourceBlockID: nil,
             sourceTableID: tableID, sourceCellID: cellID, sourceCollectionLinkID: nil, sourceViewID: nil,
             routePath: routePath)
    }

    static func recordPage(parentID: UUID?, destinationID: UUID, sourceBlockID: UUID?,
                           collectionLinkID: UUID, viewID: UUID?, routePath: [UUID]) -> Self {
        Self(parentID: parentID, destinationID: destinationID, sourceBlockID: sourceBlockID,
             sourceTableID: nil, sourceCellID: nil, sourceCollectionLinkID: collectionLinkID, sourceViewID: viewID,
             routePath: routePath)
    }

    func returningPath() -> [UUID] { routePath }

    func validatedParent(of child: UUID, current: [UUID]) -> [UUID]? {
        guard destinationID == child, parentID == routePath.last,
              current.starts(with: routePath + [child]) else { return nil }
        return routePath
    }
}

enum DocsCardPhotos {
    /// Preserve visual order within a shared anchor. Asset names are content
    /// hashes, so they cannot tell us which image the user placed first.
    static func ordered(_ objects: [TextDocAnchoredObject], files: [UUID: String],
                        offsets: [UUID: Int], index: TextBlockIndex) -> [(Int, String)] {
        guard !files.isEmpty else { return [] }
        var items: [(offset: Int, order: Int, file: String)] = []
        for (order, object) in objects.enumerated() {
            guard let file = files[object.id], let offset = offsets[object.id] else { continue }
            items.append((offset, order, file))
        }
        items.sort { $0.offset == $1.offset ? $0.order < $1.order : $0.offset < $1.offset }
        return items.map { (index.index(at: $0.offset), $0.file) }
    }
}

enum DocsPageExcerpt {
    static func make(page: Int, end: Int, index: TextBlockIndex, text: NSString,
                     labels: [Int: [String]]) -> String {
        guard index.length == text.length, index.blocks.indices.contains(page),
              end <= index.blocks.count, end > page else { return "" }
        var parts = labels[page] ?? []
        var row = page + 1
        let limit = min(end, row + 16)
        while row < limit, parts.count < 10 {
            let block = index.blocks[row]
            if block.isCellPage == true {
                row = index.end(of: row)
                continue
            }
            let range = index.range(row)
            let clipped = NSRange(location: range.location, length: min(180, range.length))
            let span = clipped.length == 0 ? clipped : text.rangeOfComposedCharacterSequences(for: clipped)
            let title = block.content?.title ?? text.substring(with: span)
                .replacingOccurrences(of: "\u{FFFC}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty { parts.append(title) }
            if let objects = labels[row] { parts.append(contentsOf: objects) }
            row += 1
        }
        return String(parts.prefix(10).joined(separator: " · ").prefix(180))
    }
}

struct DocsPageRow: Identifiable, Equatable {
    let block: TextBlock
    let title: String
    let excerpt: String
    let rect: CGRect
    let images: [String]
    var depth: Int = 0
    var firstLineHeight: CGFloat = 22
    var toggleState: DocsToggleState? = nil
    var emptyChildPrompt: CGRect?
    var id: UUID { block.id }
}

/// Skip glyph runs represented by a page tile or a closed subtree, without
/// replacing their attributes, layout indices or clipboard representation.
final class DocsFlowManager: NSLayoutManager {
    var suppressed = IndexSet()

    // Animate the measured suffix only. Keep TextKit's final layout and storage stable.
    private var pending: (first: Int, suffix: Int, y: CGFloat)?
    private var moving: (first: Int, suffix: Int, delta: CGFloat, start: CFTimeInterval)?
    private var display: CADisplayLink?
    private var shift: CGFloat = 0
    var isFolding: Bool { moving != nil }
    weak var foldView: UITextView?
    var inlineMath: ((NSRange) -> [DocsInlineMath])?
    private var previousMathSelection: NSRange?

    func refreshMathSelection(_ view: UITextView) {
        let active = view.selectedRange.length > 0 || view.isFirstResponder ? view.selectedRange : nil
        defer { previousMathSelection = active }
        guard active != previousMathSelection, let storage = textStorage, storage.length > 0 else { return }
        let text = storage.string as NSString
        for range in [previousMathSelection, active].compactMap({ $0 }) {
            guard range.location >= 0, range.location <= text.length else { continue }
            // Invalidate only the two boundary neighborhoods. TextKit already
            // repaints the interior of a changing native selection.
            for caret in Set([range.location, min(text.length, NSMaxRange(range))]) {
                let start = max(0, caret - 260)
                let area = NSRange(location: start, length: min(text.length, caret + 260) - start)
                if text.range(of: "$$", options: .literal, range: area).location != NSNotFound {
                    invalidateDisplay(forCharacterRange: area)
                }
            }
        }
    }

    private func invalidateFoldViewport() {
        guard let view = foldView, let window = view.window, let container = textContainers.first else { return }
        let visible = view.bounds.intersection(view.convert(window.bounds, from: window))
        guard !visible.isEmpty else { return }
        let inset = view.textContainerInset
        let clip = visible.offsetBy(dx: -inset.left, dy: -inset.top)
        let glyphs = glyphRange(forBoundingRectWithoutAdditionalLayout: clip, in: container)
        if glyphs.length > 0 { invalidateDisplay(forGlyphRange: glyphs) }
        view.setNeedsDisplay(visible)
    }

    func endFold() {
        let previous = moving
        display?.invalidate()
        display = nil
        pending = nil
        moving = nil
        shift = 0
        if previous != nil { invalidateFoldViewport() }
    }

    func prepareFold(_ id: UUID, index: TextBlockIndex) {
        let prior = moving
        let offset = shift
        endFold()
        guard let rows = DocsPageFlow.branchRange(for: id, in: index), !rows.isEmpty,
              rows.upperBound < index.blocks.count, textStorage?.length == index.length else { return }
        let suffix = index.starts[rows.upperBound]
        guard suffix < index.length else { return }
        let glyph = glyphIndexForCharacter(at: suffix)
        let y = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
        pending = (index.starts[rows.lowerBound], suffix, y + (prior?.suffix == suffix ? offset : 0))
    }

    func beginFoldAfterLayout() {
        guard let captured = pending else { return }
        pending = nil
        guard let storage = textStorage, captured.suffix < storage.length else { return }
        let glyph = glyphIndexForCharacter(at: captured.suffix)
        let delta = captured.y - lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY
        guard delta.isFinite, abs(delta) > 0.5 else { return }
        moving = (captured.first, captured.suffix, delta, CACurrentMediaTime())
        shift = delta
        let link = CADisplayLink(target: self, selector: #selector(stepFold(_:)))
        display = link
        link.add(to: .main, forMode: .common)
    }

    @objc private func stepFold(_ link: CADisplayLink) {
        guard let motion = moving, let storage = textStorage, motion.suffix < storage.length else {
            endFold()
            return
        }
        let elapsed = CGFloat((link.targetTimestamp - motion.start) / DocsFoldMotion.duration)
        shift = DocsFoldMotion.remaining(delta: motion.delta, fraction: elapsed)
        if elapsed >= 1 { endFold(); return }
        invalidateFoldViewport()
    }

    private func positioned(_ glyphs: NSRange, _ origin: CGPoint) -> [(NSRange, CGPoint)] {
        guard let motion = moving, let storage = textStorage, storage.length > motion.suffix else {
            return visibleRuns(glyphs).map { ($0, origin) }
        }
        let first = glyphIndexForCharacter(at: motion.first)
        let suffix = glyphIndexForCharacter(at: motion.suffix)
        let before = NSIntersectionRange(glyphs, NSRange(location: 0, length: first))
        // During expansion the visible source can be entirely outside the
        // final glyph interval. Translate the clipped tile back into TextKit.
        var source = glyphs
        if let context = UIGraphicsGetCurrentContext(), let container = textContainers.first {
            let clip = context.boundingBoxOfClipPath.offsetBy(dx: -origin.x, dy: -origin.y)
            if !clip.isInfinite, !clip.isEmpty {
                source = glyphRange(forBoundingRectWithoutAdditionalLayout:
                    DocsFoldMotion.sourceRect(for: clip, shift: shift), in: container)
            }
        }
        let after = NSIntersectionRange(source, NSRange(location: suffix, length: numberOfGlyphs - suffix))
        let moved = CGPoint(x: origin.x, y: origin.y + shift)
        return visibleRuns(before).map { ($0, origin) } + visibleRuns(after).map { ($0, moved) }
    }

    private func visibleRuns(_ glyphs: NSRange) -> [NSRange] {
        guard glyphs.length > 0 else { return [] }
        guard !suppressed.isEmpty else { return [glyphs] }
        let chars = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let region = IndexSet(integersIn: chars.location..<NSMaxRange(chars))
        return region.subtracting(suppressed).rangeView.compactMap { run in
            let part = glyphRange(forCharacterRange: NSRange(run), actualCharacterRange: nil)
            let clipped = NSIntersectionRange(part, glyphs)
            return clipped.length > 0 ? clipped : nil
        }
    }

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        for (run, point) in positioned(glyphsToShow, origin) {
            guard run.length > 0, let inlineMath, let storage = textStorage, let container = textContainers.first,
                  UIGraphicsGetCurrentContext() != nil else {
                super.drawGlyphs(forGlyphRange: run, at: point)
                continue
            }
            var cursor = run.location
            let chars = characterRange(forGlyphRange: run, actualGlyphRange: nil)
            for formula in inlineMath(chars) {
                var actual = NSRange()
                let glyphs = glyphRange(forCharacterRange: formula.range, actualCharacterRange: &actual)
                guard actual == formula.range, glyphs.length > 0, glyphs.location >= cursor,
                      NSMaxRange(glyphs) <= NSMaxRange(run) else { continue }
                var line = NSRange()
                let fragment = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: &line)
                guard NSIntersectionRange(line, glyphs) == glyphs else { continue }
                let attributes: [NSAttributedString.Key: Any] = storage.attributes(at: formula.range.location, effectiveRange: nil)
                guard let font = attributes[.font] as? UIFont else { continue }
                let color = attributes[.foregroundColor] as? UIColor ?? .label
                let rect = boundingRect(forGlyphRange: glyphs, in: container).intersection(fragment)
                let baseline = fragment.minY + location(forGlyphAt: glyphs.location).y
                guard let draw = TextContentRenderer.inline(formula.source, font: font, color: color,
                    bounds: rect.offsetBy(dx: point.x, dy: point.y), baseline: baseline + point.y) else { continue }
                if cursor < glyphs.location {
                    super.drawGlyphs(forGlyphRange: NSRange(location: cursor, length: glyphs.location - cursor), at: point)
                }
                draw()
                cursor = NSMaxRange(glyphs)
            }
            if cursor < NSMaxRange(run) {
                super.drawGlyphs(forGlyphRange: NSRange(location: cursor, length: NSMaxRange(run) - cursor), at: point)
            }
        }
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        for (run, point) in positioned(glyphsToShow, origin) { super.drawBackground(forGlyphRange: run, at: point) }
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

/// One transition on the visible document viewport includes TextKit and
/// its sibling page, table and media views without mounting another editor.
@MainActor
enum DocsPageMotion {
    // Core Animation always uses the transition key, even if a caller
    // passes its own. Only cancel a transition that this editor installed.
    static let key = kCATransition
    private final class PageTransitionOwner: NSObject, CAAnimationDelegate {}
    private static let owner = PageTransitionOwner()

    static func apply(to body: UITextView, previous: DocsPageRoute, next: DocsPageRoute, enabled: Bool) {
        guard let viewport = DocsPagePosition.pane(body) else { return }
        let layer = viewport.layer
        if let active = layer.animation(forKey: key), active.delegate !== owner { return }
        guard enabled, body.window != nil, !viewport.bounds.isEmpty else {
            layer.removeAnimation(forKey: key)
            return
        }
        guard previous.current != next.current else { return }
        layer.removeAnimation(forKey: key)
        let returning = next.path.count < previous.path.count
        let rtl = viewport.effectiveUserInterfaceLayoutDirection == .rightToLeft
        let transition = CATransition()
        transition.delegate = owner
        transition.type = .push
        transition.subtype = returning != rtl ? .fromLeft : .fromRight
        transition.duration = 0.24
        transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(transition, forKey: key)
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
    let entry: DocsPageEntryRoute?
    let resumeTyping: Bool
    private let viewport: DocsViewportAnchor?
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

    @MainActor init(note: UUID, block: UUID, body: UITextView, index: TextBlockIndex?,
                    entry: DocsPageEntryRoute? = nil, resumeTyping: Bool = false) {
        self.entry = entry
        self.resumeTyping = resumeTyping && body.isFirstResponder && body.markedTextRange == nil
        if let pane = Self.pane(body), let index, index.length == body.textStorage.length,
           let position = body.closestPosition(to: body.convert(
                CGPoint(x: pane.bounds.midX, y: pane.bounds.minY + pane.adjustedContentInset.top + 1), from: pane)) {
            let offset = body.offset(from: body.beginningOfDocument, to: position)
            let top = body.convert(body.caretRect(for: position), to: pane).minY
            viewport = DocsViewportAnchor(location: offset, index: index, screenY: top - pane.bounds.minY)
        } else { viewport = nil }
        self.note = note
        self.block = block
        let range = body.selectedRange
        if let index, range.location != NSNotFound, NSMaxRange(range) <= index.length {
            endpoints = (Endpoint(range.location, in: index), Endpoint(NSMaxRange(range), in: index))
        } else { endpoints = nil }
        y = Self.pane(body)?.contentOffset.y ?? 0
    }

    @discardableResult
    @MainActor func restore(_ body: UITextView, index: TextBlockIndex?, route: DocsPageRoute) -> NSRange? {
        var restoredRange: NSRange?
        if let index, index.length == body.textStorage.length, let endpoints,
           let start = endpoints.0.resolve(in: index), let end = endpoints.1.resolve(in: index), start <= end {
            let range = NSRange(location: start, length: end - start)
            if DocsPageFlow(index, route: route).allows(range, in: index),
               DocsTextBoundaries.complete(range, in: body.textStorage.string as NSString) {
                body.selectedRange = range
                restoredRange = range
            }
        }
        if let pane = Self.pane(body) {
            pane.layoutIfNeeded()
            let end = pane.contentSize.height - pane.bounds.height + pane.adjustedContentInset.bottom
            var restored = y
            if let viewport, let index, index.length == body.textStorage.length,
               let offset = viewport.resolve(index), !DocsPageFlow(index, route: route).hidden.contains(index.index(at: offset)),
               let point = body.position(from: body.beginningOfDocument, offset: offset) {
                let rect = body.convert(body.caretRect(for: point), to: pane)
                if !rect.isEmpty, rect.minY.isFinite { restored = rect.minY - viewport.screenY }
            }
            pane.contentOffset.y = max(-pane.adjustedContentInset.top, min(restored, end))
        }
        return restoredRange
    }
}
