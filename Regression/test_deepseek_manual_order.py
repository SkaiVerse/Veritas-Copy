"""Build 357 D15 guards for shared manual row order and sort/filter protection.

Cases: E01 E02 E04 CL-02 CL-41 CL-43 CL-67 CL-104 CL-105 CL-114 CL-117.
Annotated fixes: 0833, 0835, 0836, 0837. These are source-shape and inventory
guards; they do not claim SwiftUI drag pixels, touch timing, VoiceOver or iPad
execution. Unowned Gallery/Board/Card wiring is a private target-bound proposal.
"""
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


class DeepSeekManualOrderGuardTests(unittest.TestCase):
    def test_shared_row_order_uses_existing_view_layout_and_one_checked_edit(self):
        config = read("Packages/VeritasKit/Sources/DocumentModel/CollectionViewConfiguration.swift")
        self.assertIn("case invalidFilter, invalidRange, invalidFields, lastView, duplicateName, choiceInUse, manualOrderLocked", config)
        self.assertIn("Manual row order is shared across this Collection", config)
        self.assertIn("Remove sorting and filters from every view to move rows.", config)
        self.assertIn("struct RowScope: Hashable, Codable, Sendable", config)
        self.assertIn("struct RowPositionChange: Equatable", config)
        self.assertIn("private var manualPositions: [RowScope: [UUID]]?", config)
        self.assertIn("func rowPositionChanges(from previous: Self) -> [RowPositionChange]", config)
        self.assertIn("func sharesRowScope(_ scope: RowScope) -> Bool", config)
        self.assertIn("mutating func applySharedRowOrder(_ order: [UUID]?, scope: RowScope) -> Bool", config)
        self.assertIn("mutating func adoptSharedRowOrders(from source: Self)", config)
        self.assertIn("grouping?.fieldID == scope.field", config)
        self.assertIn("var manualRowOrderLocked: Bool", config)
        self.assertIn("views.contains { !$0.configuration.sorts.isEmpty || !$0.configuration.filters.isEmpty }", config)
        self.assertIn("func manualRowOrderLocked(replacing view: CollectionSavedView, at index: Int) -> Bool", config)
        # No new stored schema field was added.
        model = read("Packages/VeritasKit/Sources/DocumentModel/CollectionModel.swift")
        self.assertIn("public static let currentSchemaVersion = 7", model)
        self.assertNotIn("manualRowOrderLocked", model)

        editing = read("Packages/VeritasKit/Sources/DocumentModel/CollectionEditing.swift")
        change = editing.split("case .changeView(var view):", 1)[1].split("case .deleteView(let id):", 1)[0]
        self.assertIn("view.configuration.adoptSharedRowOrders(from: shared.configuration)", editing)
        self.assertIn("let positionChanges = view.configuration.rowPositionChanges(from: item.views[index].configuration)", change)
        self.assertLess(change.index("if !positionChanges.isEmpty"), change.index("throw CollectionViewError.manualOrderLocked"))
        self.assertIn("item.manualRowOrderLocked(replacing: view, at: index)", change)
        self.assertIn("item.views[index] = view", change)
        self.assertLess(change.index("item.views[index] = view"), change.index("applySharedRowOrder"))
        self.assertIn("for i in item.views.indices where i != index &&", change)
        self.assertIn("item.views[i].configuration.sharesRowScope(change.scope)", change)
        self.assertIn("item.views[i].configuration.applySharedRowOrder(change.order, scope: change.scope)", change)
        # One save per drop remains in Table's existing .changeView path.
        table = read("App/Sources/Editor/DocsCollectionTable.swift")
        save = table.split("private func saveLayout(_ next: CollectionSavedView) {", 1)[1].split(
            "private func displayWidth", 1)[0]
        self.assertEqual(save.count("commitEdit(.changeView(next), revision)"), 1)
        self.assertIn("next.id == projection.view.id, next != projection.view", save)

    def test_table_and_row_order_enforce_collection_wide_sort_filter_lock(self):
        table = read("App/Sources/Editor/DocsCollectionTable.swift")
        self.assertIn("Remove sorting to move rows", table)
        self.assertIn("Remove filters from every view in this Collection to move rows.", table)
        self.assertIn("Remove sorting and filters from every view in this Collection to move rows.", table)
        self.assertIn("projection.view.configuration.sorts.isEmpty && !projection.item.manualRowOrderLocked", table)
        self.assertIn("let enabled = !readOnly && projection.view.configuration.sorts.isEmpty && rows.count > 1 && !projection.item.manualRowOrderLocked", table)
        self.assertIn("if projection.view.configuration.sorts.isEmpty && !projection.item.manualRowOrderLocked {", table)
        self.assertEqual(table.count("positionActions(row, group:"), 2)
        self.assertNotIn(".moveCard", table.split("struct DocsCollectionTable", 1)[1].split("private struct DocsTableCell", 1)[0])

        store = read("App/Sources/Editor/DocsCollectionInlineStore.swift")
        self.assertIn("Scope(projection, group: group.id)", store)
        move = store.split("mutating func move(_ id: UUID, onto target: UUID", 1)[1].split(
            "mutating func reset(", 1)[0]
        self.assertIn("guard projection.view.configuration.sorts.isEmpty, id != target,", move)
        self.assertIn("!projection.item.manualRowOrderLocked else { return false }", move)
        self.assertNotIn(".moveCard", move)
        self.assertNotIn("moveCard", move)
        reset = store.split("mutating func reset(", 1)[1].split("if let save", 1)[0]
        self.assertIn("guard !projection.item.manualRowOrderLocked else { return }", reset)
        # Saved order still applies under a filter for hidden-slot display.
        rows = store.split("func rows(in group: CollectionViewResult.Group", 1)[1].split(
            "@discardableResult", 1)[0]
        self.assertIn("projection.view.configuration.sorts.isEmpty, let order = orders[scope]", rows)
        self.assertNotIn("filters", rows)

    def test_no_blanket_status_or_other_view_settings_mutation(self):
        config = read("Packages/VeritasKit/Sources/DocumentModel/CollectionViewConfiguration.swift")
        apply = config.split("mutating func applySharedRowOrder", 1)[1].split(
            "mutating func removePositionedRecord", 1)[0]
        for forbidden in ("sorts =", "filters =", "docsFieldWidths =", "presentation =",
                          "docsHiddenLanes =", "docsManualLaneOrder =", "grouping ="):
            self.assertNotIn(forbidden, apply)
        editing = read("Packages/VeritasKit/Sources/DocumentModel/CollectionEditing.swift")
        change = editing.split("case .changeView(var view):", 1)[1].split("case .deleteView(let id):", 1)[0]
        for forbidden in ("item.records", "values[", "moveCard"):
            self.assertNotIn(forbidden, change)
        self.assertIn("item.views[i].configuration.applySharedRowOrder(change.order, scope: change.scope)", change)

    def test_package_and_hosted_test_inventory_covers_reproduction_matrix(self):
        package = read("Packages/VeritasKit/Tests/VeritasKitTests/DeepSeekManualOrderTests.swift")
        for name in ("testSharedOrderMovesSevenRowsAcrossConnectedViewsAndResetsWithoutTouchingRecords",
                     "testFilterInSecondViewLocksReorderAndPreservesHiddenSlotsUntilCleared",
                     "testSortedOrFilteredCommitRejectsDropAndKeepsSavedOrder",
                     "testStaleRevisionCancelledMoveAndSingleCheckedWrite",
                     "testGroupedMoveSharesOnlyThatGroupingScopeAndPreservesOtherOverrides",
                     "testBoardLaneOrderSharesWithoutChangingStatusOrFlatteningLaneOverrides",
                     "testIndependentCollectionUndoRedoCopyReopenAndRestoreKeepSharedOrder"):
            self.assertIn("func " + name, package)
        for token in ("CollectionViewError.manualOrderLocked",
                      "CollectionStoreError.staleRevision",
                      "writeAtomically:",
                      "duplicate(named:",
                      "legacyBackupFiles",
                      "positionRows(nil",
                      "schemaVersion, 7",
                      "initialSchema",
                      "CollectionSavedView(name: \"Added\")",
                      "manualRowOrderLocked",
                      "XCTAssertEqual(counter.count, before + 1)",
                      "XCTAssertEqual(counter.count, staleBefore)"):
            self.assertIn(token, package)
        self.assertNotIn("sleep", package)

        hosted = read("Regression/iOS/DeepSeekManualOrderTests.swift")
        for name in ("testSevenRowMoveSavesOneSharedLayoutEditWithoutChangingLocalState",
                     "testConnectedSortOrFilterRejectsMoveAndResetWithoutSaving",
                     "testCancelledHiddenOrSameTargetLiftNeverSaves"):
            self.assertIn("func " + name, hosted)
        for token in ("DocsCollectionInlineProjection.make",
                      "save: { saved.append($0) }",
                      "XCTAssertTrue(saved.isEmpty)",
                      "XCTAssertEqual(saved.count, 1)",
                      "CollectionViewError.manualOrderLocked.localizedDescription",
                      "XCTAssertEqual(order, DocsRowOrder())"):
            self.assertIn(token, hosted)
        self.assertNotIn("sleep", hosted)


if __name__ == "__main__":
    unittest.main()
