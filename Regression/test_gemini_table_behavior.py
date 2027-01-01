from pathlib import Path
import re
import unittest
from simulator import test_inventory


class GeminiTableBehaviorPortableTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(__file__).resolve().parent.parent

    def test_g21_inspector_stale_alert_move_guard_and_clear_hint(self):
        inspector = (self.root / "App/Sources/Editor/DocsTableInspector.swift").read_text(encoding="utf-8")
        self.assertIn("static func canMove(indices: [Int], count: Int, backward: Bool) -> Bool", inspector)
        self.assertIn("static func cellCountLabel(_ count: Int) -> String", inspector)
        self.assertIn(".onChange(of: current) { _, isCurrent in\n            if !isCurrent { warning = nil }", inspector)
        self.assertIn(".disabled(!Self.canMove(indices: indices, count: count, backward: backward))", inspector)
        self.assertIn('.accessibilityHint("Keeps the table structure and formatting.")', inspector)
        self.assertIn("Self.cellCountLabel(range.cellCount)", inspector)

    def test_g22_format_palette_uses_deterministic_mixed_state(self):
        fmt = (self.root / "App/Sources/Editor/DocsTableFormat.swift").read_text(encoding="utf-8")
        palette = fmt[fmt.index("struct PaletteState"):]
        self.assertIn("static func paletteState(from selected: Set<ColorRGBA?>, defaultColor: ColorRGBA) -> PaletteState", palette)
        self.assertNotIn("let currentColor = (selected.first ?? nil)", palette)
        self.assertIn("Mixed selection. Choose a color to apply to all selected cells.", palette)
        self.assertIn('ColorRGBA(hex: "#09C7DF", alpha: 0.25)', palette)
        font_fn = fmt[fmt.index("private func setFontFace"):fmt.index("private var cellPanel")]
        self.assertIn(r"draft.applyDocsTrait(\.docsCode, value: nil, range: range)", font_fn)

    def test_g23_format_preview_supports_pages_justified_and_unclipped_frame(self):
        fmt = (self.root / "App/Sources/Editor/DocsTableFormat.swift").read_text(encoding="utf-8")
        self.assertIn("pageTitles: [UUID: String] = [:]", fmt)
        self.assertIn("static func samplePresentation(", fmt)
        self.assertIn("DocsJustifiedCell(", fmt)
        self.assertIn("unsupported formula", fmt)
        self.assertIn(".frame(minHeight: 60)", fmt)
        self.assertIn("minWidth: 122, maxWidth: typeSize.isAccessibilitySize ? 260 : 220, minHeight: 56", fmt)
        self.assertNotIn(".frame(width: 122, height: 56)", fmt)

    def test_g24_both_callers_wire_live_page_title_map(self):
        fmt = (self.root / "App/Sources/Editor/DocsTableFormat.swift").read_text(encoding="utf-8")
        inspector = (self.root / "App/Sources/Editor/DocsTableInspector.swift").read_text(encoding="utf-8")
        bar = (self.root / "App/Sources/Editor/DocsTableBar.swift").read_text(encoding="utf-8")

        self.assertIn("nonisolated static func pageTitleMap(from entries: [DocsCellPages.Entry]) -> [UUID: String]", fmt)
        self.assertNotIn("Dictionary(uniqueKeysWithValues:", fmt)
        sample_body = fmt[fmt.index("private func sample("):fmt.index("private func link(")]
        self.assertNotIn("pageTitleMap(", sample_body)

        request_body = bar[bar.index("struct DocsStyleRequest:"):bar.index("private struct DocsPendingAction:")]
        self.assertNotIn("pageTitles", request_body)

        detail_body = inspector[inspector.index("private func detail("):inspector.index("private func tile(")]
        self.assertIn("pageTitles: DocsTableFormat.pageTitleMap(from: pages)", detail_body)

        popover_body = bar[bar.index(".popover(item: $style)"):bar.index(".popover(item: $summary)")]
        self.assertIn("pageTitles: DocsTableFormat.pageTitleMap(from: pages)", popover_body)

    def test_g25_strip_pending_confirmation_guards_drift_and_pluralizes_cells(self):
        bar = (self.root / "App/Sources/Editor/DocsTableBar.swift").read_text(encoding="utf-8")
        self.assertIn("nonisolated static func acceptsPending(", bar)
        self.assertIn("private struct DocsPendingTarget: Equatable", bar)
        self.assertIn("private var stripCurrent: Bool { !table.isLocked && range.fits(table) && valid(table, selection) }", bar)
        self.assertIn(".onChange(of: pendingTarget) { _, next in", bar)
        self.assertIn("guard Self.acceptsPending(", bar)
        self.assertIn("valid(table, selection) && valid(item.table, item.selection)", bar)

        confirm_body = bar[bar.index("private func confirm("):bar.index("private func change(")]
        self.assertIn("guard stripCurrent else { return }", confirm_body)
        self.assertIn("let expectedTable = table", confirm_body)
        self.assertIn("let expectedSelection = selection", confirm_body)

        change_body = bar[bar.index("private func change("):bar.index("private struct DocsSummaryView:")]
        self.assertIn("guard stripCurrent else { return }", change_body)

        run_body = bar[bar.index("private func runStructure("):bar.index("private func insert(")]
        self.assertIn("guard stripCurrent, let selection, selection.fits(table),", run_body)

        sort_body = bar[bar.index("private func sortActions("):bar.index("private var calculationMenu:")]
        self.assertIn("destructive: false", sort_body)
        self.assertNotIn("pending = DocsPendingAction(", sort_body)

        self.assertIn('DocsTableInspector.cellCountLabel(range.cellCount)). Contents will stay.', bar)
        self.assertIn('DocsTableInspector.cellCountLabel(range.cellCount)). Formatting will stay.', bar)
        # Preserve Lock/Unlock reachability when locked.
        self.assertIn('Button(DocsStrings.label(table.isLocked ? "Unlock Table" : "Lock Table")) { perform(.lock) }', bar)

    def test_g26_nonisolated_helpers_ax_footer_vo_container_and_strict_inr_oracle(self):
        inspector = (self.root / "App/Sources/Editor/DocsTableInspector.swift").read_text(encoding="utf-8")
        fmt = (self.root / "App/Sources/Editor/DocsTableFormat.swift").read_text(encoding="utf-8")
        bar = (self.root / "App/Sources/Editor/DocsTableBar.swift").read_text(encoding="utf-8")
        swift_tests = (self.root / "Regression/iOS/GeminiTableBehaviorTests.swift").read_text(encoding="utf-8")

        for helper in (
            "nonisolated static func sideBySide(",
            "nonisolated static func showsShortcutHints(",
            "nonisolated static func canMove(",
            "nonisolated static func cellCountLabel(",
            "nonisolated static func commandColumns(",
        ):
            self.assertIn(helper, inspector)
        for helper in (
            "nonisolated static func pageTitleMap(",
            "nonisolated static func samplePresentation(",
            "nonisolated static let swatches = [",
            "nonisolated static func swatchName(",
            "nonisolated static func paletteState(",
        ):
            self.assertIn(helper, fmt)
        for helper in (
            "nonisolated static func selectionMaxWidth(",
            "nonisolated static func showsStripStyleButton(",
            "nonisolated static func showsStripWriteBelowButton(",
            "nonisolated static func acceptsPending(",
        ):
            self.assertIn(helper, bar)

        # Stored let pageTitles ensures close/reopen always resolves live titles.
        self.assertIn("let pageTitles: [UUID: String]", fmt)
        self.assertNotIn("@State private var pageTitles", fmt)
        # AX footer & horizontal VoiceOver preview container.
        self.assertIn(".lineLimit(typeSize.isAccessibilitySize ? 2 : 1)\n                    .minimumScaleFactor(0.75)", fmt)
        self.assertIn(".accessibilityElement(children: .contain)\n        .accessibilityLabel(DocsStrings.label(\"Selected cell preview\"))", fmt)
        # Strict model-oracle assertion replaces broadened || INR check; unsupported formula tested.
        self.assertNotIn('|| inrPres.text.contains("12,345,678.90")', swift_tests)
        self.assertIn("inrFormat.display(.number(12345678.9), locale: Locale(identifier: \"en_IN\"))", swift_tests)
        self.assertIn("unsupported.importSpreadsheetFormula(", swift_tests)
        self.assertIn('XCTAssertEqual(unsupportedPres.accessibilityValue, "A3, …, unsupported formula")', swift_tests)

    def test_gemini_table_behavior_xctest_methods_are_discoverable(self):
        ios_dir = Path(__file__).resolve().parent / "iOS"
        test_file = ios_dir / "GeminiTableBehaviorTests.swift"
        self.assertTrue(test_file.is_file())
        declared = sorted(set(re.findall(r"\bfunc\s+(test\w+)\s*\(", test_file.read_text(encoding="utf-8"))))
        self.assertGreaterEqual(len(declared), 2)
        inventory = test_inventory(ios_dir)
        for method in declared:
            self.assertIn(("GeminiTableBehaviorTests", method), inventory)
