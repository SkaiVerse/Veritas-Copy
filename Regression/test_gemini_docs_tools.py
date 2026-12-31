from pathlib import Path
import re
import unittest
from simulator import test_inventory


class GeminiDocsToolsPortableTests(unittest.TestCase):
    def test_c01_style_panel_and_page_style_dock_accessibility_and_targets(self):
        root = Path(__file__).resolve().parent.parent
        style_panel = (root / "App/Sources/Editor/DocsStylePanel.swift").read_text(encoding="utf-8")
        dock = (root / "App/Sources/Editor/DocsPageStyleDock.swift").read_text(encoding="utf-8")

        self.assertIn("let showsScroll = typeSize.isAccessibilitySize || width > panelInnerWidth + 1", style_panel)
        self.assertIn("ScrollView(.horizontal, showsIndicators: showsIndicators)", style_panel)
        self.assertIn('let voLabel = name.hasPrefix("│ ") ? String(name.dropFirst(2)) : name', style_panel)
        self.assertIn(".accessibilityLabel(voLabel)", style_panel)
        self.assertIn('.accessibilityValue(state.mixed ? "Mixed" : (fill ? "Background" : "Text"))', style_panel)
        self.assertIn("let active = !state.mixed && state.fontFamily == name", style_panel)
        self.assertIn('.accessibilityLabel("Equation preview")', style_panel)

        self.assertIn("ViewThatFits(in: .vertical)", dock)
        self.assertIn('.accessibilityValue(isLowContrast ? "Low contrast warning" : "")', dock)
        self.assertNotIn("Solid backdrop \\(hex)", dock)
        self.assertIn("solid backdrop", dock)
        self.assertNotIn(".frame(width: 30, height: 30)", dock)
        self.assertIn("DocsCardPhotoRequest.accepts(pending.id", dock)

    def test_d01_table_grid_exposes_formula_pick_values_and_summary_labels(self):
        root = Path(__file__).resolve().parent.parent
        grid = (root / "App/Sources/Editor/DocsTableGrid.swift").read_text(encoding="utf-8")

        self.assertIn("static func formulaReferenceAccessibilityLabel(", grid)
        self.assertIn("static func summaryAccessibilityLabel(", grid)
        self.assertIn("DocsGridLayout.formulaReferenceAccessibilityLabel(", grid)
        self.assertIn("DocsGridLayout.summaryAccessibilityLabel(", grid)
        self.assertIn("layout.rules(row: r, columnCount: table.columns)", grid)

    def test_d02_formula_bar_and_table_format_accessibility_and_targets(self):
        root = Path(__file__).resolve().parent.parent
        formula = (root / "App/Sources/Editor/DocsFormulaBar.swift").read_text(encoding="utf-8")
        fmt = (root / "App/Sources/Editor/DocsTableFormat.swift").read_text(encoding="utf-8")

        self.assertIn("static func operatorLabel(", formula)
        self.assertIn(".accessibilityLabel(DocsFormulaHelp.operatorLabel(symbol))", formula)
        self.assertIn("static func errorAnnouncement(", formula)
        self.assertIn(".onChange(of: latest?.error?.rawValue)", formula)
        self.assertIn("Applying replaces the original Excel expression and its cached result.", formula)
        self.assertIn("Copied formula source", formula)
        self.assertIn("ScrollView(.horizontal, showsIndicators: false) { referenceTools }", formula)
        bar_body = formula.split("struct DocsFormulaBar: View", 1)[1]
        self.assertEqual(bar_body.count("DocsFormulaField("), 1)
        self.assertLess(bar_body.index("DocsFormulaField("), bar_body.index("ViewThatFits(in: .vertical)"))

        self.assertIn("static func swatchName(", fmt)
        self.assertNotIn('target.rawValue + " #" + hex', fmt)
        self.assertIn('.accessibilityLabel("\\(target.rawValue), \\(Self.swatchName(hex))")', fmt)
        self.assertIn(".accessibilityAddTraits(selected == [color] ? .isSelected : [])", fmt)
        self.assertNotIn(".frame(width: 30, height: 40)", fmt)
        self.assertNotIn(".frame(width: 36, height: 40)", fmt)
        for token in ("paper.background", "paper.foreground", "paper.header", "DocsGridLayout.ruleWidth"):
            self.assertIn(token, fmt)

    def test_gemini_docs_tools_xctest_methods_are_discoverable(self):
        ios_dir = Path(__file__).resolve().parent / "iOS"
        test_file = ios_dir / "GeminiDocsToolsTests.swift"
        self.assertTrue(test_file.is_file())
        declared = sorted(set(re.findall(r"\bfunc\s+(test\w+)\s*\(", test_file.read_text(encoding="utf-8"))))
        self.assertGreaterEqual(len(declared), 1)
        inventory = test_inventory(ios_dir)
        for method in declared:
            self.assertIn(("GeminiDocsToolsTests", method), inventory)
