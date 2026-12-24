import Foundation
import XCTest
import FileParsers
import DocumentModel
@testable import Veritas

final class WorkbookTests: XCTestCase {
    private func fixture() throws -> ParsedWorkbook {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "Workbook", withExtension: "xlsx"))
        return try XLSXParser.parse(Data(contentsOf: file))
    }

    func testUnsupportedSheetSizeDoesNotReturnAPartialWorkbook() throws {
        let file = try XCTUnwrap(Bundle.module.url(forResource: "Oversize", withExtension: "xlsx"))
        XCTAssertThrowsError(try XLSXParser.parse(Data(contentsOf: file))) { error in
            guard case FileParseError.fileTooLarge = error else {
                return XCTFail("Expected a visible size error, received \(error)")
            }
        }
    }

    func testWorkbookKeepsMissingCacheSeparateFromFormulaIntent() throws {
        let workbook = try fixture()
        XCTAssertEqual(workbook.sheets.map(\.name), ["Sparse", "Paged", "Single"])
        let sheet = workbook.sheets[0]
        XCTAssertEqual(sheet.rows.count, 4)
        XCTAssertEqual(sheet.rows[2], Array(repeating: "", count: 7))
        XCTAssertNil(sheet.formulas[0])
        XCTAssertEqual(sheet.formulas[1]?[3]?.expression, "B2*C2")
        XCTAssertEqual(sheet.formulas[1]?[3]?.cachedValue, "30")
        XCTAssertNil(sheet.formulas[1]?[4]?.cachedValue)
        XCTAssertNil(sheet.formulas[3]?[3]?.cachedValue)
        XCTAssertEqual(sheet.formulas[3]?[4]?.cachedValue, "#DIV/0!")
        XCTAssertEqual(sheet.formulas[3]?[2]?.sharedIndex, "1")
        XCTAssertThrowsError(try SpreadsheetTableImporter.document(from: workbook, title: "Cancel",
                                                                    subjectId: nil, shouldCancel: { true }))
    }

    func testRealXLSXRecalculationAndArchiveRoundTrip() throws {
        let doc = try SpreadsheetTableImporter.document(from: fixture(), title: "Workbook", subjectId: nil)
        XCTAssertEqual(doc.pages.count, 4)
        XCTAssertEqual(doc.tables.map(\.pageIndex), [0,1,2,3])
        XCTAssertEqual(doc.tables.map(\.rows), [4,29,3,1])
        let restored = try JSONDecoder().decode(VeritasDocument.self, from: JSONEncoder().encode(doc))
        XCTAssertEqual(restored.tables, doc.tables)
        var table = restored.tables[0]
        let calc = TableCalculation(table)
        XCTAssertEqual(calc.display(at: TableAddress(0,0)), "=B2*C2")
        XCTAssertEqual(calc.display(at: TableAddress(0,1)), "=1+2")
        XCTAssertEqual(calc.display(at: TableAddress(1,3)), "30")
        XCTAssertEqual(calc.display(at: TableAddress(1,4)), "30")
        XCTAssertEqual(calc.display(at: TableAddress(1,5)), "Hi")
        XCTAssertEqual(calc.display(at: TableAddress(1,6)), "#UNSUPPORTED! (cached: 19)")
        XCTAssertEqual(calc.display(at: TableAddress(3,0)), "60")
        XCTAssertEqual(calc.value(at: TableAddress(3,1)), .error(.unsupported))
        XCTAssertEqual(calc.display(at: TableAddress(3,2)), "#UNSUPPORTED! (cached: 21)")
        XCTAssertEqual(calc.display(at: TableAddress(3,3)), "TRUE")
        XCTAssertEqual(calc.value(at: TableAddress(3,4)), .error(.zero))
        XCTAssertEqual(calc.value(at: TableAddress(3,5)), .error(.unsupported))
        var input = table.cell(row: 1, col: 1)
        input.text = "4"
        table.updateCell(input)
        XCTAssertEqual(TableCalculation(table, previous: calc).display(at: TableAddress(3,0)), "80")
        XCTAssertEqual(table.cell(row: 1, col: 3).spreadsheetFormula?.cachedValue, "30")
        XCTAssertEqual(TableCalculation(doc.tables[3]).display(at: TableAddress(0,0)), "7")
    }

    func testPaginationDoesNotAliasMissingRows() throws {
        let doc = try SpreadsheetTableImporter.document(from: fixture(), title: "Pages", subjectId: nil)
        let parts = try SpreadsheetTableImporter.parts(from: fixture())
        XCTAssertEqual(parts.map(\.name), ["Sparse", "Paged · rows 2–29", "Paged · rows 30–31", "Single"])
        XCTAssertEqual(parts.map { $0.table.rows }, doc.tables.map(\.rows))
        let page = doc.tables[2]
        let calc = TableCalculation(page)
        XCTAssertEqual(page.cell(row: 1, col: 1).spreadsheetFormula?.source, "=A30+A1")
        XCTAssertEqual(page.cell(row: 1, col: 1).text, "=A2+A1")
        XCTAssertEqual(calc.display(at: TableAddress(1,1)), "6")
        XCTAssertEqual(calc.display(at: TableAddress(1,2)), "#UNSUPPORTED! (cached: 35)")
        XCTAssertEqual(calc.value(at: TableAddress(1,3)), .error(.unsupported))
        XCTAssertEqual(page.cell(row: 2, col: 1).text, "=SUM(A2:A3)")
        XCTAssertEqual(calc.display(at: TableAddress(2,1)), "11")
    }
}
