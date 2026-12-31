from pathlib import Path
import unittest


class CodexSwipeContinuityTests(unittest.TestCase):
    def setUp(self):
        editor = Path(__file__).resolve().parents[1] / "App/Sources/Editor"
        self.host = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf-8")
        self.surface = (editor / "DocsDirectBlocks.swift").read_text(encoding="utf-8")

    def test_use_final_position_even_without_changed_sample(self):
        swipe = self.host.split("@objc func swipeBlock", 1)[1].split("weak var quickTap", 1)[0]
        self.assertEqual(swipe.count(".entrySelection("), 3)
        self.assertIn("parent.finishDirectSwipe(finalIDs, !finalIDs.isEmpty)", swipe)
        self.assertIn("guard parent.activeQuickPane()", swipe)
        self.assertIn("#selector(Coordinator.interruptBlockSwipe)", self.host)
        self.assertIn("parent.directSelectionID() == token", self.host)

    def test_reflow_waits_for_entry_hold_pull_sweep_or_lift(self):
        self.assertIn("reflowGate.begin(layout.id, .entry)", self.host)
        self.assertEqual(self.surface.count("input.onInteraction(model.id, true)"), 3)
        self.assertIn("defer { input.onInteraction(model.id, false) }", self.surface)
        self.assertIn("reflowGate.deferIfBusy(token)", self.host)
        self.assertIn("directLayout?.id == token, ownsActivePane", self.host)

    def test_shared_line_geometry_and_zoom(self):
        measure = self.host.split("private func computeActiveRowRect", 1)[1].split("return (try?", 1)[1]
        self.assertTrue(measure.lstrip().startswith("DocsDirectLayout.contentFrame"))
        self.assertEqual(self.host.count("activeRowRect.minX - nextRowRect.minX"), 2)
        for call in self.host.split("DocsActiveRowGeometry.trailingReserve(")[1:]:
            self.assertIn("zoom: swipeZoom", call.split(")", 1)[0])
