import unittest
from pathlib import Path


class DeepSeekNavigationStateGuardTests(unittest.TestCase):
    def test_navigation_reconcile_normalizes_history_and_cell_origin_paths(self):
        source = Path("App/Sources/Editor/DocsNavigationState.swift").read_text(encoding="utf-8")
        reconcile = source[source.index("mutating func reconcile"):source.index("private static func reconciledPath")]
        helper = source[source.index("private static func reconciledPath"):source.index("struct DocsNavigationCache")]
        self.assertIn("let pages = Set(index.blocks.filter { $0.kind == .page }.map(\\.id))", reconcile)
        self.assertIn("cells = cells.reduce(into: [UUID: DocsCellOrigin]())", reconcile)
        self.assertIn("guard pages.contains(item.key) else { return }", reconcile)
        self.assertIn("path: Self.reconciledPath(item.value.path, in: index)", reconcile)
        self.assertIn("history = history.compactMap { entry -> DocsInspectorReturn? in", reconcile)
        self.assertIn("guard let last = entry.destination.last, pages.contains(last) else { return nil }", reconcile)
        self.assertIn("destination: Self.reconciledPath(entry.destination, in: index)", reconcile)
        self.assertIn("route: entry.route, position: entry.position, find: entry.find", reconcile)
        self.assertIn("if entry.destination.isEmpty { return entry }", reconcile)
        self.assertNotIn("history.removeAll", reconcile)
        self.assertNotIn("history = []", reconcile)
        self.assertIn("find.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty", reconcile)
        self.assertIn("reconciled.path = path", helper)
        self.assertIn("_ = reconciled.reconcile(index)", helper)
        self.assertIn("return reconciled.path", helper)
        self.assertNotIn("Quick", source)
        self.assertNotIn("DocsSearchQuery", source)

        hosted = Path("Regression/iOS/DeepSeekNavigationStateTests.swift").read_text(encoding="utf-8")
        for name in ("testHistoryDestinationReconcilesWithReparentedPage",
                     "testValidSiblingReorderKeepsHistoryAndDropsOnlyDeadDestination",
                     "testCellOriginPathFollowsContainingPageReparentAndDeletion",
                     "testFoldedParentDeletionClearsOnlyDeadFoldMemory",
                     "testDuplicateTitlesAndSeparatePaneStatesStayIndependent",
                     "testFindStateRemainsPreservedAndQuickOpenIsNotPartOfNavigationState"):
            self.assertIn("func " + name, hosted)
        for token in ("state.history.map(\\.destination)",
                      "XCTAssertEqual(state.route.path, [b.id, child.id])",
                      "XCTAssertEqual(state.history.map(\\.destination), [[b.id, child.id]])",
                      "XCTAssertEqual(state.cells[cellPage.id]?.path, [c.id, a.id])",
                      "XCTAssertNil(state.cells[cellPage.id])",
                      "child.movedToDocumentRoot()",
                      "DocsNavigationCache()",
                      "var cache = DocsNavigationCache()",
                      "XCTAssertEqual(savedA.history.first?.position.note, noteA)",
                      "XCTAssertEqual(state.find.match, 5)",
                      "XCTAssertEqual(state.find.match, 0)"):
            self.assertIn(token, hosted)
        self.assertNotIn("sleep", hosted)

        existing = Path("Regression/iOS/DocsNavigationStateTests.swift").read_text(encoding="utf-8")
        self.assertIn("func testMovedChildKeepsIdentityAndOnlyItsAncestorsUnfold()", existing)
        self.assertIn("func testTransientInspectorMemoryFollowsTheRootAndStaysInOneWindow()", existing)
        r71 = Path("Regression/iOS/DocsNavigationR71Tests.swift").read_text(encoding="utf-8")
        self.assertIn("func testR71ReconcileResetsStaleFindMatchWhenQueryIsBlank()", r71)


if __name__ == "__main__":
    unittest.main()
