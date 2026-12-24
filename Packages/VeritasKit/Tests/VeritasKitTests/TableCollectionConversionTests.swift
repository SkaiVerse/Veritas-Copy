import XCTest
import DocumentModel

final class TableCollectionConversionTests: XCTestCase {
    private func grid(_ rows: [[String]]) -> VeritasTableObject {
        var table = VeritasTableObject(rect: RectD(x: 3, y: 4, width: 200, height: 120),
                                       rows: rows.count, columns: rows[0].count,
                                       placement: .anchored, anchorCharIndex: 8)
        for i in table.cells.indices {
            let cell = table.cells[i]
            table.cells[i].text = rows[cell.row][cell.col]
        }
        return table
    }

    func testHeadersAndConservativeTypes() throws {
        let table = grid([["Code", "Due", "Active", "Score"], ["0002", "2024-02-29", "true", "1.5"]])
        XCTAssertTrue(TableCollectionConversion.suggestsHeader(table))
        let plan = try TableCollectionConversion(table, header: true)
        XCTAssertEqual(plan.columns.map(\.kind), [.text, .date, .checkbox, .number])
        var mapping = plan.columns
        mapping[0].kind = .date
        XCTAssertThrowsError(try plan.makeCollection(name: "Bad", mapping: mapping))
        let duplicate = grid([["x", "X", ""], ["1", "2", "3"]])
        XCTAssertFalse(TableCollectionConversion.suggestsHeader(duplicate))
        XCTAssertEqual(try TableCollectionConversion(duplicate, header: true).columns.map(\.name),
                       ["x", "X 2", "Column 3"])
    }

    func testChoicesUseLocalIDsAndKeepBlanks() throws {
        let plan = try TableCollectionConversion(grid([["A", "x, y, X"], [" a ", "y"], ["", ""]]), header: false)
        var mapping = plan.columns
        mapping[0].kind = .singleChoice
        mapping[1].kind = .multipleChoice
        let item = try plan.makeCollection(name: "Tags", mapping: mapping)
        let one = item.fields[0], many = item.fields[1]
        XCTAssertEqual(one.choices.map(\.name), ["A"])
        XCTAssertEqual(many.choices.map(\.name), ["x", "y"])
        XCTAssertEqual(item.records[1].values[one.id], .singleChoice(try XCTUnwrap(one.choices.first).id))
        XCTAssertEqual(item.records[0].values[many.id], .multipleChoice(many.choices.map(\.id)))
        XCTAssertTrue(item.records[2].values.isEmpty)
        XCTAssertEqual(try JSONDecoder().decode(VeritasCollection.self, from: JSONEncoder().encode(item)), item)
        let bad = try TableCollectionConversion(grid([["a", "x,,y"]]), header: false)
        XCTAssertThrowsError(try bad.makeCollection(name: "Bad", mapping: mapping))
    }

    func testFormulaResultsStayInertAndOriginalIsProtected() throws {
        var table = grid([["=2+3", "=1/0", "=1+2"]])
        table.cells[0].isFormula = true
        table.cells[1].isFormula = true
        let plan = try TableCollectionConversion(table, header: false)
        let item = try plan.makeCollection(name: "Numbers", mapping: plan.columns)
        XCTAssertEqual(plan.errorCount, 1)
        XCTAssertEqual(item.records[0].values[item.fields[0].id], .number(5))
        XCTAssertEqual(item.records[0].values[item.fields[1].id], .text("#DIV/0!"))
        XCTAssertEqual(item.records[0].values[item.fields[2].id], .text("=1+2"))
        var note = VeritasDocument(layoutMode: .whiteboard)
        note.tables = [table]
        XCTAssertThrowsError(try TableCollectionSource(note: note, table: table).replacingTable(in: note, with: item))
        XCTAssertEqual(note.tables, [table])
    }

    func testReplacementGuardsAndPlacementAcrossLayouts() throws {
        let table = grid([["value"]])
        let plan = try TableCollectionConversion(table, header: false)
        let item = try plan.makeCollection(name: "Converted", mapping: plan.columns)
        for mode in CanvasLayoutMode.allCases {
            var note = VeritasDocument(layoutMode: mode)
            note.tables = [table]
            let source = TableCollectionSource(note: note, table: table)
            let copy = try source.replacingTable(in: note, with: item)
            XCTAssertTrue(copy.tables.isEmpty)
            XCTAssertEqual(copy.collectionReferences.first?.collectionID, item.id)
            XCTAssertEqual(copy.collectionReferences.first?.placement, source.placement)
            if mode == .textDocument { XCTAssertEqual(source.placement?.textIndex, 8) }
            note.tables[0].cells[0].text = "edited"
            XCTAssertThrowsError(try source.replacingTable(in: note, with: item))
        }
    }
}
