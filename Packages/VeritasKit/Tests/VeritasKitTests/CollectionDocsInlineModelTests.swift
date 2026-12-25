import XCTest
@testable import DocumentModel

/// Phase 8L.3 pure-Foundation model, schema compatibility, summary fixture,
/// lane ordering, placement isolation and 5k/10k/50k scale tests (CL-102–CL-105).
final class CollectionDocsInlineModelTests: XCTestCase {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var store: CollectionStore { CollectionStore(libraryRoot: root) }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    // CL-102, CL-104: Schema 5 gating for optional Docs view metadata and favorite flag.
    func testDocsViewMetadataSchemaAndRoundTrip() throws {
        let choiceA = CollectionChoice(name: "To do")
        let choiceB = CollectionChoice(name: "In progress")
        let choiceC = CollectionChoice(name: "Done")
        let status = CollectionField(name: "Status", kind: .singleChoice, choices: [choiceA, choiceB, choiceC])
        let title = CollectionField(name: "Title", kind: .text)
        var item = VeritasCollection(name: "Projects", fields: [title, status])
        XCTAssertEqual(item.schemaVersion, 1)

        item.views[0].docsFavorite = true
        XCTAssertEqual(item.schemaVersion, 5)
        let encodedFav = try JSONEncoder().encode(item)
        XCTAssertEqual(try JSONDecoder().decode(VeritasCollection.self, from: encodedFav), item)

        // Older schema versions must reject files carrying schema 5 Docs metadata.
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: encodedFav) as? [String: Any])
        for wrong in [1, 2, 3, 4] {
            raw["schemaVersion"] = wrong
            XCTAssertThrowsError(try JSONDecoder().decode(VeritasCollection.self, from: JSONSerialization.data(withJSONObject: raw)))
        }

        // Clearing favorite returns cleanly to schema 1.
        item.views[0].docsFavorite = nil
        XCTAssertEqual(item.schemaVersion, 1)

        // Gallery and Kanban presentation metadata derive schema 5 and round-trip.
        item.views[0].configuration.docsCardSize = .large
        item.views[0].configuration.docsPreviewMode = .document
        item.views[0].configuration.docsLimitFieldSpace = true
        item.views[0].configuration.docsColumnWidth = .wide
        item.views[0].configuration.docsShowColumnColors = false
        item.views[0].configuration.grouping = CollectionSort(status.id)
        item.views[0].configuration.docsGroupOrder = .manual
        item.views[0].configuration.docsManualLaneOrder = [choiceC.id, choiceA.id, choiceB.id]
        item.views[0].configuration.docsHiddenLanes = [choiceB.id]
        item.views[0].configuration.docsHideUnassignedLane = true
        XCTAssertEqual(item.schemaVersion, 5)
        let encoded = try JSONEncoder().encode(item)
        let decoded = try JSONDecoder().decode(VeritasCollection.self, from: encoded)
        XCTAssertEqual(decoded, item)

        // Independent copy remaps lane order & hidden lane choice IDs cleanly.
        let copy = try item.duplicate(named: "Copy")
        let copiedStatus = try XCTUnwrap(copy.fields.first { $0.name == "Status" })
        let copiedChoiceIDs = Set(copiedStatus.choices.map(\.id))
        XCTAssertTrue(copiedChoiceIDs.isDisjoint(with: Set(status.choices.map(\.id))))
        let manual = try XCTUnwrap(copy.views[0].configuration.docsManualLaneOrder)
        XCTAssertEqual(Set(manual), copiedChoiceIDs)
        let hidden = try XCTUnwrap(copy.views[0].configuration.docsHiddenLanes)
        XCTAssertTrue(copiedChoiceIDs.isSuperset(of: hidden))
    }

    // CL-103: Required 12, 13, 14, 15, 16, blank summary fixture.
    func testRequiredNumericSummaryFixtureAndScopes() async throws {
        let valueField = CollectionField(name: "Value", kind: .number)
        let tagA = CollectionChoice(name: "Alpha")
        let tagB = CollectionChoice(name: "Beta")
        let tags = CollectionField(name: "Tags", kind: .multipleChoice, choices: [tagA, tagB])
        let rows: [CollectionRecord] = [
            .init(values: [valueField.id: .number(12), tags.id: .multipleChoice([tagA.id, tagB.id])]),
            .init(values: [valueField.id: .number(13), tags.id: .multipleChoice([tagA.id])]),
            .init(values: [valueField.id: .number(14), tags.id: .multipleChoice([tagB.id])]),
            .init(values: [valueField.id: .number(15), tags.id: .multipleChoice([tagA.id, tagB.id])]),
            .init(values: [valueField.id: .number(16), tags.id: .multipleChoice([tagB.id])]),
            .init()
        ]
        var item = VeritasCollection(name: "SummaryFixture", fields: [valueField, tags], records: rows)
        item.views[0].configuration.grouping = CollectionSort(tags.id)

        let expectedAll: [(CollectionSummary.Operation, CollectionSummary.Result)] = [
            (.total, .count(6)),
            (.populated, .count(5)),
            (.empty, .count(1)),
            (.sum, .number(70)),
            (.mean, .number(14)),
            (.median, .number(14)),
            (.minimum, .number(12)),
            (.maximum, .number(16)),
            (.spread, .number(4))
        ]
        for (op, expected) in expectedAll {
            item.views[0].configuration.summaries = [.init(valueField.id, op, scope: .visible)]
            let result = try CollectionViewEvaluator.evaluate(item, view: item.views[0])
            XCTAssertEqual(result.count, 6, "Multi-choice grouping must never double-count records")
            XCTAssertEqual(result.summaries[valueField.id], expected, "\(op)")
        }

        // Filter >= 14: Matching gives 3 records & sum 45; All stays 6 records & sum 70.
        item.views[0].configuration.filters = [.init(valueField.id, .greaterOrEqual, .number(14))]
        item.views[0].configuration.summaries = [.init(valueField.id, .sum, scope: .visible)]
        let matching = try CollectionViewEvaluator.evaluate(item, view: item.views[0])
        XCTAssertEqual(matching.count, 3)
        XCTAssertEqual(matching.summaries[valueField.id], .number(45))

        item.views[0].configuration.summaries = [.init(valueField.id, .sum, scope: .all)]
        let allScope = try CollectionViewEvaluator.evaluate(item, view: item.views[0])
        XCTAssertEqual(allScope.count, 3)
        XCTAssertEqual(allScope.summaries[valueField.id], .number(70))

        // Hiding the summarized field hides its computed summary without deleting the rule.
        item.views[0].configuration.presentation.hidden = [valueField.id]
        let hiddenResult = try CollectionViewEvaluator.evaluate(item, view: item.views[0])
        XCTAssertNil(hiddenResult.summaries[valueField.id])
        XCTAssertEqual(item.views[0].configuration.summaries.count, 1)
        item.views[0].configuration.presentation.hidden = []
        let restoredResult = try CollectionViewEvaluator.evaluate(item, view: item.views[0])
        XCTAssertEqual(restoredResult.summaries[valueField.id], .number(70))

        // Setting None and Undo restores the exact rule via CollectionEditingSession.
        let saved = try await store.create(item)
        var cleared = saved.views[0]
        cleared.configuration.summaries = []
        let afterClear = try await CollectionEditingSession(saved).committing(.changeView(cleared), to: store)
        XCTAssertTrue(afterClear.item.views[0].configuration.summaries.isEmpty)
        let afterUndo = try await afterClear.committing(.undo, to: store)
        XCTAssertEqual(afterUndo.item.views[0].configuration.summaries, saved.views[0].configuration.summaries)
    }

    // CL-104: Placement styling stays strictly isolated per placement & survives text offset shifts.
    func testPlacementStyleIsolationValidationAndOffsetShift() throws {
        let collectionID = UUID(), viewID = UUID()
        let styleA = DocsPlacementStyle(tintIndex: 5, customHex: nil, borderStyle: .accent, blockStyle: .tinted)
        let styleB = DocsPlacementStyle(tintIndex: nil, customHex: "#11AAFF", borderStyle: .subtle, blockStyle: .outline)
        let refA = CollectionReference(collectionID: collectionID, viewID: viewID,
                                       placement: .init(.text(4), size: .large, docsStyle: styleA))
        let refB = CollectionReference(collectionID: collectionID, viewID: viewID,
                                       placement: .init(.text(12), size: .standard, docsStyle: nil))
        var doc = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Hello world test")
        try doc.setCollectionReferences([refA, refB])
        XCTAssertEqual(doc.collectionReferences[0].placement?.docsStyle, styleA)
        XCTAssertNil(doc.collectionReferences[1].placement?.docsStyle)

        // Updating offset preserves docsStyle.
        doc.updateCollectionTextOffsets([refA.id: 8])
        XCTAssertEqual(doc.collectionReferences[0].placement?.textIndex, 8)
        XCTAssertEqual(doc.collectionReferences[0].placement?.docsStyle, styleA)
        XCTAssertNil(doc.collectionReferences[1].placement?.docsStyle)

        // Round-trip encode/decode preserves both styles.
        let data = try JSONEncoder().encode(doc)
        let decoded = try JSONDecoder().decode(VeritasDocument.self, from: data)
        XCTAssertEqual(decoded.collectionReferences[0].placement?.docsStyle, styleA)
        XCTAssertNil(decoded.collectionReferences[1].placement?.docsStyle)

        // Invalid tint index or malformed hex must fail validation.
        let badTint = CollectionReference(collectionID: collectionID, viewID: viewID,
                                          placement: .init(.text(0), docsStyle: .init(tintIndex: 99)))
        XCTAssertThrowsError(try doc.setCollectionReferences([badTint]))
        let badHex = CollectionReference(collectionID: collectionID, viewID: viewID,
                                         placement: .init(.text(0), docsStyle: .init(customHex: "NOTHEX")))
        XCTAssertThrowsError(try doc.setCollectionReferences([badHex]))

        // Changing placement A via CollectionPlacementChange never affects placement B.
        try doc.setCollectionReferences([refA, refB])
        var updatedA = refA
        updatedA.placement = .init(.text(4), size: .large, docsStyle: styleB)
        let change = CollectionPlacementChange(noteID: doc.id, original: refA, replacement: updatedA)
        let nextLinks = try XCTUnwrap(change.updatedReferences(in: doc))
        try doc.setCollectionReferences(nextLinks)
        XCTAssertEqual(doc.collectionReferences[0].placement?.docsStyle, styleB)
        XCTAssertNil(doc.collectionReferences[1].placement?.docsStyle)
    }

    // CL-105: Kanban manual/first/last lane ordering & pruning deleted choice IDs.
    func testKanbanLaneOrderingAndChoicePruning() async throws {
        let a = CollectionChoice(name: "To do")
        let b = CollectionChoice(name: "In progress")
        let c = CollectionChoice(name: "Done")
        let d = CollectionChoice(name: "Unused")
        let status = CollectionField(name: "Status", kind: .singleChoice, choices: [a, b, c, d])
        var board = CollectionSavedView(name: "Board", layout: .kanban)
        board.configuration.grouping = CollectionSort(status.id)
        board.configuration.docsGroupOrder = .manual
        board.configuration.docsManualLaneOrder = [c.id, a.id, d.id, b.id]
        board.configuration.docsHiddenLanes = [d.id]
        let item = try await store.create(VeritasCollection(name: "BoardTest", fields: [status], views: [board]))

        let manualResult = try CollectionViewEvaluator.evaluate(item, view: item.views[0])
        XCTAssertEqual(manualResult.groups.map(\.id), [.singleChoice(c.id), .singleChoice(a.id), .singleChoice(d.id), .singleChoice(b.id), nil])

        var reverseView = item.views[0]
        reverseView.configuration.docsGroupOrder = .lastToFirst
        let revResult = try CollectionViewEvaluator.evaluate(item, view: reverseView)
        XCTAssertEqual(revResult.groups.map(\.id), [.singleChoice(d.id), .singleChoice(c.id), .singleChoice(b.id), .singleChoice(a.id), nil])

        // Removing unused choice `d` must prune both manual order and hidden set cleanly.
        var trimmed = status
        trimmed.choices.removeAll { $0.id == d.id }
        let afterPrune = try await CollectionEditingSession(item).committing(.changeField(trimmed), to: store)
        XCTAssertEqual(afterPrune.item.views[0].configuration.docsManualLaneOrder, [c.id, a.id, b.id])
        XCTAssertNil(afterPrune.item.views[0].configuration.docsHiddenLanes)
    }

    // CL-38, CL-50, CL-61, CL-71: Reproducible 5k / 10k / 50k scale fixtures.
    func testScaleFixtures5k10k50k() throws {
        let title = CollectionField(name: "Title", kind: .text)
        let score = CollectionField(name: "Score", kind: .number)
        let choices = (0..<12).map { CollectionChoice(name: "Tag \($0)") }
        let tags = CollectionField(name: "Tags", kind: .multipleChoice, choices: choices)

        var config = CollectionViewConfiguration()
        config.filters = [
            .init(title.id, .contains, .text("item")),
            .init(score.id, .greaterOrEqual, .number(100))
        ]
        config.mode = .all
        config.sorts = [.init(score.id, ascending: false), .init(title.id, ascending: true)]
        config.grouping = CollectionSort(tags.id)
        config.summaries = [
            .init(score.id, .median, scope: .visible),
            .init(tags.id, .unique, scope: .visible),
            .init(title.id, .total, scope: .all)
        ]

        for size in [5_000, 10_000, 50_000] {
            let records = (0..<size).map { i -> CollectionRecord in
                if i % 10 == 0 {
                    return CollectionRecord(values: [title.id: .text("Item \(i)"), score.id: .number(Double(i % 250))])
                }
                let first = choices[i % 12].id
                let second = choices[(i + 5) % 12].id
                return CollectionRecord(values: [
                    title.id: .text("Item \(i)"),
                    score.id: .number(Double(i % 250)),
                    tags.id: .multipleChoice([first, second])
                ])
            }
            let item = VeritasCollection(name: "Scale \(size)", fields: [title, score, tags], records: records)
            let view = CollectionSavedView(name: "Board", layout: .kanban, configuration: config)
            let result = try CollectionViewEvaluator.evaluate(item, view: view)
            XCTAssertEqual(result.summaries[title.id], .count(size))
            XCTAssertNotEqual(result.summaries[score.id], .unavailable)
            XCTAssertNotEqual(result.summaries[tags.id], .unavailable)
            XCTAssertEqual(result.groups.count, 13, "12 choices + Unassigned lane")
            XCTAssertGreaterThan(result.count, 0)
        }
    }
}
