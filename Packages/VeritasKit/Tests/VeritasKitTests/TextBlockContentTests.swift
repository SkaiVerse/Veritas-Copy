import XCTest
import DocumentModel

final class TextBlockContentTests: XCTestCase {
    func testJoinPreservesAttachedSource() {
        let source = TextBlockContent.code(.swift, "let x = 7")
        var index = TextBlockIndex("A\nCode", saved: [TextBlock(), TextBlock(content: source)])
        let first = index.blocks[0].id
        index.replace(NSRange(location: 1, length: 1), with: "")
        XCTAssertEqual(index.blocks.map(\.id), [first])
        XCTAssertEqual(index.blocks.first?.content, source)
    }

    func testLexicalRangesAndFences() {
        let value = "  let n = 42 // 😀\n\"if\""
        let tokens = TextBlockContent.Language.swift.tokens(value)
        XCTAssertEqual(tokens.map { (value as NSString).substring(with: $0.0) }, ["let", "42", "// 😀", "\"if\""])
        XCTAssertEqual(tokens.map { $0.1 }, [.keyword, .number, .comment, .string])
        XCTAssertTrue(TextBlockContent.Language.plain.tokens(value).isEmpty)
        XCTAssertEqual(TextBlockContent.Language.python.tokens("# if").first?.1, .comment)
        XCTAssertEqual(TextBlockContent.Language.sql.tokens("SELECT").first?.1, .keyword)
        XCTAssertEqual(TextBlockContent.Language.json.tokens("true").first?.1, .keyword)
        XCTAssertEqual(TextBlockContent.Language.javascript.tokens("const").first?.1, .keyword)
        let fence = "\u{60}\u{60}\u{60}"
        let source = value + "\n" + fence
        let snippet = TextBlockContent.code(.swift, source)
        XCTAssertTrue(snippet.markdown.hasPrefix(fence + "\u{60}swift\n"))
        XCTAssertEqual(snippet.source, source)
    }

    func testIndexedRadicalConsumesDegreeAndBodyOrFailsWithoutDroppingSource() throws {
        XCTAssertEqual(try TextEquation.parse(#"\sqrt[3]{x}"#),
                       .row([.indexedRoot(.row([.text("3")]), .row([.text("x")]))]))
        XCTAssertNoThrow(try TextEquation.parse(#"\sqrt[n+1]{\frac{1}{x}}"#))
        XCTAssertEqual(try TextEquation.parse(#"\sqrt{x}"#), .row([.root(.row([.text("x")]))]))
        for source in [#"\sqrt[]{x}"#, #"\sqrt[2"#, #"\sqrt[3]"#, #"\sqrt[2}]{x}"#] {
            XCTAssertThrowsError(try TextEquation.parse(source))
            XCTAssertEqual(TextBlockContent.equation(source).source, source)
        }
    }

    func testBoundedEquationGridsRequireMatchingEndsAndRectangularRows() throws {
        for name in ["matrix", "pmatrix", "bmatrix", "vmatrix", "Vmatrix"] {
            let source = "\\begin{\(name)} a & b \\\\ c & \\frac{1}{2} \\end{\(name)}"
            guard case .row(let nodes) = try TextEquation.parse(source),
                  case .grid(let kind, let rows)? = nodes.first else { return XCTFail(source) }
            XCTAssertEqual(kind.rawValue, name)
            XCTAssertEqual(rows.map(\.count), [2, 2])
            XCTAssertEqual(TextBlockContent.equation(source).source, source)
        }
        for input in [#"\begin{matrix}x\end{pmatrix}"#, #"\begin{matrix}a & b \\ c\end{matrix}"#,
                      #"\begin{matrix}x&\end{matrix}"#, #"\begin{matrix}\end{matrix}"#,
                      #"\begin{matrix}"# + String(repeating: "a&", count: 12) + #"a\end{matrix}"#,
                      #"\begin{matrix}"# + String(repeating: #"a\\"#, count: 12) + #"a\end{matrix}"#] {
            XCTAssertThrowsError(try TextEquation.parse(input))
        }
    }

    func testAlignedEquationsAllowOnlyLeadingOmittedExpressions() throws {
        for kind in ["aligned", "align*"] {
            let source = "\\begin{\(kind)}\n z &= a+b \\\\\n &= c \n\\end{\(kind)}"
            guard case .row(let nodes) = try TextEquation.parse(source),
                  case .grid(let style, let rows)? = nodes.first else { return XCTFail(source) }
            XCTAssertTrue(style.alignsPairs)
            XCTAssertEqual(rows.count, 2)
            XCTAssertEqual(rows.last?.first, .row([]))
        }
        for source in [#"\begin{matrix}&a\end{matrix}"#, #"\begin{aligned}a&\end{aligned}"#,
                       #"\begin{align*}a&b&c\end{align*}"#, #"\begin{aligned}a\end{aligned}"#] {
            XCTAssertThrowsError(try TextEquation.parse(source))
        }
    }

    func testPiecewiseFunctionsRequireBothColumnsAndPreserveLiteralText() throws {
        let source = #"\begin{cases}x&\text{si }x>0\\-x&\text{sin cambio}\end{cases}"#
        guard case .row(let nodes) = try TextEquation.parse(source),
              case .grid(.cases, let rows)? = nodes.first else { return XCTFail(source) }
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.last?.last, .row([.text("sin cambio")]))
        XCTAssertEqual(try TextEquation.parse(#"\text{  λ 中文  }"#), .row([.text("  λ 中文  ")]))
        for source in [#"\begin{cases}x\end{cases}"#, #"\begin{cases}&x\end{cases}"#,
                       #"\text{\unknown}"#, #"\text{open"#, #"\text{a{b}}"#] {
            XCTAssertThrowsError(try TextEquation.parse(source))
        }
    }

    func testEquationGrammarAndFailureBoundaries() throws {
        XCTAssertEqual(try TextEquation.parse("x^2"), .row([.text("x"), .script(.text("2"), true)]))
        XCTAssertNoThrow(try TextEquation.parse(#"\frac{\sqrt{x_1}}{\pi^{2}}"#))
        for malformed in ["", "x_", "{x", "x}", "\\frac{a}", "\\unknown", String(repeating: "{", count: 25) + "x"] {
            XCTAssertThrowsError(try TextEquation.parse(malformed))
        }
        XCTAssertThrowsError(try TextEquation.parse(String(repeating: "x", count: 1025)))
    }

    func testMetadataMovesAndCopiesWithoutAliasing() throws {
        let code = TextBlockContent.code(.swift, "  var text = \"😀\"\n")
        let math = TextBlockContent.equation("x^2")
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Code\nMath")
        note.textBlocks = [TextBlock(content: code), TextBlock(content: math)]
        var copy = try JSONDecoder().decode(VeritasDocument.self, from: JSONEncoder().encode(note))
        let index = TextBlockIndex(note.richBodyPlainText, saved: copy.textBlocks)
        let plan = try TextBlockPlan(index, first: index.blocks[0].id, action: .duplicate)
        copy = try plan.applying(to: copy, rendered: "Code\nCode\nMath")
        XCTAssertEqual(copy.textBlocks?.compactMap(\.content), [code, code, math])
        XCTAssertNotEqual(copy.textBlocks?[0].id, copy.textBlocks?[1].id)
        copy.textBlocks?[0].content = nil
        XCTAssertEqual(copy.textBlocks?[1].content, code)
        XCTAssertEqual(note.textBlocks?[0].content, code)
    }
}
