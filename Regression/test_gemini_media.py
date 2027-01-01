from pathlib import Path
import re
import unittest
from simulator import test_inventory


class GeminiMediaPortableTests(unittest.TestCase):
    def test_g02_batch_loader_guards_duplicates_and_supports_cancellation(self):
        root = Path(__file__).resolve().parent.parent
        rows = (root / "App/Sources/Editor/DocsPhotoRows.swift").read_text(encoding="utf-8")

        self.assertIn("var completedIndices = Set<Int>()", rows)
        self.assertIn("isCancelled: (() -> Bool)? = nil", rows)
        self.assertIn("guard state.completedIndices.insert(index).inserted else", rows)
        self.assertIn("if isCancelled?() == true", rows)
        self.assertIn("guard isCancelled?() != true else { return }", rows)

        # Followup requires unique photo identity matching editableIndex, and .join rejects .large group members.
        followup = rows[rows.index("struct DocsPhotoFollowup"):rows.index("struct DocsPhotoRows")]
        self.assertIn("let matches = document.images.filter", followup)
        self.assertIn("let matches = document.images.filter { $0.id == photo.id }", followup)
        self.assertIn("guard matches.count == 1, let match = matches.first", followup)
        self.assertLess(rows.index("guard state.completedIndices.insert"), rows.index("DocsPreparedPhoto($0"))
        picker = (root / "App/Sources/Editor/NoteEditorView.swift").read_text(encoding="utf-8")
        self.assertIn("coordinator.batchCancellation.cancel()", picker)
        self.assertIn("isCancelled: { cancellation.isCancelled }", picker)
        join_branch = rows[rows.index("case .join:"):rows.index("case .separate, .swap:")]
        self.assertIn("$0.displaySize != .large", join_branch)

    def test_gemini_media_xctest_methods_are_discoverable(self):
        ios_dir = Path(__file__).resolve().parent / "iOS"
        test_file = ios_dir / "GeminiMediaTests.swift"
        self.assertTrue(test_file.is_file())
        declared = sorted(set(re.findall(r"\bfunc\s+(test\w+)\s*\(", test_file.read_text(encoding="utf-8"))))
        self.assertGreaterEqual(len(declared), 3)
        inventory = test_inventory(ios_dir)
        for method in declared:
            self.assertIn(("GeminiMediaTests", method), inventory)
