import unittest
from pathlib import Path


class DeepSeekRecordCompletionGuardTests(unittest.TestCase):
    def test_record_copy_and_collection_duplicate_drop_only_the_completion_event(self):
        model = Path("Packages/VeritasKit/Sources/DocumentModel/CollectionModel.swift").read_text(encoding="utf-8")
        duplicate = model[model.index("public func duplicate(owner:"):model.index("public struct CollectionRecord")]
        self.assertIn("new.task = old.task", duplicate)
        self.assertNotIn("new.taskCompletion", duplicate)
        self.assertIn("card.blockID = remap(source.blockID)", duplicate)
        collection = model[model.index("public func duplicate(named name:"):]
        self.assertIn("new.docsBody = record.docsBody?.duplicate(owner: new.id)", collection)

        tasks = Path("App/Sources/Editor/DocsTasksAndDaily.swift").read_text(encoding="utf-8")
        movable = tasks[tasks.index("static func appendingMovedItem("):]
        self.assertIn("moving?.movedToDocumentRoot()", movable)
        self.assertIn("existingBlocks.contains(where: { $0.taskCompletion?.id == event.id })", movable)
        planner = Path("App/Sources/Editor/DocsPlanning.swift").read_text(encoding="utf-8")
        transfer = planner[planner.index("mutating func stage(_ note: VeritasDocument)"):]
        self.assertIn("moving: block", transfer)
        self.assertIn("moved.completion == row.completion", transfer)

        hosted = Path("Packages/VeritasKit/Tests/VeritasKitTests/DeepSeekRecordCompletionTests.swift").read_text(encoding="utf-8")
        for name in ("testRecordBodyCopyKeepsChecklistDetailsWithoutInheritingCompletion",
                     "testDuplicateWholeCollectionKeepsChecklistStateWithoutCopyingEvent",
                     "testNonCopyControlRetainsOriginalCompletionAcrossEncodeDecode"):
            self.assertIn("func " + name, hosted)
        for token in ("fixture.body.duplicate(owner: owner)",
                      "try original.duplicate(named: \"Task Board Copy\")",
                      "XCTAssertNil(copiedChecked.taskCompletion)",
                      "XCTAssertNil(decodedCopy.records[0].docsBody?.document.textBlocks?[1].taskCompletion)",
                      "XCTAssertEqual(decodedOriginal.records[0].docsBody?.document.textBlocks?[1].taskCompletion,",
                      "XCTAssertEqual(copiedRows.map(\\.details), [fixture.checkedTask, fixture.uncheckedTask])",
                      "TextTaskCompletion(at: eventDate)"):
            self.assertIn(token, hosted)


if __name__ == "__main__":
    unittest.main()
