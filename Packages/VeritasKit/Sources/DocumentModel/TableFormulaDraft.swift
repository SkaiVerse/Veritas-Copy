import Foundation

public struct TableFormulaDraft: Identifiable, Sendable {
    public let id = UUID()
    public let documentID: UUID
    public let table: VeritasTableObject
    public let cell: VeritasTableCell

    public var address: TableAddress { TableAddress(cell.row, cell.col) }

    public init(documentID: UUID, table: VeritasTableObject, cell: VeritasTableCell) {
        self.documentID = documentID
        self.table = table
        self.cell = cell
    }

    public func editedCell(_ source: String) -> VeritasTableCell {
        var updated = cell
        if source != cell.text { updated.spreadsheetFormula = nil }
        updated.text = source
        updated.isFormula = source.hasPrefix("=") ? true : nil
        return updated
    }

    public func matches(_ document: VeritasDocument) -> Bool {
        guard cell.docsPageID == nil, document.id == documentID,
              let live = document.tables.first(where: { $0.id == table.id }) else { return false }
        return !live.isLocked && live.hasSameGrid(as: table)
    }
}
