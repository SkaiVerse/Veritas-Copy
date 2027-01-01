from pathlib import Path
import re
import unittest
from simulator import test_inventory


class GeminiCollectionsPortableTests(unittest.TestCase):
    def test_e01_gallery_clearance_accessibility_and_pluralization(self):
        root = Path(__file__).resolve().parent.parent
        gallery = (root / "App/Sources/Editor/DocsCollectionGallery.swift").read_text(encoding="utf-8")
        card = (root / "App/Sources/Editor/DocsCollectionCard.swift").read_text(encoding="utf-8")

        self.assertIn("previewMode == .none && !readOnly && onSelectRecord != nil ? 44 : 0", gallery)
        self.assertNotIn("previewMode == .none && !readOnly && onSelectRecord != nil ? 34 : 0", gallery)
        self.assertIn("func accessibilitySummary(record: CollectionRecord) -> String", gallery)
        self.assertIn("static func recordCountLabel(_ count: Int) -> String", gallery)
        self.assertIn("differentiateWithoutColor ? 3 : 2", gallery)
        self.assertIn("lineLimit(typeSize.isAccessibilitySize ? nil : 1)", gallery)
        self.assertIn(".frame(minHeight: 44)", gallery)
        self.assertIn("DocsRecordSelectionButton(selected: isSelected, title: titleText.isEmpty ? \"Untitled\" : titleText)", gallery)
        self.assertIn("560 : 380, cornerRadius: 0)", gallery)
        self.assertEqual(gallery.count("560 : 380, cornerRadius: 0)"), 2)
        self.assertIn('.accessibilityValue(checked ? "Checked" : "Unchecked")', gallery)
        self.assertIn('Image(systemName: "doc.text")', gallery)
        self.assertIn('Image(systemName: "photo")', gallery)

        cover = (root / "App/Sources/Editor/DocsRecordCover.swift").read_text(encoding="utf-8")
        self.assertIn('.frame(maxWidth: .infinity, maxHeight: .infinity)', cover)

        self.assertIn("static func accessibilityLabel(selected: Bool, title: String) -> String", card)
        self.assertIn(".accessibilityLabel(Self.accessibilityLabel(selected: selected, title: title))", card)
        self.assertIn("DocsCollectionGallery.recordCountLabel(projection.searchCount(uiState.searchQuery))", card)
        self.assertNotIn("projection.searchCount(uiState.searchQuery)) records", card)
        self.assertNotIn("minHeight: iconOnly ? 32 : 24", card)

    def test_e02_board_menus_and_record_fields_targets_and_vo(self):
        root = Path(__file__).resolve().parent.parent
        board = (root / "App/Sources/Editor/DocsCollectionBoard.swift").read_text(encoding="utf-8")
        fields = (root / "App/Sources/Editor/DocsRecordFields.swift").read_text(encoding="utf-8")
        menus = (root / "App/Sources/Editor/DocsCollectionMenus.swift").read_text(encoding="utf-8")

        self.assertIn(".padding(.trailing, !readOnly && onSelectRecord != nil ? 44 : 0)", board)
        self.assertIn("differentiateWithoutColor ? 3 : 2", board)
        self.assertIn("DocsCollectionGallery.recordCountLabel(count)", board)
        self.assertIn("DocsRecordSelectionButton(selected: isSelected, title: titleText.isEmpty ? \"Untitled\" : titleText)", board)
        self.assertIn(".accessibilityValue(fields.accessibilitySummary(record: record))", board)
        gallery = (root / "App/Sources/Editor/DocsCollectionGallery.swift").read_text(encoding="utf-8")
        self.assertIn("1 more field", gallery)
        self.assertGreaterEqual(board.count(".frame(minWidth: 44, minHeight: 44)"), 2)
        self.assertIn(".accessibilityValue(choices.map { $0.element.name }.joined(separator: \", \"))", board)
        self.assertNotIn(".frame(width: 26, height: 26)", board)
        self.assertNotIn(".frame(minWidth: 36, minHeight: 44)", board)
        self.assertGreaterEqual(board.count(".frame(minWidth: 44, minHeight: 44)"), 2)

        self.assertNotIn(".frame(width: 36, height: 40)", fields)
        self.assertNotIn(".frame(width: 40, height: 40)", fields)
        self.assertNotIn(".frame(width: 26, height: 28)", fields)
        self.assertIn(".accessibilityAddTraits(choice.docsColor == i ? .isSelected : [])", fields)
        self.assertIn('.accessibilityHint("Edit option")', fields)
        self.assertGreaterEqual(fields.count("minHeight: 44"), 9)

        self.assertIn(".frame(width: 44, height: 44)", menus)
        self.assertNotIn(".frame(width: 24, height: 18)", menus)
        self.assertNotIn(".frame(width: 40, height: 40)", menus)
        self.assertNotIn(".frame(height: 36)", menus)
        self.assertGreaterEqual(menus.count(".frame(minWidth: 44, minHeight: 44)"), 5)

    def test_gemini_collections_xctest_methods_are_discoverable(self):
        ios_dir = Path(__file__).resolve().parent / "iOS"
        test_file = ios_dir / "GeminiCollectionsTests.swift"
        self.assertTrue(test_file.is_file())
        declared = sorted(set(re.findall(r"\bfunc\s+(test\w+)\s*\(", test_file.read_text(encoding="utf-8"))))
        self.assertGreaterEqual(len(declared), 2)
        inventory = test_inventory(ios_dir)
        for method in declared:
            self.assertIn(("GeminiCollectionsTests", method), inventory)
