import XCTest
import DocumentModel
@testable import Veritas

final class DeepSeekCollectionInspectorTests: XCTestCase {
    func testInspectorCountsOnlyLatestRevisionPerNote() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var manifest = store.loadManifestOrBootstrap()
        let collectionID = UUID(), viewID = UUID()
        var doc = VeritasDocument(title: "Doc", layoutMode: .textDocument, richBodyPlainText: "Body")
        doc.textBlocks = [TextBlock()]
        let link = CollectionReference(collectionID: collectionID, viewID: viewID, placement: .init(.text(0)))
        try doc.setCollectionReferences([link])
        try store.saveDocument(doc)
        let active = NoteCardSummary(from: doc)
        var older = active
        older.modifiedAt = Date(timeIntervalSince1970: 10)
        manifest.summaries = [active, older]
        try store.saveManifest(manifest)
        let duplicate = DocsViewReferenceInspector.inspect(collectionID: collectionID, viewID: viewID, in: store)
        XCTAssertEqual(duplicate, .init(placements: 1, notes: 1, unreadableNotes: 0))

        var deleted = active
        deleted.modifiedAt = active.modifiedAt.addingTimeInterval(10)
        deleted.deletedAt = deleted.modifiedAt
        manifest.summaries = [active, deleted]
        try store.saveManifest(manifest)
        let trashed = DocsViewReferenceInspector.inspect(collectionID: collectionID, viewID: viewID, in: store)
        XCTAssertEqual(trashed, .init(placements: 0, notes: 0, unreadableNotes: 0))
    }
}
