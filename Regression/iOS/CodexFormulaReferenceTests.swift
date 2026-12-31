import XCTest
import DocumentModel
@testable import Veritas

final class CodexFormulaReferenceTests: XCTestCase {
    @MainActor
    func testNewFormulaReplacesPlainSpokenValueAndRejectsStalePreview() throws {
        let locale = Locale(identifier: "en_US")
        var table = VeritasTableObject(rect: RectD(x: 0, y: 0, width: 360, height: 120), rows: 2, columns: 2)
        var cell = table.cell(row: 0, col: 0)
        cell.text = "old"
        table.updateCell(cell)
        let draft = TableFormulaDraft(documentID: UUID(), table: table, cell: cell)
        let session = DocsFormulaSession(draft, revision: 1)
        session.buffer = DocsFormulaBuffer("=2+3")
        session.preview = DocsFormulaPreview.evaluate(draft, source: session.buffer.source,
                                                     closing: nil, previous: nil, locale: locale)
        let preview = try XCTUnwrap(session.currentPreview(locale: locale))
        XCTAssertEqual(session.referenceValue(draft.address, current: preview), "5")
        XCTAssertNil(session.currentPreview(locale: Locale(identifier: "fr_FR")))
        session.buffer = DocsFormulaBuffer("=4+")
        XCTAssertNil(session.currentPreview(locale: locale))
        XCTAssertEqual(session.referenceValue(draft.address, current: session.currentPreview(locale: locale)), "=4+")
        session.buffer = DocsFormulaBuffer("=2+3")
        session.retired = true
        XCTAssertNil(session.currentPreview(locale: locale))
        XCTAssertEqual(draft.cell.text, "old")
    }
}
