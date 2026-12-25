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

    func testDisjointMoveNormalizesAncestorsAndRebasesBothSides() throws {
        let index = TextBlockIndex(text, saved: blocks)
        let selection: Set<UUID> = [blocks[4].id, blocks[0].id, blocks[2].id]
        let move = try TextBlockPlan(index, selected: selection, action: .move(.inside(blocks[1].id)))
        XCTAssertEqual(move.parts.map(\.block.id), [1, 3, 0, 2, 4, 5].map { blocks[$0].id })
        XCTAssertEqual(move.parts.map(\.block.depth), [0, 1, 1, 1, 1, 0])
        let rich = try render(move)
        XCTAssertEqual(rich.string, "Page\nBreak\nA\r\n😀\nTail\n")
        let newIndex = TextBlockIndex(rich.string, saved: move.parts.map(\.block))
        XCTAssertEqual(rich.attribute(.init("example"), at: newIndex.starts[3], effectiveRange: nil) as? String, "retained")
        let nested: Set<UUID> = [blocks[1].id, blocks[2].id, blocks[5].id]
        let out = try TextBlockPlan(index, selected: nested, action: .move(.before(blocks[0].id)))
        XCTAssertEqual(out.parts.map(\.block), [1, 2, 3, 5, 0, 4].map { blocks[$0] })
        XCTAssertThrowsError(try TextBlockPlan(index, selected: nested, action: .move(.before(blocks[3].id))))
        XCTAssertThrowsError(try TextBlockPlan(index, selected: [blocks[0].id], action: .move(.before(blocks[1].id))))
        XCTAssertThrowsError(try TextBlockPlan(index, selected: [UUID()], action: .delete))
        XCTAssertThrowsError(try TextBlockPlan(index, selected: [], action: .delete))
    }

    func testDirectGroupDuplicateAndRemove() throws {
        let index = TextBlockIndex(text, saved: blocks)
        let ids: Set<UUID> = [blocks[1].id, blocks[2].id, blocks[5].id]
        let wrap = try TextBlockPlan(index, selected: ids, action: .wrap(.section, "Group"))
        XCTAssertEqual(try render(wrap).string, "A\r\nGroup\nPage\n😀\nBreak\n\nTail")
        XCTAssertEqual(wrap.parts.map(\.block.depth), [0, 0, 1, 2, 2, 1, 0])
        let copy = try TextBlockPlan(index, selected: ids, action: .duplicate)
        XCTAssertEqual(copy.parts.filter(\.copy).compactMap(\.source), [1, 2, 3, 5])
        XCTAssertEqual(Set(copy.parts.map(\.block.id)).count, 10)
        let remove = try TextBlockPlan(index, selected: ids, action: .delete)
        XCTAssertEqual(try render(remove).string, "A\r\nTail")
        let clear = try TextBlockPlan(index, selected: Set(blocks.map(\.id)), action: .delete)
        XCTAssertEqual(try render(clear).string, "")
        XCTAssertEqual(clear.parts.count, 1)
    }

    func testIndependentObjectsDoNotTakeTheirParagraphOrFloatingNeighbor() throws {
        let index = TextBlockIndex(text, saved: blocks)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: text)
        note.textBlocks = blocks
        let rect = RectD(x: 0, y: 0, width: 200, height: 100)
        let table = VeritasTableObject(rect: rect, placement: .anchored, anchorCharIndex: 0)
        let image = VeritasImageObject(assetFilename: "a.jpg", rect: rect, placement: .anchored, anchorCharIndex: 0)
        let link = CollectionReference(collectionID: UUID(), viewID: UUID(), placement: .init(.text(0)))
        note.tables = [table]
        note.images = [image, .init(assetFilename: "floating.jpg", rect: rect)]
        try note.setCollectionReferences([link])
        let objects = [image.id, table.id, link.id].map { (id: $0, owner: 0) }
        let move = try TextBlockPlan(index, selected: [blocks[2].id, blocks[4].id], objects: objects,
                                     action: .move(.inside(blocks[1].id)))
        let output = try render(move).string
        XCTAssertEqual(output, "A\r\nPage\nBreak\n\n\n\n😀\nTail\n")
        let result = try move.applying(to: note, rendered: output)
        let after = TextBlockIndex(output, saved: result.textBlocks)
        XCTAssertEqual(after.blocks.map(\.depth), [0, 0, 1, 1, 1, 1, 1, 1, 0])
        XCTAssertEqual(result.images[0].anchorCharIndex, after.starts[3])
        XCTAssertEqual(result.images[0].assetFilename, image.assetFilename)
        XCTAssertEqual(result.images[1], note.images[1])
        XCTAssertEqual(result.tables[0].anchorCharIndex, after.starts[4])
        XCTAssertEqual(result.tables[0].cells, table.cells)
        XCTAssertEqual(result.collectionReferences[0].placement?.textIndex, after.starts[5])
        XCTAssertEqual(result.collectionReferences[0].id, link.id)
        let copy = try TextBlockPlan(index, selected: [], objects: objects, action: .duplicate)
        let copied = try copy.applying(to: note, rendered: render(copy).string)
        XCTAssertEqual(copied.tables[0], table)
        XCTAssertNotEqual(copied.tables[1].id, table.id)
        XCTAssertTrue(Set(table.cells.map(\.id)).isDisjoint(with: copied.tables[1].cells.map(\.id)))
        XCTAssertEqual(copied.collectionReferences[1].viewID, link.viewID)
        XCTAssertNotEqual(copied.collectionReferences[1].id, link.id)
        let delete = try TextBlockPlan(index, selected: [], objects: objects, action: .delete)
        let deleted = try delete.applying(to: note, rendered: render(delete).string)
        XCTAssertEqual(deleted.textBlocks, blocks)
        XCTAssertEqual(deleted.images, [note.images[1]])
        XCTAssertTrue(deleted.tables.isEmpty)
        XCTAssertTrue(deleted.collectionReferences.isEmpty)
        note.tables[0].isLocked = true
        XCTAssertThrowsError(try move.applying(to: note, rendered: output))
        note.tables.removeAll()
        XCTAssertThrowsError(try delete.applying(to: note, rendered: text))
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
