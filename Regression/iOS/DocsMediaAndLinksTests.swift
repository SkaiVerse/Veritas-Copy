import XCTest
import UIKit
import DocumentModel
@testable import Veritas

@MainActor
final class DocsMediaAndLinksHostedTests: XCTestCase {
    func testInspectorIndexesDocsFilesAndRichLinkCards() {
        var doc = VeritasDocument(title: "Research", layoutMode: .textDocument, richBodyPlainText: "Summary line")
        let file = DocsFileAttachment(
            assetFilename: "hash-abc.docx",
            displayName: "Page 1.docx",
            fileExtension: "docx",
            byteCount: 275 * 1024
        )
        let card = DocsRichLinkCard(
            urlString: "https://example.com/guide",
            title: "Offline Guide",
            snippet: "Local summary",
            displayStyle: .regular
        )
        doc.docsFiles = [file]
        doc.docsLinkCards = [card]

        let rich = NSAttributedString(string: "Summary line", attributes: [.font: UIFont.systemFont(ofSize: 15.5)])
        let index = TextBlockIndex(rich.string, saved: [TextBlock(kind: .paragraph, depth: 0)])
        let snap = TextBlockSnapshot(noteID: doc.id, index: index, rich: rich, caret: 0)

        let attachments = DocsInspectorProjection.attachments(document: doc, snapshot: snap)
        XCTAssertTrue(attachments.contains(where: { $0.kind == .file && $0.title == "Page 1.docx" }))
        XCTAssertTrue(attachments.contains(where: { $0.kind == .link && $0.title == "Offline Guide" }))

        let hits = DocsInspectorProjection.find(query: "Page 1.docx", document: doc, snapshot: snap, attachments: attachments)
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.title, "Page 1.docx")
    }

    func testImageDisplayFitSizeAndMarkupRemainNonDestructive() {
        var img = VeritasImageObject(
            assetFilename: "immutable-photo.png",
            rect: RectD(x: 0, y: 0, width: 280, height: 180)
        )
        img.displayFit = .fit
        img.displaySize = .large
        img.markupFilename = "overlay-strokes.pkdrawing"
        img.caption = "Annotated mountain view"

        XCTAssertEqual(img.assetFilename, "immutable-photo.png")
        XCTAssertEqual(img.displayFit, .fit)
        XCTAssertEqual(img.displaySize, .large)
        XCTAssertNotEqual(img.assetFilename, img.markupFilename)
        XCTAssertEqual(img.caption, "Annotated mountain view")
    }

    func testMetadataExtractorHandlesMalformedAndRelativeContentSafely() {
        XCTAssertNil(DocsMediaValidation.extractHTMLTitle(from: "<html><head></head><body>No title</body></html>"))
        XCTAssertNil(DocsMediaValidation.extractHTMLDescription(from: ""))
        XCTAssertEqual(
            DocsMediaValidation.extractHTMLTitle(from: "<title>  Hello &quot;World&quot;  </title>"),
            "Hello \"World\""
        )
    }
}
