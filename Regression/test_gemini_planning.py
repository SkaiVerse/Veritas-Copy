from pathlib import Path
import re
import unittest
from simulator import test_inventory


class GeminiPlanningPortableTests(unittest.TestCase):
    def test_f02_task_list_pluralization_and_source_jump_context(self):
        root = Path(__file__).resolve().parent.parent
        task_list = (root / "App/Sources/Library/TextTaskList.swift").read_text(encoding="utf-8")

        self.assertIn("static func taskCountLabel(_ count: Int) -> String", task_list)
        self.assertIn("static func unreadableNoteWarning(_ count: Int) -> String", task_list)
        self.assertIn("Section(Self.taskCountLabel(matches.count))", task_list)
        self.assertIn("Self.unreadableNoteWarning(skipped)", task_list)
        self.assertIn("Self.taskCountLabel(group.rows.count)", task_list)
        self.assertIn("Show in Document", task_list)
        self.assertIn("Navigate to \\(row.title) in \\(row.origin) without opening Task Details", task_list)

        daily = (root / "App/Sources/Editor/DocsTasksAndDaily.swift").read_text(encoding="utf-8")
        for tiny in (".frame(width: 30, height: 30)", ".frame(height: 30)", ".frame(width: 28, height: 28)",
                     ".frame(width: 24, height: 24)", ".frame(width: 26, height: 26)"):
            self.assertNotIn(tiny, daily)
        self.assertGreaterEqual(daily.count(".frame(minWidth: 44, minHeight: 44)"), 6)
        self.assertIn('.accessibilityValue(showCompleted ? "Expanded" : "Collapsed")', daily)
        self.assertIn('.accessibilityValue(item.isCompleted ? "Completed" : "Open")', daily)
        self.assertIn(".lineLimit(typeSize.isAccessibilitySize ? nil : 2)", daily)

        # G12: competing toolbar/row actions, Private Inbox vs ordinary "Inbox", and QuickEntry page-load retry.
        self.assertIn("static func sourceDisambiguation(title: String, isInbox: Bool) -> String", task_list)
        self.assertIn("static func stacksRowActions(compact: Bool, accessible: Bool) -> Bool", task_list)
        self.assertIn('accessibilityHint(open.isEmpty ? "No open tasks selected" : "")', task_list)
        self.assertIn('accessibilityHint(done.isEmpty ? "No completed tasks selected" : "")', task_list)
        task_row = task_list.split("private func taskRow(", 1)[1]
        self.assertIn("Text(titles[row.id] ?? AttributedString(row.title))", task_row.split("if selecting {", 1)[1].split("} else {", 1)[0])
        sec = task_list.split("ToolbarItemGroup(placement: .secondaryAction)", 1)[1].split("ToolbarItemGroup(placement: .primaryAction)", 1)[0]
        self.assertIn('Button(DocsStrings.label("Refresh")', sec)

        quick = (root / "App/Sources/Editor/DocsQuickEntry.swift").read_text(encoding="utf-8")
        self.assertIn("pageLoadFailed", quick)
        self.assertIn('Button("Retry loading pages", systemImage: "arrow.clockwise")', quick)
        self.assertIn("PageLoadKey(owner: owner, nonce: pageLoadNonce)", quick)

    def test_f03_calendar_today_semantics_targets_and_pluralization(self):
        root = Path(__file__).resolve().parent.parent
        calendar = (root / "App/Sources/Editor/DocsCalendarView.swift").read_text(encoding="utf-8")

        self.assertIn("static func unreadableDocsLabel(_ count: Int) -> String", calendar)
        self.assertIn("static func noteCountLabel(_ count: Int) -> String", calendar)
        self.assertNotIn("Today (active)", calendar)
        self.assertIn('.accessibilityValue(selectedDay == today ? "Selected" : "")', calendar)
        self.assertIn(".accessibilityAddTraits(selectedDay == today ? .isSelected : [])", calendar)
        self.assertNotIn("import EventKit", calendar)
        self.assertIn("Self.unreadableDocsLabel(scan.failed)", calendar)
        self.assertIn("Self.noteCountLabel(notes.count)", calendar)

        # G13: blank Daily Note title fallbacks, Private Inbox vs ordinary "Inbox", active Today pill, completed disclosure VO/targets.
        self.assertIn("static func dailyDisplayTitle(_ title: String, day: TextNoteDay) -> String", calendar)
        self.assertIn("static func dailyMenuTitle(_ card: NoteCardSummary, day: TextNoteDay, folders: DocsFolders) -> String", calendar)
        self.assertIn("static func sourceSubtitle(origin: String, dailyDate: TextNoteDay?, isInbox: Bool) -> String", calendar)
        self.assertIn("static func savedTaskNotice(title: String, isInbox: Bool) -> String", calendar)
        self.assertIn("selectedDay == today ? Color.accentColor.opacity(0.14) : Color.clear", calendar)
        self.assertIn('.accessibilityValue(showCompletedOnDay ? "Expanded" : "Collapsed")', calendar)
        self.assertIn('.accessibilityValue(showAllCompleted ? "Expanded" : "Collapsed")', calendar)
        self.assertIn("Self.sourceSubtitle(origin: item.row.origin, dailyDate: item.row.dailyDate, isInbox: item.row.noteID == scan.inboxID)", calendar)
        self.assertIn("Self.savedTaskNotice(title: note.title, isInbox: isInbox)", calendar)
        self.assertIn("Self.dailyDisplayTitle(card.title, day: selectedDay)", calendar)

    def test_g01_quick_open_targets_pluralization_and_ax_wrapping(self):
        root = Path(__file__).resolve().parent.parent
        quick = (root / "App/Sources/Editor/DocsQuickOpen.swift").read_text(encoding="utf-8")

        self.assertIn("static func skippedDocsLabel(_ count: Int, verb: String = \"read\") -> String", quick)
        self.assertIn("static func matchingSourcesLabel(_ count: Int) -> String", quick)
        self.assertIn("Self.skippedDocsLabel(skipped)", quick)
        self.assertIn('DocsQuickOpen.skippedDocsLabel(result.skipped, verb: "check")', quick)
        self.assertIn("DocsQuickOpen.matchingSourcesLabel(hit.count)", quick)
        self.assertIn("lineLimit(typeSize.isAccessibilitySize ? nil : 1)", quick)
        self.assertIn("lineLimit(typeSize.isAccessibilitySize ? nil : 2)", quick)
        self.assertIn("DocsTagBranch(currentTag", quick)

        # G14: incomplete Quick Open empty state, middle truncation preserving UUID suffix, 44 pt Cancel,
        # and Navigation Rail duplicate disambiguation + active pane highlight + AX row stacking.
        self.assertIn("static func emptyResultsLabel(skipped: Int) -> String", quick)
        self.assertIn("Self.emptyResultsLabel(skipped: skipped)", quick)
        self.assertIn(".truncationMode(.middle)", quick)
        self.assertEqual(quick.count(".keyboardShortcut(.cancelAction)\n                    .frame(minHeight: 44)"), 2)

        rail = (root / "App/Sources/Editor/DocsNavigationRail.swift").read_text(encoding="utf-8")
        self.assertIn("static func duplicateTitleIDs(in entries: [(id: UUID, title: String)]) -> Set<UUID>", rail)
        self.assertIn("static func splitRowSubtitle(id: UUID, dailyDate: TextNoteDay?, duplicate: Bool) -> String?", rail)
        self.assertIn("palette.accentBlue.opacity(0.12)", rail)
        self.assertIn('.accessibilityValue(primary ? "Left pane" : (secondary ? "Right pane" : ""))', rail)
        self.assertIn(".accessibilityAddTraits(primary ? .isSelected : [])", rail)
        self.assertIn("lineLimit(typeSize.isAccessibilitySize ? nil : 2)", rail)
        self.assertNotIn("VStack { splitCommands }", rail)

    def test_gemini_planning_xctest_methods_are_discoverable(self):
        ios_dir = Path(__file__).resolve().parent / "iOS"
        test_file = ios_dir / "GeminiPlanningTests.swift"
        self.assertTrue(test_file.is_file())
        declared = sorted(set(re.findall(r"\bfunc\s+(test\w+)\s*\(", test_file.read_text(encoding="utf-8"))))
        self.assertGreaterEqual(len(declared), 2)
        inventory = test_inventory(ios_dir)
        for method in declared:
            self.assertIn(("GeminiPlanningTests", method), inventory)
