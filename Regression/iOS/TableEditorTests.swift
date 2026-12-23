import XCTest
import PDFKit
import UIKit
import SwiftUI
import DocumentModel
@testable import Veritas

final class TableEditorTests: XCTestCase {
    @MainActor
    func testEqualsStartsDraftWithoutWritingOrPushingUndo() {
        var starts = 0, edits = 0
        let editor = TableCellTextEditorView(text: .constant(""), fontSize: 15, isBold: false,
            textColor: .label, textAlignment: .left, onStartFormula: { starts += 1 },
            onBeginFirstEdit: { edits += 1 }, onNavigate: { _ in })
        let coordinator = editor.makeCoordinator()
        let field = TableCellUITextView(frame: .zero, textContainer: nil)
        let start = NSRange(location: 0, length: 0)
        XCTAssertFalse(coordinator.textView(field, shouldChangeTextIn: start, replacementText: "="))
        XCTAssertTrue(coordinator.textView(field, shouldChangeTextIn: start, replacementText: "=A1"))
        field.text = "old"
        XCTAssertTrue(coordinator.textView(field, shouldChangeTextIn: start, replacementText: "="))
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(edits, 0)
        XCTAssertEqual(field.text, "old")
    }
}

extension TableEditorTests {
    private func fixture() -> VeritasTableObject {
        var table = VeritasTableObject(rect: RectD(x: 12, y: 24, width: 300, height: 80), rows: 1, columns: 2)
        table.cells[0].text = "123"
        table.cells[1].text = "=A1*3"
        table.cells[1].isFormula = true
        return table
    }

    @MainActor
    func testExternalTSVStaysLiteralAndClearResetsIntent() {
        var table = fixture()
        let range = VeritasTableCellRange(tableID: table.id, anchorRow: 0, anchorCol: 1)
        XCTAssertTrue(VeritasTableRangeHelper.pasteTSV("=A1+2", into: &table, startingAt: range))
        XCTAssertNil(table.cells[1].isFormula)
        XCTAssertEqual(TableCalculation(table).display(table.cells[1]), "=A1+2")
        table.cells[1].isFormula = true
        VeritasTableRangeHelper.clearCells(in: &table, range: range)
        XCTAssertNil(table.cells[1].isFormula)
        XCTAssertEqual(table.cells[1].text, "")
    }

    @MainActor
    func testFormulaExportAndPortableArchive() throws {
        let table = fixture()
        let assets = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let doc = VeritasDocument(layoutMode: .textDocument, tables: [table])
        let data = try XCTUnwrap(PDFAndExportManager.exportTextDocumentMarkdown(document: doc))
        let markdown = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(markdown.contains("| 123 | 369 |"))
        XCTAssertFalse(markdown.contains("=A1*3"))
        let bytes = PDFAndExportManager.exportVectorPDF(document: doc, assetDirectory: assets)
        let text = try XCTUnwrap(PDFDocument(data: bytes)?.string)
        XCTAssertTrue(text.contains("369"))
        XCTAssertFalse(text.contains("=A1*3"))
        let archive = try PDFAndExportManager.exportVeritasArchive(document: doc, assetDirectory: assets)
        let restored = try PDFAndExportManager.importVeritasArchive(from: archive)
        XCTAssertEqual(restored.document.tables, [table])
    }
}
