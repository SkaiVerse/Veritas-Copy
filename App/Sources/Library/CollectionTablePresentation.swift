import Foundation
import DocumentModel

/// Keep browser state outside the shared Collection and its undo history.
struct CollectionTableSelection {
    private(set) var selectedID: UUID?
    private(set) var missing = false

    mutating func select(_ requested: UUID?, in item: VeritasCollection) {
        let match = item.views.first { $0.id == requested }
        missing = requested != nil && match == nil
        selectedID = match?.id ?? item.views.first?.id
    }
}

struct CollectionTablePresentation: Sendable {
    struct Key: Equatable, Sendable {
        let collectionID: UUID
        let revision: UUID
        let viewID: UUID
        let layout: CollectionSavedView.Layout
        let configuration: CollectionViewConfiguration

        init(_ item: VeritasCollection, _ view: CollectionSavedView) {
            collectionID = item.id
            revision = item.revision
            viewID = view.id
            layout = view.layout
            configuration = view.configuration
        }
    }

    let key: Key
    let result: CollectionViewResult
    let filteredOut: Bool
    let pageOrder: [CollectionViewResult.Row]

    /// Nonisolated async work inherits cancellation from the view's keyed task.
    static func make(_ item: VeritasCollection, view: CollectionSavedView,
                     savedRecord: UUID?) async throws -> Self {
        let result = try CollectionViewEvaluator.evaluate(item, view: view)
        // Use the first visible membership for navigation through repeated cards.
        var seen = Set<UUID>()
        var order = [CollectionViewResult.Row]()
        if result.groups.count == 1 {
            order = result.groups[0].rows
        } else {
            order.reserveCapacity(result.count)
            for group in result.groups {
                try Task.checkCancellation()
                for row in group.rows where seen.insert(row.id).inserted { order.append(row) }
            }
        }
        let filteredOut = savedRecord.map { id in !order.contains { $0.id == id } } ?? false
        try Task.checkCancellation()
        return Self(key: Key(item, view), result: result, filteredOut: filteredOut, pageOrder: order)
    }
}

/// Keep navigation tied to the revision that supplied the row indices. Saving
/// through the editor also checks this revision against the current session.
struct CollectionRecordPage: Identifiable {
    let item: VeritasCollection
    let initial: CollectionRecord
    let order: [CollectionViewResult.Row]
    let initialPosition: Int
    var id: UUID { initial.id }
    var isNew: Bool { order.isEmpty }

    init?(item: VeritasCollection, searchID: UUID) {
        guard let row = item.searchRow(id: searchID) else { return nil }
        self.item = item
        initial = item.records[row.index]
        initialPosition = 0
        order = [row]
    }

    init(item: VeritasCollection, new record: CollectionRecord) {
        self.item = item
        initial = record
        order = []
        initialPosition = 0
    }

    init?(item: VeritasCollection, record: CollectionRecord, snapshot: CollectionTablePresentation) {
        guard snapshot.key.collectionID == item.id, snapshot.key.revision == item.revision,
              let position = snapshot.pageOrder.firstIndex(where: { $0.id == record.id }) else { return nil }
        let index = snapshot.pageOrder[position].index
        guard item.records.indices.contains(index), item.records[index] == record else { return nil }
        initialPosition = position
        self.item = item
        initial = record
        order = snapshot.pageOrder
    }

    func hasEdits(_ draft: CollectionRecord, at position: Int, numberText: [UUID: String]) -> Bool {
        !numberText.isEmpty || draft != (isNew ? initial : record(at: position))
    }

    func record(at position: Int) -> CollectionRecord? {
        guard order.indices.contains(position) else { return nil }
        let row = order[position]
        guard item.records.indices.contains(row.index), item.records[row.index].id == row.id else { return nil }
        return item.records[row.index]
    }
}

struct CollectionViewDraft: Identifiable {
    enum Action: String {
        case create = "New View", duplicate = "Duplicate View", rename = "Rename View", options = "View Options"
    }

    let id = UUID()
    let revision: UUID
    let sourceCollectionID: UUID
    let action: Action
    var view: CollectionSavedView

    init(_ action: Action, current: CollectionSavedView, item: VeritasCollection) {
        self.action = action
        sourceCollectionID = item.id
        revision = item.revision
        switch action {
        case .create: view = CollectionSavedView(name: "")
        case .duplicate: view = CollectionSavedView(name: current.name + " Copy", layout: current.layout, configuration: current.configuration, docsFavorite: nil)
        case .rename, .options: view = current
        }
    }

    mutating func setLayout(_ layout: CollectionSavedView.Layout, fields: [CollectionField]) {
        if layout == .kanban {
            let eligible = fields.filter(\.supportsBoard)
            guard let first = eligible.first else { return }
            if !eligible.contains(where: { $0.id == view.configuration.grouping?.fieldID }) {
                view.configuration.grouping = CollectionSort(first.id)
                view.configuration.clearDocsLaneMetadata()
            }
        }
        view.layout = layout
    }

    mutating func setGroupingField(_ id: UUID?, fields: [CollectionField]) {
        let previous = view.configuration.grouping?.fieldID
        view.configuration.grouping = id.map { CollectionSort($0) }
        if previous != id {
            view.configuration.clearDocsLaneMetadata()
        }
    }

    mutating func setGroupOrder(_ order: CollectionViewConfiguration.DocsGroupOrder, field: CollectionField) {
        view.configuration.docsGroupOrder = order
        if order == .lastToFirst {
            view.configuration.grouping?.ascending = false
        } else {
            view.configuration.grouping?.ascending = true
        }
        if order == .manual && (view.configuration.docsManualLaneOrder ?? []).isEmpty {
            view.configuration.docsManualLaneOrder = field.choices.map(\.id)
        }
    }

    mutating func moveLane(_ choiceID: UUID, by offset: Int, field: CollectionField) {
        let valid = field.choices.map(\.id)
        var order: [UUID]
        if let existing = view.configuration.docsManualLaneOrder, !existing.isEmpty {
            let existingSet = Set(existing)
            order = existing.filter(valid.contains) + valid.filter { !existingSet.contains($0) }
        } else {
            order = view.configuration.docsGroupOrder == .lastToFirst ? valid.reversed() : valid
        }
        guard let from = order.firstIndex(of: choiceID), order.indices.contains(from + offset) else { return }
        order.swapAt(from, from + offset)
        view.configuration.docsGroupOrder = .manual
        view.configuration.docsManualLaneOrder = order
    }

    mutating func setLaneHidden(_ choiceID: UUID, hidden: Bool) {
        var set = view.configuration.docsHiddenLanes ?? []
        if hidden { set.insert(choiceID) } else { set.remove(choiceID) }
        view.configuration.docsHiddenLanes = set.isEmpty ? nil : set
    }

    mutating func setUnassignedHidden(_ hidden: Bool) {
        view.configuration.docsHideUnassignedLane = hidden ? true : nil
    }

    func edit() -> CollectionEdit {
        switch action {
        case .create, .duplicate: return .addView(view)
        case .rename, .options: return .changeView(view)
        }
    }

    mutating func moveField(_ id: UUID, by offset: Int, fields: [CollectionField]) {
        var order = view.configuration.presentation.ordered(fields).map(\.id)
        guard let from = order.firstIndex(of: id), order.indices.contains(from + offset) else { return }
        order.swapAt(from, from + offset)
        view.configuration.presentation.order = order
    }

    mutating func moveSort(_ id: UUID, by offset: Int) {
        let sorts = view.configuration.sorts
        guard let from = sorts.firstIndex(where: { $0.fieldID == id }),
              sorts.indices.contains(from + offset) else { return }
        view.configuration.sorts.swapAt(from, from + offset)
    }
}

/// Temporary text input never enters a saved filter until validated.
struct CollectionFilterDraft: Identifiable {
    let id = UUID()
    let index: Int?
    var fieldID: UUID
    var operation: CollectionFilter.Operation
    var lower = ""
    var upper = ""
    var checked = true
    var choices = Set<UUID>()

    init(field: CollectionField, index: Int? = nil, rule: CollectionFilter? = nil) {
        self.index = index
        fieldID = field.id
        operation = rule?.operation ?? Self.initialOperation(for: field)
        switch rule?.operand {
        case .singleChoice(let id): choices = [id]
        case .multipleChoice(let ids): choices = Set(ids)
        case .checkbox(let value): checked = value
        default: lower = Self.input(rule?.operand)
        }
        upper = Self.input(rule?.upper)
    }

    private static func initialOperation(for field: CollectionField) -> CollectionFilter.Operation {
        switch field.kind {
        case .text, .url: return .contains
        case .relation: return .isPresent
        case .multipleChoice: return .anyOf
        default: return .equals
        }
    }

    private static func input(_ value: CollectionValue?) -> String {
        switch value {
        case .text(let text): return text
        case .number(let number): return String(number)
        case .date(let y, let m, let d): return String(format: "%04d-%02d-%02d", y, m, d)
        default: return ""
        }
    }

    func rule(for field: CollectionField) throws -> CollectionFilter {
        guard field.id == fieldID else { throw CollectionEditError.missing }
        var rule = CollectionFilter(fieldID, operation)
        func value(_ raw: String) throws -> CollectionValue {
            switch field.kind {
            case .text, .url:
                if raw.isEmpty && operation != .equals && operation != .differs {
                    throw CollectionViewError.invalidFilter
                }
                return .text(raw)
            case .number:
                guard let number = try CollectionValue.numberInput(raw) else { throw CollectionEditError.invalidNumber }
                return number
            case .date:
                let parts = raw.split(separator: "-", omittingEmptySubsequences: false)
                guard parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else {
                    throw CollectionViewError.invalidFilter
                }
                return .date(year: y, month: m, day: d)
            case .checkbox: return .checkbox(checked)
            case .singleChoice, .multipleChoice:
                if operation == .equals || operation == .differs {
                    guard choices.count == 1, let choice = choices.first else { throw CollectionViewError.invalidFilter }
                    return .singleChoice(choice)
                }
                let selected = field.choices.map(\.id).filter(choices.contains)
                guard selected.count == choices.count else { throw CollectionViewError.invalidFilter }
                return .multipleChoice(selected)
            case .relation: throw CollectionViewError.invalidFilter
            }
        }
        if operation != .isBlank && operation != .isPresent { rule.operand = try value(lower) }
        if operation == .between { rule.upper = try value(upper) }
        var configuration = CollectionViewConfiguration()
        configuration.filters = [rule]
        try configuration.validate(fields: [field])
        return rule
    }
}

extension CollectionField {
    func display(_ value: CollectionValue?) -> String? {
        switch value {
        case .none: return nil
        case .text(let text): return text.isEmpty ? "Empty text" : text
        case .url(let url): return url
        case .number(let number): return number.formatted(.number.precision(.significantDigits(1...15)))
        case .date(let year, let month, let day): return String(format: "%04d-%02d-%02d", year, month, day)
        case .checkbox(let checked): return checked ? "Checked" : "Unchecked"
        case .singleChoice(let id): return choices.first { $0.id == id }?.name
        case .multipleChoice(let ids):
            return choices.filter { ids.contains($0.id) }.map(\.name).joined(separator: ", ")
        case .relation(let links): return "\(links.count) related records"
        }
    }
}

/// Match the bounded preview's positions to stable identities from the same evaluation.
/// The full Collection is fetched only when a command needs it.
struct DocsCollectionTargets: Equatable, Sendable {
    struct ViewChoice: Identifiable, Equatable, Sendable {
        let id: UUID
        let name: String
        let layout: CollectionSavedView.Layout
    }
    let revision: UUID
    let views: [ViewChoice]
    let recordIDs: [UUID?]
    let columns: [UUID?]
    let fields: [UUID]
    let covers: [UUID: Data]
    let icons: [String?]

    func shown(in layout: CollectionSavedView.Layout, size: CollectionPlacement.Size) -> [UUID] {
        if size == .compact { return [] }
        let limit = layout == .table ? (size == .large ? 3 : 1) : recordIDs.count
        return recordIDs.prefix(limit).compactMap { $0 }
    }

    init(_ item: VeritasCollection, _ view: CollectionSavedView, _ result: CollectionViewResult) {
        revision = item.revision
        views = item.views.prefix(20).map {
            ViewChoice(id: $0.id, name: String($0.name.prefix(80)), layout: $0.layout)
        }
        fields = result.fields.prefix(3).map(\.id)
        icons = result.fields.prefix(3).map(\.docsIcon)
        if view.layout == .kanban {
            let columnsShown = result.visibleGroups(in: view).prefix(3)
            recordIDs = columnsShown.map { $0.rows.first?.id }
            columns = columnsShown.map { group in
                if case .singleChoice(let id) = group.id { return id }
                return nil
            }
        } else {
            var ids = [UUID?]()
            for group in result.groups {
                for row in group.rows.prefix(4 - ids.count) { ids.append(row.id) }
                if ids.count == 4 { break }
            }
            recordIDs = ids
            columns = []
        }
        var images = [UUID: Data]()
        if view.layout == .gallery {
            let visible = Set(recordIDs.compactMap { $0 })
            for row in item.records where visible.contains(row.id) { images[row.id] = row.docsCoverJPEG }
        }
        covers = images
    }
}

/// Pure-Foundation helpers for modern Docs inline Collections (8L.3).
/// Kept UIKit/SwiftUI-free so `Regression/table_tests.py` compiles directly.
struct DocsCollectionViewOption: Identifiable, Equatable, Sendable {
    let id: UUID
    let name: String
    let layout: CollectionSavedView.Layout
    let isFavorite: Bool
}

struct DocsCollectionInlineProjection: Sendable {
    enum State: Sendable {
        case available(DocsCollectionInlineProjection)
        case missingCollection, missingView, trashed, unreadable
    }

    let key: CollectionTablePresentation.Key
    let item: VeritasCollection
    let view: CollectionSavedView
    let result: CollectionViewResult
    let pageOrder: [CollectionViewResult.Row]
    let allViews: [DocsCollectionViewOption]
    let filteredOut: Bool

    var recordCount: Int { item.records.count }
    var matchingCount: Int { result.count }

    var groupedField: CollectionField? {
        guard let id = view.configuration.grouping?.fieldID else { return nil }
        return item.fields.first { $0.id == id }
    }

    var boardField: CollectionField? {
        guard view.layout == .kanban else { return nil }
        return try? view.boardField(in: item.fields)
    }

    var hiddenChoiceIDs: Set<UUID> {
        view.configuration.docsHiddenLanes ?? []
    }

    var hidesUnassignedLane: Bool {
        view.configuration.docsHideUnassignedLane == true
    }

    /// Groups displayed on Kanban after applying presentation-only hidden lanes.
    /// `result.count` and `result.summaries` ALWAYS remain authoritative over the full scope.
    var visibleGroups: [CollectionViewResult.Group] {
        result.visibleGroups(in: view)
    }

    /// Membership count across all displayed board lanes (may exceed `matchingCount` for multi-choice).
    var visibleMembershipCount: Int {
        visibleGroups.reduce(0) { $0 + $1.rows.count }
    }

    var hiddenLaneCount: Int {
        guard view.layout == .kanban else { return 0 }
        return result.groups.count - visibleGroups.count
    }

    /// Ordered choices for the Group By / Lane Visibility editor (V25 111s).
    func orderedBoardChoices() -> [CollectionChoice] {
        guard let field = boardField ?? groupedField, field.supportsBoard else { return [] }
        let choices = field.choices
        switch view.configuration.docsGroupOrder {
        case .firstToLast:
            return choices
        case .lastToFirst:
            return choices.reversed()
        case .manual:
            guard let manual = view.configuration.docsManualLaneOrder, !manual.isEmpty else { return choices }
            var remaining = Dictionary(uniqueKeysWithValues: choices.map { ($0.id, $0) })
            let ordered = manual.compactMap { remaining.removeValue(forKey: $0) }
            return ordered + choices.filter { remaining[$0.id] != nil }
        case nil:
            return view.configuration.grouping?.ascending == false ? choices.reversed() : choices
        }
    }

    /// The placement count follows live search and visible lanes, independent of summary scope.
    /// Multi-choice membership must not multiply records in the result count.
    func searchCount(_ query: String) -> Int {
        let empty = query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if empty && (view.layout != .kanban || hiddenLaneCount == 0) { return matchingCount }
        var ids = Set<UUID>()
        let groups = view.layout == .kanban ? visibleGroups : result.groups
        for group in groups {
            for row in matchingRows(in: group, query: query) { ids.insert(row.id) }
        }
        return ids.count
    }

    /// Non-empty search over visible fields only (never exposes hidden fields).
    func matchingRows(in group: CollectionViewResult.Group, query: String) -> [CollectionViewResult.Row] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return group.rows }
        return group.rows.filter { row in
            guard item.records.indices.contains(row.index) else { return false }
            let record = item.records[row.index]
            if result.fields.isEmpty {
                return record.relationTitle.localizedCaseInsensitiveContains(trimmed)
            }
            return result.fields.contains { field in
                field.display(record.values[field.id])?.localizedCaseInsensitiveContains(trimmed) == true
            }
        }
    }

    static func make(_ item: VeritasCollection, viewID: UUID, savedRecord: UUID? = nil) async throws -> Self {
        guard let view = item.views.first(where: { $0.id == viewID }) else {
            throw CollectionStoreError.missing(viewID)
        }
        let presentation = try await CollectionTablePresentation.make(item, view: view, savedRecord: savedRecord)
        let views = item.views.map {
            DocsCollectionViewOption(id: $0.id, name: $0.name, layout: $0.layout, isFavorite: $0.docsFavorite == true)
        }
        // Sort favorites first while preserving relative order? Keep stored order with star indicator so view switching never jumps unexpectedly.
        return Self(key: presentation.key, item: item, view: view, result: presentation.result,
                    pageOrder: presentation.pageOrder, allViews: views, filteredOut: presentation.filteredOut)
    }

    static func load(_ reference: CollectionReference, from store: CollectionStore) async throws -> State {
        do {
            try Task.checkCancellation()
            let item = try await store.load(id: reference.collectionID)
            try Task.checkCancellation()
            guard item.deletedAt == nil else { return .trashed }
            guard item.views.contains(where: { $0.id == reference.viewID }) else { return .missingView }
            let projection = try await make(item, viewID: reference.viewID)
            try Task.checkCancellation()
            return .available(projection)
        } catch is CancellationError {
            throw CancellationError()
        } catch CollectionStoreError.missing {
            return .missingCollection
        } catch {
            return .unreadable
        }
    }
}

extension CollectionSummary.Operation {
    /// Craft-aligned vocabulary (V27) while retaining authoritative model operations.
    var docsLabel: String {
        switch self {
        case .total: return "Count all"
        case .empty: return "Count empty"
        case .populated: return "Count not empty"
        case .unique: return "Count unique"
        case .emptyPercent: return "Percent empty"
        case .populatedPercent: return "Percent not empty"
        case .sum: return "Sum"
        case .mean: return "Average"
        case .median: return "Median"
        case .minimum: return "Min"
        case .maximum: return "Max"
        case .spread: return "Range"
        case .earliest: return "Earliest date"
        case .latest: return "Latest date"
        case .days: return "Date span (days)"
        case .months: return "Date span (months)"
        case .checked: return "Checked"
        case .unchecked: return "Unchecked"
        case .checkedPercent: return "Percent checked"
        case .uncheckedPercent: return "Percent unchecked"
        }
    }

    /// Subdued uppercase footer prefix matching V27 (`SUM 70`, `DATE MIN 2026-1...`).
    var docsShortCode: String {
        switch self {
        case .total: return "COUNT"
        case .empty: return "EMPTY"
        case .populated: return "VALUES"
        case .unique: return "UNIQUE"
        case .emptyPercent: return "EMPTY %"
        case .populatedPercent: return "FILLED %"
        case .sum: return "SUM"
        case .mean: return "AVG"
        case .median: return "MED"
        case .minimum: return "MIN"
        case .maximum: return "MAX"
        case .spread: return "RANGE"
        case .earliest: return "DATE MIN"
        case .latest: return "DATE MAX"
        case .days: return "DAYS"
        case .months: return "MONTHS"
        case .checked: return "CHECKED"
        case .unchecked: return "UNCHECKED"
        case .checkedPercent: return "CHECKED %"
        case .uncheckedPercent: return "UNCHECKED %"
        }
    }

    static func docsCountOperations(for kind: CollectionField.Kind) -> [Self] {
        let available = Set(Self.available(for: kind))
        return [.total, .empty, .populated, .unique].filter(available.contains)
    }

    static func docsPercentOperations(for kind: CollectionField.Kind) -> [Self] {
        let available = Set(Self.available(for: kind))
        return [.emptyPercent, .populatedPercent, .checkedPercent, .uncheckedPercent].filter(available.contains)
    }

    static func docsMoreOperations(for kind: CollectionField.Kind) -> [Self] {
        let available = Set(Self.available(for: kind))
        return [.sum, .mean, .median, .minimum, .maximum, .spread,
                .earliest, .latest, .days, .months,
                .checked, .unchecked].filter(available.contains)
    }
}

extension CollectionSummary.Result {
    func docsDisplay(field: CollectionField) -> String {
        switch self {
        case .number(let n): return field.display(.number(n)) ?? "—"
        case .day(let date): return field.display(date) ?? "—"
        case .count(let n): return n.formatted()
        case .fraction(let n): return n.formatted(.percent.precision(.fractionLength(0...2)))
        case .unavailable: return "—"
        }
    }
}

extension CollectionViewConfiguration.DocsCardSize {
    var label: String {
        switch self {
        case .small: return "Small"
        case .medium: return "Medium"
        case .large: return "Large"
        }
    }

    // Native endpoint labels still need a paired capture. Keep Veritas's
    // Small and Large geometry as the provisional calibration.
    func dimension(small: Double, large: Double, scale: Double = 2) -> Double {
        switch self {
        case .small: return small
        case .large: return large
        case .medium:
            let pixels = scale.isFinite && scale > 0 ? scale : 1
            return (((small + large) / 2) * pixels).rounded() / pixels
        }
    }

    var minCardWidth: Double { dimension(small: 156, large: 272) }
    var previewHeight: Double { dimension(small: 68, large: 132) }
}

extension CollectionViewConfiguration.DocsPreviewMode {
    var label: String {
        switch self {
        case .none: return "No Preview"
        case .document: return "Document"
        case .immersive: return "Immersive"
        }
    }
}

extension CollectionViewConfiguration.DocsColumnWidth {
    var label: String {
        switch self {
        case .narrow: return "Narrow"
        case .regular: return "Regular"
        case .wide: return "Wide"
        }
    }

    var points: Double {
        switch self {
        case .narrow: return 216
        case .regular: return 272
        case .wide: return 328
        }
    }
}

extension CollectionViewConfiguration.DocsGroupOrder {
    var label: String {
        switch self {
        case .firstToLast: return "First → Last"
        case .lastToFirst: return "Last → First"
        case .manual: return "Manual"
        }
    }
}

/// Compact snapshots are transient. Notes persist only the reference and anchor.
/// Repeated placements of one view share a preview even if the sizes differ.
enum CollectionPreview: Equatable, Sendable {
    struct Key: Hashable, Sendable {
        let collectionID: UUID
        let viewID: UUID
        init(_ link: CollectionReference) {
            collectionID = link.collectionID
            viewID = link.viewID
        }
    }

    struct Sample: Equatable, Sendable {
        let name: String
        let viewName: String
        let layout: CollectionSavedView.Layout
        let count: Int
        let headings: [String]
        let rows: [[String]]
        let columns: [String]
        var docs: DocsCollectionTargets? = nil
        var exportRevision: UUID? = nil
    }

    case available(Sample)
    case missingCollection, missingView, trashed, unreadable

    var title: String {
        switch self {
        case .available(let sample): return "\(sample.name) · \(sample.viewName)"
        case .missingCollection: return "Missing Collection"
        case .missingView: return "Saved view deleted"
        case .trashed: return "Collection in Trash"
        case .unreadable: return "Unreadable Collection"
        }
    }

    static func load(_ keys: Set<Key>, from store: CollectionStore, forExport: Bool = false, docs: Bool = false) async throws -> [Key: Self] {
        var previews = [Key: Self]()
        for (id, group) in Dictionary(grouping: keys, by: \.collectionID) {
            try Task.checkCancellation()
            let item: VeritasCollection
            do { item = try await store.load(id: id) }
            catch CollectionStoreError.missing {
                for key in group { previews[key] = .missingCollection }
                continue
            } catch {
                for key in group { previews[key] = .unreadable }
                continue
            }
            for key in group {
                try Task.checkCancellation()
                guard item.deletedAt == nil else { previews[key] = .trashed; continue }
                guard let view = item.views.first(where: { $0.id == key.viewID }) else {
                    previews[key] = .missingView
                    continue
                }
                do { previews[key] = .available(try sample(item, view: view, forExport: forExport, docs: docs)) }
                catch is CancellationError { throw CancellationError() }
                catch { previews[key] = .unreadable }
            }
        }
        return previews
    }

    static func sample(_ item: VeritasCollection, view: CollectionSavedView, forExport: Bool = false, docs: Bool = false) throws -> Sample {
        // The full editor displays summaries. Avoid statistical work for a small excerpt.
        var excerpt = view
        excerpt.configuration.summaries = []
        let result = try CollectionViewEvaluator.evaluate(item, view: excerpt)
        let groups = result.visibleGroups(in: view)
        var visibleCount = result.count
        if groups.count != result.groups.count {
            var ids = Set<UUID>()
            for group in groups {
                for row in group.rows {
                    try Task.checkCancellation()
                    ids.insert(row.id)
                }
            }
            visibleCount = ids.count
        }
        let fields = result.fields.prefix(3)
        let grouping = item.fields.first { $0.id == view.configuration.grouping?.fieldID }
        func short(_ text: String) -> String { String(text.prefix(80)) }
        func cells(_ row: CollectionViewResult.Row) -> [String] {
            let record = item.records[row.index]
            if fields.isEmpty { return forExport ? [] : [short(record.relationTitle)] }
            return fields.map { short($0.display(record.values[$0.id]) ?? "—") }
        }

        var rows = [[String]](), columns = [String]()
        if view.layout == .kanban {
            for group in groups.prefix(3) {
                let hideLabel = forExport && grouping.map { view.configuration.presentation.hidden.contains($0.id) } == true
                let name = hideLabel ? "Column" : short(grouping?.display(group.id) ?? "Unassigned")
                columns.append(name + " (\(group.rows.count))")
                rows.append(group.rows.first.map(cells) ?? [])
            }
        } else {
            for group in result.groups {
                for row in group.rows.prefix(4 - rows.count) { rows.append(cells(row)) }
                if rows.count == 4 { break }
            }
        }
        var sample = Sample(name: short(item.name), viewName: short(view.name), layout: view.layout, count: visibleCount,
                      headings: fields.map { short($0.name) }, rows: rows, columns: columns)
        if forExport { sample.exportRevision = item.revision }
        if docs && !forExport { sample.docs = DocsCollectionTargets(item, view, result) }
        return sample
    }
}

/// Each pane retains only visible views. A store write invalidates every view
/// of that target, including results currently being computed.
struct CollectionPreviewCache {
    typealias Key = CollectionPreview.Key
    private(set) var values = [Key: CollectionPreview]()
    private(set) var generation = 0

    mutating func invalidate(_ id: UUID) {
        generation &+= 1
        values = values.filter { $0.key.collectionID != id }
    }

    mutating func prepare(_ keys: Set<Key>) -> Set<Key> {
        values = values.filter { keys.contains($0.key) }
        return keys.subtracting(values.keys)
    }

    mutating func publish(_ loaded: [Key: CollectionPreview], generation: Int) {
        guard self.generation == generation else { return }
        values.merge(loaded) { _, new in new }
    }
}
