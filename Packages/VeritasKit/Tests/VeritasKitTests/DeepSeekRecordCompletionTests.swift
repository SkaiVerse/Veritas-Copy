import XCTest
@testable import DocumentModel

final class DeepSeekRecordCompletionTests: XCTestCase {
    private let eventDate = Date(timeIntervalSince1970: 1_700_000_123)

    private struct Fixture {
        let text: String
        let blocks: [TextBlock]
        let note: VeritasDocument
        let body: CollectionRecordBody
        let relationField: CollectionField
        let originalID: UUID
        let recordID: UUID
        let secondRecordID: UUID
        let checked: TextBlock
        let unchecked: TextBlock
        let checkedTask: TextBlockTask
        let uncheckedTask: TextBlockTask
    }

    private func fixture() throws -> Fixture {
        let text = "Plan\n☑ Ship report\n○ Draft follow-up"
        let originalID = UUID()
        let recordID = UUID()
        let page = TextBlock(kind: .page, depth: 0)
        let checkedTask = TextBlockTask(
            priority: .high,
            scheduled: Date(timeIntervalSince1970: 1_700_001_000),
            due: Date(timeIntervalSince1970: 1_700_002_000),
            reminder: Date(timeIntervalSince1970: 1_700_000_500)
        )
        let uncheckedTask = TextBlockTask(
            priority: .low,
            scheduled: nil,
            due: Date(timeIntervalSince1970: 1_700_003_000),
            reminder: nil
        )
        var checked = TextBlock(kind: .paragraph, depth: 1)
        checked.task = checkedTask
        checked.taskCompletion = TextTaskCompletion(at: eventDate)
        var unchecked = TextBlock(kind: .paragraph, depth: 1)
        unchecked.task = uncheckedTask
        let blocks = [page, checked, unchecked]
        var note = VeritasDocument(
            id: recordID,
            title: "Record tasks",
            layoutMode: .textDocument,
            richBodyPlainText: text
        )
        note.textBlocks = blocks
        note.docsLinkCards = [
            DocsRichLinkCard(
                urlString: TextBlockAddress(noteID: recordID, blockID: checked.id).url.absoluteString,
                title: "Ship report link",
                blockID: checked.id
            )
        ]
        let body = try CollectionRecordBody(document: note, assets: [:])
        let relationField = CollectionField(name: "Related", kind: .relation)
        return Fixture(text: text, blocks: blocks, note: note, body: body,
                       relationField: relationField, originalID: originalID,
                       recordID: recordID, secondRecordID: UUID(),
                       checked: checked, unchecked: unchecked,
                       checkedTask: checkedTask, uncheckedTask: uncheckedTask)
    }

    private func collection(for fixture: Fixture) throws -> VeritasCollection {
        var record = CollectionRecord(id: fixture.recordID, pageText: fixture.text)
        record.docsBody = fixture.body
        record.values[fixture.relationField.id] = .relation([
            CollectionRelation(collectionID: fixture.originalID, recordID: fixture.secondRecordID)
        ])
        let second = CollectionRecord(id: fixture.secondRecordID)
        return VeritasCollection(
            id: fixture.originalID,
            name: "Task Board",
            fields: [fixture.relationField],
            records: [record, second]
        )
    }

    func testRecordBodyCopyKeepsChecklistDetailsWithoutInheritingCompletion() throws {
        let fixture = try fixture()
        let owner = UUID()
        let copy = fixture.body.duplicate(owner: owner)

        XCTAssertEqual(fixture.body.document.id, fixture.recordID)
        XCTAssertEqual(fixture.body.document.textBlocks, fixture.blocks)
        XCTAssertEqual(fixture.body.document.textBlocks?[1].taskCompletion?.id,
                       fixture.checked.taskCompletion?.id)
        XCTAssertEqual(fixture.body.document.textBlocks?[1].taskCompletion?.date, eventDate)
        XCTAssertNil(fixture.body.document.textBlocks?[2].taskCompletion)
        XCTAssertEqual(fixture.body.document.docsLinkCards?.first?.blockID, fixture.checked.id)
        try fixture.body.validate(owner: fixture.recordID, projection: fixture.text)

        XCTAssertEqual(copy.document.id, owner)
        XCTAssertEqual(copy.document.richBodyPlainText, fixture.text)
        try copy.validate(owner: owner, projection: fixture.text)
        let copiedBlocks = try XCTUnwrap(copy.document.textBlocks)
        XCTAssertEqual(copiedBlocks.count, fixture.blocks.count)
        XCTAssertTrue(TextBlockIndex.valid(copiedBlocks))
        XCTAssertEqual(TextBlockIndex(copy.document.richBodyPlainText, saved: copiedBlocks).blocks, copiedBlocks)
        XCTAssertTrue(Set(copiedBlocks.map(\.id)).isDisjoint(with: Set(fixture.blocks.map(\.id))))
        XCTAssertEqual(copiedBlocks[0].kind, .page)
        XCTAssertEqual(copiedBlocks[0].depth, 0)

        let copiedChecked = copiedBlocks[1]
        XCTAssertEqual(copiedChecked.kind, .paragraph)
        XCTAssertEqual(copiedChecked.depth, 1)
        XCTAssertEqual(copiedChecked.task, fixture.checked.task)
        XCTAssertNil(copiedChecked.taskCompletion)

        let copiedUnchecked = copiedBlocks[2]
        XCTAssertEqual(copiedUnchecked.depth, 1)
        XCTAssertEqual(copiedUnchecked.task, fixture.unchecked.task)
        XCTAssertNotEqual(copiedChecked.task, copiedUnchecked.task)
        XCTAssertNil(copiedUnchecked.taskCompletion)

        let copiedRows = try TextTaskRow.checkedRows(in: copy.document)
        XCTAssertEqual(copiedRows.map(\.title), ["Ship report", "Draft follow-up"])
        XCTAssertEqual(copiedRows.map(\.completed), [true, false])
        XCTAssertEqual(copiedRows.map(\.details), [fixture.checkedTask, fixture.uncheckedTask])
        XCTAssertEqual(copiedRows.map(\.completion), [TextTaskCompletion?](repeating: nil, count: 2))
        XCTAssertEqual(copiedRows.map(\.blockID), [copiedChecked.id, copiedUnchecked.id])
        XCTAssertEqual(copiedRows.map(\.pageID), [copiedBlocks[0].id, copiedBlocks[0].id])

        let copiedCard = try XCTUnwrap(copy.document.docsLinkCards?.first)
        XCTAssertEqual(copiedCard.blockID, copiedChecked.id)
        XCTAssertEqual(copiedCard.urlString,
                       TextBlockAddress(noteID: owner, blockID: copiedChecked.id).url.absoluteString)
        XCTAssertEqual(copy.document.docsLinkCards?.first?.title, "Ship report link")
        XCTAssertEqual(fixture.body.document.docsLinkCards?.first?.urlString,
                       TextBlockAddress(noteID: fixture.recordID, blockID: fixture.checked.id).url.absoluteString)

        let originalData = try JSONEncoder().encode(fixture.body)
        let decodedOriginal = try JSONDecoder().decode(CollectionRecordBody.self, from: originalData)
        XCTAssertEqual(decodedOriginal.document.id, fixture.recordID)
        XCTAssertEqual(decodedOriginal.document.textBlocks?[1].taskCompletion,
                       fixture.checked.taskCompletion)
        XCTAssertEqual(decodedOriginal.document.textBlocks?[1].taskCompletion?.date, eventDate)
        XCTAssertNil(decodedOriginal.document.textBlocks?[2].taskCompletion)
        let decodedCopyData = try JSONEncoder().encode(copy)
        let decodedCopy = try JSONDecoder().decode(CollectionRecordBody.self, from: decodedCopyData)
        XCTAssertEqual(decodedCopy.document.textBlocks?[1].task, fixture.checked.task)
        XCTAssertNil(decodedCopy.document.textBlocks?[1].taskCompletion)
        XCTAssertEqual(decodedCopy.document.textBlocks?[2].task, fixture.unchecked.task)
        XCTAssertNil(decodedCopy.document.textBlocks?[2].taskCompletion)
        XCTAssertEqual(decodedCopy, copy)
    }

    func testDuplicateWholeCollectionKeepsChecklistStateWithoutCopyingEvent() throws {
        let fixture = try fixture()
        let original = try collection(for: fixture)
        try original.validate()
        let copy = try original.duplicate(named: "Task Board Copy")
        try copy.validate()

        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertNotEqual(copy.revision, original.revision)
        XCTAssertNotEqual(copy.records[0].id, original.records[0].id)
        XCTAssertNotEqual(copy.records[1].id, original.records[1].id)
        XCTAssertNotEqual(copy.fields[0].id, original.fields[0].id)
        XCTAssertTrue(Set(copy.records.map(\.id)).isDisjoint(with: Set(original.records.map(\.id))))

        XCTAssertEqual(original.records[0].docsBody?.document.id, fixture.recordID)
        XCTAssertEqual(original.records[0].docsBody?.document.textBlocks?[1].taskCompletion,
                       fixture.checked.taskCompletion)
        XCTAssertEqual(original.records[0].docsBody?.document.textBlocks?[1].taskCompletion?.date, eventDate)
        XCTAssertNil(original.records[0].docsBody?.document.textBlocks?[2].taskCompletion)
        XCTAssertEqual(original.records[0].values[fixture.relationField.id],
                       .relation([CollectionRelation(collectionID: fixture.originalID,
                                                     recordID: fixture.secondRecordID)]))

        let copiedRecord = copy.records[0]
        let copiedBody = try XCTUnwrap(copiedRecord.docsBody)
        XCTAssertEqual(copiedRecord.pageText, fixture.text)
        XCTAssertEqual(copiedBody.document.id, copiedRecord.id)
        let copiedBlocks = try XCTUnwrap(copiedBody.document.textBlocks)
        XCTAssertTrue(Set(copiedBlocks.map(\.id)).isDisjoint(with: Set(fixture.blocks.map(\.id))))
        XCTAssertEqual(copiedBlocks[0].kind, .page)
        XCTAssertEqual(copiedBlocks[1].task, fixture.checked.task)
        XCTAssertNil(copiedBlocks[1].taskCompletion)
        XCTAssertEqual(copiedBlocks[2].task, fixture.unchecked.task)
        XCTAssertNotEqual(copiedBlocks[1].task, copiedBlocks[2].task)
        XCTAssertNil(copiedBlocks[2].taskCompletion)

        let copiedRows = try TextTaskRow.checkedRows(in: copiedBody.document)
        XCTAssertEqual(copiedRows.map(\.title), ["Ship report", "Draft follow-up"])
        XCTAssertEqual(copiedRows.map(\.completed), [true, false])
        XCTAssertEqual(copiedRows.map(\.details), [fixture.checkedTask, fixture.uncheckedTask])
        XCTAssertEqual(copiedRows.map(\.completion), [TextTaskCompletion?](repeating: nil, count: 2))
        XCTAssertEqual(copiedRows.map(\.blockID), [copiedBlocks[1].id, copiedBlocks[2].id])

        let copiedCard = try XCTUnwrap(copiedBody.document.docsLinkCards?.first)
        XCTAssertEqual(copiedCard.blockID, copiedBlocks[1].id)
        XCTAssertEqual(copiedCard.urlString,
                       TextBlockAddress(noteID: copiedRecord.id, blockID: copiedBlocks[1].id).url.absoluteString)
        XCTAssertEqual(copiedRecord.values[copy.fields[0].id],
                       .relation([CollectionRelation(collectionID: copy.id, recordID: copy.records[1].id)]))

        let originalData = try JSONEncoder().encode(original)
        let decodedOriginal = try JSONDecoder().decode(VeritasCollection.self, from: originalData)
        XCTAssertEqual(decodedOriginal, original)
        XCTAssertEqual(decodedOriginal.records[0].docsBody?.document.textBlocks?[1].taskCompletion,
                       fixture.checked.taskCompletion)
        XCTAssertEqual(decodedOriginal.records[0].docsBody?.document.textBlocks?[1].taskCompletion?.date,
                       eventDate)
        let duplicateOfDecodedOriginal = try decodedOriginal.duplicate(named: "Again")
        XCTAssertNil(duplicateOfDecodedOriginal.records[0].docsBody?.document.textBlocks?[1].taskCompletion)
        XCTAssertEqual(duplicateOfDecodedOriginal.records[0].docsBody?.document.textBlocks?[1].task,
                       fixture.checked.task)

        let copyData = try JSONEncoder().encode(copy)
        let decodedCopy = try JSONDecoder().decode(VeritasCollection.self, from: copyData)
        XCTAssertEqual(decodedCopy, copy)
        XCTAssertEqual(decodedCopy.records[0].docsBody?.document.textBlocks?[1].task, fixture.checked.task)
        XCTAssertNil(decodedCopy.records[0].docsBody?.document.textBlocks?[1].taskCompletion)
        XCTAssertEqual(decodedCopy.records[0].docsBody?.document.textBlocks?[2].task, fixture.unchecked.task)
        XCTAssertNil(decodedCopy.records[0].docsBody?.document.textBlocks?[2].taskCompletion)
    }

    func testNonCopyControlRetainsOriginalCompletionAcrossEncodeDecode() throws {
        let fixture = try fixture()
        let original = try collection(for: fixture)
        try original.validate()
        let restored = try JSONDecoder().decode(VeritasCollection.self,
                                               from: JSONEncoder().encode(original))
        XCTAssertEqual(restored.records[0].docsBody?.document.id, fixture.recordID)
        XCTAssertEqual(restored.records[0].docsBody?.document.textBlocks?[1].taskCompletion,
                       fixture.checked.taskCompletion)
        XCTAssertEqual(restored.records[0].docsBody?.document.textBlocks?[1].taskCompletion?.date, eventDate)
        let rows = try TextTaskRow.checkedRows(in: try XCTUnwrap(restored.records[0].docsBody).document)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].title, "Ship report")
        XCTAssertTrue(rows[0].completed)
        XCTAssertEqual(rows[0].completion, fixture.checked.taskCompletion)
        XCTAssertEqual(rows[0].details, fixture.checkedTask)
        XCTAssertEqual(rows[1].title, "Draft follow-up")
        XCTAssertFalse(rows[1].completed)
        XCTAssertNil(rows[1].completion)
        XCTAssertEqual(rows[1].details, fixture.uncheckedTask)
    }
}
