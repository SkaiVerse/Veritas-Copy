import XCTest
import DocumentModel
@testable import Veritas

final class DocsSourceAndMathR79Tests: XCTestCase {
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
}
