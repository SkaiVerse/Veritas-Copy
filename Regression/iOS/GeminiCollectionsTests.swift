import XCTest
import DocumentModel
@testable import Veritas

final class GeminiCollectionsTests: XCTestCase {
    func testE01CardFieldsSummaryIncludesHiddenCountAndZeroFalseValues() throws {
        let title = CollectionField(name: "Title", kind: .text)
        let count = CollectionField(name: "Count", kind: .number)
        let done = CollectionField(name: "Done", kind: .checkbox)
        let blank = CollectionField(name: "Empty", kind: .text)
        let note = CollectionField(name: "Note", kind: .text)
        let extra = CollectionField(name: "Extra", kind: .text)
        let fields = [title, count, done, blank, note, extra]
        let record = CollectionRecord(values: [
            title.id: .text("Roadmap"),
            count.id: .number(0),
            done.id: .checkbox(false),
            blank.id: .text("   "),
            note.id: .text("Phase 1"),
            extra.id: .text("Owner")
        ])

        let limited = DocsCardFields(fields, record: record, limit: 3)
        XCTAssertEqual(limited.title, "Roadmap")
        XCTAssertEqual(limited.shown.map(\.name), ["Count", "Done", "Note"])
        XCTAssertEqual(limited.hiddenCount, 1)
        let summary = limited.accessibilitySummary(record: record)
        let zero = try XCTUnwrap(count.display(.number(0)))
        let off = try XCTUnwrap(done.display(.checkbox(false)))
        XCTAssertTrue(summary.contains("Count, " + zero))
        XCTAssertTrue(summary.contains("Done, " + off))
        XCTAssertTrue(summary.contains("1 more field"))
        XCTAssertFalse(summary.contains("Empty"))

        let unlimited = DocsCardFields(fields, record: record, limit: nil)
        XCTAssertEqual(unlimited.hiddenCount, 0)
        XCTAssertFalse(unlimited.accessibilitySummary(record: record).contains("more field"))
    }

    @MainActor
    func testE01RecordCountLabelAndSelectionButtonTitleFallback() {
        XCTAssertEqual(DocsCollectionGallery.recordCountLabel(0), "0 records")
        XCTAssertEqual(DocsCollectionGallery.recordCountLabel(1), "1 record")
        XCTAssertEqual(DocsCollectionGallery.recordCountLabel(3), "3 records")

        XCTAssertEqual(DocsRecordSelectionButton.accessibilityLabel(selected: false, title: "Sprint Plan"), "Select Sprint Plan")
        XCTAssertEqual(DocsRecordSelectionButton.accessibilityLabel(selected: true, title: "Sprint Plan"), "Deselect Sprint Plan")
        XCTAssertEqual(DocsRecordSelectionButton.accessibilityLabel(selected: false, title: "   "), "Select record")
        XCTAssertEqual(DocsRecordSelectionButton.accessibilityLabel(selected: true, title: ""), "Deselect record")
    }

    func testE02CardDropRejectsStaleSortedAndNonLocalPositions() {
        let field = CollectionField(name: "Status", kind: .singleChoice, choices: [
            CollectionChoice(name: "Todo"), CollectionChoice(name: "Done")
        ])
        let recordA = CollectionRecord()
        let recordB = CollectionRecord()
        let view = CollectionSavedView(name: "Board", layout: .kanban)
        let collection = VeritasCollection(name: "Tasks", fields: [field], records: [recordA, recordB], views: [view])
        let todo = field.choices[0].id
        let done = field.choices[1].id

        let source = CollectionCardSource(item: collection, viewID: view.id, recordID: recordA.id, column: todo)
        let sameLaneOther = CollectionCardSource(item: collection, viewID: view.id, recordID: recordB.id, column: todo)
        let otherLane = CollectionCardSource(item: collection, viewID: view.id, recordID: recordB.id, column: done)
        let otherView = CollectionCardSource(item: collection, viewID: UUID(), recordID: recordB.id, column: done)
        let staleCollection = VeritasCollection(id: collection.id, name: collection.name, fields: collection.fields,
                                               records: collection.records, views: collection.views)
        XCTAssertNotEqual(staleCollection.revision, collection.revision)
        let staleTarget = CollectionCardSource(item: staleCollection, viewID: view.id, recordID: recordB.id, column: done)

        XCTAssertEqual(DocsCardDrop.resolve(source, target: sameLaneOther, local: true, sorted: false), .position)
        XCTAssertEqual(DocsCardDrop.resolve(source, target: sameLaneOther, local: true, sorted: true), .reject)
        XCTAssertEqual(DocsCardDrop.resolve(source, target: sameLaneOther, local: false, sorted: false), .reject)
        XCTAssertEqual(DocsCardDrop.resolve(source, target: source, local: true, sorted: false), .reject)
        XCTAssertEqual(DocsCardDrop.resolve(source, target: otherLane, local: false, sorted: true), .lane)
        XCTAssertEqual(DocsCardDrop.resolve(source, target: otherView, local: true, sorted: false), .reject)
        XCTAssertEqual(DocsCardDrop.resolve(source, target: staleTarget, local: true, sorted: false), .reject)
    }
}
