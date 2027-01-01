import SwiftUI
import UIKit
import DocumentModel

/// Captured return state when opening a Collection record (C01.4).
/// Restores placement, view, group occurrence, row, scroll, search, collapsed groups, and pane.
struct DocsRecordOrigin: Equatable, Sendable {
    let placementID: UUID
    let viewID: UUID
    let recordID: UUID
    let groupOccurrence: String?
    let rowIndex: Int?
    let horizontalOffset: CGFloat
    let searchQuery: String
    let isSearching: Bool
    let collapsedGroups: Set<CollectionValue?>
    let isSecondaryPane: Bool
    var rowOrder = DocsRowOrder()
}

/// Transient per-placement UI state preserved across inline <-> expanded transitions (V35).
/// Never persisted inside the shared Collection or document undo history.
struct DocsCollectionUIState: Equatable {
    var searchQuery = ""
    var isSearching = false
    var collapsedGroups = Set<CollectionValue?>()
    var activeRecordID: UUID?
    var scrollRowID: String?
    var scrollColumnID: UUID?
    var horizontalOffset: CGFloat = 0
    var tableWidths = DocsTableWidths()
    var rowOrder = DocsRowOrder()
    var restored: DocsRecordReturn?

    mutating func toggleRecord(_ id: UUID) {
        let deselect = activeRecordID == id
        clearRecordSelection()
        if !deselect { activeRecordID = id }
    }

    mutating func clearRecordSelection() {
        activeRecordID = nil
        scrollRowID = nil
        scrollColumnID = nil
        restored = nil
        lastRecordOrigin = nil
    }

    mutating func applySavedOutcome(_ id: UUID, message: String?, destination: DocsRecordOrigin?) {
        clearRecordSelection()
        returnBanner = message
        guard message == nil else { return }
        activeRecordID = id
        lastRecordOrigin = destination
    }

    func canReturn(_ request: DocsRecordReturn, to projection: DocsCollectionInlineProjection) -> Bool {
        // Deleted records can still deliver a notice, but never own a selection.
        if request.message != nil { return true }
        let prior = request.origin
        guard projection.item.records.contains(where: { $0.id == prior.recordID }) else { return false }
        guard request.selectionOnly else { return true }
        let source = DocsRecordOrigin(placementID: prior.placementID, viewID: prior.viewID,
                                      recordID: prior.recordID, groupOccurrence: nil, rowIndex: nil,
                                      horizontalOffset: horizontalOffset, searchQuery: searchQuery,
                                      isSearching: isSearching, collapsedGroups: collapsedGroups,
                                      isSecondaryPane: prior.isSecondaryPane, rowOrder: rowOrder)
        return source.destination(for: source.recordID, in: projection) != nil
    }

    mutating func restore(_ request: DocsRecordReturn, placement: UUID, view: UUID, secondary: Bool) {
        let origin = request.origin
        let entry = origin.entry
        guard entry.sourceCollectionLinkID == placement, entry.sourceViewID == view,
              origin.isSecondaryPane == secondary, origin.horizontalOffset.isFinite, request.claim(.state) else { return }
        if request.selectionOnly || request.message != nil {
            applySavedOutcome(origin.recordID, message: request.message, destination: nil)
            return
        }
        returnBanner = nil
        searchQuery = origin.searchQuery
        isSearching = origin.isSearching
        collapsedGroups = origin.collapsedGroups
        activeRecordID = entry.destinationID
        horizontalOffset = max(0, origin.horizontalOffset)
        scrollRowID = origin.rowKey
        lastRecordOrigin = origin
        restored = request
    }

    var lastRecordOrigin: DocsRecordOrigin?
    var returnBanner: String?
}

/// Revision- and generation-keyed projection cache for mounted modern Docs Collection cards.
/// Offscreen or cancelled requests never overwrite a newer revision.
struct DocsCollectionInlineCache {
    typealias Key = CollectionPreview.Key
    private(set) var states = [Key: DocsCollectionInlineProjection.State]()
    private(set) var generation = 0

    mutating func invalidate(_ collectionID: UUID) {
        generation &+= 1
        states = states.filter { $0.key.collectionID != collectionID }
    }

    mutating func invalidateAll() {
        generation &+= 1
        states.removeAll()
    }

    mutating func prepare(_ keys: Set<Key>) -> Set<Key> {
        states = states.filter { keys.contains($0.key) }
        return keys.subtracting(states.keys)
    }

    mutating func publish(_ key: Key, state: DocsCollectionInlineProjection.State, generation: Int) {
        guard self.generation == generation else { return }
        states[key] = state
    }

    mutating func publish(_ projection: DocsCollectionInlineProjection, generation: Int) {
        guard self.generation == generation else { return }
        let key = CollectionPreview.Key(.init(collectionID: projection.key.collectionID, viewID: projection.key.viewID))
        states[key] = .available(projection)
    }
}

/// Counts active note placements referencing a given Collection saved view.
/// Used before destructive view deletion so users see the exact impact (CL-23, CL-94, 8O.5 / G15).
enum DocsViewReferenceInspector {
    struct Report: Equatable, Sendable {
        let placements: Int
        let notes: Int
        let unreadableNotes: Int

        var isIncomplete: Bool { unreadableNotes > 0 }
    }

    static func inspect(collectionID: UUID, viewID: UUID, in store: VeritasLibraryStore) -> Report {
        let manifest = store.loadManifestOrBootstrap()
        var placements = 0
        var notes = 0
        var unreadable = 0
        for summary in NoteCardSummary.latestByID(manifest.summaries).values where summary.deletedAt == nil {
            guard let doc = try? store.loadDocument(id: summary.id) else {
                unreadable += 1
                continue
            }
            guard doc.deletedAt == nil else { continue }
            let hits = doc.collectionReferences.filter {
                $0.collectionID == collectionID && $0.viewID == viewID
            }.count
            if hits > 0 {
                placements += hits
                notes += 1
            }
        }
        return Report(placements: placements, notes: notes, unreadableNotes: unreadable)
    }

    static func referencingPlacementCount(collectionID: UUID, viewID: UUID, in store: VeritasLibraryStore) -> Int {
        inspect(collectionID: collectionID, viewID: viewID, in: store).placements
    }

    static func referencingNoteCount(collectionID: UUID, viewID: UUID, in store: VeritasLibraryStore) -> Int {
        inspect(collectionID: collectionID, viewID: viewID, in: store).notes
    }
}

/// Visual tokens matching V26 2x6 rounded-square placement palette (isolated to Docs placements).
enum DocsPlacementPalette {
    /// Ordering, tabs and footer preferences alone do not opt in to a card.
    static func hasContainer(_ style: DocsPlacementStyle?) -> Bool {
        guard let style else { return false }
        return style.blockStyle != nil || style.borderStyle != nil || color(for: style) != nil
    }
    struct Swatch: Identifiable {
        let id: Int
        let name: String
        let color: Color
    }

    static let swatches: [Swatch] = [
        .init(id: 0, name: "White", color: Color(red: 0.96, green: 0.96, blue: 0.97)),
        .init(id: 1, name: "Gray", color: Color(red: 0.58, green: 0.59, blue: 0.63)),
        .init(id: 2, name: "Slate", color: Color(red: 0.31, green: 0.31, blue: 0.36)),
        .init(id: 3, name: "Purple", color: Color(red: 0.80, green: 0.25, blue: 0.95)),
        .init(id: 4, name: "Blue", color: Color(red: 0.27, green: 0.58, blue: 1.0)),
        .init(id: 5, name: "Cyan", color: Color(red: 0.05, green: 0.86, blue: 0.96)),
        .init(id: 6, name: "Mint", color: Color(red: 0.24, green: 0.93, blue: 0.78)),
        .init(id: 7, name: "Green", color: Color(red: 0.30, green: 0.90, blue: 0.55)),
        .init(id: 8, name: "Lemon", color: Color(red: 1.0, green: 0.93, blue: 0.45)),
        .init(id: 9, name: "Amber", color: Color(red: 0.98, green: 0.80, blue: 0.20)),
        .init(id: 10, name: "Coral", color: Color(red: 0.96, green: 0.33, blue: 0.40)),
        .init(id: 11, name: "Indigo", color: Color(red: 0.38, green: 0.40, blue: 0.95))
    ]

    static func color(for style: DocsPlacementStyle?) -> Color? {
        guard let style else { return nil }
        if let hex = style.customHex, let parsed = color(fromHex: hex) {
            return parsed
        }
        guard let index = style.tintIndex, swatches.indices.contains(index) else { return nil }
        return swatches[index].color
    }

    static func color(fromHex hex: String) -> Color? {
        let trimmed = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        guard trimmed.count == 6, let value = UInt64(trimmed, radix: 16) else { return nil }
        let r = Double((value >> 16) & 0xff) / 255.0
        let g = Double((value >> 8) & 0xff) / 255.0
        let b = Double(value & 0xff) / 255.0
        return Color(red: r, green: g, blue: b)
    }

    static func hexString(from color: Color) -> String? {
        let ui = UIColor(color)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return String(format: "#%02X%02X%02X",
                      Int(max(0, min(255, (r * 255).rounded()))),
                      Int(max(0, min(255, (g * 255).rounded()))),
                      Int(max(0, min(255, (b * 255).rounded()))))
    }

    static func backgroundColor(for style: DocsPlacementStyle?, palette: VeritasThemePalette) -> Color {
        guard let tint = color(for: style) else { return palette.cardBackground }
        switch style?.blockStyle ?? .tinted {
        case .card:
            return palette.cardBackground
        case .tinted:
            return tint.opacity(palette.isDark ? 0.16 : 0.12)
        case .outline:
            return palette.cardBackground
        }
    }

    static func borderColor(for style: DocsPlacementStyle?, palette: VeritasThemePalette) -> Color {
        let tint = color(for: style)
        switch style?.borderStyle ?? (style?.blockStyle == .outline ? .accent : .subtle) {
        case .none:
            return .clear
        case .subtle:
            return (tint ?? palette.cardBorder).opacity(tint == nil ? 1.0 : 0.35)
        case .accent:
            return (tint ?? palette.accentBlue).opacity(0.85)
        }
    }

    static func borderWidth(for style: DocsPlacementStyle?) -> CGFloat {
        switch style?.borderStyle ?? (style?.blockStyle == .outline ? .accent : .subtle) {
        case .none: return 0
        case .subtle: return 1
        case .accent: return 1.75
        }
    }

    /// Subtle Kanban lane tint matching V25 (red/yellow/green/etc.) from option docsColor.
    static func laneTint(for choice: CollectionChoice?, fallbackIndex: Int) -> Color {
        guard let choice else { return Color.secondary }
        let idx = max(0, choice.docsColor ?? fallbackIndex) % DocsChip.colors.count
        return DocsChip.colors[idx]
    }
}

/// Shared Collection edit helper for modern Docs inline surfaces.
enum DocsCollectionEditRunner {
    @MainActor
    static func commit(
        _ edit: CollectionEdit,
        collectionID: UUID,
        expectedRevision: UUID,
        store: VeritasLibraryStore,
        currentHistory: CollectionEditingSession?,
        verifyNewRelations: Bool = false
    ) async throws -> (item: VeritasCollection, history: CollectionEditingSession) {
        let session: CollectionEditingSession
        if let existing = currentHistory, existing.item.id == collectionID, existing.item.revision == expectedRevision {
            session = existing
        } else {
            let latest = try await store.collections.load(id: collectionID)
            guard latest.deletedAt == nil, latest.revision == expectedRevision else {
                throw CollectionStoreError.staleRevision(collectionID)
            }
            session = CollectionEditingSession(latest, limit: veritasUndoHistoryLimit, budget: veritasUndoMemoryBudgetBytes)
        }
        let updated = try await session.committing(edit, to: store.collections, verifyNewRelations: verifyNewRelations)
        return (updated.item, updated)
    }
}

extension DocsRecordOrigin {
    var entry: DocsPageEntryRoute {
        .recordPage(parentID: nil, destinationID: recordID, sourceBlockID: nil,
                    collectionLinkID: placementID, viewID: viewID, routePath: [])
    }

    // Snapshot the visible navigation order at open. A repeated membership is one page.
    func visibleGroups(in projection: DocsCollectionInlineProjection)
        -> [(key: String, rows: [CollectionViewResult.Row])] {
        guard viewID == projection.view.id else { return [] }
        let board = projection.view.layout == .kanban
        let groups = board ? projection.visibleGroups : projection.result.groups
        return groups.compactMap { group in
            if !board && projection.groupedField != nil && collapsedGroups.contains(group.id) { return nil }
            let key: String
            if board {
                if case .singleChoice(let id) = group.id { key = id.uuidString }
                else { key = "unassigned" }
            } else { key = String(describing: group.id) }
            let rows = projection.view.layout == .gallery
                ? projection.matchingRows(in: group, query: searchQuery)
                : rowOrder.rows(in: group, projection: projection, query: searchQuery)
            return (key, rows)
        }
    }

    func navigationSnapshot(in projection: DocsCollectionInlineProjection) -> CollectionTablePresentation {
        var seen = Set<UUID>()
        let rows = visibleGroups(in: projection).flatMap { $0.rows }.filter { seen.insert($0.id).inserted }
        return CollectionTablePresentation(key: projection.key, result: projection.result,
                                           filteredOut: !seen.contains(recordID), pageOrder: rows)
    }

    /// After saving, the record may have changed groups, sort rank or search membership.
    func destination(for id: UUID, in projection: DocsCollectionInlineProjection) -> Self? {
        let visible = visibleGroups(in: projection)
        let prior = visible.first { entry in
            entry.key == groupOccurrence && entry.rows.contains { $0.id == id }
        }
        guard let group = prior ?? visible.first(where: { $0.rows.contains { $0.id == id } }),
              let index = group.rows.firstIndex(where: { $0.id == id }) else { return nil }
        return Self(placementID: placementID, viewID: viewID, recordID: id,
                    groupOccurrence: group.key, rowIndex: index, horizontalOffset: horizontalOffset,
                    searchQuery: searchQuery, isSearching: isSearching, collapsedGroups: collapsedGroups,
                    isSecondaryPane: isSecondaryPane, rowOrder: rowOrder)
    }

    var rowKey: String? {
        guard let groupOccurrence, (rowIndex ?? 0) >= 0 else { return nil }
        // Never redirect to another record occupying the old numeric index after a sort.
        return groupOccurrence + "-" + recordID.uuidString
    }
}

/// Shared only by the invoking SwiftUI placement and its scroll views. A remount
/// may receive the same object, but never reapplies an acknowledged operation.
final class DocsRecordReturn: Equatable {
    enum Part: Hashable { case state, lane, row, horizontal }
    let id = UUID()
    let origin: DocsRecordOrigin
    private var delivered = Set<Part>()

    let selectionOnly: Bool
    let message: String?
    init(origin: DocsRecordOrigin, selectionOnly: Bool = false, message: String? = nil) {
        self.message = message
        self.origin = origin
        self.selectionOnly = selectionOnly
    }
    static func == (lhs: DocsRecordReturn, rhs: DocsRecordReturn) -> Bool { lhs === rhs }
    func ownsRowScroll(for id: UUID) -> Bool {
        message == nil && !selectionOnly && origin.recordID == id && origin.rowKey != nil
    }
    func claim(_ part: Part) -> Bool { delivered.insert(part).inserted }
}

struct DocsCollectionContentHeight: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

extension View {
    func measuredCollectionBody(extra: CGFloat = 0) -> some View {
        background(GeometryReader { geometry in
            Color.clear.preference(key: DocsCollectionContentHeight.self, value: geometry.size.height + extra)
        })
    }
    func returningRecord(_ request: DocsRecordReturn?, key: String?, part: DocsRecordReturn.Part = .row) -> some View {
        ScrollViewReader { reader in
            self.onChange(of: request?.id, initial: true) { _, _ in
                if let key, request?.claim(part) == true { reader.scrollTo(key, anchor: .center) }
            }
        }
    }
}

/// Attached to the horizontal content, outside the rows' vertical scroll view.
struct DocsCollectionOffsetRestore: UIViewRepresentable {
    let request: DocsRecordReturn?
    final class Marker: UIView {
        var pending: DocsRecordReturn?
        var applied: UUID?
        override func didMoveToWindow() { super.didMoveToWindow(); restore() }
        override func layoutSubviews() { super.layoutSubviews(); restore() }
        func restore() {
            guard window != nil, let request = pending, request.id != applied else { return }
            var ancestor = superview
            while let view = ancestor {
                if let scroll = view as? UIScrollView {
                    guard scroll.bounds.width > 0, scroll.contentSize.width > 0 else { return }
                    let end = max(0, scroll.contentSize.width - scroll.bounds.width)
                    guard request.claim(.horizontal) else { return }
                    applied = request.id
                    scroll.contentOffset.x = min(end, max(0, request.origin.horizontalOffset))
                    return
                }
                ancestor = view.superview
            }
        }
    }
    func makeUIView(context: Context) -> Marker { Marker() }
    func updateUIView(_ marker: Marker, context: Context) {
        marker.pending = request
        marker.setNeedsLayout()
    }
}

/// Repeated memberships move independently. The mounted view persists the proposed
/// order through its revision-checked edit runner. Detached previews can use local state.
/// Keep record indices tied to the current projection. Never cache row indices.
struct DocsRowOrder: Equatable, Sendable {
    struct Scope: Hashable, Sendable {
        let collection: UUID
        let view: UUID
        let field: UUID?
        let group: CollectionValue?

        init(_ projection: DocsCollectionInlineProjection, group: CollectionValue?) {
            collection = projection.item.id
            view = projection.view.id
            field = projection.view.configuration.grouping?.fieldID
            self.group = group
        }
    }

    private var orders: [Scope: [UUID]] = [:]

    func rows(in group: CollectionViewResult.Group, projection: DocsCollectionInlineProjection,
              query: String) -> [CollectionViewResult.Row] {
        let visible = projection.matchingRows(in: group, query: query)
        let scope = Scope(projection, group: group.id)
        guard projection.view.configuration.sorts.isEmpty, let order = orders[scope] else { return visible }
        var pending = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, $0) })
        let ranked = order.compactMap { pending.removeValue(forKey: $0) }
        return ranked + visible.filter { pending[$0.id] != nil }
    }

    @discardableResult
    mutating func move(_ id: UUID, onto target: UUID, in group: CollectionViewResult.Group,
                       projection: DocsCollectionInlineProjection, query: String,
                       save: ((CollectionSavedView) -> Void)? = nil) -> Bool {
        guard projection.view.configuration.sorts.isEmpty, id != target,
              !projection.item.manualRowOrderLocked else { return false }
        var visible = rows(in: group, projection: projection, query: query).map(\.id)
        guard let from = visible.firstIndex(of: id), let to = visible.firstIndex(of: target) else { return false }
        visible.remove(at: from)
        visible.insert(id, at: to)
        if let save {
            var next = projection.view
            guard next.configuration.positionRows(visible, in: projection.item, group: group.id) else { return false }
            save(next)
            return true
        }
        let scope = Scope(projection, group: group.id)
        let original = orders[scope] ?? []
        let known = Set(original)
        let slots = original + group.rows.map(\.id).filter { !known.contains($0) }
        let matched = Set(visible)
        var replacements = visible.makeIterator()
        orders[scope] = slots.map { matched.contains($0) ? (replacements.next() ?? $0) : $0 }
        return true
    }

    mutating func reset(_ projection: DocsCollectionInlineProjection, group: CollectionValue?,
                        save: ((CollectionSavedView) -> Void)? = nil) {
        guard !projection.item.manualRowOrderLocked else { return }
        if let save {
            var next = projection.view
            if next.configuration.positionRows(nil, in: projection.item, group: group) { save(next) }
            return
        }
        orders[Scope(projection, group: group)] = nil
    }
}
