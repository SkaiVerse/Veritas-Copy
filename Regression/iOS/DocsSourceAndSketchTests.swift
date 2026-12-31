import XCTest
import UIKit
import DocumentModel
@testable import Veritas

@MainActor
final class DocsSourceAndSketchHostedTests: XCTestCase {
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
