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
        var doc = VeritasDocument(title: "Roadmap", layoutMode: .textDocument, richBodyPlainText: "Secret sibling\n○ Ship 8O.1")
        doc.docsFiles = [DocsFileAttachment(assetFilename: "a.pdf", displayName: "Spec.pdf", fileExtension: "pdf", byteCount: 2048)]
        let opts = DocsExportOptions(scope: .selection, format: .markdown, showTitle: false, includeFrontmatter: true)
        let md = DocsExportBuilder.buildMarkdown(title: "Roadmap", body: "○ Ship 8O.1\n☑ Done item", document: doc, options: opts)
        XCTAssertTrue(md.contains("---\ntitle: \"Roadmap\""))
        XCTAssertTrue(md.contains("scope: selection"))
        XCTAssertTrue(md.contains("- [ ] Ship 8O.1"))
        XCTAssertTrue(md.contains("- [x] Done item"))
        XCTAssertFalse(md.contains("Secret sibling"))
        XCTAssertFalse(md.contains("Spec.pdf"))
    }

    func testFailClosedScopedResolutionNeverFallsBackToWholeBody() {
        let missingSel = DocsExportScopedContent.resolve(
            scope: .selection,
            documentTitle: "Private",
            wholeBody: "TOP SECRET NEIGHBOR",
            activePageTitle: nil,
            activePageChildrenBody: nil,
            selectedText: "   ",
            selectedBlockLines: nil
        )
        XCTAssertFalse(missingSel.isAvailable)
        XCTAssertFalse(missingSel.body.contains("TOP SECRET NEIGHBOR"))

        let missingPage = DocsExportScopedContent.resolve(
            scope: .activePage,
            documentTitle: "Private",
            wholeBody: "TOP SECRET NEIGHBOR",
            activePageTitle: nil,
            activePageChildrenBody: nil,
            selectedText: nil,
            selectedBlockLines: nil
        )
        XCTAssertFalse(missingPage.isAvailable)
        XCTAssertEqual(missingPage.body, "")
    }

    func testPageTitleNeverDuplicatesOrSurvivesShowTitleOff() {
        let resolved = DocsExportScopedContent.resolve(
            scope: .activePage,
            documentTitle: "Root",
            wholeBody: "UniquePageTitle\nChild line",
            activePageTitle: "UniquePageTitle",
            activePageChildrenBody: "Child line",
            selectedText: nil,
            selectedBlockLines: nil
        )
        let doc = VeritasDocument(title: "Root", layoutMode: .textDocument, richBodyPlainText: "")
        let withTitle = DocsExportBuilder.buildMarkdown(
            title: resolved.title, body: resolved.body, document: doc,
            options: DocsExportOptions(scope: .activePage, format: .markdown, showTitle: true)
        )
        let withoutTitle = DocsExportBuilder.buildMarkdown(
            title: resolved.title, body: resolved.body, document: doc,
            options: DocsExportOptions(scope: .activePage, format: .markdown, showTitle: false)
        )
        XCTAssertEqual(withTitle.components(separatedBy: "UniquePageTitle").count - 1, 1)
        XCTAssertEqual(withoutTitle.components(separatedBy: "UniquePageTitle").count - 1, 0)
    }

    func testWholeDocHTMLAndMarkdownIncludeTablesAndRespectCollectionPreviews() {
        var doc = VeritasDocument(title: "A <B> & \"C\"", layoutMode: .textDocument, richBodyPlainText: "")
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 200, height: 80), rows: 2, columns: 2)
        table.cells[0].text = "Col1"
        table.cells[1].text = "Col2"
        table.cells[2].text = "V1"
        table.cells[3].text = "V2"
        doc.tables = [table]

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
        XCTAssertTrue(html.contains("<table>"))
        XCTAssertTrue(html.contains("Col1"))

        let md = DocsExportBuilder.buildMarkdown(
            title: "Doc", body: "", document: doc,
            options: DocsExportOptions(scope: .wholeDocument, format: .markdown)
        )
        XCTAssertTrue(md.contains("| Col1 | Col2 |"))
        XCTAssertTrue(md.contains("| V1 | V2 |"))
    }

    func testImageAspectAndFontSizeOptions() {
        let sq = DocsExportOptions(format: .image, imageAspect: .square, fontSize: .large)
        XCTAssertEqual(sq.imageCanvasSize.width, 900)
        XCTAssertEqual(sq.imageCanvasSize.fixedHeight, 900)
        XCTAssertEqual(sq.fontSize.bodyPointSize, 21)

        let fit = DocsExportOptions(format: .image, imageAspect: .fitDocument, fontSize: .small)
        XCTAssertNil(fit.imageCanvasSize.fixedHeight)
        XCTAssertEqual(fit.fontSize.bodyPointSize, 14)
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
        doc.docsSketches = [DocsSketchObject(title: "Arch", drawingFilename: "s.pkdrawing")]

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
        XCTAssertTrue(mdWarnings.contains(where: { $0.contains("sketch") }))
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

    func testTextBundleManifestDeduplicatesCollidingFilenames() {
        var doc = VeritasDocument(title: "Bundle Note", layoutMode: .textDocument, richBodyPlainText: "Café ☕")
        doc.docsFiles = [
            DocsFileAttachment(assetFilename: "sha1.pdf", displayName: "Report.pdf", fileExtension: "pdf", byteCount: 10),
            DocsFileAttachment(assetFilename: "sha2.pdf", displayName: "Report.pdf", fileExtension: "pdf", byteCount: 20)
        ]
        let opts = DocsExportOptions(scope: .wholeDocument, format: .markdown)
        let bundle = DocsTextBundleManifest.build(title: doc.title, body: doc.richBodyPlainText, document: doc, options: opts)
        XCTAssertTrue(bundle.infoJSON.contains("\"version\": 2"))
        XCTAssertTrue(bundle.markdown.contains("Café ☕"))
        XCTAssertEqual(bundle.assets.map(\.bundleRelativePath), ["assets/Report.pdf", "assets/Report-2.pdf"])
        XCTAssertTrue(bundle.markdown.contains("(assets/Report.pdf)"))
        XCTAssertTrue(bundle.markdown.contains("(assets/Report-2.pdf)"))
    }
}
