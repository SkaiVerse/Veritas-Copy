from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parents[1] / "App/Sources/Editor"


class CodexRecordReturnTests(unittest.TestCase):
    def test_only_visible_open_requests_selection(self):
        card = (ROOT / "DocsCollectionCard.swift").read_text(encoding="utf8")
        editor = (ROOT / "TextDocumentEditorView.swift").read_text(encoding="utf8")
        self.assertIn("allowHiddenHit: origin == nil", card)
        self.assertIn("if !opening.outsideView { openedVisible?(id) }", card)
        self.assertIn("saved.result.visibleGroups(in: view)", card)
        present = editor.split("private func presentRecord(", 1)[1].split("private var docsRecordOverlay", 1)[0]
        self.assertNotIn("lastRecord = (target.link.id", present)
        self.assertIn("openedVisible: { id in", editor)
