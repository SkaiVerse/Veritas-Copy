import Foundation
import XCTest
import DocumentModel

final class TableFormattingTests: XCTestCase {
    private let us = Locale(identifier: "en_US")

    private func grid(_ rows: [[String]]) -> VeritasTableObject {
        var table = VeritasTableObject(rect: RectD(x: 12, y: 48, width: 360, height: 160),
                                       rows: rows.count, columns: rows[0].count)
        for i in table.cells.indices {
            let cell = table.cells[i]
            let text = rows[cell.row][cell.col]
            table.cells[i].text = text
            if text.hasPrefix("=") { table.cells[i].isFormula = true }
        }
        return table
    }

    func testNumberFormatsUseRawValuesAndLocale() {
        let plain = TableNumberFormat(.number)
        let currency = TableNumberFormat(.currency, currencyCode: "inr")
        let percent = TableNumberFormat(.percent)
        XCTAssertEqual(plain.display(.text("1250"), locale: us), "1,250.00")
        XCTAssertEqual(plain.display(.text("-12.675"), locale: us), "-12.68")
        XCTAssertEqual(plain.display(.text("1250"), locale: Locale(identifier: "de_DE")), "1.250,00")
        XCTAssertEqual(currency.display(.number(1250), locale: us), "₹1,250.00")
        XCTAssertEqual(percent.display(.text("0.875"), locale: us), "87.50%")
        XCTAssertEqual(TableNumberFormat(.number, places: 0, grouping: false)
            .display(.text("1234567890123456789"), locale: us), "1234567890123456789")
        for literal in ["", " ", "2kg", "3.1.4", "=A1", "$2", "75%", "2025-12-24"] {
            XCTAssertEqual(currency.display(.text(literal), locale: us), literal)
        }
        XCTAssertEqual(currency.display(.error(.zero), locale: us), "#DIV/0!")
        XCTAssertEqual(percent.display(.boolean(true), locale: us), "TRUE")
    }

    func testFormattingNeverBecomesAnOperandOrSortKey() {
        var table = grid([["0.8754", "=A1*10000"], ["0.8751", "=A2*10000"]])
        let old = TableCalculation(table)
        let originals = table.cells
        table.setNumberFormat(TableNumberFormat(.percent, places: 1)) { _, col in col == 0 }
        table.setNumberFormat(TableNumberFormat(.currency)) { _, col in col == 1 }
        let next = TableCalculation(table, previous: old, locale: us)
        XCTAssertEqual(next.display(at: TableAddress(0, 0)), "87.5%")
        XCTAssertEqual(next.display(at: TableAddress(1, 0)), "87.5%")
        XCTAssertEqual(next.display(table.cells[1]), "$8,754.00")
        XCTAssertEqual(table.cells.map(\.text), originals.map(\.text))
        XCTAssertEqual(next.value(at: TableAddress(0, 1)), old.value(at: TableAddress(0, 1)))
        table.sortRows(byColumn: 0, ascending: true, keepingFirstRow: false)
        XCTAssertEqual(table.cell(row: 0, col: 0).id, originals[2].id)
        XCTAssertEqual(table.cell(row: 0, col: 1).text, "=A1*10000")
        XCTAssertEqual(TableCalculation(table, locale: us).display(at: TableAddress(0, 1)), "$8,751.00")
    }

    func testIndependentHeaderFlagsAndRecalculation() {
        var table = grid([["100", "20", "=SUM(ABOVE)"],
                          ["30", "2", "=SUM(LEFT)"],
                          ["=SUM(LEFT)", "=SUM(ABOVE)", "=SUM(A1:B2)"],
                          ["=B3+C2", "=SUM(RIGHT)", "3"]])
        let before = TableCalculation(table)
        XCTAssertEqual(before.value(at: TableAddress(3, 0)), .number(54))
        table.setHeaders(row: true, column: false)
        let row = TableCalculation(table, previous: before)
        XCTAssertEqual(row.value(at: TableAddress(3, 0)), .number(34))
        XCTAssertEqual(row.value(at: TableAddress(0, 2)), .number(0))
        table.setHeaders(row: true, column: true)
        let both = TableCalculation(table, previous: row)
        XCTAssertEqual(both.value(at: TableAddress(3, 0)), .number(4))
        XCTAssertEqual(both.value(at: TableAddress(2, 2)), .number(152))
        XCTAssertEqual(both.value(at: TableAddress(2, 0)), .number(0))
        XCTAssertEqual(both.value(at: TableAddress(3, 1)), .number(3))
        XCTAssertEqual(both.references(at: TableAddress(2, 1)), [TableAddress(1, 1)])
        XCTAssertEqual(table.summary(fromRow: 2, column: 1, toward: .above).sum, 2)
        XCTAssertEqual(table.summary(fromRow: 1, column: 2, toward: .left).sum, 2)
        XCTAssertEqual(table.summary(fromRow: 0, column: 1, toward: .below).sum, 7)
        table.setHeaders(row: false, column: true)
        let column = TableCalculation(table, previous: both)
        XCTAssertEqual(column.value(at: TableAddress(3, 0)), .number(24))
        table.setHeaders(row: false, column: false)
        XCTAssertEqual(TableCalculation(table, previous: column).value(at: TableAddress(3, 0)), .number(54))
    }

    func testHeaderSortingSelectionCopyClearAndLocks() {
        var t = grid([["99", "Total"], ["3", "=A2"], ["2", "=A3"]])
        t.setHeaders(row: true, column: true)
        let money = TableNumberFormat(.currency, places: 3, currencyCode: "EUR")
        t.setNumberFormat(money) { r,c in (r == 1 && c == 1) || (r == 2 && c == 0) }
        XCTAssertEqual(t.cells.filter { $0.numberFormat != nil }.count, 2)
        let header = t.cells[0]
        for ascending in [true, false] {
            t.sortRows(byColumn: 0, ascending: ascending, keepingFirstRow: false)
            XCTAssertEqual(t.cell(row: 0, col: 0), header)
            XCTAssertEqual(t.cell(row: 1, col: 0).text, ascending ? "2" : "3")
        }
        let payload = TableCellCopy([t.cell(row: 1, col: 1)], origin: TableAddress(1,1))
        XCTAssertTrue(payload.paste(into: &t, at: TableAddress(2,1)))
        XCTAssertEqual(t.cell(row: 2, col: 1).numberFormat, money)
        t.clearFormatting { $0 == 2 && $1 == 1 }
        let cleared = t.cell(row: 2, col: 1)
        XCTAssertNil(cleared.numberFormat)
        XCTAssertEqual(cleared.isFormula, true)
        XCTAssertEqual(cleared.text, "=A3")
        XCTAssertTrue(t.isHeader(row: 0, col: 1))
        XCTAssertTrue(t.isHeader(row: 1, col: 0))
        XCTAssertFalse(t.isHeader(row: 1, col: 1))
        t.isLocked = true
        let locked = t
        t.setHeaders(row: false, column: false)
        t.setNumberFormat(nil) { _,_ in true }
        XCTAssertEqual(t, locked)
    }

    func testCompatibilityAndStaleGridGuards() throws {
        var t = grid([["A", "B"], ["12", "=A2"]])
        let document = VeritasDocument(tables: [t])
        let draft = TableFormulaDraft(documentID: document.id, table: t, cell: t.cells[3])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(t)) as? [String: Any])
        json.removeValue(forKey: "hasHeaderRow")
        json.removeValue(forKey: "hasHeaderColumn")
        let old = try JSONDecoder().decode(VeritasTableObject.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old, t)
        var editor = t
        editor.setHeaders(row: true, column: true)
        editor.rect.width = 500
        t.applyGrid(from: editor)
        XCTAssertEqual(t.rect.width, 360)
        var changed = document
        changed.tables = [t]
        XCTAssertFalse(draft.matches(changed))
        t.setNumberFormat(TableNumberFormat(.currency, places: 4, currencyCode: "INR")) { _,_ in true }
        for mode in CanvasLayoutMode.allCases {
            let doc = VeritasDocument(layoutMode: mode, tables: [t])
            let restored = try JSONDecoder().decode(VeritasDocument.self, from: JSONEncoder().encode(doc))
            XCTAssertEqual(restored.tables, [t])
            XCTAssertEqual(TableCalculation(restored.tables[0], locale: us).display(at: TableAddress(1,1)), "₹12.0000")
        }
    }
}

extension TableFormattingTests {
    func testReformatAndResetWithoutAnyFormulaCells() throws {
        var t = grid([["1250", "0.875"]])
        let original = t
        let plain = TableCalculation(t)
        t.setNumberFormat(TableNumberFormat(.number)) { _, _ in true }
        let numbered = TableCalculation(t, previous: plain, locale: us)
        XCTAssertEqual(numbered.display(t.cells[0]), "1,250.00")
        let german = TableCalculation(t, previous: numbered, locale: Locale(identifier: "de_DE"))
        XCTAssertEqual(german.display(t.cells[0]), "1.250,00")
        t.setNumberFormat(TableNumberFormat(.percent, places: 1)) { _, c in c == 1 }
        let percentage = TableCalculation(t, previous: german, locale: us)
        XCTAssertEqual(percentage.display(t.cells[1]), "87.5%")
        t.setNumberFormat(nil) { _,_ in true }
        XCTAssertEqual(t, original)
        XCTAssertEqual(TableCalculation(t, previous: percentage).display(t.cells[1]), "0.875")
        let future = Data(#"{"text":"12","numberFormat":{"kind":"future"}}"#.utf8)
        let restored = try JSONDecoder().decode(VeritasTableCell.self, from: future)
        XCTAssertEqual(restored.text, "12")
        XCTAssertNil(restored.numberFormat)
    }

    func testHeadersStayAtLeadingEdgesDuringInsertDeleteAndMove() {
        var t = grid([["10","20"],["5","=SUM(LEFT)"]])
        t.setHeaders(row: true, column: true)
        t.insertRow(at: 0)
        t.insertColumn(at: 0)
        XCTAssertTrue(t.isHeader(row: 2, col: 0))
        XCTAssertTrue(t.isHeader(row: 0, col: 2))
        XCTAssertFalse(t.isHeader(row: 1, col: 1))
        XCTAssertEqual(TableCalculation(t).value(at: TableAddress(2, 2)), .number(5))
        t.moveColumn(from: 1, to: 0)
        XCTAssertEqual(TableCalculation(t).value(at: TableAddress(2, 2)), .number(0))
        t.removeRow(at: 0)
        t.removeColumn(at: 0)
        XCTAssertTrue(t.hasHeaderRow && t.hasHeaderColumn)
        XCTAssertEqual(TableCalculation(t).value(at: TableAddress(1, 1)), .number(0))
    }
}
