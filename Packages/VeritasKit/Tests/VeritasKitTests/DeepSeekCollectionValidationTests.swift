import XCTest
@testable import DocumentModel

final class DeepSeekCollectionValidationTests: XCTestCase {
    private func assertInvalidFields(_ body: () throws -> Void,
                                     file: StaticString = #filePath, line: UInt = #line) {
        do {
            try body()
            XCTFail("Expected invalidFields", file: file, line: line)
        } catch CollectionViewError.invalidFields {
        } catch {
            XCTFail("Expected invalidFields, got \(error)", file: file, line: line)
        }
    }

    func testLegacyHideUnassignedLaneRemainsReadableAndBoardVisibilityStaysValid() throws {
        let ready = CollectionChoice(name: "Ready")
        let done = CollectionChoice(name: "Done")
        let status = CollectionField(name: "Status", kind: .singleChoice, choices: [ready, done])
        let label = CollectionField(name: "Label", kind: .text)
        var legacy = CollectionViewConfiguration()
        legacy.docsHideUnassignedLane = true
        XCTAssertNoThrow(try legacy.validate(fields: [status]))
        var textGrouping = CollectionViewConfiguration()
        textGrouping.grouping = CollectionSort(label.id)
        textGrouping.docsHideUnassignedLane = true
        XCTAssertNoThrow(try textGrouping.validate(fields: [label]))

        let records = [CollectionRecord(values: [status.id: .singleChoice(ready.id)]), CollectionRecord()]
        let legacyItem = VeritasCollection(name: "Legacy", fields: [status], records: records,
                                           views: [CollectionSavedView(configuration: legacy)])
        let decoded = try JSONDecoder().decode(VeritasCollection.self,
                                               from: JSONEncoder().encode(legacyItem))
        XCTAssertEqual(decoded.views[0].configuration.docsHideUnassignedLane, true)
        let tableResult = try CollectionViewEvaluator.evaluate(decoded, view: decoded.views[0])
        XCTAssertEqual(tableResult.groups.map { $0.rows.count }, [2])

        var board = CollectionViewConfiguration()
        board.grouping = CollectionSort(status.id)
        board.docsHideUnassignedLane = true
        let boardView = CollectionSavedView(name: "Board", layout: .kanban, configuration: board)
        let boardItem = VeritasCollection(name: "Board", fields: [status], records: records, views: [boardView])
        try boardItem.validate()
        let boardResult = try CollectionViewEvaluator.evaluate(boardItem, view: boardView)
        let visible = boardResult.visibleGroups(in: boardView)
        XCTAssertEqual(visible.flatMap(\.rows).count, 1)
        XCTAssertFalse(visible.contains { $0.id == nil })

        var manual = CollectionViewConfiguration()
        manual.docsManualLaneOrder = [ready.id]
        assertInvalidFields { try manual.validate(fields: [status]) }
        var hidden = CollectionViewConfiguration()
        hidden.docsHiddenLanes = [done.id]
        assertInvalidFields { try hidden.validate(fields: [status]) }
    }
}
