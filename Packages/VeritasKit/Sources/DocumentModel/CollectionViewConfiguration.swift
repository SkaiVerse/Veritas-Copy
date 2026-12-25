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
    case invalidFilter, invalidRange, invalidFields, lastView, duplicateName, choiceInUse

    public var errorDescription: String? {
        switch self {
        case .invalidFilter: return "Check the filter condition and choose a valid value."
        case .invalidRange: return "Enter a valid range with the smaller or earlier value first."
        case .invalidFields: return "Check the view’s fields and sort priorities. Keep at least one field visible."
        case .lastView: return "Keep at least one Table view."
        case .duplicateName: return "Choose a distinct view name."
        case .choiceInUse: return "Remove this choice from saved view filters before deleting it."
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
            throw CollectionViewError.invalidFields
        }
    }

    public func references(_ field: UUID) -> Bool {
        summaries.contains { $0.fieldID == field } || filters.contains { $0.fieldID == field } || sorts.contains { $0.fieldID == field } ||
            grouping?.fieldID == field || presentation.order.contains(field) || presentation.hidden.contains(field)
    }

    mutating func removeField(_ id: UUID, remaining: [CollectionField]) {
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
        result.presentation.order = presentation.order.map(fresh)
        result.presentation.hidden = Set(presentation.hidden.map(fresh))
        result.docsManualLaneOrder = docsManualLaneOrder?.map(fresh)
        result.docsHiddenLanes = docsHiddenLanes.map { Set($0.map(fresh)) }
        return result
    }
}
