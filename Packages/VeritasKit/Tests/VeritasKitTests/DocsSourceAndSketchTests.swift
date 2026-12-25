import XCTest
@testable import DocumentModel

final class DocsSourceAndSketchTests: XCTestCase {
    func testSketchObjectClampsDimensionsAndRoundTrips() throws {
        let sketch = DocsSketchObject(
            title: "Architecture",
            drawingFilename: "abc123.pkdrawing",
            canvasWidth: 9999,
            canvasHeight: 10,
            background: .grid
        )
        XCTAssertEqual(sketch.canvasWidth, 2048)
        XCTAssertEqual(sketch.canvasHeight, 160)
        XCTAssertEqual(sketch.background, .grid)

        var doc = VeritasDocument(title: "Design", layoutMode: .textDocument, richBodyPlainText: "Notes")
        doc.docsSketches = [sketch]
        let data = try JSONEncoder().encode(doc)
        let decoded = try JSONDecoder().decode(VeritasDocument.self, from: data)
        XCTAssertEqual(decoded.docsSketches?.count, 1)
        XCTAssertEqual(decoded.docsSketches?.first?.drawingFilename, "abc123.pkdrawing")
        XCTAssertEqual(decoded.docsSketches?.first?.background, .grid)
    }

    func testLegacyDocumentDecodesNilSketches() throws {
        let doc = VeritasDocument(title: "Old", layoutMode: .textDocument, richBodyPlainText: "Plain")
        let data = try JSONEncoder().encode(doc)
        let decoded = try JSONDecoder().decode(VeritasDocument.self, from: data)
        XCTAssertNil(decoded.docsSketches)
    }

    func testTemplateGalleryFilterMatchesTitleCategoryAndSummary() {
        let all = DocsTemplateCardDescriptor.builtIns
        XCTAssertGreaterThanOrEqual(all.count, 6)
        XCTAssertEqual(DocsTemplateCardDescriptor.filter(all, query: "").count, all.count)
        XCTAssertTrue(DocsTemplateCardDescriptor.filter(all, query: "expense").contains(where: { $0.id == "expense-tracker" && $0.includesTable }))
        XCTAssertTrue(DocsTemplateCardDescriptor.filter(all, query: "planning").contains(where: { $0.id == "meeting-notes" }))
        XCTAssertTrue(DocsTemplateCardDescriptor.filter(all, query: "zzzz-no-match").isEmpty)
    }

    func testCodeFenceAndEquationParserSafety() throws {
        let code = TextBlockContent.code(.swift, "let x = ```hi```")
        XCTAssertTrue(code.markdown.hasPrefix("````swift\n"))
        let node = try TextEquation.parse("\\frac{a}{b} + \\sqrt{x}")
        XCTAssertNotNil(node)
        XCTAssertThrowsError(try TextEquation.parse("\\unknowncommand{x}"))
    }
}
