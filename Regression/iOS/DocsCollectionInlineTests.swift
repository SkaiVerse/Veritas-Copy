import XCTest
import DocumentModel
@testable import Veritas

/// Hosted Phase 8L.3 tests for Docs inline Collection projections, view management
/// (>20 views), Craft summary labels, lane visibility, safe deletion reference counts,
/// and placement style palette isolation (CL-102–CL-105).
final class DocsCollectionInlineTests: XCTestCase {
    // CL-102: All saved views (>20) remain selectable with favorite indicators.
    func testInlineProjectionExposesAllSavedViewsBeyondTwentyAndSearchesVisibleFieldsOnly() async throws {
        let title = CollectionField(name: "Title", kind: .text)
        let secret = CollectionField(name: "Hidden", kind: .text)
        let status = CollectionField(name: "Status", kind: .singleChoice, choices: [
            .init(name: "To do"), .init(name: "Done")
        ])
        let views = (0..<25).map { idx -> CollectionSavedView in
            var view = CollectionSavedView(name: "View \(idx)", layout: idx % 3 == 0 ? .kanban : .table)
            view.docsFavorite = idx == 2 || idx == 24 ? true : nil
            view.configuration.presentation.hidden = [secret.id]
            if view.layout == .kanban { view.configuration.grouping = CollectionSort(status.id) }
            return view
        }
        let rows = [
            CollectionRecord(values: [
                title.id: .text("Visible alpha"),
                secret.id: .text("Classified token"),
                status.id: .singleChoice(status.choices[0].id)
            ]),
            CollectionRecord(values: [
                title.id: .text("Visible beta"),
                secret.id: .text("Other secret"),
                status.id: .singleChoice(status.choices[1].id)
            ])
        ]
        let item = VeritasCollection(name: "LargeViews", fields: [title, secret, status], records: rows, views: views)
        let projection = try await DocsCollectionInlineProjection.make(item, viewID: views[24].id)
        XCTAssertEqual(projection.allViews.count, 25)
        XCTAssertEqual(projection.allViews.filter(\.isFavorite).map(\.name), ["View 2", "View 24"])

        // Hidden fields must never match inline search.
        let group = try XCTUnwrap(projection.result.groups.first)
        XCTAssertTrue(projection.matchingRows(in: group, query: "Classified").isEmpty)
        XCTAssertEqual(projection.matchingRows(in: group, query: "alpha").count, 1)
    }

    // CL-103: Craft-aligned summary menu categories and short codes.
    func testCraftSummaryVocabularyAndFormatting() {
        XCTAssertEqual(CollectionSummary.Operation.mean.docsLabel, "Average")
        XCTAssertEqual(CollectionSummary.Operation.spread.docsLabel, "Range")
        XCTAssertEqual(CollectionSummary.Operation.total.docsLabel, "Count all")
        XCTAssertEqual(CollectionSummary.Operation.empty.docsLabel, "Count empty")
        XCTAssertEqual(CollectionSummary.Operation.populated.docsLabel, "Count not empty")
        XCTAssertEqual(CollectionSummary.Operation.unique.docsLabel, "Count unique")
        XCTAssertEqual(CollectionSummary.Operation.sum.docsShortCode, "SUM")
        XCTAssertEqual(CollectionSummary.Operation.mean.docsShortCode, "AVG")
        XCTAssertEqual(CollectionSummary.Operation.median.docsShortCode, "MED")
        XCTAssertEqual(CollectionSummary.Operation.spread.docsShortCode, "RANGE")
        XCTAssertEqual(CollectionSummary.Operation.earliest.docsShortCode, "DATE MIN")
        XCTAssertEqual(CollectionSummary.Operation.docsMoreOperations(for: .number),
                       [.sum, .mean, .median, .minimum, .maximum, .spread])
        XCTAssertEqual(CollectionSummary.Operation.docsMoreOperations(for: .text), [])
        XCTAssertEqual(CollectionSummary.Operation.docsPercentOperations(for: .checkbox).count, 4)
        let numField = CollectionField(name: "Cost", kind: .number)
        XCTAssertEqual(CollectionSummary.Result.number(70).docsDisplay(field: numField), "70")
        XCTAssertEqual(CollectionSummary.Result.unavailable.docsDisplay(field: numField), "—")
    }

    // CL-102, CL-105: Safe deletion reference inspection counts linked notes & placements accurately.
    func testViewReferenceInspectorCountsDistinctNotesAndPlacements() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var manifest = store.loadManifestOrBootstrap()
        let collectionID = UUID(), targetViewID = UUID(), otherViewID = UUID()

        var doc1 = VeritasDocument(title: "Doc 1", layoutMode: .textDocument)
        try doc1.setCollectionReferences([
            .init(collectionID: collectionID, viewID: targetViewID, placement: .init(.text(0))),
            .init(collectionID: collectionID, viewID: targetViewID, placement: .init(.text(10))),
            .init(collectionID: collectionID, viewID: otherViewID, placement: .init(.text(20)))
        ])
        var doc2 = VeritasDocument(title: "Doc 2", layoutMode: .textDocument)
        try doc2.setCollectionReferences([
            .init(collectionID: collectionID, viewID: targetViewID, placement: .init(.text(0)))
        ])
        try store.saveDocument(doc1)
        try store.saveDocument(doc2)
        manifest.summaries = [NoteCardSummary(from: doc1), NoteCardSummary(from: doc2)]
        try store.saveManifest(manifest)

        XCTAssertEqual(DocsViewReferenceInspector.referencingPlacementCount(collectionID: collectionID, viewID: targetViewID, in: store), 3)
        XCTAssertEqual(DocsViewReferenceInspector.referencingNoteCount(collectionID: collectionID, viewID: targetViewID, in: store), 2)
        XCTAssertEqual(DocsViewReferenceInspector.referencingPlacementCount(collectionID: collectionID, viewID: otherViewID, in: store), 1)
    }

    // CL-105: Hidden lanes preserve authoritative counts and CollectionViewDraft clears stale metadata.
    func testHiddenLanesPreserveAuthoritativeCountsAndDuplicateClearsFavorite() async throws {
        let a = CollectionChoice(name: "To do")
        let b = CollectionChoice(name: "In progress")
        let c = CollectionChoice(name: "Done")
        let status = CollectionField(name: "Status", kind: .singleChoice, choices: [a, b, c])
        var view = CollectionSavedView(name: "Board", layout: .kanban, docsFavorite: true)
        view.configuration.grouping = CollectionSort(status.id)
        view.configuration.docsHiddenLanes = [b.id]
        view.configuration.docsHideUnassignedLane = true
        let rows = [
            CollectionRecord(values: [status.id: .singleChoice(a.id)]),
            CollectionRecord(values: [status.id: .singleChoice(b.id)]),
            CollectionRecord()
        ]
        let item = VeritasCollection(name: "Kanban", fields: [status], records: rows, views: [view])
        let projection = try await DocsCollectionInlineProjection.make(item, viewID: view.id)
        XCTAssertEqual(projection.matchingCount, 3)
        XCTAssertEqual(projection.result.groups.count, 4)
        XCTAssertEqual(projection.visibleGroups.count, 2)
        XCTAssertEqual(projection.hiddenLaneCount, 2)

        // Duplicating a favorite view yields an independent un-starred view sharing records.
        let dup = CollectionViewDraft(.duplicate, current: view, item: item)
        XCTAssertNotEqual(dup.view.id, view.id)
        XCTAssertNil(dup.view.docsFavorite)

        // Moving lanes sets manual ordering and switching grouping clears stale metadata.
        var draft = CollectionViewDraft(.options, current: view, item: item)
        draft.moveLane(c.id, by: -1, field: status)
        XCTAssertEqual(draft.view.configuration.docsGroupOrder, .manual)
        XCTAssertEqual(draft.view.configuration.docsManualLaneOrder, [a.id, c.id, b.id])
        draft.setGroupingField(nil, fields: [status])
        XCTAssertNil(draft.view.configuration.docsManualLaneOrder)
        XCTAssertNil(draft.view.configuration.docsHiddenLanes)
        XCTAssertNil(draft.view.configuration.docsHideUnassignedLane)
    }

    // CL-104: Palette swatches cover 12 distinct colors and hex round-trip.
    func testPlacementPaletteSwatchesAndCustomHex() {
        XCTAssertEqual(DocsPlacementPalette.swatches.count, 12)
        XCTAssertNotNil(DocsPlacementPalette.color(fromHex: "#11AAFF"))
        XCTAssertNil(DocsPlacementPalette.color(fromHex: "invalid"))
    }
}
