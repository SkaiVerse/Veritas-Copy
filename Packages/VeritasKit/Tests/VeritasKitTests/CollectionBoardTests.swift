import XCTest
@testable import DocumentModel

final class CollectionBoardTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: CollectionStore { CollectionStore(libraryRoot: root) }
    private let a = CollectionChoice(name: "A"), b = CollectionChoice(name: "B"), c = CollectionChoice(name: "C")
    private let title = CollectionField(name: "Name", kind: .text)
    private let relation = CollectionField(name: "Link", kind: .relation)

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func fixture(multiple: Bool = false) -> VeritasCollection {
        let field = CollectionField(name: "State", kind: multiple ? .multipleChoice : .singleChoice, choices: [a,b,c])
        var options = CollectionViewConfiguration()
        options.grouping = .init(field.id, ascending: false)
        options.sorts = [.init(title.id)]
        options.presentation.hidden = [relation.id]
        let board = CollectionSavedView(name: "Board", layout: .kanban, configuration: options)
        let gallery = CollectionSavedView(name: "Gallery", layout: .gallery, configuration: options)
        let record = CollectionRecord(values: [
            title.id: .text("Title"), field.id: multiple ? .multipleChoice([a.id,b.id]) : .singleChoice(a.id),
            relation.id: .relation([.init(collectionID: UUID(), recordID: UUID())])
        ], pageText: "First line\n=literal 📚")
        return VeritasCollection(name: "Library", fields: [field,title,relation],
                                 records: [record, .init()], views: [board,gallery,.init()])
    }

    // CL-39, CL-40, CL-47
    func testPageOnlyUpgradeAndVersionProtection() throws {
        var item = VeritasCollection(name: "Empty", records: [.init()])
        XCTAssertEqual(item.schemaVersion, 1)
        item.records[0].pageText = "Body"
        XCTAssertEqual(item.schemaVersion, 3)
        let data = try JSONEncoder().encode(item)
        XCTAssertEqual(try JSONDecoder().decode(VeritasCollection.self, from: data), item)
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for version in [1,2,4] {
            raw["schemaVersion"] = version
            XCTAssertThrowsError(try JSONDecoder().decode(VeritasCollection.self, from: JSONSerialization.data(withJSONObject: raw)))
        }
        item.records[0].pageText = nil
        item.views[0].layout = .gallery
        XCTAssertEqual(item.schemaVersion, 3)
        item.views[0].layout = .kanban
        XCTAssertThrowsError(try item.validate())
        item.views[0].layout = .table
        XCTAssertEqual(item.schemaVersion, 1)
    }

    // CL-41, CL-42, CL-50
    func testColumnOrderEmptyAndFilteredMemberships() throws {
        let item = fixture(multiple: true)
        let board = try CollectionViewEvaluator.evaluate(item, view: item.views[0])
        XCTAssertEqual(board.fields, Array(item.fields.prefix(2)))
        XCTAssertEqual(board.groups.map(\.id), [.singleChoice(c.id), .singleChoice(b.id), .singleChoice(a.id), nil])
        XCTAssertEqual(board.groups.map { $0.rows.count }, [0,1,1,1])
        XCTAssertEqual(board.count, 2)
        var view = item.views[0]
        view.configuration.filters = [.init(title.id, .equals, .text("missing"))]
        let empty = try CollectionViewEvaluator.evaluate(item, view: view)
        XCTAssertEqual(empty.groups.count, 4)
        XCTAssertTrue(empty.groups.allSatisfy { $0.rows.isEmpty })
        view.layout = .gallery
        XCTAssertTrue(try CollectionViewEvaluator.evaluate(item, view: view).groups.isEmpty)
    }

    // CL-43, CL-45
    func testCreationAndRevisionCheckedMove() async throws {
        let item = try await store.create(fixture())
        let view = item.views[0], field = item.fields[0]
        let card = try view.newCard(in: item.fields, column: c.id)
        XCTAssertEqual(card.values[field.id], .singleChoice(c.id))
        XCTAssertTrue(try view.newCard(in: item.fields, column: nil).values.isEmpty)
        XCTAssertThrowsError(try view.newCard(in: item.fields, column: UUID()))
        var session = try await CollectionEditingSession(item).committing(.addRecord(card), to: store)
        let source = CollectionCardSource(item: session.item, viewID: view.id, recordID: card.id, column: c.id)
        let unchanged = try await session.committing(.moveCard(source, to: c.id, confirmClear: false), to: store)
        XCTAssertEqual(unchanged.item, session.item)
        session = try await session.committing(.moveCard(source, to: nil, confirmClear: false), to: store)
        XCTAssertEqual(session.item.records.last?.values, [:])
        do {
            _ = try await session.committing(.moveCard(source, to: a.id, confirmClear: false), to: store)
            XCTFail("Stale move")
        } catch CollectionStoreError.staleRevision {}
        let blank = CollectionCardSource(item: session.item, viewID: view.id, recordID: card.id, column: nil)
        session = try await session.committing(.moveCard(blank, to: b.id, confirmClear: false), to: store)
        XCTAssertEqual(session.item.records.last?.values[field.id], .singleChoice(b.id))
        session = try await session.committing(.undo, to: store)
        XCTAssertEqual(session.item.records.last?.values, [:])
        session = try await session.committing(.redo, to: store)
        XCTAssertEqual(session.item.records.last?.values[field.id], .singleChoice(b.id))
    }

    // CL-44, CL-45
    func testMultiChoiceMovesAndInvalidSources() throws {
        let item = fixture(multiple: true)
        let field = item.fields[0], record = item.records[0], view = item.views[0]
        let source = CollectionCardSource(item: item, viewID: view.id, recordID: record.id, column: a.id)
        var draft = item
        let invalid = [
            CollectionCardSource(item: fixture(), viewID: view.id, recordID: record.id, column: a.id),
            CollectionCardSource(item: item, viewID: view.id, recordID: UUID(), column: a.id),
            CollectionCardSource(item: item, viewID: view.id, recordID: record.id, column: c.id),
            CollectionCardSource(item: item, viewID: item.views[1].id, recordID: record.id, column: a.id)
        ]
        for bad in invalid { XCTAssertThrowsError(try draft.moveCard(bad, to: b.id, confirmClear: false)) }
        XCTAssertThrowsError(try draft.moveCard(source, to: UUID(), confirmClear: false))
        XCTAssertThrowsError(try draft.moveCard(source, to: nil, confirmClear: false))
        XCTAssertEqual(draft, item)
        for (target, expected): (UUID?, CollectionValue?) in [
            (c.id, .multipleChoice([b.id,c.id])), (b.id, .multipleChoice([b.id])), (nil, nil)
        ] {
            draft = item
            try draft.moveCard(source, to: target, confirmClear: true)
            var updated = record
            updated.values[field.id] = expected
            XCTAssertEqual(draft.records[0], updated)
        }
    }

    // CL-45, CL-46, CL-47
    func testPageEditFieldRemovalAndUndo() async throws {
        let item = try await store.create(fixture())
        var session = CollectionEditingSession(item)
        var page = item.records[0]
        page.pageText = "Updated"
        page.values[title.id] = .text("Renamed")
        session = try await session.committing(.changeRecord(page), to: store)
        session = try await session.committing(.deleteField(item.fields[0].id), to: store)
        XCTAssertEqual(session.item.views[0].layout, .table)
        XCTAssertEqual(session.item.views[1].layout, .gallery)
        XCTAssertEqual(session.item.records[0].pageText, "Updated")
        session = try await session.committing(.undo, to: store)
        XCTAssertEqual(session.item.views, item.views)
        XCTAssertEqual(session.item.records[0], page)
        session = try await session.committing(.undo, to: store)
        let saved = try await store.load(id: item.id)
        XCTAssertEqual(saved.records, item.records)
    }

    // CL-48
    func testIndependentCopyAndTrashedLegacyRoundTrip() async throws {
        let original = try await store.create(fixture(multiple: true))
        let copy = try await store.duplicate(id: original.id, revision: original.revision, named: "Other")
        XCTAssertNotEqual(copy.records[0].id, original.records[0].id)
        XCTAssertEqual(copy.records[0].pageText, original.records[0].pageText)
        XCTAssertEqual(copy.views[0].configuration.grouping?.fieldID, copy.fields[0].id)
        XCTAssertEqual(try CollectionViewEvaluator.evaluate(copy, view: copy.views[0]).groups.map { $0.rows.count }, [0,1,1,1])
        let trash = try await store.trash(id: copy.id, revision: copy.revision)
        let backup = try store.legacyBackupFiles()
        let target = CollectionStore(libraryRoot: root.appendingPathComponent("Other"))
        XCTAssertEqual(target.restoreLegacyBackupFiles(backup, policy: .keepNewer).restored, 2)
        for item in [original,trash] {
            let restored = try await target.load(id: item.id)
            XCTAssertEqual(restored.records, item.records)
            XCTAssertEqual(restored.views, item.views)
            XCTAssertEqual(restored.deletedAt, item.deletedAt)
        }
    }
}
