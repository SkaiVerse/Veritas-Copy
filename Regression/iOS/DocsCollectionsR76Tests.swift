import XCTest
import CoreGraphics
import DocumentModel
@testable import Veritas

final class DocsCollectionsR76Tests: XCTestCase {
    func testR76GallerySizingRespectsAccessibilitySingleColumnAndRowCounts() {
        let wideThreeCol = DocsCollectionSizing.height(
            for: .large, layout: .gallery, rowCount: 3, columnWidth: 720, cardSize: .medium, accessibilitySize: false
        )
        let wideAccessible = DocsCollectionSizing.height(
            for: .large, layout: .gallery, rowCount: 3, columnWidth: 720, cardSize: .medium, accessibilitySize: true
        )
        XCTAssertLessThan(wideThreeCol, wideAccessible)
        XCTAssertEqual(wideAccessible, 420) // capped at .large ceiling for 3 stacked rows

        for count in [0, 1, 3, 4, 6, 30] {
            let h = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: count, columnWidth: 600)
            XCTAssertGreaterThanOrEqual(h, DocsCollectionSizing.minimumCardHeight)
            XCTAssertLessThanOrEqual(h, 420)
        }
    }

    func testR76FilteredSummaryMatches45AndAllNumericSum70() throws {
        let valueField = CollectionField(name: "Amount", kind: .number)
        let records: [CollectionRecord] = [12, 13, 14, 15, 16].map {
            CollectionRecord(values: [valueField.id: .number(Double($0))])
        } + [CollectionRecord(values: [:])]
        var view = CollectionSavedView(name: "Filtered")
        view.configuration.filters = [.init(valueField.id, .greaterOrEqual, .number(14))]
        let item = VeritasCollection(name: "Numbers", fields: [valueField], records: records, views: [view])
        let result = try CollectionViewEvaluator.evaluate(item, view: view)
        let visibleIndices = result.groups.flatMap(\.rows).map(\.index)
        XCTAssertEqual(visibleIndices.count, 3)

        let visibleSum = visibleIndices.compactMap { i -> Double? in
            if case .number(let n) = item.records[i].values[valueField.id] { return n }
            return nil
        }.reduce(0, +)
        let allSum = item.records.compactMap { r -> Double? in
            if case .number(let n) = r.values[valueField.id] { return n }
            return nil
        }.reduce(0, +)
        XCTAssertEqual(visibleSum, 45)
        XCTAssertEqual(allSum, 70)
    }

    func testR76InlineCacheRejectsStaleGenerationAndRecordDuplicateRemapsSelfLink() {
        var cache = DocsCollectionInlineCache()
        let colID = UUID(), viewID = UUID()
        let key = CollectionPreview.Key(.init(collectionID: colID, viewID: viewID))
        let staleGen = cache.generation
        cache.invalidate(colID)
        cache.publish(key, state: .missingCollection, generation: staleGen)
        XCTAssertNil(cache.states[key])

        let relField = CollectionField(name: "Rel", kind: .relation)
        var row = CollectionRecord()
        let item = VeritasCollection(name: "Tasks", fields: [relField], records: [row], views: [CollectionSavedView(name: "All")])
        row.values[relField.id] = .relation([CollectionRelation(collectionID: item.id, recordID: row.id)])
        let copy = DocsRecordDraft.duplicate(row, in: item)
        XCTAssertNotEqual(copy.id, row.id)
        if case .relation(let links) = copy.values[relField.id] {
            XCTAssertEqual(links.first?.recordID, copy.id)
        } else {
            XCTFail("Expected self-relation to remain populated and remapped to copied ID")
        }
    }
}
