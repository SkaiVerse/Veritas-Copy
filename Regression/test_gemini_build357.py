from pathlib import Path
import re
import unittest
from simulator import test_inventory


class GeminiBuild357PortableTests(unittest.TestCase):
    def setUp(self):
        self.root = Path(__file__).resolve().parent.parent

    def test_g27_calendar_embedded_today_window_pull_reveal_and_compact_cards(self):
        cal = (self.root / "App/Sources/Editor/DocsCalendarView.swift").read_text(encoding="utf-8")
        self.assertIn("struct DocsCalendarWindow: Equatable", cal)
        self.assertIn("var embedded: Bool = false", cal)
        self.assertIn('Label("Show Previous Days", systemImage: "clock.arrow.circlepath")', cal)
        self.assertIn("proxy.scrollTo(anchor, anchor: .top)", cal)
        self.assertIn("dayWindow.ensureVisible(day, zone: weekCalendar.timeZone)", cal)
        self.assertIn("dayWindow.refreshToday(TextNoteDay(Date()), zone: weekCalendar.timeZone)", cal)
        self.assertIn("if !embedded {\n                    ToolbarItem(placement: .cancellationAction)", cal)
        self.assertIn("if !embedded || showDateControls { dateControls }", cal)
        self.assertIn("let compactEmpty = !active && !hasPreview && !vertical", cal)
        # Keep zero duplicate IDs and no EventKit.
        self.assertNotIn("import EventKit", cal)

    def test_g28_task_list_embedded_mode_refresh_empty_actions_and_quick_entry_check(self):
        tasks = (self.root / "App/Sources/Library/TextTaskList.swift").read_text(encoding="utf-8")
        self.assertIn("struct DocsTaskListPresentation", tasks)
        self.assertIn("var embedded: Bool = false", tasks)
        self.assertIn("if DocsTaskListPresentation.showsDismissButton(embedded: embedded)", tasks)
        self.assertIn(".navigationBarTitleDisplayMode(embedded ? .large : .inline)", tasks)
        self.assertIn(".listStyle(.insetGrouped)", tasks)
        self.assertIn(".refreshable {", tasks)
        self.assertIn('Button("Clear Search") { query = "" }', tasks)
        self.assertIn(".disabled(!canCompose)\n                    .accessibilityLabel(\"Add task to \\(group.title)\")", tasks)
        quick = (self.root / "App/Sources/Editor/DocsQuickEntry.swift").read_text(encoding="utf-8")
        self.assertIn("pageLoadFailed", quick)
        self.assertIn("isSelectedPageMissing", quick)

    def test_g29_daily_notes_destination_embedded_preview_duplicates_and_no_implicit_create(self):
        daily = (self.root / "App/Sources/Editor/DocsTasksAndDaily.swift").read_text(encoding="utf-8")
        self.assertIn("struct DocsDailyNotesPresentation", daily)
        self.assertIn("struct DocsDailyNotesDestination: View", daily)
        self.assertIn("var embedded: Bool = false", daily)
        self.assertIn("if DocsDailyNotesPresentation.showsDismissButton(embedded: embedded)", daily)
        self.assertIn("DocsDailyExportSheet(store: store, cards: summaries", daily)
        self.assertIn('@SceneStorage("docs.daily.return")', daily)
        self.assertIn("DocsTaskScan.read(cards, store: store, previous: scan)", daily)
        self.assertIn("Multiple notes for this day. Choose one.", daily)
        dest = daily[daily.index("struct DocsDailyNotesDestination"):]
        self.assertNotIn("store.saveDocument", dest)

    def test_g30_gallery_appearance_drag_insertion_guide_and_connected_locks(self):
        gallery = (self.root / "App/Sources/Editor/DocsCollectionGallery.swift").read_text(encoding="utf-8")
        card = (self.root / "App/Sources/Editor/DocsCollectionCard.swift").read_text(encoding="utf-8")
        board = (self.root / "App/Sources/Editor/DocsCollectionBoard.swift").read_text(encoding="utf-8")

        self.assertIn("struct DocsGalleryReorder", gallery)
        self.assertIn("private struct DocsGalleryDrag: Codable, Transferable", gallery)
        self.assertIn("private struct DocsGalleryPlaceholderCover: View", gallery)
        self.assertIn("com.veritas.notes.collection-gallery-card", gallery)
        self.assertIn("if !readOnly, selectedRecord != nil, let onSelectRecord", gallery)
        self.assertIn("Capsule()\n                    .fill(Color.accentColor)\n                    .frame(width: 2.5)", gallery)
        self.assertIn(".padding(.bottom, 16)", gallery)
        self.assertEqual(card.count("rowOrder: $uiState.rowOrder,\n                saveLayout: { replay(.changeView($0), item: projection.item) }"), 2)
        for kind in ("Table", "Gallery"):
            calls = card.split("DocsCollection" + kind + "(")[1:]
            self.assertEqual(len(calls), 2)
            for call in calls:
                arguments = call.split("\n            )", 1)[0]
                self.assertEqual(arguments.count("rowOrder: $uiState.rowOrder,"), 1)
                self.assertEqual(arguments.count("saveLayout:"), int(kind == "Gallery"))
        self.assertIn("payload.groupIndex == groupIndex", gallery)
        self.assertIn("DocsGalleryReorder.lockReason(view: projection.view, connectedViews: projection.item.views)", board)

    def test_library_sections_keep_search_and_planning_on_the_same_root(self):
        library = (self.root / "App/Sources/Library/LibraryRootView.swift").read_text(encoding="utf-8")
        sections = ["libraryColumns", "librarySheets", "libraryAlerts", "libraryOverlays", "body"]
        for previous, current in zip(sections, sections[1:]):
            self.assertIn("var " + current + ": some View {\n        " + previous, library)
        self.assertIn(".task(id: globalSearchTaskID)", library)
        key = library.split("private var globalSearchTaskID: String", 1)[1].split("private func", 1)[0]
        self.assertIn("selectedSearchCategories", key)
        self.assertIn("globalSearchQuery", key)

    def test_collection_lift_and_landing_modifiers_have_scoped_inputs(self):
        editor = self.root / "App/Sources/Editor"
        gallery = (editor / "DocsCollectionGallery.swift").read_text(encoding="utf-8")
        preview = gallery.split("private func liftPreview(", 1)[1].split("private func galleryPositionActions", 1)[0]
        self.assertEqual(preview.count(".clipped()"), 1)
        self.assertIn("if draggingSource == drag", preview)
        self.assertIn("liftPreview(record, title: titleText, drag: drag)", gallery)
        table = (editor / "DocsCollectionTable.swift").read_text(encoding="utf-8")
        landing = table.split("private struct DocsRowLanding: ViewModifier", 1)[1].split("private struct", 1)[0]
        self.assertIn("indicatorColor: palette.accentBlue", table)
        self.assertIn("let indicatorColor: Color", landing)
        self.assertIn("Capsule().fill(indicatorColor)", landing)

    def test_g31_field_editor_single_scroll_tree_and_focus_state(self):
        fields = (self.root / "App/Sources/Editor/DocsRecordFields.swift").read_text(encoding="utf-8")
        editor = fields[fields.index("struct DocsFieldEditor: View"):fields.index("private struct DocsChoiceEditor: View")]
        self.assertNotIn("ViewThatFits(in: .vertical)", editor)
        self.assertIn(".scrollBounceBehavior(.basedOnSize)", editor)
        self.assertIn("@FocusState private var focusedField: FocusField?", editor)
        self.assertIn(".focused($focusedField, equals: .name)", editor)
        self.assertIn("if Self.requestsInitialNameFocus(isNew: isNew) { focusedField = .name }", editor)
        self.assertIn(".onDisappear {\n            focusedField = nil", editor)
        self.assertNotIn("DispatchQueue.main.asyncAfter", editor)
        self.assertNotIn("onTapGesture", editor)

    def test_gemini_build357_xctest_methods_are_discoverable(self):
        ios_dir = Path(__file__).resolve().parent / "iOS"
        test_file = ios_dir / "GeminiBuild357Tests.swift"
        self.assertTrue(test_file.is_file())
        declared = sorted(set(re.findall(r"\bfunc\s+(test\w+)\s*\(", test_file.read_text(encoding="utf-8"))))
        self.assertGreaterEqual(len(declared), 2)
        inventory = test_inventory(ios_dir)
        for method in declared:
            self.assertIn(("GeminiBuild357Tests", method), inventory)
