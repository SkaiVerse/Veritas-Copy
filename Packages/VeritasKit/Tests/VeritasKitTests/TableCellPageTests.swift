import Foundation
import XCTest
import DocumentModel

final class TableCellPageTests: XCTestCase {
    private func grid() -> VeritasTableObject {
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 320, height: 140), rows: 3, columns: 3)
        for (i, value) in ["42", "8", "=SUM(A1:B1)", "=COUNTA(A1:B1)", "=A1", "=SUM(B2)"].enumerated() {
            var cell = table.cells[i]
            cell.text = value
            if i > 1 { cell.isFormula = true }
            table.updateCell(cell)
        }
        return table
    }

    func testPageTitleIsLiteralIncludingNumericAndFormulaLookingNames() {
        var table = grid()
        let plain = TableCalculation(table)
        XCTAssertEqual(plain.display(at: .init(0, 2)), "50")
        table.cells[0].docsPageID = UUID()
        let linked = TableCalculation(table, previous: plain)
        XCTAssertEqual(linked.display(at: .init(0, 2)), "8")
        XCTAssertEqual(linked.display(at: .init(1, 0)), "2")
        XCTAssertEqual(linked.display(at: .init(1, 1)), "42")
        XCTAssertEqual(linked.display(at: .init(1, 2)), "0")
        table.cells[0].text = "=1+1"
        let renamed = TableCalculation(table, previous: linked)
        XCTAssertEqual(renamed.display(at: .init(1, 1)), "=1+1")
        XCTAssertEqual(renamed.display(at: .init(0, 2)), "8")
        XCTAssertEqual(renamed.display(at: .init(1, 0)), "2")
    }

    func testPageCellDropsImportedFormulaMetadataBeforeAndAfterReopen() throws {
        var table = grid()
        var cell = table.cell(row: 0, col: 0)
        cell.importSpreadsheetFormula("SUM(B1)", worksheet: "Data", worksheetRow: 0,
                                      localRows: [0: 0], columns: 3, cachedValue: "8")
        XCTAssertEqual(cell.spreadsheetFormula?.cachedValue, "8")
        XCTAssertEqual(cell.isFormula, true)

        let page = UUID()
        cell.docsPageID = page
        cell.text = "=1+1"
        cell.isFormula = nil
        XCTAssertNil(cell.spreadsheetFormula)
        table.updateCell(cell)

        let reopened = try JSONDecoder().decode(VeritasTableObject.self, from: JSONEncoder().encode(table))
        let linked = reopened.cell(row: 0, col: 0)
        XCTAssertEqual(linked.id, cell.id)
        XCTAssertEqual(linked.docsPageID, page)
        XCTAssertNil(linked.isFormula)
        XCTAssertNil(linked.spreadsheetFormula)
        let calculation = TableCalculation(reopened)
        XCTAssertEqual(calculation.display(at: .init(1, 1)), "=1+1")
        XCTAssertEqual(calculation.display(at: .init(0, 2)), "8")
    }

    func testOptionalIdentitySurvivesCodingSortingAndStyleReset() throws {
        var table = grid()
        let old = try JSONEncoder().encode(table)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("docsPageID"))
        XCTAssertEqual(try JSONDecoder().decode(VeritasTableObject.self, from: old), table)
        let stale = table.cells[0]
        let page = UUID()
        table.cells[0].docsPageID = page
        XCTAssertFalse(table.canEditCell(stale))
        let note = VeritasDocument(layoutMode: .textDocument, tables: [table])
        XCTAssertFalse(TableFormulaDraft(documentID: note.id, table: table, cell: table.cells[0]).matches(note))
        table.clearFormatting { _, _ in true }
        table.moveColumn(from: 0, to: 1)
        table.moveRow(from: 0, to: 2)
        table.sortRows(byColumn: 0, ascending: false, keepingFirstRow: false)
        let saved = try JSONDecoder().decode(VeritasTableObject.self, from: JSONEncoder().encode(table))
        let moved = try XCTUnwrap(saved.cells.first { $0.id == stale.id })
        XCTAssertEqual(moved.docsPageID, page)
        XCTAssertEqual(moved.col, 1)
        XCTAssertEqual(moved.text, "42")
        XCTAssertEqual(saved.cells.filter { $0.docsPageID != nil }.count, 1)
    }
}
