import XCTest
import UIKit
import DocumentModel
@testable import Veritas

@MainActor
final class DocsSourceAndSketchHostedTests: XCTestCase {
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
