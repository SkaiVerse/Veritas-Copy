import XCTest
import Foundation
import DocumentModel

final class TableStabilityTests: XCTestCase {
    private func table() -> VeritasTableObject {
        var grid = VeritasTableObject(rect: RectD(x: 10, y: 20, width: 300, height: 120), rows: 3, columns: 3)
        grid.cells[0].text = "Item"
        grid.cells[1].text = "Price"
        grid.cells[3].text = "Book"
        grid.cells[4].text = "12"
        grid.cells[7].text = "10"
        return grid
    }

    private func importFormula(_ expression: String, cached: String? = nil) -> VeritasTableCell {
        var cell = VeritasTableCell(row: 1, col: 2)
        cell.importSpreadsheetFormula(expression, worksheet: "Data", worksheetRow: 29,
                                      localRows: [0: 0, 29: 1, 30: 2], columns: 3, cachedValue: cached)
        return cell
    }

    func testLiveSourceAndOriginalCacheAcrossLayouts() throws {
        var grid = table()
        let formula = importFormula("SUM(B30:B31)", cached: "999")
        XCTAssertEqual(formula.text, "=SUM(B2:B3)")
        XCTAssertEqual(formula.spreadsheetFormula?.source, "=SUM(B30:B31)")
        XCTAssertEqual(formula.spreadsheetFormula?.address, "C30")
        grid.updateCell(formula)
        grid.setNumberFormat(TableNumberFormat(.number)) { _, col in col == 2 }
        grid.moveColumn(from: 1, to: 0)
        let updated = grid.cell(row: 1, col: 2)
        XCTAssertEqual(updated.text, "=SUM(A2:A3)")
        XCTAssertEqual(updated.spreadsheetFormula, formula.spreadsheetFormula)
        for mode in CanvasLayoutMode.allCases {
            let doc = VeritasDocument(layoutMode: mode, tables: [grid])
            let restored = try JSONDecoder().decode(VeritasDocument.self, from: JSONEncoder().encode(doc))
            XCTAssertEqual(restored.tables, [grid])
            let result = TableCalculation(restored.tables[0], locale: Locale(identifier: "en_US"))
            XCTAssertEqual(result.display(updated), "22.00")
        }
    }

    func testUnsupportedFormulaCannotBeReinterpretedAfterMoveCopyOrReset() {
        for source in ["A2+1", "SUM(A1:A31)", "D30", "Sheet2!A1", "$B$30", "SUM(LEFT)",
                       "WEBSERVICE(\"https://example.invalid\")", "IF(A30,1,0)", "A30+", ""] {
            var grid = table()
            let formula = importFormula(source, cached: "17")
            XCTAssertTrue(formula.hasUnsupportedFormula, source)
            grid.updateCell(formula)
            grid.clearFormatting { _,_ in true }
            grid.moveColumn(from: 0, to: 1)
            let copy = TableCellCopy([grid.cell(row: 1, col: 2)], origin: TableAddress(1,2))
            XCTAssertTrue(copy.paste(into: &grid, at: TableAddress(2,2)))
            let pasted = grid.cell(row: 2, col: 2)
            XCTAssertEqual(pasted.text, formula.text)
            XCTAssertEqual(pasted.spreadsheetFormula, formula.spreadsheetFormula)
            let result = TableCalculation(grid)
            XCTAssertEqual(result.value(at: TableAddress(2,2)), .error(.unsupported))
            XCTAssertEqual(result.display(pasted), "#UNSUPPORTED! (cached: 17)")
        }
    }

    func testEditingReplacesCacheAndInvalidatesDependents() {
        var grid = table()
        let formula = importFormula("B2+1", cached: "40")
        grid.updateCell(formula)
        grid.cells[8].isFormula = true
        grid.cells[8].text = "=C2*2"
        let before = TableCalculation(grid)
        XCTAssertEqual(before.value(at: TableAddress(2,2)), .error(.unsupported))
        let draft = TableFormulaDraft(documentID: UUID(), table: grid, cell: formula)
        XCTAssertEqual(draft.editedCell(formula.text), formula)
        let edited = draft.editedCell("=B2+2")
        XCTAssertNil(edited.spreadsheetFormula)
        grid.updateCell(edited)
        XCTAssertEqual(TableCalculation(grid, previous: before).value(at: TableAddress(2,2)), .number(28))
        var cleared = formula
        cleared.isFormula = nil
        cleared.text = ""
        XCTAssertNil(cleared.spreadsheetFormula)
        XCTAssertNil(draft.editedCell("Plain").spreadsheetFormula)
    }

    func testTransformRejectsUnchangedInvalidStaleOrLockedGestures() {
        let grid = table()
        let doc = VeritasDocument(tables: [grid])
        var draft = TableTransformDraft(documentID: doc.id, table: grid)
        XCTAssertFalse(draft.canCommit(in: doc))
        draft.rect.x += 35
        XCTAssertTrue(draft.canCommit(in: doc))
        XCTAssertEqual(doc.tables, [grid])
        XCTAssertFalse(draft.canCommit(in: VeritasDocument(tables: [grid])))
        var live = doc
        live.tables[0].isLocked = true
        XCTAssertFalse(draft.canCommit(in: live))
        live = doc
        live.tables[0].moveRow(from: 1, to: 2)
        XCTAssertFalse(draft.canCommit(in: live))
        live.tables = []
        XCTAssertFalse(draft.canCommit(in: live))
        draft.rect.width = .infinity
        XCTAssertFalse(draft.canCommit(in: doc))
    }

    func testFieldIdentityAndLookupAfterStructuralEdits() {
        var grid = table()
        let before = grid.cell(row: 1, col: 1)
        XCTAssertTrue(grid.canEditCell(before))
        grid.moveRow(from: 1, to: 2)
        XCTAssertFalse(grid.canEditCell(before))
        var moved = grid.cell(row: 2, col: 1)
        XCTAssertEqual(moved.id, before.id)
        moved.text = "34"
        grid.updateCell(moved)
        XCTAssertEqual(grid.cell(row: 2, col: 1), moved)
        grid.removeRow(at: 2)
        XCTAssertFalse(grid.canEditCell(moved))
        grid.isLocked = true
        XCTAssertFalse(grid.canEditCell(grid.cells[0]))
        var sparse = VeritasTableObject(rect: .zero, rows: 3, columns: 4, cells: [])
        var newCell = sparse.cell(row: 2, col: 3)
        XCTAssertTrue(sparse.canEditCell(newCell))
        newCell.text = "New"
        sparse.updateCell(newCell)
        XCTAssertEqual(sparse.cells, [newCell])
    }

    func testAccessibilityDescribesVisibleValuesHeadersErrorsAndLocks() {
        var grid = table()
        grid.setHeaders(row: true, column: true)
        grid.setNumberFormat(TableNumberFormat(.currency, currencyCode: "USD")) { _, col in col == 1 }
        let formula = importFormula("1/0")
        grid.updateCell(formula)
        grid.isLocked = true
        let result = TableCalculation(grid, locale: Locale(identifier: "en_US"))
        let cell = grid.cells[4]
        XCTAssertEqual(grid.accessibleCellLabel(cell, calculation: result),
                       "B2, Row 2 of 3, Column 2 of 3, Price, Book, Locked")
        XCTAssertTrue(grid.accessibleCellLabel(grid.cells[0], calculation: result).contains("Header"))
        XCTAssertEqual(grid.accessibleCellValue(cell, displayed: result.display(cell)), "USD, $12.00")
        XCTAssertEqual(grid.accessibleCellValue(grid.cells[8], displayed: ""), "Blank")
        XCTAssertTrue(grid.accessibleCellValue(formula, displayed: result.display(formula)).contains("Division by zero"))
    }
}
