import XCTest
@testable import DocumentModel

final class DocsExportTests: XCTestCase {
    func testSanitizedFilenameStripsPathCharactersAndAppliesExtension() {
        XCTAssertEqual(
            DocsExportBuilder.sanitizedFilename(title: "Q4/Plan: Draft?", format: .markdown),
            "Q4-Plan- Draft-.md"
        )
        XCTAssertEqual(
            DocsExportBuilder.sanitizedFilename(title: "   ", format: .pdf),
            "Untitled Document.pdf"
        )
    }

    func testScopedMarkdownExcludesPrivateSiblingsAndConvertsTaskMarkers() {
        var doc = VeritasDocument(title: "Roadmap", layoutMode: .textDocument, richBodyPlainText: "Secret sibling\n○ Ship 8M.5")
        doc.docsFiles = [DocsFileAttachment(assetFilename: "a.pdf", displayName: "Spec.pdf", fileExtension: "pdf", byteCount: 2048)]
        let opts = DocsExportOptions(scope: .selection, format: .markdown, showTitle: false, includeFrontmatter: true)
        let md = DocsExportBuilder.buildMarkdown(title: "Roadmap", body: "○ Ship 8M.5\n☑ Done item", document: doc, options: opts)
        XCTAssertTrue(md.contains("---\ntitle: \"Roadmap\""))
        XCTAssertTrue(md.contains("scope: selection"))
        XCTAssertTrue(md.contains("- [ ] Ship 8M.5"))
        XCTAssertTrue(md.contains("- [x] Done item"))
        XCTAssertFalse(md.contains("Secret sibling"))
        XCTAssertFalse(md.contains("Spec.pdf"))
    }

    func testWholeDocHTMLIsEscapedAndRespectsDarkAppearance() {
        let doc = VeritasDocument(title: "A <B> & \"C\"", layoutMode: .textDocument, richBodyPlainText: "")
        let opts = DocsExportOptions(scope: .wholeDocument, format: .html, showTitle: true, useDarkAppearance: true)
        let html = DocsExportBuilder.buildHTML(
            title: doc.title,
            body: "<script>alert(1)</script>\n☑ Checked",
            document: doc,
            options: opts
        )
        XCTAssertTrue(html.contains("A &lt;B&gt; &amp; &quot;C&quot;"))
        XCTAssertTrue(html.contains("&lt;script&gt;alert(1)&lt;/script&gt;"))
        XCTAssertFalse(html.contains("<script>alert(1)</script>"))
        XCTAssertTrue(html.contains("background: #141416"))
    }

    func testOmissionWarningsReflectActualDocumentContentsAndPrivacyDefaults() {
        var doc = VeritasDocument(title: "Complex", layoutMode: .textDocument, richBodyPlainText: "Hi")
        let nested = TextBlock(kind: .page, depth: 0)
        let board = TextBlock(kind: .paragraph, depth: 0, content: .whiteboard(UUID()))
        doc.textBlocks = [nested, board]
        doc.tables = [VeritasTableObject(rect: RectD(x: 0, y: 0, width: 400, height: 100), rows: 2, columns: 10)]
        var img = VeritasImageObject(assetFilename: "p.png", rect: RectD(x: 0, y: 0, width: 100, height: 100))
        img.markupFilename = "m.pkdrawing"
        doc.images = [img]
        doc.docsFiles = [DocsFileAttachment(assetFilename: "f.docx", displayName: "Doc.docx", fileExtension: "docx", byteCount: 1000)]

        let defaults = DocsExportOptions()
        XCTAssertFalse(defaults.includeCollectionPreviews)

        let mdWarnings = DocsExportBuilder.omissionWarnings(
            for: doc,
            options: DocsExportOptions(scope: .wholeDocument, format: .markdown)
        )
        XCTAssertTrue(mdWarnings.contains(where: { $0.contains("nested page") }))
        XCTAssertTrue(mdWarnings.contains(where: { $0.contains("Whiteboards") }))
        XCTAssertTrue(mdWarnings.contains(where: { $0.contains("Wide tables") }))
        XCTAssertTrue(mdWarnings.contains(where: { $0.contains("Photo markup") }))
        XCTAssertTrue(mdWarnings.contains(where: { $0.contains("attached file") }))
    }

    func testPaperSizeAndOrientationDimensions() {
        let letterPortrait = DocsExportOptions(paperSize: .letter, orientation: .portrait).pageSizePoints
        let letterLandscape = DocsExportOptions(paperSize: .letter, orientation: .landscape).pageSizePoints
        XCTAssertEqual(letterPortrait.width, 612)
        XCTAssertEqual(letterPortrait.height, 792)
        XCTAssertEqual(letterLandscape.width, 792)
        XCTAssertEqual(letterLandscape.height, 612)

        let a4 = DocsExportOptions(paperSize: .a4, orientation: .portrait).pageSizePoints
        XCTAssertEqual(a4.width, 595.2, accuracy: 0.1)
        XCTAssertEqual(a4.height, 841.8, accuracy: 0.1)
    }
}
