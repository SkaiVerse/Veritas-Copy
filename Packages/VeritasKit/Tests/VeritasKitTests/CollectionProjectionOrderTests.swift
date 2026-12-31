import Foundation
import XCTest
@testable import DocumentModel

/// Regression cases: CL-117, CL-105, CL-114, CL-109, ST-07.
/// Covers the missing combined model behavior for a saved Table view with fields
/// A, B, C in stored order, B hidden, visible display order C then A, distinct
/// per-view widths, a filter on hidden B, and a second peer view. Exercises both
/// ungrouped and grouped evaluation. It asserts model projection and stored schema
/// only; SwiftUI header/row/footer alignment and touch behavior require the P4
/// physical steps (P4-PHYSICAL-STEPS.md) and are not claimed here.
final class CollectionProjectionOrderTests: XCTestCase {
    private struct Fixture {
        let item: VeritasCollection
        let originalItem: VeritasCollection
        let a: CollectionField
        let b: CollectionField
        let c: CollectionField
        let records: [CollectionRecord]
        let primary: CollectionSavedView
        let grouped: CollectionSavedView
        let peer: CollectionSavedView
        let expectedA: [String]
        let expectedB: [Double]
        let expectedC: [String]
    }

    private func makeFixture() throws -> Fixture {
        let aID = UUID(), bID = UUID(), cID = UUID()
        XCTAssertEqual(Set([aID, bID, cID]).count, 3, "A, B and C must have distinct field IDs")
        let a = CollectionField(id: aID, name: "A", kind: .text)
        let b = CollectionField(id: bID, name: "B", kind: .number)
        let c = CollectionField(id: cID, name: "C", kind: .text)

        let expectedA = ["Alpha", "Beta", "Alpha", "Gamma"]
        let expectedB: [Double] = [10, 2, 5, 1]
        let expectedC = ["C-one", "C-two", "C-three", "C-four"]
        let records = (0..<expectedA.count).map { index in
            CollectionRecord(values: [
                a.id: .text(expectedA[index]),
                b.id: .number(expectedB[index]),
                c.id: .text(expectedC[index])
            ])
        }

        var primaryConfig = CollectionViewConfiguration()
        // B remains a hidden presentation slot between the two visible columns.
        primaryConfig.presentation.order = [c.id, b.id, a.id]
        primaryConfig.presentation.hidden = [b.id]
        // Filter uses hidden B: rows with B >= 2 remain, proving hidden values still filter.
        primaryConfig.filters = [CollectionFilter(b.id, .greaterOrEqual, .number(2))]
        try primaryConfig.setDocsWidth(196, field: a.id)
        try primaryConfig.setDocsWidth(248, field: b.id)
        try primaryConfig.setDocsWidth(304, field: c.id)
        try primaryConfig.validate(fields: [a, b, c])
        let primary = CollectionSavedView(name: "Primary", configuration: primaryConfig)

        var groupedConfig = primaryConfig
        groupedConfig.grouping = CollectionSort(a.id)
        try groupedConfig.validate(fields: [a, b, c])
        let grouped = CollectionSavedView(name: "Grouped", configuration: groupedConfig)

        var peerConfig = CollectionViewConfiguration()
        peerConfig.presentation.order = [a.id, b.id, c.id]
        try peerConfig.setDocsWidth(140, field: a.id)
        try peerConfig.setDocsWidth(160, field: b.id)
        try peerConfig.setDocsWidth(180, field: c.id)
        try peerConfig.validate(fields: [a, b, c])
        let peer = CollectionSavedView(name: "Peer", configuration: peerConfig)

        let item = VeritasCollection(
            name: "Projection order",
            fields: [a, b, c],
            records: records,
            views: [primary, grouped, peer]
        )
        XCTAssertEqual(item.schemaVersion, 7)
        XCTAssertEqual(item.fields.map(\.id), [a.id, b.id, c.id],
                       "stored field order must stay A, B, C")
        return Fixture(
            item: item,
            originalItem: item,
            a: a,
            b: b,
            c: c,
            records: records,
            primary: primary,
            grouped: grouped,
            peer: peer,
            expectedA: expectedA,
            expectedB: expectedB,
            expectedC: expectedC
        )
    }

    private func recordID(_ index: Int, in fixture: Fixture) throws -> UUID {
        guard fixture.records.indices.contains(index) else {
            XCTFail("fixture is missing record \(index)")
            throw CocoaError(.fileReadCorruptFile)
        }
        return try XCTUnwrap(fixture.records.indices.contains(index) ? fixture.records[index].id : nil)
    }

    private func assertWidths(_ widths: [UUID: Double], _ fixture: Fixture, expected: [UUID: Double],
                              _ label: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(widths.count, 3, "\(label) must store three distinct field widths", file: file, line: line)
        XCTAssertEqual(Set(widths.values).count, 3, "\(label) widths must be distinct", file: file, line: line)
        for (field, value) in expected {
            XCTAssertEqual(widths[field], value, "\(label) width for \(field)", file: file, line: line)
        }
    }

    private func assertProjectionAndStoredSchemaUnchanged(_ fixture: Fixture) throws {
        XCTAssertEqual(fixture.item, fixture.originalItem)
        XCTAssertEqual(fixture.item.fields.map(\.id), [fixture.a.id, fixture.b.id, fixture.c.id])
        XCTAssertEqual(fixture.item.views, [fixture.primary, fixture.grouped, fixture.peer])
        try fixture.item.validate()

        let primaryWidths = try XCTUnwrap(fixture.primary.configuration.docsFieldWidths)
        assertWidths(primaryWidths, fixture,
                     expected: [fixture.a.id: 196, fixture.b.id: 248, fixture.c.id: 304], "primary")
        let groupedWidths = try XCTUnwrap(fixture.grouped.configuration.docsFieldWidths)
        assertWidths(groupedWidths, fixture,
                     expected: [fixture.a.id: 196, fixture.b.id: 248, fixture.c.id: 304], "grouped")
        XCTAssertEqual(groupedWidths, primaryWidths)
        let peerWidths = try XCTUnwrap(fixture.peer.configuration.docsFieldWidths)
        assertWidths(peerWidths, fixture,
                     expected: [fixture.a.id: 140, fixture.b.id: 160, fixture.c.id: 180], "peer")

        let encoded = try JSONEncoder().encode(fixture.item)
        let decoded = try JSONDecoder().decode(VeritasCollection.self, from: encoded)
        XCTAssertEqual(decoded, fixture.item)
        XCTAssertEqual(decoded.schemaVersion, 7)
        XCTAssertEqual(decoded.fields.map(\.id), [fixture.a.id, fixture.b.id, fixture.c.id])
        XCTAssertEqual(decoded.views.map(\.id), [fixture.primary.id, fixture.grouped.id, fixture.peer.id])
    }

    private func assertVisibleValues(_ row: CollectionViewResult.Row, _ fixture: Fixture) {
        guard fixture.item.records.indices.contains(row.index) else {
            XCTFail("row index \(row.index) is outside fixture records")
            return
        }
        let record = fixture.item.records[row.index]
        // The row carries all stored values; visible projection order is C then A and B is hidden.
        XCTAssertEqual(record.values[fixture.c.id], .text(fixture.expectedC[row.index]))
        XCTAssertEqual(record.values[fixture.a.id], .text(fixture.expectedA[row.index]))
        XCTAssertEqual(record.values[fixture.b.id], .number(fixture.expectedB[row.index]))
    }

    // CL-117, CL-105, CL-114, CL-109, ST-07 — ungrouped view.
    func testUngroupedVisibleFieldOrderWidthsFilterAndStoredSchemaRemainStable() throws {
        let fixture = try makeFixture()
        let result = try CollectionViewEvaluator.evaluate(fixture.item, view: fixture.primary)

        XCTAssertEqual(result.fields.map(\.id), [fixture.c.id, fixture.a.id],
                       "hidden B must be excluded and visible fields must be C then A")
        XCTAssertEqual(result.fields.map(\.name), ["C", "A"])
        XCTAssertFalse(result.fields.contains { $0.id == fixture.b.id })
        XCTAssertEqual(result.count, 3, "filter on hidden B >= 2 must keep three of four rows")
        XCTAssertEqual(result.groups.count, 1)
        let group = try XCTUnwrap(result.groups.first, "ungrouped evaluation must return one group")
        XCTAssertNil(group.id)
        XCTAssertEqual(group.rows.map(\.index), [0, 1, 2])
        let expectedIDs = try [0, 1, 2].map { try recordID($0, in: fixture) }
        XCTAssertEqual(group.rows.map(\.id), expectedIDs)
        for row in group.rows {
            assertVisibleValues(row, fixture)
        }

        // Widths remain attached to field IDs in the saved views; hidden B's slot width is retained.
        let primaryWidths = try XCTUnwrap(fixture.primary.configuration.docsFieldWidths)
        assertWidths(primaryWidths, fixture,
                     expected: [fixture.a.id: 196, fixture.b.id: 248, fixture.c.id: 304], "primary")
        XCTAssertEqual(fixture.primary.configuration.presentation.order,
                       [fixture.c.id, fixture.b.id, fixture.a.id])
        XCTAssertEqual(fixture.primary.configuration.presentation.hidden, [fixture.b.id])
        XCTAssertEqual(fixture.primary.configuration.filters,
                       [CollectionFilter(fixture.b.id, .greaterOrEqual, .number(2))])

        try assertProjectionAndStoredSchemaUnchanged(fixture)
    }

    // CL-117, CL-105, CL-114, CL-109, ST-07 — grouped view with an independent peer view.
    func testGroupedVisibleFieldOrderWidthsFilterAndPeerViewRemainStable() throws {
        let fixture = try makeFixture()
        let result = try CollectionViewEvaluator.evaluate(fixture.item, view: fixture.grouped)

        XCTAssertEqual(result.fields.map(\.id), [fixture.c.id, fixture.a.id],
                       "grouped projection must also expose C then A and hide B")
        XCTAssertEqual(result.fields.map(\.name), ["C", "A"])
        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result.groups.count, 2)

        // Filtered rows: row0 Alpha, row1 Beta, row2 Alpha; row3 Gamma is filtered out.
        // Evaluator Group.id uses the original grouping value; ordering uses the folded key.
        let expectedGroupIDs: [CollectionValue?] = [.text("Alpha"), .text("Beta")]
        XCTAssertEqual(result.groups.map(\.id), expectedGroupIDs)
        let alphaGroup = result.groups.first { $0.id == .text("Alpha") }
        let betaGroup = result.groups.first { $0.id == .text("Beta") }
        let alpha = try XCTUnwrap(alphaGroup, "missing Alpha group")
        let beta = try XCTUnwrap(betaGroup, "missing Beta group")
        XCTAssertEqual(alpha.rows.map(\.index), [0, 2])
        XCTAssertEqual(beta.rows.map(\.index), [1])
        let expectedAlphaIDs = try [0, 2].map { try recordID($0, in: fixture) }
        let expectedBetaID = try recordID(1, in: fixture)
        XCTAssertEqual(alpha.rows.map(\.id), expectedAlphaIDs)
        XCTAssertEqual(beta.rows.map(\.id), [expectedBetaID])
        for row in alpha.rows + beta.rows {
            assertVisibleValues(row, fixture)
        }

        // Grouped view keeps the same distinct widths; peer view keeps its own order/visibility/widths.
        let groupedWidths = try XCTUnwrap(fixture.grouped.configuration.docsFieldWidths)
        assertWidths(groupedWidths, fixture,
                     expected: [fixture.a.id: 196, fixture.b.id: 248, fixture.c.id: 304], "grouped")
        XCTAssertEqual(groupedWidths, fixture.primary.configuration.docsFieldWidths)
        XCTAssertEqual(fixture.grouped.configuration.filters, fixture.primary.configuration.filters)
        XCTAssertEqual(fixture.grouped.configuration.presentation.order,
                       [fixture.c.id, fixture.b.id, fixture.a.id])
        XCTAssertEqual(fixture.grouped.configuration.presentation.hidden, [fixture.b.id])

        XCTAssertEqual(fixture.peer.configuration.presentation.order,
                       [fixture.a.id, fixture.b.id, fixture.c.id])
        XCTAssertTrue(fixture.peer.configuration.presentation.hidden.isEmpty)
        XCTAssertTrue(fixture.peer.configuration.filters.isEmpty)
        let peerWidths = try XCTUnwrap(fixture.peer.configuration.docsFieldWidths)
        assertWidths(peerWidths, fixture,
                     expected: [fixture.a.id: 140, fixture.b.id: 160, fixture.c.id: 180], "peer")
        let peerResult = try CollectionViewEvaluator.evaluate(fixture.item, view: fixture.peer)
        XCTAssertEqual(peerResult.fields.map(\.id), [fixture.a.id, fixture.b.id, fixture.c.id])
        XCTAssertEqual(peerResult.count, 4)
        let peerGroup = try XCTUnwrap(peerResult.groups.first, "peer ungrouped view must return one group")
        XCTAssertNil(peerGroup.id)
        for row in peerGroup.rows {
            assertVisibleValues(row, fixture)
        }

        try assertProjectionAndStoredSchemaUnchanged(fixture)
    }
}
