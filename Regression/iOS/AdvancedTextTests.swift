import XCTest
import UIKit
import DocumentModel
import PDFKit
@testable import Veritas

final class AdvancedTextTests: XCTestCase {
    @MainActor
    func testEmbeddedContentAndTextExports() throws {
        let note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "AB")
        let target = TextBlockSnapshot(noteID: note.id, index: TextBlockIndex("AB"),
                                       rich: NSAttributedString(string: "AB"), caret: 1)
        let snippet = "  let count = 123\n// keep spaces"
        let formula = #"\frac{x^2}{\sqrt{2}}"#
        var source = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Code\nEquation")
        source.textBlocks = [TextBlock(content: .code(.swift, snippet)), TextBlock(content: .equation(formula))]
        let result = try TextBlockRTF.insert(source, at: target, into: note, dark: false, width: 420).note
        XCTAssertEqual(result.textBlocks?.compactMap(\.content), source.textBlocks?.compactMap(\.content))
        let md = try XCTUnwrap(PDFAndExportManager.exportTextDocumentMarkdown(document: result))
        let markdown = String(decoding: md, as: UTF8.self)
        XCTAssertTrue(markdown.contains(snippet))
        XCTAssertTrue(markdown.contains("$$\n" + formula + "\n$$"))
        let rtf = try XCTUnwrap(PDFAndExportManager.exportTextDocumentRTF(document: result))
        let body = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf],
                                          documentAttributes: nil)
        XCTAssertTrue(body.string.contains(formula))
        XCTAssertTrue(body.string.contains("let count = 123"))
        let pdf = PDFAndExportManager.exportVectorPDF(document: result, assetDirectory: FileManager.default.temporaryDirectory)
        XCTAssertTrue(try XCTUnwrap(PDFDocument(data: pdf)?.string).contains("123"))
    }

    @MainActor
    func testRenderAndFallback() throws {
        let source = #"\frac{a}{b}"#
        for dark in [true, false] {
            let value = TextContentRenderer.pdf(.equation(source), dark: dark, width: 320)
            let attachment = try XCTUnwrap(value.attribute(.attachment, at: 0, effectiveRange: nil) as? NSTextAttachment)
            XCTAssertGreaterThan(attachment.bounds.height, 20)
            XCTAssertLessThanOrEqual(attachment.bounds.width, 320)
            XCTAssertEqual(TextContentRenderer.pdf(.equation("bad{"), dark: dark, width: 320).string, "bad{")
            let highlighted = TextContentRenderer.code("let a = 2", language: .swift, dark: dark)
            let font = try XCTUnwrap(highlighted.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
            XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
        }
    }
}
