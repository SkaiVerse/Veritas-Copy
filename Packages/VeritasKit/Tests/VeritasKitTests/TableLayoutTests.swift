import Foundation
import XCTest
import DocumentModel

final class TableLayoutTests: XCTestCase {
    private func grid(_ columns: Int = 3) -> VeritasTableObject {
        VeritasTableObject(rect: RectD(x: 8, y: 20, width: 300, height: 160), rows: 4, columns: columns,
                           placement: .anchored, anchorCharIndex: 11, rotation: 0.5)
    }

    func testDocsTypographyIsOptionalAndRoundTripsWithFormulaAndFormat() throws {
        let old = try JSONDecoder().decode(VeritasTableCell.self, from: Data(#"{"row":1,"col":1,"text":"=A1"}"#.utf8))
        XCTAssertNil(old.docsFont)
        XCTAssertNil(old.docsCode)
        XCTAssertNil(old.isFormula)
        let baseline = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: baseline, as: UTF8.self).contains("docsFont"))
        XCTAssertFalse(String(decoding: baseline, as: UTF8.self).contains("docsCode"))
        var table = grid()
        var cell = old
        cell.docsFont = "Serif"
        cell.docsCode = true
        cell.alignmentRaw = 3
        cell.isFormula = true
        cell.numberFormat = TableNumberFormat(.percent)
        table.updateCell(cell)
        var restored = try JSONDecoder().decode(VeritasTableObject.self, from: JSONEncoder().encode(table))
        XCTAssertEqual(restored.cell(row: 1, col: 1), cell)
        restored.clearFormatting { $0 == 1 && $1 == 1 }
        let clean = restored.cell(row: 1, col: 1)
        XCTAssertNil(clean.docsFont)
        XCTAssertNil(clean.docsCode)
        XCTAssertNil(clean.numberFormat)
        XCTAssertEqual(clean.alignmentRaw, 0)
        XCTAssertEqual(clean.id, cell.id)
        XCTAssertEqual(clean.isFormula, true)
        XCTAssertEqual(clean.text, "=A1")
    }

    func testDividerSelectionEdgesAndViewportScaling() {
        var table = grid()
        let original = table
        table.resizeDivider(1, by: 40)
        XCTAssertEqual(table.rect, original.rect)
        XCTAssertEqual(table.cells, original.cells)
        XCTAssertEqual(table.rotation, original.rotation)
        XCTAssertEqual(table.anchorCharIndex, 11)
        for width: CGFloat in [75, 300, 900] {
            let layout = table.columnLayout(width: width)
            let scale = width / 300
            XCTAssertEqual(layout.edge(0), 0)
            XCTAssertEqual(layout.edge(3), width)
            XCTAssertEqual(layout.width(0), 140 * scale, accuracy: 1e-6)
            XCTAssertEqual(layout.span(1...2), 160 * scale, accuracy: 1e-6)
            XCTAssertEqual(layout.center(1), 170 * scale, accuracy: 1e-6)
            XCTAssertEqual(layout.column(at: -10), 0)
            XCTAssertEqual(layout.column(at: layout.edge(1) - 0.01), 0)
            XCTAssertEqual(layout.column(at: layout.edge(1)), 1)
            XCTAssertEqual(layout.column(at: width + 1), 2)
            for i in 0..<3 { XCTAssertEqual(layout.column(at: layout.center(i)), i) }
        }
    }

    func testClampAndResetOneOrAll() {
        var table = grid()
        table.resizeDivider(1, by: 900)
        table.resizeDivider(2, by: 30)
        let layout = table.columnLayout(width: 300)
        XCTAssertEqual(layout.width(0), 168, accuracy: 1e-6)
        XCTAssertEqual(layout.width(1), 62, accuracy: 1e-6)
        XCTAssertEqual(layout.width(2), 70, accuracy: 1e-6)
        table.resetColumnWidth(1)
        let reset = table.columnLayout(width: 300)
        XCTAssertEqual(reset.width(1), 100, accuracy: 1e-6)
        XCTAssertGreaterThan(reset.width(0), reset.width(2))
        XCTAssertGreaterThanOrEqual(reset.width(2), 32)
        table.equalizeColumns()
        XCTAssertNil(table.columnWidths)
        table.rect.width = 60
        table.resizeDivider(1, by: -500)
        XCTAssertEqual(table.columnLayout(width: 60).width(0), 10, accuracy: 1e-6)
        table.resetColumnWidth(0)
        let narrow = table.columnLayout(width: 60)
        XCTAssertEqual(narrow.width(0), 20, accuracy: 1e-6)
        XCTAssertEqual(narrow.width(1), 70.0 / 3, accuracy: 1e-6)
        XCTAssertEqual(narrow.width(2), 50.0 / 3, accuracy: 1e-6)
        table.equalizeColumns()
        XCTAssertNil(table.columnWidths)
    }

    func testWidthsFollowMovesInsertDeleteAndFormulaTargets() {
        var table = grid()
        table.cells[0].text = "20"
        table.cells[2].text = "=A1*2"
        table.cells[2].isFormula = true
        let id = table.cells[0].id
        table.resizeDivider(1, by: 25)
        table.moveColumn(from: 0, to: 1)
        table.insertColumn(at: 1)
        XCTAssertEqual(table.rect.width, 400)
        XCTAssertEqual(table.cell(row: 0, col: 2).id, id)
        XCTAssertEqual(table.columnLayout(width: 400).width(2), 125, accuracy: 1e-6)
        XCTAssertEqual(table.cell(row: 0, col: 3).text, "=C1*2")
        table.removeColumn(at: 0)
        XCTAssertEqual(table.rect.width, 325, accuracy: 1e-6)
        XCTAssertEqual(table.columnLayout(width: 325).width(1), 125, accuracy: 1e-6)
        table.insertColumn(at: 0, preserveWidthPerCol: false)
        XCTAssertEqual(table.rect.width, 325, accuracy: 1e-6)
        let after = table.columnLayout(width: 325)
        XCTAssertEqual(after.width(2) / after.width(3), 1.25, accuracy: 1e-6)
        XCTAssertEqual(TableCalculation(table).value(at: TableAddress(0, 3)), .number(40))
        while table.columns > 1 { table.removeColumn(at: 0) }
        XCTAssertNil(table.columnWidths)
    }

    func testMalformedLegacyWidthsAndSingleColumn() throws {
        let table = grid()
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(table)) as? [String: Any])
        XCTAssertNil(json["columnWidths"])
        XCTAssertNil(json["bandColor"])
        XCTAssertNil(json["headerColor"])
        for bad: [Int] in [[], [1], [2, 3, 4, 5], [0, 2, 1], [2, -1, 1]] {
            var edited = json
            edited["columnWidths"] = bad
            edited["bandColor"] = "future"
            let data = try JSONSerialization.data(withJSONObject: edited)
            let decoded = try JSONDecoder().decode(VeritasTableObject.self, from: data)
            XCTAssertEqual(decoded, table)
            XCTAssertEqual(decoded.columnLayout(width: 300).width(2), 100)
        }
        var one = grid(1)
        let before = one
        for i in [-1, 0, 1, 2] {
            one.resizeDivider(i, by: 20)
            one.resetColumnWidth(i)
        }
        XCTAssertEqual(one, before)
        XCTAssertEqual(one.columnLayout(width: 60).column(at: 60), 0)
    }

    func testVisibleBodyBandsHeaderAndCellOverrideAfterSort() {
        var table = grid()
        table.setHeaders(row: true, column: true)
        table.headerColor = .black
        table.bandColor = .white
        table.cells[4].text = "30"
        table.cells[7].text = "10"
        table.cells[10].text = "20"
        let orange = ColorRGBA(hex: "#FF9900")
        table.cells[11].fillColor = orange
        table.sortRows(byColumn: 1, ascending: true, keepingFirstRow: false)
        XCTAssertEqual(table.fillColor(for: table.cell(row: 0, col: 2)), .black)
        XCTAssertNil(table.fillColor(for: table.cell(row: 1, col: 1)))
        XCTAssertEqual(table.cell(row: 2, col: 1).text, "20")
        XCTAssertEqual(table.fillColor(for: table.cell(row: 2, col: 0)), .black)
        XCTAssertEqual(table.fillColor(for: table.cell(row: 2, col: 1)), .white)
        XCTAssertEqual(table.fillColor(for: table.cell(row: 2, col: 2)), orange)
        table.clearFormatting { $0 == 2 && $1 == 2 }
        XCTAssertEqual(table.fillColor(for: table.cell(row: 2, col: 2)), .white)
        table.setHeaders(row: false, column: false)
        XCTAssertNil(table.fillColor(for: table.cell(row: 2, col: 2)))
        XCTAssertEqual(table.fillColor(for: table.cell(row: 1, col: 0)), .white)
    }

    func testStyleAndWidthGridCommitPreservesPlacementAcrossLayouts() throws {
        var table = grid()
        table.cells[0].text = "12"
        table.cells[1].text = "=A1"
        table.cells[1].isFormula = true
        table.setNumberFormat(TableNumberFormat(.percent)) { _, col in col == 1 }
        var draft = table
        draft.resizeDivider(2, by: -24)
        XCTAssertFalse(draft.hasSameGrid(as: table))
        draft.headerColor = .black
        draft.bandColor = .white
        draft.borderColor = ColorRGBA(hex: "#4B86AD")
        draft.borderWidth = 3
        draft.cells[1].textColor = .black
        table.rect.x = 100
        table.applyGrid(from: draft)
        XCTAssertTrue(draft.hasSameGrid(as: table))
        XCTAssertEqual(table.rect.x, 100)
        for mode in CanvasLayoutMode.allCases {
            let doc = VeritasDocument(layoutMode: mode, tables: [table])
            let restored = try JSONDecoder().decode(VeritasDocument.self, from: JSONEncoder().encode(doc))
            XCTAssertEqual(restored.tables, [table])
            let snapshot = TableCalculation(restored.tables[0], locale: Locale(identifier: "en_US"))
            XCTAssertEqual(snapshot.value(at: TableAddress(0, 1)), .text("12"))
            XCTAssertEqual(snapshot.display(at: TableAddress(0, 1)), "1,200.00%")
        }
        table.resetTableAppearance()
        XCTAssertFalse(draft.hasSameGrid(as: table))
        XCTAssertFalse(table.hasCustomBorder)
        XCTAssertNil(table.headerColor)
        XCTAssertNil(table.bandColor)
        XCTAssertEqual(table.columnWidths, draft.columnWidths)
        XCTAssertEqual(table.cells, draft.cells)
    }

    func testLockedInvalidAndStaleEdits() {
        var table = grid()
        let original = table
        table.resizeDivider(-1, by: 8)
        table.resizeDivider(3, by: -8)
        table.resizeDivider(1, by: .infinity)
        table.resizeDivider(1, by: .nan)
        XCTAssertEqual(table, original)
        table.resizeDivider(1, by: 18)
        table.bandColor = .white
        table.isLocked = true
        let locked = table
        table.resizeDivider(1, by: -8)
        table.resetColumnWidth(0)
        table.equalizeColumns()
        table.resetTableAppearance()
        table.applyGrid(from: original)
        table.moveColumn(from: 0, to: 2)
        table.removeColumn(at: 1)
        table.insertColumn(at: 1)
        XCTAssertEqual(table, locked)
    }

    func testCustomCanvasSizesAndDefaultInsertionRect() throws {
        XCTAssertNil(TableDimensions(rows: 0, columns: 1))
        XCTAssertNil(TableDimensions(rows: 2, columns: 10))
        let center = Vec2(-123, 480)
        let standard = try XCTUnwrap(TableDimensions(rows: 3, columns: 3))
        XCTAssertEqual(standard.canvasRect(center: center), RectD(x: -283, y: 420, width: 320, height: 120))
        for rows in 1...9 {
            for columns in 1...9 {
                let size = try XCTUnwrap(TableDimensions(rows: rows, columns: columns))
                XCTAssertEqual(size, TableDimensions(query: "\(rows)x\(columns)"))
                let rect = size.canvasRect(center: center)
                XCTAssertEqual(rect.midX, center.x, accuracy: 1e-6)
                XCTAssertEqual(rect.midY, center.y, accuracy: 1e-6)
                let table = VeritasTableObject(rect: rect, rows: rows, columns: columns)
                XCTAssertEqual(table.cells.count, rows * columns)
                XCTAssertEqual(table.cell(row: rows - 1, col: columns - 1).id, table.cells.last?.id)
            }
        }
    }
}
