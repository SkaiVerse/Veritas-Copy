import XCTest
import UIKit
import SwiftUI
import DocumentModel
@testable import Veritas

final class DocsTableTests: XCTestCase {
    private func fixture() -> VeritasTableObject {
        var grid = VeritasTableObject(rect: RectD(x: 0, y: 12, width: 320, height: 208), rows: 5, columns: 4)
        for (i, amount) in [140, 360, 140].enumerated() {
            var cell = grid.cell(row: i + 1, col: 3)
            cell.text = String(amount)
            grid.updateCell(cell)
        }
        var total = grid.cell(row: 4, col: 3)
        total.text = "=SUM(D2:D4)"
        total.isFormula = true
        total.numberFormat = TableNumberFormat(.currency)
        grid.updateCell(total)
        grid.placement = .anchored
        grid.anchorCharIndex = 2
        return grid
    }

    @MainActor
    func testWideDocsGridEdgesHeadersAndTallRows() throws {
        for count in [1, 4, 22, 28] {
            var grid = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 720, height: 420), rows: 10, columns: count)
            let before = grid
            let compact = DocsGridLayout(grid, rect: grid.rect, available: 318)
            XCTAssertEqual(compact.totalWidth, 318)
            XCTAssertEqual(compact.edges.count, 11)
            if count >= 22 { XCTAssertGreaterThan(compact.width, compact.viewport) }
            XCTAssertEqual(grid, before)
            grid.setHeaders(row: true, column: true)
            if count > 1 {
                grid.resizeDivider(1, by: 4)
                grid.resizeDivider(count - 1, by: -4)
            }
            var text = grid.cell(row: 8, col: 0)
            text.text = "Tall\nsecond\nthird\nfourth"
            grid.updateCell(text)
            let layout = DocsGridLayout(grid, rect: grid.rect, available: 318)
            XCTAssertGreaterThan(layout.rowHeight(8), layout.rowHeight(9))
            XCTAssertEqual(layout.hit(.init(x: -20, y: -12)), VeritasTableCellCoord(row: 0, col: 0))
            XCTAssertEqual(layout.hit(.init(x: layout.width + 10, y: layout.height + 50)),
                           VeritasTableCellCoord(row: 9, col: count - 1))
            for c in 0..<count {
                let scope = VeritasTableCellRange(tableID: grid.id, anchorRow: 9, anchorCol: c)
                let frame = layout.box(scope)
                XCTAssertEqual(layout.hit(.init(x: frame.minX, y: frame.minY)), VeritasTableCellCoord(row: 9, col: c))
                XCTAssertEqual(layout.hit(.init(x: frame.midX, y: frame.midY)).col, c)
            }
            if count == 28 {
                XCTAssertEqual(TableAddress(8, 25).name, "Z9")
                XCTAssertEqual(TableAddress(9, 26).name, "AA10")
                let visible = layout.visibleRows(top: -layout.edges[8] * 2, height: 210, zoom: 2, editing: 0)
                XCTAssertTrue(visible.contains(8))
                XCTAssertTrue(visible.contains(0))
                XCTAssertFalse(visible.contains(3))
            }
            XCTAssertEqual(grid.rows, 10)
            XCTAssertEqual(grid.columns, count)
        }
    }

    func testRangeReversalSparseSwitchAndModifiers() throws {
        let id = UUID()
        let a = VeritasTableCellCoord(row: 0, col: 0)
        let c = VeritasTableCellCoord(row: 2, col: 2)
        let first = try XCTUnwrap(DocsPickMode.range.pick(id, at: c, previous: nil))
        let reverse = try XCTUnwrap(DocsPickMode.range.pick(id, at: a, previous: first))
        XCTAssertEqual(reverse.anchorRow, 2)
        XCTAssertEqual(reverse.docsLabel, "A1:C3 · 9")
        XCTAssertEqual(DocsPickMode.normal.pick(id, at: a, previous: first, shift: true), reverse)
        let sparse = try XCTUnwrap(DocsPickMode.cells.pick(id, at: a, previous: first))
        XCTAssertEqual(sparse.docsLabel, "A1, C3 · 2")
        XCTAssertFalse(sparse.isRectangle)
        XCTAssertEqual(DocsPickMode.normal.pick(id, at: a, previous: first, toggle: true), sparse)
        let restart = try XCTUnwrap(DocsPickMode.range.pick(id, at: a, previous: sparse))
        XCTAssertEqual(restart.cellCount, 1)
        XCTAssertNil(DocsPickMode.cells.pick(id, at: a, previous: restart))
        XCTAssertEqual(DocsPickMode.range.pick(UUID(), at: a, previous: first)?.cellCount, 1)
        XCTAssertFalse(sparse.contains(row: 1, col: 1))
    }

    func testKeyboardGridGrowthKeepsOwnerAndDoesNotRepeat() throws {
        var grid = fixture()
        let original = grid
        let tab = try XCTUnwrap(DocsGridStep.edge(.tab, table: grid, row: 1, col: 3))
        XCTAssertNil(DocsGridStep.edge(.backtab, table: grid, row: 1, col: 3))
        XCTAssertNil(DocsGridStep.edge(.escape, table: grid, row: 4, col: 3))
        XCTAssertNil(DocsGridStep.edge(.enter, table: grid, row: 2, col: 0))
        tab.apply(to: &grid)
        tab.apply(to: &grid)
        XCTAssertEqual(grid.columns, 5)
        XCTAssertEqual(grid.rect.width, original.rect.width)
        XCTAssertEqual(tab.destination, .init(tableID: grid.id, row: 1, col: 4))
        let down = try XCTUnwrap(DocsGridStep.edge(.enter, table: grid, row: 4, col: 1))
        down.apply(to: &grid)
        XCTAssertEqual(grid.rows, 6)
        XCTAssertEqual(down.destination, .init(tableID: grid.id, row: 5, col: 1))
        XCTAssertEqual(grid.cell(row: 1, col: 3).id, original.cell(row: 1, col: 3).id)
        grid.isLocked = true
        XCTAssertNil(DocsGridStep.edge(.tab, table: grid, row: 0, col: 4))
        var other = fixture()
        tab.apply(to: &other)
        XCTAssertEqual(other.columns, 4)
    }

    func testDocsTablePresetsAndBounds() throws {
        let commands = TextDocSlashOption.filtered(query: "/table")
        XCTAssertEqual(commands.first?.id, "table")
        let presets = commands.filter { $0.dimensions != nil }
        XCTAssertEqual(presets.count, 8)
        for (i, option) in presets.enumerated() {
            guard case .insert(.table(let grid)) = option.route else { return XCTFail("Missing grid") }
            XCTAssertEqual(grid.rows, i + 2)
            XCTAssertEqual(grid.columns, i + 2)
        }
        for query in ["0x1", "10x2", "2x28", "1x", "3xx4"] {
            XCTAssertFalse(TextDocSlashOption.filtered(query: query).contains { $0.dimensions != nil })
        }
    }

    func testGuttersAndCustomMembership() {
        let grid = fixture()
        let row = VeritasTableCellRange.axis(grid, row: 1)
        XCTAssertEqual(row.docsLabel, "A2:D2 · 4")
        XCTAssertEqual(VeritasTableCellRange.axis(grid, column: 3).docsLabel, "D1:D5 · 5")
        XCTAssertEqual(VeritasTableCellRange.axis(grid).cellCount, 20)
        XCTAssertTrue(row.isRectangle)
        let sparse = VeritasTableCellRange(tableID: grid.id, anchorRow: 0, anchorCol: 0,
            customCells: [.init(row: 2, col: 2), .init(row: 0, col: 0)])
        XCTAssertEqual(sparse.docsLabel, "A1, C3 · 2")
        XCTAssertFalse(sparse.isRectangle)
        var draft = grid
        draft.applyDocsTrait(\.isItalic, value: true, range: sparse)
        XCTAssertTrue(draft.cell(row: 0, col: 0).isItalic)
        XCTAssertTrue(draft.cell(row: 2, col: 2).isItalic)
        XCTAssertFalse(draft.cell(row: 1, col: 1).isItalic)
        XCTAssertTrue(VeritasTableRangeHelper.deleteSelectedRows(in: &draft, range: sparse))
        XCTAssertEqual(draft.rows, 3)
        XCTAssertEqual(draft.cell(row: 0, col: 0).id, grid.cell(row: 1, col: 0).id)
    }

    func testDuplicateKeepsFormulaAndAnchorButOwnsItsCells() {
        let source = fixture()
        let copy = source.docsCopy(below: 236)
        XCTAssertEqual(copy.rect.y, 236)
        XCTAssertNotEqual(copy.id, source.id)
        XCTAssertEqual(copy.anchorCharIndex, source.anchorCharIndex)
        XCTAssertTrue(copy.isAnchored)
        XCTAssertTrue(Set(source.cells.map(\.id)).isDisjoint(with: copy.cells.map(\.id)))
        let calculation = TableCalculation(copy, locale: Locale(identifier: "en_US"))
        XCTAssertEqual(calculation.display(at: TableAddress(4, 3)), "$640.00")
        XCTAssertEqual(calculation.references(at: TableAddress(4, 3)),
                       Set([TableAddress(1, 3), TableAddress(2, 3), TableAddress(3, 3)]))
    }

    func testStyleDraftRejectsDifferentSelectionLockAndStaleGrid() {
        var grid = fixture()
        let scope = VeritasTableCellRange.axis(grid, column: 2)
        let request = DocsStyleRequest(tab: .cell, table: grid, selection: scope)
        XCTAssertTrue(request.accepts(grid, selection: scope))
        XCTAssertFalse(request.accepts(grid, selection: nil))
        grid.isLocked = true
        XCTAssertFalse(request.accepts(grid, selection: scope))
        grid.applyDocsTrait(\.isBold, value: true, range: scope)
        XCTAssertFalse(grid.cell(row: 2, col: 2).isBold)
        grid.isLocked = false
        grid.setHeaders(row: true, column: false)
        XCTAssertFalse(request.accepts(grid, selection: scope))
        XCTAssertFalse(request.table.hasHeaderRow)
    }

    func testThreeTabDraftKeepsSourceAndIndependentResets() {
        let grid = fixture()
        var draft = grid
        let range = VeritasTableCellRange.axis(grid, column: 3)
        draft.applyDocsTrait(\.alignmentRaw, value: 2, range: range)
        draft.setHeaders(row: true, column: true)
        draft.bandColor = DocsSwatch.blue.fill
        draft.setNumberFormat(TableNumberFormat(.number, places: 3)) { range.contains(row: $0, col: $1) }
        draft.resetTableAppearance()
        XCTAssertTrue(draft.hasHeaderRow && draft.hasHeaderColumn)
        let total = draft.cell(row: 4, col: 3)
        XCTAssertEqual(total.text, "=SUM(D2:D4)")
        XCTAssertEqual(total.alignmentRaw, 2)
        XCTAssertEqual(total.numberFormat?.places, 3)
        XCTAssertEqual(grid.cell(row: 4, col: 3).numberFormat?.kind, .currency)
        XCTAssertEqual(draft.rect, grid.rect)
        XCTAssertEqual(draft.cells.map(\.id), grid.cells.map(\.id))
    }

    func testImportedFormulaReplacementRequiresConsent() {
        var grid = fixture()
        grid.cells[1].importSpreadsheetFormula("Sheet2!A1", worksheet: "Sheet1", worksheetRow: 0,
            localRows: [0: 0], columns: 4, cachedValue: "93")
        var document = VeritasDocument(layoutMode: .textDocument, tables: [grid])
        let draft = TableFormulaDraft(documentID: document.id, table: grid, cell: grid.cells[1])
        XCTAssertTrue(draft.matches(document))
        XCTAssertFalse(draft.needsImportWarning(for: draft.initialSource))
        XCTAssertTrue(draft.needsImportWarning(for: "=2+3"))
        XCTAssertNil(draft.editedCell("=2+3").spreadsheetFormula)
        XCTAssertEqual(draft.cell.spreadsheetFormula?.cachedValue, "93")
        document.tables[0].isLocked = true
        XCTAssertFalse(draft.matches(document))
    }

    func testStaleAndNeverWrittenCoordinates() {
        var grid = fixture()
        let last = VeritasTableCellRange.axis(grid, row: grid.rows - 1)
        XCTAssertTrue(last.fits(grid))
        grid.removeRow(at: grid.rows - 1)
        XCTAssertFalse(last.fits(grid))
        let retired = grid
        grid.applyDocsTrait(\.isBold, value: true, range: last)
        XCTAssertEqual(retired, grid)
        let scope = VeritasTableCellRange(tableID: grid.id, anchorRow: 1, anchorCol: 1)
        XCTAssertNil(scope.togglingCell(row: 1, col: 1))
        grid.cells.removeAll { $0.row == 1 && ($0.col == 1 || $0.col == 2) }
        let stored = grid.cells.count
        grid.applyDocsTrait(\.isUnderline, value: true, range: scope)
        XCTAssertEqual(grid.cells.count, stored + 1)
        XCTAssertTrue(grid.cell(row: 1, col: 1).isUnderline)
        XCTAssertFalse(grid.cells.contains { $0.row == 1 && $0.col == 2 })
    }

    @MainActor
    func testQuickStyleStartsANewTypingGroupOnTheSameField() {
        var text = ""
        var history: [String] = []
        func editor(group: Int) -> TableCellTextEditorView {
            TableCellTextEditorView(text: Binding(get: { text }, set: { text = $0 }),
                fontSize: 15, isBold: group != 0, textColor: .label, textAlignment: .left,
                undoGroup: group, onBeginFirstEdit: { history.append(text) }, onNavigate: { _ in })
        }
        let coordinator = editor(group: 0).makeCoordinator()
        let field = TableCellUITextView(frame: .zero, textContainer: nil)
        coordinator.textViewDidBeginEditing(field)
        for (group, value) in [(0, "A"), (0, "AB"), (1, "ABC"), (1, "ABCD")] {
            coordinator.parent = editor(group: group)
            field.text = value
            coordinator.textViewDidChange(field)
        }
        XCTAssertEqual(text, "ABCD")
        XCTAssertEqual(history, ["", "AB"])
    }

    @MainActor
    func testCompactControlsDoNotCommitOnPresentation() throws {
        let grid = fixture()
        let note = VeritasDocument(layoutMode: .textDocument, tables: [grid])
        let range = VeritasTableCellRange.axis(grid, column: 3)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        defer { window.isHidden = true; window.rootViewController = nil }
        func present<V: View>(_ view: V) {
            let host = UIHostingController(rootView: view.frame(width: 340, height: 490))
            window.rootViewController = host
            window.isHidden = false
            host.view.layoutIfNeeded()
            XCTAssertNotNil(host.view.window)
        }
        present(DocsTableBar(table: grid, selection: range, modifying: false,
                             valid: { _, _ in true }, perform: { _ in XCTFail("Unexpected action") }))
        let one = VeritasTableCellRange(tableID: grid.id, anchorRow: 0, anchorCol: 0)
        present(DocsTableBar(table: grid, selection: one, modifying: false, modern: true, popup: true,
                             valid: { _, _ in true }, perform: { _ in XCTFail("Opening a cell menu changed the grid") }))
        for tab in DocsStyleTab.allCases {
            present(TableAppearanceSheet(table: grid, range: range, docsTab: tab) { _ in XCTFail("Unexpected style") })
        }
        let draft = TableFormulaDraft(documentID: note.id, table: grid, cell: grid.cell(row: 4, col: 3))
        present(TableFormulaEditor(draft: draft, docs: true, document: .constant(note)) { _ in
            XCTFail("Unexpected formula")
            return false
        })
        present(AdvancedTextPreview(content: .equation("x^2"), dark: true, readOnly: true) { XCTFail() })
    }
}
