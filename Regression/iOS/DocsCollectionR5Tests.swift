import XCTest
import Foundation
import DocumentModel
@testable import Veritas

final class DocsCollectionR5Tests: XCTestCase {
    @MainActor
    func testR5SuggestedViewNamesAvoidCaseInsensitiveCollisions() {
        XCTAssertEqual(DocsCollectionViewNaming.suggestedName(for: .table, existingNames: []), "New Table")
        XCTAssertEqual(DocsCollectionViewNaming.suggestedName(for: .gallery, existingNames: []), "New Gallery")
        XCTAssertEqual(DocsCollectionViewNaming.suggestedName(for: .kanban, existingNames: []), "New Kanban")

        XCTAssertEqual(
            DocsCollectionViewNaming.suggestedName(for: .gallery, existingNames: ["new gallery", "NEW GALLERY 2"]),
            "New Gallery 3"
        )
        XCTAssertEqual(
            DocsCollectionViewNaming.suggestedName(for: .table, existingNames: ["Table", "New Table", "New Table 3"]),
            "New Table 2"
        )
    }

    @MainActor
    func testR5DuplicateConflictChecksTrimmedCaseInsensitiveNames() {
        let v1 = CollectionSavedView(name: "Table", layout: .table)
        let v2 = CollectionSavedView(name: "Board", layout: .kanban)
        XCTAssertNotNil(DocsCollectionViewNaming.duplicateConflict("   ", existingViews: [v1, v2]))
        XCTAssertNotNil(DocsCollectionViewNaming.duplicateConflict(" table ", existingViews: [v1, v2]))
        XCTAssertNil(DocsCollectionViewNaming.duplicateConflict("Table", existingViews: [v1, v2], excluding: v1.id))
        XCTAssertNil(DocsCollectionViewNaming.duplicateConflict("Gallery", existingViews: [v1, v2]))
    }

    @MainActor
    func testR5PlacementLocalViewOrderDropsDeletedAndAppendsNewViews() {
        let id1 = UUID(), id2 = UUID(), id3 = UUID(), deleted = UUID()
        let options = [
            DocsCollectionViewOption(id: id1, name: "Table", layout: .table, isFavorite: false),
            DocsCollectionViewOption(id: id2, name: "Gallery", layout: .gallery, isFavorite: true),
            DocsCollectionViewOption(id: id3, name: "Kanban", layout: .kanban, isFavorite: false),
        ]
        // Reorder [id2, deleted, id1] -> drops deleted, appends new id3 at end.
        let ordered = DocsCollectionViewNaming.ordered(options, placementOrder: [id2, deleted, id1])
        XCTAssertEqual(ordered.map(\.id), [id2, id1, id3])

        // Normalized order matching default returns nil (keeps DocsPlacementStyle clean).
        XCTAssertNil(DocsCollectionViewNaming.normalizedOrder([id1, id2, id3], matching: [id1, id2, id3]))
        XCTAssertEqual(DocsCollectionViewNaming.normalizedOrder([id3, id1, id1, deleted], matching: [id1, id2, id3]), [id3, id1, id2])
    }

    @MainActor
    func testR5PlacementStyleRoundTripsViewOrderCalculationVisibilityAndTabs() throws {
        let id1 = UUID(), id2 = UUID()
        let style = DocsPlacementStyle(
            tintIndex: 2,
            borderStyle: .subtle,
            blockStyle: .tinted,
            viewOrder: [id2, id1],
            showCalculationRow: false,
            showViewTabs: true
        )
        XCTAssertFalse(style.isDefault)
        let data = try JSONEncoder().encode(style)
        let decoded = try JSONDecoder().decode(DocsPlacementStyle.self, from: data)
        XCTAssertEqual(decoded, style)
        XCTAssertFalse(DocsCollectionViewNaming.showsCalculationRow(decoded))
        XCTAssertTrue(DocsCollectionViewNaming.showsViewTabs(decoded))

        // Legacy placement style decodes cleanly with default footer ON and view tabs OFF.
        let legacy = try JSONDecoder().decode(DocsPlacementStyle.self, from: Data("{}".utf8))
        XCTAssertTrue(legacy.isDefault)
        XCTAssertTrue(DocsCollectionViewNaming.showsCalculationRow(legacy))
        XCTAssertFalse(DocsCollectionViewNaming.showsViewTabs(legacy))
    }

    @MainActor
    func testR5GallerySizingUsesActualAdaptiveColumnsAndTableHidesFooter() {
        // 3 medium cards in a wide 720 pt container fit on 1 row, not 2.
        let wide = DocsCollectionSizing.height(
            for: .large, layout: .gallery, rowCount: 3, columnWidth: 720, cardSize: .medium
        )
        let narrow = DocsCollectionSizing.height(
            for: .large, layout: .gallery, rowCount: 3, columnWidth: 320, cardSize: .medium
        )
        XCTAssertLessThan(wide, narrow)

        // Hiding calculation row trims exactly tableFooterHeight without changing saved rules.
        let withFooter = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 3, showFooter: true)
        let withoutFooter = DocsCollectionSizing.height(for: .large, layout: .table, rowCount: 3, showFooter: false)
        XCTAssertEqual(withFooter - withoutFooter, DocsCollectionSizing.tableFooterHeight)
        XCTAssertEqual(withFooter, 254)
    }

    @MainActor
    func testR5PlacementStyleRejectsDuplicateViewOrderIDs() {
        let dupID = UUID()
        let invalid = CollectionPlacement(.text(0), size: .large, docsStyle: DocsPlacementStyle(viewOrder: [dupID, dupID]))
        var doc = VeritasDocument(title: "Invalid", layoutMode: .textDocument)
        let ref = CollectionReference(collectionID: UUID(), viewID: UUID(), placement: invalid)
        XCTAssertThrowsError(try doc.setCollectionReferences([ref]))
    }
}
