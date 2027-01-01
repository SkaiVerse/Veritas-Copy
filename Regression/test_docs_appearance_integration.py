from pathlib import Path
import unittest


class DocsAppearanceIntegration(unittest.TestCase):
    def test_planning_uses_detail_and_guards_callbacks(self):
        src = Path("App/Sources/Library/LibraryRootView.swift").read_text(encoding="utf8")
        for state in ("showDailyNotes", "showCalendar", "showTasks"):
            self.assertNotIn(".sheet(isPresented: $" + state + ")", src)
        for token in ("planningDetail(planning)", "guard planning == .daily, activeDocument == nil",
                      "editOwners: editCalendarSources, inboxID: taskInboxID, embedded: true",
                      "embedded: true, edit: editTaskSources", "case .daily:", "DocsDailyNotesDestination("):
            self.assertIn(token, src)

    def test_docs_only_cache_and_bounded_root_preview(self):
        library = Path("App/Sources/Library")
        root = (library / "LibraryRootView.swift").read_text(encoding="utf8")
        self.assertIn('card.isTextDocument ? "_docs2" : ""', root)
        self.assertIn("DocsLibraryPreview.draw(doc", root)
        src = (library / "DocsLibraryPreview.swift").read_text(encoding="utf8")
        for token in ("prefix(512)", "blocks[index].depth == 0", "style.showTitle",
                      "style.coverFilename", "style.backdropKind", "DocsExportFiles.localAsset",
                      "maxPixelEdge: 560", "NSMaxRange(row.offsets)"):
            self.assertIn(token, src)
        self.assertNotIn("loadDocument", src)

    def test_style_and_board_share_render_geometry(self):
        editor = Path("App/Sources/Editor")
        host = (editor / "TextDocumentEditorView.swift").read_text(encoding="utf8")
        for token in ("y + previewHeight(content) / 2", "height: previewHeight(content), gap: gap",
                      "DocsCollectionOffset(pull: collectionPull", "selectionInk: UIColor(paperForegroundColor)",
                      "DocsPageLayout.inheritsInk(col, previous: oldInk)", "palette: collectionPalette",
                      "case .whiteboard? = blockIndex.blocks[row].content"):
            self.assertIn(token, host)
        for file in ("DocsPageStyle.swift", "DocsPageStyleDock.swift"):
            self.assertIn("DocsPageLayout.gradientPoints(", (editor / file).read_text(encoding="utf8"))
        self.assertIn(r'text + "\n", attributes: textView.typingAttributes', host)
        gallery = (editor / "DocsCollectionGallery.swift").read_text(encoding="utf8")
        self.assertIn("aspectRatio(16.0 / 9.0, contentMode: .fit)", gallery)
        self.assertIn("previewArea(record, coverHeight: box.size.height)", gallery)
        self.assertIn("inlineDark: key.inlineDark", (editor / "DocsPrivateBoardStore.swift").read_text(encoding="utf8"))
