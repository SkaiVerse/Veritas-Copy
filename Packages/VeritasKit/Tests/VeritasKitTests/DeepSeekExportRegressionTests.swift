import XCTest
@testable import DocumentModel

final class DeepSeekExportRegressionTests: XCTestCase {
    func testRootOrphanMediaSurvivesWhenSubpagesAreExcluded() {
        let body = "Root\nChild"
        var doc = VeritasDocument(title: "Root", layoutMode: .textDocument, richBodyPlainText: body)
        doc.textBlocks = [TextBlock(), TextBlock(kind: .page, depth: 0)]
        doc.tables = [VeritasTableObject(rect: RectD(x: 0, y: 0, width: 100, height: 40), rows: 1, columns: 1)]
        doc.images = [VeritasImageObject(assetFilename: "root.png",
                                         rect: RectD(x: 0, y: 0, width: 10, height: 10))]
        doc.docsFiles = [DocsFileAttachment(assetFilename: "root.pdf", displayName: "Root.pdf",
                                            fileExtension: "pdf", byteCount: 4)]
        let excluded = DocsExportPlan.build(document: doc, title: "Root", body: body,
                                            scope: .wholeDocument, includeSubpages: false).fragments
        XCTAssertTrue(excluded.contains { if case .table = $0 { return true }; return false })
        XCTAssertTrue(excluded.contains { if case .image = $0 { return true }; return false })
        XCTAssertTrue(excluded.contains { if case .file = $0 { return true }; return false })
        let included = DocsExportPlan.build(document: doc, title: "Root", body: body,
                                            scope: .wholeDocument, includeSubpages: true).fragments
        XCTAssertTrue(included.contains { if case .image = $0 { return true }; return false })
        let active = DocsExportPlan.build(document: doc, title: "Child", body: body,
                                          scope: .activePage, activePageID: doc.textBlocks?[1].id,
                                          includeSubpages: false).fragments
        XCTAssertFalse(active.contains { if case .image = $0 { return true }; return false })
    }

    func testRootOnlyExportRejectsUnknownAndChildOwners() {
        let body = "Root\nChild\nPrivate"
        let blocks = [TextBlock(), TextBlock(kind: .page), TextBlock(depth: 1)]
        var note = VeritasDocument(title: "Root", layoutMode: .textDocument, richBodyPlainText: body)
        note.textBlocks = blocks
        let rootFile = DocsFileAttachment(assetFilename: "public.pdf", displayName: "Public",
                                           fileExtension: "pdf", byteCount: 1)
        var child = rootFile
        child.id = UUID()
        child.blockID = blocks[2].id
        var stale = rootFile
        stale.id = UUID()
        stale.blockID = UUID()
        note.docsFiles = [child, stale, rootFile]
        note.images = [VeritasImageObject(assetFilename: "stale.png",
            rect: RectD(x: 0, y: 0, width: 10, height: 10), placement: .anchored, anchorCharIndex: 500)]
        let plan = DocsExportPlan.build(document: note, title: "Root", body: body,
                                        scope: .wholeDocument, includeSubpages: false)
        let files = plan.fragments.compactMap { fragment -> DocsFileAttachment? in
            guard case .file(let file) = fragment else { return nil }
            return file
        }
        XCTAssertEqual(files, [rootFile])
        XCTAssertFalse(plan.fragments.contains { if case .image = $0 { return true }; return false })
    }

    func testMarkdownFrontmatterEscapesBackslashesAndControlCharacters() {
        let doc = VeritasDocument(title: "C:\\path", layoutMode: .textDocument)
        let options = DocsExportOptions(scope: .wholeDocument, format: .markdown,
                                        showTitle: false, includeFrontmatter: true)
        let pathMarkdown = DocsExportBuilder.buildMarkdown(title: "C:\\path", body: "",
                                                           document: doc, options: options)
        XCTAssertTrue(pathMarkdown.contains("title: \"C:\\\\path\""))
        let controlTitle = "Line1\nLine2\t\"q\""
        let controlMarkdown = DocsExportBuilder.buildMarkdown(title: controlTitle, body: "",
                                                             document: doc, options: options)
        XCTAssertTrue(controlMarkdown.contains("title: \"Line1\\nLine2\\t\\\"q\\\"\""))
        XCTAssertFalse(controlMarkdown.components(separatedBy: "\n").contains { $0.hasPrefix("Line2") })
        let separators = DocsExportBuilder.buildMarkdown(title: "📚\u{2028}a\u{2029}b", body: "",
                                                           document: doc, options: options)
        XCTAssertTrue(separators.contains("title: \"📚\\u2028a\\u2029b\""))
        let plain = DocsExportBuilder.buildMarkdown(title: "Roadmap", body: "", document: doc, options: options)
        XCTAssertTrue(plain.contains("title: \"Roadmap\""))
    }

    func testSketchOmissionWarningOnlyAppliesToTextFormats() {
        var doc = VeritasDocument(title: "Sketches", layoutMode: .textDocument)
        doc.docsSketches = [DocsSketchObject(title: "Arch", drawingFilename: "arch.pkdrawing")]
        for format in [DocsExportFormat.pdf, .image, .word] {
            let warnings = DocsExportBuilder.omissionWarnings(
                for: doc, options: DocsExportOptions(scope: .wholeDocument, format: format))
            XCTAssertFalse(warnings.contains { $0.localizedCaseInsensitiveContains("sketch") },
                           "\(format.rawValue) embeds sketches and must not warn")
        }
        for format in [DocsExportFormat.markdown, .html, .rtf, .plainText] {
            let warnings = DocsExportBuilder.omissionWarnings(
                for: doc, options: DocsExportOptions(scope: .wholeDocument, format: format))
            XCTAssertTrue(warnings.contains { $0.localizedCaseInsensitiveContains("sketch") },
                          "\(format.rawValue) omits sketches and must disclose")
        }
    }
}
