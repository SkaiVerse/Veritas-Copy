import XCTest
import SwiftUI
import DocumentModel
@testable import Veritas

final class DocsFormulaTests: XCTestCase {
    @MainActor
    func testFunctionHelpCoversThePickerAndRespectsCaretBoundaries() {
        for name in TableFormulaEditor.functions {
            XCTAssertFalse(DocsFormulaHelp.detail(name).isEmpty, name)
        }
        XCTAssertNotEqual(DocsFormulaHelp.detail("COUNT"), DocsFormulaHelp.detail("COUNTA"))
        XCTAssertTrue(DocsFormulaBuffer("=AVERAGE(C").offersCompletion)
        XCTAssertFalse(DocsFormulaBuffer("=SUM(\"C").offersCompletion)
        var buffer = DocsFormulaBuffer("=COUNT(A1)")
        let original = buffer.source
        for offset in [2, 3, 6] {
            buffer.edit(original, selection: NSRange(location: offset, length: 0))
            XCTAssertFalse(buffer.offersCompletion)
        }
        buffer.edit(original, selection: NSRange(location: 1, length: 5))
        XCTAssertFalse(buffer.offersCompletion)
        XCTAssertEqual(buffer.source, original)
    }

    func testRangeUsesOneMeasuredFrameAndSeparatePicksNeverEncloseGaps() throws {
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 780, height: 152),
                                       rows: 3, columns: 27)
        table.resizeDivider(1, by: 12)
        let layout = DocsGridLayout(table, rect: table.rect, available: 520)
        var buffer = DocsFormulaBuffer("=SUM(")
        buffer.choose(.range)
        buffer.select(a, dragStart: c)
        let expected = VeritasTableCellRange(tableID: table.id, anchorRow: 0, anchorCol: 0, extentRow: 0, extentCol: 2)
        XCTAssertEqual(try XCTUnwrap(layout.formulaBox(buffer.pick, in: table)), layout.box(expected))
        buffer.select(a, dragStart: a)
        XCTAssertNil(layout.formulaBox(buffer.pick, in: table))
        buffer.choose(.cells)
        buffer.select(c)
        buffer.select(TableAddress(1, 26))
        XCTAssertEqual(buffer.source, "=SUM(A1,C1,AA2")
        XCTAssertNil(layout.formulaBox(buffer.pick, in: table))
        XCTAssertFalse(buffer.pick?.contains(b) == true)
    }

    func testCompactReferenceControlsRespectPaneAndTextSize() {
        XCTAssertTrue(DocsFormulaPlacement.compactTools(width: 340, size: .large))
        XCTAssertTrue(DocsFormulaPlacement.compactTools(width: 800, size: .xLarge))
        XCTAssertFalse(DocsFormulaPlacement.compactTools(width: 339, size: .large))
        XCTAssertFalse(DocsFormulaPlacement.compactTools(width: 800, size: .xxLarge))
        XCTAssertFalse(DocsFormulaPlacement.compactTools(width: 800, size: .accessibility1))
    }

    func testC01FormulaPanelAvoidsVisibleDestinationAndClampsToPane() {
        let panel = CGSize(width: 390, height: 215)
        let pane = CGSize(width: 860, height: 520)
        for cell in [CGRect(x: 12, y: 62, width: 130, height: 44),
                     CGRect(x: 680, y: 414, width: 130, height: 44),
                     CGRect(x: 20, y: 186, width: 130, height: 150)] {
            let shift = DocsFormulaPlacement.offset(cell: cell, panel: panel, pane: pane)
            let box = CGRect(x: (pane.width - panel.width) / 2 + shift.width,
                             y: pane.height - panel.height + shift.height, width: panel.width, height: panel.height)
            XCTAssertTrue(CGRect(origin: .zero, size: pane).contains(box))
            XCTAssertFalse(cell.intersects(box))
        }
        XCTAssertEqual(DocsFormulaPlacement.offset(cell: nil, panel: panel, pane: pane), .zero)
        XCTAssertEqual(DocsFormulaPlacement.offset(cell: CGRect(x: 0, y: -400, width: 80, height: 40),
                                                   panel: panel, pane: pane), .zero)
    }

    private let a = TableAddress(0, 0), b = TableAddress(0, 1), c = TableAddress(0, 2)
    private let d = TableAddress(0, 3), v = TableAddress(0, 21)

    private func fixture(_ third: Int = 18, rows: Int = 3) -> TableFormulaDraft {
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 480, height: 200), rows: rows, columns: 22)
        for (address, value) in [(a, 12), (b, 14), (c, third), (d, 7), (v, 3)] {
            var cell = table.cell(row: address.row, col: address.col)
            cell.text = String(value)
            table.updateCell(cell)
        }
        return TableFormulaDraft(documentID: UUID(), table: table, cell: table.cell(row: 1, col: 0))
    }

    private func preview(_ draft: TableFormulaDraft, _ buffer: DocsFormulaBuffer) -> DocsFormulaPreview {
        DocsFormulaPreview.evaluate(draft, source: buffer.source, closing: buffer.closedCandidate,
                                    previous: nil, locale: Locale(identifier: "en_US"))
    }

    func testTapExtendReverseAndManualClose() {
        let draft = fixture()
        var buffer = DocsFormulaBuffer("=SUM(")
        buffer.select(a)
        buffer.choose(.range)
        for point in [b, c, b, c] {
            buffer.select(point)
            XCTAssertEqual(buffer.source, "=SUM(A1:" + point.name)
        }
        buffer.select(a, dragStart: c)
        XCTAssertTrue(buffer.pick?.contains(b) == true)
        let result = preview(draft, buffer)
        XCTAssertEqual(result.completion, "=SUM(A1:C1)")
        XCTAssertEqual(result.calculation.value(at: draft.address), .number(44))
        buffer.insert(")")
        XCTAssertEqual(buffer.source, "=SUM(A1:C1)")
        XCTAssertNil(preview(draft, buffer).completion)
        XCTAssertNil(buffer.pick)
        XCTAssertEqual(draft.table.cell(row: 1, col: 0).text, "")
    }

    func testOrderedMembersRestoreSelectionAndArgumentDelimiters() {
        let draft = fixture()
        var buffer = DocsFormulaBuffer("=SUM(")
        buffer.choose(.cells)
        for point in [a, b, d, v] { buffer.select(point) }
        XCTAssertEqual(buffer.source, "=SUM(A1,B1,D1,V1")
        XCTAssertEqual(preview(draft, buffer).calculation.value(at: draft.address), .number(36))
        buffer.select(b)
        XCTAssertEqual(buffer.source, "=SUM(A1,D1,V1")
        XCTAssertEqual(preview(draft, buffer).calculation.value(at: draft.address), .number(22))
        buffer.select(b)
        XCTAssertEqual(buffer.source, "=SUM(A1,D1,V1,B1")
        XCTAssertEqual(preview(draft, buffer).calculation.value(at: draft.address), .number(36))
        let source = "=ROUND(SUM(\"📝,)\",C1,$D$1),2)+7"
        let range = (source as NSString).range(of: "C1")
        buffer.edit(source, selection: range)
        buffer.select(v)
        buffer.select(a)
        XCTAssertEqual(buffer.source, "=ROUND(SUM(\"📝,)\",V1,A1,$D$1),2)+7")
        buffer.select(v)
        buffer.select(a)
        XCTAssertEqual(buffer.source, source)
        XCTAssertEqual(buffer.selection, range)
    }

    func testCaretOperatorsSuggestionsQuotesAndInvalidLists() {
        var buffer = DocsFormulaBuffer("=SU")
        buffer.insert("SUM(", completing: "SUM")
        buffer.select(a)
        buffer.insert("+")
        buffer.select(b)
        XCTAssertEqual(buffer.source, "=SUM(A1+B1")
        let text = buffer.source
        buffer.edit(text, selection: (text as NSString).range(of: "A1"))
        buffer.select(v)
        XCTAssertEqual(buffer.source, "=SUM(V1+B1")
        for source in ["=", "=1+", "=ROUND(", "=SUM(ABS(", "=SUM(1+", "=SUM(\"text,("] {
            var invalid = DocsFormulaBuffer(source)
            invalid.choose(.cells)
            invalid.select(a)
            XCTAssertEqual(invalid.source, source)
            XCTAssertNotNil(invalid.hint)
        }
        var quoted = DocsFormulaBuffer("=SUM(\"A1\"\"B1\",C1)")
        let literal = quoted.source
        quoted.edit(literal, selection: (literal as NSString).range(of: "B1"))
        quoted.select(d)
        XCTAssertEqual(quoted.source, literal)
    }

    func testV19AverageDependencyFailuresAndRecovery() throws {
        let sample = fixture(45)
        let draft = TableFormulaDraft(documentID: sample.documentID, table: sample.table,
                                      cell: sample.table.cell(row: 1, col: 1))
        for invalid in ["=SUM(A1,", "=B2", "=SUM(B2)", "=SUM(Z99)", "=1/0", "=SUM(A1))", "A1"] {
            let result = preview(draft, DocsFormulaBuffer(invalid))
            XCTAssertNil(result.completion)
            XCTAssertNotNil(result.error)
        }
        var buffer = DocsFormulaBuffer("=AVERAGE(")
        buffer.choose(.range)
        buffer.select(a, dragStart: c)
        let result = preview(draft, buffer)
        XCTAssertEqual(result.completion, "=AVERAGE(A1:C1)")
        XCTAssertEqual(try XCTUnwrap(result.calculation.value(at: draft.address).numeric), 71.0 / 3, accuracy: 1e-10)
        XCTAssertEqual(result.calculation.references(at: draft.address), Set([a, b, c]))
        var grid = draft.table
        var broken = grid.cell(row: 0, col: 0)
        broken.text = "=1/0"
        broken.isFormula = true
        grid.updateCell(broken)
        let changed = TableFormulaDraft(documentID: draft.documentID, table: grid, cell: draft.cell)
        XCTAssertEqual(preview(changed, DocsFormulaBuffer("=A1")).error, .zero)
    }

    func testSourceAfterCopyInsertionAndSort() throws {
        let draft = fixture()
        var grid = draft.table
        grid.updateCell(draft.editedCell("=SUM(A1:C1)"))
        let copy = TableCellCopy([grid.cell(row: 1, col: 0)], origin: draft.address)
        XCTAssertTrue(copy.paste(into: &grid, at: TableAddress(1, 1)))
        XCTAssertEqual(grid.cell(row: 1, col: 1).text, "=SUM(B1:D1)")
        grid.insertRow(at: 0)
        XCTAssertEqual(grid.cell(row: 2, col: 0).text, "=SUM(A2:C2)")
        grid.sortRows(byColumn: 0, ascending: false, keepingFirstRow: false)
        let restored = try JSONDecoder().decode(VeritasTableObject.self, from: JSONEncoder().encode(grid))
        XCTAssertEqual(restored.cell(row: 0, col: 0).id, draft.cell.id)
        XCTAssertEqual(restored.cell(row: 0, col: 0).text, "=SUM(A2:C2)")
        XCTAssertEqual(TableCalculation(restored).value(at: a), .number(44))
        XCTAssertEqual(TableCalculation(restored).value(at: b), .number(39))
    }

    @MainActor
    func testRevisionLockCompositionAndCancelledPreview() {
        let sample = fixture()
        var note = VeritasDocument(layoutMode: .textDocument, tables: [sample.table])
        let draft = TableFormulaDraft(documentID: note.id, table: sample.table, cell: sample.cell)
        let session = DocsFormulaSession(draft, revision: 7)
        session.composing = true
        session.select(a)
        XCTAssertEqual(session.buffer.source, "=")
        session.composing = false
        session.select(a)
        XCTAssertEqual(session.buffer.source, "=A1")
        XCTAssertTrue(session.accepts(note, revision: 7))
        XCTAssertFalse(session.accepts(note, revision: 8))
        XCTAssertEqual(note.tables[0], sample.table)
        note.tables[0].isLocked = true
        XCTAssertFalse(session.accepts(note, revision: 7))
        note.tables[0].isLocked = false
        note.tables[0].cells[0].text = "42"
        XCTAssertFalse(session.accepts(note, revision: 7))
    }

    func testLargeTablePreviewCost() {
        let draft = fixture(rows: 500)
        let buffer = DocsFormulaBuffer("=SUM(A1:V1)")
        measure {
            XCTAssertEqual(self.preview(draft, buffer).calculation.value(at: draft.address), .number(54))
        }
    }
}
