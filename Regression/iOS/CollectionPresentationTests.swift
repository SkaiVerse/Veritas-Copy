import XCTest
import DocumentModel
@testable import Veritas

/// Runs both in the hosted app and against the same Foundation-only presentation code on Linux.
final class CollectionPresentationTests: XCTestCase {
    // CL-22, CL-23, CL-24
    func testSelectionAndDraftIdentity() throws {
        var item = VeritasCollection(name: "Books")
        var selection = CollectionTableSelection()
        let original = item.views[0]
        selection.select(nil, in: item)
        XCTAssertFalse(selection.missing)
        XCTAssertEqual(selection.selectedID, original.id)
        var copy = CollectionViewDraft(.duplicate, current: original, item: item)
        XCTAssertNotEqual(copy.view.id, original.id)
        copy.view.configuration.mode = .any
        XCTAssertEqual(original.configuration.mode, .all)
        guard case .addView(let added) = copy.edit() else { return XCTFail("Expected new view") }
        item.views.append(added)
        selection.select(added.id, in: item)
        XCTAssertEqual(selection.selectedID, added.id)
        var rename = CollectionViewDraft(.rename, current: added, item: item)
        rename.view.name = "Later"
        guard case .changeView(let changed) = rename.edit() else { return XCTFail("Expected same view") }
        XCTAssertEqual(changed.id, added.id)
        XCTAssertEqual(changed.configuration, added.configuration)
        item.views.removeLast()
        selection.select(added.id, in: item)
        XCTAssertTrue(selection.missing)
        XCTAssertEqual(selection.selectedID, original.id)
        XCTAssertEqual(item.views, [original])
    }

    // CL-25 through CL-28
    func testFilterDraftRoundTripAndValidation() throws {
        let date = CollectionField(name: "Day", kind: .date)
        let price = CollectionField(name: "Price", kind: .number)
        let tags = CollectionField(name: "Tags", kind: .multipleChoice, choices: [.init(name: "B"), .init(name: "A")])
        let checked = CollectionField(name: "Read", kind: .checkbox)
        let url = CollectionField(name: "Source", kind: .url)
        let relation = CollectionField(name: "Links", kind: .relation)
        let examples: [(CollectionField, CollectionFilter)] = [
            (date, .init(date.id, .between, .date(year: 2024, month: 2, day: 29),
                         through: .date(year: 2024, month: 3, day: 1))),
            (price, .init(price.id, .greater, .number(-0.45))),
            (tags, .init(tags.id, .allOf, .multipleChoice(tags.choices.map(\.id)))),
            (checked, .init(checked.id, .equals, .checkbox(false))),
            (url, .init(url.id, .endsWith, .text(".org"))),
            (relation, .init(relation.id, .isBlank))
        ]
        for (field, rule) in examples {
            let draft = CollectionFilterDraft(field: field, index: 2, rule: rule)
            XCTAssertEqual(try draft.rule(for: field), rule)
        }
        var draft = CollectionFilterDraft(field: date)
        draft.lower = "2023-02-29"
        XCTAssertThrowsError(try draft.rule(for: date))
        draft.lower = "2024-02-29"
        draft.operation = .between
        draft.upper = "2024-02-01"
        XCTAssertThrowsError(try draft.rule(for: date))
        draft.operation = .isBlank
        XCTAssertEqual(try draft.rule(for: date), .init(date.id, .isBlank))
        XCTAssertThrowsError(try draft.rule(for: url))
    }

    // CL-29, CL-32, CL-37
    func testMoveControlsRespectEdgesAndLeaveStoredFieldsUntouched() {
        let a = CollectionField(name: "A", kind: .text), b = CollectionField(name: "B", kind: .number)
        let item = VeritasCollection(name: "Test", fields: [a,b])
        var draft = CollectionViewDraft(.options, current: item.views[0], item: item)
        draft.view.configuration.sorts = [.init(a.id), .init(b.id, ascending: false)]
        for offset in [-1, 1, 1] {
            draft.moveField(a.id, by: offset, fields: item.fields)
            draft.moveSort(a.id, by: offset)
        }
        XCTAssertEqual(draft.view.configuration.presentation.order, [b.id,a.id])
        XCTAssertEqual(draft.view.configuration.sorts, [.init(b.id, ascending: false), .init(a.id)])
        XCTAssertEqual(item.views[0].configuration, .init())
        XCTAssertEqual(item.fields, [a,b])
    }

    // CL-30, CL-31, CL-38
    func testFilteredSaveFeedbackAndSnapshotKeys() async throws {
        let tags = CollectionField(name: "Tags", kind: .multipleChoice, choices: [.init(name: "B"), .init(name: "A")])
        let first = CollectionRecord(values: [tags.id: .multipleChoice(tags.choices.map(\.id))])
        let second = CollectionRecord()
        let item = VeritasCollection(name: "Tags", fields: [tags], records: [first,second])
        var view = item.views[0]
        view.configuration.grouping = .init(tags.id)
        view.configuration.filters = [.init(tags.id, .isPresent)]
        let visible = try await CollectionTablePresentation.make(item, view: view, savedRecord: first.id)
        let hidden = try await CollectionTablePresentation.make(item, view: view, savedRecord: second.id)
        XCTAssertFalse(visible.filteredOut)
        XCTAssertTrue(hidden.filteredOut)
        XCTAssertEqual(visible.result.count, 1)
        XCTAssertEqual(visible.result.groups.count, 2)
        XCTAssertEqual(visible.key, .init(item, view))
        XCTAssertNotEqual(visible.key, .init(item, item.views[0]))
        XCTAssertNotEqual(visible.key, .init(item, .init(configuration: view.configuration)))
        let newSnapshot = VeritasCollection(id: item.id, name: "Updated", fields: [tags], views: [view])
        XCTAssertNotEqual(visible.key, .init(newSnapshot, view))
    }

    // CL-40, CL-41, CL-42, CL-46, CL-50
    func testLayoutDraftAndUniqueRecordNavigation() async throws {
        let first = CollectionChoice(name: "First"), last = CollectionChoice(name: "Last")
        let tags = CollectionField(name: "Status", kind: .multipleChoice, choices: [first,last])
        let rank = CollectionField(name: "Rank", kind: .number)
        let a = CollectionRecord(values: [tags.id: .multipleChoice([last.id, first.id]), rank.id: .number(3)])
        let b = CollectionRecord(values: [tags.id: .multipleChoice([first.id]), rank.id: .number(2)])
        let c = CollectionRecord(values: [rank.id: .number(1)], pageText: "Unassigned")
        let hidden = CollectionRecord()
        let item = VeritasCollection(name: "Work", fields: [tags,rank], records: [a,b,c,hidden])
        var draft = CollectionViewDraft(.options, current: item.views[0], item: item)
        draft.setLayout(.kanban, fields: [rank])
        XCTAssertEqual(draft.view.layout, .table)
        draft.view.configuration.filters = [.init(rank.id, .isPresent)]
        draft.view.configuration.sorts = [.init(rank.id)]
        draft.setLayout(.kanban, fields: item.fields)
        XCTAssertEqual(draft.view.configuration.grouping?.fieldID, tags.id)
        let board = try await CollectionTablePresentation.make(item, view: draft.view, savedRecord: nil)
        XCTAssertEqual(board.pageOrder.map(\.id), [b.id,a.id,c.id])
        let page = try XCTUnwrap(CollectionRecordPage(item: item, record: c, snapshot: board))
        XCTAssertEqual(page.initialPosition, 2)
        XCTAssertFalse(page.hasEdits(c, at: 2, numberText: [:]))
        XCTAssertTrue(page.hasEdits(c, at: 2, numberText: [rank.id: "invalid"]))
        var changed = c
        changed.pageText = "Draft"
        XCTAssertTrue(page.hasEdits(changed, at: 2, numberText: [:]))
        XCTAssertNil(CollectionRecordPage(item: item, record: changed, snapshot: board))
        let new = CollectionRecordPage(item: item, new: c)
        XCTAssertFalse(new.hasEdits(c, at: 0, numberText: [:]))
        XCTAssertTrue(new.hasEdits(changed, at: 0, numberText: [:]))
        XCTAssertEqual(page.record(at: 2)?.pageText, "Unassigned")
        XCTAssertEqual(page.record(at: 0), b)
        XCTAssertNil(page.record(at: -1))
        XCTAssertNil(page.record(at: 3))
        XCTAssertNil(CollectionRecordPage(item: item, record: hidden, snapshot: board))
        let other = VeritasCollection(id: item.id, name: "Newer", fields: item.fields, records: item.records)
        XCTAssertNil(CollectionRecordPage(item: other, record: a, snapshot: board))
        let copy = CollectionViewDraft(.duplicate, current: draft.view, item: item)
        XCTAssertEqual(copy.view.layout, .kanban)
        draft.setLayout(.gallery, fields: item.fields)
        let gallery = try await CollectionTablePresentation.make(item, view: draft.view, savedRecord: nil)
        XCTAssertNotEqual(board.key, gallery.key)
        XCTAssertEqual(board.pageOrder.map(\.id), gallery.pageOrder.map(\.id))
        XCTAssertEqual(item.views[0].layout, .table)
    }
}
