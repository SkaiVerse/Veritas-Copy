import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class DocsStructureR73Tests: XCTestCase {
    func testR73ZeroHeightRowAndInvalidZoomRejectDropSafely() throws {
        let blocks = [TextBlock(kind: .page), TextBlock(depth: 1), TextBlock()]
        let body = "Container\nChild\nOutside"
        var note = VeritasDocument(title: "Drop", layoutMode: .textDocument, richBodyPlainText: body)
        note.textBlocks = blocks
        let index = TextBlockIndex(body, saved: blocks)
        let snapshot = TextBlockSnapshot(noteID: note.id, index: index, rich: NSAttributedString(string: body), caret: 0)
        let session = DocsBlockSession(snapshot, note: note, revision: 1, offset: 0)
        let flow = DocsPageFlow(index, route: DocsPageRoute())
        let zeroFrames = [
            CGRect(x: 0, y: 10, width: 320, height: 0),
            CGRect(x: 0, y: 10, width: 320, height: 24),
            CGRect(x: 0, y: 40, width: 320, height: 24),
        ]
        // DocsDirectLayout.init fails closed with TextBlockError.stale on degenerate row height or invalid zoom.
        XCTAssertThrowsError(try DocsDirectLayout(session: session, note: note, text: zeroFrames,
                                                  placements: [], tops: [:], zoom: 1.0, flow: flow))

        XCTAssertThrowsError(try DocsDirectLayout(session: session, note: note,
                                                  text: [CGRect(x: 0, y: 0, width: 320, height: 40),
                                                         CGRect(x: 0, y: 44, width: 320, height: 24),
                                                         CGRect(x: 0, y: 72, width: 320, height: 24)],
                                                  placements: [], tops: [:], zoom: 0, flow: flow))
    }

    func testR73DuplicateTitleThreeLevelRouteAndMovedParentReconcileByID() throws {
        let a = TextBlock(kind: .page, depth: 0)
        let b = TextBlock(kind: .page, depth: 1)
        let c = TextBlock(kind: .page, depth: 2)
        let sibling = TextBlock(kind: .page, depth: 0)
        let body = "Same\nSame\nSame\nSame"
        let original = TextBlockIndex(body, saved: [a, b, c, sibling])
        var route = DocsPageRoute()
        route.reveal(c.id, in: original, enter: true)
        XCTAssertEqual(route.path, [a.id, b.id, c.id])

        // Moving b+c under sibling preserves c's identity and updates ancestry without reporting lost page.
        let plan = try TextBlockPlan(original, first: b.id, action: .move(.inside(sibling.id)))
        let reindexed = TextBlockIndex(body, saved: plan.parts.map(\.block))
        let lost = route.reconcile(reindexed)
        XCTAssertFalse(lost)
        XCTAssertEqual(route.path, [sibling.id, b.id, c.id])
        XCTAssertEqual(route.current, c.id)
    }

    func testR73DuplicateSubtreeRemapsInternalLinksAndRetainsExternalURLs() throws {
        let noteID = UUID()
        let page = TextBlock(kind: .page, depth: 0)
        let child = TextBlock(depth: 1)
        let body = "Card\nGo"
        let index = TextBlockIndex(body, saved: [page, child])
        let internalURL = TextBlockAddress(noteID: noteID, blockID: page.id).url
        let externalURL = try XCTUnwrap(URL(string: "https://example.com/doc"))
        let rich = NSMutableAttributedString(string: body)
        rich.addAttribute(.link, value: internalURL, range: NSRange(location: 0, length: 4))
        rich.addAttribute(.link, value: externalURL, range: NSRange(location: 5, length: 2))

        let plan = try TextBlockPlan(index, first: page.id, action: .duplicate)
        let rendered = try plan.render(rich, noteID: noteID, linkKey: .link) { text, _ in
            NSAttributedString(string: text)
        }
        let copyPage = plan.parts[2].block
        XCTAssertNotEqual(copyPage.id, page.id)

        // Copied "Card" link points to copyPage.id, while copied "Go" retains externalURL.
        let ns = rendered.string as NSString
        let copyCardRange = ns.range(of: "Card", options: .backwards)
        let copyGoRange = ns.range(of: "Go", options: .backwards)
        let remapped = rendered.attribute(.link, at: copyCardRange.location, effectiveRange: nil) as? URL
        XCTAssertEqual(remapped, TextBlockAddress(noteID: noteID, blockID: copyPage.id).url)
        let keptExternal = rendered.attribute(.link, at: copyGoRange.location, effectiveRange: nil) as? URL
        XCTAssertEqual(keptExternal, externalURL)
    }
}
