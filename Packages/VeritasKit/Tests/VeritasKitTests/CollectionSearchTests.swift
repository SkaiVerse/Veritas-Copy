import XCTest
@testable import DocumentModel

final class CollectionSearchTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    override func tearDownWithError() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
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
