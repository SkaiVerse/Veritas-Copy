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
    let action: Action
    var view: CollectionSavedView

    init(_ action: Action, current: CollectionSavedView, item: VeritasCollection) {
        self.action = action
        revision = item.revision
        switch action {
        case .create: view = CollectionSavedView(name: "")
        case .duplicate: view = CollectionSavedView(name: current.name + " Copy", layout: current.layout, configuration: current.configuration)
        case .rename, .options: view = current
        }
    }

    mutating func setLayout(_ layout: CollectionSavedView.Layout, fields: [CollectionField]) {
        if layout == .kanban {
            let eligible = fields.filter(\.supportsBoard)
            guard let first = eligible.first else { return }
            if !eligible.contains(where: { $0.id == view.configuration.grouping?.fieldID }) {
                view.configuration.grouping = CollectionSort(first.id)
            }
        }
        view.layout = layout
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
            recordIDs = result.groups.prefix(3).map { $0.rows.first?.id }
            columns = result.groups.prefix(3).map { group in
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
            for group in result.groups.prefix(3) {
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
        var sample = Sample(name: short(item.name), viewName: short(view.name), layout: view.layout, count: result.count,
                      headings: fields.map { short($0.name) }, rows: rows, columns: columns)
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
