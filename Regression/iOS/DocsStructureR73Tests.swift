import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class DocsStructureR73Tests: XCTestCase {
    func testFoldUsesTranslatedViewportWithoutInflatingToDocumentHeight() {
        let visible = CGRect(x: 0, y: 10000, width: 600, height: 700)
        let source = DocsFoldMotion.sourceRect(for: visible, shift: -4200)
        XCTAssertEqual(source.minY, 14200)
        XCTAssertEqual(source.height, visible.height)
        XCTAssertEqual(DocsFoldMotion.sourceRect(for: source, shift: 4200), visible)
    }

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

    func testEmptyTogglePromptUsesMeasuredChildAndNeverOverlaysTitleOrPeers() {
        let index = TextBlockIndex("Mango\n\nSibling", saved: [
            TextBlock(kind: .section), TextBlock(depth: 1), TextBlock()
        ])
        let lines = [0: CGRect(x: 63, y: 12, width: 180, height: 22),
                     1: CGRect(x: 63, y: 52, width: 180, height: 22)]
        func prompt(_ state: DocsToggleState, width: CGFloat = 243) -> CGRect? {
            DocsPageFlow.emptyPrompt(for: 0, state: state, in: index, firstLines: lines, columnWidth: width)
        }
        XCTAssertEqual(prompt(.empty(collapsed: false)), lines[1])
        XCTAssertNil(prompt(.empty(collapsed: true)))
        XCTAssertNil(prompt(.expanded(childCount: 1)))
        XCTAssertNil(prompt(.empty(collapsed: false), width: 60))
        let noChild = TextBlockIndex("A\nB", saved: [TextBlock(kind: .section), TextBlock()])
        XCTAssertNil(DocsPageFlow.emptyPrompt(for: 0, state: .empty(collapsed: false), in: noChild,
                                             firstLines: lines, columnWidth: 243))
    }

    func testHiddenMediaOwnerIsNeverATogglePlaceholder() {
        let rows = [TextBlock(kind: .section), TextBlock(depth: 1)]
        let index = TextBlockIndex("Section\n", saved: rows)
        let child = rows[1].id
        var file = VeritasDocument(layoutMode: .textDocument)
        file.docsFiles = [.init(assetFilename: "a.txt", displayName: "A", fileExtension: "txt",
                                byteCount: 1, blockID: child)]
        var link = VeritasDocument(layoutMode: .textDocument)
        link.docsLinkCards = [.init(urlString: "https://example.org", blockID: child)]
        var sketch = VeritasDocument(layoutMode: .textDocument)
        sketch.docsSketches = [.init(drawingFilename: "drawing.data", blockID: child)]
        for note in [file, link, sketch] {
            let occupied = DocsPageFlow.occupiedRows(in: index, offsets: [:], owners: DocsPageFlow.mediaOwners(note))
            XCTAssertEqual(occupied, Set([1]))
            XCTAssertFalse(DocsPageFlow.hasSingleEmptyPlaceholderChild(at: 0, in: index,
                                                                       text: "Section\n", anchoredRows: occupied))
            XCTAssertEqual(DocsPageFlow.toggleState(at: 0, in: index, text: "Section\n",
                                                     folded: [rows[0].id], anchoredRows: occupied),
                           .collapsed(hiddenCount: 1))
        }
        XCTAssertTrue(DocsPageFlow.occupiedRows(in: index, offsets: [:], owners: [UUID()]).isEmpty)
    }

    func testFoldingProtectsSpanningSelectionAndKeepsSiblingCaret() throws {
        let rows = [TextBlock(), TextBlock(kind: .section), TextBlock(depth: 1), TextBlock()]
        let index = TextBlockIndex("Before\nFruits\nApple 🌊\nTomato", saved: rows)
        let branch = try XCTUnwrap(DocsPageFlow.branchRange(for: rows[1].id, in: index))
        func overlaps(_ lo: Int, _ hi: Int) -> Bool {
            DocsPageFlow.intersects(branch, selection: NSRange(location: lo, length: hi - lo), in: index)
        }
        XCTAssertTrue(overlaps(1, index.starts[3] + 2))
        XCTAssertTrue(overlaps(index.starts[1], index.starts[2]))
        XCTAssertTrue(overlaps(index.starts[2], index.starts[2]))
        XCTAssertFalse(overlaps(index.starts[1], index.starts[1] + 2))
        XCTAssertFalse(overlaps(index.starts[3], index.starts[3]))
        XCTAssertFalse(DocsPageFlow.intersects(2..<2, selection: NSRange(location: 0, length: index.length), in: index))
        XCTAssertFalse(DocsPageFlow.intersects(branch, selection: NSRange(location: NSNotFound, length: 0), in: index))
    }

    func testPhase3ToggleStatesGuidesPlaceholderAndAtomicRemoval() throws {
        let empty = [TextBlock(kind: .section), TextBlock(depth: 1)]
        let emptyBody = "Toggle\n"
        let emptyIndex = TextBlockIndex(emptyBody, saved: empty)
        XCTAssertEqual(DocsPageFlow.toggleState(at: 0, in: emptyIndex, text: emptyBody as NSString, folded: []),
                       .empty(collapsed: false))
        XCTAssertEqual(DocsPageFlow.toggleState(at: 0, in: emptyIndex, text: emptyBody as NSString, folded: [empty[0].id]),
                       .empty(collapsed: true))
        XCTAssertTrue(DocsPageFlow.hasSingleEmptyPlaceholderChild(at: 0, in: emptyIndex, text: emptyBody as NSString, anchoredRows: []))
        XCTAssertFalse(DocsPageFlow.hasSingleEmptyPlaceholderChild(at: 0, in: emptyIndex, text: emptyBody as NSString, anchoredRows: [1]))
        XCTAssertEqual(DocsPageFlow.toggleState(at: 0, in: emptyIndex, text: emptyBody as NSString, folded: [], anchoredRows: [1]),
                       .expanded(childCount: 1))

        let populated = [TextBlock(kind: .section), TextBlock(depth: 1), TextBlock(depth: 1)]
        let populatedBody = "Fruits\nApple\nMango"
        let populatedIndex = TextBlockIndex(populatedBody, saved: populated)
        XCTAssertEqual(DocsPageFlow.toggleState(at: 0, in: populatedIndex, text: populatedBody as NSString, folded: []),
                       .expanded(childCount: 2))
        XCTAssertEqual(DocsPageFlow.toggleState(at: 0, in: populatedIndex, text: populatedBody as NSString, folded: [populated[0].id]),
                       .collapsed(hiddenCount: 2))
        XCTAssertFalse(DocsPageFlow.hasSingleEmptyPlaceholderChild(at: 0, in: populatedIndex, text: populatedBody as NSString, anchoredRows: []))

        let openFlow = DocsPageFlow(populatedIndex, route: DocsPageRoute())
        let firstLines: [Int: CGRect] = [0: CGRect(x: 21, y: 0, width: 200, height: 22)]
        let bottoms: [Int: CGFloat] = [0: 22, 1: 48, 2: 74]
        let guides = DocsPageFlow.sectionGuides(index: populatedIndex, flow: openFlow, folded: [],
                                                firstLines: firstLines, bottoms: bottoms, columnWidth: 360)
        XCTAssertEqual(guides.count, 1)
        XCTAssertEqual(guides[0].x, 10)
        XCTAssertEqual(guides[0].top, 24)
        XCTAssertEqual(guides[0].bottom, 72)

        var foldedRoute = DocsPageRoute()
        foldedRoute.folded.insert(populated[0].id)
        let closedFlow = DocsPageFlow(populatedIndex, route: foldedRoute)
        XCTAssertTrue(DocsPageFlow.sectionGuides(index: populatedIndex, flow: closedFlow, folded: foldedRoute.folded,
                                                 firstLines: firstLines, bottoms: bottoms, columnWidth: 360).isEmpty)

        // Atomic double-toggle-off removes only the blank placeholder while preserving TextBlockPlan.ungroup.
        let ungrouped = try TextBlockPlan(emptyIndex, first: empty[0].id, action: .ungroup)
        XCTAssertEqual(ungrouped.parts.count, 2)
        XCTAssertEqual(ungrouped.parts[1].block.depth, 0)
        let intermediate = TextBlockIndex("Toggle\n", saved: ungrouped.parts.map(\.block))
        let removed = try TextBlockPlan(intermediate, first: empty[1].id, action: .delete)
        XCTAssertEqual(removed.parts.map(\.block.id), [empty[0].id])
        XCTAssertEqual(removed.parts[0].block.kind, .paragraph)
    }

    @MainActor
    func testAuditFoldInterruptionStopsDisplayLinkAndKeepsText() {
        let text = "Fruits\nApple\nTomato"
        let toggle = TextBlock(kind: .section)
        let index = TextBlockIndex(text, saved: [toggle, TextBlock(depth: 1), TextBlock()])
        let storage = NSTextStorage(string: text, attributes: [.font: UIFont.systemFont(ofSize: 14)])
        let manager = DocsFlowManager()
        let container = NSTextContainer(size: CGSize(width: 320, height: 1000))
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        manager.ensureLayout(for: container)
        manager.prepareFold(toggle.id, index: index)
        storage.addAttribute(.font, value: UIFont.systemFont(ofSize: 36), range: index.range(1))
        manager.ensureLayout(for: container)
        manager.beginFoldAfterLayout()
        XCTAssertTrue(manager.isFolding)
        manager.endFold()
        manager.endFold()
        XCTAssertFalse(manager.isFolding)
        XCTAssertEqual(storage.string, text)
    }

    func testPhase3FoldPreservesNestedDisclosureAndMotionReversal() throws {
        XCTAssertEqual(DocsFoldMotion.remaining(delta: 80, fraction: 0), 80)
        XCTAssertEqual(DocsFoldMotion.remaining(delta: 80, fraction: 0.5), 40)
        XCTAssertEqual(DocsFoldMotion.remaining(delta: -40, fraction: 0.5), -20)
        XCTAssertEqual(DocsFoldMotion.remaining(delta: -40, fraction: 1.2), 0)
        let fruits = TextBlock(kind: .section, depth: 0)
        let apple = TextBlock(kind: .section, depth: 1)
        let red = TextBlock(depth: 2)
        let green = TextBlock(depth: 2)
        let mango = TextBlock(depth: 1)
        let vegetables = TextBlock(kind: .section, depth: 0)
        let tomato = TextBlock(depth: 1)
        let blocks = [fruits, apple, red, green, mango, vegetables, tomato]
        let body = "Fruits\nApple\nRed\nGreen\nMango\nVegetables\nTomato"
        let index = TextBlockIndex(body, saved: blocks)

        var folded = Set<UUID>()
        folded = DocsPageFlow.togglingFold(folded, id: apple.id)
        folded = DocsPageFlow.togglingFold(folded, id: fruits.id)
        XCTAssertTrue(folded.contains(apple.id))
        XCTAssertTrue(folded.contains(fruits.id))

        let branch = try XCTUnwrap(DocsPageFlow.branchRange(for: fruits.id, in: index))
        XCTAssertEqual(branch, 1..<5)
        XCTAssertFalse(branch.contains(6)) // Tomato remains outside Fruits' collapsing branch.

        folded = DocsPageFlow.togglingFold(folded, id: fruits.id)
        XCTAssertFalse(folded.contains(fruits.id))
        XCTAssertTrue(folded.contains(apple.id)) // Nested disclosure survives parent reopen.

        var route = DocsPageRoute()
        route.folded = folded
        let flow = DocsPageFlow(index, route: route)
        XCTAssertEqual(flow.visible, [0, 1, 4, 5, 6])

        var motion = DocsFoldMotion(isCollapsed: false)
        XCTAssertTrue(motion.showsChildren)
        motion.toggle(reduceMotion: false)
        XCTAssertEqual(motion.phase, .folding)
        XCTAssertFalse(motion.showsChildren)
        XCTAssertEqual(motion.angleDegrees, 0)
        motion.toggle(reduceMotion: false)
        XCTAssertEqual(motion.phase, .expanding)
        XCTAssertEqual(motion.angleDegrees, 90)
        motion.settle()
        XCTAssertEqual(motion.phase, .expanded)
        motion.toggle(reduceMotion: true)
        XCTAssertEqual(motion.phase, .collapsed)

        let moved = try TextBlockPlan(index, first: fruits.id, action: .move(.inside(vegetables.id)))
        XCTAssertEqual(moved.parts.map(\.block.id), [vegetables.id, tomato.id, fruits.id, apple.id, red.id, green.id, mango.id])
        XCTAssertEqual(moved.parts[2].block.depth, 1)
        XCTAssertEqual(moved.parts[4].block.depth, 3)
    }

    func testPhase4UnifiedPageEntryRouteCoversChildAndCellReturn() {
        let parentID = UUID()
        let childID = UUID()
        let tableID = UUID()
        let cellID = UUID()
        let collectionLinkID = UUID()
        let viewID = UUID()
        let childRoute = DocsPageEntryRoute.childPage(parentID: parentID, destinationID: childID, routePath: [parentID])
        XCTAssertEqual(childRoute.parentID, parentID)
        XCTAssertEqual(childRoute.destinationID, childID)
        XCTAssertEqual(childRoute.returningPath(), [parentID])
        XCTAssertEqual(childRoute.validatedParent(of: childID, current: [parentID, childID]), [parentID])
        XCTAssertNil(childRoute.validatedParent(of: childID, current: [UUID(), childID]))
        XCTAssertNil(childRoute.validatedParent(of: UUID(), current: [parentID, childID]))

        let cellOrigin = DocsCellOrigin(table: tableID, cell: cellID, path: [parentID])
        let cellRoute = cellOrigin.entryRoute(destination: childID)
        XCTAssertEqual(cellRoute.sourceTableID, tableID)
        XCTAssertEqual(cellRoute.sourceCellID, cellID)
        XCTAssertEqual(cellRoute.returningPath(), [parentID])

        let recordRoute = DocsPageEntryRoute.recordPage(parentID: parentID, destinationID: childID,
                                                        sourceBlockID: parentID, collectionLinkID: collectionLinkID,
                                                        viewID: viewID, routePath: [parentID])
        XCTAssertEqual(recordRoute.sourceCollectionLinkID, collectionLinkID)
        XCTAssertEqual(recordRoute.sourceViewID, viewID)
        XCTAssertEqual(recordRoute.returningPath(), [parentID])
    }
}
