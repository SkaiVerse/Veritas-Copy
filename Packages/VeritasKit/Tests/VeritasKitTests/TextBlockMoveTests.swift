import Foundation
import XCTest
import DocumentModel

final class TextBlockMoveTests: XCTestCase {
    private let text = "A\r\nPage\n😀\nBreak\nTail\n"
    private let blocks = [TextBlock(), TextBlock(kind: .page), TextBlock(depth: 1),
                          TextBlock(depth: 1, content: .pageBreak), TextBlock(), TextBlock()]

    private func render(_ plan: TextBlockPlan) throws -> NSAttributedString {
        let rich = NSMutableAttributedString(string: text)
        rich.addAttribute(.init("example"), value: "retained", range: plan.original.range(2))
        return try plan.render(rich) { value, _ in NSAttributedString(string: value) }
    }

    func testSiblingRangeInEitherDirection() throws {
        let index = TextBlockIndex(text, saved: blocks)
        let range = try TextBlockSelection(index, from: 4, to: 1)
        XCTAssertEqual(range.range, 1..<5)
        XCTAssertEqual(range.count, 2)
        XCTAssertEqual(range, try TextBlockSelection(index, from: 1, to: 4))
        XCTAssertThrowsError(try TextBlockSelection(index, from: 0, to: 2))
        XCTAssertThrowsError(try TextBlockSelection(index, from: -1, to: 3))
        let split = TextBlockIndex("A\nB\nC\nD", saved: [TextBlock(kind: .section), TextBlock(depth: 1),
                                                         TextBlock(kind: .page), TextBlock(depth: 1)])
        XCTAssertThrowsError(try TextBlockSelection(split, from: 1, to: 3))
    }

    func testBeforeAfterAndInsideUseOriginalCoordinates() throws {
        let index = TextBlockIndex(text, saved: blocks)
        let before = try TextBlockPlan(index, first: blocks[1].id, through: blocks[4].id, action: .move(.before(blocks[0].id)))
        let rich = try render(before)
        XCTAssertEqual(rich.string, "Page\n😀\nBreak\nTail\nA\r\n")
        XCTAssertEqual(rich.attribute(.init("example"), at: 5, effectiveRange: nil) as? String, "retained")
        XCTAssertEqual(before.parts.map(\.block), [blocks[1], blocks[2], blocks[3], blocks[4], blocks[0], blocks[5]])
        let after = try TextBlockPlan(index, first: blocks[0].id, action: .move(.after(blocks[1].id)))
        XCTAssertEqual(try render(after).string, "Page\n😀\nBreak\nA\r\nTail\n")
        let inside = try TextBlockPlan(index, first: blocks[4].id, action: .move(.inside(blocks[1].id)))
        XCTAssertEqual(try render(inside).string, text)
        XCTAssertEqual(inside.parts[4].block.depth, 1)
        let out = try TextBlockPlan(index, first: blocks[2].id, action: .move(.documentEnd))
        XCTAssertEqual(out.parts.last?.block.id, blocks[2].id)
        XCTAssertEqual(out.parts.last?.block.depth, 0)
        XCTAssertEqual(try render(out).string, "A\r\nPage\nBreak\nTail\n\n😀")
    }

    func testRejectOwnSubtreeNoOpAndStaleTarget() {
        let index = TextBlockIndex(text, saved: blocks)
        let invalid: [TextBlockDestination] = [.before(blocks[1].id), .after(blocks[2].id),
            .inside(blocks[0].id), .before(blocks[4].id), .inside(blocks[1].id), .after(UUID())]
        for target in invalid {
            XCTAssertThrowsError(try TextBlockPlan(index, first: blocks[1].id, action: .move(target)))
        }
    }

    func testDeleteRemovesOwnedPlacementsAndRejectsLocks() throws {
        let index = TextBlockIndex(text, saved: blocks)
        let plan = try TextBlockPlan(index, first: blocks[1].id, action: .delete)
        let output = try render(plan).string
        XCTAssertEqual(output, "A\r\nTail\n")
        XCTAssertEqual(plan.destinationID, blocks[4].id)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: text)
        note.textBlocks = blocks
        let rect = RectD(x: 0, y: 0, width: 240, height: 140)
        let anchor = index.starts[2]
        note.images = [.init(assetFilename: "x.png", rect: rect, placement: .anchored, anchorCharIndex: anchor),
                       .init(assetFilename: "free.png", rect: rect)]
        note.tables = [.init(rect: rect, placement: .anchored, anchorCharIndex: anchor),
                       .init(rect: rect, placement: .anchored, anchorCharIndex: index.starts[4] + 1)]
        let shared = UUID()
        try note.setCollectionReferences([.init(collectionID: shared, viewID: UUID(), placement: .init(.text(anchor))),
                                          .init(collectionID: shared, viewID: UUID(), placement: .init(.text(index.starts[4])))])
        note.tables[0].isLocked = true
        XCTAssertThrowsError(try plan.applying(to: note, rendered: output))
        note.tables[0].isLocked = false
        note.images[0].isLocked = true
        XCTAssertThrowsError(try plan.applying(to: note, rendered: output))
        note.images[0].isLocked = false
        let result = try plan.applying(to: note, rendered: output)
        XCTAssertEqual(result.images, [note.images[1]])
        XCTAssertEqual(result.tables.map(\.id), [note.tables[1].id])
        XCTAssertEqual(result.tables.first?.anchorCharIndex, 4)
        XCTAssertEqual(result.collectionReferences.map(\.collectionID), [shared])
        XCTAssertEqual(result.collectionReferences.first?.placement?.textIndex, 3)
        XCTAssertEqual(result.textBlocks, [blocks[0], blocks[4], blocks[5]])
        XCTAssertEqual(note.textBlocks, blocks)
    }

    func testDeleteEntireDocumentLeavesNewEditableParagraph() throws {
        let index = TextBlockIndex(text, saved: blocks)
        let plan = try TextBlockPlan(index, first: blocks[0].id, through: blocks[5].id, action: .delete)
        XCTAssertEqual(try render(plan).string, "")
        XCTAssertEqual(plan.parts.count, 1)
        XCTAssertEqual(plan.parts.first?.block.id, plan.destinationID)
        XCTAssertFalse(blocks.contains { $0.id == plan.destinationID })
    }
}
