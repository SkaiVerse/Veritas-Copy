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

    /// Apple PDFKit's text extractor clusters glyphs by baseline and places San Francisco's
    /// low-sitting `_` glyphs on trailing lines (`FOO_BAR` -> `FOO\nBAR\n_`). Accept either
    /// the exact literal or every underscore-delimited part in order plus matching `_` count.
    private func containsPDFSentinel(_ sentinel: String, in text: String) -> Bool {
        if text.contains(sentinel) { return true }
        let parts = sentinel.split(separator: "_").map(String.init)
        let neededUnderscores = sentinel.filter { $0 == "_" }.count
        guard neededUnderscores > 0, text.filter({ $0 == "_" }).count >= neededUnderscores else {
            return false
        }
        var searchStart = text.startIndex
        for part in parts {
            guard let range = text.range(of: part, range: searchStart..<text.endIndex) else { return false }
            searchStart = range.upperBound
        }
        return true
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
        let allText = (0..<pdf.pageCount).compactMap { pdf.page(at: $0)?.string }.joined(separator: "\n")
        XCTAssertTrue(containsPDFSentinel("FINAL_SENTINEL_8O1", in: allText),
                      "Missing FINAL_SENTINEL_8O1 in PDF text (len=\(allText.count)): \(allText.suffix(400))")
        XCTAssertTrue(allText.contains("Item"))
        XCTAssertTrue(allText.contains("Cost"))
        XCTAssertTrue(allText.contains("Paper"))
        XCTAssertTrue(allText.contains("12"))
    }

    // 8P.5 / P06 / X01 / X02 / R07-R09: Hard pageBreak, exact PDFKit XYZ links & scoped isolation.
    func testRenderPDFHonorsPageBreakAndScopedNestedXYZLinks() throws {
        let intro = TextBlock(kind: .paragraph, depth: 0)
        let brk = TextBlock(kind: .paragraph, depth: 0, content: .pageBreak)
        let afterBrk = TextBlock(kind: .paragraph, depth: 0)
        let pageA = TextBlock(kind: .page, depth: 0)
        let aBody = TextBlock(kind: .paragraph, depth: 1)
        let pageA1 = TextBlock(kind: .page, depth: 1)
        let a1Body = TextBlock(kind: .paragraph, depth: 2)
        let pageB = TextBlock(kind: .page, depth: 0)
        let bBody = TextBlock(kind: .paragraph, depth: 1)
        let body = [
            "END-ROOT",
            "",
            "AFTER_BREAK_SENTINEL",
            "Page A",
            "Alpha inside A",
            "Page A1",
            "Nested A1 body",
            "Page B",
            "FORBIDDEN-B"
        ].joined(separator: "\n")

        var doc = VeritasDocument(title: "Handbook Fixture", layoutMode: .textDocument, richBodyPlainText: body)
        doc.textBlocks = [intro, brk, afterBrk, pageA, aBody, pageA1, a1Body, pageB, bBody]
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

        // Whole Doc with newPagePerSubpage = true: break advances sheet + XYZ links connect forward and back.
        let wholeOpts = DocsExportOptions(scope: .wholeDocument, format: .pdf, newPagePerSubpage: true)
        let wholeData = DocsExportRenderer.renderPDF(title: doc.title, body: body, document: doc, options: wholeOpts, assetDirectory: tempDir)
        let wholePDF = try XCTUnwrap(PDFDocument(data: wholeData))
        XCTAssertGreaterThanOrEqual(wholePDF.pageCount, 4)

        let introPage = (0..<wholePDF.pageCount).first { wholePDF.page(at: $0)?.string?.contains("END-ROOT") == true }
        let afterPage = (0..<wholePDF.pageCount).first {
            guard let text = wholePDF.page(at: $0)?.string else { return false }
            return containsPDFSentinel("AFTER_BREAK_SENTINEL", in: text)
        }
        let resolvedIntro = try XCTUnwrap(introPage, "Missing END-ROOT across \(wholePDF.pageCount) pages")
        let allWholeText = (0..<wholePDF.pageCount).compactMap { "P\($0): " + (wholePDF.page(at: $0)?.string ?? "<nil>") }.joined(separator: "\n---\n")
        let resolvedAfter = try XCTUnwrap(afterPage, "Missing AFTER_BREAK_SENTINEL across \(wholePDF.pageCount) pages:\n\(allWholeText.prefix(800))")
        XCTAssertGreaterThan(resolvedAfter, resolvedIntro)

        let goToPairs = (0..<wholePDF.pageCount).flatMap { pageIdx in
            (wholePDF.page(at: pageIdx)?.annotations ?? []).compactMap { ann -> (from: Int, to: Int, y: CGFloat)? in
                guard let goTo = ann.action as? PDFActionGoTo,
                      let destPage = goTo.destination.page else { return nil }
                return (from: pageIdx, to: wholePDF.index(for: destPage), y: goTo.destination.point.y)
            }
        }
        XCTAssertGreaterThanOrEqual(goToPairs.count, 4)
        XCTAssertTrue(goToPairs.contains { $0.to > $0.from }) // Forward card -> child page section
        XCTAssertTrue(goToPairs.contains { $0.to < $0.from }) // Back link -> parent card on earlier sheet
        for pair in goToPairs {
            XCTAssertGreaterThan(pair.y, 0)
        }

        // Active page A: zero FORBIDDEN-B / END-ROOT leakage.
        let aOpts = DocsExportOptions(scope: .activePage, format: .pdf, newPagePerSubpage: false)
        let aData = DocsExportRenderer.renderPDF(title: "Page A", body: "Alpha inside A\nPage A1\nNested A1 body",
                                                 document: doc, options: aOpts, assetDirectory: tempDir,
                                                 activePageID: pageA.id, fullBody: body)
        let aPDF = try XCTUnwrap(PDFDocument(data: aData))
        let aText = (0..<aPDF.pageCount).compactMap { aPDF.page(at: $0)?.string }.joined(separator: "\n")
        XCTAssertTrue(aText.contains("Alpha inside A"))
        XCTAssertTrue(aText.contains("Nested A1 body"))
        XCTAssertFalse(aText.contains("FORBIDDEN-B"))
        XCTAssertFalse(aText.contains("END-ROOT"))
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
