import XCTest
import UIKit
import PDFKit
import DocumentModel
@testable import Veritas

final class TextBreakTests: XCTestCase {
    @MainActor
    func testPlainBodyFallbackKeepsLiteralSource() throws {
        let marker = "[[VERITAS_DIVIDER]]"
        var doc = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Code")
        doc.textBlocks = [TextBlock(content: .code(.plain, marker))]
        let md = try XCTUnwrap(PDFAndExportManager.exportTextDocumentMarkdown(document: doc))
        XCTAssertTrue(String(decoding: md, as: UTF8.self).contains(marker))
        let data = try XCTUnwrap(PDFAndExportManager.exportTextDocumentRTF(document: doc))
        let rich = try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                          documentAttributes: nil)
        XCTAssertTrue(rich.string.contains(marker))
    }

    @MainActor
    func testExplicitBreaksPaginateAndPreserveContent() throws {
        let text = "First sheet\n\nSecond sheet\n\nThird sheet"
        var doc = VeritasDocument(title: "Pagination", layoutMode: .textDocument, richBodyPlainText: text)
        doc.textBlocks = [TextBlock(), TextBlock(content: .pageBreak), TextBlock(content: .code(.python, "print(123)")),
                          TextBlock(content: .pageBreak), TextBlock()]
        let rich = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 16)])
        doc = try TextBlockRTF.saving(rich, into: doc)
        let directory = FileManager.default.temporaryDirectory
        let pdf = try XCTUnwrap(PDFDocument(data: PDFAndExportManager.exportVectorPDF(document: doc, assetDirectory: directory)))
        XCTAssertEqual(pdf.pageCount, 3)
        for (i, title) in ["First", "Second", "Third"].enumerated() {
            XCTAssertTrue(try XCTUnwrap(pdf.page(at: i)?.string).contains(title))
        }
        XCTAssertTrue(try XCTUnwrap(pdf.page(at: 1)?.string).contains("123"))
        let md = try XCTUnwrap(PDFAndExportManager.exportTextDocumentMarkdown(document: doc))
        XCTAssertEqual(String(decoding: md, as: UTF8.self).components(separatedBy: "<!-- pagebreak -->").count, 3)
        doc.textBlocks = nil
        let original = PDFAndExportManager.exportVectorPDF(document: doc, assetDirectory: directory)
        XCTAssertEqual(PDFDocument(data: original)?.pageCount, 1)
    }

    @MainActor
    func testCaretInsertionAndBreakGeometry() throws {
        let note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "AB")
        let target = TextBlockSnapshot(noteID: note.id, index: TextBlockIndex("AB"),
                                       rich: NSAttributedString(string: "AB"), caret: 1)
        var source = VeritasDocument(layoutMode: .textDocument)
        source.textBlocks = [TextBlock(content: .pageBreak)]
        let copy = try TextBlockRTF.insert(source, at: target, into: note, dark: false, width: 400)
        XCTAssertEqual(copy.note.richBodyPlainText, "A\n\nB")
        XCTAssertEqual(copy.note.textBlocks?[1].content, .pageBreak)
        var bands = [CGRect]()
        let item = TextDocAnchoredObject(id: copy.first, charIndex: 2, height: 40, gap: 8, sheetStride: 700)
        let second = TextDocAnchoredObject(id: UUID(), charIndex: 3, height: 100, gap: 10)
        let positions = TextDocAnchoredObject.resolve([second, item], width: 400, lineBottom: { _ in 100 }) { bands.append($0) }
        XCTAssertEqual(bands.first?.maxY, 700)
        XCTAssertEqual(positions[second.id], 710)
    }

    @MainActor
    func testBoardCopyAndIndependentDrawing() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VeritasLibraryStore(rootDirectory: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let board = VeritasDocument(title: "Private board", layoutMode: .whiteboard, paperSize: .whiteboard)
        try store.saveDocument(board)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Whiteboard")
        note.textBlocks = [TextBlock(content: .whiteboard(board.id))]
        try store.saveDocument(note)
        let loaded = try store.loadDocument(id: note.id)
        let index = TextBlockIndex(loaded.richBodyPlainText, saved: loaded.textBlocks)
        let copy = try TextBlockPlan(index, first: index.blocks[0].id, action: .duplicate)
        XCTAssertEqual(copy.parts.map(\.block.content), [.whiteboard(board.id), .whiteboard(board.id)])
        XCTAssertNotEqual(copy.parts[0].block.id, copy.parts[1].block.id)
        note.textBlocks = nil
        try store.saveDocument(note)
        XCTAssertEqual(try store.loadDocument(id: board.id).title, "Private board")
    }
}
