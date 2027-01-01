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

    def test_c02_style_gallery_and_saved_styles_empty_states_and_vo(self):
        root = Path(__file__).resolve().parent.parent
        gallery = (root / "App/Sources/Editor/DocsStyleGallery.swift").read_text(encoding="utf-8")
        saved = (root / "App/Sources/Editor/DocsSavedStyles.swift").read_text(encoding="utf-8")

        self.assertIn("differentiateWithoutColor ? 3 : 2", gallery)
        self.assertIn("DocsStyleGrid.sample(in: geometry.size)", gallery)
        self.assertIn("DocsSavedStylesPanel(draft: $draft, query: query", gallery)

        self.assertIn("func filteredItems(query: String) -> [Item]", saved)
        self.assertIn("No saved styles yet.", saved)
        self.assertIn("No saved styles match this search.", saved)
        self.assertIn('.accessibilityValue(styles.defaultID == item.id ? "Default for new Docs" : "")', saved)

        # G19: saved style rows render paper/ink preview swatch and Style Gallery supports Escape dismiss.
        self.assertIn("static func swatchInfo(for item: Item)", saved)
        self.assertIn("DocsSavedStyles.swatchInfo(for: item)", saved)
        self.assertIn(".keyboardShortcut(.cancelAction)", gallery)

    def test_g04_equation_and_code_accessibility_and_targets(self):
        root = Path(__file__).resolve().parent.parent
        src = (root / "App/Sources/Editor/DocsSourceAndSketch.swift").read_text(encoding="utf-8")

        self.assertIn("static func snippetLabel(_ token: String) -> String", src)
        self.assertIn(".accessibilityLabel(DocsEquationPreview.snippetLabel(token))", src)
        self.assertIn("Copied code source", src)
        self.assertIn("Copied TeX source", src)
        self.assertIn("snippetInput.insert(token, expected: source)", src)
        code_view = src[src.index("struct DocsCodeEditorSheet"):src.index("struct DocsEquationEditorSheet")]
        self.assertEqual(code_view.count("DocsSynchronizedCodeEditor("), 1)

        # G16: 44x44 targets on syntax pickers and copy button, compact Preview/Code menu title, VO save hint.
        picker = src[src.index("private struct DocsSyntaxPicker"):src.index("struct DocsSyntaxOption")]
        self.assertIn(".frame(minWidth: 44, minHeight: 44)", picker)
        self.assertIn("static func canSave(_ source: String) -> Bool", src)
        self.assertIn('Text(showPreview ? "Preview" : "Code").font(.headline).lineLimit(1)', code_view)
        self.assertIn(".frame(minWidth: 44, minHeight: 44)", code_view)
        self.assertIn('.accessibilityHint(DocsSourcePresentation.canSave(source) ? "" : "Enter code before saving")', code_view)

        # G17: equation preview clears stale renderedSource on failed appearance rerender, announces last valid preview,
        # scrolls long fallback monospace source, adds Escape shortcut on Cancel/Done, and VO hint on Save.
        eq_preview = src[src.index("struct DocsEquationPreview"):src.index("struct DocsEquationEditorSheet")]
        self.assertIn("static func previewAccessibilityLabel(issue: String?, displayed: String) -> String", eq_preview)
        self.assertIn("renderedSource = nil", eq_preview)
        eq_sheet = src[src.index("struct DocsEquationEditorSheet"):src.index("private struct DocsCodePreviewTextView")]
        self.assertIn("DocsEquationPreview.previewAccessibilityLabel(", eq_sheet)
        self.assertIn("} else if current.issue != nil {\n                            ScrollView {", eq_sheet)
        self.assertIn(".keyboardShortcut(.cancelAction)", eq_sheet)
        self.assertIn('.accessibilityHint(DocsSourcePresentation.canSave(source) ? "" : "Enter TeX before saving")', eq_sheet)

    def test_b05_page_card_reset_target_and_vo_cues(self):
        root = Path(__file__).resolve().parent.parent
        card = (root / "App/Sources/Editor/DocsPageCard.swift").read_text(encoding="utf-8")

        self.assertIn("differentiateWithoutColor ? 3 : 2", card)
        self.assertIn('.accessibilityHint(asRow ? "" : "Swipe to change card shape")', card)
        self.assertIn('Button("Reset") { reset() }\n                .foregroundStyle(.cyan)\n                .frame(minHeight: 44)', card)
        self.assertIn("private var loading: Bool { request != nil }", card)
        self.assertIn("guard request == nil else { return }", card)

        # G18: whitespace-safe Page Title fallback, AX title/caption wrapping, and Esc cancel shortcut.
        self.assertIn("static func displayTitle(_ raw: String) -> String", card)
        self.assertIn("Text(title).font(.headline).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)", card)
        self.assertIn("Text(title).font(.body.weight(.medium)).lineLimit(typeSize.isAccessibilitySize ? nil : 1)", card)
        self.assertIn(".keyboardShortcut(.cancelAction)", card)

    def test_gemini_docs_tools_xctest_methods_are_discoverable(self):
        ios_dir = Path(__file__).resolve().parent / "iOS"
        test_file = ios_dir / "GeminiDocsToolsTests.swift"
        self.assertTrue(test_file.is_file())
        declared = sorted(set(re.findall(r"\bfunc\s+(test\w+)\s*\(", test_file.read_text(encoding="utf-8"))))
        self.assertGreaterEqual(len(declared), 1)
        inventory = test_inventory(ios_dir)
        for method in declared:
            self.assertIn(("GeminiDocsToolsTests", method), inventory)
