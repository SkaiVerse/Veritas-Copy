from pathlib import Path
import re
import unittest
from simulator import test_inventory


class GeminiTableDensityTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(__file__).resolve().parent.parent

    def test_inspector_targets_destructive_hints_and_helper_localization(self):
        src = (self.root / "App/Sources/Editor/DocsTableInspector.swift").read_text(encoding="utf-8")
        self.assertIn("static func showsShortcutHints(width: CGFloat, accessible: Bool) -> Bool", src)
        self.assertNotIn(".frame(width: 30, height: 40)", src)
        self.assertNotIn(".frame(width: 32, height: 40)", src)
        self.assertNotIn(".frame(width: 38, height: 40)", src)
        self.assertGreaterEqual(src.count(".frame(minWidth: 44, minHeight: 44)"), 3)
        self.assertIn("Text(DocsStrings.label(page.rawValue)).bold()", src)
        self.assertIn('Button(DocsStrings.label(item.destructive ? "Confirm" : "Sort")', src)
        self.assertIn('.accessibilityHint(DocsStrings.label("Removes the entire table. You can undo this."))', src)
        self.assertIn('.accessibilityHint(DocsStrings.label("Values and formulas stay in place."))', src)
        self.assertIn(".multilineTextAlignment(.leading)", src)
        self.assertIn("if showHints {", src)
        # Dynamic page title must never be passed through DocsStrings.label.
        self.assertIn('row(page.title, "doc.text")', src)
        self.assertNotIn("DocsStrings.label(page.title)", src)

    def test_table_bar_density_targets_and_classic_safety(self):
        src = (self.root / "App/Sources/Editor/DocsTableBar.swift").read_text(encoding="utf-8")
        self.assertIn("static func selectionMaxWidth(paneWidth: CGFloat) -> CGFloat", src)
        self.assertIn("static func showsStripStyleButton(modern: Bool, mode: DocsPickMode, selectionCount: Int?) -> Bool", src)
        self.assertIn("static func showsStripWriteBelowButton(selectionCount: Int?) -> Bool", src)
        self.assertNotIn(".frame(minWidth: 38, minHeight: 38)", src)
        self.assertIn(".frame(minWidth: 44, minHeight: 44)", src)
        self.assertIn("if modern || selection != nil { Divider().frame(height: 22).opacity(0.6) }", src)
        self.assertIn(".frame(maxWidth: Self.selectionMaxWidth(paneWidth: paneWidth))", src)
        self.assertIn("if Self.showsStripStyleButton(modern: modern, mode: mode, selectionCount: selection?.cellCount)", src)
        self.assertIn("if table.isAnchored && Self.showsStripWriteBelowButton(selectionCount: selection?.cellCount)", src)
        # Keep trailing fixed trash and pinned controls untouched.
        self.assertIn('.accessibilityLabel(DocsStrings.label("Delete Table"))', src)
        self.assertIn('Button(DocsStrings.label("Select Range"), systemImage: mode == .range ? "checkmark.rectangle" : "rectangle.dashed")', src)
        self.assertIn('Button(DocsStrings.label("Copy Cells")) { perform(.copyCells(cut: false)) }', src)

    def test_table_format_and_formula_density_targets_and_hierarchy(self):
        fmt = (self.root / "App/Sources/Editor/DocsTableFormat.swift").read_text(encoding="utf-8")
        self.assertIn("Text(DocsStrings.label(page.rawValue)).font(.headline)", fmt)
        self.assertIn("Text(DocsStrings.label(target.rawValue))", fmt)
        self.assertNotIn(".frame(minHeight: 42)", fmt)
        self.assertIn(".padding(.horizontal, 10).frame(minHeight: 44)", fmt)
        self.assertIn(".accessibilityLabel(DocsStrings.label(title))", fmt)
        self.assertIn('.accessibilityLabel("\\(target.rawValue), \\(Self.swatchName(hex))")', fmt)

        formula = (self.root / "App/Sources/Editor/DocsFormulaBar.swift").read_text(encoding="utf-8")
        self.assertIn("static func inlineFeedback(width: CGFloat) -> Bool", formula)
        self.assertIn("if compact && inlineStatus {", formula)
        self.assertIn(".foregroundStyle(canApply ? Color.accentColor : Color.secondary)", formula)
        self.assertIn("ScrollView(.horizontal, showsIndicators: false) { referenceTools }", formula)
        bar_body = formula.split("struct DocsFormulaBar: View", 1)[1]
        self.assertEqual(bar_body.count("DocsFormulaField("), 1)
        self.assertLess(bar_body.index("DocsFormulaField("), bar_body.index("ViewThatFits(in: .vertical)"))

    def test_gemini_docs_tools_new_methods_discoverable(self):
        ios_dir = Path(__file__).resolve().parent / "iOS"
        test_file = ios_dir / "GeminiDocsToolsTests.swift"
        declared = sorted(set(re.findall(r"\bfunc\s+(test\w+)\s*\(", test_file.read_text(encoding="utf-8"))))
        inventory = test_inventory(ios_dir)
        for method in declared:
            self.assertIn(("GeminiDocsToolsTests", method), inventory)
