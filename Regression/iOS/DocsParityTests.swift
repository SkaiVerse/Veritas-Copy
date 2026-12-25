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

    func testInspectorIndexesSketchesAndReportsFindTruncation() {
        let repeated = Array(repeating: "needle", count: 251).joined(separator: " ")
        var doc = VeritasDocument(title: "Big", layoutMode: .textDocument, richBodyPlainText: repeated)
        let sketch = DocsSketchObject(title: "Architecture Sketch", drawingFilename: "s.pkdrawing")
        doc.docsSketches = [sketch]

        let attachments = DocsInspectorProjection.attachments(document: doc, snapshot: nil)
        XCTAssertTrue(attachments.contains { $0.kind == .sketch && $0.objectID == sketch.id && $0.title == "Architecture Sketch" })

        let limited = DocsInspectorProjection.findWithLimit(query: "needle", document: doc, snapshot: nil, attachments: attachments, limit: 250)
        XCTAssertEqual(limited.hits.count, 250)
        XCTAssertTrue(limited.isTruncated)

        let expanded = DocsInspectorProjection.findWithLimit(query: "needle", document: doc, snapshot: nil, attachments: attachments, limit: 500)
        XCTAssertEqual(expanded.hits.count, 251)
        XCTAssertFalse(expanded.isTruncated)
    }

    func testImageMarkupCanonicalCanvasDimensionsRoundTrip() throws {
        var img = VeritasImageObject(assetFilename: "p.png", rect: RectD(x: 0, y: 0, width: 320, height: 240))
        img.markupFilename = "m.pkdrawing"
        img.markupCanvasWidth = 640
        img.markupCanvasHeight = 480
        let data = try JSONEncoder().encode(img)
        let decoded = try JSONDecoder().decode(VeritasImageObject.self, from: data)
        XCTAssertEqual(decoded.markupCanvasWidth, 640)
        XCTAssertEqual(decoded.markupCanvasHeight, 480)
    }

    func testViewReferenceInspectorReportMarksUnreadableNotesIncomplete() {
        let complete = DocsViewReferenceInspector.Report(placements: 2, notes: 1, unreadableNotes: 0)
        XCTAssertFalse(complete.isIncomplete)
        let incomplete = DocsViewReferenceInspector.Report(placements: 2, notes: 1, unreadableNotes: 1)
        XCTAssertTrue(incomplete.isIncomplete)
    }
}
