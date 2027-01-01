import Foundation

public enum CollectionEdit: Sendable {
    case rename(String)
    case addField(CollectionField)
    case changeField(CollectionField)
    case deleteField(UUID)
    case addRecord(CollectionRecord)
    /// A Docs page can edit its properties while the row is still a draft.
    case docsPage(CollectionRecord, isNew: Bool, fields: [CollectionField])
    case changeRecord(CollectionRecord)
    case deleteRecord(UUID)
    case moveCard(CollectionCardSource, to: UUID?, confirmClear: Bool)
    case addView(CollectionSavedView)
    case changeView(CollectionSavedView)
    case deleteView(UUID)
    case undo, redo
}

public enum CollectionEditError: LocalizedError {
    case missing
    case emptyName
    case invalidOptions
    case changedType
    case optionInUse
    case invalidNumber
    case historyLimit

    public var errorDescription: String? {
        switch self {
        case .missing: return "That item is no longer available. Reopen this Collection."
        case .emptyName: return "Enter a name."
        case .invalidOptions: return "Provide at least one choice. Give each choice a distinct, nonempty name."
        case .changedType: return "Create a new field to use a different type."
        case .optionInUse: return "This choice is used by a record. Clear the selection there before removing it."
        case .invalidNumber: return "Enter a finite number without grouping separators."
        case .historyLimit: return "This edit exceeds the undo memory limit. No changes were saved."
        }
    }
}

public extension CollectionValue {
    static func numberInput(_ input: String, locale: Locale = .current) throws -> CollectionValue? {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let normalized = raw.replacingOccurrences(of: locale.decimalSeparator ?? ".", with: ".")
        guard normalized.range(of: #"^[+-]?(?:[0-9]+\.?[0-9]*|\.[0-9]+)(?:[eE][+-]?[0-9]+)?$"#,
                               options: .regularExpression) != nil,
              let value = Double(normalized), value.isFinite else { throw CollectionEditError.invalidNumber }
        return .number(value)
    }
}

/// A library editor owns its history. Neither a note's undo stack nor another editor
/// can write these snapshots back. Only a successful revision-checked commit advances it.
public struct CollectionEditingSession: Sendable {
    public private(set) var item: VeritasCollection
    private var past = [Data]()
    private var future = [Data]()
    private let limit: Int
    private let budget: Int

    public init(_ item: VeritasCollection, limit: Int = 250, budget: Int = 128 * 1024 * 1024) {
        self.item = item
        self.limit = max(1, limit)
        self.budget = max(1, budget)
    }

    public var canUndo: Bool { !past.isEmpty }
    public var canRedo: Bool { !future.isEmpty }

    public func committing(_ edit: CollectionEdit, to store: CollectionStore,
                           verifyNewRelations: Bool = false) async throws -> Self {
        var next = self
        let previous = try JSONEncoder().encode(item)
        let movingBack: Bool
        switch edit {
        case .undo:
            movingBack = true
            let snapshot = next.past.popLast()
            try next.replay(snapshot)
            next.future.append(previous)
        case .redo:
            movingBack = false
            let snapshot = next.future.popLast()
            try next.replay(snapshot)
            next.past.append(previous)
        default:
            movingBack = false
            try next.apply(edit)
            if next.item != item {
                next.future.removeAll()
                next.past.append(previous)
            }
        }
        guard previous.count <= budget, try JSONEncoder().encode(next.item).count <= budget else {
            throw CollectionEditError.historyLimit
        }
        var bytes = next.past.reduce(0) { $0 + $1.count } + next.future.reduce(0) { $0 + $1.count }
        while next.past.count + next.future.count > limit || bytes > budget {
            // Keep the just-created inverse action. Discard the far end of either timeline.
            if movingBack ? !next.past.isEmpty : next.future.isEmpty {
                bytes -= next.past.removeFirst().count
            } else {
                bytes -= next.future.removeFirst().count
            }
        }
        let editedID: UUID?
        switch edit {
        case .addRecord(let row), .changeRecord(let row), .docsPage(let row, _, _): editedID = row.id
        default: editedID = nil
        }
        if case .docsPage(_, let isNew, _) = edit {
            next.item = try await store.save(next.item, checkingLinksOf: editedID, allowNewSelf: isNew)
        } else {
            next.item = try await store.save(next.item, checkingLinksOf: verifyNewRelations ? editedID : nil)
        }
        return next
    }

    private mutating func replay(_ data: Data?) throws {
        guard let data else { throw CollectionEditError.missing }
        let snapshot = try JSONDecoder().decode(VeritasCollection.self, from: data)
        guard snapshot.id == item.id else { throw CollectionEditError.missing }
        item.name = snapshot.name
        item.fields = snapshot.fields
        item.records = snapshot.records
        item.views = snapshot.views
        // The revision and timestamps belong to the latest committed file.
    }

    private mutating func apply(_ edit: CollectionEdit) throws {
        switch edit {
        case .rename(let name):
            item.name = try Self.clean(name)
        case .addField(let field):
            item.fields.append(try Self.checked(field))
        case .changeField(let draft):
            guard let index = item.fields.firstIndex(where: { $0.id == draft.id }) else {
                throw CollectionEditError.missing
            }
            let original = item.fields[index]
            guard original.kind == draft.kind else { throw CollectionEditError.changedType }
            let field = try Self.checked(draft)
            let removed = Set(original.choices.map(\.id)).subtracting(field.choices.map(\.id))
            if !removed.isEmpty {
                guard !item.views.contains(where: { view in
                    view.configuration.filters.contains { !removed.isDisjoint(with: $0.choiceIDs) }
                }) else { throw CollectionViewError.choiceInUse }
                for record in item.records {
                    switch record.values[draft.id] {
                    case .singleChoice(let id) where removed.contains(id): throw CollectionEditError.optionInUse
                    case .multipleChoice(let ids) where !removed.isDisjoint(with: ids): throw CollectionEditError.optionInUse
                    default: break
                    }
                }
            }
            item.fields[index] = field
            if !removed.isEmpty {
                let valid = Set(field.choices.map(\.id))
                for i in item.views.indices {
                    item.views[i].configuration.prunePositions(field: field.id, removing: removed)
                    if item.views[i].configuration.grouping?.fieldID == field.id {
                        item.views[i].configuration.pruneDocsChoices(keeping: valid)
                    }
                }
            }
        case .deleteField(let id):
            guard let index = item.fields.firstIndex(where: { $0.id == id }) else { throw CollectionEditError.missing }
            item.fields.remove(at: index)
            var views = item.views
            for i in views.indices {
                if views[i].layout == .kanban && views[i].configuration.grouping?.fieldID == id {
                    views[i].layout = .table
                }
                views[i].configuration.removeField(id, remaining: item.fields)
            }
            item.views = views
            for row in item.records.indices { item.records[row].values.removeValue(forKey: id) }
        case let .moveCard(source, destination, confirmClear):
            try item.moveCard(source, to: destination, confirmClear: confirmClear)
        case let .docsPage(record, isNew, fields):
            var ids = Set<UUID>()
            for field in fields where !ids.insert(field.id).inserted {
                throw CollectionValidationError.duplicateID(field.id)
            }
            var original = [UUID: CollectionField]()
            for field in item.fields {
                guard original.updateValue(field, forKey: field.id) == nil else {
                    throw CollectionValidationError.duplicateID(field.id)
                }
            }
            // Apply the record first so removing a choice used only by this record
            // succeeds in the same page edit; the final save validates the whole item.
            try apply(isNew ? .addRecord(record) : .changeRecord(record))
            for field in item.fields where !ids.contains(field.id) { try apply(.deleteField(field.id)) }
            for field in fields where original[field.id] != field {
                try apply(original[field.id] == nil ? .addField(field) : .changeField(field))
            }
        case .addRecord(let record):
            item.records.append(record)
        case .changeRecord(let record):
            guard let index = item.records.firstIndex(where: { $0.id == record.id }) else {
                throw CollectionEditError.missing
            }
            item.records[index] = record
        case .deleteRecord(let id):
            guard let index = item.records.firstIndex(where: { $0.id == id }) else { throw CollectionEditError.missing }
            item.records.remove(at: index)
            for i in item.views.indices {
                item.views[i].configuration.removePositionedRecord(id)
            }
        case .addView(var view):
            view.name = try checkedViewName(view.name)
            if !view.configuration.hasRowPositions,
               let shared = item.views.first(where: {
                   $0.configuration.hasRowPositions &&
                   $0.configuration.grouping?.fieldID == view.configuration.grouping?.fieldID
               }) {
                view.configuration.adoptSharedRowOrders(from: shared.configuration)
            }
            item.views.append(view)
        case .changeView(var view):
            guard let index = item.views.firstIndex(where: { $0.id == view.id }) else { throw CollectionEditError.missing }
            if view.name != item.views[index].name {
                view.name = try checkedViewName(view.name, except: view.id)
            }
            let positionChanges = view.configuration.rowPositionChanges(from: item.views[index].configuration)
            if !positionChanges.isEmpty,
               item.manualRowOrderLocked || item.manualRowOrderLocked(replacing: view, at: index) {
                throw CollectionViewError.manualOrderLocked
            }
            item.views[index] = view
            if !positionChanges.isEmpty {
                for change in positionChanges {
                    for i in item.views.indices where i != index &&
                        item.views[i].configuration.sharesRowScope(change.scope) {
                        item.views[i].configuration.applySharedRowOrder(change.order, scope: change.scope)
                    }
                }
            }
        case .deleteView(let id):
            guard item.views.count > 1 else { throw CollectionViewError.lastView }
            guard let index = item.views.firstIndex(where: { $0.id == id }) else { throw CollectionEditError.missing }
            item.views.remove(at: index)
        case .undo, .redo:
            throw CollectionEditError.missing
        }
    }

    private func checkedViewName(_ name: String, except id: UUID? = nil) throws -> String {
        let clean = try Self.clean(name)
        guard !item.views.contains(where: { $0.id != id && $0.name.caseInsensitiveCompare(clean) == .orderedSame })
        else { throw CollectionViewError.duplicateName }
        return clean
    }

    private static func clean(_ name: String) throws -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw CollectionEditError.emptyName }
        return trimmed
    }

    private static func checked(_ draft: CollectionField) throws -> CollectionField {
        var field = draft
        field.name = try clean(field.name)
        if field.kind == .singleChoice || field.kind == .multipleChoice {
            var names = Set<String>()
            guard !field.choices.isEmpty else { throw CollectionEditError.invalidOptions }
            for i in field.choices.indices {
                let name = field.choices[i].name.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty, names.insert(name.lowercased()).inserted else {
                    throw CollectionEditError.invalidOptions
                }
                field.choices[i].name = name
            }
        }
        return field
    }
}
