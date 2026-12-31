import XCTest
@testable import FileParsers

final class MarkdownImporterTests: XCTestCase {
    func testTextBundleReviewChecksEveryMemberWithoutOpeningPaths() throws {
        typealias Member = TextBundleReview.Member
        let info = Member(path: "info.json", bytes: Data(#"{"version":2,"type":"net.daringfireball.markdown"}"#.utf8))
        let asset = Member(path: "assets/a b.png", bytes: Data([1, 2, 3]))
        func review(_ text: String, extra: [Member] = []) throws -> TextBundleReview {
            try TextBundleReview([info, asset, Member(path: "text.md", bytes: Data(text.utf8))] + extra, title: "Sample")
        }
        let result = try review("![One](assets/a%20b.png)\n[Two](assets/a%20b.png)\n~~~\n[Code](assets/not-real)\n~~~")
        XCTAssertEqual(result.assets.map(\.bytes), [asset.bytes])
        XCTAssertTrue(result.unused.isEmpty)
        XCTAssertEqual(try review("Plain").unused, [asset.path])
        XCTAssertThrowsError(try review("![X](assets/no.png)"))
        XCTAssertThrowsError(try review("[X](assets/%2e%2e%2fnotes)"))
        XCTAssertThrowsError(try review("Test", extra: [Member(path: "assets/A B.png", bytes: asset.bytes)]))
        XCTAssertThrowsError(try review("Test", extra: [Member(path: "text.markdown", bytes: asset.bytes)]))
        XCTAssertThrowsError(try review("Test", extra: [Member(path: "../outside", bytes: asset.bytes)]))
    }

    func testStandaloneBreakIsDistinctFromLiteralMarkup() throws {
        let marker = "<!-- pagebreak -->"
        let raw = [marker, "prefix " + marker, "~~~txt", marker, "~~~", "$$", marker, "$$",
                   "<!-- pagebreak other -->", marker].joined(separator: "\n")
        let parsed = try MarkdownImporter.parse(data: Data(raw.utf8))
        XCTAssertEqual(parsed.pageBreakCount, 2)
        XCTAssertEqual(parsed.blocks.first, .pageBreak)
        XCTAssertEqual(parsed.blocks.last, .pageBreak)
        XCTAssertTrue(parsed.blocks.contains(.codeBlock(languageID: "txt", source: marker, unclosed: false)))
        XCTAssertTrue(parsed.blocks.contains(.equationBlock(source: marker, unclosed: false)))
    }

    func testFrontmatterKeepsLiteralRowsAndRespectsTheBlockLimit() throws {
        let rows = ["---", "title: 😀", "", "tags: [A, B]", "---"]
        let source = rows.joined(separator: "\r\n") + "\r\nBody"
        let parsed = try MarkdownImporter.parse(data: Data(source.utf8))
        let metadata: [ParsedMarkdownDocument.Block] = rows.map { .paragraph(runs: [.init(text: $0, code: true)]) }
        XCTAssertEqual(parsed.blocks, metadata + [.paragraph(runs: [.init(text: "Body")])])
        XCTAssertEqual(parsed.warnings.count, 1)
        let long = "---\n" + String(repeating: "x\n", count: MarkdownImporter.maxBlocks) + "---"
        XCTAssertThrowsError(try MarkdownImporter.parse(data: Data(long.utf8)))
    }

    func testVariableInlineCodeFencesRoundTripLiteralSource() throws {
        let tick = "\u{60}"
        for width in 1...4 {
            let fence = String(repeating: tick, count: width)
            let inner = String(repeating: tick, count: width - 1)
            for source in ["🙂", "  x  ", "   ", "a" + inner + "b", inner + "x" + inner, "tail\\"] {
                let pad = source.hasPrefix(tick) || source.hasSuffix(tick) ||
                    (source.hasPrefix(" ") && source.hasSuffix(" ") && source.contains("x"))
                let space = pad ? " " : ""
                let raw = "a " + fence + space + source + space + fence + " z"
                XCTAssertEqual(try MarkdownImporter.parse(data: Data(raw.utf8)).blocks, [
                    .paragraph(runs: [.init(text: "a "), .init(text: source, code: true), .init(text: " z")])
                ])
            }
        }
        let raw = "a " + tick + tick + " unclosed"
        XCTAssertEqual(try MarkdownImporter.parse(data: Data(raw.utf8)).blocks, [.paragraph(runs: [.init(text: raw)])])
    }

    func testUnmatchedDelimitersKeepUnicodeAndRejectExcessConstruction() throws {
        let raw = String(repeating: "[", count: 65_536) + "🙂 ] literal"
        XCTAssertEqual(try MarkdownImporter.parse(data: Data(raw.utf8)).blocks, [.paragraph(runs: [.init(text: raw)])])
        let suffix = String(repeating: "[x](", count: 10_000)
        XCTAssertEqual(try MarkdownImporter.parse(data: Data(suffix.utf8)).blocks, [.paragraph(runs: [.init(text: suffix)])])
        for text in [String(repeating: "x\n", count: MarkdownImporter.maxBlocks + 1),
                     String(repeating: "|a", count: MarkdownImporter.maxGridCells + 1) + "\n|---|",
                     String(repeating: "*a* ", count: MarkdownImporter.maxInlineRuns + 1)] {
            XCTAssertThrowsError(try MarkdownImporter.parse(data: Data(text.utf8)))
        }
    }

    func testCancelledInlineWorkCannotPublish() async throws {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try MarkdownImporter.parse(data: Data(repeating: 91, count: 65_536))
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled parse returned a document")
        } catch is CancellationError {}
    }

    func testRaggedGridStopsBeforeExpansionAndTextCallersRetainSource() throws {
        let header = String(repeating: "|列", count: 2000) + "|\n"
        let separator = String(repeating: "|---", count: 2000) + "|\n"
        let text = header + separator + String(repeating: "|🙂|\n", count: 2000)
        XCTAssertThrowsError(try MarkdownImporter.parse(data: Data(text.utf8))) { error in
            guard let limit = error as? MarkdownImporter.Limit, case .grid = limit else {
                return XCTFail("Unexpected error \(error)")
            }
        }
        let literal = MarkdownImporter.parse(text: text)
        XCTAssertEqual(literal.blocks, [.paragraph(runs: [.init(text: text)])])
        XCTAssertFalse(literal.warnings.isEmpty)
    }

    func testCellAllowanceSpansHeadersAndSeparateTables() throws {
        let lines = "| A | B |\n|---|---|\n"
        let first = lines + String(repeating: "|x|\n", count: MarkdownImporter.maxGridCells / 2 - 2)
        let exact = first + "\n" + lines
        XCTAssertEqual(try MarkdownImporter.parse(data: Data(exact.utf8)).tableCount, 2)
        XCTAssertThrowsError(try MarkdownImporter.parse(data: Data((exact + "|extra|\n").utf8)))
        XCTAssertThrowsError(try MarkdownImporter.parse(data: Data(repeating: 65, count: MarkdownImporter.maxFileBytes + 1)))
    }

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

    func testMarkdownNULValidationPreservesUTF16AndRejectsAmbiguousBytes() throws {
        let ambiguousOrBinary: [[UInt8]] = [
            [0x00, 0x41, 0x42, 0x43], [0x41, 0x00, 0x00, 0x42],
            [0xFF, 0xFE, 0x41, 0x00, 0x00, 0x00]
        ]
        for bytes in ambiguousOrBinary {
            XCTAssertThrowsError(try MarkdownImporter.parse(data: Data(bytes)))
        }
        let unmarked: [[UInt8]] = [[0x41, 0, 0x42, 0], [0, 0x41, 0, 0x42]]
        for bytes in unmarked {
            let parsed = try MarkdownImporter.parse(data: Data(bytes))
            XCTAssertEqual(parsed.blocks, [.paragraph(runs: [.init(text: "AB")])])
        }
        let marked: [[UInt8]] = [[0xFF, 0xFE, 0x41, 0], [0xFE, 0xFF, 0, 0x41]]
        for bytes in marked {
            let parsed = try MarkdownImporter.parse(data: Data(bytes))
            XCTAssertFalse(parsed.blocks.isEmpty)
        }
    }

    func testUnclosedFenceDropsOnlyTheFinalLineSeparator() throws {
        for newline in ["\n", "\r\n", "\r"] {
            let opening = "~~~swift" + newline
            let line = "  print(1)  "
            for (body, expected) in [("", ""), (line, line), (line + newline, line),
                                     (line + newline + newline, line + "\n")] {
                let parsed = try MarkdownImporter.parse(data: Data((opening + body).utf8))
                XCTAssertEqual(parsed.blocks, [.codeBlock(languageID: "swift", source: expected, unclosed: true)])
                XCTAssertTrue(parsed.warnings.contains { $0.contains("unclosed code") })
            }
            let closed = opening + line + newline + newline + "~~~" + newline
            let parsed = try MarkdownImporter.parse(data: Data(closed.utf8))
            XCTAssertEqual(parsed.blocks, [.codeBlock(languageID: "swift", source: line + "\n", unclosed: false)])
            XCTAssertTrue(parsed.warnings.isEmpty)
        }
    }

    func testRejectsEmptyAndBinaryData() {
        XCTAssertThrowsError(try MarkdownImporter.parse(data: Data(), fallbackTitle: "Empty"))
        XCTAssertThrowsError(try MarkdownImporter.parse(data: Data([0x41, 0x00, 0x42, 0x43]), fallbackTitle: "Bin"))
    }
}
