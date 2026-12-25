import XCTest
import UIKit
import PDFKit
import DocumentModel
@testable import Veritas

@MainActor
final class DocsExportHostedTests: XCTestCase {
    func testRenderPDFRespectsOrientationAndProducesValidDocument() throws {
        let doc = VeritasDocument(title: "Export Check", layoutMode: .textDocument, richBodyPlainText: "Line one\n☑ Done")
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let opts = DocsExportOptions(scope: .wholeDocument, format: .pdf, paperSize: .a4, orientation: .landscape)

        let data = DocsExportRenderer.renderPDF(
            title: doc.title,
            body: doc.richBodyPlainText,
            document: doc,
            options: opts,
            assetDirectory: tempDir
        )
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertGreaterThanOrEqual(pdf.pageCount, 1)
        let page = try XCTUnwrap(pdf.page(at: 0))
        let bounds = page.bounds(for: .mediaBox)
        XCTAssertGreaterThan(bounds.width, bounds.height)
    }

    func testRenderImageProducesNonEmptyPNG() throws {
        let opts = DocsExportOptions(scope: .selection, format: .image, showTitle: true, useDarkAppearance: true)
        let image = DocsExportRenderer.renderImage(title: "Snippet", body: "Selected line only", options: opts)
        let png = try XCTUnwrap(image.pngData())
        XCTAssertGreaterThan(png.count, 100)
        XCTAssertGreaterThan(image.size.width, 500)
    }

    func testRenderRTFDataDecodesBackToText() throws {
        let opts = DocsExportOptions(scope: .selection, format: .rtf, showTitle: true)
        let rtf = DocsExportRenderer.renderRTFData(title: "Title", body: "Only this paragraph", options: opts)
        let decoded = try NSAttributedString(
            data: rtf,
            options: [.documentType: NSAttributedString.DocumentType.rtf],
            documentAttributes: nil
        )
        XCTAssertTrue(decoded.string.contains("Only this paragraph"))
    }
}
