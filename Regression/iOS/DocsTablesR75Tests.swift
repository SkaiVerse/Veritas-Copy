import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class DocsTablesR75Tests: XCTestCase {
    func testTableOriginKeepsTheVisibleWidthAndAnchoredTopDuringPreview() {
        let table = VeritasTableObject(rect: RectD(x: 0, y: 50, width: 780, height: 432),
                                       rows: 10, columns: 22)
        let layout = DocsGridLayout(table, rect: table.rect, available: 480)
        XCTAssertGreaterThan(layout.width, 480)
        let origin = layout.startingFrame(top: 229, heightLimit: 300)
        XCTAssertEqual(origin, CGRect(x: 0, y: 229, width: 480, height: 300))
        XCTAssertEqual(layout.startingFrame(top: 229, heightLimit: .greatestFiniteMagnitude).height, 432)
        XCTAssertEqual(table.rect.y, 50)
    }

    func testTableRulesFollowResizedColumnsAndDrawEachSharedEdgeOnce() {
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 780, height: 152),
                                       rows: 3, columns: 3)
        table.resizeDivider(1, by: 25)
        let layout = DocsGridLayout(table, rect: table.rect, available: 780)
        for row in 0..<3 {
            var starts: [CGPoint] = []
            layout.rules(row: row, columnCount: table.columns).cgPath.applyWithBlock { element in
                if element.pointee.type == .moveToPoint { starts.append(element.pointee.points[0]) }
            }
            XCTAssertEqual(starts.count, row == 0 ? 6 : 5)
            // SwiftUI.Path can store a coordinate as Float before exposing it
            // through CGPath. Accept only the original or its exact Float round trip.
            let expected: [CGFloat] = [0.25, layout.columns.edge(1), layout.columns.edge(2), layout.width - 0.25]
            for (point, edge) in zip(starts.suffix(4), expected) {
                XCTAssertTrue(point.x == edge || point.x == CGFloat(Float(edge)),
                              "Unexpected rule at \(point.x), expected \(edge) in row \(row)")
            }
            XCTAssertEqual(starts.first?.y ?? -1, row == 0 ? 0.25 : (row == 1 ? 40 : 39.75))
        }
    }

    func testSingleOrdinaryTapEditsWithoutStealingSelectionOrOpeningDestinations() {
        let table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 780, height: 152),
                                       rows: 3, columns: 3)
        var cell = table.cell(row: 1, col: 2)
        func edits(_ mode: DocsPickMode = .normal, prior: VeritasTableCellRange? = nil,
                   shift: Bool = false, toggle: Bool = false) -> Bool {
            mode.beginsEditing(cell, previous: prior, tableID: table.id, shift: shift, toggle: toggle)
        }
        XCTAssertTrue(edits())
        cell.text = "Existing"
        XCTAssertTrue(edits())
        XCTAssertFalse(edits(.range))
        XCTAssertFalse(edits(.cells))
        XCTAssertFalse(edits(shift: true))
        XCTAssertFalse(edits(toggle: true))
        let same = VeritasTableCellRange(tableID: table.id, anchorRow: 1, anchorCol: 2)
        cell.docsPageID = UUID()
        XCTAssertFalse(edits())
        XCTAssertFalse(edits(prior: .axis(table)))
        XCTAssertTrue(edits(prior: same))
        cell.docsPageID = nil
        cell.isFormula = true
        XCTAssertFalse(edits())
        XCTAssertFalse(edits(prior: .init(tableID: UUID(), anchorRow: 1, anchorCol: 2)))
        XCTAssertTrue(edits(prior: same))
    }

    func testNewDocsGridKeepsFortyPointRowsAndSeparateCoordinateSpace() {
        for count in [1, 3, 8, 24] {
            let height = DocsGridLayout.insertionHeight(rows: count, classic: false)
            let table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 780, height: height),
                                           rows: count, columns: 3)
            let layout = DocsGridLayout(table, rect: table.rect, available: 780)
            XCTAssertEqual(layout.viewport, 748)
            XCTAssertEqual(layout.height, CGFloat(count * 40))
            XCTAssertEqual(layout.totalHeight, CGFloat(height))
            XCTAssertEqual(layout.rowHeight(count - 1), 40)
            XCTAssertEqual(layout.hit(CGPoint(x: 747, y: layout.height - 1)),
                           VeritasTableCellCoord(row: count - 1, col: 2))
            XCTAssertEqual(DocsGridLayout.insertionHeight(rows: count, classic: true),
                           max(72, Double(count) * 44))
        }
    }

    func testEmptyTitleStillReservesSpaceForTheLinkedPagePreview() {
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 320, height: 108), rows: 2, columns: 2)
        var cell = VeritasTableCell(row: 1, col: 0, text: "")
        cell.docsPageID = UUID()
        table.updateCell(cell)
        let layout = DocsGridLayout(table, rect: table.rect, available: 320)
        XCTAssertEqual(layout.rowHeight(0), 38)
        XCTAssertGreaterThanOrEqual(layout.rowHeight(1), 58)
    }
    func testTableRemovalDescribesTheWholeGridAfterSelectingOneCell() {
        let table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 300, height: 144), rows: 3, columns: 4)
        let first = DocsPickMode.normal.pick(table.id, at: .init(row: 1, col: 1), previous: nil)
        XCTAssertEqual(first?.cellCount, 1)
        XCTAssertTrue(table.docsRemovalMessage.contains("3 rows, 4 columns"))
        let next = DocsPickMode.cells.pick(table.id, at: .init(row: 2, col: 3), previous: first)
        XCTAssertEqual(next?.cellCount, 2)
        XCTAssertEqual(table.cells.count, 12)
    }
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

    func testPhase5GridVisibleMenuBoundsAndAdaptiveSelectionTint() throws {
        let topZero = DocsGridLayout.visibleContentRect(offsetX: 16, top: 0, viewportWidth: 320, viewportHeight: 400, zoom: 1)
        XCTAssertEqual(topZero.origin.x, 16, accuracy: 0.001)
        XCTAssertEqual(topZero.origin.y, 0, accuracy: 0.001)
        XCTAssertEqual(topZero.height, 368, accuracy: 0.001)

        let scrolled = DocsGridLayout.visibleContentRect(offsetX: 0, top: -64, viewportWidth: 320, viewportHeight: 400, zoom: 1)
        XCTAssertEqual(scrolled.origin.y, 64, accuracy: 0.001)
        XCTAssertEqual(scrolled.height, 368, accuracy: 0.001)

        let belowTop = DocsGridLayout.visibleContentRect(offsetX: 0, top: 100, viewportWidth: 320, viewportHeight: 400, zoom: 1)
        XCTAssertEqual(belowTop.origin.y, 0, accuracy: 0.001)
        XCTAssertEqual(belowTop.height, 268, accuracy: 0.001)

        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 320, height: 240), rows: 6, columns: 3)
        table.placement = .anchored
        let layout = DocsGridLayout(table, rect: table.rect, available: 320)
        let row0 = VeritasTableCellRange(tableID: table.id, anchorRow: 0, anchorCol: 0)
        let row3 = VeritasTableCellRange(tableID: table.id, anchorRow: 3, anchorCol: 0)
        XCTAssertNil(layout.menuBox(row0, visible: scrolled))
        XCTAssertNotNil(layout.menuBox(row3, visible: scrolled))

        XCTAssertNotEqual(DocsGridLayout.selectionTint(darkPaper: true), DocsGridLayout.selectionTint(darkPaper: false))
        XCTAssertNotEqual(DocsGridLayout.ruleColor(darkPaper: true), DocsGridLayout.ruleColor(darkPaper: false))
    }

    func testPhase5StructureMovePreservesRangeAndApplyGridPreservesSummaries() throws {
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 360, height: 160), rows: 3, columns: 3)
        for (c, label) in ["A", "B", "C"].enumerated() {
            table.updateCell(VeritasTableCell(row: 0, col: c, text: label))
        }
        table.updateCell(VeritasTableCell(row: 1, col: 0, text: "10"))
        table.updateCell(VeritasTableCell(row: 1, col: 1, text: "20"))
        let numericID = table.cell(row: 1, col: 0).id
        table.setDocsColumnSummary(.sum, column: 0)
        table.resizeDivider(1, by: 20)

        let moved = try XCTUnwrap(DocsTableEdit.run(.move(backward: true), rows: true,
                                                    table: table, range: .axis(table, row: 1)))
        XCTAssertEqual(moved.selection.rowRange, 0...0)
        XCTAssertEqual(moved.table.cell(row: 0, col: 0).id, numericID)
        XCTAssertEqual(moved.table.cell(row: 1, col: 0).text, "A")

        let inserted = try XCTUnwrap(DocsTableEdit.run(.insert(before: false), rows: true,
                                                       table: moved.table, range: moved.selection))
        XCTAssertEqual(inserted.table.rows, 4)
        let deleted = try XCTUnwrap(DocsTableEdit.run(.delete, rows: true,
                                                      table: inserted.table, range: inserted.selection))
        XCTAssertEqual(deleted.table.rows, 3)

        let copy = TableCellCopy([deleted.table.cell(row: 0, col: 0), deleted.table.cell(row: 0, col: 1)],
                                 origin: TableAddress(0, 0))
        var pasted = deleted.table
        XCTAssertTrue(copy.paste(into: &pasted, at: TableAddress(2, 0)))
        XCTAssertEqual(pasted.cell(row: 2, col: 0).text, "10")
        XCTAssertEqual(pasted.cell(row: 2, col: 1).text, "20")
        XCTAssertNotEqual(pasted.cell(row: 2, col: 0).id, numericID)

        var withAverage = pasted
        withAverage.setDocsColumnSummary(.average, column: 0)
        pasted.applyGrid(from: withAverage)
        XCTAssertEqual(pasted.docsColumnIDs, withAverage.docsColumnIDs)
        XCTAssertEqual(pasted.docsColumnSummary(forColumn: 0)?.operation, .average)
    }

    func testPhase5FormulaClampAndRowMovePreservesReferences() throws {
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 400, height: 140), rows: 3, columns: 4)
        for (c, value) in ["10", "20", "30", "14"].enumerated() {
            table.updateCell(VeritasTableCell(row: 0, col: c, text: value))
        }
        var sumRange = VeritasTableCell(row: 1, col: 0, text: "=SUM(A1:C1)")
        sumRange.isFormula = true
        table.updateCell(sumRange)
        var sumCells = VeritasTableCell(row: 1, col: 1, text: "=SUM(A1,B1,D1)")
        sumCells.isFormula = true
        table.updateCell(sumCells)

        let draft = TableFormulaDraft(documentID: UUID(), table: table, cell: table.cell(row: 1, col: 0))
        let bad = DocsFormulaPreview.evaluate(draft, source: "=SUM(A1,", closing: nil,
                                              previous: nil, locale: Locale(identifier: "en_US"))
        XCTAssertNotNil(bad.error)
        XCTAssertNil(bad.completion)
        XCTAssertEqual(table.cell(row: 1, col: 0).text, "=SUM(A1:C1)")

        let buffer = DocsFormulaBuffer("=SUM(A1:C1)")
        let clamped = DocsStyleScope.clamp(CGSize(width: 900, height: -900),
                                           panel: CGSize(width: 360, height: 220),
                                           pane: CGSize(width: 400, height: 600))
        XCTAssertEqual(clamped.width, 20, accuracy: 0.001)
        XCTAssertEqual(clamped.height, -380, accuracy: 0.001)
        XCTAssertEqual(buffer.source, "=SUM(A1:C1)")

        table.moveRow(from: 0, to: 1)
        XCTAssertEqual(TableCalculation(table).display(at: TableAddress(0, 0)), "60")
        XCTAssertEqual(TableCalculation(table).display(at: TableAddress(0, 1)), "44")
        table.moveRow(from: 1, to: 0)
        table.moveColumn(from: 3, to: 2)
        let reopened = try JSONDecoder().decode(VeritasTableObject.self, from: JSONEncoder().encode(table))
        XCTAssertEqual(TableCalculation(reopened).display(at: TableAddress(1, 0)), "60")
        XCTAssertEqual(TableCalculation(reopened).display(at: TableAddress(1, 1)), "44")
    }

    func testPhase5FormatCurrencyFillCopyClearAndFontCodeSync() {
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 320, height: 120), rows: 2, columns: 2)
        var source = VeritasTableCell(row: 0, col: 0, text: "10")
        source.numberFormat = TableNumberFormat(.currency, places: 2, grouping: true, currencyCode: "INR")
        source.fillColor = DocsSwatch.blue.fill
        source.docsCode = true
        table.updateCell(source)
        table.resizeDivider(1, by: 24)
        let savedWidths = table.columnWidths

        let copy = TableCellCopy([table.cell(row: 0, col: 0)], origin: TableAddress(0, 0))
        XCTAssertTrue(copy.paste(into: &table, at: TableAddress(1, 0)))
        XCTAssertEqual(table.cell(row: 1, col: 0).numberFormat?.currencyCode, "INR")
        XCTAssertEqual(table.cell(row: 1, col: 0).numberFormat?.places, 2)
        XCTAssertEqual(table.cell(row: 1, col: 0).fillColor, DocsSwatch.blue.fill)
        XCTAssertNotEqual(table.cell(row: 1, col: 0).id, table.cell(row: 0, col: 0).id)

        table.clearFormatting { r, c in r == 0 && c == 0 }
        XCTAssertEqual(table.cell(row: 0, col: 0).text, "10")
        XCTAssertNil(table.cell(row: 0, col: 0).numberFormat)
        XCTAssertNil(table.cell(row: 0, col: 0).fillColor)
        XCTAssertNil(table.cell(row: 0, col: 0).docsCode)
        XCTAssertEqual(table.columnWidths, savedWidths)
        // Copied cell remains independent after clearing formatting on the source.
        XCTAssertEqual(table.cell(row: 1, col: 0).fillColor, DocsSwatch.blue.fill)

        table.resetColumnWidth(0)
        XCTAssertEqual(table.cell(row: 1, col: 0).text, "10")
        XCTAssertEqual(table.cell(row: 1, col: 0).numberFormat?.currencyCode, "INR")
    }

    @MainActor
    func testPhase5CellSlashPageRouteAndCopyIsolation() throws {
        XCTAssertEqual(DocsCellSlashCommand.allCases.count, 13)
        let pageMatches = DocsCellSlashState.filteredEntries(query: "page", row: 0, col: 0, rows: 2, columns: 2)
        XCTAssertEqual(pageMatches.first?.target, .createPage)
        XCTAssertEqual(pageMatches.first?.isEnabled, true)

        let insMatches = DocsCellSlashState.filteredEntries(query: "ins", row: 0, col: 0, rows: 2, columns: 2)
        XCTAssertFalse(insMatches.contains { $0.target == .createPage })

        let disabled = DocsCellSlashState.filteredEntries(
            query: "page", row: 0, col: 0, rows: 2, columns: 2,
            canCreatePage: false, pageDisabledReason: "Clear formula first"
        )
        XCTAssertEqual(disabled.first?.isEnabled, false)
        XCTAssertEqual(disabled.first?.disabledReason, "Clear formula first")

        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 320, height: 120), rows: 2, columns: 2)
        var cell = VeritasTableCell(row: 0, col: 0, text: "/page Test")
        table.updateCell(cell)
        let state = try XCTUnwrap(DocsCellSlashState.detect("/page Test" as NSString,
                                                            selection: NSRange(location: 5, length: 0)))
        let session = DocsCellSlashSession(documentID: UUID(), tableID: table.id, cellID: cell.id,
                                           row: 0, col: 0, revision: 1, state: state)
        XCTAssertTrue(session.acceptsPage(in: table))
        let stripped = DocsCellSlashState.strippedText(cell.text, state: state).trimmingCharacters(in: .whitespaces)
        XCTAssertEqual(stripped, "Test")

        cell.isFormula = true
        table.updateCell(cell)
        XCTAssertFalse(session.acceptsPage(in: table))

        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Parent")
        note.textBlocks = [TextBlock()]
        var cleanTable = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 320, height: 120), rows: 2, columns: 2)
        var cleanCell = VeritasTableCell(row: 0, col: 0, text: "Test")
        cleanTable.updateCell(cleanCell)
        note.tables = [cleanTable]

        var edit = DocsCellPageEdit(note: note, rich: NSAttributedString(string: "Parent"))
        let created = try edit.create(from: cleanCell)
        cleanCell.docsPageID = created.page
        edit.note.tables[0].updateCell(cleanCell)
        let cloned = try edit.clone(created.page)
        XCTAssertNotEqual(cloned, created.page)
        let finished = try edit.finish()
        let reopened = try JSONDecoder().decode(VeritasDocument.self, from: JSONEncoder().encode(finished))
        XCTAssertEqual(DocsCellPages(reopened)[created.page]?.title, "Test")
        XCTAssertEqual(DocsCellPages(reopened)[cloned]?.title, "Test")
    }
}
