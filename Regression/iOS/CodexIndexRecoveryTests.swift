import XCTest
import SQLite3
import DocumentModel
@testable import Veritas

final class CodexIndexRecoveryTests: XCTestCase {
    private func reconcile(_ index: VisionOCRIndexer, _ store: VeritasLibraryStore) async {
        await withCheckedContinuation { done in
            index.reconcileWithLibrary(store: store) { done.resume() }
        }
    }

    private func rebuild(_ index: VisionOCRIndexer, _ store: VeritasLibraryStore) async -> Int? {
        await withCheckedContinuation { done in
            index.rebuildAllActiveNotes(store: store, onFailure: { done.resume(returning: nil) },
                                        onComplete: { done.resume(returning: $0) })
        }
    }

    func testWrongOwnerCannotPopulateSearchOrSuppressRealNoBoardDocument() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let index = try VisionOCRIndexer(isolatedRoot: root)
        var note = VeritasDocument(title: "Owner", layoutMode: .textDocument, richBodyPlainText: "decoyquartz")
        let wrong = store.noteURL(for: UUID())
        try store.saveDocument(note)
        try FileManager.default.moveItem(at: store.noteURL(for: note.id), to: wrong)
        await reconcile(index, store)
        XCTAssertTrue(index.search(query: "decoyquartz", noteID: note.id).isEmpty)

        // Seed the previously accepted result and its actual old signature.
        index.syncTypedContentImmediately(document: note)
        await reconcile(index, store)
        XCTAssertFalse(index.search(query: "decoyquartz", noteID: note.id).isEmpty)
        var db: OpaquePointer?
        let path = root.appendingPathComponent("search_fts5.sqlite3").path
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "UPDATE indexed_page_state SET signature = 'text-blocks-4-live-private-destinations' WHERE source_type = 'typed'", nil, nil, nil), SQLITE_OK)
        XCTAssertEqual(sqlite3_changes(db), 1)
        note.richBodyPlainText = "legitimateviolet"
        try store.saveDocument(note)
        await reconcile(index, store)
        XCTAssertTrue(index.search(query: "decoyquartz", noteID: note.id).isEmpty)
        XCTAssertFalse(index.search(query: "legitimateviolet", noteID: note.id).isEmpty)
        let refused = await rebuild(index, store)
        XCTAssertNil(refused)
        XCTAssertFalse(index.search(query: "legitimateviolet", noteID: note.id).isEmpty)
        try FileManager.default.removeItem(at: wrong)
        let repaired = await rebuild(index, store)
        XCTAssertEqual(repaired, 1)
        XCTAssertFalse(index.search(query: "legitimateviolet", noteID: note.id).isEmpty)
    }

    func testMissingDirectoryPreservesResultsUntilVerifiedDeletion() async throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let index = try VisionOCRIndexer(isolatedRoot: root)
        let note = VeritasDocument(title: "Retained", layoutMode: .textDocument, richBodyPlainText: "amethystfixture")
        try store.saveDocument(note)
        await reconcile(index, store)
        XCTAssertFalse(index.search(query: "amethystfixture").isEmpty)
        try fm.moveItem(at: store.notesDirectory, to: root.appendingPathComponent("Unavailable"))
        await reconcile(index, store)
        let refused = await rebuild(index, store)
        XCTAssertNil(refused)
        XCTAssertFalse(index.search(query: "amethystfixture").isEmpty)
        try fm.createDirectory(at: store.notesDirectory, withIntermediateDirectories: true)
        await reconcile(index, store)
        XCTAssertTrue(index.search(query: "amethystfixture").isEmpty)
    }
}
