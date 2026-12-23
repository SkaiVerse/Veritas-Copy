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

extension TableEditorTests {
    @MainActor
    func testFormattedTableExportsAndRestoresEditableMetadata() throws {
        var table = fixture()
        table.cells[0].text = "0.25"
        table.setHeaders(row: true, column: true)
        table.setNumberFormat(TableNumberFormat(.percent)) { _, col in col == 1 }
        let rendered = TableNumberFormat(.percent).display(.number(0.75))
        let doc = VeritasDocument(layoutMode: .textDocument, tables: [table])
        let markdown = try XCTUnwrap(PDFAndExportManager.exportTextDocumentMarkdown(document: doc))
        XCTAssertTrue(String(decoding: markdown, as: UTF8.self).contains(rendered))
        let rtf = try XCTUnwrap(PDFAndExportManager.exportTextDocumentRTF(document: doc))
        let rich = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                          documentAttributes: nil)
        XCTAssertTrue(rich.string.contains(rendered))
        let assets = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let pdf = PDFAndExportManager.exportVectorPDF(document: doc, assetDirectory: assets)
        let text = try XCTUnwrap(PDFDocument(data: pdf)?.string)
        XCTAssertTrue(text.contains(rendered))
        let data = try PDFAndExportManager.exportVeritasArchive(document: doc, assetDirectory: assets)
        let restored = try PDFAndExportManager.importVeritasArchive(from: data)
        XCTAssertEqual(restored.document.tables, [table])
        XCTAssertEqual(restored.document.tables.first?.cells.last?.text, "=A1*3")
    }

    @MainActor
    func testClearingAndPastingPreserveFormatUntilExplicitReset() {
        var table = fixture()
        let range = VeritasTableCellRange(tableID: table.id, anchorRow: 0, anchorCol: 1)
        let format = TableNumberFormat(.currency, currencyCode: "INR")
        table.setNumberFormat(format) { range.contains(row: $0, col: $1) }
        VeritasTableRangeHelper.clearCells(in: &table, range: range)
        XCTAssertEqual(table.cells[1].numberFormat, format)
        XCTAssertEqual(TableCalculation(table).display(table.cells[1]), "")
        XCTAssertTrue(VeritasTableRangeHelper.pasteTSV("1250", into: &table, startingAt: range))
        XCTAssertEqual(TableCalculation(table).display(table.cells[1]), format.display(.number(1250)))
        table.clearFormatting { range.contains(row: $0, col: $1) }
        XCTAssertEqual(TableCalculation(table).display(table.cells[1]), "1250")
    }
}
