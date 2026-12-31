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

    def test_outcome_returns_once_even_if_row_is_deleted(self):
        card = (ROOT / "DocsCollectionCard.swift").read_text(encoding="utf8")
        editor = (ROOT / "TextDocumentEditorView.swift").read_text(encoding="utf8")
        state = (ROOT / "DocsCollectionInlineStore.swift").read_text(encoding="utf8")
        self.assertEqual(card.count("uiState.applySavedOutcome(id, message: message, destination: destination)"), 2)
        self.assertIn("selectionOnly: true, message: saved.message", editor)
        self.assertIn("uiState.canReturn(request, to: projection)", card)
        receiver = state.split("func canReturn(", 1)[1].split("mutating func restore(", 1)[0]
        self.assertLess(receiver.index("if request.message != nil"), receiver.index("projection.item.records.contains"))
        self.assertIn("source.destination(for: source.recordID, in: projection)", receiver)
