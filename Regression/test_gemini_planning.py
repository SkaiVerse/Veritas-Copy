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

    def test_gemini_planning_xctest_methods_are_discoverable(self):
        ios_dir = Path(__file__).resolve().parent / "iOS"
        test_file = ios_dir / "GeminiPlanningTests.swift"
        self.assertTrue(test_file.is_file())
        declared = sorted(set(re.findall(r"\bfunc\s+(test\w+)\s*\(", test_file.read_text(encoding="utf-8"))))
        self.assertGreaterEqual(len(declared), 2)
        inventory = test_inventory(ios_dir)
        for method in declared:
            self.assertIn(("GeminiPlanningTests", method), inventory)
