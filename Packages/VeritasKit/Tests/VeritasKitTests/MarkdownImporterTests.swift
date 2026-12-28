import XCTest
@testable import FileParsers

final class MarkdownImporterTests: XCTestCase {
    func testOverflowTableValuesRemainReadable() throws {
        let text = "| A | B |\n| --- | --- |\n| one | two | three |"
        let parsed = try MarkdownImporter.parse(data: Data(text.utf8), fallbackTitle: "Table")
        guard case .table(_, let rows)? = parsed.blocks.first else { return XCTFail("Missing table") }
        XCTAssertEqual(rows, [["one", "two | three"]])
        XCTAssertFalse(parsed.warnings.isEmpty)
    }

    func testExtensionRecognitionIsCaseInsensitive() {
        XCTAssertTrue(MarkdownImporter.isMarkdownExtension("md"))
        XCTAssertTrue(MarkdownImporter.isMarkdownExtension("MD"))
        XCTAssertTrue(MarkdownImporter.isMarkdownExtension("Markdown"))
        XCTAssertTrue(MarkdownImporter.isMarkdownExtension(" MARKDOWN "))
        XCTAssertFalse(MarkdownImporter.isMarkdownExtension("txt"))
        XCTAssertFalse(MarkdownImporter.isMarkdownExtension("docx"))
        XCTAssertFalse(MarkdownImporter.isMarkdownExtension("pdf"))
    }

    func testParsesBOMCRLFFullStructureAndUnicode() throws {
        let bom = Data([0xEF, 0xBB, 0xBF])
        let body = [
            "# Café Notes",
            "",
            "Intro with **bold**, *italic*, `let a = 9`, ~~old~~ and [Docs](https://example.com).",
            "",
            "## Tasks",
            "- [ ] Buy milk",
            "  - [x] Done subtask 😀",
            "1. First item",
            "",
            "```zig-future",
            "  let s = \"/slash\" // café",
            "```",
            "",
            "$$",
            "x^{2} + \\frac{a}{b}",
            "$$",
            "",
            "| Name | Score |",
            "| --- | --- |",
            "| Ada | 95 |",
            "| Ben | 88 |",
            "",
            "---",
            "> Quoted line",
            "",
            "![Diagram](./missing.png)",
            "[Local](./secret.md)",
            "[Bad](javascript:alert(1))",
        ].joined(separator: "\r\n")
        let data = bom + Data(body.utf8)
        let parsed = try MarkdownImporter.parse(data: data, fallbackTitle: "fallback")

        XCTAssertEqual(parsed.title, "Café Notes")
        XCTAssertEqual(parsed.headingCount, 2)
        XCTAssertEqual(parsed.taskCount, 2)
        XCTAssertEqual(parsed.codeBlockCount, 1)
        XCTAssertEqual(parsed.equationBlockCount, 1)
        XCTAssertEqual(parsed.tableCount, 1)

        // Code block retains exact indentation, slash, Unicode and unknown language ID.
        if case let .codeBlock(lang, source, unclosed)? = parsed.blocks.first(where: {
            if case .codeBlock = $0 { return true }; return false
        }) {
            XCTAssertEqual(lang, "zig-future")
            XCTAssertEqual(source, "  let s = \"/slash\" // café")
            XCTAssertFalse(unclosed)
        } else {
            XCTFail("Missing code block")
        }

        // Offline safety: missing image, relative link and unsafe scheme warn and stay literal.
        XCTAssertTrue(parsed.warnings.contains(where: { $0.contains("./missing.png") }))
        XCTAssertTrue(parsed.warnings.contains(where: { $0.contains("./secret.md") }))
        XCTAssertTrue(parsed.warnings.contains(where: { $0.contains("javascript:") }))
    }

    func testUnclosedFencesAndRawHTMLKeepSourceWithWarnings() {
        let md = "<div>raw</div>\n```python\nprint(1)\n"
        let parsed = MarkdownImporter.parse(text: md, fallbackTitle: "Partial")
        XCTAssertTrue(parsed.warnings.contains(where: { $0.localizedCaseInsensitiveContains("html") }))
        XCTAssertTrue(parsed.warnings.contains(where: { $0.localizedCaseInsensitiveContains("unclosed code") }))
        if case let .codeBlock(lang, source, unclosed) = parsed.blocks.last {
            XCTAssertEqual(lang, "python")
            XCTAssertEqual(source, "print(1)")
            XCTAssertTrue(unclosed)
        } else {
            XCTFail("Expected unclosed code block preserved")
        }

        let eq = MarkdownImporter.parse(text: "$$\n\\frac{a}{b}\n", fallbackTitle: "Eq")
        XCTAssertTrue(eq.warnings.contains(where: { $0.localizedCaseInsensitiveContains("unclosed equation") }))
        XCTAssertEqual(eq.equationBlockCount, 1)
    }

    func testRejectsEmptyAndBinaryData() {
        XCTAssertThrowsError(try MarkdownImporter.parse(data: Data(), fallbackTitle: "Empty"))
        XCTAssertThrowsError(try MarkdownImporter.parse(data: Data([0x41, 0x00, 0x42, 0x43]), fallbackTitle: "Bin"))
    }
}
