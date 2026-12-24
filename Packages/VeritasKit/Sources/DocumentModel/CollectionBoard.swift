import Foundation

public enum CollectionBoardError: LocalizedError {
    case needsChoice, invalidMove, confirmClear

    public var errorDescription: String? {
        switch self {
        case .needsChoice: return "Choose a single or multiple choice field for the Kanban columns."
        case .invalidMove: return "This card or column is no longer available. Reload the Collection."
        case .confirmClear: return "Moving this card to Unassigned clears all choices in this field."
        }
    }
}

public extension CollectionField {
    var supportsBoard: Bool { kind == .singleChoice || kind == .multipleChoice }
}

public extension CollectionSavedView {
    func boardField(in fields: [CollectionField]) throws -> CollectionField {
        guard layout == .kanban, let id = configuration.grouping?.fieldID,
              let field = fields.first(where: { $0.id == id }), field.supportsBoard else {
            throw CollectionBoardError.needsChoice
        }
        return field
    }

    func newCard(in fields: [CollectionField], column: UUID?) throws -> CollectionRecord {
        let field = try boardField(in: fields)
        guard let column else { return CollectionRecord() }
        guard field.choices.contains(where: { $0.id == column }) else { throw CollectionBoardError.invalidMove }
        let value: CollectionValue = field.kind == .singleChoice ? .singleChoice(column) : .multipleChoice([column])
        return CollectionRecord(values: [field.id: value])
    }
}

/// A drag or menu command carries only identity. Always resolve it against the live session.
public struct CollectionCardSource: Codable, Hashable, Sendable {
    public let collectionID: UUID
    public let revision: UUID
    public let viewID: UUID
    public let recordID: UUID
    public let column: UUID?

    public init(item: VeritasCollection, viewID: UUID, recordID: UUID, column: UUID?) {
        collectionID = item.id
        revision = item.revision
        self.viewID = viewID
        self.recordID = recordID
        self.column = column
    }
}

extension VeritasCollection {
    mutating func moveCard(_ source: CollectionCardSource, to destination: UUID?, confirmClear: Bool) throws {
        guard source.collectionID == id, source.revision == revision else {
            throw CollectionStoreError.staleRevision(id)
        }
        guard let view = views.first(where: { $0.id == source.viewID }),
              let index = records.firstIndex(where: { $0.id == source.recordID }) else {
            throw CollectionBoardError.invalidMove
        }
        let field = try view.boardField(in: fields)
        if let destination, !field.choices.contains(where: { $0.id == destination }) {
            throw CollectionBoardError.invalidMove
        }
        var selected: [UUID]
        switch records[index].values[field.id] {
        case .singleChoice(let id): selected = [id]
        case .multipleChoice(let ids): selected = ids
        case .none: selected = []
        default: throw CollectionBoardError.invalidMove
        }
        guard source.column.map(selected.contains) ?? selected.isEmpty else { throw CollectionBoardError.invalidMove }
        guard destination != source.column else { return }
        guard let destination else {
            if selected.count > 1 && !confirmClear { throw CollectionBoardError.confirmClear }
            records[index].values[field.id] = nil
            return
        }
        if field.kind == .singleChoice {
            records[index].values[field.id] = .singleChoice(destination)
        } else {
            selected.removeAll { $0 == source.column }
            if !selected.contains(destination) { selected.append(destination) }
            records[index].values[field.id] = .multipleChoice(selected)
        }
    }
}
