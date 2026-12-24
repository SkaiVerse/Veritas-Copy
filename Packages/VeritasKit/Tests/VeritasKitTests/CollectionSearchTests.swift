import XCTest
@testable import DocumentModel

final class CollectionSearchTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    func testColdAndWarmSearchRespectBudgetAndCancellation() async throws {
        let store = CollectionStore(libraryRoot: root)
        let rows = (0..<2000).map { CollectionRecord(pageText: "Common row \($0) 😀") }
        _ = try await store.create(VeritasCollection(name: "Large", records: rows))
        for bytes in [0, 256, 1_000_000] {
            let index = CollectionSearchIndex(store: store, budget: bytes)
            let firstPage = try await index.search("Common", limit: 50)
            XCTAssertEqual(firstPage.hits.count, 50)
            XCTAssertTrue(firstPage.hasMore)
            let last = try await index.search("row 1999")
            XCTAssertEqual(last.hits.first?.recordID, rows.last?.id)
            let size = await index.retainedCost
            XCTAssertLessThanOrEqual(size, bytes)
            if bytes == 1_000_000 { XCTAssertGreaterThan(size, 0) }
            let repeated = try await index.search("Common", limit: 50)
            XCTAssertEqual(repeated.hits.map(\.id), firstPage.hits.map(\.id))
            let cancelled = Task {
                withUnsafeCurrentTask { $0?.cancel() }
                return try await index.search("Common")
            }
            do {
                _ = try await cancelled.value
                XCTFail("Cancelled search published results")
            } catch is CancellationError {}
        }
    }

    func testConversionThroughSearchHistoryExportAndRecovery() async throws {
        let store = CollectionStore(libraryRoot: root)
        var table = VeritasTableObject(rect: RectD(x: 25, y: 12, width: 210, height: 90))
        for (i, value) in ["Task", "Status", "Chapter", "Draft"].enumerated() { table.cells[i].text = value }
        var note = VeritasDocument(layoutMode: .whiteboard)
        note.tables = [table]
        let source = TableCollectionSource(note: note, table: table)
        let plan = try TableCollectionConversion(table, header: true)
        var mapping = plan.columns
        mapping[1].kind = .singleChoice
        let item = try await store.create(plan.makeCollection(name: "Work", mapping: mapping))
        let replaced = try source.replacingTable(in: note, with: item)
        let reference = try XCTUnwrap(replaced.collectionReferences.first)
        let index = CollectionSearchIndex(store: store)
        var history = CollectionEditingSession(item)
        var row = item.records[0]
        row.pageText = "Private draft"
        history = try await history.committing(.changeRecord(row), to: store)
        let found = try await index.search("Private")
        XCTAssertEqual(found.hits.first?.recordID, row.id)
        let visible = try CollectionExport(history.item, scope: .view(reference.viewID))
        XCTAssertFalse(try visible.readableText().contains("Private"))
        let snapshot = try store.legacyBackupFiles()
        history = try await history.committing(.undo, to: store)
        let undone = try await index.search("Private")
        XCTAssertTrue(undone.hits.isEmpty)
        history = try await history.committing(.redo, to: store)
        XCTAssertEqual(history.item.records.first, row)
        XCTAssertEqual(note.tables, [table])
        XCTAssertTrue(note.collectionReferences.isEmpty)
        _ = try await store.trash(id: item.id, revision: history.item.revision)
        let missing = try await store.resolve(reference)
        XCTAssertEqual(missing, .trashed)
        XCTAssertEqual(store.restoreLegacyBackupFiles(snapshot, policy: .overwriteLocal).restored, 1)
        let available = try await store.resolve(reference)
        XCTAssertEqual(available, .available)
        let restored = try await index.search("Private")
        XCTAssertEqual(restored.hits.first?.recordID, row.id)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(replaced), as: UTF8.self).contains("Private"))
    }

    func testTypedValuesAndSingleDestinationPerIdentity() async throws {
        let store = CollectionStore(libraryRoot: root)
        let choice = CollectionChoice(name: "Café")
        let category = CollectionField(name: "Category", kind: .singleChoice, choices: [choice])
        let date = CollectionField(name: "Deadline", kind: .date)
        let record = CollectionRecord(values: [category.id: .singleChoice(choice.id),
                                               date.id: .date(year: 2024, month: 2, day: 29)],
                                      pageText: "Café lecture notes")
        let item = try await store.create(VeritasCollection(name: "Books", fields: [category, date], records: [record]))
        let index = CollectionSearchIndex(store: store)
        for query in ["Books", "category", "CAFE", "lecture", "2024-02-29"] {
            let hits = try await index.search(query).hits
            XCTAssertEqual(hits.count, 1)
            XCTAssertEqual(hits.first?.collectionID, item.id)
            XCTAssertEqual(hits.first?.recordID, ["Books", "category"].contains(query) ? nil : record.id)
        }
        XCTAssertEqual(item.searchRow(id: record.id)?.index, 0)
    }

    func testWritesTrashRestoreAndUnreadableFiles() async throws {
        let store = CollectionStore(libraryRoot: root)
        var item = try await store.create(VeritasCollection(name: "Root", records: [
            CollectionRecord(pageText: "First"), CollectionRecord(pageText: "First")
        ]))
        let index = CollectionSearchIndex(store: store)
        let limited = try await index.search("First", limit: 1)
        XCTAssertTrue(limited.hasMore)
        let removed = item.records.removeFirst().id
        item.records[0].pageText = "Other"
        item = try await store.save(item)
        XCTAssertNil(item.searchRow(id: removed))
        let old = try await index.search("First")
        XCTAssertTrue(old.hits.isEmpty)
        item = try await store.trash(id: item.id, revision: item.revision)
        let hidden = try await index.search("Other")
        XCTAssertTrue(hidden.hits.isEmpty)
        item = try await store.restore(id: item.id, revision: item.revision)
        let restored = try await index.search("Other")
        XCTAssertEqual(restored.hits.first?.recordID, item.records.first?.id)
        let file = root.appendingPathComponent("Collections/\(item.id.uuidString).collection.json")
        try Data("invalid".utf8).write(to: file, options: .atomic)
        let corrupt = try await index.search("Other")
        XCTAssertTrue(corrupt.hits.isEmpty)
        XCTAssertEqual(corrupt.unavailable, 1)
    }
}
