import SwiftUI
import UIKit
import DocumentModel

struct DocsDirectReflowGate {
    enum Source: Hashable { case entry, surface }
    private var owner: UUID?
    private var active = Set<Source>()
    private var pending = false

    mutating func begin(_ token: UUID, _ source: Source) {
        if token != owner { self = Self() }
        owner = token
        active.insert(source)
    }

    mutating func deferIfBusy(_ token: UUID) -> Bool {
        guard owner == token, !active.isEmpty else { return false }
        pending = true
        return true
    }

    mutating func end(_ token: UUID, _ source: Source) -> Bool {
        guard owner == token, active.remove(source) != nil, active.isEmpty else { return false }
        let refresh = pending
        self = Self()
        return refresh
    }
}

/// UIKit may report zero translation when the pan first recognizes.
/// Preserve the original contact and account for travel before recognition
/// without resetting the recognizer or its velocity.
struct DocsPullOrigin {
    private(set) var start: CGPoint?
    private var correction = CGPoint.zero

    mutating func touch(_ point: CGPoint) {
        start = point
        correction = .zero
    }

    mutating func begin(at point: CGPoint, translation: CGPoint, velocity: CGPoint) -> CGPoint {
        let origin = start ?? CGPoint(x: point.x - translation.x, y: point.y - translation.y)
        start = origin
        let motion = CGPoint(x: point.x - origin.x, y: point.y - origin.y)
        correction = CGPoint(x: motion.x - translation.x, y: motion.y - translation.y)
        return motion == .zero ? velocity : motion
    }

    func delta(_ translation: CGPoint) -> CGPoint {
        CGPoint(x: translation.x + correction.x, y: translation.y + correction.y)
    }
}

enum DocsBlockPull {
    static func horizontal(_ delta: CGPoint) -> Bool {
        abs(delta.x) > 1.6 * abs(delta.y)
    }

    static func engages(_ delta: CGPoint, zoom: CGFloat = 1) -> Bool {
        horizontal(delta) && abs(delta.x) * zoom >= 36
    }

    // Once the horizontal pull is accepted, a little drift cannot undo it.
    // Returning through the center releases it. Crossing to the opposite
    // side requires a new threshold crossing even between sparse samples.
    struct Tracking {
        private(set) var direction = 0
        private(set) var crossedThreshold = false

        mutating func update(_ delta: CGPoint, zoom: CGFloat) -> Bool {
            guard delta.x.isFinite, delta.y.isFinite, zoom.isFinite, zoom > 0 else {
                direction = 0
                return false
            }
            let sign = delta.x < 0 ? -1 : 1
            if sign != direction || abs(delta.x) * zoom < 18 { direction = 0 }
            if direction == 0 && DocsBlockPull.engages(delta, zoom: zoom) {
                direction = sign
                crossedThreshold = true
            }
            return direction != 0
        }
    }

    // UIKit can combine touch-down, threshold crossing and lift in one frame.
    // Resume from the last visible band, or the originating edge on a fast flick.
    static func settle(row: CGRect, fromRight: Bool, removing: Bool, committed: Bool,
                       presented: CGRect?, current: CGRect) -> (start: CGRect, end: CGRect) {
        let edge = CGRect(x: fromRight ? row.maxX : row.minX, y: row.minY, width: 0, height: row.height)
        let expanding = committed && !removing
        let tolerance: CGFloat = 0.5
        let visible = presented.flatMap { box in
            let edgeAligned = fromRight
                ? abs(box.maxX - row.maxX) <= tolerance
                : abs(box.minX - row.minX) <= tolerance
            let verticallyAligned = abs(box.minY - row.minY) <= tolerance && abs(box.height - row.height) <= tolerance
            let insideX = box.minX >= row.minX - tolerance && box.maxX <= row.maxX + tolerance
            return !box.isEmpty && !box.isNull && box.width.isFinite && box.height.isFinite &&
                verticallyAligned && insideX && edgeAligned ? box : nil
        }
        return (visible ?? (expanding ? edge : current), expanding ? row : edge)
    }

    static func band(_ row: CGRect, x: CGFloat, zoom: CGFloat) -> CGRect {
        let fraction = min(1, abs(x) * zoom / 36)
        let width = row.width * (1 - (1 - fraction) * (1 - fraction))
        return CGRect(x: x < 0 ? row.maxX - width : row.minX, y: row.minY,
                      width: width, height: row.height)
    }
}

/// Transient feedback only. Never translate TextKit, its caret or the hit geometry.
@MainActor
final class DocsPullFeedback {
    private final class PullView: UIView {
        let edge = UIView()
        let handle = UIView()
        var row = CGRect.zero
        var fromRight = false
        var removing = false
        var marker = CGPoint.zero

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            accessibilityElementsHidden = true
            addSubview(edge)
            addSubview(handle)
        }

        required init?(coder: NSCoder) { fatalError("Programmatic only") }
    }

    private var band: PullView?
    private weak var settling: PullView?

    func show(in host: UIView, row: CGRect, x: CGFloat, zoom: CGFloat, removing: Bool, ink: UIColor = .systemBlue) {
        guard !row.isEmpty, !row.isInfinite, x.isFinite, zoom.isFinite, zoom > 0 else {
            end()
            return
        }
        settling?.removeFromSuperview()
        settling = nil
        let view = band ?? PullView(frame: .zero)
        if view.superview !== host {
            host.addSubview(view)
            band = view
        }
        let cyan = ink
        let reduced = UIAccessibility.isReduceMotionEnabled
        let box = reduced && x != 0 ? row : DocsBlockPull.band(row, x: x, zoom: zoom)
        let thickness = min(3 / zoom, box.width)
        let height = min(20 / zoom, row.height * 0.65)
        view.row = row
        view.marker = DocsActiveRowGeometry.circleCenter(in: row, zoom: zoom)
        view.fromRight = x < 0
        view.removing = removing
        UIView.performWithoutAnimation {
            view.frame = box
            view.layer.cornerRadius = min(6 / zoom, box.height / 2, box.width / 2)
            view.layer.borderWidth = min(1 / zoom, box.width / 2)
            view.layer.borderColor = cyan.cgColor
            view.backgroundColor = removing ? .clear : cyan.withAlphaComponent(0.15)
            // The band fills quickly, but the handle keeps following the finger
            // after threshold, even when a swipe has already selected the row.
            let diameter = min(row.height * 0.58, 14 / zoom)
            let travel = min(max(0, row.width - diameter), abs(x))
            view.handle.frame = CGRect(x: x < 0 ? box.width - travel - diameter : travel,
                                       y: (row.height - diameter) / 2, width: diameter, height: diameter)
            view.handle.layer.cornerRadius = diameter / 2
            view.handle.layer.borderWidth = 1.5 / zoom
            view.handle.layer.borderColor = cyan.cgColor
            view.handle.backgroundColor = removing ? .clear : cyan
            view.handle.isHidden = reduced || box.width < diameter
            view.edge.isHidden = reduced || box.isEmpty
            view.edge.backgroundColor = cyan
            view.edge.layer.cornerRadius = thickness / 2
            view.edge.frame = CGRect(x: x < 0 ? 0 : box.width - thickness, y: (box.height - height) / 2,
                                     width: thickness, height: height)
        }
    }

    func end(committed: Bool = false) {
        guard let view = band else { return }
        band = nil
        guard !UIAccessibility.isReduceMotionEnabled, view.window != nil, !view.frame.isEmpty else {
            view.removeFromSuperview()
            return
        }
        settling = view
        let row = view.row
        let frames = DocsBlockPull.settle(row: row, fromRight: view.fromRight, removing: view.removing,
                                          committed: committed, presented: view.layer.presentation()?.frame,
                                          current: view.frame)
        UIView.performWithoutAnimation {
            view.frame = frames.start
            var edge = view.edge.frame
            edge.origin.x = view.fromRight ? 0 : max(0, frames.start.width - edge.width)
            view.edge.frame = edge
        }
        let marker = view.marker
        UIView.animate(withDuration: committed ? 0.16 : 0.12, delay: 0,
                       usingSpringWithDamping: 1, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
            view.frame = frames.end
            view.handle.center = CGPoint(x: frames.end.isEmpty ? 0 : marker.x - row.minX, y: row.height / 2)
            if frames.end.isEmpty { view.handle.bounds = .zero }
            view.edge.frame = CGRect(x: frames.end.isEmpty ? 0 : marker.x - row.minX,
                                     y: row.height / 2, width: 0, height: 0)
            view.layer.borderWidth = 0
        } completion: { [weak self, weak view] _ in
            if self?.settling === view { self?.settling = nil }
            view?.removeFromSuperview()
        }
    }
}

/// All offsets, ownership and geometry refer to one pane and one TextKit layout.
struct DocsDirectLayout: Identifiable {
    struct Row {
        let id: UUID
        let owner: Int
        let rect: CGRect
        let object: Bool
    }
    struct Pick {
        var roots = Set<UUID>()
        var objects = [(id: UUID, owner: Int)]()
        var covered = IndexSet()
        var placementIDs = Set<UUID>()
        var count: Int { roots.count + objects.count }
        func contains(_ row: Row) -> Bool {
            covered.contains(row.owner) || placementIDs.contains(row.id)
        }
    }
    struct Drop: Equatable {
        struct PhotoPair: Equatable {
            let target: UUID
            let trailing: Bool
        }
        let destination: TextBlockDestination
        let rect: CGRect
        let inside: Bool
        var beside: PhotoPair? = nil
    }
    let session: DocsBlockSession
    let rows: [Row]
    private let hitOrder: [Int]
    private let visiblePlacements: Set<UUID>
    private let solePhotoByBlock: [UUID: UUID]
    let outlined: Set<UUID>
    let locked: IndexSet
    let flow: DocsPageFlow
    let images: [VeritasImageObject]
    let tables: [VeritasTableObject]
    let links: [CollectionReference]
    let zoom: CGFloat
    let route: DocsPageRoute
    let initial: UUID
    // A reflow keeps the same semantic selection but must retire callbacks
    // from the prior surface, including any in-flight drop.
    let id = UUID()
    let columnWidth: CGFloat?
    var index: TextBlockIndex { session.snapshot.index }

    init(session: DocsBlockSession, note: VeritasDocument, text: [CGRect],
         placements: [TextDocAnchoredObject], tops: [UUID: CGFloat], zoom: CGFloat,
         requested: UUID? = nil, flow: DocsPageFlow = DocsPageFlow(),
         route: DocsPageRoute = DocsPageRoute(), columnWidth: CGFloat? = nil) throws {
        self.columnWidth = columnWidth
        self.flow = flow
        self.session = session
        self.zoom = zoom
        self.route = route
        images = note.images
        tables = note.tables
        links = note.collectionReferences
        let snapshot = session.snapshot
        let source = snapshot.index
        guard text.count == source.blocks.count, zoom > 0 else { throw TextBlockError.stale }
        let locks = Set(images.filter(\.isLocked).map(\.id) + tables.filter(\.isLocked).map(\.id))
        let owners = Dictionary(grouping: placements.filter { $0.charIndex >= 0 }) {
            source.index(at: $0.charIndex)
        }
        let cards = Dictionary(grouping: placements.filter { $0.charIndex < 0 }, by: { $0.mediaOwner ?? $0.id })
        var list = [Row]()
        let grids = Set(tables.map(\.id))
        var placed = Set<UUID>()
        var solePhotos = [UUID: UUID]()
        var outlines = Set<UUID>()
        var blocked = IndexSet()
        var start = source.blocks[session.initial].id
        for i in source.blocks.indices {
            let block = source.blocks[i]
            if owners[i]?.contains(where: { locks.contains($0.id) }) == true { blocked.insert(i) }
            if flow.hidden.contains(i) { continue }
            var rect = text[i]
            guard rect.height > 0, rect.maxY.isFinite else { throw TextBlockError.stale }
            for card in cards[block.id] ?? [] {
                guard let top = tops[card.id], top.isFinite, card.height.isFinite, card.height > 0 else { continue }
                if card.id == block.id, block.content == .pageBreak {
                    let cut = card.selectionFrame(top: top, columnWidth: columnWidth ?? rect.width)
                    // The empty anchor has no visible text. Including it can highlight
                    // most of the sheet even though only the gutter is selected.
                    if snapshot.titles[i].isEmpty, cards[block.id]?.count == 1, owners[i] == nil {
                        rect = cut
                    } else {
                        rect = rect.union(cut)
                    }
                } else if case .whiteboard? = block.content, card.id == block.id,
                          snapshot.titles[i].isEmpty, cards[block.id]?.count == 1, owners[i] == nil {
                    rect = card.selectionFrame(top: top, columnWidth: columnWidth ?? rect.width)
                } else {
                    rect = rect.union(CGRect(x: rect.minX, y: top, width: rect.width, height: card.height))
                }
            }
            let items = (owners[i] ?? []).sorted { (tops[$0.id] ?? 0) < (tops[$1.id] ?? 0) }
            let sole = items.count == 1 && snapshot.titles[i].isEmpty && block.kind == .paragraph &&
                block.content == nil && block.task == nil && cards[block.id] == nil
            var extra = [Row]()
            for item in items where !flow.previews.contains(i) {
                guard let top = tops[item.id], top.isFinite else { throw TextBlockError.stale }
                placed.insert(item.id)
                if locks.contains(item.id) { blocked.insert(i) }
                if grids.contains(item.id) { outlines.insert(sole ? block.id : item.id) }
                let box = item.horizontalFrame?.offsetBy(dx: 0, dy: top) ??
                    CGRect(x: rect.minX, y: top, width: rect.width, height: item.height)
                guard box.width > 0, box.height > 0,
                      box.minX.isFinite, box.minY.isFinite, box.maxX.isFinite, box.maxY.isFinite else {
                    throw TextBlockError.stale
                }
                // The blank paragraph supplies ownership, not visible content.
                // A sheet break can put that anchor an entire viewport above its object.
                if sole {
                    rect = box
                    if source.end(of: i) == i + 1,
                       let img = images.first(where: { $0.id == item.id && $0.isAnchored && !$0.isLocked }) {
                        solePhotos[block.id] = img.id
                    }
                }
                else { extra.append(Row(id: item.id, owner: i, rect: box, object: true)) }
                if requested == item.id { start = sole ? block.id : item.id }
            }
            list.append(Row(id: block.id, owner: i, rect: rect, object: false))
            list.append(contentsOf: extra)
        }
        guard Set(list.map(\.id)).count == list.count else { throw TextBlockError.stale }
        rows = list
        hitOrder = list.indices.sorted { list[$0].rect.minY < list[$1].rect.minY }
        outlined = outlines
        visiblePlacements = placed
        solePhotoByBlock = solePhotos
        locked = blocked
        guard let first = list.first else { throw TextBlockError.invalidSelection }
        initial = list.contains(where: { $0.id == start }) ? start : first.id
    }

    @MainActor static func measure(_ body: UITextView, index: TextBlockIndex, width: CGFloat,
                                   flow: DocsPageFlow = DocsPageFlow()) throws -> [CGRect] {
        body.layoutManager.ensureLayout(for: body.textContainer)
        return try index.blocks.indices.map { i in
            let frame = try contentFrame(body, index: index, row: i, width: width, flow: flow)
            return frame.isNull ? frame : frame.offsetBy(dx: 0, dy: -body.contentOffset.y)
        }
    }

    // TextKit content coordinates for the touched paragraph. Measure once at
    // recognition, not on every drag tick. The stage converts the offset once.
    @MainActor static func contentFrame(_ body: UITextView, index: TextBlockIndex, row i: Int,
                                        width: CGFloat, flow: DocsPageFlow) throws -> CGRect {
        guard index.blocks.indices.contains(i), width > 0 else { throw TextBlockError.stale }
        if flow.hidden.contains(i) { return .null }
        let range = index.range(i)
        guard NSMaxRange(range) <= body.textStorage.length else { throw TextBlockError.stale }
        let manager = body.layoutManager
        let container = body.textContainer
        let top = body.textContainerInset.top
        if flow.previews.contains(i) {
            let count = manager.numberOfGlyphs
            let glyph = range.location < body.textStorage.length && count > 0
                ? manager.glyphIndexForCharacter(at: range.location) : count
            var line = glyph < count
                ? manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
                : manager.extraLineFragmentRect
            if (line.isNull || line.isEmpty || !line.minY.isFinite),
               let pos = body.position(from: body.beginningOfDocument, offset: min(range.location, body.textStorage.length)) {
                let caret = body.caretRect(for: pos).offsetBy(dx: 0, dy: -top)
                if !caret.isNull, !caret.isInfinite, caret.minY.isFinite {
                    line = caret
                }
            }
            guard !line.isNull, line.minY.isFinite else { throw TextBlockError.stale }
            return flow.previewFrame(at: i, card: index.blocks[i].card,
                                     top: line.minY + top, columnWidth: width)
        }

        var bounds = CGRect.null
        if range.length > 0 {
            let glyphs = manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            if glyphs.length > 0 {
                // Used rects exclude the inter-paragraph padding added by the
                // layout delegate. Include every wrapped line and tall inline run.
                manager.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in
                    if used.height > 0 { bounds = bounds.union(used) }
                }
            }
        } else if range.location == body.textStorage.length,
                  manager.extraLineFragmentTextContainer === container {
            bounds = manager.extraLineFragmentRect
        }
        if bounds.isNull || bounds.height <= 0 {
            guard let pos = body.position(from: body.beginningOfDocument, offset: range.location)
            else { throw TextBlockError.stale }
            bounds = body.caretRect(for: pos).offsetBy(dx: 0, dy: -top)
        }
        guard !bounds.isNull, bounds.minY.isFinite, bounds.maxY.isFinite else { throw TextBlockError.stale }
        if (body as? WordUndoTextView)?.reservesParagraphGaps == true,
           range.location < body.textStorage.length,
           let font = body.textStorage.attribute(.font, at: range.location, effectiveRange: nil) as? UIFont {
            let metrics = DocsStyleScope.rowMetrics(TextDocBlockStyle.resolved(font))
            let padding = min(metrics.gap / 2, max(0, (metrics.height - font.lineHeight) / 2))
            let above = min(max(0, bounds.minY + top), padding)
            bounds.origin.y -= above
            bounds.size.height += above + padding
        }
        let left = min(flow.insets[i] ?? 0, max(0, bounds.minX), max(0, width - 44))
        return CGRect(x: left, y: bounds.minY + top, width: width - left, height: max(1, bounds.height))
    }

    func preserves(_ selection: Set<UUID>, from old: DocsDirectLayout) -> Bool {
        guard session.id == old.session.id, route == old.route, zoom == old.zoom,
              !selection.isEmpty, rows.count == old.rows.count else { return false }
        return zip(rows, old.rows).allSatisfy { pair in
            pair.0.id == pair.1.id && pair.0.owner == pair.1.owner && pair.0.object == pair.1.object
        } && selection.isSubset(of: Set(rows.map(\.id)))
    }

    func accepts(_ note: VeritasDocument, revision: Int) -> Bool {
        session.accepts(note, revision: revision) && images == note.images &&
            tables == note.tables && links == note.collectionReferences
    }

    func pick(_ ids: Set<UUID>) -> Pick {
        var result = Pick()
        for row in rows where ids.contains(row.id) && !result.covered.contains(row.owner) {
            if row.object {
                result.placementIDs.insert(row.id)
                result.objects.append((row.id, row.owner))
            }
            else {
                result.roots.insert(row.id)
                result.covered.insert(integersIn: row.owner..<index.end(of: row.owner))
            }
        }
        return result
    }

    func blocked(_ pick: Pick) -> Bool {
        !locked.intersection(pick.covered).isEmpty || pick.objects.contains { locked.contains($0.owner) }
    }

    func pull(_ base: Set<UUID>, at index: Int, translation: CGPoint) -> Set<UUID> {
        guard rows.indices.contains(index), DocsBlockPull.engages(translation, zoom: zoom) else { return base }
        return sweep(base, from: index, through: index)
    }

    func sweep(_ base: Set<UUID>, from: Int, through: Int) -> Set<UUID> {
        let hits = rows[min(from, through)...max(from, through)].map(\.id)
        return base.contains(rows[from].id) ? base.subtracting(hits) : base.union(hits)
    }

    /// Returns the single unlocked anchored image ID represented by `pick`,
    /// including when a sole image was folded into its empty owning paragraph row.
    func soleImageID(for pick: Pick) -> UUID? {
        if pick.roots.isEmpty, pick.objects.count == 1 {
            let id = pick.objects[0].id
            return images.first { $0.id == id && $0.isAnchored && !$0.isLocked }?.id
        }
        if pick.objects.isEmpty, pick.roots.count == 1, let rootID = pick.roots.first {
            return solePhotoByBlock[rootID]
        }
        return nil
    }

    // Keep hit testing independent of the number of offscreen paragraphs.
    private func nearest(_ point: CGPoint) -> Int? {
        func xDistance(_ r: CGRect) -> CGFloat {
            point.x < r.minX ? r.minX - point.x : (point.x > r.maxX ? point.x - r.maxX : 0)
        }
        func closestForward(from start: Int) -> Int {
            let anchor = hitOrder[start]
            var best = anchor
            var bestDX = xDistance(rows[anchor].rect)
            var idx = start
            while idx < hitOrder.count {
                let peer = hitOrder[idx]
                guard rows[peer].rect.minY == rows[anchor].rect.minY else { break }
                if rows[peer].rect.contains(point) { return peer }
                let dx = xDistance(rows[peer].rect)
                if dx < bestDX {
                    bestDX = dx
                    best = peer
                }
                idx += 1
            }
            return best
        }
        var lo = 0, hi = hitOrder.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if rows[hitOrder[mid]].rect.minY <= point.y { lo = mid + 1 }
            else { hi = mid }
        }
        guard lo > 0 else { return hitOrder.isEmpty ? nil : closestForward(from: 0) }
        let above = hitOrder[lo - 1]
        // The upper bound points past the entire horizontal row. Inspect every
        // sibling at that top, including the first lane of a three-photo row.
        var bestPeer = above
        var bestDistanceX = xDistance(rows[above].rect)
        var cursor = lo
        while cursor > 0 {
            cursor -= 1
            let peer = hitOrder[cursor]
            guard rows[peer].rect.minY == rows[above].rect.minY else { break }
            if rows[peer].rect.contains(point) { return peer }
            let dx = xDistance(rows[peer].rect)
            if dx < bestDistanceX {
                bestDistanceX = dx
                bestPeer = peer
            }
        }
        guard lo < hitOrder.count else { return bestPeer }
        let below = closestForward(from: lo)
        if point.y - rows[bestPeer].rect.maxY <= rows[below].rect.minY - point.y {
            return bestPeer
        }
        return below
    }

    func hit(_ point: CGPoint) -> Int? {
        guard let i = nearest(point), rows[i].rect.contains(point) else { return nil }
        return i
    }

    /// Give the small circle a finger-sized target without claiming the
    /// whitespace between paragraphs in the writing column.
    func selectionHit(_ point: CGPoint) -> Int? {
        if let row = hit(point) { return row }
        guard let i = nearest(point), zoom.isFinite, zoom > 0 else { return nil }
        let box = rows[i].rect
        let center = DocsActiveRowGeometry.circleCenter(in: box, zoom: zoom)
        return abs(point.x - center.x) <= 22 / zoom && abs(point.y - center.y) <= 22 / zoom ? i : nil
    }

    /// Continuous sweep hit test that bridges inter-row gaps and trailing gutter
    /// circles so multi-row selection never stalls between paragraphs or photos.
    func sweepRow(at point: CGPoint) -> Int? {
        guard let i = nearest(point), point.x >= 0, zoom.isFinite, zoom > 0 else { return nil }
        let row = rows[i]
        if row.rect.contains(point) { return i }
        let laneMaxX = max(row.rect.maxX, columnWidth ?? row.rect.maxX)
        guard point.x <= laneMaxX + 44 / zoom,
              point.y >= row.rect.minY - 18 / zoom,
              point.y <= row.rect.maxY + 18 / zoom else { return nil }
        return i
    }

    /// UIKit can coalesce the last movement into the lift. Use the same
    /// stage coordinates and gap handling for the final and intermediate hits.
    func entrySelection(from start: Int, at location: CGPoint, offsetY: CGFloat,
                        engaged: Bool, previous: Set<UUID>) -> Set<UUID> {
        guard rows.indices.contains(start) else { return [] }
        let point = CGPoint(x: max(0, location.x), y: location.y - offsetY)
        if let end = sweepRow(at: point) {
            if end == start && !engaged { return [] }
            return sweep([], from: start, through: end)
        }
        // Outside the final visible band, retain the last valid sweep.
        if previous.isEmpty || previous == [rows[start].id] {
            return engaged ? [rows[start].id] : []
        }
        return previous
    }

    // In selection mode a horizontal pull can turn into the same continuous
    // sweep as the first swipe. Always recompute from the touch-down set so
    // moving backwards restores holes rather than toggling rows on each tick.
    func pullSelection(_ base: Set<UUID>, from start: Int, at location: CGPoint,
                       tracking: DocsBlockPull.Tracking, previous: Set<UUID>) -> Set<UUID> {
        guard tracking.crossedThreshold, rows.indices.contains(start) else { return base }
        let engaged = tracking.direction != 0
        let point = CGPoint(x: max(0, location.x), y: location.y)
        if let end = sweepRow(at: point) {
            if end == start && !engaged { return base }
            return sweep(base, from: start, through: end)
        }
        let single = sweep(base, from: start, through: start)
        if previous == base || previous == single { return engaged ? single : base }
        return previous
    }

    func drop(_ point: CGPoint, pick: Pick) -> Drop? {
        guard pick.count > 0, !blocked(pick), !rows.isEmpty,
              zoom.isFinite, zoom > 0, point.x >= 0 else { return nil }
        guard let hitIndex = nearest(point) else { return nil }
        let row = rows[hitIndex]
        let i = row.owner
        let rect = row.rect
        guard rect.height > 0, rect.width > 0,
              point.x >= rect.minX, point.x <= rect.maxX,
              !pick.contains(row), !pick.covered.contains(i), !locked.contains(i),
              point.y >= rect.minY - 16 / zoom, point.y <= rect.maxY + 16 / zoom else { return nil }
        // Offer a vertical photo-beside target only for a single unlocked
        // anchored image dragged over the outer 22% edges of a different eligible image.
        if let draggedID = soleImageID(for: pick),
           let dragged = images.first(where: { $0.id == draggedID && $0.isAnchored && !$0.isLocked }),
           point.y >= rect.minY, point.y <= rect.maxY {
            let targetImg: VeritasImageObject? = {
                func acceptsTarget(_ candidate: VeritasImageObject) -> Bool {
                    DocsPhotoRows.canPair(dragged, beside: candidate, images: images, visible: visiblePlacements)
                }
                if row.object {
                    return images.first { $0.id == row.id && acceptsTarget($0) }
                }
                guard let targetID = solePhotoByBlock[index.blocks[i].id],
                      let sole = images.first(where: { $0.id == targetID }),
                      acceptsTarget(sole) else { return nil }
                return sole
            }()
            let xFraction = (point.x - rect.minX) / rect.width
            let stageWidth = columnWidth ?? rows.map(\.rect.maxX).max() ?? rect.width
            if let targetImg, stageWidth >= 300, (xFraction <= 0.22 || xFraction >= 0.78) {
                let trailing = xFraction >= 0.78
                let barX = max(0, min(max(0, stageWidth - 3 / zoom), (trailing ? rect.maxX : rect.minX) - 1.5 / zoom))
                let bar = CGRect(x: barX, y: rect.minY + 4 / zoom, width: 3 / zoom, height: max(12, rect.height - 8 / zoom))
                return Drop(destination: .after(index.blocks[i].id), rect: bar, inside: false,
                            beside: .init(target: targetImg.id, trailing: trailing))
            }
        }
        let block = index.blocks[i]
        let fraction = (point.y - rect.minY) / rect.height
        let nest = !row.object && block.kind != .paragraph && (0.22...0.78).contains(fraction)
        let below = fraction >= 0.5
        var destination: TextBlockDestination
        var line = below ? rect.maxY : rect.minY
        if nest { destination = .inside(block.id) }
        else if below && !row.object && i + 1 < index.blocks.count && !flow.hidden.contains(i + 1) &&
                    index.blocks[i + 1].depth > block.depth {
            guard !pick.covered.contains(i + 1), !locked.contains(i + 1) else { return nil }
            destination = .before(index.blocks[i + 1].id)
        } else {
            // A free placement belongs after its text line. Do not offer a
            // fictional slot between two objects sharing a character offset.
            if row.object && !below { return nil }
            if below, hitIndex + 1 < rows.count, rows[hitIndex + 1].owner == i { return nil }
            destination = below ? .after(block.id) : .before(block.id)
            if below, index.end(of: i) > i + 1, !flow.hidden.contains(i + 1) { return nil }
        }
        if pick.objects.isEmpty, let start = pick.covered.first, let end = pick.covered.last,
           pick.covered.count == end - start + 1, index.blocks[start].depth == block.depth + (nest ? 1 : 0) {
            let slot = nest || destination == .after(block.id) ? index.end(of: i) : (below ? i + 1 : i)
            if slot == start || slot == end + 1 { return nil }
        }
        if pick.roots.isEmpty, let firstObject = pick.objects.first,
           pick.objects.allSatisfy({ $0.owner == firstObject.owner }),
           firstObject.owner + 1 == i, destination == .before(block.id),
           index.blocks[firstObject.owner].depth == block.depth {
            let trailing = rows.prefix(hitIndex).reversed().prefix(pick.count)
            if trailing.allSatisfy({ pick.contains($0) }) { return nil }
        }
        line -= 1 / zoom
        let guideX: CGFloat = {
            guard !nest else { return 0 }
            switch destination {
            case .before(let targetID), .after(let targetID):
                guard let destRow = index.blocks.firstIndex(where: { $0.id == targetID }) else { return 0 }
                return flow.insets[destRow] ?? 0
            case .inside, .documentEnd:
                return 0
            }
        }()
        let guideWidth = max(24, rect.maxX - guideX)
        return Drop(destination: destination,
                    rect: nest ? rect : CGRect(x: guideX, y: line, width: guideWidth, height: 2 / zoom),
                    inside: nest)
    }
}

/// Each pane owns its drag independently. A delayed teardown from an old
/// surface must never release a newer surface's lock.
@MainActor
enum DocsDirectResizeLocks {
    private static var owners = Set<UUID>()

    static func acquire() -> UUID {
        let owner = UUID()
        owners.insert(owner)
        VeritasFingerModifierTracker.shared.isActivelyResizingElement = true
        return owner
    }

    static func release(_ owner: UUID) {
        guard owners.remove(owner) != nil, owners.isEmpty else { return }
        VeritasFingerModifierTracker.shared.isActivelyResizingElement = false
    }
}

/// Each logical drag owns one token, independent of how often SwiftUI calls
/// onChanged. A cancelled or retired pane can only release its own token.
final class DocsDragLease {
    private var token: UUID?

    @MainActor func begin() {
        if token == nil { token = DocsDirectResizeLocks.acquire() }
    }

    @MainActor func end() {
        guard let owner = token else { return }
        token = nil
        DocsDirectResizeLocks.release(owner)
    }

    deinit {
        if let owner = token {
            Task { @MainActor in DocsDirectResizeLocks.release(owner) }
        }
    }
}

/// Only the Collection view observes displacement. TextKit, hit geometry and the
/// document keep their original coordinates throughout the pull.
final class DocsCollectionPull: ObservableObject {
    @Published private var displacement: (UUID, CGFloat)?

    func position(_ id: UUID) -> CGFloat {
        guard let displacement, displacement.0 == id else { return 0 }
        return displacement.1
    }

    func move(_ id: UUID, x: CGFloat, zoom: CGFloat) {
        guard !UIAccessibility.isReduceMotionEnabled, zoom > 0, x.isFinite else { return }
        let limit = 84 / zoom
        displacement = (id, x / (1 + abs(x) / limit))
    }

    func finish() {
        guard displacement != nil else { return }
        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .spring(response: 0.32, dampingFraction: 0.82)) {
            displacement = nil
        }
    }
}

struct DocsCollectionOffset: ViewModifier {
    @ObservedObject var pull: DocsCollectionPull
    let id: UUID
    func body(content: Content) -> some View {
        content.offset(x: pull.position(id))
    }
}

struct DocsStageHit: Equatable {
    let id: UUID
    let frame: CGRect
    let zoom: CGFloat

    func acceptsHold(from origin: CGPoint, at point: CGPoint, tolerance: CGFloat) -> Bool {
        guard zoom.isFinite, zoom > 0, frame.contains(origin), frame.contains(point) else { return false }
        return hypot(point.x - origin.x, point.y - origin.y) * zoom <= tolerance
    }

    func accepts(_ point: CGPoint, motion: CGPoint, screenX: CGFloat, width: CGFloat) -> Bool {
        frame.contains(point) && zoom.isFinite && zoom > 0 && screenX >= 28 &&
            screenX < width - 28 && DocsBlockPull.horizontal(motion)
    }
}

/// This view shares the stage's transform. Gesture locations stay in stage
/// points, including while the enclosing ScrollView moves under the finger.
struct DocsDirectSurface: UIViewRepresentable {
    let layout: DocsDirectLayout?
    @Binding var selection: Set<UUID>
    @Binding var lifting: Bool
    let target: (CGPoint, Bool) -> DocsStageHit?
    let pickup: (UUID) -> DocsDirectLayout?
    let move: (DocsDirectLayout, Set<UUID>, TextBlockDestination) -> Void
    let cancelPickup: () -> Void
    var paperBackground: UIColor = .systemBackground
    var selectionInk: UIColor = .systemBlue
    var collectionPull: DocsCollectionPull?
    var isCollection: (UUID) -> Bool = { _ in false }
    var pairPhoto: ((DocsDirectLayout, UUID, UUID, Bool) -> Void)? = nil
    var mergeAction: ((DocsDirectLayout, Set<UUID>) -> (() -> Void)?)? = nil
    var onInteraction: (UUID, Bool) -> Void = { _, _ in }

    func makeUIView(context: Context) -> Host { Host(self) }
    func updateUIView(_ view: Host, context: Context) { view.update(self) }
    static func dismantleUIView(_ view: Host, coordinator: ()) { view.detach() }

    /// Listen on this stage's scroll view so a stationary hold on media
    /// can continue into a lift without stealing the table's tap or resize.
    final class Host: UIView, UIGestureRecognizerDelegate {
        private var input: DocsDirectSurface
        private var surface: Surface?
        private let pickup = UILongPressGestureRecognizer()
        private let objectPan = UIPanGestureRecognizer()
        private var contact = DocsPullOrigin()
        private var tracking = DocsBlockPull.Tracking()
        private let feedback = DocsPullFeedback()
        private var pending: DocsStageHit?
        private var holdOrigin: CGPoint?
        private var holdTarget: DocsStageHit?

        init(_ input: DocsDirectSurface) {
            self.input = input
            super.init(frame: .zero)
            pickup.minimumPressDuration = 0.34
            pickup.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
            objectPan.allowedTouchTypes = pickup.allowedTouchTypes
            objectPan.maximumNumberOfTouches = 1
            objectPan.delegate = self
            objectPan.addTarget(self, action: #selector(pullObject(_:)))
            pickup.delegate = self
            pickup.addTarget(self, action: #selector(liftObject(_:)))
            update(input)
        }

        required init?(coder: NSCoder) { fatalError("Programmatic only") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            pickup.view?.removeGestureRecognizer(pickup)
            objectPan.view?.removeGestureRecognizer(objectPan)
            pending = nil
            holdOrigin = nil
            holdTarget = nil
            input.collectionPull?.finish()
            feedback.end()
            guard window != nil else { surface?.stop(); return }
            var ancestor = superview
            while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
            ancestor?.addGestureRecognizer(pickup)
            ancestor?.addGestureRecognizer(objectPan)
        }

        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            surface != nil && super.point(inside: point, with: event)
        }

        func update(_ input: DocsDirectSurface) {
            self.input = input
            if surface?.model.id != input.layout?.id {
                detachSurface()
                if let layout = input.layout { install(layout) }
            }
            surface?.input = input
            if let surface, !surface.active { surface.paint(input.selection) }
        }

        private func install(_ layout: DocsDirectLayout) {
            let child = Surface(input, model: layout)
            child.frame = bounds
            child.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            addSubview(child)
            surface = child
        }

        private func detachSurface() {
            let wasActive = surface?.active == true
            holdOrigin = nil
            holdTarget = nil
            surface?.stop()
            surface?.removeFromSuperview()
            surface = nil
            if wasActive {
                DispatchQueue.main.async { [weak self] in
                    if self?.surface?.active != true {
                        self?.input.lifting = false
                    }
                }
            }
        }

        func detach() {
            pickup.view?.removeGestureRecognizer(pickup)
            objectPan.view?.removeGestureRecognizer(objectPan)
            pending = nil
            holdOrigin = nil
            holdTarget = nil
            input.collectionPull?.finish()
            feedback.end()
            detachSurface()
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            let point = touch.location(in: self)
            guard surface == nil, bounds.contains(point) else { return false }
            if gesture === pickup {
                // Keep taps inexpensive. Resolve the row only when UIKit recognizes a hold.
                holdOrigin = point
                holdTarget = nil
            } else if gesture === objectPan {
                var ancestor = touch.view
                while let view = ancestor, view !== gesture.view {
                    if let scroll = view as? UIScrollView, scroll.isScrollEnabled,
                       scroll.contentSize.width > scroll.bounds.width + 1 { return false }
                    if view is UITextField || (view as? UITextView)?.isFirstResponder == true { return false }
                    ancestor = view.superview
                }
                contact.touch(point)
                tracking = DocsBlockPull.Tracking()
                pending = nil
            }
            return true
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard surface == nil, let window else { return false }
            if gestureRecognizer === pickup {
                let point = pickup.location(in: self)
                guard let origin = holdOrigin, bounds.contains(point),
                      let hit = input.target(origin, true),
                      hit.acceptsHold(from: origin, at: point, tolerance: pickup.allowableMovement) else { return false }
                holdTarget = hit
                return true
            }
            guard gestureRecognizer === objectPan else { return false }
            let motion = contact.begin(at: objectPan.location(in: self),
                translation: objectPan.translation(in: self), velocity: objectPan.velocity(in: self))
            guard DocsBlockPull.horizontal(motion), let origin = contact.start,
                  let hit = input.target(origin, false),
                  hit.accepts(origin, motion: motion, screenX: convert(origin, to: window).x,
                              width: window.bounds.width) else { return false }
            pending = hit
            return true
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer,
                               shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            gesture === objectPan && other is UIPanGestureRecognizer && other.view === gesture.view
        }

        @objc private func pullObject(_ pan: UIPanGestureRecognizer) {
            guard let hit = pending, surface == nil, window != nil,
                  pan.state == .began || pan.state == .changed || pan.state == .ended else {
                pending = nil
                input.collectionPull?.finish()
                feedback.end()
                return
            }
            let delta = contact.delta(pan.translation(in: self))
            let engaged = tracking.update(delta, zoom: hit.zoom)
            if input.isCollection(hit.id) {
                input.collectionPull?.move(hit.id, x: delta.x, zoom: hit.zoom)
            }
            feedback.show(in: self, row: hit.frame, x: delta.x, zoom: hit.zoom, removing: false, ink: input.selectionInk)
            guard pan.state == .ended else { return }
            input.collectionPull?.finish()
            pending = nil
            guard engaged, let origin = contact.start, input.target(origin, false) == hit,
                  let layout = input.pickup(hit.id) else {
                feedback.end()
                return
            }
            if surface == nil { install(layout) }
            feedback.end(committed: true)
        }

        @objc private func liftObject(_ gesture: UILongPressGestureRecognizer) {
            // R3.5 / R3.7: Selection and movement are separate deliberate actions.
            // A stationary hold on an unselected object selects it first; dragging or
            // holding the already-selected block on `Surface` performs the lift and move.
            guard gesture.state == .began else { return }
            defer {
                holdOrigin = nil
                holdTarget = nil
            }
            let point = gesture.location(in: self)
            guard surface == nil, window != nil, let hit = holdTarget,
                  let origin = holdOrigin,
                  hit.acceptsHold(from: origin, at: point, tolerance: gesture.allowableMovement),
                  input.target(point, true) == hit, let layout = input.pickup(hit.id) else { return }
            if surface == nil { install(layout) }
        }
    }

    final class Surface: UIView, UIGestureRecognizerDelegate, UIEditMenuInteractionDelegate {
        private lazy var blockMenu = UIEditMenuInteraction(delegate: self)
        var input: DocsDirectSurface
        private var tint: UIColor { input.selectionInk }
        private let highlights = CAShapeLayer()
        private let borders = CAShapeLayer()
        private let rings = CAShapeLayer()
        private let dots = CAShapeLayer()
        private let marker = CAShapeLayer()
        private let markerAnchor = CAShapeLayer()
        private let pan = UIPanGestureRecognizer()
        private let hold = UILongPressGestureRecognizer()
        private var base = Set<UUID>()
        private var current = Set<UUID>()
        private var sweepStart: Int?
        private var pick: DocsDirectLayout.Pick?
        private var preview: UIView?
        private var target: DocsDirectLayout.Drop?
        private weak var scroll: UIScrollView?
        private var finger: CGPoint = .zero
        private var clock: CADisplayLink?
        private var resizeOwner: UUID?
        private let feedback = DocsPullFeedback()
        private var pullStart: Int?
        private var tracking = DocsBlockPull.Tracking()
        private var holdingNewRow = false
        var active: Bool { pick != nil || sweepStart != nil || pullStart != nil || holdingNewRow }

        /// Preview membership during a stationary hold. No binding write
        /// until release, so cancellation restores the exact sparse set.
        func beginRowHold(at index: Int) {
            guard !active, model.rows.indices.contains(index) else { return }
            let row = model.rows[index]
            guard !model.pick(input.selection).contains(row) else { return }
            base = input.selection
            current = base.union([row.id])
            holdingNewRow = true
            input.onInteraction(model.id, true)
            paint(current)
            animateSelectionFade(exiting: false)
        }

        func finishRowHold() {
            guard holdingNewRow else { return }
            let valid = input.layout?.id == model.id && input.selection == base
            stop(restoreBase: false)
            if valid { input.selection = current }
            paint(input.selection)
        }

        private var contact = DocsPullOrigin()
        private var startsHorizontal = false

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            if gestureRecognizer === pan {
                guard !active else { return false }
                contact.touch(touch.location(in: self))
            }
            return true
        }

        private func isPull(_ gesture: UIGestureRecognizer) -> Bool {
            gesture === pan && startsHorizontal
        }

        private func updatePull(_ index: Int) {
            let delta = contact.delta(pan.translation(in: self))
            let row = model.rows[index]
            _ = tracking.update(delta, zoom: model.zoom)
            let next = model.pullSelection(base, from: index, at: pan.location(in: self),
                                           tracking: tracking, previous: current)
            if next != current {
                current = next
                paint(current)
            }
            // The stage outlives this surface when the last row is deselected.
            let host = superview ?? self
            if input.isCollection(row.id) {
                input.collectionPull?.move(row.id, x: delta.x, zoom: model.zoom)
            }
            feedback.show(in: host, row: convert(row.rect, to: host), x: delta.x,
                          zoom: model.zoom, removing: base.contains(row.id), ink: tint)
        }
        let model: DocsDirectLayout

        init(_ input: DocsDirectSurface, model: DocsDirectLayout) {
            self.model = model
            self.input = input
            super.init(frame: .zero)
            isOpaque = false
            accessibilityElementsHidden = true
            for layer in [highlights, borders, rings, dots, marker, markerAnchor] { self.layer.addSublayer(layer) }
            borders.fillColor = nil
            borders.strokeColor = tint.cgColor
            borders.lineWidth = 1 / model.zoom
            rings.fillColor = nil
            rings.strokeColor = UIColor.secondaryLabel.withAlphaComponent(0.36).cgColor
            rings.lineWidth = 1 / model.zoom
            dots.fillColor = tint.cgColor
            markerAnchor.strokeColor = tint.cgColor
            markerAnchor.lineWidth = 1.5 / model.zoom
            markerAnchor.fillColor = input.paperBackground.cgColor
            highlights.fillColor = tint.withAlphaComponent(0.18).cgColor
            highlights.strokeColor = tint.withAlphaComponent(0.38).cgColor
            highlights.lineWidth = 0.6 / model.zoom
            pan.maximumNumberOfTouches = 1
            hold.minimumPressDuration = 0.32
            for recognizer: UIGestureRecognizer in [pan, hold] {
                recognizer.delegate = self
                recognizer.addTarget(self, action: #selector(drag(_:)))
                addGestureRecognizer(recognizer)
            }
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
            let secondary = UITapGestureRecognizer(target: self, action: #selector(openBlockMenu(_:)))
            secondary.buttonMaskRequired = .secondary
            secondary.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
            addGestureRecognizer(secondary)
            addInteraction(blockMenu)
            NotificationCenter.default.addObserver(
                self, selector: #selector(appWillResignActive),
                name: UIApplication.willResignActiveNotification, object: nil
            )
            paint(input.selection)
            if !input.selection.isEmpty { animateSelectionFade(exiting: false) }
        }

        deinit {
            NotificationCenter.default.removeObserver(self)
            clock?.invalidate()
            // stop() normally releases synchronously. Deinit is nonisolated,
            // so only pass the outstanding identifier across to the main actor.
            if let owner = resizeOwner {
                Task { @MainActor in DocsDirectResizeLocks.release(owner) }
            }
        }

        @objc private func appWillResignActive() {
            guard active else { return }
            stop(restoreBase: true)
            input.lifting = false
        }

        required init?(coder: NSCoder) { fatalError("Programmatic only") }

        func paint(_ ids: Set<UUID>) {
            highlights.fillColor = tint.withAlphaComponent(0.11).cgColor
            highlights.strokeColor = tint.withAlphaComponent(0.18).cgColor
            rings.strokeColor = tint.withAlphaComponent(0.45).cgColor
            dots.fillColor = tint.cgColor
            borders.strokeColor = tint.cgColor
            let fill = UIBezierPath(), empty = UIBezierPath(), checked = UIBezierPath()
            let outlines = UIBezierPath()
            let selected = model.pick(ids)
            let radius = 6 / model.zoom
            for row in model.rows {
                let on = selected.contains(row)
                if on {
                    let path = model.outlined.contains(row.id) ? outlines : fill
                    let rect = model.outlined.contains(row.id) ? row.rect : row.rect.insetBy(dx: -8 / model.zoom, dy: 0)
                    path.append(UIBezierPath(roundedRect: rect, cornerRadius: radius))
                }
                let r = min(radius, row.rect.height * 0.38)
                let center = DocsActiveRowGeometry.circleCenter(in: row.rect, zoom: model.zoom)
                let circle = UIBezierPath(ovalIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
                (on ? checked : empty).append(circle)
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            highlights.path = fill.cgPath
            borders.path = outlines.cgPath
            rings.path = empty.cgPath
            dots.path = checked.cgPath
            CATransaction.commit()
        }

        private func animateSelectionFade(exiting: Bool) {
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            let reveal = CATransition()
            reveal.type = .fade
            // Visual transition intervals only (R5381 observed ~167–183 ms entry, ~117–133 ms exit).
            reveal.duration = exiting ? 0.12 : 0.16
            for layer in [dots, highlights, borders] { layer.add(reveal, forKey: "selection") }
        }

        @objc private func openBlockMenu(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, window != nil, !active, input.layout?.id == model.id else { return }
            let point = gesture.location(in: self)
            guard let row = model.selectionHit(point), model.pick(input.selection).contains(model.rows[row]) else { return }
            blockMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
        }

        func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                                 suggestedActions: [UIMenuElement]) -> UIMenu? {
            let ids = input.selection
            let pick = model.pick(ids)
            guard !active, input.layout?.id == model.id, !model.blocked(pick),
                  let row = model.selectionHit(configuration.sourcePoint), pick.contains(model.rows[row]),
                  let merge = input.mergeAction?(model, ids) else { return nil }
            let action = UIAction(title: "Merge Into One Block", image: UIImage(systemName: "text.alignleft")) {
                [weak self] _ in
                guard let self, self.window != nil, !self.active, self.input.selection == ids,
                      self.input.layout?.id == self.model.id else { return }
                merge()
            }
            return UIMenu(children: [action])
        }

        @objc private func tap(_ gesture: UITapGestureRecognizer) {
            toggleSelection(at: gesture.location(in: self))
        }

        func toggleSelection(at point: CGPoint) {
            guard !active, let i = model.selectionHit(point) else { return }
            let priorCount = input.selection.count
            let next = model.sweep(input.selection, from: i, through: i)
            paint(next)
            input.selection = next
            animateSelectionFade(exiting: next.count < priorCount)
            if next.isEmpty { input.cancelPickup() }
        }

        private func origin(_ gesture: UIGestureRecognizer) -> CGPoint {
            let at = gesture.location(in: self)
            return gesture === pan ? (contact.start ?? at) : at
        }

        override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard gestureRecognizer === pan || gestureRecognizer === hold else { return !active }
            if gestureRecognizer === pan {
                let motion = contact.begin(at: pan.location(in: self), translation: pan.translation(in: self),
                                           velocity: pan.velocity(in: self))
                startsHorizontal = DocsBlockPull.horizontal(motion)
            }
            let point = origin(gestureRecognizer)
            guard !active, let i = model.selectionHit(point) else { return false }
            let row = model.rows[i]
            let circleCenter = DocsActiveRowGeometry.circleCenter(in: row.rect, zoom: model.zoom)
            let onCircle = DocsActiveRowGeometry.hitsCircle(point, in: row.rect, zoom: model.zoom) ||
                (model.zoom.isFinite && model.zoom > 0 &&
                 abs(point.x - circleCenter.x) <= 22 / model.zoom &&
                 abs(point.y - circleCenter.y) <= 22 / model.zoom)
            if onCircle {
                return gestureRecognizer === pan
            }
            if isPull(gestureRecognizer) {
                guard let window else { return false }
                let x = convert(point, to: window).x
                return x >= 28 && x < window.bounds.width - 28
            }
            let chosen = model.pick(input.selection)
            if gestureRecognizer === hold && !chosen.contains(row) {
                return true
            }
            return chosen.contains(row) && !model.blocked(chosen)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            gestureRecognizer === pan && otherGestureRecognizer.view is UIScrollView
        }

        @objc func drag(_ gesture: UIGestureRecognizer) {
            switch gesture.state {
            case .began:
                let external = gesture !== pan && gesture !== hold
                let start = external ? model.rows.firstIndex(where: { $0.id == model.initial }) : model.selectionHit(origin(gesture))
                guard !active, let window, let i = start else { return }
                let row = model.rows[i]
                let originPoint = origin(gesture)
                let circleCenter = DocsActiveRowGeometry.circleCenter(in: row.rect, zoom: model.zoom)
                let hitsTrailingCircle = !external && (
                    DocsActiveRowGeometry.hitsCircle(originPoint, in: row.rect, zoom: model.zoom) ||
                    (model.zoom.isFinite && model.zoom > 0 &&
                     abs(originPoint.x - circleCenter.x) <= 22 / model.zoom &&
                     abs(originPoint.y - circleCenter.y) <= 22 / model.zoom)
                )
                if isPull(gesture) && !hitsTrailingCircle {
                    base = input.selection
                    current = base
                    tracking = DocsBlockPull.Tracking()
                    pullStart = i
                    input.onInteraction(model.id, true)
                    updatePull(i)
                    return
                }
                // R3.5 / R3.7: Holding an unselected row selects it first; moving requires
                // an already selected origin.
                if gesture === hold && !model.pick(input.selection).contains(row) {
                    beginRowHold(at: i)
                    return
                }
                var ancestor = superview
                while let view = ancestor, !(view is UIScrollView) { ancestor = view.superview }
                guard let pane = ancestor as? UIScrollView else { return }
                scroll = pane
                base = input.selection
                current = base
                if hitsTrailingCircle {
                    sweepStart = i
                } else {
                    if !model.pick(base).contains(row) { current = [row.id] }
                    let lifted = model.pick(current)
                    guard !model.blocked(lifted) else { return }
                    pick = lifted
                    lift(lifted, in: pane, at: gesture.location(in: self))
                    input.lifting = true
                }
                input.onInteraction(model.id, true)
                resizeOwner = DocsDirectResizeLocks.acquire()
                finger = gesture.location(in: window)
                clock = CADisplayLink(target: self, selector: #selector(tick(_:)))
                clock?.add(to: .main, forMode: .common)
                track()
            case .changed:
                if holdingNewRow { return }
                if let pullStart { updatePull(pullStart); return }
                guard active else { return }
                finger = gesture.location(in: window)
                track()
            case .ended:
                if holdingNewRow {
                    if gesture === hold { finishRowHold() }
                    return
                }
                if let pullStart {
                    updatePull(pullStart)
                    let commit = input.layout?.id == model.id && base == input.selection && current != base
                    feedback.end(committed: commit)
                    stop(restoreBase: !commit)
                    if commit {
                        input.selection = current
                        if current.isEmpty { input.cancelPickup() }
                    } else { paint(input.selection) }
                    return
                }
                guard active else { return }
                guard input.selection == base, input.layout?.id == model.id else {
                    stop(restoreBase: false)
                    paint(input.selection)
                    input.lifting = false
                    return
                }
                finger = gesture.location(in: window)
                track()
                let drop = target
                let liftedPick = pick
                let sweeping = sweepStart != nil
                if sweeping {
                    let priorCount = base.count
                    stop(restoreBase: false)
                    input.selection = current
                    animateSelectionFade(exiting: current.count < priorCount)
                    if current.isEmpty { input.cancelPickup() }
                } else {
                    stop(restoreBase: drop == nil)
                    input.lifting = false
                    if let drop {
                        if let beside = drop.beside,
                           let draggedID = liftedPick.flatMap({ model.soleImageID(for: $0) }) {
                            input.pairPhoto?(model, draggedID, beside.target, beside.trailing)
                        } else {
                            input.move(model, current, drop.destination)
                        }
                    }
                }
            case .failed, .cancelled:
                if active {
                    stop(restoreBase: true)
                    input.lifting = false
                }
            default: break
            }
        }

        @objc private func tick(_ link: CADisplayLink) {
            guard let scroll, let window else {
                stop()
                input.lifting = false
                return
            }
            let point = scroll.convert(finger, from: window)
            let viewport = scroll.bounds.inset(by: scroll.adjustedContentInset)
            guard viewport.height > 0, point.x >= viewport.minX, point.x <= viewport.maxX else { return }
            let edge = min(56, viewport.height / 4)
            guard edge > 0 else { return }
            let rawSpeed = max(0, point.y - viewport.maxY + edge) - max(0, viewport.minY + edge - point.y)
            let speed = max(-edge, min(edge, rawSpeed))
            guard speed != 0 else { return }
            let minY = -scroll.adjustedContentInset.top
            let maxY = max(minY, scroll.contentSize.height - scroll.bounds.height + scroll.adjustedContentInset.bottom)
            let dt = min(0.05, max(0, link.targetTimestamp - link.timestamp))
            guard dt > 0 else { return }
            let oldY = scroll.contentOffset.y
            let nextY = max(minY, min(maxY, oldY + speed * 12 * CGFloat(dt)))
            guard abs(nextY - oldY) > 0.01 else { return }
            scroll.contentOffset.y = nextY
            track()
        }

        private func track() {
            guard let scroll, let window else { return }
            let point = convert(finger, from: window)
            let inside = scroll.bounds.contains(scroll.convert(finger, from: window)) && bounds.contains(point)
            if let start = sweepStart {
                if inside, let i = model.sweepRow(at: point) {
                    let ids = model.sweep(base, from: start, through: i)
                    if current != ids { current = ids; paint(ids) }
                }
            } else if let pick {
                preview?.center = point
                let next = inside ? model.drop(point, pick: pick) : nil
                if next == target { return }
                target = next
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                if let next {
                    let corner: CGFloat = next.inside ? 6 : (next.beside != nil ? 1.5 / model.zoom : 1)
                    marker.path = UIBezierPath(roundedRect: next.rect, cornerRadius: corner).cgPath
                    marker.fillColor = tint.withAlphaComponent(next.inside ? 0.14 : 1).cgColor
                    marker.strokeColor = next.inside ? tint.cgColor : nil
                    marker.lineWidth = 1.5 / model.zoom
                    if !next.inside && next.beside == nil {
                        let r = 3.5 / model.zoom
                        let anchorRect = CGRect(x: next.rect.minX - r, y: next.rect.midY - r, width: 2 * r, height: 2 * r)
                        markerAnchor.fillColor = input.paperBackground.cgColor
                        markerAnchor.path = UIBezierPath(ovalIn: anchorRect).cgPath
                    } else {
                        markerAnchor.path = nil
                    }
                } else {
                    marker.path = nil
                    markerAnchor.path = nil
                }
                CATransaction.commit()
            }
        }

        private func lift(_ pick: DocsDirectLayout.Pick, in pane: UIScrollView, at point: CGPoint) {
            let scale = model.zoom
            let photo = (pick.count == 1 && pick.objects.first.map { item in
                model.images.contains { $0.id == item.id }
            } == true) || model.soleImageID(for: pick) != nil
            let width = pick.count == 1 ? bounds.width : min(bounds.width * 0.65, 340 / scale)
            let stack = UIView(frame: CGRect(x: 0, y: 0, width: width, height: 0))
            stack.isUserInteractionEnabled = false
            highlights.isHidden = true
            borders.isHidden = true
            dots.isHidden = true
            rings.isHidden = true
            var y: CGFloat = 0
            var tiles = 0
            for row in model.rows where pick.contains(row) {
                if tiles == 3 { break }
                let crop = convert(row.rect, to: pane).intersection(pane.bounds)
                guard !crop.isEmpty else { continue }
                let box = photo ? crop : CGRect(x: crop.minX, y: crop.minY, width: crop.width, height: min(170, crop.height))
                guard let tile = pane.resizableSnapshotView(from: box, afterScreenUpdates: false,
                                                            withCapInsets: .zero) else { continue }
                if photo {
                    let size = DocsPhotoRows.liftSize(box.size)
                    guard size.width > 0, size.height > 0 else { continue }
                    stack.bounds.size.width = size.width / scale
                    tile.frame = CGRect(x: 0, y: 0, width: size.width / scale, height: size.height / scale)
                } else {
                    tile.frame = CGRect(x: 0, y: y, width: width, height: width * box.height / box.width)
                }
                tile.layer.cornerRadius = 5
                tile.clipsToBounds = true
                stack.addSubview(tile)
                tiles += 1
                y = tile.frame.maxY + 2
            }
            if y == 0 {
                let label = UILabel()
                label.text = "  \(pick.count) selected"
                label.frame = CGRect(x: 0, y: 0, width: width, height: 34)
                label.backgroundColor = .secondarySystemBackground
                stack.addSubview(label)
                y = 34
            }
            stack.bounds.size.height = y
            stack.center = point
            stack.layer.shadowOpacity = 0.32
            stack.layer.shadowRadius = 12
            if pick.count > 1 {
                let badge = UILabel()
                badge.font = .boldSystemFont(ofSize: 14 / scale)
                badge.textColor = .white
                badge.backgroundColor = .systemBlue
                badge.textAlignment = .center
                badge.text = String(pick.count)
                badge.sizeToFit()
                badge.bounds.size = CGSize(width: max(22 / scale, badge.bounds.width + 10 / scale), height: 22 / scale)
                badge.center = CGPoint(x: width, y: 0)
                badge.layer.borderColor = UIColor.white.cgColor
                badge.layer.borderWidth = 1 / scale
                badge.layer.cornerRadius = 11 / scale
                badge.clipsToBounds = true
                stack.addSubview(badge)
            }
            preview = stack
            addSubview(stack)
            let shaded = UIBezierPath()
            for row in model.rows where pick.contains(row) { shaded.append(UIBezierPath(rect: row.rect)) }
            highlights.fillColor = input.paperBackground.withAlphaComponent(0.62).cgColor
            highlights.strokeColor = nil
            highlights.path = shaded.cgPath
            highlights.isHidden = false
            if !UIAccessibility.isReduceMotionEnabled {
                let startScale: CGFloat = pick.count == 1 ? 0.95 : 1.35
                stack.transform = CGAffineTransform(scaleX: startScale, y: startScale)
                UIView.animate(withDuration: 0.26, delay: 0, usingSpringWithDamping: 0.84, initialSpringVelocity: 0) {
                    stack.transform = .identity
                }
            }
        }

        func stop(restoreBase: Bool = true) {
            clock?.invalidate()
            clock = nil
            if let owner = resizeOwner {
                resizeOwner = nil
                DocsDirectResizeLocks.release(owner)
            }
            guard active else { return }
            defer { input.onInteraction(model.id, false) }
            feedback.end()
            holdingNewRow = false
            input.collectionPull?.finish()
            pullStart = nil
            sweepStart = nil
            pick = nil
            target = nil
            marker.path = nil
            markerAnchor.path = nil
            preview?.removeFromSuperview()
            preview = nil
            borders.isHidden = false
            dots.isHidden = false
            rings.isHidden = false
            highlights.fillColor = tint.withAlphaComponent(0.18).cgColor
            highlights.strokeColor = tint.withAlphaComponent(0.38).cgColor
            if restoreBase { paint(input.selection) }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { stop() }
        }
    }
}

struct DocsDirectBar: View {
    let count: Int
    let canStyle: Bool
    let canUngroup: Bool
    let pageCard: Bool?
    let locked: Bool
    let apply: (TextBlockPlan.Action) -> Void
    let style: () -> Void
    let organize: () -> Void
    var copyAs: ((DocsCopy) -> Void)? = nil
    var exportSelection: (() -> Void)? = nil
    var merge: (() -> Void)? = nil
    var commandSelection = Set<UUID>()
    var transfer: (() -> (DocsBlockTransfer, DocsTransferRoute))? = nil
    @State private var moving: DocsBlockTransfer?
    @State private var moveRoute: DocsTransferRoute?
    @State private var showCommands = false
    @State private var pageStyle = false
    @State private var deleting = false
    @State private var kind: TextBlock.Kind?
    @State private var title = ""

    private func item(_ title: String, _ icon: String, _ color: Color = .primary) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 19, weight: .medium)).frame(height: 24)
            Text(title).font(.caption2).lineLimit(1)
        }
        .foregroundStyle(color)
        .frame(minWidth: 58, minHeight: 62)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var selectionCommands: some View {
        if let merge, !locked, !commandSelection.isEmpty, kind == nil, !deleting, !pageStyle, moving == nil {
            Button { showCommands = true } label: { item("Commands", "command", .accentColor) }
                .accessibilityLabel("Block Commands")
                .keyboardShortcut("/", modifiers: [])
                .popover(isPresented: $showCommands) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Block Commands").font(.caption).foregroundStyle(.secondary).padding(.bottom, 8)
                        Button {
                            showCommands = false
                            merge()
                        } label: {
                            Label("Merge Into One Block", systemImage: "text.alignleft")
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .keyboardShortcut(.defaultAction)
                        Button(DocsStrings.label("Cancel"), role: .cancel) { showCommands = false }
                            .keyboardShortcut(.cancelAction)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain).padding(14).frame(idealWidth: 288)
                    .presentationCompactAdaptation(.popover)
                }
                .onChange(of: commandSelection) { _, _ in showCommands = false }
                .onDisappear { showCommands = false }
        }
    }

    private var tools: some View {
        HStack(spacing: 6) {
            selectionCommands
            if let pageCard {
                Button { pageStyle = true } label: { item("Style", "textformat", .purple) }
                    .popover(isPresented: $pageStyle) {
                        HStack(spacing: 12) {
                            Button {
                                pageStyle = false
                                if pageCard { apply(.presentation(nil)) }
                            } label: {
                                item("Page", "doc.text", pageCard ? .primary : .cyan)
                            }.accessibilityAddTraits(pageCard ? [] : .isSelected)
                            Button {
                                pageStyle = false
                                style()
                            } label: {
                                item("Card", "rectangle.stack", pageCard ? .cyan : .primary)
                            }.accessibilityAddTraits(pageCard ? .isSelected : [])
                        }
                        .buttonStyle(.plain).padding(12).presentationCompactAdaptation(.popover)
                    }
            } else if canStyle {
                Button(action: style) { item("Style", "textformat", .purple) }
            }
            Menu {
                if let merge { Button("Merge Into One Block", systemImage: "text.alignleft", action: merge) }
                if canUngroup { Button("Ungroup") { apply(.ungroup) } }
                Button("Group as Section") { title = ""; kind = .section }
                Button("Group as Page") { title = ""; kind = .page }
            } label: { item("Group", "wand.and.stars", .mint) }.disabled(locked)
            Menu {
                Button("Duplicate", systemImage: "plus.square.on.square") { apply(.duplicate) }.disabled(locked)
                if let copyAs {
                    Menu("Copy As", systemImage: "doc.on.doc") {
                        ForEach(DocsCopy.allCases, id: \.self) { mode in
                            Button(mode.rawValue) { copyAs(mode) }
                        }
                    }
                }
                if let exportSelection {
                    Button("Export Selection…", systemImage: "square.and.arrow.up", action: exportSelection)
                }
                if let transfer, !locked {
                    Button("Move to Document…", systemImage: "arrow.right.doc.on.clipboard") {
                        let (move, route) = transfer()
                        moveRoute = route
                        moving = move
                    }
                }
                Button(DocsStrings.label("Organize Blocks"), systemImage: "list.bullet.indent", action: organize)
            } label: { item("Actions", "square.and.arrow.up") }
            Button { apply(.emptySibling) } label: { item("New Cell Block", "plus.square", .cyan) }
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            ViewThatFits(in: .horizontal) {
                tools.fixedSize(horizontal: true, vertical: false)
                ScrollView(.horizontal, showsIndicators: false) { tools }
            }
            Button { deleting = true } label: { item("Delete", "trash", .red) }
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                .disabled(locked)
        }
        .buttonStyle(.plain)
        .padding(.leading, 10).padding(4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .shadow(color: .black.opacity(0.17), radius: 14, y: 4)
        .padding(12)
        .sheet(item: $moving, onDismiss: { moveRoute = nil }) { move in
            if let moveRoute { DocsTransferPicker(move: move, route: moveRoute) }
        }
        .alert("Are you sure?", isPresented: $deleting) {
            Button(DocsStrings.label("Cancel"), role: .cancel) {}
            Button("Delete", role: .destructive) { apply(.delete) }
        } message: { Text(count == 1 ? "Delete 1 item?" : "Delete \(count) items?") }
        .alert("Group", isPresented: Binding(get: { kind != nil }, set: { if !$0 { kind = nil } })) {
            TextField("Title", text: $title)
            Button(DocsStrings.label("Cancel"), role: .cancel) {}
            Button("Group") {
                if let kind { apply(.wrap(kind, title)) }
            }.disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}
