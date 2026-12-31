import XCTest
import UIKit
import DocumentModel
@testable import Veritas

@MainActor
final class DocsSourceAndSketchHostedTests: XCTestCase {
    func testIsolatedChainDrawsAtMostOnePageAndPreservesCodeFallback() throws {
        var evaluation = DiagramEvaluation()
        for header in ["graph LR", "flowchart TD"] {
            let source = header + "\nA[Start] --> B[Review] --> C[Done]"
            evaluation.edit(source)
            let chain = try XCTUnwrap(evaluation.lastValid)
            let layout = try XCTUnwrap(chain.layout())
            XCTAssertEqual(layout.frames.count, 3)
            XCTAssertTrue(layout.frames.allSatisfy { layout.bounds.contains($0) })
            XCTAssertFalse(layout.frames[0].intersects(layout.frames[1]))
            XCTAssertEqual(layout.frames[2].minX > layout.frames[0].minX, header == "graph LR")
            let data = UIGraphicsPDFRenderer(bounds: layout.bounds).pdfData { context in
                context.beginPage()
                layout.draw()
            }
            let provider = try XCTUnwrap(CGDataProvider(data: data as CFData))
            let pdf = try XCTUnwrap(CGPDFDocument(provider))
            XCTAssertEqual(pdf.numberOfPages, 1)
            XCTAssertEqual(try XCTUnwrap(pdf.page(at: 1)).getBoxRect(.mediaBox).size, layout.bounds.size)
            XCTAssertTrue(TextBlockContent.code(.plain, source).markdown.contains(source))
        }
        evaluation.edit("graph LR\n" + (0..<12).map { "N\($0)[Very long multilingual label]" }.joined(separator: " --> "))
        XCTAssertNil(try XCTUnwrap(evaluation.lastValid).layout())
    }

    func testOfflineDiagramEvaluationKeepsLastValidSourceIsolated() throws {
        var preview = DiagramEvaluation()
        preview.edit("graph LR")
        XCTAssertEqual(preview.issue, .incomplete)
        XCTAssertNil(preview.lastValid)
        preview.edit("graph LR\nA")
        XCTAssertEqual(preview.lastValid?.labels, ["A"])
        let valid = "flowchart TD\r\nA[初期] --> B[End]\r\nB --> C"
        preview.edit(valid)
        XCTAssertNil(preview.issue)
        XCTAssertEqual(preview.lastValid?.labels, ["初期", "End", "C"])
        XCTAssertEqual(preview.lastValid?.source.utf8.map { $0 }, Array(valid.utf8))
        for source in ["graph LR\nA -->", "graph LR\nA --> A", "flowchart TD\nA --> B\nC --> D",
                       "graph LR\nA[https://example.org]", "graph LR\nA[<script>]", "graph LR\nclick A",
                       "graph LR\nA\n%%{init:foo}%%", "graph LR\n" + String(repeating: "A", count: 4097)] {
            preview.edit(source)
            XCTAssertNotNil(preview.issue)
            XCTAssertEqual(preview.lastValid?.source, valid)
            XCTAssertEqual(preview.draft, source)
        }
        preview.edit("")
        XCTAssertNil(preview.lastValid)
        XCTAssertEqual(preview.issue, .incomplete)
    }

    func testSourceCommandLabelsStaySeparateFromExactReturnRouting() throws {
        let choices = TextDocSlashOption.filtered(query: "/code").map(\.modernSourceLabel)
        XCTAssertEqual(choices.first?.kind, .code)
        XCTAssertEqual(choices.first?.title, "Insert Code Block")
        XCTAssertEqual(choices.first { $0.kind == .monospaced }?.title, "Code")
        for phrase in ["/inline code", "/code block", "/insert code block"] {
            let query = phrase as NSString
            XCTAssertNotNil(TextDocSlashState.detect(query, selection: NSRange(location: query.length, length: 0)))
            XCTAssertEqual(TextDocSlashOption.filtered(query: phrase).first?.kind,
                           phrase == "/inline code" ? .monospaced : .code)
        }
    }

    func testInlineCodeProtectsLiteralInputWithoutChangingOrdinaryTypography() throws {
        let option = try XCTUnwrap(TextDocSlashOption.filtered(query: "/mono").first)
        guard case .format(.toggleInlineCode) = option.editorRoute(modern: true),
              case .format(.applyBlockStyle(.monospaced)) = option.editorRoute(modern: false)
        else { return XCTFail("Unexpected inline code routing") }
        let original = UIFont.boldSystemFont(ofSize: 19)
        let code = DocsInlineCode.font(from: original)
        XCTAssertTrue(TextDocSlashState.literal(TextBlock(), font: code))
        XCTAssertTrue(code.fontDescriptor.symbolicTraits.contains(.traitBold))
        XCTAssertEqual(code.pointSize, 19)
        let restored = DocsInlineCode.font(from: code, restoring: UIFont.systemFont(ofSize: 15))
        XCTAssertFalse(TextDocSlashState.literal(TextBlock(), font: restored))
        XCTAssertEqual(restored.pointSize, 19)
    }

    func testEquationPreviewRecoversInCurrentAppearanceAndClearsWhenEmpty() throws {
        var preview = DocsEquationPreview()
        preview.refresh("x^2", dark: false)
        let light = try XCTUnwrap(preview.image)
        preview.refresh("\\frac{x}{", dark: true)
        XCTAssertNotNil(preview.issue)
        XCTAssertEqual(preview.renderedSource, "x^2")
        let dark = try XCTUnwrap(preview.image)
        XCTAssertFalse(light === dark)
        preview.refresh("\\frac{x}{2}", dark: true)
        XCTAssertNil(preview.issue)
        XCTAssertEqual(preview.renderedSource, "\\frac{x}{2}")
        preview.refresh("\t\n ", dark: true)
        XCTAssertNil(preview.image)
        XCTAssertNil(preview.issue)
        XCTAssertNil(preview.renderedSource)
    }

    func testEquationSnippetSeparatesControlWordsAtSelectionEdges() {
        let raw: NSString = "😀=x+y"
        let range = raw.range(of: "x+")
        XCTAssertEqual(DocsEquationInput.token("\\pi", in: raw, selection: range), "\\pi ")
        XCTAssertEqual(DocsEquationInput.token("\\sqrt{x}", in: raw, selection: range), "\\sqrt{x}")
        XCTAssertEqual(DocsEquationInput.token("x^{2}", in: "\\pi", selection: NSRange(location: 3, length: 0)), " x^{2}")
        XCTAssertNil(DocsEquationInput.token("x", in: raw, selection: NSRange(location: 0, length: 99)))
    }

    func testSourceSaveDistinguishesEquivalentUnicodeRepresentations() {
        let composed = TextBlockContent.code(.swift, "é/")
        let decomposed = TextBlockContent.code(.swift, "e\u{301}/")
        XCTAssertEqual(composed, decomposed)
        XCTAssertFalse(DocsSourcePresentation.matches(composed, decomposed))
        XCTAssertTrue(DocsSourcePresentation.matches(composed, composed))
        XCTAssertFalse(DocsSourcePresentation.matches(.equation("é"), .equation("e\u{301}")))
        XCTAssertFalse(DocsSourcePresentation.matches(composed, nil))
    }

    func testSourceOnlyEditKeepsOriginalIDsAndLegacyFallback() {
        for (raw, palette) in [("  custom/日本語  ", "\tNight 🌙 "), (" C++ ", " GitHub Dark ")] {
            let saved = DocsCodeSaveOptions(legacy: .swift, originalLanguage: raw, originalTheme: palette,
                                            language: DocsCodeLanguage.resolved(id: raw, fallback: .swift), theme: DocsCodeTheme.resolved(id: palette))
            XCTAssertEqual(saved.languageID, raw)
            XCTAssertEqual(saved.themeID, palette)
            XCTAssertEqual(saved.legacy, .swift)
            let changed = DocsCodeSaveOptions(legacy: .swift, originalLanguage: raw, originalTheme: palette,
                                              language: DocsCodeLanguage.resolved(id: "rust", fallback: .plain),
                                              theme: DocsCodeTheme.resolved(id: nil))
            XCTAssertEqual(changed.languageID, "rust")
            XCTAssertNil(changed.themeID)
            XCTAssertEqual(changed.legacy, .plain)
        }
    }

    func testIndentationPreservesUnicodeLineEndingsAndUnselectedLastLine() throws {
        let raw: NSString = "😀\r\n /x\nlast"
        let selected = NSRange(location: 0, length: raw.range(of: "last").location)
        let edit = try XCTUnwrap(DocsCodeIndent.edit(raw, selection: selected, outdent: false))
        let changed = raw.replacingCharacters(in: edit.range, with: edit.replacement) as NSString
        XCTAssertEqual(changed as String, "\t😀\r\n\t /x\nlast")
        let inverse = try XCTUnwrap(DocsCodeIndent.edit(changed, selection: edit.selection, outdent: true))
        XCTAssertEqual(changed.replacingCharacters(in: inverse.range, with: inverse.replacement), raw as String)
        XCTAssertEqual(inverse.selection, selected)
        let caret = NSRange(location: 2, length: 0)
        XCTAssertEqual(DocsCodeIndent.edit(raw, selection: caret, outdent: false)?.replacement, "\t")
        XCTAssertNil(DocsCodeIndent.edit(raw, selection: caret, outdent: true))
        let spaces = try XCTUnwrap(DocsCodeIndent.edit("     x", selection: caret, outdent: true))
        XCTAssertEqual(spaces.replacement, " x")
        XCTAssertEqual(spaces.selection.location, 0)
        XCTAssertNil(DocsCodeIndent.edit(raw, selection: NSRange(location: NSNotFound, length: 0), outdent: false))
    }

    func testCodePreviewRetainsStorageAndReturnsToTheOriginalSelection() {
        let editor = UITextView()
        let session = DocsCodePreviewSession()
        editor.text = "a\r\n😀é\t/"
        let original = editor.textStorage
        let range = (editor.text as NSString).range(of: "😀é")
        editor.selectedRange = range
        session.setPreview(true, in: editor)
        XCTAssertFalse(editor.isEditable)
        XCTAssertTrue(editor.isSelectable)
        editor.selectedRange = NSRange(location: 0, length: 1)
        session.setPreview(true, in: editor)
        session.setPreview(false, in: editor)
        XCTAssertTrue(editor.isEditable)
        XCTAssertTrue(original === editor.textStorage)
        XCTAssertEqual(editor.selectedRange, range)
        XCTAssertEqual(editor.text, "a\r\n😀é\t/")
    }

    func testSourcePresentationUsesTheSameRuleForNewAndExistingBlocks() {
        for classic in [true, false] {
            for kind in TextDocSlashOption.Kind.allCases {
                XCTAssertEqual(DocsSourcePresentation.fullScreen(kind, classic: classic),
                               !classic && (kind == .code || kind == .equation))
            }
            XCTAssertEqual(DocsSourcePresentation.fullScreen(content: .code(.swift, "let a = 3"), classic: classic), !classic)
            XCTAssertEqual(DocsSourcePresentation.fullScreen(content: .equation("x"), classic: classic), !classic)
            XCTAssertFalse(DocsSourcePresentation.fullScreen(content: .whiteboard(UUID()), classic: classic))
            XCTAssertFalse(DocsSourcePresentation.fullScreen(content: .pageBreak, classic: classic))
        }
    }

    func testSyntaxOptionsPreserveOrderAndPreviewEveryLightAndDarkPalette() {
        for dark in [true, false] {
            let themes = DocsSyntaxOption.list(themes: true, dark: dark, original: nil)
            let languages = DocsSyntaxOption.list(themes: false, dark: dark, original: nil)
            XCTAssertEqual(themes.count, 19)
            XCTAssertEqual(languages.count, 37)
            XCTAssertEqual(themes.map(\.name), DocsCodeTheme.all.map(\.displayName))
            XCTAssertEqual(languages.map(\.name), DocsCodeLanguage.all.map(\.displayName))
            for (theme, choice) in zip(DocsCodeTheme.all, themes) {
                XCTAssertEqual(theme.id, choice.id)
                XCTAssertEqual(theme.palette(dark: dark), choice.palette)
            }
            for (language, choice) in zip(DocsCodeLanguage.all, languages) {
                XCTAssertEqual(language.id, choice.id)
                XCTAssertNil(choice.palette)
            }
            for isTheme in [false, true] {
                let custom = DocsSyntaxOption.list(themes: isTheme, dark: dark, original: "Café / custom")
                XCTAssertEqual(custom.first?.id, "Café / custom")
                XCTAssertEqual(Set(custom.map(\.id)).count, isTheme ? 20 : 38)
            }
        }
    }

    func testBuiltInTemplatesProduceIndependentBlockIDsAcrossTwoInsertions() {
        let first = TextTemplatePreset.revision.document
        let second = TextTemplatePreset.revision.document
        let ids1 = Set((first.textBlocks ?? []).map(\.id))
        let ids2 = Set((second.textBlocks ?? []).map(\.id))
        XCTAssertFalse(ids1.isEmpty)
        XCTAssertTrue(ids1.isDisjoint(with: ids2))
    }

    func testEquationRendererReturnsErrorForInvalidTeXWithoutCrashing() {
        XCTAssertThrowsError(try TextContentRenderer.equation("\\definitelyInvalid{1}", dark: false))
        XCTAssertNoThrow(try TextContentRenderer.equation("\\frac{1}{2} + \\pi", dark: false))
    }

    func testCodeRendererPreservesExactWhitespaceAndHandlesPlainText() {
        let sample = "func hi() {\n    print(\"ok\")\n}"
        let rendered = TextContentRenderer.code(sample, language: .swift, dark: true)
        XCTAssertEqual(rendered.string, sample)
        let plain = TextContentRenderer.code("a   b\n  c", language: .plain, dark: false)
        XCTAssertEqual(plain.string, "a   b\n  c")
    }
}

/// D04.3 feasibility only. The app must not reinterpret an ordinary code block.
/// This deliberately small grammar accepts only a node or one directed chain.
private struct DiagramEvaluation {
    enum Issue: Error { case incomplete, unsupported, limit }
    struct Chain {
        let source: String
        let horizontal: Bool
        let labels: [String]
    }
    private(set) var draft = ""
    private(set) var lastValid: Chain?
    private(set) var issue: Issue?

    mutating func edit(_ source: String) {
        draft = source
        if source.isEmpty { lastValid = nil }
        do {
            lastValid = try Self.parse(source)
            issue = nil
        } catch { issue = (error as? Issue) ?? .unsupported }
    }

    private static func parse(_ source: String) throws -> Chain {
        guard source.utf16.prefix(4097).count <= 4096 else { throw Issue.limit }
        let lines = source.split(whereSeparator: { $0.isNewline })
        guard let header = lines.first else { throw Issue.incomplete }
        let words = header.split(whereSeparator: { $0.isWhitespace })
        guard words.count == 2, ["graph", "flowchart"].contains(String(words[0])),
              ["LR", "TD", "TB"].contains(String(words[1])) else { throw Issue.unsupported }
        var names = [String]()
        var labels = [String]()
        for line in lines.dropFirst() {
            let parts = String(line).components(separatedBy: "-->")
            for (i, part) in parts.enumerated() {
                let token = part.trimmingCharacters(in: .whitespaces)
                guard !token.isEmpty else { throw Issue.incomplete }
                let name = String(token.prefix { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") })
                guard !name.isEmpty, name.count <= 32 else { throw Issue.unsupported }
                let suffix = token.dropFirst(name.count)
                if i == 0, !names.isEmpty {
                    guard parts.count > 1, names.last == name, suffix.isEmpty else { throw Issue.unsupported }
                    continue
                }
                guard names.count < 12 else { throw Issue.limit }
                guard !names.contains(name) else { throw Issue.unsupported }
                var label = name
                if !suffix.isEmpty {
                    guard suffix.first == "[", suffix.last == "]" else { throw Issue.unsupported }
                    label = String(suffix.dropFirst().dropLast())
                    guard !label.trimmingCharacters(in: .whitespaces).isEmpty, label.utf16.count <= 32,
                          label.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }) else {
                        throw Issue.unsupported
                    }
                }
                names.append(name)
                labels.append(label)
            }
        }
        guard !labels.isEmpty else { throw Issue.incomplete }
        return Chain(source: source, horizontal: words[1] == "LR", labels: labels)
    }
}

private extension DiagramEvaluation.Chain {
    struct Layout {
        let bounds: CGRect
        let frames: [CGRect]
        let labels: [NSAttributedString]
        let horizontal: Bool

        @MainActor func draw() {
            UIColor.black.setStroke()
            for (i, rect) in frames.enumerated() {
                let outline = UIBezierPath(roundedRect: rect, cornerRadius: 7)
                outline.stroke()
                let label = labels[i]
                let size = label.size()
                label.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2))
                guard i > 0 else { continue }
                let previous = frames[i - 1]
                let from = horizontal ? CGPoint(x: previous.maxX, y: previous.midY) : CGPoint(x: previous.midX, y: previous.maxY)
                let to = horizontal ? CGPoint(x: rect.minX, y: rect.midY) : CGPoint(x: rect.midX, y: rect.minY)
                let path = UIBezierPath()
                path.move(to: from)
                path.addLine(to: to)
                for sign: CGFloat in [-1, 1] {
                    path.move(to: to)
                    path.addLine(to: CGPoint(x: to.x + (horizontal ? -7 : 4 * sign),
                                             y: to.y + (horizontal ? 4 * sign : -7)))
                }
                path.stroke()
            }
        }
    }

    @MainActor func layout() -> Layout? {
        let runs = labels.map { NSAttributedString(string: $0, attributes: [
            .font: UIFont.systemFont(ofSize: 15), .foregroundColor: UIColor.black
        ]) }
        let width = ceil(runs.map { $0.size().width }.max() ?? 0) + 24
        let height = ceil(runs.map { $0.size().height }.max() ?? 0) + 16
        let frames = runs.indices.map { i in
            CGRect(x: 8 + (horizontal ? CGFloat(i) * (width + 28) : 0),
                   y: 8 + (horizontal ? 0 : CGFloat(i) * (height + 28)), width: width, height: height)
        }
        guard let last = frames.last, last.maxX + 8 <= 1024, last.maxY + 8 <= 1024 else { return nil }
        return Layout(bounds: CGRect(x: 0, y: 0, width: last.maxX + 8, height: last.maxY + 8),
                      frames: frames, labels: runs, horizontal: horizontal)
    }
}
