import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class GeminiDocsToolsTests: XCTestCase {
    func testC01ToolsWidthScrollsCleanlyAtNarrowAndAccessibilitySizes() {
        let narrow = DocsStyleScope.toolsWidth(pane: 320, symbols: 8, accessibility: false)
        XCTAssertGreaterThan(narrow, 320 - 40)

        let ax = DocsStyleScope.toolsWidth(pane: 460, symbols: 6, accessibility: true)
        XCTAssertGreaterThanOrEqual(ax, 484)

        let clamped = DocsStyleScope.clamp(
            CGSize(width: 900, height: -900),
            panel: CGSize(width: 360, height: 220),
            pane: CGSize(width: 400, height: 600)
        )
        XCTAssertEqual(clamped.width, 20)
        XCTAssertEqual(clamped.height, -380)
    }

    func testD01FormulaReferenceAndSummaryLabelsExposeValuesAndExtendedColumns() {
        XCTAssertEqual(
            DocsGridLayout.formulaReferenceAccessibilityLabel(cell: TableAddress(0, 26), role: "selected reference", value: " 42 "),
            "AA1, selected reference, 42"
        )
        XCTAssertEqual(
            DocsGridLayout.formulaReferenceAccessibilityLabel(cell: TableAddress(1, 0), role: "reference", value: "   "),
            "A2, reference, empty"
        )
        XCTAssertEqual(
            DocsGridLayout.summaryAccessibilityLabel(columnIndex: 27, operation: "Sum", formatted: "60"),
            "Column AB, Sum 60"
        )
        XCTAssertEqual(
            DocsGridLayout.summaryAccessibilityLabel(columnIndex: 0, operation: nil, formatted: nil),
            "Column A, No summary"
        )
    }

    @MainActor
    func testD02FormulaOperatorsErrorTransitionsAndTableFormatSwatchNames() {
        for symbol in ["+", "-", "*", "/", "(", ")", ":", ","] {
            let label = DocsFormulaHelp.operatorLabel(symbol)
            XCTAssertNotEqual(label, symbol, "Operator \(symbol) must expose a spoken label")
            XCTAssertFalse(label.isEmpty)
        }
        XCTAssertEqual(DocsFormulaHelp.operatorLabel("*"), "Multiply")
        XCTAssertEqual(DocsFormulaHelp.operatorLabel(":"), "Range colon")
        XCTAssertNil(DocsFormulaHelp.errorAnnouncement(previous: nil, current: nil, composing: false, dragging: false))
        XCTAssertNil(DocsFormulaHelp.errorAnnouncement(previous: .syntax, current: .syntax, composing: false, dragging: false))
        XCTAssertNil(DocsFormulaHelp.errorAnnouncement(previous: nil, current: .syntax, composing: true, dragging: false))
        XCTAssertNil(DocsFormulaHelp.errorAnnouncement(previous: nil, current: .cycle, composing: false, dragging: true))
        XCTAssertEqual(
            DocsFormulaHelp.errorAnnouncement(previous: nil, current: .zero, composing: false, dragging: false),
            "#DIV/0!, Division by zero"
        )
        XCTAssertEqual(
            DocsFormulaHelp.errorAnnouncement(previous: .syntax, current: .cycle, composing: false, dragging: false),
            "#CYCLE!, Circular reference"
        )
        XCTAssertEqual(DocsTableFormat.swatches.count, 23)
        for hex in DocsTableFormat.swatches {
            let name = DocsTableFormat.swatchName(hex)
            XCTAssertFalse(name.hasPrefix("#"), "Swatch \(hex) should use a descriptive VoiceOver name")
            XCTAssertFalse(name.hasPrefix("Color "), "Missing explicit swatch name for \(hex)")
        }
    }
}
