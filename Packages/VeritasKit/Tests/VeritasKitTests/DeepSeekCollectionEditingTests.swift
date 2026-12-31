import XCTest
@testable import DocumentModel

final class DeepSeekCollectionEditingTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: CollectionStore { CollectionStore(libraryRoot: root) }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    func testDocsPageEditCanRemoveChoiceUsedOnlyByEditedRecord() async throws {
        let choiceA = CollectionChoice(name: "A")
        let choiceB = CollectionChoice(name: "B")
        let field = CollectionField(name: "Status", kind: .singleChoice, choices: [choiceA, choiceB])
        let record = CollectionRecord(values: [field.id: .singleChoice(choiceA.id)])
        let item = try await store.create(VeritasCollection(name: "Work", fields: [field], records: [record]))
        var updated = record
        updated.values[field.id] = .singleChoice(choiceB.id)
        var updatedField = field
        updatedField.choices = [choiceB]
        let session = try await CollectionEditingSession(item).committing(
            .docsPage(updated, isNew: false, fields: [updatedField]), to: store)
        XCTAssertEqual(session.item.fields.first?.choices.map(\.id), [choiceB.id])
        XCTAssertEqual(session.item.records.first?.values[field.id], .singleChoice(choiceB.id))
        let reopened = try await store.load(id: item.id)
        XCTAssertEqual(reopened.fields.first?.choices.map(\.id), [choiceB.id])
        XCTAssertEqual(reopened.records.first?.values[field.id], .singleChoice(choiceB.id))

        let other = CollectionRecord(values: [field.id: .singleChoice(choiceA.id)])
        let blocked = try await store.create(VeritasCollection(name: "Blocked", fields: [field], records: [record, other]))
        let blockedSession = CollectionEditingSession(blocked)
        do {
            _ = try await blockedSession.committing(.docsPage(updated, isNew: false, fields: [updatedField]), to: store)
            XCTFail("Removing a choice still used by another record must fail")
        } catch CollectionEditError.optionInUse {
            let unchanged = try await store.load(id: blocked.id)
            XCTAssertEqual(unchanged.fields.first?.choices.map(\.id), [choiceA.id, choiceB.id])
            XCTAssertEqual(unchanged.records.map { $0.values[field.id] },
                           [.singleChoice(choiceA.id), .singleChoice(choiceA.id)])
        }
    }
}
