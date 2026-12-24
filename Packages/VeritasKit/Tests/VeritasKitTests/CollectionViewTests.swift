import XCTest
@testable import DocumentModel

final class CollectionViewTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: CollectionStore { CollectionStore(libraryRoot: root) }
    private let title = CollectionField(name: "Name", kind: .text)
    private let pages = CollectionField(name: "Pages", kind: .number)
    private let date = CollectionField(name: "Date", kind: .date)
    private let done = CollectionField(name: "Done", kind: .checkbox)
    private let url = CollectionField(name: "URL", kind: .url)
    private let link = CollectionField(name: "Related", kind: .relation)
    private let tags = CollectionField(name: "Tags", kind: .multipleChoice, choices: [.init(name: "Z"), .init(name: "A")])
    private let status = CollectionField(name: "Status", kind: .singleChoice, choices: [.init(name: "Z"), .init(name: "A")])

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private var leap: CollectionValue { .date(year: 2024, month: 2, day: 29) }

    private func fixture() -> VeritasCollection {
        let fields = [title, pages, date, done, url, link, tags, status]
        let rows: [CollectionRecord] = [
            .init(values: [title.id: .text("=Book"), pages.id: .number(-1.5), date.id: leap,
                           done.id: .checkbox(false), url.id: .url("https://example.org/Test"),
                           link.id: .relation([.init(collectionID: UUID(), recordID: UUID())]),
                           tags.id: .multipleChoice(tags.choices.reversed().map(\.id)),
                           status.id: .singleChoice(status.choices[0].id)]),
            .init(),
            .init(values: [title.id: .text(""), pages.id: .number(0), done.id: .checkbox(true),
                           tags.id: .multipleChoice([tags.choices[0].id]),
                           status.id: .singleChoice(status.choices[1].id)]),
            .init(values: [title.id: .text("alpha"), pages.id: .number(10),
                           date.id: .date(year: 2025, month: 1, day: 1)]),
            .init(values: [title.id: .text("Alpha"), pages.id: .number(10)])
        ]
        return VeritasCollection(name: "Books", fields: fields, records: rows)
    }

    private func settings() -> CollectionViewConfiguration {
        var c = CollectionViewConfiguration()
        c.filters = [.init(tags.id, .anyOf, .multipleChoice([tags.choices[0].id])),
                     .init(status.id, .equals, .singleChoice(status.choices[0].id))]
        c.mode = .any
        c.sorts = [.init(pages.id, ascending: false), .init(title.id)]
        c.grouping = .init(tags.id)
        c.presentation.order = [pages.id, title.id]
        c.presentation.hidden = [status.id]
        return c
    }

    private func indices(_ rules: [CollectionFilter], _ mode: CollectionFilterMode = .all,
                         sorts: [CollectionSort] = []) throws -> [Int] {
        var c = CollectionViewConfiguration()
        c.filters = rules
        c.mode = mode
        c.sorts = sorts
        return try CollectionViewEvaluator.evaluate(fixture(), configuration: c).groups.flatMap(\.rows).map(\.index)
    }

    // CL-21
    func testLegacyAndConfiguredCoding() throws {
        var item = fixture()
        let data = try JSONEncoder().encode(item)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("settings"))
        XCTAssertEqual(item.schemaVersion, 1)
        XCTAssertEqual(try JSONDecoder().decode(VeritasCollection.self, from: data), item)
        item.views[0].configuration = settings()
        XCTAssertEqual(item.schemaVersion, 2)
        let bytes = try JSONEncoder().encode(item)
        XCTAssertEqual(try JSONDecoder().decode(VeritasCollection.self, from: bytes), item)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [String: Any])
        for version in [1, 3] {
            object["schemaVersion"] = version
            let invalid = try JSONSerialization.data(withJSONObject: object)
            XCTAssertThrowsError(try JSONDecoder().decode(VeritasCollection.self, from: invalid))
        }
        item.views[0].configuration = .init()
        XCTAssertEqual(item.schemaVersion, 1)
    }

    // CL-25, CL-28
    func testLiteralTextLinksAndBlankLogic() throws {
        for (op, part) in [(CollectionFilter.Operation.startsWith, "=b"), (.endsWith, "OOK"),
                           (.contains, "Boo"), (.equals, "=book")] {
            XCTAssertEqual(try indices([.init(title.id, op, .text(part))]), [0])
        }
        XCTAssertEqual(try indices([.init(title.id, .excludes, .text("book"))]), [2,3,4])
        XCTAssertEqual(try indices([.init(title.id, .equals, .text(""))]), [2])
        XCTAssertEqual(try indices([.init(title.id, .isBlank)]), [1])
        XCTAssertEqual(try indices([.init(link.id, .isPresent)]), [0])
        XCTAssertEqual(try indices([.init(url.id, .endsWith, .text("/test"))]), [0])
        XCTAssertEqual(try indices([.init(url.id, .differs, .text("https://example.org/Test"))]), [])
        let rules: [CollectionFilter] = [.init(title.id, .isBlank), .init(url.id, .contains, .text("EXAMPLE"))]
        XCTAssertEqual(try indices(rules), [])
        XCTAssertEqual(try indices(rules, .any), [0,1])
        XCTAssertEqual(try indices([], .any), [0,1,2,3,4])
    }

    // CL-26
    func testScalarsAndInvalidRanges() throws {
        XCTAssertEqual(try indices([.init(date.id, .between, leap, through: leap)]), [0])
        XCTAssertEqual(try indices([.init(date.id, .greater, leap)]), [3])
        XCTAssertEqual(try indices([.init(done.id, .equals, .checkbox(false))]), [0])
        XCTAssertEqual(try indices([.init(pages.id, .lessOrEqual, .number(0))]), [0,2])
        XCTAssertEqual(try indices([.init(pages.id, .between, .number(-1.5), through: .number(0))]), [0,2])
        for bad: CollectionFilter in [.init(pages.id, .less, .number(.infinity)),
                                     .init(pages.id, .between, .number(1), through: .number(-1)),
                                     .init(date.id, .equals, .date(year: 2023, month: 2, day: 29)),
                                     .init(done.id, .greater, .checkbox(true)), .init(link.id, .equals),
                                     .init(UUID(), .isBlank), .init(title.id, .isPresent, .text("wrong"))] {
            XCTAssertThrowsError(try indices([bad]))
        }
    }

    // CL-27
    func testChoiceSets() throws {
        let both = CollectionValue.multipleChoice(tags.choices.map(\.id))
        XCTAssertEqual(try indices([.init(tags.id, .allOf, both)]), [0])
        XCTAssertEqual(try indices([.init(tags.id, .anyOf, both)]), [0,2])
        XCTAssertEqual(try indices([.init(tags.id, .noneOf, .multipleChoice([tags.choices[1].id]))]), [2])
        XCTAssertEqual(try indices([.init(status.id, .differs, .singleChoice(status.choices[0].id))]), [2])
        XCTAssertThrowsError(try indices([.init(status.id, .anyOf, both)]))
        XCTAssertThrowsError(try indices([.init(tags.id, .allOf, .multipleChoice([]))]))
    }

    // CL-29
    func testMultiSortPreservesTiesAndBlanks() throws {
        let first = CollectionSort(pages.id, ascending: false), second = CollectionSort(title.id)
        XCTAssertEqual(try indices([], sorts: [first, second]), [3,4,2,0,1])
        XCTAssertEqual(try indices([], sorts: [second, first]), [2,0,3,4,1])
        XCTAssertEqual(try indices([], sorts: [.init(status.id)]), [0,2,1,3,4])
        XCTAssertEqual(try indices([], sorts: [.init(tags.id)]), [2,0,1,3,4])
        XCTAssertEqual(try indices([], sorts: [.init(done.id, ascending: false)]), [2,0,1,3,4])
        XCTAssertThrowsError(try indices([], sorts: [first, first]))
        XCTAssertEqual(try indices([]), [0,1,2,3,4])
    }

    // CL-30 through CL-32
    func testGroupsAndIndependentPresentation() throws {
        let item = fixture(), original = item.records
        var c = settings()
        c.filters = []
        let result = try CollectionViewEvaluator.evaluate(item, configuration: c)
        XCTAssertEqual(result.count, 5)
        XCTAssertEqual(result.groups.map { $0.rows.map(\.index) }, [[2,0],[0],[3,4,1]])
        XCTAssertEqual(result.groups[0].rows.last?.id, result.groups[1].rows.first?.id)
        XCTAssertEqual(result.fields.map(\.id), [pages, title, date, done, url, link, tags].map(\.id))
        c.grouping?.ascending = false
        let reversed = try CollectionViewEvaluator.evaluate(item, configuration: c)
        XCTAssertEqual(reversed.groups.first?.id, .singleChoice(tags.choices[1].id))
        XCTAssertNil(reversed.groups.last?.id)
        for field in item.fields where field.kind != .relation {
            c.grouping = .init(field.id)
            let groups = try CollectionViewEvaluator.evaluate(item, configuration: c).groups
            XCTAssertEqual(Set(groups.flatMap(\.rows).map(\.id)), Set(original.map(\.id)))
        }
        c.presentation.hidden = Set(item.fields.map(\.id))
        XCTAssertThrowsError(try c.validate(fields: item.fields))
        XCTAssertEqual(item.records, original)
    }

    // CL-22 through CL-24, CL-35
    func testLifecycleHistoryAndMissingView() async throws {
        let base = try await store.create(fixture())
        var session = CollectionEditingSession(base)
        do {
            _ = try await session.committing(.deleteView(base.views[0].id), to: store)
            XCTFail("Lost final view")
        } catch CollectionViewError.lastView {}
        var view = CollectionSavedView(name: "Reading", configuration: settings())
        session = try await session.committing(.addView(view), to: store)
        let copy = CollectionSavedView(name: "Copy", configuration: view.configuration)
        session = try await session.committing(.addView(copy), to: store)
        let stale = session
        view.name = "Finished"
        view.configuration.filters = []
        session = try await session.committing(.changeView(view), to: store)
        let saved = try await store.load(id: base.id)
        XCTAssertEqual(saved.views, [base.views[0], view, copy])
        XCTAssertEqual(saved.records, base.records)
        do {
            _ = try await stale.committing(.undo, to: store)
            XCTFail("Stale undo")
        } catch CollectionStoreError.staleRevision {}
        let ref = CollectionReference(collectionID: base.id, viewID: view.id)
        session = try await session.committing(.deleteView(view.id), to: store)
        let missing = try await store.resolve(ref)
        XCTAssertEqual(missing, .missingView)
        session = try await session.committing(.undo, to: store)
        let restored = try await store.resolve(ref)
        XCTAssertEqual(restored, .available)
        XCTAssertEqual(session.item.views, saved.views)
        session = try await session.committing(.redo, to: store)
        XCTAssertEqual(session.item.views, [base.views[0], copy])
        session = try await session.committing(.undo, to: store)
        session = try await session.committing(.rename("Updated"), to: store)
        XCTAssertFalse(session.canRedo)
    }

    // CL-33
    func testSchemaReconciliationAndOptionGuard() async throws {
        var item = fixture()
        item.records = []
        item.views[0].configuration = settings()
        var session = CollectionEditingSession(try await store.create(item))
        var edited = tags
        edited.choices[0].name = "Renamed"
        session = try await session.committing(.changeField(edited), to: store)
        edited.choices.removeFirst()
        do {
            _ = try await session.committing(.changeField(edited), to: store)
            XCTFail("Removed filtered choice")
        } catch CollectionViewError.choiceInUse {}
        for field in [tags, pages, status] {
            session = try await session.committing(.deleteField(field.id), to: store)
            XCTAssertFalse(session.item.views[0].configuration.references(field.id))
        }
        for _ in 0..<3 { session = try await session.committing(.undo, to: store) }
        XCTAssertEqual(session.item.views, item.views)
        XCTAssertEqual(session.item.fields.first { $0.id == tags.id }?.choices.first?.name, "Renamed")
    }

    // CL-34, CL-36
    func testConfiguredDuplicationAndBackupConflict() async throws {
        var item = fixture()
        item.views[0].configuration = settings()
        item = try await store.create(item)
        let copy = try await store.duplicate(id: item.id, revision: item.revision, named: "Copy")
        XCTAssertNotEqual(copy.views[0].id, item.views[0].id)
        let config = copy.views[0].configuration
        XCTAssertEqual(config.grouping?.fieldID, copy.fields[6].id)
        XCTAssertEqual(config.filters[0].choiceIDs, [copy.fields[6].choices[0].id])
        XCTAssertEqual(config.presentation.hidden, [copy.fields[7].id])
        XCTAssertEqual(try CollectionViewEvaluator.evaluate(copy, configuration: config).count, 2)
        XCTAssertEqual(copy.records[0].values[copy.fields[5].id], item.records[0].values[link.id])
        let files = try store.legacyBackupFiles()
        var draft = item
        draft.views[0].configuration = .init()
        let changed = try await store.save(draft)
        XCTAssertEqual(store.restoreLegacyBackupFiles(files, policy: .keepLocal).kept, 2)
        XCTAssertEqual(store.restoreLegacyBackupFiles(files, policy: .keepNewer).kept, 2)
        XCTAssertEqual(store.restoreLegacyBackupFiles(files, policy: .overwriteLocal).restored, 2)
        let restored = try await store.load(id: item.id)
        XCTAssertEqual(restored.views, item.views)
        XCTAssertNotEqual(restored.revision, changed.revision)
    }

    // CL-38
    func testDenseEvaluationAndCancellation() async throws {
        var item = fixture()
        item.records = (0..<5000).map { CollectionRecord(values: [pages.id: .number(Double($0))]) }
        var c = CollectionViewConfiguration()
        c.sorts = [.init(pages.id, ascending: false)]
        let result = try CollectionViewEvaluator.evaluate(item, configuration: c)
        XCTAssertEqual(result.groups.first?.rows.first?.index, 4999)
        let task = Task { [item, c] in
            withUnsafeCurrentTask { $0?.cancel() }
            return try CollectionViewEvaluator.evaluate(item, configuration: c)
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled evaluation completed")
        } catch is CancellationError {}
    }
}
