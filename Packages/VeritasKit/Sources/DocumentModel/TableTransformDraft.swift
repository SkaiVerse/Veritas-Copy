import Foundation

/// One transform per pane. Keep the preview outside the document and reject
/// an obsolete gesture after undo, a lock change, or a document switch.
public struct TableTransformDraft: Sendable {
    public let documentID: UUID
    public let original: VeritasTableObject
    public var rect: RectD
    public var id: UUID { original.id }
    public var rotation: Double { original.rotation }

    public init(documentID: UUID, table: VeritasTableObject) {
        self.documentID = documentID
        self.original = table
        self.rect = table.rect
    }

    public func canCommit(in document: VeritasDocument) -> Bool {
        guard documentID == document.id, !original.isLocked, original.rect != rect,
              rect.width > 0, rect.height > 0,
              rect.x.isFinite, rect.y.isFinite, rect.width.isFinite, rect.height.isFinite else { return false }
        return document.tables.first(where: { $0.id == id }) == original
    }
}
