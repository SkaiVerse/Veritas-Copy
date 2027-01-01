"""Build 357 D13 guards for the inline Docs Collection table.

Cases: CL-26, CL-99, CL-100, CL-102, CL-107, CL-110, CL-114.
Annotated fixes: 0853 (continuous low-contrast grid) and 0862 (direct checkbox).
These are source-shape guards plus hosted-test inventory checks; they do not
claim SwiftUI pixels, VoiceOver speech, tap timing or device save cancellation.
"""
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


class DeepSeekCollectionTableGuardTests(unittest.TestCase):
    def test_one_continuous_low_contrast_grid_replaces_gutter_tiles(self):
        table = read("App/Sources/Editor/DocsCollectionTable.swift")
        body = table.split("var body: some View {", 1)[1].split("private func apply(", 1)[0]
        # One shared card background for the whole table, including the gutter.
        self.assertEqual(body.count(".background(palette.cardBackground)"), 1)
        self.assertIn(".frame(minWidth: gutterWidth + 1 + totalDataWidth + trailingPlusWidth, alignment: .leading)\n                    .background(palette.cardBackground)", body)
        # The pinned gutter no longer paints its own tile over headers, rows or footer.
        self.assertNotIn("palette.cardBackground.frame(width: gutterWidth", table)
        self.assertNotIn("Circle().stroke", table)
        self.assertNotIn(".overlay(Circle()", table)
        # Shared translucent bands span the full width across gutter and data columns.
        self.assertIn("headerRow(fields, extra: extraPerCol)\n                        }\n                        .background(Color.secondary.opacity(0.06))", body)
        self.assertIn("groupHeader(entry.group, field: gf, visibleCount: entry.rows.count)\n                                            }\n                                            .background(Color.secondary.opacity(0.10))", body)
        self.assertIn("footerRow(fields, extra: extraPerCol)\n                            }\n                            .background(Color.secondary.opacity(0.04))", body)
        positioned = table.split("private func positionedRow(", 1)[1].split("private func positionActions(", 1)[0]
        self.assertNotIn(".background(", positioned)
        self.assertIn("if pinnedGutterOffset > 0 { palette.cardBackground }", table)
        self.assertEqual(table.count(".background { pinnedBacking }"), 5)
        # Geometry, selection, resize, drag/drop, pinned gutter and footer stay intact.
        self.assertIn("private var gutterWidth: CGFloat { 52 }", table)
        self.assertIn("private var trailingPlusWidth: CGFloat { 34 }", table)
        self.assertIn("highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)", table)
        self.assertIn(".accessibilityAdjustableAction", table)
        self.assertIn("if isSelected {\n                            Image(systemName: \"checkmark.circle.fill\")", positioned)
        self.assertIn("RoundedRectangle(cornerRadius: 4, style: .continuous)", table)
        self.assertIn("DocsNumberLift(enabled: enabled, identity: identity", positioned)
        self.assertIn("DocsRowLanding(enabled: enabled, identity: identity", positioned)
        self.assertIn("rowOrder.move(source, onto: row.id, in: group, projection: projection, query: searchQuery, save: saveLayout)", positioned)
        self.assertIn("if !readOnly { onAddRecord(nil) }", body)
        self.assertIn("footerRow(fields, extra: extraPerCol)", body)
        self.assertIn("headerRow(fields, extra: extraPerCol)", body)
        self.assertGreaterEqual(table.count(".offset(x: pinnedGutterOffset)"), 5)

    def test_checkbox_cells_toggle_directly_without_popover_or_record_open(self):
        table = read("App/Sources/Editor/DocsCollectionTable.swift")
        cell = table.split("private struct DocsTableCell", 1)[1].split("private struct DocsCellEditor", 1)[0]
        self.assertIn("if field.kind == .checkbox {\n            checkboxCell\n                .onChange(of: item.revision) { _, _ in clearStaleToggle() }\n                .onDisappear { toggleTask?.cancel() }\n        } else {", cell)
        self.assertLess(cell.index("if field.kind == .checkbox"), cell.index("DocsCellEditor("))
        branch = cell.split("if field.kind == .checkbox {", 1)[1].split("} else {", 1)[0]
        self.assertIn("checkboxCell", branch)
        self.assertNotIn("open()", branch)
        self.assertNotIn("page =", branch)
        self.assertNotIn("CollectionRecordPage", branch)
        self.assertNotIn("Save", branch)
        # Other fields keep the popover editor and title cells still open the record.
        self.assertIn("if opensPage { open() }", cell)
        self.assertEqual(cell.count("DocsCellEditor("), 1)
        self.assertIn("interactiveDismissDisabled(draft.dirty || saving)", table)
        # Direct toggle is read-only safe, gates rapid taps and offers a separate Clear.
        self.assertIn("Button { toggleCheckbox() } label: { label().contentShape(Rectangle()) }", cell)
        self.assertIn(".disabled(readOnly || checkboxBusy)", cell)
        self.assertIn("if !readOnly, !checkboxBusy, currentValue != nil {", cell)
        self.assertIn("Button(\"Clear Value\", systemImage: \"xmark\") { clearCheckbox() }", cell)
        self.assertIn("Button(\"Clear Value\") { clearCheckbox() }", cell)
        self.assertIn(".accessibilityActions", cell)
        self.assertIn(".onChange(of: item.revision) { _, _ in clearStaleToggle() }", cell)
        self.assertIn(".onDisappear { toggleTask?.cancel() }", cell)
        self.assertIn("guard !readOnly, !checkboxBusy, currentValue != nil else { return }", cell)
        self.assertIn("guard !readOnly, !checkboxBusy else { return }", cell)

    def test_checkbox_rendering_and_accessibility_follow_field_type(self):
        table = read("App/Sources/Editor/DocsCollectionTable.swift")
        content = table.split("private func cellContent(", 1)[1].split("private func footerRow(", 1)[0]
        self.assertIn("let checkboxChecked = DocsCollectionCheckboxActions.isChecked(value)", content)
        self.assertLess(content.index("if field.kind == .checkbox {"), content.index("switch value {"))
        checkbox_branch = content.split("if field.kind == .checkbox {", 1)[1].split("} else {", 1)[0]
        self.assertIn("Image(systemName: checkboxChecked ? \"checkmark.square.fill\" : \"square\")", checkbox_branch)
        self.assertIn("DocsCollectionCheckboxActions.accessibilityText(field, record.values[field.id])", table)
        self.assertIn("field.kind == .checkbox ? \"Toggle checkbox\" : \"Edit value\"", table)
        actions = table.split("enum DocsCollectionCheckboxActions {", 1)[1].split("private struct DocsTableCell", 1)[0]
        self.assertIn("if field.kind == .checkbox { return isChecked(value) ? \"Checked\" : \"Unchecked\" }", actions)
        self.assertIn("return field.display(value) ?? \"Empty\"", actions)

    def test_one_checked_change_record_write_with_captured_revision_and_cancel(self):
        table = read("App/Sources/Editor/DocsCollectionTable.swift")
        actions = table.split("enum DocsCollectionCheckboxActions {", 1)[1].split("private struct DocsTableCell", 1)[0]
        self.assertIn("guard let field = item.fields.first(where: { $0.id == fieldID }), field.kind == .checkbox,", actions)
        self.assertIn("return .changeRecord(next)", actions)
        self.assertIn("next.values[fieldID] = value", actions)
        self.assertIn("next.values.removeValue(forKey: fieldID)", actions)
        self.assertIn("value: .checkbox(!isChecked(row.values[fieldID]))", actions)
        self.assertIn("try Task.checkCancellation()\n        try await commit(edit, revision)", actions)
        self.assertEqual(actions.count("try await commit(edit, item.revision)"), 2)
        for forbidden in (".docsPage", ".addRecord", "pageText =", "item.records.append"):
            self.assertNotIn(forbidden, actions)
        gate = table.split("struct DocsCollectionCheckboxGate", 1)[1].split("enum DocsCollectionCheckboxActions", 1)[0]
        self.assertIn("private(set) var pendingRevision: UUID?", gate)
        self.assertIn("func isBusy(revision: UUID) -> Bool", gate)
        self.assertIn("guard pendingRevision != revision else { return false }", gate)
        self.assertIn("mutating func finish(revision: UUID)", gate)
        self.assertIn("mutating func reconcile(revision: UUID)", gate)
        cell = table.split("private struct DocsTableCell", 1)[1].split("private struct DocsCellEditor", 1)[0]
        commit = cell.split("private func commitCheckbox", 1)[1].split("private func clearStaleToggle", 1)[0]
        self.assertIn("guard checkboxGate.begin(revision: revision) else { return }", commit)
        self.assertIn("try await DocsCollectionCheckboxActions.perform(edit, revision: revision, commit: commit)", commit)
        # Success keeps the gate closed until the refreshed revision arrives; error/cancel release it.
        self.assertGreater(commit.index("checkboxGate.finish"), commit.index("catch is CancellationError"))
        self.assertEqual(commit.count("checkboxGate.finish"), 2)
        self.assertIn("checkboxGate.reconcile(revision: item.revision)", cell)
        # Read-only table cells stay disabled for the direct checkbox path too.
        data_row = table.split("private func dataRow(", 1)[1].split("@ViewBuilder", 1)[0]
        self.assertIn(".disabled(readOnly)", data_row)

    def test_both_table_callers_keep_expansion_and_hosted_coverage_is_registered(self):
        table = read("App/Sources/Editor/DocsCollectionTable.swift")
        card = read("App/Sources/Editor/DocsCollectionCard.swift")
        self.assertIn("let commitEdit: @MainActor (CollectionEdit, UUID) async throws -> Void", table)
        self.assertIn("let isExpanded: Bool", table)
        self.assertEqual(card.count("DocsCollectionTable("), 2)
        self.assertEqual(card.count("commitEdit: { edit, revision in try await commit(edit, revision: revision) }"), 2)
        self.assertIn("isExpanded: false", card)
        self.assertIn("isExpanded: true", card)

        hosted = read("Regression/iOS/DeepSeekCollectionTableTests.swift")
        for name in ("testAccessibilityTextUsesFieldTypeForUnsetAndSetCheckboxes",
                     "testUnsetCheckboxTogglesToCheckedWithOneCapturedRowFieldAndRevision",
                     "testClearIsASeparateActionAndPreservesOtherValues",
                     "testToggleEditRejectsNonCheckboxFieldsAndMissingRows",
                     "testCancelledSaveNeverInvokesCommit",
                     "testFailedCommitPropagatesForFailureMessageAndKeepsOneCall",
                     "testGateBlocksRapidTapsUntilRefreshOrFailure",
                     "testStoreCommitAdvancesRevisionAndRejectsStaleCheckboxWrite"):
            self.assertIn("func " + name, hosted)
        for token in ("XCTAssertNil(item.records.first { $0.id == first.id }?.values[done.id])",
                      "XCTAssertEqual(next.values[done.id], .checkbox(true))",
                      "XCTAssertNil(next.values[done.id])",
                      "catch is CancellationError",
                      "CollectionStoreError.staleRevision(let id)",
                      "withUnsafeCurrentTask { $0?.cancel() }",
                      "XCTAssertFalse(gate.begin(revision: first))",
                      "XCTAssertTrue(spy.edits.isEmpty)"):
            self.assertIn(token, hosted)
        self.assertNotIn("sleep", hosted)


if __name__ == "__main__":
    unittest.main()
