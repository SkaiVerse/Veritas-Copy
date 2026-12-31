import XCTest
@testable import DocumentModel

final class CollectionEditingTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: CollectionStore { CollectionStore(libraryRoot: root) }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    // CL-117. Resizing saves one view, not the underlying rows or a placement.
    func testSavedWidthRoundTripResetDeleteUndoAndDuplicate() async throws {
        let field = CollectionField(name: "Title", kind: .text)
        let first = CollectionSavedView(name: "First")
        let second = CollectionSavedView(name: "Second")
        let item = try await store.create(VeritasCollection(name: "Table", fields: [field], views: [first, second]))
        XCTAssertEqual(item.schemaVersion, 1)
        var edited = first
        for invalid in [Double.nan, .infinity, 79, 721] {
            XCTAssertThrowsError(try edited.configuration.setDocsWidth(invalid, field: field.id))
        }
        try edited.configuration.setDocsWidth(234.5, field: field.id)
        var session = try await CollectionEditingSession(item).committing(.changeView(edited), to: store)
        let reopened = try await store.load(id: item.id)
        XCTAssertEqual(reopened.schemaVersion, 7)
        XCTAssertEqual(reopened.views[0].configuration.docsFieldWidths?[field.id], 234.5)
        XCTAssertEqual(reopened.views[1], second)
        let copy = try reopened.duplicate(named: "Copy")
        XCTAssertEqual(copy.views[0].configuration.docsFieldWidths, [copy.fields[0].id: 234.5])
        var invalid = first
        try invalid.configuration.setDocsWidth(224, field: UUID())
        XCTAssertThrowsError(try invalid.configuration.validate(fields: [field]))
        session = try await session.committing(.deleteField(field.id), to: store)
        XCTAssertNil(session.item.views[0].configuration.docsFieldWidths)
        session = try await session.committing(.undo, to: store)
        XCTAssertEqual(session.item.views, reopened.views)
        try edited.configuration.setDocsWidth(nil, field: field.id)
        session = try await session.committing(.changeView(edited), to: store)
        XCTAssertEqual(session.item.schemaVersion, 1)
        XCTAssertEqual(session.item.views, item.views)
    }

    func testSavedPositionsRespectHiddenSlotsSortAndBackup() async throws {
        let field = CollectionField(name: "Rank", kind: .number)
        let rows = (1...4).map { CollectionRecord(values: [field.id: .number(Double($0))]) }
        let item = try await store.create(VeritasCollection(name: "Rows", fields: [field], records: rows))
        var view = item.views[0]
        let ids = rows.map(\.id)
        view.configuration.filters = [CollectionFilter(field.id, .differs, .number(2))]
        XCTAssertFalse(view.configuration.positionRows([ids[1], ids[1]], in: item, group: nil))
        XCTAssertFalse(view.configuration.positionRows([UUID(), ids[0]], in: item, group: nil))
        XCTAssertTrue(view.configuration.positionRows([ids[3], ids[0]], in: item, group: nil))
        func order(_ view: CollectionSavedView, _ source: VeritasCollection) throws -> [UUID] {
            let result = try CollectionViewEvaluator.evaluate(source, view: view)
            return result.groups.flatMap(\.rows).map(\.id)
        }
        XCTAssertEqual(try order(view, item), [ids[3], ids[2], ids[0]])
        view.configuration.filters = []
        let expected = [ids[3], ids[1], ids[2], ids[0]]
        XCTAssertEqual(try order(view, item), expected)
        view.configuration.sorts = [CollectionSort(field.id)]
        XCTAssertEqual(try order(view, item), ids)
        XCTAssertFalse(view.configuration.positionRows(nil, in: item, group: nil))
        view.configuration.sorts = []
        try view.configuration.setDocsWidth(176, field: field.id)
        let original = CollectionEditingSession(item)
        var session = try await original.committing(.changeView(view), to: store)
        do {
            _ = try await original.committing(.changeView(view), to: store)
            XCTFail("An obsolete layout was accepted")
        } catch CollectionStoreError.staleRevision {}
        let destination = CollectionStore(libraryRoot: root.appendingPathComponent("Restored"))
        let files = try store.legacyBackupFiles()
        XCTAssertEqual(destination.restoreLegacyBackupFiles(files, policy: .keepLocal).restored, 1)
        let restored = try await destination.load(id: item.id)
        XCTAssertEqual(restored.views[0], view)
        XCTAssertEqual(try order(restored.views[0], restored), expected)
        session = try await session.committing(.deleteRecord(ids[1]), to: store)
        XCTAssertEqual(try order(session.item.views[0], session.item), [ids[3], ids[2], ids[0]])
        session = try await session.committing(.undo, to: store)
        XCTAssertEqual(try order(session.item.views[0], session.item), expected)
        session = try await session.committing(.redo, to: store)
        XCTAssertEqual(try order(session.item.views[0], session.item), [ids[3], ids[2], ids[0]])
        XCTAssertTrue(view.configuration.positionRows(nil, in: item, group: nil))
        XCTAssertEqual(try order(view, item), ids)
        var malformed = restored
        malformed.records.removeFirst()
        XCTAssertThrowsError(try malformed.validate())
    }

    func testSavedPositionsKeepRepeatedChoiceMembershipsIndependent() throws {
        let a = CollectionChoice(name: "A"), b = CollectionChoice(name: "B")
        let field = CollectionField(name: "Status", kind: .multipleChoice, choices: [a, b])
        let rows = (0..<3).map { _ in CollectionRecord(values: [field.id: .multipleChoice([a.id, b.id])]) }
        var view = CollectionSavedView(name: "Status", layout: .kanban)
        view.configuration.grouping = CollectionSort(field.id)
        var item = VeritasCollection(name: "Cards", fields: [field], records: rows, views: [view])
        let ids = rows.map(\.id)
        XCTAssertTrue(view.configuration.positionRows([ids[2], ids[0]], in: item, group: .singleChoice(a.id)))
        item.views = [view]
        XCTAssertEqual(item.schemaVersion, 7)
        let copy = try item.duplicate(named: "Copy")
        for source in [item, copy] {
            let groups = try CollectionViewEvaluator.evaluate(source, view: source.views[0]).groups
            XCTAssertEqual(groups[0].rows.map(\.id), source.records.reversed().map(\.id))
            XCTAssertEqual(groups[1].rows.map(\.id), source.records.map(\.id))
        }
        XCTAssertTrue(view.configuration.positionRows(nil, in: item, group: .singleChoice(a.id)))
        let reset = try CollectionViewEvaluator.evaluate(item, view: view)
        XCTAssertEqual(reset.groups[0].rows.map(\.id), ids)
    }

    // CL-16, CL-17, CL-19
    func testFieldRemovalUndoAndChoiceIdentity() async throws {
        let first = try await store.create(VeritasCollection(name: "First"))
        var session = CollectionEditingSession(first)
        session = try await session.committing(.rename("  Books  "), to: store)
        XCTAssertEqual(session.item.name, "Books")
        let option = CollectionChoice(name: "Reading")
        var field = CollectionField(name: "Status", kind: .singleChoice, choices: [option, .init(name: "Read")])
        session = try await session.committing(.addField(field), to: store)
        let row = CollectionRecord(values: [field.id: .singleChoice(option.id)])
        session = try await session.committing(.addRecord(row), to: store)
        field.name = "Progress"
        field.choices[0].name = "In progress"
        session = try await session.committing(.changeField(field), to: store)
        let renamed = session.item
        XCTAssertEqual(renamed.records, [row])
        field.choices.removeFirst()
        do {
            _ = try await session.committing(.changeField(field), to: store)
            XCTFail("Used option removed")
        } catch CollectionEditError.optionInUse {}
        let saved = try await store.load(id: first.id)
        XCTAssertEqual(saved, renamed)
        session = try await session.committing(.deleteField(field.id), to: store)
        XCTAssertTrue(session.item.fields.isEmpty)
        XCTAssertEqual(session.item.records[0].values, [:])
        session = try await session.committing(.undo, to: store)
        XCTAssertEqual(session.item.fields, renamed.fields)
        XCTAssertEqual(session.item.records, renamed.records)
        session = try await session.committing(.redo, to: store)
        XCTAssertNil(session.item.records[0].values[field.id])
        session = try await session.committing(.undo, to: store)
        session = try await session.committing(.deleteRecord(row.id), to: store)
        XCTAssertFalse(session.canRedo)
        session = try await session.committing(.changeField(field), to: store)
        XCTAssertEqual(session.item.fields[0].choices.count, 1)
        let restored = try await store.load(id: first.id)
        XCTAssertEqual(restored, session.item)
    }

    // CL-17, CL-18
    func testInvalidSchemaAndRecordDoNotChangeHistoryOrStorage() async throws {
        let field = CollectionField(name: "Website", kind: .url)
        let item = try await store.create(VeritasCollection(name: "Links", fields: [field]))
        let session = CollectionEditingSession(item)
        let invalid: [CollectionEdit] = [
            .rename(" "), .addField(.init(name: "No options", kind: .multipleChoice)),
            .addField(.init(name: "Duplicates", kind: .singleChoice, choices: [.init(name: "A"), .init(name: " a ")])),
            .changeField(.init(id: field.id, name: "Number", kind: .number)),
            .addRecord(.init(values: [field.id: .url("invalid address")])),
            .deleteRecord(UUID()), .deleteField(UUID()), .undo, .redo
        ]
        for edit in invalid {
            do {
                _ = try await session.committing(edit, to: store)
                XCTFail("Invalid mutation accepted")
            } catch is CollectionEditError {
            } catch is CollectionValidationError {}
        }
        let result = try await session.committing(.rename("Links"), to: store)
        let saved = try await store.load(id: item.id)
        XCTAssertEqual(saved, item)
        XCTAssertFalse(result.canUndo)
        XCTAssertFalse(result.canRedo)
    }

    func testLocalizedNumberDraftValidation() throws {
        XCTAssertEqual(try CollectionValue.numberInput("-4,5", locale: Locale(identifier: "de_DE")), .number(-4.5))
        XCTAssertEqual(try CollectionValue.numberInput(" 0 "), .number(0))
        XCTAssertEqual(try CollectionValue.numberInput("1.23e2"), .number(123))
        XCTAssertNil(try CollectionValue.numberInput(" "))
        for bad in ["NaN", "inf", "2kg", "=1+1", "1.2.3", "1e999", "1,345.00"] {
            XCTAssertThrowsError(try CollectionValue.numberInput(bad, locale: Locale(identifier: "en_US")))
        }
    }

    // CL-18, CL-19
    func testRecordDraftAndUndoPreserveEveryTypeAndDetectConcurrentChanges() async throws {
        let status = CollectionChoice(name: "A"), topic = CollectionChoice(name: "B")
        let fields: [CollectionField] = [
            .init(name: "Title", kind: .text), .init(name: "Number", kind: .number),
            .init(name: "Date", kind: .date), .init(name: "Check", kind: .checkbox),
            .init(name: "URL", kind: .url), .init(name: "Status", kind: .singleChoice, choices: [status]),
            .init(name: "Topics", kind: .multipleChoice, choices: [topic]), .init(name: "Related", kind: .relation)
        ]
        let values: [CollectionValue] = [
            .text("=1+1"), .number(0), .date(year: 2024, month: 2, day: 29), .checkbox(false),
            .url("https://example.org"), .singleChoice(status.id), .multipleChoice([topic.id]),
            .relation([.init(collectionID: UUID(), recordID: UUID())])
        ]
        let initial = try await store.create(VeritasCollection(name: "Example", fields: fields))
        let row = CollectionRecord(values: Dictionary(uniqueKeysWithValues: zip(fields.map(\.id), values)))
        var session = try await CollectionEditingSession(initial).committing(.addRecord(row), to: store)
        var draft = row
        draft.values[fields[0].id] = .text("")
        draft.values[fields[3].id] = nil
        let untouched = try await store.load(id: initial.id)
        XCTAssertEqual(untouched.records, [row])
        let stale = session
        session = try await session.committing(.changeRecord(draft), to: store)
        XCTAssertEqual(session.item.records, [draft])
        do {
            _ = try await stale.committing(.undo, to: store)
            XCTFail("Undo overwrote a newer edit")
        } catch CollectionStoreError.staleRevision {}
        session = try await session.committing(.undo, to: store)
        let fresh = try await store.load(id: initial.id)
        XCTAssertEqual(fresh.records, [row])
        XCTAssertEqual(fresh.revision, session.item.revision)
    }

    func testBoundedHistoryAndRedoBranch() async throws {
        let item = try await store.create(VeritasCollection(name: "0"))
        var session = CollectionEditingSession(item, limit: 2)
        for index in 1...4 { session = try await session.committing(.rename(String(index)), to: store) }
        for _ in 0..<2 { session = try await session.committing(.undo, to: store) }
        XCTAssertEqual(session.item.name, "2")
        XCTAssertFalse(session.canUndo)
        XCTAssertTrue(session.canRedo)
        let bounded = CollectionEditingSession(session.item, budget: 1024)
        do {
            _ = try await bounded.committing(.rename(String(repeating: "x", count: 2048)), to: store)
            XCTFail("Unrecoverable edit committed")
        } catch CollectionEditError.historyLimit {}
        session = try await session.committing(.redo, to: store)
        XCTAssertEqual(session.item.name, "3")
    }
}
