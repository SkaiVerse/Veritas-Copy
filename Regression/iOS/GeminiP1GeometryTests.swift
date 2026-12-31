import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class GeminiP1GeometryTests: XCTestCase {
    @MainActor
    func testB01IndentedRowBandStaysInsideNarrowPane() throws {
        let row = CGRect(x: 42, y: 100, width: 558, height: 30)
        for zoom in [CGFloat(0.5), 1.0, 2.0] {
            let band = try XCTUnwrap(
                DocsActiveRowGeometry.band(for: row, paneWidth: 500, columnWidth: 600, zoom: zoom, sidebarInset: 0)
            )
            XCTAssertEqual(band.rect.minX, 42)
            XCTAssertLessThanOrEqual(band.rect.maxX, 600)
            // The row and handle are in document coordinates. Pane width is in screen points.
            let visibleRight = min(row.maxX * zoom, 500)
            XCTAssertEqual(band.hitFrame.maxX * zoom, visibleRight, accuracy: 0.01)
            XCTAssertGreaterThanOrEqual(band.hitFrame.minX, 42 - 0.01)
            XCTAssertEqual(band.hitFrame.width * zoom, 44, accuracy: 0.01)
            XCTAssertEqual(band.iconCenter.x * zoom, visibleRight - 18, accuracy: 0.01)
            XCTAssertGreaterThanOrEqual(band.iconCenter.x, 42 - 0.01)
            XCTAssertTrue(band.hitFrame.contains(band.iconCenter))
        }

        let withSidebar = try XCTUnwrap(
            DocsActiveRowGeometry.band(for: row, paneWidth: 620, columnWidth: 600, zoom: 1.0, sidebarInset: 120)
        )
        XCTAssertLessThanOrEqual(withSidebar.hitFrame.maxX, 500 + 0.01)
        XCTAssertLessThanOrEqual(withSidebar.iconCenter.x, 500 + 0.01)

        XCTAssertNil(DocsActiveRowGeometry.band(for: row, paneWidth: 30, columnWidth: 600, zoom: 1.0))
        XCTAssertNil(DocsActiveRowGeometry.band(for: row, paneWidth: .nan, columnWidth: 600, zoom: 1.0))
    }

    @MainActor
    func testB01CardAndFallbackItemPreserveIndentAndRejectZeroHeightBox() throws {
        let sec0 = TextBlock(kind: .section, depth: 0)
        let sec1 = TextBlock(kind: .section, depth: 1)
        let block = TextBlock(kind: .paragraph, depth: 2)
        let body = "Root\nBranch\nIndented"
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: body)
        note.textBlocks = [sec0, sec1, block]
        let index = TextBlockIndex(body, saved: [sec0, sec1, block])
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: NSAttributedString(string: body), caret: 0)
        let session = DocsBlockSession(snapshot, note: note, revision: 1, offset: index.starts[2])
        let textFrames = [
            CGRect(x: 0, y: 0, width: 600, height: 24),
            CGRect(x: 21, y: 36, width: 579, height: 24),
            CGRect(x: 42, y: 80, width: 558, height: 24)
        ]

        let cardID = UUID()
        let cardSpec = TextDocAnchoredObject(id: cardID, charIndex: -1, height: 64, gap: 0, mediaOwner: block.id)
        let withCard = try DocsDirectLayout(
            session: session,
            note: note,
            text: textFrames,
            placements: [cardSpec],
            tops: [cardID: 120],
            zoom: 1,
            columnWidth: 600
        )
        XCTAssertEqual(withCard.rows[2].rect.minX, 42)
        XCTAssertEqual(withCard.rows[2].rect.maxX, 600)
        XCTAssertEqual(withCard.rows[2].rect.maxY, 184)

        let itemID = UUID()
        let fallbackSpec = TextDocAnchoredObject(id: itemID, charIndex: index.starts[2], height: 90, gap: 8, horizontalFrame: nil)
        let withFallback = try DocsDirectLayout(
            session: session,
            note: note,
            text: textFrames,
            placements: [fallbackSpec],
            tops: [itemID: 120],
            zoom: 1,
            columnWidth: 600
        )
        XCTAssertEqual(withFallback.rows[3].rect.minX, 42)
        XCTAssertEqual(withFallback.rows[3].rect.maxX, 600)

        let zeroID = UUID()
        let zeroSpec = TextDocAnchoredObject(
            id: zeroID,
            charIndex: index.starts[2],
            height: 0,
            gap: 8,
            horizontalFrame: CGRect(x: 42, y: 0, width: 220, height: 0)
        )
        XCTAssertThrowsError(try DocsDirectLayout(
            session: session,
            note: note,
            text: textFrames,
            placements: [zeroSpec],
            tops: [zeroID: 120],
            zoom: 1,
            columnWidth: 600
        ))
    }

    @MainActor
    func testB01AllPageCardShapesRespectIndentAndColumnMaxX() throws {
        let view = UITextView(frame: CGRect(x: 0, y: 0, width: 600, height: 500))
        view.isScrollEnabled = true
        view.textContainerInset = UIEdgeInsets(top: 16, left: 0, bottom: 0, right: 0)
        view.text = "Root\nBranch\n"
        view.layoutIfNeeded()

        func makeCard(_ shape: TextPageCard.Shape) -> TextPageCard {
            var card = TextPageCard()
            card.shape = shape
            return card
        }
        let shapes: [TextPageCard?] = [
            nil,
            makeCard(.small),
            makeCard(.tile),
            makeCard(.tall),
            makeCard(.wide),
            makeCard(.banner)
        ]
        for card in shapes {
            var rows = [TextBlock(kind: .section), TextBlock(kind: .section, depth: 1), TextBlock(kind: .page, depth: 2)]
            rows[2].card = card
            let index = TextBlockIndex(view.text, saved: rows)
            let flow = DocsPageFlow(index, route: DocsPageRoute())
            for width in [CGFloat(600), 240, 70] {
                view.contentOffset.y = 0
                let baseRect = try DocsDirectLayout.measure(view, index: index, width: width, flow: flow)[2]
                view.contentOffset.y = 40
                let rect = try DocsDirectLayout.measure(view, index: index, width: width, flow: flow)[2]
                let expectedLeft = min(42, max(0, width - 44))
                let available = max(0, width - expectedLeft)
                XCTAssertEqual(rect.minX, expectedLeft)
                XCTAssertLessThanOrEqual(rect.maxX, width + 0.01)
                let expectedWidth = card?.wide == false ? min(252, available) : available
                XCTAssertEqual(rect.width, expectedWidth)
                XCTAssertEqual(rect.height, (card?.rowHeight ?? 56) - 4)
                XCTAssertTrue(rect.minY.isFinite)
                XCTAssertEqual(rect.minY, baseRect.minY - 40, accuracy: 0.01)
            }
        }
    }

    @MainActor
    func testB02TrackingGuardsNonFiniteAndNonPositiveZoom() {
        var tracking = DocsBlockPull.Tracking()
        XCTAssertTrue(tracking.update(CGPoint(x: 40, y: 0), zoom: 1))
        XCTAssertFalse(tracking.update(CGPoint(x: CGFloat.nan, y: 0), zoom: 1))
        XCTAssertTrue(tracking.update(CGPoint(x: -40, y: 0), zoom: 1))
        XCTAssertFalse(tracking.update(CGPoint(x: -40, y: CGFloat.infinity), zoom: 1))
        XCTAssertTrue(tracking.update(CGPoint(x: 40, y: 0), zoom: 1))
        XCTAssertFalse(tracking.update(CGPoint(x: 40, y: 0), zoom: 0))
        XCTAssertFalse(tracking.update(CGPoint(x: 40, y: 0), zoom: -1))
    }

    func testB02SettleAcceptsSubpixelPresentationFrameAndRejectsMismatchedRow() {
        let row = CGRect(x: 42.333, y: 80.5, width: 557.667, height: 41.333)
        for right in [false, true] {
            let edge = CGRect(x: right ? row.maxX : row.minX, y: row.minY, width: 0, height: row.height)
            let presentedWidth: CGFloat = 200
            let presented = CGRect(
                x: right ? row.maxX - presentedWidth + 0.001 : row.minX + 0.001,
                y: row.minY + 0.001,
                width: presentedWidth,
                height: row.height - 0.002
            )
            let settled = DocsBlockPull.settle(row: row, fromRight: right, removing: false, committed: true,
                                               presented: presented, current: row)
            XCTAssertEqual(settled.start, presented)
            XCTAssertEqual(settled.end, row)

            let mismatched = CGRect(x: presented.minX, y: row.minY + 8, width: presentedWidth, height: row.height)
            let rejected = DocsBlockPull.settle(row: row, fromRight: right, removing: false, committed: true,
                                                presented: mismatched, current: row)
            XCTAssertEqual(rejected.start, edge)
        }
    }

    @MainActor
    func testB02PullFeedbackHandlesNegativeToPositiveReversalAndWindowEnd() throws {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
        let host = UIView(frame: window.bounds)
        window.addSubview(host)
        window.isHidden = false
        defer { window.isHidden = true }

        let row = CGRect(x: 42, y: 42, width: 315, height: 72)
        let feedback = DocsPullFeedback()
        for removing in [false, true] {
            for x: CGFloat in [-10, -18, 0, 18, 36] {
                feedback.show(in: host, row: row, x: x, zoom: 1, removing: removing)
                XCTAssertEqual(host.subviews.count, 1)
                let band = try XCTUnwrap(host.subviews.first)
                XCTAssertFalse(band.isUserInteractionEnabled)
                let expected = UIAccessibility.isReduceMotionEnabled && x != 0
                    ? row : DocsBlockPull.band(row, x: x, zoom: 1)
                XCTAssertEqual(band.frame, expected)
            }
            feedback.end(committed: !removing)
            // Interrupting an in-flight settle with a fresh show leaves exactly one live band.
            feedback.show(in: host, row: row, x: 18, zoom: 1, removing: false)
            XCTAssertEqual(host.subviews.count, 1)
            feedback.end(committed: false)
        }
    }

    @MainActor
    func testB03SolePhotoPairsAndExcludesCardOwningTargetAndClampsLeftBar() throws {
        let b0 = TextBlock(kind: .paragraph, depth: 0)
        let b1 = TextBlock(kind: .paragraph, depth: 0)
        let b2 = TextBlock(kind: .paragraph, depth: 0)
        let body = "\n\n"
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: body)
        note.textBlocks = [b0, b1, b2]
        let index = TextBlockIndex(body, saved: [b0, b1, b2])
        let imgA = VeritasImageObject(assetFilename: "a.png", rect: RectD(x: 0, y: 0, width: 160, height: 90),
                                      placement: .anchored, anchorCharIndex: index.starts[0])
        let imgB = VeritasImageObject(assetFilename: "b.png", rect: RectD(x: 0, y: 0, width: 160, height: 90),
                                      placement: .anchored, anchorCharIndex: index.starts[1])
        let imgC = VeritasImageObject(assetFilename: "c.png", rect: RectD(x: 0, y: 0, width: 160, height: 90),
                                      placement: .anchored, anchorCharIndex: index.starts[2])
        note.images = [imgA, imgB, imgC]
        let cardID = UUID()
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: NSAttributedString(string: body), caret: 0)
        let session = DocsBlockSession(snapshot, note: note, revision: 1, offset: 0)
        let frames = [
            CGRect(x: 0, y: 0, width: 320, height: 24),
            CGRect(x: 0, y: 120, width: 320, height: 24),
            CGRect(x: 0, y: 240, width: 320, height: 24),
        ]
        let placements = [
            TextDocAnchoredObject(id: imgA.id, charIndex: index.starts[0], height: 90, gap: 8,
                                  horizontalFrame: CGRect(x: 0, y: 0, width: 320, height: 90)),
            TextDocAnchoredObject(id: imgB.id, charIndex: index.starts[1], height: 90, gap: 8,
                                  horizontalFrame: CGRect(x: 0, y: 0, width: 320, height: 90)),
            TextDocAnchoredObject(id: imgC.id, charIndex: index.starts[2], height: 90, gap: 8,
                                  horizontalFrame: CGRect(x: 0, y: 0, width: 320, height: 90)),
            TextDocAnchoredObject(id: cardID, charIndex: -1, height: 60, gap: 0, mediaOwner: b2.id),
        ]
        let layout = try DocsDirectLayout(
            session: session,
            note: note,
            text: frames,
            placements: placements,
            tops: [imgA.id: 0, imgB.id: 120, imgC.id: 340, cardID: 270],
            zoom: 1,
            columnWidth: 320
        )
        let pickA = layout.pick([b0.id])
        XCTAssertEqual(layout.soleImageID(for: pickA), imgA.id)
        let leadingDrop = try XCTUnwrap(layout.drop(CGPoint(x: 8, y: 160), pick: pickA))
        XCTAssertEqual(leadingDrop.beside, .init(target: imgB.id, trailing: false))
        XCTAssertGreaterThanOrEqual(leadingDrop.rect.minX, 0)

        // Probe the card area owned by b2 (above imgC's row at y=340) so nearest selects b2 and suppresses beside.
        let cardOwnerDrop = try XCTUnwrap(layout.drop(CGPoint(x: 8, y: 280), pick: pickA))
        XCTAssertNil(cardOwnerDrop.beside)
        XCTAssertNil(layout.soleImageID(for: layout.pick([b2.id])))
    }

    @MainActor
    func testB03NearestPrefersHorizontallyClosestSiblingInGap() throws {
        let p = TextBlock(kind: .paragraph, depth: 0)
        let body = ""
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: body)
        note.textBlocks = [p]
        let index = TextBlockIndex(body, saved: [p])
        let img1 = VeritasImageObject(assetFilename: "1.png", rect: RectD(x: 0, y: 0, width: 294, height: 150),
                                      placement: .anchored, anchorCharIndex: 0)
        let img2 = VeritasImageObject(assetFilename: "2.png", rect: RectD(x: 306, y: 0, width: 294, height: 150),
                                      placement: .anchored, anchorCharIndex: 0)
        note.images = [img1, img2]
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: NSAttributedString(string: body), caret: 0)
        let session = DocsBlockSession(snapshot, note: note, revision: 1, offset: 0)
        let placements = [
            TextDocAnchoredObject(id: img1.id, charIndex: 0, height: 150, gap: 8,
                                  horizontalFrame: CGRect(x: 0, y: 0, width: 294, height: 150)),
            TextDocAnchoredObject(id: img2.id, charIndex: 0, height: 150, gap: 8,
                                  horizontalFrame: CGRect(x: 306, y: 0, width: 294, height: 150)),
        ]
        let layout = try DocsDirectLayout(
            session: session,
            note: note,
            text: [CGRect(x: 0, y: 0, width: 600, height: 24)],
            placements: placements,
            tops: [img1.id: 100, img2.id: 100],
            zoom: 1,
            columnWidth: 600
        )
        let leftHit = try XCTUnwrap(layout.sweepRow(at: CGPoint(x: 80, y: 92)))
        let rightHit = try XCTUnwrap(layout.sweepRow(at: CGPoint(x: 450, y: 92)))
        XCTAssertEqual(layout.rows[leftHit].id, img1.id)
        XCTAssertEqual(layout.rows[rightHit].id, img2.id)
    }

    @MainActor
    func testB03SweepRowStaysContinuousAcrossCompactTileGutter() throws {
        var tile = TextBlock(kind: .page, depth: 0)
        tile.card = TextPageCard()
        let b0 = TextBlock(kind: .paragraph, depth: 0)
        let b2 = TextBlock(kind: .paragraph, depth: 0)
        let body = "Top\nCard\nBottom"
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: body)
        note.textBlocks = [b0, tile, b2]
        let index = TextBlockIndex(body, saved: [b0, tile, b2])
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: NSAttributedString(string: body), caret: 0)
        let session = DocsBlockSession(snapshot, note: note, revision: 1, offset: 0)
        let flow = DocsPageFlow(index, route: DocsPageRoute())
        let frames = [
            CGRect(x: 0, y: 0, width: 600, height: 30),
            CGRect(x: 0, y: 42, width: 252, height: 186),
            CGRect(x: 0, y: 240, width: 600, height: 30),
        ]
        let layout = try DocsDirectLayout(
            session: session,
            note: note,
            text: frames,
            placements: [],
            tops: [:],
            zoom: 1,
            flow: flow,
            columnWidth: 600
        )
        let hit = try XCTUnwrap(layout.sweepRow(at: CGPoint(x: 580, y: 120)))
        XCTAssertEqual(layout.rows[hit].id, tile.id)
    }
}
