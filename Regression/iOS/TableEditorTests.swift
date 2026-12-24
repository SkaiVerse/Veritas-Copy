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

extension TableEditorTests {
    @MainActor
    func testDisjointCellColorsKeepFormulaAndRespectLocks() {
        var table = fixture()
        table.addRow()
        let selection = VeritasTableCellRange(tableID: table.id, anchorRow: 0, anchorCol: 1,
            customCells: [VeritasTableCellCoord(row: 0, col: 1), VeritasTableCellCoord(row: 1, col: 0)])
        let ink = ColorRGBA(hex: "#3551AA")
        VeritasTableRangeHelper.applyColor(ink, key: \.textColor, to: &table, range: selection)
        VeritasTableRangeHelper.applyFill(.white, to: &table, range: selection)
        XCTAssertEqual(table.cells.map(\.textColor), [nil, ink, ink, nil])
        XCTAssertEqual(table.cells.map(\.fillColor), [nil, .white, .white, nil])
        XCTAssertEqual(TableCalculation(table).display(table.cells[1]), "369")
        table.isLocked = true
        let before = table
        VeritasTableRangeHelper.applyColor(nil, key: \.textColor, to: &table, range: selection)
        VeritasTableRangeHelper.applyFill(nil, to: &table, range: selection)
        XCTAssertEqual(table, before)
    }

    @MainActor
    func testCustomColumnPDFPositionAndArchive() throws {
        let assets = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        func resultX(_ document: VeritasDocument) throws -> CGFloat {
            let data = PDFAndExportManager.exportVectorPDF(document: document, assetDirectory: assets)
            let pdf = try XCTUnwrap(PDFDocument(data: data))
            let result = try XCTUnwrap(pdf.findString("369", withOptions: []).first)
            let page = try XCTUnwrap(result.pages.first)
            return result.bounds(for: page).minX
        }
        var table = fixture()
        let initial = try resultX(VeritasDocument(layoutMode: .textDocument, tables: [table]))
        table.resizeDivider(1, by: 50)
        table.bandColor = ColorRGBA(hex: "#27A87F", alpha: 0.18)
        table.headerColor = .white
        table.borderWidth = 2
        table.setHeaders(row: false, column: true)
        let document = VeritasDocument(layoutMode: .textDocument, tables: [table])
        XCTAssertEqual(try resultX(document) - initial, 50, accuracy: 1)
        let data = try PDFAndExportManager.exportVeritasArchive(document: document, assetDirectory: assets)
        let restored = try PDFAndExportManager.importVeritasArchive(from: data)
        XCTAssertEqual(restored.document.tables, [table])
    }
}

extension TableEditorTests {
    @MainActor
    func testDepartedTableEditorRejectsTextFormulaAndUndoCallbacks() {
        var text = "Current"
        var edits = 0
        let editor = TableCellTextEditorView(
            text: Binding(get: { text }, set: { text = $0 }), fontSize: 15, isBold: false,
            textColor: .label, textAlignment: .left, cellLabel: "B2", isCurrent: { false },
            onStartFormula: { edits += 1 }, onBeginFirstEdit: { edits += 1 },
            onCommit: { edits += 1 }, onNavigate: { _ in edits += 1 })
        let coordinator = editor.makeCoordinator()
        let field = TableCellUITextView(frame: .zero, textContainer: nil)
        field.text = ""
        XCTAssertFalse(coordinator.textView(field, shouldChangeTextIn: NSRange(location: 0, length: 0),
                                            replacementText: "="))
        field.text = "Old"
        coordinator.textViewDidChange(field)
        coordinator.textViewDidEndEditing(field)
        XCTAssertEqual(text, "Current")
        XCTAssertEqual(edits, 0)
    }

    @MainActor
    func testExcelSourceAndCacheSurviveArchiveAndClearOnExternalPaste() throws {
        var table = fixture()
        table.cells[1].importSpreadsheetFormula("Sheet2!A1", worksheet: "Sheet1", worksheetRow: 0,
            localRows: [0: 0], columns: 2, cachedValue: "93")
        let document = VeritasDocument(layoutMode: .textDocument, tables: [table])
        let assets = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let archive = try PDFAndExportManager.exportVeritasArchive(document: document, assetDirectory: assets)
        let restored = try PDFAndExportManager.importVeritasArchive(from: archive)
        XCTAssertEqual(restored.document.tables, [table])
        let markdown = try XCTUnwrap(PDFAndExportManager.exportTextDocumentMarkdown(document: document))
        let output = String(decoding: markdown, as: UTF8.self)
        XCTAssertTrue(output.contains("#UNSUPPORTED! (cached: 93)"))
        XCTAssertFalse(output.contains("Sheet2!A1"))
        let range = VeritasTableCellRange(tableID: table.id, anchorRow: 0, anchorCol: 1)
        XCTAssertTrue(VeritasTableRangeHelper.pasteTSV("=1+2", into: &table, startingAt: range))
        XCTAssertNil(table.cells[1].spreadsheetFormula)
        XCTAssertEqual(TableCalculation(table).display(table.cells[1]), "=1+2")
    }
}
