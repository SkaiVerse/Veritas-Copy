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
        let configuration: CollectionViewConfiguration

        init(_ item: VeritasCollection, _ view: CollectionSavedView) {
            collectionID = item.id
            revision = item.revision
            viewID = view.id
            configuration = view.configuration
        }
    }

    let key: Key
    let result: CollectionViewResult
    let filteredOut: Bool

    /// Nonisolated async work inherits cancellation from the view's keyed task.
    static func make(_ item: VeritasCollection, view: CollectionSavedView,
                     savedRecord: UUID?) async throws -> Self {
        let result = try CollectionViewEvaluator.evaluate(item, configuration: view.configuration)
        let filteredOut = savedRecord.map { id in
            !result.groups.contains { $0.rows.contains { $0.id == id } }
        } ?? false
        try Task.checkCancellation()
        return Self(key: Key(item, view), result: result, filteredOut: filteredOut)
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
        case .duplicate: view = CollectionSavedView(name: current.name + " Copy", configuration: current.configuration)
        case .rename, .options: view = current
        }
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
