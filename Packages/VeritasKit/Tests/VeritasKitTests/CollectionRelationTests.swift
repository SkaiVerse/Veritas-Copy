import XCTest
@testable import DocumentModel

final class CollectionRelationTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: CollectionStore { CollectionStore(libraryRoot: root) }
    private let links = CollectionField(name: "Links", kind: .relation)
    private let row = CollectionRecord(pageText: "Page")

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    // CL-51 through CL-53
    func testLinkedTargetsNewAndUnresolved() async throws {
        let original = try await store.create(.init(name: "Local", records: [row]))
        let other = try await store.create(.init(name: "Outside", records: [.init(pageText: "Book")]))
        let local = CollectionRelation(collectionID: original.id, recordID: row.id)
        let external = CollectionRelation(collectionID: other.id, recordID: other.records[0].id)
        let missing = CollectionRelation(collectionID: other.id, recordID: UUID())
        let absent = CollectionRelation(collectionID: UUID(), recordID: UUID())
        var session = try await CollectionEditingSession(original).committing(.addField(links), to: store)
        var draft = row
        draft.values[links.id] = .relation([local,external])
        session = try await session.committing(.changeRecord(draft), to: store, verifyNewRelations: true)
        let labels = try await store.labels(for: [local,external,missing,absent])
        XCTAssertEqual(labels[external], .available(collection: "Outside", title: "Book"))
        XCTAssertEqual(labels[local], .available(collection: "Local", title: "Page"))
        XCTAssertEqual(labels[missing], .missingRecord)
        XCTAssertEqual(labels[absent], .missingCollection)
        let trashed = try await store.trash(id: other.id, revision: other.revision)
        let trashLabels = try await store.labels(for: [external])
        XCTAssertEqual(trashLabels[external], .trashed)
        draft.pageText = "Retain unavailable"
        session = try await session.committing(.changeRecord(draft), to: store, verifyNewRelations: true)
        draft.values[links.id] = .relation([local])
        session = try await session.committing(.changeRecord(draft), to: store, verifyNewRelations: true)
        draft.values[links.id] = .relation([local,external])
        do {
            _ = try await session.committing(.changeRecord(draft), to: store, verifyNewRelations: true)
            XCTFail("Trashed target accepted")
        } catch CollectionLinkError.unavailable {}
        session = try await session.committing(.undo, to: store, verifyNewRelations: true)
        XCTAssertEqual(session.item.records[0], draft)
        session = try await session.committing(.redo, to: store, verifyNewRelations: true)
        XCTAssertEqual(session.item.records[0].relationTargets, [local])
        _ = try await store.restore(id: other.id, revision: trashed.revision)
        session = try await session.committing(.changeRecord(draft), to: store, verifyNewRelations: true)
        XCTAssertEqual(session.item.records[0].relationTargets, [local,external])
        try Data("broken".utf8).write(to: root.appendingPathComponent("Collections/\(other.id.uuidString).collection.json"))
        let damaged = try await store.labels(for: [local,external])
        XCTAssertEqual(damaged[external], .unreadable)
        XCTAssertEqual(damaged[local], .available(collection: "Local", title: "Retain unavailable"))
    }

    // CL-52
    func testCycleBackAndSelf() {
        let a = CollectionRelation(collectionID: UUID(), recordID: row.id)
        let b = CollectionRelation(collectionID: UUID(), recordID: row.id)
        var path = CollectionLinkPath(a)
        for _ in 0..<100 {
            path.open(a)
            path.open(b)
            XCTAssertEqual(path.current, b)
            path.open(a)
            XCTAssertEqual(path.targets, [a])
        }
        path.open(b)
        path.back()
        path.back()
        XCTAssertEqual(path.current, a)
    }

    // CL-54, CL-60
    func testGraphSummaryCopyHistoryAndRecovery() async throws {
        var item = VeritasCollection(name: "Graph", fields: [links], records: [row])
        let external = CollectionRelation(collectionID: UUID(), recordID: UUID())
        let local = CollectionRelation(collectionID: item.id, recordID: row.id)
        item.records[0].values[links.id] = .relation([local,external])
        item.views[0].configuration.summaries = [.init(links.id,.unique,scope: .all)]
        item = try await store.create(item)
        var session = try await CollectionEditingSession(item).committing(.deleteField(links.id), to: store)
        XCTAssertEqual(session.item.schemaVersion, 3) // Page text remains.
        XCTAssertTrue(session.item.views[0].configuration.summaries.isEmpty)
        XCTAssertEqual(session.item.records[0].pageText, row.pageText)
        session = try await session.committing(.undo, to: store)
        XCTAssertEqual(session.item.views, item.views)
        let copy = try await store.duplicate(id: item.id, revision: session.item.revision, named: "Copy")
        let target = CollectionStore(libraryRoot: root.appendingPathComponent("Recovered"))
        let files = try store.legacyBackupFiles()
        XCTAssertEqual(target.restoreLegacyBackupFiles(files, policy: .keepLocal).restored, 2)
        let restored = try await target.load(id: copy.id)
        XCTAssertEqual(restored.views[0].configuration.summaries, [.init(copy.fields[0].id,.unique,scope: .all)])
        XCTAssertEqual(restored.records[0].relationTargets, [external,.init(collectionID: copy.id,recordID: copy.records[0].id)])
    }
}
