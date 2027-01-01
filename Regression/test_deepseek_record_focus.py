"""Build 357 D14 guards for record presenting-page focus ownership.

Cases: E03 CL-99, CL-100, CL-101, CL-109, CL-111, CL-112.
Annotated fixes: 0858-0861 (Add Field finger tap focus/caret, Pencil/Scribble,
unified record chrome). These are source-shape guards plus hosted-test inventory
checks; they do not claim finger tap timing, Scribble, popover presentation or
iPad keyboard behaviour. The unified bar is a private target-bound proposal
because TextDocumentEditorView.swift is outside this lane's owned files.
"""
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


class DeepSeekRecordFocusGuardTests(unittest.TestCase):
    def test_title_focus_is_released_only_when_title_owns_it_and_restored_once(self):
        page = read("App/Sources/Editor/DocsRecordPage.swift")
        owner = page.split("struct DocsRecordFocusOwner {", 1)[1].split(
            "/// One draft per presented record.", 1)[0]
        self.assertIn("enum Presenter: Equatable", owner)
        self.assertIn("case addField", owner)
        self.assertIn("case editTitle", owner)
        self.assertIn("private var suspension: Suspension?", owner)
        self.assertIn("init() {}", owner)
        begin = owner.split("mutating func begin(", 1)[1].split(
            "mutating func end(", 1)[0]
        # Only a focused title on an existing suspension-free popover is released.
        self.assertIn("guard suspension == nil, titleFocused, let titleFieldID else { return false }", begin)
        self.assertIn("suspension = Suspension(presenter: presenter, recordID: recordID, titleFieldID: titleFieldID)", begin)
        self.assertIn("return true", begin)
        end = owner.split("mutating func end(", 1)[1].split(
            "mutating func reset()", 1)[0]
        # Dismissal clears only the matching presenter and restores only the
        # same live record and title.
        self.assertIn("guard let current = suspension, current.presenter == presenter else { return false }", end)
        self.assertIn("suspension = nil", end)
        self.assertLess(end.index("guard current.recordID == recordID else { return false }"),
                        end.index("suspension = nil"))
        self.assertIn("return canRestore && current.titleFieldID == titleFieldID", end)
        guard = owner.split("static func canRestore(", 1)[1]
        for token in ("!working", "!exiting", "!deleting", "sessionID == recordID", "failedOpen != recordID"):
            self.assertIn(token, guard)
        # The shared title auto-focus remains a single `focus = .title` in onAppear;
        # restoration uses the enum-qualified assignment to stay once-per-record.
        title = page.split("@ViewBuilder private var title: some View {", 1)[1].split(
            "static func coverCommand", 1)[0]
        self.assertEqual(page.count("focus = .title"), 1)
        self.assertIn("focusedNewRecord = draft.record.id\n                    focus = .title", title)
        self.assertIn("focus = Focus.title", page)

    def test_presenting_page_wiring_releases_before_presenting_and_ends_on_dismissal(self):
        page = read("App/Sources/Editor/DocsRecordPage.swift")
        present = page.split("private func presentFieldPopover(", 1)[1].split(
            "private func endFieldPopover(", 1)[0]
        self.assertIn("titleFocused: focus == .title", present)
        self.assertLess(present.index("if fieldFocus.begin("), present.index("focus = nil"))
        self.assertLess(present.index("focus = nil"), present.index("switch presenter"))
        self.assertIn("case .addField: adding = true", present)
        self.assertIn("case .editTitle: editingTitle = true", present)
        end = page.split("private func endFieldPopover(", 1)[1].split("var body: some View {", 1)[0]
        self.assertIn("presenter: presenter, recordID: draft.record.id", end)
        self.assertIn("titleFieldID: draft.title?.id, canRestore: canRestoreTitleFocus", end)
        self.assertIn("if restore { focus = Focus.title }", end)
        can_restore = page.split("private var canRestoreTitleFocus: Bool {", 1)[1].split(
            "private func presentFieldPopover(", 1)[0]
        for token in ("working: working", "exiting: exiting != nil", "deleting: deleting",
                      "sessionID: session?.initial.id", "recordID: draft.record.id",
                      "failedOpen: failedOpen"):
            self.assertIn(token, can_restore)

        # Both Add Field and Edit Title entry points route through the owner helper.
        self.assertIn('Button("Add Field", systemImage: "plus") { presentFieldPopover(.addField) }', page)
        self.assertNotIn('Button("Add Field", systemImage: "plus") { adding = true }', page)
        self.assertEqual(page.count("presentFieldPopover(.editTitle)"), 2)
        self.assertEqual(page.count("editingTitle = true"), 1)
        self.assertIn("case .editTitle: editingTitle = true", present)
        self.assertEqual(page.count("adding = true"), 1)
        # Every presentation has a matching dismissal handler.
        self.assertIn(".onChange(of: adding) { _, presented in\n                    if !presented { endFieldPopover(.addField) }", page)
        self.assertIn(".onChange(of: editingTitle) { _, presented in\n                    if !presented { endFieldPopover(.editTitle) }", page)
        # Leaving or saving drops suspension before changing screen state.
        leave = page.split("private func leave(_ action: Exit) {", 1)[1].split(
            "private func exit(_ address", 1)[0]
        self.assertLess(leave.index("fieldFocus.reset()"), leave.index("adding = false"))
        self.assertLess(leave.index("adding = false"), leave.index("editingTitle = false"))
        self.assertLess(leave.index("fieldFocus.reset()"), leave.index("draft.move(to: index)"))
        finish = page.split("private func finish(delete: Bool = false", 1)[1]
        self.assertLess(finish.index("fieldFocus.reset()"), finish.index("working = true"))
        self.assertNotIn("focus = .title", finish)

    def test_no_blanket_disable_or_input_interception(self):
        page = read("App/Sources/Editor/DocsRecordPage.swift")
        self.assertNotIn(".allowsHitTesting(false)", page)
        self.assertNotIn(".disabled(true)", page)
        self.assertNotIn("simultaneousGesture", page)
        self.assertNotIn("onTapGesture", page)
        self.assertNotIn("Task.sleep", page)
        self.assertNotIn("DispatchQueue.main.asyncAfter", page)
        # Read-only / working guards and interactive dismissal protection stay intact.
        self.assertIn(".disabled(working)", page)
        self.assertIn(".interactiveDismissDisabled()", page)
        self.assertIn("if draft.dirty || session?.hasCapture == true || session?.dirty == true { exiting = action }", page)
        # Child editor and Gemini-owned form are not altered to force focus.
        fields = read("App/Sources/Editor/DocsRecordFields.swift")
        self.assertIn('TextField("Field Name", text: $field.name).textFieldStyle(.roundedBorder).focused($focusedField, equals: .name)',
                      "".join(line.strip() for line in fields.splitlines()))
        self.assertIn(".interactiveDismissDisabled(busy || field != original)", fields)
        editor = read("App/Sources/Editor/TextDocumentEditorView.swift")
        self.assertIn("recordHeader(AnyView(Group {", editor)
        self.assertIn("else if recordHeader == nil || openedPage != nil", editor)
        self.assertIn("pageHeader: { tools in AnyView(header(tools)) }", page)
        self.assertIn("LazyTypeErasedNode { recordTools }", editor)
        self.assertIn("docsContextBar", editor)

    def test_hosted_focus_owner_tests_cover_lifecycle_without_device_claims(self):
        hosted = read("Regression/iOS/DeepSeekRecordFocusTests.swift")
        for name in ("testAddFieldReleasesOnlyFocusedTitleAndRestoresSameRecord",
                     "testEditTitleRestoresAfterCancelOrSaveAndRejectsChangedTitle",
                     "testRestoreGuardRejectsFailedInactiveOrStaleRecord",
                     "testDirtyDraftPageSwitchAndStaleSessionNeverRestoreWrongRecord",
                     "testNestedRecordScopesKeepIndependentFocusOwners"):
            self.assertIn("func " + name, hosted)
        for token in ("XCTAssertFalse(owner.begin(presenter: .addField, recordID: record,\n                                   titleFieldID: title, titleFocused: false))",
                      "XCTAssertTrue(owner.begin(presenter: .addField, recordID: record,\n                                  titleFieldID: title, titleFocused: true))",
                      "XCTAssertTrue(owner.end(presenter: .addField, recordID: record,\n                                titleFieldID: title, canRestore: true))",
                      "XCTAssertTrue(draft.dirty)",
                      "XCTAssertEqual(draft.position, 1)",
                      "sessionID: recordID, recordID: recordID, failedOpen: recordID"):
            self.assertIn(token, hosted)
        self.assertNotIn("sleep", hosted)
        self.assertIn("remain physical-device checks", hosted)


if __name__ == "__main__":
    unittest.main()
