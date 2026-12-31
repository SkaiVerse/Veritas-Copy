import XCTest
import DocumentModel
import FileParsers
@testable import Veritas

final class DocsSourceAndMathR79Tests: XCTestCase {
    @MainActor
    func testMarkdownTableAnchorsFollowRestoredDividersAndUTF16() async throws {
        let parsed = ParsedMarkdownDocument(blocks: [
            .paragraph(runs: [.init(text: "😀")]), .divider,
            .table(headers: ["A"], rows: [["1"]]), .divider, .pageBreak,
            .table(headers: ["B"], rows: [["2"]]), .paragraph(runs: [.init(text: "End")])
        ])
        let doc = try await DocsMarkdownImportBridge.buildDocument(from: parsed, fallbackTitle: "Rules",
                                                                   dark: false, width: 540)
        let restored = try DocsInsertionBody(doc, focus: nil, caret: 0, dark: false, width: 540)
        XCTAssertEqual(restored.rich.string, "😀\n\u{FFFC}\n\n\u{FFFC}\n\n\nEnd")
        XCTAssertEqual(doc.tables.compactMap(\.anchorCharIndex),
                       [restored.index.range(2).location, restored.index.range(5).location])
    }

    func testMarkdownProviderShortReadsStopAtTheByteLimit() throws {
        var data = Data(repeating: 65, count: MarkdownImporter.maxFileBytes - 2)
        var requests = [Int]()
        try DocsMarkdownImportBridge.readLimited(into: &data) { count in
            requests.append(count)
            return requests.count <= 2 ? Data([66]) : nil
        }
        XCTAssertEqual(requests, [3, 2, 1])
        XCTAssertEqual(data.count, MarkdownImporter.maxFileBytes)
        XCTAssertThrowsError(try DocsMarkdownImportBridge.readLimited(into: &data) { _ in Data([67]) }) { error in
            guard case MarkdownImporter.Limit.file = error else { return XCTFail("Expected file size error") }
        }
        XCTAssertEqual(data.count, MarkdownImporter.maxFileBytes)
    }

    @MainActor
    func testMarkdownRoundTripRestoresOnlyStandalonePageBreaks() async throws {
        let marker = TextBlockContent.pageBreak.markdown
        let code = TextBlockContent.code(.plain, marker)
        let raw = ["First", marker, marker, code.markdown, "Last", marker].joined(separator: "\n\n")
        let parsed = try MarkdownImporter.parse(data: Data(raw.utf8))
        XCTAssertEqual(parsed.pageBreakCount, 3)
        let doc = try await DocsMarkdownImportBridge.buildDocument(from: parsed, fallbackTitle: "Review",
                                                                    dark: false, width: 540)
        let blocks = try XCTUnwrap(doc.textBlocks)
        XCTAssertEqual(blocks.compactMap(\.content), [.pageBreak, .pageBreak, code, .pageBreak])
        XCTAssertEqual(TextBlockIndex(doc.richBodyPlainText, saved: blocks).blocks, blocks)
        XCTAssertFalse(doc.richBodyPlainText.contains(marker))
        XCTAssertTrue(doc.richBodyPlainText.hasSuffix("Last\n"))
    }

    @MainActor
    func testMarkdownMetadataKeepsFollowingTaskAndEquationOnTheirRows() async throws {
        let raw = "---\ntitle: 😀\n\n---\n- [ ] Act\n$$\nx^2\n$$"
        let parsed = try MarkdownImporter.parse(data: Data(raw.utf8))
        let doc = try await DocsMarkdownImportBridge.buildDocument(from: parsed, fallbackTitle: "Import",
                                                                    dark: false, width: 540)
        let blocks = try XCTUnwrap(doc.textBlocks)
        XCTAssertEqual(blocks.count, 6)
        XCTAssertEqual(TextBlockIndex(doc.richBodyPlainText, saved: blocks).blocks, blocks)
        XCTAssertTrue(doc.richBodyPlainText.hasPrefix("---\ntitle: 😀\n\n---\n"))
        XCTAssertNotNil(blocks.dropFirst(4).first?.task)
        XCTAssertEqual(blocks.last?.content, .equation("x^2"))
    }

    func testCompositionLineMapAndVisibleFragments() async throws {
        let source = "let 字 = 0\r\n" + String(repeating: "a", count: 70_000) + "\n"
        let marked = try await DocsCodeScan.scan(source, language: "swift", tokenize: false)
        XCTAssertTrue(marked.tokens.isEmpty)
        XCTAssertEqual(marked.starts, [0, 11, 70_012])
        XCTAssertTrue(marked.isActiveFragment(start: 64_000, caret: 12))
        XCTAssertFalse(marked.isActiveFragment(start: 0, caret: 12))
        XCTAssertFalse(marked.isActiveFragment(start: 64_000, caret: 70_012))
        let committed = try await DocsCodeScan.scan(source, language: "swift")
        XCTAssertEqual(committed.starts, marked.starts)
        let small = try await DocsCodeScan.scan("let 字 = 0", language: "swift")
        XCTAssertFalse(small.tokens.isEmpty)
    }

    func testViewportTokensAndWidthUseUTF16LineOffsets() async throws {
        let text = String(repeating: "let x = 1\r\n", count: 3000) + "// 🙂 wide"
        let scan = try await DocsCodeScan.scan(text, language: "swift")
        XCTAssertEqual(scan.longestLine, 10)
        XCTAssertEqual(scan.line(at: text.utf16.count), 3001)
        let start = text.utf16.count - 5
        let slice = NSRange(location: start, length: 5)
        let visible = scan.visibleTokens(slice)
        XCTAssertEqual(visible.count, 1)
        XCTAssertEqual(visible.first?.0, slice)
        XCTAssertEqual(visible.first?.1, .comment)
        let job = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await DocsCodeScan.scan(text, language: "swift")
        }
        do {
            _ = try await job.value
            XCTFail("Cancelled scan returned an installable result")
        } catch is CancellationError {}
    }

    @MainActor
    func testMarkdownStageRechecksAnExternallyConstructedGrid() async throws {
        let parsed = ParsedMarkdownDocument(blocks: [.table(headers: ["A", "B"],
            rows: Array(repeating: [], count: MarkdownImporter.maxGridCells / 2))])
        let tooMany = ParsedMarkdownDocument(blocks: Array(repeating: .divider, count: MarkdownImporter.maxBlocks + 1))
        let crowded = ParsedMarkdownDocument(blocks: [.paragraph(runs:
            Array(repeating: .init(text: "x"), count: MarkdownImporter.maxInlineRuns + 1))])
        for document in [parsed, tooMany, crowded] {
            do {
                _ = try await DocsMarkdownImportBridge.stage(document,
                    from: URL(fileURLWithPath: "test.md"), dark: false, width: 520)
                XCTFail("Excessive construction reached the editor")
            } catch is MarkdownImporter.Limit {}
        }
    }

    @MainActor
    func testR79CodePreservesWhitespaceSlashEmojiAcrossHighlightChanges() {
        let raw = "  \tlet cmd = \"/table\" // 😀\n  return cmd"
        for lang in TextBlockContent.Language.allCases {
            let rendered = TextContentRenderer.code(raw, language: lang, dark: true)
            XCTAssertEqual(rendered.string, raw)
        }
        let tokens = TextBlockContent.Language.swift.tokens(raw)
        XCTAssertTrue(tokens.contains(where: { $0.1 == .comment }))
        XCTAssertTrue(tokens.contains(where: { $0.1 == .string }))
        XCTAssertTrue(tokens.contains(where: { $0.1 == .keyword }))
    }

    @MainActor
    func testR79MalformedEquationThrowsAndPreservesRecoverableSource() throws {
        let valid = #"\frac{\alpha^{2}}{\sqrt{\beta_{1}}}"#
        let validImage = try TextContentRenderer.equation(valid, dark: false)
        XCTAssertGreaterThan(validImage.size.width, 0)

        for bad in [#"\frac{a}"#, #"\unknown{x}"#, "{unclosed"] {
            XCTAssertThrowsError(try TextContentRenderer.equation(bad, dark: true))
            let fallback = TextContentRenderer.pdf(.equation(bad), dark: true, width: 400)
            XCTAssertEqual(fallback.string, bad)
        }
    }

    @MainActor
    func testR79MarkdownExportUsesDynamicCodeFencesAndRawEquationDelimiters() throws {
        let codeSource = "let s = \"\"\"```hi```\"\"\"\n  // keep indent"
        let eqSource = #"x^{2} + \frac{a}{b}"#
        let body = "Intro\nCode\nEq"
        var doc = VeritasDocument(title: "Tech", layoutMode: .textDocument, richBodyPlainText: body)
        let blocks = [
            TextBlock(),
            TextBlock(content: .code(.swift, codeSource)),
            TextBlock(content: .equation(eqSource)),
        ]
        doc.textBlocks = blocks
        let index = TextBlockIndex(body, saved: blocks)
        let snap = TextBlockSnapshot(noteID: doc.id, index: index, rich: NSMutableAttributedString(string: body), caret: 0)
        let source = try XCTUnwrap(DocsExportSource(document: doc, snapshot: snap, route: DocsPageRoute(), range: nil))

        let md = DocsExportPayload(source: source, options: DocsExportOptions(scope: .wholeDocument, format: .markdown),
                                   includeSubpages: true, previews: [:]).text(.markdown)
        XCTAssertTrue(md.contains(TextBlockContent.code(.swift, codeSource).markdown))
        XCTAssertTrue(md.contains("````swift\n" + codeSource + "\n````"))
        XCTAssertTrue(md.contains("$$\n" + eqSource + "\n$$"))
        XCTAssertFalse(md.contains("Swift\n\n    "))
    }

    @MainActor
    func testPhase9CodeLanguageAndThemeCatalogMatchAll37And19Entries() {
        XCTAssertEqual(DocsCodeLanguage.all.count, 37)
        XCTAssertEqual(DocsCodeTheme.all.count, 19)
        XCTAssertEqual(TextBlockContent.Language.allCases.count, 6)
        XCTAssertEqual(DocsCodeLanguage.all.first?.displayName, "Plain text")
        XCTAssertEqual(DocsCodeLanguage.all.last?.displayName, "Other")
        XCTAssertTrue(DocsCodeTheme.all.contains(where: { $0.displayName == "Darcula" }))
        XCTAssertTrue(DocsCodeTheme.all.contains(where: { $0.displayName == "Dracula" }))
        let cpp = DocsCodeLanguage.resolved(id: "cpp", fallback: .plain)
        let rendered = TextContentRenderer.code(
            "int a = 9; // café",
            languageID: cpp.id,
            fallback: .plain,
            themeID: "dracula",
            dark: true
        )
        XCTAssertEqual(rendered.string, "int a = 9; // café")
    }

    @MainActor
    func testPhase9UnknownCodeLanguageAndThemeRoundTripAndFallback() throws {
        let raw = "  let a = 9 // /path café\n" + String(repeating: "w", count: 120)
        var block = TextBlock(content: .code(.plain, raw))
        block.codeLanguageID = "future-lang"
        block.codeThemeID = "future-theme"
        let decoded = try JSONDecoder().decode(TextBlock.self, from: JSONEncoder().encode(block))
        XCTAssertEqual(decoded.codeLanguageID, "future-lang")
        XCTAssertEqual(decoded.codeThemeID, "future-theme")
        let rendered = TextContentRenderer.code(
            raw,
            languageID: decoded.codeLanguageID,
            fallback: .plain,
            themeID: decoded.codeThemeID,
            dark: false
        )
        XCTAssertEqual(rendered.string, raw)
        let doc = VeritasDocument(title: "Ext", layoutMode: .textDocument, richBodyPlainText: "Code")
        var frozen = doc
        frozen.textBlocks = [decoded]
        let index = TextBlockIndex("Code", saved: [decoded])
        let snap = TextBlockSnapshot(noteID: frozen.id, index: index, rich: NSMutableAttributedString(string: "Code"), caret: 0)
        let source = try XCTUnwrap(DocsExportSource(document: frozen, snapshot: snap, route: DocsPageRoute(), range: nil))
        let md = DocsExportPayload(
            source: source,
            options: DocsExportOptions(scope: .wholeDocument, format: .markdown),
            includeSubpages: true,
            previews: [:]
        ).text(.markdown)
        XCTAssertTrue(md.contains("```future-lang\n" + raw + "\n```"))
    }

    @MainActor
    func testPhase9EquationRecoveryPreservesValidSourceAndDynamicFences() throws {
        XCTAssertNoThrow(try TextContentRenderer.equation("x^2", dark: false))
        XCTAssertThrowsError(try TextContentRenderer.equation(#"\frac{x^2}{"#, dark: false))
        XCTAssertNoThrow(try TextContentRenderer.equation(#"\frac{x^2}{2}"#, dark: false))
        let brokenFallback = TextContentRenderer.pdf(.equation(#"\frac{x^2}{"#), dark: true, width: 320)
        XCTAssertEqual(brokenFallback.string, #"\frac{x^2}{"#)
    }

    @MainActor
    func testMarkdownFullGridRetainsOrderAndLastCell() async throws {
        let headers = (0..<100).map { "column \($0)" }
        let rows = (1..<100).map { row in (0..<100).map { "\(row),\($0)" } }
        let parsed = ParsedMarkdownDocument(blocks: [.table(headers: headers, rows: rows)])
        let doc = try await DocsMarkdownImportBridge.buildDocument(from: parsed, fallbackTitle: "Grid", dark: false, width: 520)
        let cells = try XCTUnwrap(doc.tables.first?.cells)
        XCTAssertEqual(cells.count, 10_000)
        XCTAssertEqual(cells.first?.text, "column 0")
        XCTAssertEqual(cells[100].text, "1,0")
        XCTAssertEqual(cells.last?.text, "99,99")
    }

    @MainActor
    func testPhase9MarkdownImportStagesEditableDocWithoutFetchingAssets() async throws {
        let md = [
            "# Import Title",
            "",
            "- [ ] Task one",
            "```cpp",
            "int a = 9; // café",
            "```",
            "$$",
            "x^2",
            "$$",
            "| Col A | Col B |",
            "| --- | --- |",
            "| 1 | 2 |",
            "![Missing](./nope.png)",
        ].joined(separator: "\r\n")
        let parsed = try MarkdownImporter.parse(data: Data(md.utf8), fallbackTitle: "Fallback")
        let doc = try await DocsMarkdownImportBridge.buildDocument(from: parsed, fallbackTitle: "Fallback", dark: false, width: 520)
        XCTAssertEqual(doc.title, "Import Title")
        XCTAssertEqual(doc.tables.count, 1)
        XCTAssertTrue(doc.tables[0].hasHeaderRow)
        XCTAssertTrue(doc.textBlocks?.contains(where: { $0.codeLanguageID == "cpp" }) == true)
        XCTAssertTrue(doc.textBlocks?.contains(where: { $0.content == .equation("x^2") }) == true)
        XCTAssertTrue(doc.textBlocks?.contains(where: { $0.task != nil }) == true)
        XCTAssertTrue(parsed.warnings.contains(where: { $0.contains("./nope.png") }))
    }
}
