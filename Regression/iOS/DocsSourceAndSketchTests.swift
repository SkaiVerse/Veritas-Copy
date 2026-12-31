import XCTest
import UIKit
import DocumentModel
@testable import Veritas

@MainActor
final class DocsSourceAndSketchHostedTests: XCTestCase {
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
