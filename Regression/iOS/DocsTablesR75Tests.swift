import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class DocsTablesR75Tests: XCTestCase {
    func testR75FormulaRangeAndCellsEvaluate60And44AndLowercaseInsert() {
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 400, height: 120), rows: 2, columns: 4)
        table.updateCell(VeritasTableCell(row: 0, col: 0, text: "10"))
        table.updateCell(VeritasTableCell(row: 0, col: 1, text: "20"))
        table.updateCell(VeritasTableCell(row: 0, col: 2, text: "30"))
        table.updateCell(VeritasTableCell(row: 0, col: 3, text: "14"))

        var rangeCell = VeritasTableCell(row: 1, col: 0, text: "=SUM(A1:C1)")
        rangeCell.isFormula = true
        table.updateCell(rangeCell)
        var sparseCell = VeritasTableCell(row: 1, col: 1, text: "=SUM(A1,B1,D1)")
        sparseCell.isFormula = true
        table.updateCell(sparseCell)

        let calc = TableCalculation(table)
        XCTAssertEqual(calc.display(at: TableAddress(1, 0)), "60")
        XCTAssertEqual(calc.display(at: TableAddress(1, 1)), "44")

        // Case-insensitive completion guard in DocsFormulaBuffer.insert
        var buffer = DocsFormulaBuffer("=su")
        buffer.insert("SUM(", completing: "sum")
        XCTAssertEqual(buffer.source, "=SUM(")
    }

    func testR75AllThirteenCellSlashCommandsAndEdgeGuards() {
        let all = DocsCellSlashCommand.allCases
        XCTAssertEqual(all.map(\.code), ["C01", "C02", "C03", "C04", "C05", "C06", "C07", "C08", "C09", "C10", "C11", "C12", "C13"])

        let topLeft = DocsCellSlashState.filtered(query: "", row: 0, col: 0, rows: 1, columns: 1)
        let byCode = Dictionary(uniqueKeysWithValues: topLeft.map { ($0.command.code, $0) })
        XCTAssertEqual(byCode["C06"]?.isEnabled, false) // moveRowUp
        XCTAssertEqual(byCode["C07"]?.isEnabled, false) // moveRowDown
        XCTAssertEqual(byCode["C08"]?.isEnabled, false) // moveColumnLeft
        XCTAssertEqual(byCode["C09"]?.isEnabled, false) // moveColumnRight
        XCTAssertEqual(byCode["C10"]?.isEnabled, false) // deleteRow
        XCTAssertEqual(byCode["C11"]?.isEnabled, false) // deleteColumn
        XCTAssertEqual(byCode["C05"]?.isEnabled, true)  // insertFormula

        // Slash detection ignores formulas, fractions, and dates.
        XCTAssertNil(DocsCellSlashState.detect("=A1/B1", selection: NSRange(location: 6, length: 0)))
        XCTAssertNil(DocsCellSlashState.detect("1/2", selection: NSRange(location: 3, length: 0)))
        XCTAssertNil(DocsCellSlashState.detect("12/25/2026", selection: NSRange(location: 10, length: 0)))
    }

    func testR75CellSlashSuffixPreservedForFormulaSeedAndApplyTraitMaterializesSparse() throws {
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 300, height: 120), rows: 2, columns: 2)
        let cell = VeritasTableCell(row: 0, col: 0, text: "/ins =1+2")
        table.updateCell(cell)
        let state = try XCTUnwrap(DocsCellSlashState.detect("/ins =1+2", selection: NSRange(location: 4, length: 0)))
        let stripped = DocsCellSlashState.strippedText(cell.text, state: state).trimmingCharacters(in: .whitespaces)
        XCTAssertEqual(stripped, "=1+2")

        let range = VeritasTableCellRange(tableID: table.id, anchorRow: 0, anchorCol: 0, extentRow: 0, extentCol: 1)
        table.applyDocsTrait(\.isBold, value: true, range: range)
        XCTAssertTrue(table.cell(row: 0, col: 0).isBold)
        XCTAssertTrue(table.cell(row: 0, col: 1).isBold)
    }

    func testR75SummaryFooterDoesNotAlterDataDimensionsOrFormulaRefs() {
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 300, height: 120), rows: 2, columns: 2)
        table.updateCell(VeritasTableCell(row: 0, col: 0, text: "10"))
        table.updateCell(VeritasTableCell(row: 1, col: 0, text: "20"))
        table.setDocsColumnSummary(.sum, column: 0)
        XCTAssertTrue(table.hasDocsSummaryFooter)
        XCTAssertEqual(table.rows, 2)
        XCTAssertEqual(table.columns, 2)
        XCTAssertEqual(table.docsColumnSummary(forColumn: 0)?.formatted, "30")
    }
}
