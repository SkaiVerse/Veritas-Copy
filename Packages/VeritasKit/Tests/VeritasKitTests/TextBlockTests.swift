import XCTest
import DocumentModel

final class TextBlockTests: XCTestCase {
    func testUTF16EditsAndLinkIdentity() throws {
        var index = TextBlockIndex("😀\r\nSame\nSame\n")
        let old = index.blocks
        XCTAssertEqual(index.starts, [0, 4, 9, 14])
        let address = TextBlockAddress(noteID: UUID(), blockID: old[2].id)
        XCTAssertEqual(TextBlockAddress(url: address.url), address)
        XCTAssertNil(TextBlockAddress(url: address.url.appendingPathComponent("another")))
        index.replace(NSRange(location: 4, length: 0), with: "Added\n")
        XCTAssertEqual(index.starts, [0, 4, 10, 15, 20])
        XCTAssertEqual(index.blocks[2], old[1])
        index.replace(NSRange(location: 4, length: 6), with: "")
        XCTAssertEqual(index.blocks, old)
        index.replace(NSRange(location: 6, length: 0), with: "\n")
        XCTAssertEqual(index.blocks[1], old[1])
        XCTAssertEqual(index.location(of: address.blockID), 10)
        index.replace(NSRange(location: 6, length: 1), with: "")
        XCTAssertEqual(index.blocks, old)
        index.replace(NSRange(location: 4, length: 5), with: "")
        XCTAssertNil(index.location(of: old[1].id))
        XCTAssertEqual(index.location(of: address.blockID), 4)
    }

    func testWholeLineAndEqualLengthEdits() {
        var index = TextBlockIndex("○ Item\nNext")
        let blocks = index.blocks
        index.replace(index.range(0), with: "☑ Item\n")
        XCTAssertEqual(index.blocks, blocks)
        index.replace(NSRange(location: 1, length: 1), with: "\n")
        XCTAssertEqual(index.starts, [0, 2, 7])
        XCTAssertEqual(index.blocks.last, blocks.last)
        index.replace(NSRange(location: 1, length: 1), with: " ")
        XCTAssertEqual(index.blocks, blocks)
    }

    private func render(_ plan: TextBlockPlan, _ text: String) throws -> NSAttributedString {
        try plan.render(NSAttributedString(string: text)) { string, _ in NSAttributedString(string: string) }
    }

    func testNestedPageMovementLiftAndUngroup() throws {
        var text = "A\nB\nC\nD"
        var index = TextBlockIndex(text)
        let ids = index.blocks.map(\.id)
        func apply(_ action: TextBlockPlan.Action, _ first: UUID, _ last: UUID? = nil) throws -> UUID {
            let plan = try TextBlockPlan(index, first: first, through: last, action: action)
            text = try render(plan, text).string
            index = TextBlockIndex(text, saved: plan.parts.map(\.block))
            XCTAssertEqual(index.blocks.map(\.id), plan.parts.map(\.block.id))
            return plan.destinationID
        }
        let page = try apply(.wrap(.page, "Subpage"), ids[1], ids[2])
        XCTAssertEqual(text, "A\nSubpage\nB\nC\nD")
        XCTAssertEqual(index.blocks.map(\.depth), [0, 0, 1, 1, 0])
        let group = try apply(.wrap(.section, "Group"), ids[1], ids[2])
        XCTAssertEqual(index.parent(of: 3), 2)
        XCTAssertEqual(index.parent(of: 2), 1)
        XCTAssertThrowsError(try TextBlockPlan(index, first: ids[0], through: ids[1], action: .up))
        _ = try apply(.up, page)
        XCTAssertEqual(text, "Subpage\nGroup\nB\nC\nA\nD")
        _ = try apply(.lift, ids[1])
        XCTAssertEqual(text, "Subpage\nGroup\nC\nB\nA\nD")
        _ = try apply(.indent, ids[1])
        _ = try apply(.ungroup, group)
        XCTAssertEqual(index.blocks.map(\.depth), [0, 1, 1, 1, 0, 0])
        _ = try apply(.down, page)
        XCTAssertEqual(text, "A\nSubpage\nGroup\nC\nB\nD")
        let child = try apply(.childPage("Child"), page)
        XCTAssertEqual(index.location(of: child), ("A\nSubpage\nGroup\nC\nB\n" as NSString).length)
        XCTAssertEqual(text, "A\nSubpage\nGroup\nC\nB\nChild\n\nD")
        XCTAssertThrowsError(try TextBlockPlan(index, first: ids[3], action: .down))
        XCTAssertThrowsError(try TextBlockPlan(index, first: page, action: .childPage("\n")))
    }

    func testMoveAndDuplicateRichRunsAndAnchors() throws {
        let text = "A\n😀B"
        let index = TextBlockIndex(text)
        let rich = NSMutableAttributedString(string: text)
        let key = NSAttributedString.Key("example")
        rich.addAttribute(key, value: "retained", range: NSRange(location: 2, length: 3))
        let rect = RectD(x: 20, y: 80, width: 100, height: 120)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: text)
        note.textBlocks = index.blocks
        note.images = [.init(assetFilename: "legacy.png", rect: rect, placement: .anchored, anchorCharIndex: 4),
                       .init(assetFilename: "floating.png", rect: rect)]
        var table = VeritasTableObject(rect: rect, placement: .anchored, anchorCharIndex: 4)
        table.cells[0].text = "=1+2"
        table.cells[0].isFormula = true
        note.tables = [table]
        let link = CollectionReference(collectionID: UUID(), viewID: UUID(), placement: .init(.text(4)))
        try note.setCollectionReferences([link])
        let move = try TextBlockPlan(index, first: index.blocks[1].id, action: .up)
        let output = try move.render(rich) { value, _ in NSAttributedString(string: value) }
        XCTAssertEqual(output.string, "😀B\nA")
        XCTAssertEqual(output.attribute(key, at: 0, effectiveRange: nil) as? String, "retained")
        let moved = try move.applying(to: note, rendered: output.string)
        XCTAssertEqual(moved.images.first?.anchorCharIndex, 2)
        XCTAssertEqual(moved.tables.first?.anchorCharIndex, 2)
        XCTAssertEqual(moved.collectionReferences.first?.placement?.textIndex, 2)
        let copy = try TextBlockPlan(index, first: index.blocks[1].id, action: .duplicate)
        let result = try copy.applying(to: note, rendered: render(copy, text).string)
        XCTAssertEqual(result.images.count, 3)
        XCTAssertEqual(result.images.last?.anchorCharIndex, 8)
        XCTAssertEqual(result.images.last?.assetFilename, "legacy.png")
        XCTAssertNotEqual(result.tables.last?.id, table.id)
        XCTAssertNotEqual(result.tables.last?.cells.first?.id, table.cells[0].id)
        XCTAssertEqual(result.tables.last?.cells.first?.isFormula, true)
        XCTAssertEqual(result.collectionReferences.last?.collectionID, link.collectionID)
        XCTAssertNotEqual(result.collectionReferences.last?.id, link.id)
        XCTAssertEqual(result.collectionReferences.last?.placement?.textIndex, 8)
        XCTAssertThrowsError(try copy.applying(to: moved, rendered: output.string))
        XCTAssertEqual(note.tables, [table])
    }

    func testLegacyAndCorruptMetadataKeepBody() throws {
        var note = VeritasDocument(layoutMode: .textDocument, richBodyRTFData: Data([1, 2]), richBodyPlainText: "Text")
        func roundTrip() throws -> VeritasDocument {
            try JSONDecoder().decode(VeritasDocument.self, from: JSONEncoder().encode(note))
        }
        XCTAssertNil(try roundTrip().textBlocks)
        let block = TextBlock()
        note.textBlocks = [block, block]
        XCTAssertNil(try roundTrip().textBlocks)
        note.textBlocks = [TextBlock(depth: 3)]
        XCTAssertEqual(try roundTrip().richBodyRTFData, note.richBodyRTFData)
        XCTAssertNil(try roundTrip().textBlocks)
        note.textBlocks = [block]
        var copy = try roundTrip()
        XCTAssertTrue(Set([block]).contains(try XCTUnwrap(copy.textBlocks?.first)))
        copy.renewIdentityForCopy()
        XCTAssertNotEqual(copy.id, note.id)
        XCTAssertEqual(copy.textBlocks, [block])
        XCTAssertEqual(copy.richBodyPlainText, note.richBodyPlainText)
    }
}
