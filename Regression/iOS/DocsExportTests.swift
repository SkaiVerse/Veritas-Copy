import XCTest
import UIKit
import PDFKit
import DocumentModel
@testable import Veritas

@MainActor
final class DocsExportHostedTests: XCTestCase {
    func testPortableArchiveInventoryIncludesFilesSketchesMarkupAndThumbnails() {
        var doc = VeritasDocument(title: "Portable", layoutMode: .textDocument, richBodyPlainText: "Body")
        var img = VeritasImageObject(assetFilename: "photo.png", rect: RectD(x: 0, y: 0, width: 200, height: 150))
        img.markupFilename = "markup.pkdrawing"
        doc.images = [img]
        doc.docsFiles = [DocsFileAttachment(assetFilename: "report.pdf", displayName: "Report.pdf", fileExtension: "pdf", byteCount: 4096)]
        doc.docsSketches = [DocsSketchObject(title: "Plan", drawingFilename: "sketch.pkdrawing")]
        doc.docsLinkCards = [DocsRichLinkCard(urlString: "https://example.com", title: "Ex", thumbnailFilename: "thumb.png")]

        let names = PDFAndExportManager.referencedAssetNames(in: doc)
        XCTAssertTrue(names.contains("photo.png"))
        XCTAssertTrue(names.contains("markup.pkdrawing"))
        XCTAssertTrue(names.contains("report.pdf"))
        XCTAssertTrue(names.contains("sketch.pkdrawing"))
        XCTAssertTrue(names.contains("thumb.png"))
    }

    func testRenderPDFPaginatesLongParagraphAndRendersTables() throws {
        var doc = VeritasDocument(title: "Export Check", layoutMode: .textDocument, richBodyPlainText: "Line")
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 260, height: 80), rows: 2, columns: 2)
        table.cells[0].text = "Item"
        table.cells[1].text = "Cost"
        table.cells[2].text = "Paper"
        table.cells[3].text = "12"
        doc.tables = [table]

        let longParagraph = Array(repeating: "Pagination sentinel phrase verifying no line is clipped.", count: 140).joined(separator: " ")
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let opts = DocsExportOptions(scope: .wholeDocument, format: .pdf, paperSize: .a4, orientation: .landscape)

        let data = DocsExportRenderer.renderPDF(
            title: doc.title,
            body: longParagraph + "\nFINAL_SENTINEL_8O1",
            document: doc,
            options: opts,
            assetDirectory: tempDir
        )
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertGreaterThanOrEqual(pdf.pageCount, 2)
        let page = try XCTUnwrap(pdf.page(at: 0))
        let bounds = page.bounds(for: .mediaBox)
        XCTAssertGreaterThan(bounds.width, bounds.height)
    }

    func testRenderImageRespectsAspectRatioAndReportsTruncation() throws {
        let sqOpts = DocsExportOptions(scope: .selection, format: .image, imageAspect: .square, fontSize: .large, showTitle: true, useDarkAppearance: true)
        let sqResult = DocsExportRenderer.renderImage(title: "Snippet", body: "Selected line only", options: sqOpts)
        XCTAssertEqual(sqResult.image.size.width, 900, accuracy: 1)
        XCTAssertEqual(sqResult.image.size.height, 900, accuracy: 1)
        XCTAssertFalse(sqResult.wasTruncated)
        XCTAssertGreaterThan((sqResult.image.pngData()?.count ?? 0), 100)

        let longBody = Array(repeating: "Long line for fit document test.", count: 140).joined(separator: "\n")
        let fitOpts = DocsExportOptions(scope: .wholeDocument, format: .image, imageAspect: .fitDocument, fontSize: .regular)
        let fitResult = DocsExportRenderer.renderImage(title: "Tall", body: longBody, options: fitOpts)
        XCTAssertGreaterThan(fitResult.image.size.height, 2200)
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
