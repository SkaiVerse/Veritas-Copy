import XCTest
import DocumentModel

final class VeritasPageLayoutTests: XCTestCase {
    func testZeroGapPageGeometry() {
        let pages = [
            VeritasPage(index: 0, width: 612, height: 792),
            VeritasPage(index: 1, width: 612, height: 792),
            VeritasPage(index: 2, width: 612, height: 400)
        ]

        XCTAssertEqual(VeritasPageLayout.gap, 0.0)
        XCTAssertEqual(VeritasPageLayout.pageTopY(pages: pages, index: 0), 0.0)
        XCTAssertEqual(VeritasPageLayout.pageTopY(pages: pages, index: 1), 792.0)
        XCTAssertEqual(VeritasPageLayout.pageTopY(pages: pages, index: 2), 1584.0)
        XCTAssertEqual(VeritasPageLayout.contentHeight(pages: pages), 1984.0)

        // Pages now sit edge-to-edge: page 1 starts exactly where page 0 ends.
        XCTAssertEqual(VeritasPageLayout.pageRect(pages: pages, index: 1).y, 792.0)
        XCTAssertEqual(VeritasPageLayout.pageIndex(pages: pages, atY: 792.0), 1)
        XCTAssertEqual(VeritasPageLayout.pageIndex(pages: pages, atY: 791.9), 0)
    }

    func testVerticalOffsetClampKeepsPageOnScreen() {
        // 1000 pt viewport, 2000 pt content, 40% overscroll => [-1400, 400].
        let upper = VeritasPageLayout.clampedVerticalOffset(
            5000,
            contentHeight: 2000,
            zoom: 1,
            viewportHeight: 1000
        )
        XCTAssertEqual(upper, 400, accuracy: 0.001)

        let lower = VeritasPageLayout.clampedVerticalOffset(
            -5000,
            contentHeight: 2000,
            zoom: 1,
            viewportHeight: 1000
        )
        XCTAssertEqual(lower, -1400, accuracy: 0.001)

        // In-range offsets are untouched.
        XCTAssertEqual(
            VeritasPageLayout.clampedVerticalOffset(-300, contentHeight: 2000, zoom: 1, viewportHeight: 1000),
            -300,
            accuracy: 0.001
        )
    }

    func testLegacyPageGapMigrationShiftsContentAndIsIdempotent() throws {
        let legacyGap = VeritasPageLayout.legacyGap
        XCTAssertGreaterThan(legacyGap, 0)

        // Page 1's top in the legacy layout was page0.height + gap.
        let legacyTop = 792.0 + legacyGap
        let segment = CubicInkSegment(
            p0: Vec2(100, legacyTop + 100),
            cp1: Vec2(110, legacyTop + 100),
            cp2: Vec2(120, legacyTop + 100),
            p1: Vec2(130, legacyTop + 100),
            width0: 2,
            width1: 2
        )
        let stroke = InkStroke(pageIndex: 1, segments: [segment])

        // A file written by the old build has no pageLayoutVersion key, so nil
        // is encoded (omitted) and decoding must trigger the migration.
        let document = VeritasDocument(
            pages: [
                VeritasPage(index: 0, width: 612, height: 792),
                VeritasPage(index: 1, width: 612, height: 792)
            ],
            strokes: [stroke],
            pageLayoutVersion: nil
        )

        let encoded = try JSONEncoder().encode(document)
        let migrated = try JSONDecoder().decode(VeritasDocument.self, from: encoded)

        XCTAssertEqual(migrated.pageLayoutVersion ?? -1, VeritasPageLayout.currentSchemaVersion)
        let migratedY = try XCTUnwrap(migrated.strokes.first?.segments.first?.p0.y)
        XCTAssertEqual(migratedY, 792.0 + 100.0, accuracy: 0.001)

        // Re-encoding and decoding again must not shift twice.
        let reEncoded = try JSONEncoder().encode(migrated)
        let reloaded = try JSONDecoder().decode(VeritasDocument.self, from: reEncoded)
        let reloadedY = try XCTUnwrap(reloaded.strokes.first?.segments.first?.p0.y)
        XCTAssertEqual(reloadedY, migratedY, accuracy: 0.001)
    }
}