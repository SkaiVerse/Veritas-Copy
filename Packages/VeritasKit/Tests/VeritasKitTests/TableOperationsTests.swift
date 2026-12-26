import Foundation
import XCTest
import DocumentModel

final class TableOperationsTests: XCTestCase {
    private func fixture() -> VeritasTableObject {
        let keys = ["Pages", "10", "2", "2", "", "book", "-1.5"]
        var table = VeritasTableObject(rect: RectD(x: 5, y: 6, width: 200, height: 350),
                                       rows: keys.count, columns: 2)
        for r in keys.indices {
            table.updateCell(VeritasTableCell(row: r, col: 0, text: keys[r]))
            table.updateCell(VeritasTableCell(row: r, col: 1, text: "record \(r)", isBold: r == 2))
        }
        return table
    }

    func testTableSizeQuery() {
        for separator in ["x", "X", "×"] {
            for r in 1...9 {
                for c in 1...9 {
                    let size = TableDimensions(query: "\(r)\(separator)\(c)")
                    XCTAssertEqual(size?.rows, r)
                    XCTAssertEqual(size?.columns, c)
                }
            }
        }
        for query in ["table", "", "0x4", "3x0", "3x", "3x4x5", "10x2", "1xx2", "-1x2", "3.1x4"] {
            XCTAssertNil(TableDimensions(query: query))
        }
    }

    func testSortPreservesRowsStylesTiesAndIdentity() throws {
        var table = fixture()
        let original = table
        for ascending in [true, false] {
            table.sortRows(byColumn: 0, ascending: ascending, keepingFirstRow: true)
            let expected = ascending ? [0, 6, 2, 3, 1, 5, 4] : [0, 5, 1, 2, 3, 6, 4]
            for (row, source) in expected.enumerated() {
                for col in 0..<2 {
                    var cell = original.cell(row: source, col: col)
                    cell.row = row
                    XCTAssertEqual(table.cell(row: row, col: col), cell)
                }
            }
        }
        let data = try JSONEncoder().encode(table)
        XCTAssertEqual(try JSONDecoder().decode(VeritasTableObject.self, from: data), table)
        table.sortRows(byColumn: 0, ascending: true, keepingFirstRow: false)
        XCTAssertEqual(table.cell(row: 0, col: 0).text, "-1.5")
    }

    func testMovesAndFormattingKeepOtherCellsUnchanged() {
        var table = fixture()
        let original = table
        table.moveRow(from: 2, to: 5)
        table.moveColumn(from: 1, to: 0)
        XCTAssertEqual(table.cell(row: 5, col: 0).id, original.cell(row: 2, col: 1).id)
        XCTAssertEqual(table.cell(row: 2, col: 0).text, "record 3")
        table.moveRow(from: 5, to: 2)
        table.moveColumn(from: 0, to: 1)
        XCTAssertEqual(table, original)
        table.clearFormatting { $0 == 2 && $1 == 1 }
        var expected = original
        var cell = expected.cell(row: 2, col: 1)
        cell.isBold = false
        expected.updateCell(cell)
        XCTAssertEqual(table, expected)
    }

    func testLockedTableAndBadIndices() {
        var table = fixture()
        let original = table
        table.moveColumn(from: 1, to: 2)
        table.moveRow(from: 0, to: -1)
        table.sortRows(byColumn: -1, ascending: true, keepingFirstRow: false)
        XCTAssertEqual(table, original)
        table.isLocked = true
        let locked = table
        table.moveColumn(from: 0, to: 1)
        table.moveRow(from: 0, to: 1)
        table.sortRows(byColumn: 0, ascending: true, keepingFirstRow: false)
        table.clearFormatting { _, _ in true }
        XCTAssertEqual(table, locked)
    }

    func testSelectionNumbersAndLiterals() {
        let result = TableSelectionSummary(["2", "-1.5", " 2 ", "3", "3", "4", "", "2kg", "=A1", "1.2.3"])
        XCTAssertEqual(result.count, 6)
        XCTAssertEqual(result.populated, 9)
        XCTAssertEqual(result.sum, 12.5)
        XCTAssertEqual(result.minimum, -1.5)
        XCTAssertEqual(result.maximum, 4)
        XCTAssertEqual(result.median, 2.5)
        XCTAssertEqual(result.mode, 2)
        XCTAssertEqual(result.product, -216)
        let empty = TableSelectionSummary(["", "text"])
        XCTAssertNil(empty.average)
        XCTAssertNil(empty.mode)
        XCTAssertNil(empty.median)
        XCTAssertNil(empty.product)
        XCTAssertEqual(TableSelectionSummary(["12", "18", "30"]).average, 20)
    }

    func testDirectionalCalculationsExcludeOrigin() {
        let table = fixture()
        XCTAssertEqual(table.summary(fromRow: 2, column: 0, toward: .above).sum, 10)
        XCTAssertEqual(table.summary(fromRow: 2, column: 0, toward: .below).sum, 0.5)
        XCTAssertEqual(table.summary(fromRow: 2, column: 1, toward: .left).sum, 2)
        XCTAssertEqual(table.summary(fromRow: 2, column: 0, toward: .right).populated, 1)
    }

    // 8P.6 / P12 / R10: Optional summary footer stays keyed by stable column IDs outside rows/cells.
    func testDocsColumnSummaryFooterStableIDsAndLegacyDecode() throws {
        var table = fixture()
        XCTAssertFalse(table.hasDocsSummaryFooter)
        let originalRows = table.rows
        let originalCellCount = table.cells.count

        table.setDocsColumnSummary(.sum, column: 0)
        XCTAssertTrue(table.hasDocsSummaryFooter)
        XCTAssertEqual(table.rows, originalRows)
        XCTAssertEqual(table.cells.count, originalCellCount)
        let initialSum = table.docsColumnSummary(forColumn: 0)
        XCTAssertEqual(initialSum?.operation, .sum)

        // Inserting a column before 0 shifts the summary to column 1 without losing its identity.
        table.insertColumn(at: 0)
        XCTAssertNil(table.docsColumnSummary(forColumn: 0))
        XCTAssertEqual(table.docsColumnSummary(forColumn: 1)?.operation, .sum)
        XCTAssertEqual(table.docsColumnSummary(forColumn: 1)?.formatted, initialSum?.formatted)

        // Moving column 1 to 0 moves its summary with it.
        table.moveColumn(from: 1, to: 0)
        XCTAssertEqual(table.docsColumnSummary(forColumn: 0)?.operation, .sum)
        XCTAssertNil(table.docsColumnSummary(forColumn: 1))

        // Removing the summarized column clears the footer cleanly.
        table.removeColumn(at: 0)
        XCTAssertFalse(table.hasDocsSummaryFooter)
        XCTAssertNil(table.docsColumnSummaries)

        // Codable round-trip preserves summary settings.
        table.setDocsColumnSummary(.count, column: 0)
        let data = try JSONEncoder().encode(table)
        let decoded = try JSONDecoder().decode(VeritasTableObject.self, from: data)
        XCTAssertTrue(decoded.hasDocsSummaryFooter)
        XCTAssertEqual(decoded.docsColumnSummary(forColumn: 0)?.operation, .count)
    }
}
