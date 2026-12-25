import XCTest
import SwiftUI
import DocumentModel
@testable import Veritas

final class DocsParityTests: XCTestCase {
    func testDynamicTitleScalingMatchesCraftCharacterTiers() {
        let shortTitle = "Quarterly Plan"
        let mediumTitle = String(repeating: "a", count: 65)
        let longTitle = String(repeating: "b", count: 120)

        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: shortTitle, compact: false), 40)
        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: mediumTitle, compact: false), 30)
        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: longTitle, compact: false), 24)

        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: shortTitle, compact: true), 32)
        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: mediumTitle, compact: true), 26)
        XCTAssertEqual(DocsPageLayout.dynamicTitleFontSize(for: longTitle, compact: true), 21)
    }

    func testDynamicTitleWeightStepsDownForLongTitles() {
        XCTAssertEqual(DocsPageLayout.dynamicTitleWeight(for: "Short"), .bold)
        XCTAssertEqual(DocsPageLayout.dynamicTitleWeight(for: String(repeating: "x", count: 60)), .semibold)
        XCTAssertEqual(DocsPageLayout.dynamicTitleWeight(for: String(repeating: "y", count: 110)), .medium)
    }

    func testDynamicTitleBoundaryValuesStayMonotonic() {
        let at50 = DocsPageLayout.dynamicTitleFontSize(for: String(repeating: "a", count: 50), compact: false)
        let at51 = DocsPageLayout.dynamicTitleFontSize(for: String(repeating: "a", count: 51), compact: false)
        let at100 = DocsPageLayout.dynamicTitleFontSize(for: String(repeating: "a", count: 100), compact: false)
        let at101 = DocsPageLayout.dynamicTitleFontSize(for: String(repeating: "a", count: 101), compact: false)
        XCTAssertGreaterThan(at50, at51)
        XCTAssertEqual(at51, at100)
        XCTAssertGreaterThan(at100, at101)
    }

    func testMarginBoundImageDraftLocksHorizontalOffsetAndPreservesClassic() {
        let noteID = UUID()
        let img = VeritasImageObject(
            assetFilename: "photo.png",
            rect: RectD(x: 42, y: 100, width: 300, height: 200)
        )
        var modern = DocsImageDraft(note: noteID, image: img, resize: false, startY: 100, marginBound: true)
        modern.update(CGSize(width: 120, height: 60), width: 600)
        XCTAssertEqual(modern.rect.x, 0)
        XCTAssertEqual(modern.rect.y, 160)

        var modernResize = DocsImageDraft(note: noteID, image: img, resize: true, startY: 100, marginBound: true)
        modernResize.update(CGSize(width: 80, height: 0), width: 600)
        XCTAssertEqual(modernResize.rect.x, 0)
        XCTAssertEqual(modernResize.rect.width, 380)

        var classic = DocsImageDraft(note: noteID, image: img, resize: false, startY: 100, marginBound: false)
        classic.update(CGSize(width: 120, height: 60), width: 600)
        XCTAssertEqual(classic.rect.x, 162)
        XCTAssertEqual(classic.rect.y, 160)
    }

    func testDocsMediaFlowOrderInterleavesByBlockAndTimestamp() {
        let b0 = UUID()
        let b1 = UUID()
        let t0 = Date(timeIntervalSince1970: 100)
        let t1 = Date(timeIntervalSince1970: 200)
        let t2 = Date(timeIntervalSince1970: 300)
        let link = DocsRichLinkCard(urlString: "https://example.com", blockID: b0, addedAt: t0)
        let file = DocsFileAttachment(assetFilename: "a.pdf", displayName: "A.pdf", fileExtension: "pdf", byteCount: 10, addedAt: t1, blockID: b1)
        let sketch = DocsSketchObject(title: "S", drawingFilename: "s.pkdrawing", createdAt: t2, blockID: b0)
        let unanchored = DocsFileAttachment(assetFilename: "u.pdf", displayName: "U.pdf", fileExtension: "pdf", byteCount: 10, addedAt: t0, blockID: nil)

        let ordered = DocsMediaFlowOrder.sorted(
            files: [file, unanchored],
            links: [link],
            sketches: [sketch],
            blockOrder: [b0: 0, b1: 1]
        )
        XCTAssertEqual(ordered.map(\.id), [
            "link-\(link.id.uuidString)",
            "sketch-\(sketch.id.uuidString)",
            "file-\(file.id.uuidString)",
            "file-\(unanchored.id.uuidString)"
        ])
    }
}
