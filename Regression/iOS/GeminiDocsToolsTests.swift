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

    @MainActor
    func testC02SavedStylesFilterAndPresetGridBoundaries() {
        var saved = DocsSavedStyles()
        let draft = DocsPageDraft(VeritasDocument(title: "Style Test", layoutMode: .textDocument, richBodyPlainText: "Body"))
        XCTAssertTrue(saved.name("Editorial Warm", draft: draft, rename: nil))
        XCTAssertTrue(saved.name("Lab Report", draft: draft, rename: nil))
        XCTAssertEqual(saved.filteredItems(query: "   ").count, 2)
        XCTAssertEqual(saved.filteredItems(query: "editorial").map(\.name), ["Editorial Warm"])
        XCTAssertTrue(saved.filteredItems(query: "missing-style").isEmpty)

        XCTAssertEqual(DocsPagePreset.all.count, 16)
        XCTAssertEqual(Set(DocsPagePreset.all.map(\.id)).count, 16)
        XCTAssertEqual(DocsStyleGrid.columns(width: 320, accessibility: true), 1)
        XCTAssertEqual(DocsStyleGrid.columns(width: 540, accessibility: false), 3)
    }

    @MainActor
    func testG04EquationSnippetLabelsAreDescriptiveForAllShortcuts() {
        let tokens = [
            "\\frac{a}{b}", "\\sqrt{x}", "\\sqrt[3]{x}",
            "\\begin{aligned}x &= a+b \\\\ &= c\\end{aligned}",
            "\\begin{cases}x & x>0 \\\\ 0 & x\\leq 0\\end{cases}",
            "\\begin{pmatrix}a & b \\\\ c & d\\end{pmatrix}",
            "x^{2}", "a_{n}", "\\sum", "\\int", "\\pi", "\\alpha", "\\leq", "\\geq"
        ]
        for token in tokens {
            let label = DocsEquationPreview.snippetLabel(token)
            XCTAssertNotEqual(label, token, "Missing spoken label for \(token)")
            XCTAssertFalse(label.isEmpty)
        }
        XCTAssertEqual(DocsEquationPreview.snippetLabel("\\frac{a}{b}"), "Fraction a over b")
        XCTAssertEqual(DocsEquationPreview.snippetLabel("\\pi"), "Pi")
    }

    @MainActor
    func testG04CodeSavePreservesWhitespaceEmojiAndCustomMetadata() {
        XCTAssertFalse(DocsSourcePresentation.canSave(""))
        XCTAssertFalse(DocsSourcePresentation.canSave("  \t\n  "))
        let sample = "\t  let badge = \"😀\" // " + String(repeating: "x", count: 400) + "\n"
        XCTAssertTrue(DocsSourcePresentation.canSave(sample))

        let unchanged = DocsCodeSaveOptions(
            legacy: .swift,
            originalLanguage: "custom-lang",
            originalTheme: "custom-theme",
            language: DocsCodeLanguage.resolved(id: "custom-lang", fallback: .swift),
            theme: DocsCodeTheme.resolved(id: "custom-theme")
        )
        XCTAssertEqual(unchanged.languageID, "custom-lang")
        XCTAssertEqual(unchanged.themeID, "custom-theme")

        let languages = DocsSyntaxOption.list(themes: false, dark: true, original: "custom-lang")
        XCTAssertEqual(languages.first?.id, "custom-lang")
        XCTAssertEqual(languages.first?.name, "custom-lang (Custom)")
        let themes = DocsSyntaxOption.list(themes: true, dark: true, original: "custom-theme")
        XCTAssertEqual(themes.first?.id, "custom-theme")
        XCTAssertEqual(themes.first?.name, "custom-theme (Custom)")
    }

    @MainActor
    func testG04EquationPreviewAccessibilityDistinguishesLastValidFromCurrent() {
        XCTAssertEqual(DocsEquationPreview.previewAccessibilityLabel(issue: nil, displayed: "x^2"), "x^2")
        XCTAssertEqual(
            DocsEquationPreview.previewAccessibilityLabel(issue: "Incomplete expression", displayed: "x^2"),
            "Last valid preview: x^2"
        )
    }

    @MainActor
    func testB05PageTileDisplayTitleHandlesBlankAndWhitespace() {
        XCTAssertEqual(DocsPageTile.displayTitle(""), "Page Title")
        XCTAssertEqual(DocsPageTile.displayTitle("   \t\n  "), "Page Title")
        XCTAssertEqual(DocsPageTile.displayTitle("🚀 Launch Plan"), "🚀 Launch Plan")
    }

    @MainActor
    func testC02SavedStyleSwatchInfoPreservesPaperInkAndAppearance() {
        var style = TextPageStyle()
        style.documentColorHex = "#191B20"
        style.textColorHex = "#F1F3F7"
        let item = DocsSavedStyles.Item(id: UUID(), name: "Night", style: style, paper: .dark)
        let info = DocsSavedStyles.swatchInfo(for: item)
        XCTAssertEqual(info.paperHex, "#191B20")
        XCTAssertEqual(info.inkHex, "#F1F3F7")
        XCTAssertTrue(info.isDark)

        let plain = DocsSavedStyles.Item(id: UUID(), name: "Clean", style: TextPageStyle(), paper: .white)
        let plainInfo = DocsSavedStyles.swatchInfo(for: plain)
        XCTAssertNil(plainInfo.paperHex)
        XCTAssertNil(plainInfo.inkHex)
        XCTAssertFalse(plainInfo.isDark)
    }

    @MainActor
    func testB05CardLayoutLimitAndLegacyEmojiSlots() {
        XCTAssertTrue(DocsCardLayout.sideBySide(size: CGSize(width: 570, height: 386), accessibility: false))
        XCTAssertFalse(DocsCardLayout.sideBySide(size: CGSize(width: 569, height: 386), accessibility: false))
        XCTAssertFalse(DocsCardLayout.sideBySide(size: CGSize(width: 700, height: 500), accessibility: true))
        XCTAssertEqual(DocsCardGallery.limit(0), 1)
        XCTAssertEqual(DocsCardGallery.limit(9), 6)

        let updated = DocsCardEmoji.replacing("🚀🔥🎯🌱💡✅", slot: 5, with: "📌")
        XCTAssertEqual(Array(updated).count, 6)
        XCTAssertEqual(Array(updated).last, "📌")
    }

    func testD01InspectorShortcutHintsHideOnCompactAndAccessibility() {
        XCTAssertTrue(DocsTableInspector.showsShortcutHints(width: 300, accessible: false))
        XCTAssertFalse(DocsTableInspector.showsShortcutHints(width: 299, accessible: false))
        XCTAssertFalse(DocsTableInspector.showsShortcutHints(width: 330, accessible: true))
    }

    func testD01TableBarSelectionWidthAndDuplicateSuppression() {
        XCTAssertEqual(DocsTableBar.selectionMaxWidth(paneWidth: 320), 126)
        XCTAssertEqual(DocsTableBar.selectionMaxWidth(paneWidth: 390), 178)
        XCTAssertFalse(DocsTableBar.showsStripStyleButton(modern: true, mode: .normal, selectionCount: 1))
        XCTAssertTrue(DocsTableBar.showsStripStyleButton(modern: true, mode: .normal, selectionCount: 2))
        XCTAssertTrue(DocsTableBar.showsStripStyleButton(modern: true, mode: .normal, selectionCount: nil))
        XCTAssertTrue(DocsTableBar.showsStripStyleButton(modern: true, mode: .range, selectionCount: 1))
        XCTAssertTrue(DocsTableBar.showsStripStyleButton(modern: false, mode: .normal, selectionCount: 1))
        XCTAssertTrue(DocsTableBar.showsStripWriteBelowButton(selectionCount: nil))
        XCTAssertFalse(DocsTableBar.showsStripWriteBelowButton(selectionCount: 1))
    }

    func testD02FormulaInlineFeedbackBreakpoint() {
        XCTAssertFalse(DocsFormulaPlacement.inlineFeedback(width: 340))
        XCTAssertFalse(DocsFormulaPlacement.inlineFeedback(width: 399))
        XCTAssertTrue(DocsFormulaPlacement.inlineFeedback(width: 400))
        XCTAssertTrue(DocsFormulaPlacement.compactTools(width: 340, size: .large))
    }
}
