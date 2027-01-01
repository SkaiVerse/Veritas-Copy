from pathlib import Path
import unittest


class GeminiEditorChromeTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(__file__).resolve().parent.parent

    def test_inspector_sidebar_targets_and_voiceover_states(self):
        src = (self.root / "App/Sources/Editor/DocsInspectorSidebar.swift").read_text(encoding="utf-8")
        sidebar_header = src.split("private var sidebarHeader: some View", 1)[1].split("private var tabBar: some View", 1)[0]
        self.assertNotIn(".frame(width: 30, height: 30)", sidebar_header)
        for tiny in (
            ".frame(width: 28, height: 28)",
            ".frame(maxWidth: .infinity, minHeight: 32, maxHeight: 32)",
            ".frame(width: 20, height: 26)",
            ".frame(width: 26, height: 24)",
            ".frame(width: 24, height: 24)",
        ):
            self.assertNotIn(tiny, src)
        self.assertGreaterEqual(src.count(".frame(minWidth: 44, minHeight: 44)"), 9)
        self.assertIn('.accessibilityValue(isFolded ? "Collapsed" : "Expanded")', src)
        self.assertIn('.accessibilityValue(task.isCompleted ? "Completed" : "Open")', src)
        self.assertIn('.accessibilityValue(memory.showReplace ? "Shown" : "Hidden")', src)
        # Preserve existing pins.
        self.assertIn("Table search stopped.", src)
        self.assertIn("if result.incompleteSources", src)
        self.assertIn("Open (\\(openItems.count))", src)
        self.assertIn("Completed (\\(completedItems.count))", src)

    def test_sketch_card_menu_target_and_accessibility_label(self):
        src = (self.root / "App/Sources/Editor/DocsSourceAndSketch.swift").read_text(encoding="utf-8")
        self.assertNotIn('.frame(width: 28, height: 28)', src)
        self.assertIn('.accessibilityLabel("Sketch options")', src)

    def test_export_sheet_root_orphan_caption_matches_integrated_contract(self):
        src = (self.root / "App/Sources/Editor/DocsExportSheet.swift").read_text(encoding="utf-8")
        self.assertNotIn("Root page only. Unassigned media stays out.", src)
        self.assertIn("Root page and valid root-owned unassigned media only. Subpage content stays out.", src)
