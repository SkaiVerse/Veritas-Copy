import XCTest
@testable import DocumentModel

final class DocsExportTests: XCTestCase {
    func testUnicodeFilenamesKeepCompleteClustersAndReserveBundleSuffix() {
        let family = "👩‍👩‍👧‍👧"
        let title = String(repeating: family, count: 80)
        for format in DocsExportFormat.allCases {
            let filename = DocsExportBuilder.sanitizedFilename(title: title, format: format)
            let stem = String(filename.dropLast(1 + format.fileExtension.count))
            XCTAssertEqual(stem, String(repeating: family, count: 200 / family.utf8.count))
            XCTAssertLessThan((stem + ".textbundle").utf8.count, 256)
        }
        XCTAssertEqual(DocsExportBuilder.sanitizedFilename(title: "...", format: .pdf), "Untitled Document.pdf")
        XCTAssertEqual(DocsExportBuilder.sanitizedFilename(title: ".A\nB\u{0}C\u{202E}", format: .markdown), "A-B-C-.md")
        let huge = "e" + String(repeating: "\u{301}", count: 300)
        XCTAssertEqual(DocsExportBuilder.sanitizedFilename(title: huge, format: .pdf), "Untitled Document.pdf")
    }

    func testChildMissingOrMisalignedCannotFallBackToFullBody() {
        let body = "Root\nChild\nFORBIDDEN"
        var doc = VeritasDocument(title: "Book", layoutMode: .textDocument, richBodyPlainText: body)
        let child = TextBlock(kind: .page)
        let root = TextBlock()
        doc.textBlocks = [root, child, TextBlock(depth: 1)]
        for id in [root.id, UUID()] {
            let plan = DocsExportPlan.build(document: doc, title: "Page", body: body,
                                            scope: .activePage, activePageID: id)
            XCTAssertTrue(plan.fragments.isEmpty)
        }
        doc.textBlocks = [root, child]
        let invalid = DocsExportPlan.build(document: doc, title: "Page", body: body,
                                           scope: .activePage, activePageID: child.id)
        XCTAssertTrue(invalid.fragments.isEmpty)
    }

    func testRootAndChildWithoutSubpagesRespectOwnersAndMixedMediaOrder() throws {
        let body = "Root\nA\nInfo\nA1\nNested\nB\nForbidden"
        let blocks = [TextBlock(), TextBlock(kind: .page), TextBlock(depth: 1),
                      TextBlock(kind: .page, depth: 1), TextBlock(depth: 2), TextBlock(kind: .page), TextBlock(depth: 1)]
        var doc = VeritasDocument(title: "Book", layoutMode: .textDocument, richBodyPlainText: body)
        doc.textBlocks = blocks
        let file = DocsFileAttachment(assetFilename: "paper.pdf", displayName: "Paper", fileExtension: "pdf",
                                      byteCount: 1, addedAt: Date(timeIntervalSince1970: 2), blockID: blocks[2].id)
        let sketch = DocsSketchObject(title: "Drawing", drawingFilename: "s.pkdrawing",
                                      createdAt: Date(timeIntervalSince1970: 1), blockID: blocks[2].id)
        doc.docsFiles = [file]
        doc.docsSketches = [sketch]
        let root = DocsExportPlan.build(document: doc, title: "Book", body: body, scope: .wholeDocument,
                                         includeSubpages: false)
        XCTAssertEqual(root.summary.allowedBlockIDs, Set([blocks[0].id]))
        XCTAssertEqual(root.fragments.count, 1)
        let child = DocsExportPlan.build(document: doc, title: "A", body: body, scope: .activePage,
                                          activePageID: blocks[1].id, includeSubpages: false)
        XCTAssertEqual(child.summary.allowedBlockIDs, Set([blocks[1].id, blocks[2].id]))
        XCTAssertEqual(Array(child.fragments.suffix(2)), [.sketch(sketch), .file(file)])
        XCTAssertTrue(child.summary.includedPageIDs.isEmpty)
    }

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

    // 8P.5 / P06 / X01 / X02 / R07-R09
    func testExportPlanOrdersBreaksMediaAndIsolatesSubtreeFromForbiddenSibling() {
        let intro = TextBlock(kind: .paragraph, depth: 0)
        let pageBreak = TextBlock(kind: .paragraph, depth: 0, content: .pageBreak)
        let pageA = TextBlock(kind: .page, depth: 0)
        let aBody = TextBlock(kind: .paragraph, depth: 1)
        let pageA1 = TextBlock(kind: .page, depth: 1)
        let a1Body = TextBlock(kind: .paragraph, depth: 2)
        let pageB = TextBlock(kind: .page, depth: 0)
        let bBody = TextBlock(kind: .paragraph, depth: 1)

        let lines = [
            "END-ROOT",
            "",
            "Page A",
            "Alpha body inside A",
            "Page A1",
            "Nested A1 detail",
            "Page B",
            "FORBIDDEN-B secret"
        ]
        let body = lines.joined(separator: "\n")
        var doc = VeritasDocument(title: "Root Doc", layoutMode: .textDocument, richBodyPlainText: body)
        doc.textBlocks = [intro, pageBreak, pageA, aBody, pageA1, a1Body, pageB, bBody]
        doc.docsFiles = [
            DocsFileAttachment(assetFilename: "a.pdf", displayName: "A-File.pdf", fileExtension: "pdf", byteCount: 1024, blockID: aBody.id),
            DocsFileAttachment(assetFilename: "b.pdf", displayName: "FORBIDDEN-B.pdf", fileExtension: "pdf", byteCount: 2048, blockID: bBody.id)
        ]
        doc.docsSketches = [
            DocsSketchObject(title: "A-Sketch", drawingFilename: "a.pkdrawing", blockID: aBody.id),
            DocsSketchObject(title: "FORBIDDEN-B-Sketch", drawingFilename: "b.pkdrawing", blockID: bBody.id)
        ]
        let index = TextBlockIndex(body, saved: doc.textBlocks)
        var tableA = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 200, height: 80), rows: 1, columns: 1, placement: .anchored, anchorCharIndex: index.starts[3])
        tableA.cells[0].text = "A-CELL"
        var tableB = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 200, height: 80), rows: 1, columns: 1, placement: .anchored, anchorCharIndex: index.starts[7])
        tableB.cells[0].text = "FORBIDDEN-B-CELL"
        doc.tables = [tableA, tableB]

        XCTAssertFalse(DocsExportOptions().newPagePerSubpage)

        // Whole document: ordered traversal, A's table/file/sketch appear BEFORE B's section.
        let whole = DocsExportPlan.build(document: doc, title: doc.title, body: body, scope: .wholeDocument, newPagePerSubpage: false)
        XCTAssertEqual(whole.summary.hardBreakCount, 1)
        XCTAssertEqual(whole.summary.includedPageIDs, [pageA.id, pageA1.id, pageB.id])
        XCTAssertTrue(whole.summary.hasNestedPages)
        let aFileIdx = whole.fragments.firstIndex(where: { if case .file(let f) = $0 { return f.displayName == "A-File.pdf" } else { return false } })
        let bHeaderIdx = whole.fragments.firstIndex(where: { if case .pageSectionHeader(let id, _, _, _, _, _) = $0 { return id == pageB.id } else { return false } })
        XCTAssertNotNil(aFileIdx)
        XCTAssertNotNil(bHeaderIdx)
        XCTAssertLessThan(aFileIdx!, bHeaderIdx!)

        // Active page A: includes A1 + A's media ONLY; zero FORBIDDEN-B or END-ROOT leakage.
        let scopedA = DocsExportPlan.build(document: doc, title: "Page A", body: body, scope: .activePage, activePageID: pageA.id, newPagePerSubpage: true)
        XCTAssertEqual(scopedA.summary.includedPageIDs, [pageA1.id])
        XCTAssertEqual(scopedA.summary.excludedPageCount, 1)
        for fragment in scopedA.fragments {
            switch fragment {
            case .line(let text, _, _, _):
                XCTAssertFalse(text.contains("FORBIDDEN-B"))
                XCTAssertFalse(text.contains("END-ROOT"))
            case .file(let file):
                XCTAssertNotEqual(file.displayName, "FORBIDDEN-B.pdf")
            case .sketch(let sketch):
                XCTAssertNotEqual(sketch.title, "FORBIDDEN-B-Sketch")
            case .table(let table):
                XCTAssertNotEqual(table.cell(row: 0, col: 0).text, "FORBIDDEN-B-CELL")
            case .pageSectionHeader(let id, _, let parent, _, _, let forcesNewPage):
                XCTAssertEqual(id, pageA1.id)
                XCTAssertEqual(parent, .page(pageA.id))
                XCTAssertTrue(forcesNewPage)
            default:
                break
            }
        }
    }

    func testExportPlanOrdersAnchoredPhotoBeforeTable() throws {
        let text = "Owner"
        var doc = VeritasDocument(title: "Media", layoutMode: .textDocument, richBodyPlainText: text)
        let block = TextBlock()
        doc.textBlocks = [block]
        var image = VeritasImageObject(assetFilename: "photo.png",
                                       rect: RectD(x: 0, y: 0, width: 120, height: 80),
                                       placement: .anchored, anchorCharIndex: 0)
        image.id = fixedUUID(10)
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 200, height: 80),
                                       rows: 1, columns: 1, placement: .anchored, anchorCharIndex: 0)
        table.id = fixedUUID(11)
        table.cells[0].text = "Cell"
        doc.images = [image]
        doc.tables = [table]
        let plan = DocsExportPlan.build(document: doc, title: doc.title, body: text, scope: .wholeDocument)
        let imageIndex = try XCTUnwrap(plan.fragments.firstIndex { fragment in
            if case .image(let item) = fragment { return item.id == image.id }
            return false
        })
        let tableIndex = try XCTUnwrap(plan.fragments.firstIndex { fragment in
            if case .table(let item) = fragment { return item.id == table.id }
            return false
        })
        XCTAssertLessThan(imageIndex, tableIndex)
    }

    func testExportEqualTimestampMediaUsesRawUUIDTieBreak() throws {
        let text = "Owner"
        var doc = VeritasDocument(title: "Ties", layoutMode: .textDocument, richBodyPlainText: text)
        let block = TextBlock()
        doc.textBlocks = [block]
        let stamp = Date(timeIntervalSince1970: 500)
        let sketch = DocsSketchObject(id: fixedUUID(1), title: "Sketch", drawingFilename: "s.pkdrawing",
                                      createdAt: stamp, blockID: block.id)
        let file = DocsFileAttachment(id: fixedUUID(2), assetFilename: "f.pdf", displayName: "File.pdf",
                                      fileExtension: "pdf", byteCount: 10, addedAt: stamp, blockID: block.id)
        let link = DocsRichLinkCard(id: fixedUUID(3), urlString: "https://example.com", title: "Link",
                                    blockID: block.id, addedAt: stamp)
        doc.docsSketches = [sketch]
        doc.docsFiles = [file]
        doc.docsLinkCards = [link]
        let plan = DocsExportPlan.build(document: doc, title: doc.title, body: text, scope: .wholeDocument)
        var order = [String]()
        for fragment in plan.fragments {
            switch fragment {
            case .sketch(let item) where item.id == sketch.id: order.append("sketch")
            case .file(let item) where item.id == file.id: order.append("file")
            case .linkCard(let item) where item.id == link.id: order.append("link")
            default: break
            }
        }
        XCTAssertEqual(order, ["sketch", "file", "link"])
    }

    private func fixedUUID(_ value: Int) -> UUID {
        let digits = String(value)
        return UUID(uuidString: "00000000-0000-0000-0000-" + String(repeating: "0", count: 12 - digits.count) + digits)!
    }
}
