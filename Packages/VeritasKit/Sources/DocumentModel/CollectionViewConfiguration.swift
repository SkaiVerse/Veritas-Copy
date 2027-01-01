import Foundation

public enum CollectionFilterMode: String, Codable, Sendable {
    case all, any
}

public struct CollectionFilter: Hashable, Codable, Sendable {
    public enum Operation: String, Codable, Sendable {
        case isBlank, isPresent
        case equals, differs, contains, excludes, startsWith, endsWith
        case less, lessOrEqual, greater, greaterOrEqual, between
        case anyOf, noneOf, allOf

        public static func available(for kind: CollectionField.Kind) -> [Self] {
            let blank: [Self] = [.isBlank, .isPresent]
            switch kind {
            case .text, .url: return [.equals, .differs, .contains, .excludes, .startsWith, .endsWith] + blank
            case .number, .date:
                return [.equals, .differs, .less, .lessOrEqual, .greater, .greaterOrEqual, .between] + blank
            case .checkbox: return [.equals] + blank
            case .singleChoice: return [.equals, .differs, .anyOf, .noneOf] + blank
            case .multipleChoice: return [.anyOf, .allOf, .noneOf] + blank
            case .relation: return blank
            }
        }
    }

    public var fieldID: UUID
    public var operation: Operation
    /// Text (also for URL fragments), number, date, checkbox, single ID or list of IDs.
    public var operand: CollectionValue?
    public var upper: CollectionValue?

    public init(_ fieldID: UUID, _ operation: Operation, _ operand: CollectionValue? = nil,
                through upper: CollectionValue? = nil) {
        self.fieldID = fieldID
        self.operation = operation
        self.operand = operand
        self.upper = upper
    }

    var choiceIDs: [UUID] {
        switch operand {
        case .singleChoice(let id): return [id]
        case .multipleChoice(let ids): return ids
        default: return []
        }
    }

    func validate(for field: CollectionField) throws {
        guard Operation.available(for: field.kind).contains(operation),
              operation == .between || upper == nil else { throw CollectionViewError.invalidFilter }
        if operation == .isBlank || operation == .isPresent {
            guard operand == nil else { throw CollectionViewError.invalidFilter }
            return
        }
        let kind: CollectionField.Kind
        switch operation {
        case .anyOf, .noneOf, .allOf:
            guard !choiceIDs.isEmpty else { throw CollectionViewError.invalidFilter }
            kind = .multipleChoice
        default:
            kind = field.kind == .url ? .text : field.kind
        }
        guard let operand, operand.matches(kind, choices: Set(field.choices.map(\.id))) else {
            throw CollectionViewError.invalidFilter
        }
        if operation == .between {
            guard let upper, upper.matches(kind, choices: []),
                  CollectionViewEvaluator.compare(operand, upper) != .orderedDescending else {
                throw CollectionViewError.invalidRange
            }
        }
    }
}

public struct CollectionSort: Hashable, Codable, Sendable {
    public var fieldID: UUID
    public var ascending: Bool

    public init(_ fieldID: UUID, ascending: Bool = true) {
        self.fieldID = fieldID
        self.ascending = ascending
    }
}

public struct CollectionFieldPresentation: Hashable, Codable, Sendable {
    public var order: [UUID] = []
    public var hidden: Set<UUID> = []

    public init() {}

    /// Fields added since the view was configured follow its explicit order.
    public func ordered(_ fields: [CollectionField]) -> [CollectionField] {
        if order.isEmpty { return fields }
        var remaining = Dictionary(uniqueKeysWithValues: fields.map { ($0.id, $0) })
        let first = order.compactMap { remaining.removeValue(forKey: $0) }
        return first + fields.filter { remaining[$0.id] != nil }
    }
}

public enum CollectionViewError: LocalizedError {
    case invalidFilter, invalidRange, invalidFields, lastView, duplicateName, choiceInUse, manualOrderLocked

    public var errorDescription: String? {
        switch self {
        case .invalidFilter: return "Check the filter condition and choose a valid value."
        case .invalidRange: return "Enter a valid range with the smaller or earlier value first."
        case .invalidFields: return "Check the view’s fields and sort priorities. Keep at least one field visible."
        case .lastView: return "Keep at least one Table view."
        case .duplicateName: return "Choose a distinct view name."
        case .choiceInUse: return "Remove this choice from saved view filters before deleting it."
        case .manualOrderLocked:
            return "Manual row order is shared across this Collection’s views. Remove sorting and filters from every view to move rows."
        }
    }
}

public struct CollectionViewConfiguration: Hashable, Codable, Sendable {
    public enum DocsCardSize: String, CaseIterable, Codable, Sendable {
        case small, medium, large
    }
    public enum DocsPreviewMode: String, CaseIterable, Codable, Sendable {
        case none, document, immersive
    }
    public enum DocsColumnWidth: String, CaseIterable, Codable, Sendable {
        case narrow, regular, wide
    }
    public enum DocsGroupOrder: String, CaseIterable, Codable, Sendable {
        case firstToLast, lastToFirst, manual
    }

    public var mode: CollectionFilterMode = .all
    public var filters: [CollectionFilter] = []
    public var sorts: [CollectionSort] = []
    /// A single grouping criterion uses the same field and direction as a sort.
    public var grouping: CollectionSort?
    public var presentation = CollectionFieldPresentation()
    private var calculations: [CollectionSummary]?
    public var summaries: [CollectionSummary] {
        get { calculations ?? [] }
        set { calculations = newValue.isEmpty ? nil : newValue }
    }
    /// Optional Docs-only view presentation (schema 5 when any value is non-nil).
    public var docsCardSize: DocsCardSize?
    public var docsPreviewMode: DocsPreviewMode?
    public var docsLimitFieldSpace: Bool?
    public var docsColumnWidth: DocsColumnWidth?
    public var docsShowColumnColors: Bool?
    public var docsGroupOrder: DocsGroupOrder?
    public var docsManualLaneOrder: [UUID]?
    public var docsHiddenLanes: Set<UUID>?
    public var docsHideUnassignedLane: Bool?

    // Schema 7. Omit empty settings so an untouched or fully reset view stays readable.
    public private(set) var docsFieldWidths: [UUID: Double]?

    public mutating func setDocsWidth(_ width: Double?, field: UUID) throws {
        if let width {
            guard width.isFinite, (80...720).contains(width) else { throw CollectionViewError.invalidFields }
            var next = docsFieldWidths ?? [:]
            next[field] = width
            docsFieldWidths = next
        } else {
            docsFieldWidths?[field] = nil
            if docsFieldWidths?.isEmpty == true { docsFieldWidths = nil }
        }
    }

    // Keep content out of the position metadata. Values such as text and dates can
    // change. Their groups occupy disjoint slots in one order for the grouping field.
    // A multiple-choice record can occur in several lanes, each with its own order.
    struct RowScope: Hashable, Codable, Sendable {
        let field: UUID?
        let lane: UUID?
    }
    struct RowPositionChange: Equatable {
        let scope: RowScope
        let order: [UUID]?
    }
    private var manualPositions: [RowScope: [UUID]]?
    var hasSavedLayout: Bool { docsFieldWidths != nil || manualPositions != nil }
    var hasRowPositions: Bool { manualPositions != nil }

    private func scope(_ group: CollectionValue?) -> RowScope {
        if case .singleChoice(let id) = group {
            return RowScope(field: grouping?.fieldID, lane: id)
        }
        return RowScope(field: grouping?.fieldID, lane: nil)
    }

    func rowOrder(for group: CollectionValue?) -> [UUID]? {
        guard sorts.isEmpty else { return nil }
        return manualPositions?[scope(group)]
    }

    /// Reorder only the visible occurrence IDs. Hidden records keep their slots
    /// even when a saved filter and a temporary search are applied together.
    /// Passing nil restores the source order for this group.
    @discardableResult
    public mutating func positionRows(_ proposed: [UUID]?, in item: VeritasCollection,
                                      group: CollectionValue?) -> Bool {
        guard sorts.isEmpty else { return false }
        let key = scope(group)
        let field = item.fields.first { $0.id == key.field }
        if key.field != nil && field == nil { return false }
        if key.field == nil && group != nil { return false }
        let isLane = field?.kind == .singleChoice || field?.kind == .multipleChoice
        var natural = [UUID]()
        var members = [UUID]()
        for record in item.records {
            let value = key.field.flatMap { record.values[$0] }
            let belongs: Bool
            if case .multipleChoice(let ids) = value {
                belongs = key.lane.map { ids.contains($0) } ?? (group == nil && ids.isEmpty)
            } else {
                belongs = value == group
            }
            if belongs { members.append(record.id) }
            if belongs || !isLane { natural.append(record.id) }
        }
        let desired = proposed ?? members
        let changed = Set(desired)
        guard !desired.isEmpty, desired.count == changed.count, Set(members).isSuperset(of: changed) else { return false }
        let existing = manualPositions?[key] ?? []
        let known = Set(existing)
        let current = Set(natural)
        let slots = existing.filter(current.contains) + natural.filter { !known.contains($0) }
        var replacements = desired.makeIterator()
        let positioned = slots.map { changed.contains($0) ? replacements.next() ?? $0 : $0 }
        guard positioned != slots else { return false }
        var positions = manualPositions ?? [:]
        positions[key] = positioned == natural ? nil : positioned
        manualPositions = positions.isEmpty ? nil : positions
        return true
    }

    func validateRows(_ ids: Set<UUID>) throws {
        guard let positions = manualPositions else { return }
        for order in positions.values where !ids.isSuperset(of: order) {
            throw CollectionViewError.invalidFields
        }
    }

    /// Shared manual order is stored in each connected saved view's existing
    /// layout. Only scopes whose order changed in an explicit `.changeView`
    /// edit are mirrored to views sharing the same grouping field/lane.
    func rowPositionChanges(from previous: Self) -> [RowPositionChange] {
        let old = previous.manualPositions ?? [:]
        let new = manualPositions ?? [:]
        var keys = Set(old.keys)
        keys.formUnion(new.keys)
        return keys.compactMap { key -> RowPositionChange? in
            guard old[key] != new[key] else { return nil }
            return RowPositionChange(scope: key, order: new[key])
        }.sorted {
            let left = ($0.scope.field?.uuidString ?? "", $0.scope.lane?.uuidString ?? "")
            let right = ($1.scope.field?.uuidString ?? "", $1.scope.lane?.uuidString ?? "")
            return left < right
        }
    }

    func sharesRowScope(_ scope: RowScope) -> Bool {
        grouping?.fieldID == scope.field
    }

    @discardableResult
    mutating func applySharedRowOrder(_ order: [UUID]?, scope: RowScope) -> Bool {
        var positions = manualPositions ?? [:]
        if let order, order.count > 1 {
            positions[scope] = order
        } else {
            positions.removeValue(forKey: scope)
        }
        let next = positions.isEmpty ? nil : positions
        guard next != manualPositions else { return false }
        manualPositions = next
        return true
    }

    /// A newly added view starts with the Collection's existing shared order
    /// for its grouping field; unrelated grouping/lane scopes stay separate.
    mutating func adoptSharedRowOrders(from source: Self) {
        guard let sourcePositions = source.manualPositions else { return }
        let field = grouping?.fieldID
        var positions = manualPositions ?? [:]
        for (scope, order) in sourcePositions where scope.field == field && positions[scope] == nil {
            positions[scope] = order
        }
        manualPositions = positions.isEmpty ? nil : positions
    }

    mutating func removePositionedRecord(_ id: UUID) {
        guard let positions = manualPositions else { return }
        let kept = positions.compactMapValues { order -> [UUID]? in
            let next = order.filter { $0 != id }
            return next.count > 1 ? next : nil
        }
        manualPositions = kept.isEmpty ? nil : kept
    }

    mutating func prunePositions(field: UUID, removing choices: Set<UUID>) {
        guard let positions = manualPositions else { return }
        let kept = positions.filter { key, _ in
            key.field != field || !(key.lane.map { choices.contains($0) } ?? false)
        }
        manualPositions = kept.isEmpty ? nil : kept
    }

    public var hasDocsMetadata: Bool {
        docsCardSize != nil || docsPreviewMode != nil || docsLimitFieldSpace != nil ||
        docsColumnWidth != nil || docsShowColumnColors != nil || docsGroupOrder != nil ||
        docsManualLaneOrder != nil || docsHiddenLanes != nil || docsHideUnassignedLane != nil
    }

    public mutating func clearDocsLaneMetadata() {
        docsGroupOrder = nil
        docsManualLaneOrder = nil
        docsHiddenLanes = nil
        docsHideUnassignedLane = nil
    }

    public mutating func pruneDocsChoices(keeping validChoices: Set<UUID>) {
        if let manual = docsManualLaneOrder {
            let filtered = manual.filter(validChoices.contains)
            docsManualLaneOrder = filtered.isEmpty ? nil : filtered
        }
        if let hidden = docsHiddenLanes {
            let filtered = hidden.intersection(validChoices)
            docsHiddenLanes = filtered.isEmpty ? nil : filtered
        }
    }

    public init() {}

    public func validate(fields: [CollectionField]) throws {
        var byID = [UUID: CollectionField]()
        for field in fields {
            guard byID.updateValue(field, forKey: field.id) == nil else { throw CollectionViewError.invalidFields }
        }
        let ids = Set(byID.keys)
        if let positions = manualPositions {
            guard !positions.isEmpty else { throw CollectionViewError.invalidFields }
            var choices = [UUID: Set<UUID>]()
            for (key, order) in positions {
                guard order.count > 1, Set(order).count == order.count else { throw CollectionViewError.invalidFields }
                if let field = key.field {
                    guard let definition = byID[field], definition.kind != .relation else {
                        throw CollectionViewError.invalidFields
                    }
                    if let lane = key.lane {
                        if choices[field] == nil { choices[field] = Set(definition.choices.map(\.id)) }
                        guard choices[field]?.contains(lane) == true else { throw CollectionViewError.invalidFields }
                    }
                } else if key.lane != nil { throw CollectionViewError.invalidFields }
            }
        }
        if let widths = docsFieldWidths {
            guard !widths.isEmpty, ids.isSuperset(of: widths.keys),
                  widths.values.allSatisfy({ $0.isFinite && (80...720).contains($0) }) else {
                throw CollectionViewError.invalidFields
            }
        }
        guard Set(presentation.order).count == presentation.order.count,
              ids.isSuperset(of: presentation.order), ids.isSuperset(of: presentation.hidden),
              ids.isEmpty || ids != presentation.hidden,
              Set(sorts.map(\.fieldID)).count == sorts.count else { throw CollectionViewError.invalidFields }
        for rule in sorts + (grouping.map { [$0] } ?? []) {
            guard let field = byID[rule.fieldID], field.kind != .relation else {
                throw CollectionViewError.invalidFields
            }
        }
        var summarized = Set<UUID>()
        for rule in summaries {
            guard let field = byID[rule.fieldID], summarized.insert(field.id).inserted,
                  CollectionSummary.Operation.available(for: field.kind).contains(rule.operation) else {
                throw CollectionViewError.invalidFields
            }
        }
        for filter in filters {
            guard let field = byID[filter.fieldID] else { throw CollectionViewError.invalidFields }
            try filter.validate(for: field)
        }
        if let manual = docsManualLaneOrder {
            guard Set(manual).count == manual.count else { throw CollectionViewError.invalidFields }
        }
        if let groupID = grouping?.fieldID, let groupField = byID[groupID], groupField.supportsBoard {
            let choiceIDs = Set(groupField.choices.map(\.id))
            if let manual = docsManualLaneOrder, !choiceIDs.isSuperset(of: manual) {
                throw CollectionViewError.invalidFields
            }
            if let hidden = docsHiddenLanes, !choiceIDs.isSuperset(of: hidden) {
                throw CollectionViewError.invalidFields
            }
        } else if docsManualLaneOrder != nil || docsHiddenLanes != nil {
            // Earlier builds could persist hide-Unassigned after grouping changed.
            // Keep that legacy flag readable; it is inert outside a Kanban layout.
            throw CollectionViewError.invalidFields
        }
    }

    public func references(_ field: UUID) -> Bool {
        summaries.contains { $0.fieldID == field } || filters.contains { $0.fieldID == field } || sorts.contains { $0.fieldID == field } ||
            grouping?.fieldID == field || presentation.order.contains(field) || presentation.hidden.contains(field)
    }

    mutating func removeField(_ id: UUID, remaining: [CollectionField]) {
        if let positions = manualPositions {
            let kept = positions.filter { $0.key.field != id }
            manualPositions = kept.isEmpty ? nil : kept
        }
        docsFieldWidths?[id] = nil
        if docsFieldWidths?.isEmpty == true { docsFieldWidths = nil }
        summaries.removeAll { $0.fieldID == id }
        filters.removeAll { $0.fieldID == id }
        sorts.removeAll { $0.fieldID == id }
        if grouping?.fieldID == id {
            grouping = nil
            clearDocsLaneMetadata()
        }
        presentation.order.removeAll { $0 == id }
        presentation.hidden.remove(id)
        if let first = remaining.first, presentation.hidden.count == remaining.count {
            presentation.hidden.remove(first.id)
        }
    }

    func remapped(_ fresh: (UUID) -> UUID) -> Self {
        var result = self
        result.filters = filters.map { filter in
            var copy = filter
            copy.fieldID = fresh(filter.fieldID)
            switch filter.operand {
            case .singleChoice(let id): copy.operand = .singleChoice(fresh(id))
            case .multipleChoice(let ids): copy.operand = .multipleChoice(ids.map(fresh))
            default: break
            }
            return copy
        }
        func criterion(_ sort: CollectionSort) -> CollectionSort {
            CollectionSort(fresh(sort.fieldID), ascending: sort.ascending)
        }
        result.summaries = summaries.map { CollectionSummary(fresh($0.fieldID), $0.operation, scope: $0.scope) }
        result.sorts = sorts.map(criterion)
        result.grouping = grouping.map(criterion)
        if let widths = docsFieldWidths {
            result.docsFieldWidths = Dictionary(uniqueKeysWithValues: widths.map { (fresh($0.key), $0.value) })
        }
        if let positions = manualPositions {
            var mapped = [RowScope: [UUID]]()
            for (key, order) in positions {
                mapped[RowScope(field: key.field.map(fresh), lane: key.lane.map(fresh))] = order.map(fresh)
            }
            result.manualPositions = mapped
        }
        result.presentation.order = presentation.order.map(fresh)
        result.presentation.hidden = Set(presentation.hidden.map(fresh))
        result.docsManualLaneOrder = docsManualLaneOrder?.map(fresh)
        result.docsHiddenLanes = docsHiddenLanes.map { Set($0.map(fresh)) }
        return result
    }
}

public extension VeritasCollection {
    /// Shared manual row order spans connected saved views in this Collection.
    /// Sorting or a filter in any one view suspends manual reordering in every
    /// connected view until the last restriction is cleared.
    var manualRowOrderLocked: Bool {
        views.contains { !$0.configuration.sorts.isEmpty || !$0.configuration.filters.isEmpty }
    }
}

extension VeritasCollection {
    func manualRowOrderLocked(replacing view: CollectionSavedView, at index: Int) -> Bool {
        views.indices.contains { i in
            let candidate = i == index ? view : views[i]
            return !candidate.configuration.sorts.isEmpty || !candidate.configuration.filters.isEmpty
        }
    }
}
