import XCTest
import SwiftUI
import UIKit
import DocumentModel
@testable import Veritas

final class DocsTableInspectorTests: XCTestCase {
    private func fixture(_ size: Int = 5) -> VeritasTableObject {
        VeritasTableObject(rect: RectD(x: 20, y: 42, width: 530, height: 250),
                           rows: size, columns: size, placement: .anchored, anchorCharIndex: 9)
    }

    private func cell(_ table: VeritasTableObject, _ row: Int, _ column: Int) -> VeritasTableCellRange {
        .init(tableID: table.id, anchorRow: row, anchorCol: column)
    }

    @MainActor
    func testVisibleMenuAnchorExcludesGapsAndClipsAtViewport() throws {
        let grid = fixture()
        let layout = DocsGridLayout(grid, rect: grid.rect, available: 320)
        let selection = VeritasTableCellRange(tableID: grid.id, anchorRow: 0, anchorCol: 0,
            customCells: [.init(row: 0, col: 0), .init(row: 3, col: 3)])
        let gap = layout.box(cell(grid, 1, 1))
        XCTAssertNil(layout.menuBox(selection, visible: gap))
        let target = layout.box(cell(grid, 3, 3))
        let shown = try XCTUnwrap(layout.menuBox(selection, visible: target))
        XCTAssertEqual(shown.minX, target.minX, accuracy: 0.001)
        XCTAssertEqual(shown.minY, target.minY, accuracy: 0.001)
        let viewport = target.insetBy(dx: 8, dy: 5)
        let clipped = try XCTUnwrap(layout.menuBox(.axis(grid), visible: viewport))
        XCTAssertEqual(clipped.width, viewport.width, accuracy: 0.001)
        XCTAssertEqual(clipped.height, viewport.height, accuracy: 0.001)
        XCTAssertFalse(DocsTableInspector.sideBySide(width: 375, accessible: false))
        XCTAssertTrue(DocsTableInspector.sideBySide(width: 820, accessible: false))
        XCTAssertFalse(DocsTableInspector.sideBySide(width: 820, accessible: true))
        // Clip 14 shows Edit Table, Select Cells and Format. The range
        // action sits beneath the Cell, Column and Row choices.
        XCTAssertEqual(DocsTableInspector.commandColumns(width: 308, size: .large), 3)
        XCTAssertEqual(DocsTableInspector.commandColumns(width: 290, size: .large), 3)
        XCTAssertEqual(DocsTableInspector.commandColumns(width: 289, size: .large), 2)
        XCTAssertEqual(DocsTableInspector.commandColumns(width: 250, size: .large), 2)
        XCTAssertEqual(DocsTableInspector.commandColumns(width: 308, size: .xxxLarge), 2)
        XCTAssertEqual(DocsTableInspector.commandColumns(width: 308, size: .accessibility1), 1)
    }

    func testBoundsLockStaleAndSoleAxisGuards() throws {
        for rows in [true, false] {
            var grid = fixture(1)
            let one = cell(grid, 0, 0)
            for op in [DocsTableEdit.Operation.delete, .move(backward: true), .move(backward: false)] {
                XCTAssertNil(DocsTableEdit.run(op, rows: rows, table: grid, range: one))
            }
            let edit = try XCTUnwrap(DocsTableEdit.run(.insert(before: false), rows: rows, table: grid, range: one))
            XCTAssertEqual(rows ? edit.table.rows : edit.table.columns, 2)
            XCTAssertEqual(rows ? edit.selection.anchorRow : edit.selection.anchorCol, 1)
            XCTAssertEqual(edit.table.anchorCharIndex, 9)
            XCTAssertEqual(edit.table.rect.width, grid.rect.width)
            XCTAssertNil(DocsTableEdit.run(.delete, rows: rows, table: edit.table, range: .axis(edit.table)))
            XCTAssertNil(DocsTableEdit.run(.insert(before: false), rows: rows, table: grid, range: edit.selection))
            XCTAssertNil(DocsTableEdit.run(.insert(before: true), rows: rows, table: fixture(), range: one))
            grid.isLocked = true
            XCTAssertNil(DocsTableEdit.run(.insert(before: true), rows: rows, table: grid, range: one))
        }
    }

    func testRepeatedAxisOperationsFollowIdentityAndRewriteReferences() throws {
        var grid = fixture()
        var input = grid.cell(row: 1, col: 1)
        input.text = "14"
        grid.updateCell(input)
        var formula = grid.cell(row: 4, col: 4)
        formula.text = "=B2+1"
        formula.isFormula = true
        grid.updateCell(formula)
        let right = try XCTUnwrap(DocsTableEdit.run(.move(backward: false), rows: false, table: grid,
                                                     range: cell(grid, 1, 1)))
        XCTAssertEqual(right.table.cell(row: 1, col: 2).id, input.id)
        XCTAssertEqual(right.table.cell(row: 4, col: 4).text, "=C2+1")
        let inserted = try XCTUnwrap(DocsTableEdit.run(.insert(before: true), rows: true, table: right.table,
                                                        range: right.selection))
        XCTAssertEqual(inserted.table.cell(row: 5, col: 4).text, "=C3+1")
        XCTAssertEqual(inserted.table.cell(row: 2, col: 2).id, input.id)
        XCTAssertEqual(TableCalculation(inserted.table).value(at: TableAddress(5, 4)), .number(15))
        let deleted = try XCTUnwrap(DocsTableEdit.run(.delete, rows: true, table: inserted.table,
                                                      range: cell(inserted.table, 2, 2)))
        XCTAssertEqual(deleted.table.cell(row: 4, col: 4).text, "=#REF!+1")
        XCTAssertEqual(TableCalculation(deleted.table).value(at: TableAddress(4, 4)), .error(.reference))
        XCTAssertEqual(grid.cell(row: 4, col: 4), formula)
    }

    func testSparseMoveAndDeleteKeepUnselectedAxisAndWidths() throws {
        var grid = fixture()
        grid.resizeDivider(2, by: 9)
        let selection = VeritasTableCellRange(tableID: grid.id, anchorRow: 0, anchorCol: 0,
            customCells: [.init(row: 1, col: 1), .init(row: 3, col: 3)])
        let moved = try XCTUnwrap(DocsTableEdit.run(.move(backward: false), rows: false, table: grid, range: selection))
        XCTAssertEqual(moved.selection.axisIndices(false), [2, 4])
        XCTAssertEqual(moved.selection.cellCount, 2)
        XCTAssertFalse(moved.selection.contains(row: 2, col: 3))
        XCTAssertEqual(moved.table.cell(row: 1, col: 2).id, grid.cell(row: 1, col: 1).id)
        XCTAssertEqual(moved.table.cell(row: 3, col: 4).id, grid.cell(row: 3, col: 3).id)
        let deleted = try XCTUnwrap(DocsTableEdit.run(.delete, rows: false, table: moved.table, range: moved.selection))
        XCTAssertEqual(deleted.table.columns, 3)
        XCTAssertEqual(deleted.table.rect.width, grid.rect.width)
        XCTAssertEqual(deleted.table.cell(row: 2, col: 1).id, grid.cell(row: 2, col: 2).id)
        XCTAssertTrue(deleted.selection.fits(deleted.table))
    }

    func testMixedSparseStylesUseOnlyCapturedMembersAndPreserveImportedCache() throws {
        var grid = fixture()
        grid.cells.removeAll { $0.row == 3 && $0.col == 3 }
        var imported = grid.cell(row: 0, col: 0)
        imported.importSpreadsheetFormula("Other!A1", worksheet: "Data", worksheetRow: 0,
                                          localRows: [0: 0], columns: 5, cachedValue: "93")
        imported.docsFont = "Mono"
        imported.isBold = true
        grid.updateCell(imported)
        let scope = VeritasTableCellRange(tableID: grid.id, anchorRow: 0, anchorCol: 0,
            customCells: [.init(row: 0, col: 0), .init(row: 3, col: 3)])
        let request = DocsStyleRequest(tab: .cell, table: grid, selection: scope)
        XCTAssertEqual(Set(request.samples(in: grid).map(\.isBold)), [false, true])
        XCTAssertEqual(request.previewMembers(), scope.resolvedCells.sorted())
        var draft = grid
        let percent = TableNumberFormat(.percent, places: 3, grouping: false)
        draft.applyDocsTrait(\.numberFormat, value: percent, range: scope)
        draft.applyDocsTrait(\.docsFont, value: "Round", range: scope)
        draft.setHeaders(row: true, column: true)
        draft.bandColor = ColorRGBA(r: 0.4, g: 0.2, b: 0.6, a: 0.25)
        XCTAssertEqual(draft.cell(row: 3, col: 3).numberFormat, percent)
        XCTAssertEqual(draft.cell(row: 1, col: 1), grid.cell(row: 1, col: 1))
        XCTAssertEqual(draft.cell(row: 0, col: 0).spreadsheetFormula?.cachedValue, "93")
        XCTAssertTrue(request.accepts(grid, selection: scope))
        XCTAssertFalse(request.accepts(fixture(), selection: scope))
        XCTAssertFalse(request.accepts(grid, selection: cell(grid, 0, 0)))
        XCTAssertFalse(request.accepts(draft, selection: scope))
        draft.clearFormatting { scope.contains(row: $0, col: $1) }
        XCTAssertEqual(draft.cell(row: 0, col: 0).spreadsheetFormula, imported.spreadsheetFormula)
        XCTAssertEqual(draft.cell(row: 0, col: 0).text, imported.text)
        XCTAssertTrue(draft.hasHeaderRow && draft.hasHeaderColumn)
        XCTAssertNotNil(draft.bandColor)
        XCTAssertEqual(grid.cells.count, 24)
    }

    @MainActor
    func testDarkAndCompactStylePanelsMountWithoutWriting() throws {
        let grid = fixture()
        let range = VeritasTableCellRange.axis(grid, column: 1)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; window.rootViewController = nil }
        for tab in DocsStyleTab.allCases {
            let request = DocsStyleRequest(tab: tab, table: grid, selection: range)
            let panel = DocsTableFormat(request: request, darkPaper: true, invert: true,
                                        valid: { $0 == grid && $1 == range }, cancel: {}) { _ in
                XCTFail("Preview wrote a table")
            }
            let paper = DocsTablePaper(background: Color(white: 0.18), foreground: .mint)
            for surface in [nil, Optional(paper)] {
                let host = UIHostingController(rootView: panel.environment(\.docsTablePaper, surface)
                    .frame(width: 300, height: 460))
                window.rootViewController = host
                window.isHidden = false
                host.view.layoutIfNeeded()
                XCTAssertNotNil(host.view.window)
            }
        }
    }
}
