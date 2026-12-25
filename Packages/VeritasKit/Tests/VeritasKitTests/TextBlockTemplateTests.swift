import XCTest
import DocumentModel

final class TextBlockTemplateTests: XCTestCase {
    private let key = NSAttributedString.Key("test.link")
    private func insert(_ note: VeritasDocument, source: VeritasDocument, caret: Int,
                        body: NSAttributedString? = nil) throws -> TextBlockTemplate {
        try TextBlockTemplate(source: source, body: body ?? NSAttributedString(string: source.richBodyPlainText),
                              destination: note, rich: NSAttributedString(string: note.richBodyPlainText),
                              index: TextBlockIndex(note.richBodyPlainText, saved: note.textBlocks), caret: caret,
                              separator: NSAttributedString(string: "\n"), linkKey: key)
    }

    func testCardPresentationIdentityArchiveAndDuplicateLinkScope() throws {
        let text = "Root\nInside\nOutside"
        let blocks = [TextBlock(kind: .page), TextBlock(depth: 1), TextBlock()]
        let original = TextBlockIndex(text, saved: blocks)
        let old = try JSONEncoder().encode(blocks[0])
        XCTAssertNil(try JSONDecoder().decode(TextBlock.self, from: old).card)
        var style = TextPageCard()
        style.shape = .wide
        style.preview = .stack
        style.backgroundFilename = "photo.jpg"
        let plan = try TextBlockPlan(original, first: blocks[0].id, action: .presentation(style))
        XCTAssertThrowsError(try TextBlockPlan(original, first: blocks[1].id, action: .presentation(style)))
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: text)
        note.textBlocks = blocks
        note = try plan.applying(to: note, rendered: text)
        XCTAssertEqual(note.textBlocks?.map(\.id), blocks.map(\.id))
        XCTAssertEqual(note.textBlocks?.first?.card, style)
        let archive = try JSONEncoder().encode(note)
        note = try JSONDecoder().decode(VeritasDocument.self, from: archive)
        note.remapTextCover(["photo.jpg": "mapped.jpg"])
        XCTAssertEqual(note.textBlocks?.first?.card?.imageName, "mapped.jpg")
        let index = TextBlockIndex(text, saved: note.textBlocks)
        let rich = NSMutableAttributedString(string: text)
        let internalURL = TextBlockAddress(noteID: note.id, blockID: blocks[0].id).url
        let externalURL = TextBlockAddress(noteID: UUID(), blockID: blocks[0].id).url
        rich.addAttribute(key, value: internalURL, range: NSRange(location: 5, length: 1))
        rich.addAttribute(key, value: externalURL, range: NSRange(location: 6, length: 1))
        let copy = try TextBlockPlan(index, selected: [blocks[0].id], action: .duplicate)
        let rendered = try copy.render(rich, noteID: note.id, linkKey: key) { value, _ in
            NSAttributedString(string: value)
        }
        let copied = TextBlockIndex(rendered.string, saved: copy.parts.map(\.block))
        XCTAssertEqual(copied.blocks[2].card, index.blocks[0].card)
        XCTAssertNotEqual(copied.blocks[2].id, blocks[0].id)
        let offset = copied.starts[3]
        XCTAssertEqual(rendered.attribute(key, at: 5, effectiveRange: nil) as? URL, internalURL)
        XCTAssertEqual(rendered.attribute(key, at: offset, effectiveRange: nil) as? URL,
                       TextBlockAddress(noteID: note.id, blockID: copied.blocks[2].id).url)
        XCTAssertEqual(rendered.attribute(key, at: offset + 1, effectiveRange: nil) as? URL, externalURL)
        let reset = try TextBlockPlan(index, first: blocks[0].id, action: .presentation(nil))
        XCTAssertEqual(reset.parts.map(\.block), blocks)
        style.backgroundFilename = "../invalid.jpg"
        XCTAssertNil(style.imageName)
    }

    func testFocusRuleLegacyConversionAndDuplicate() throws {
        let old = TextBlock()
        let legacy = try JSONEncoder().encode(old)
        XCTAssertFalse(String(decoding: legacy, as: UTF8.self).contains("focusRule"))
        XCTAssertNil(try JSONDecoder().decode(TextBlock.self, from: legacy).focusRule)
        var index = TextBlockIndex("Title\nAfter")
        index.setFocusRule(true, rows: 0...0)
        let first = index.blocks[0]
        XCTAssertEqual(try JSONDecoder().decode(TextBlock.self, from: JSONEncoder().encode(first)), first)
        for kind in [TextBlock.Kind.section, .page] {
            let plan = try TextBlockPlan(index, first: first.id, action: .convert(kind))
            XCTAssertEqual(plan.parts.map(\.block.depth), [0, 1, 0])
            XCTAssertEqual(plan.parts[0].block.kind, kind)
            XCTAssertEqual(plan.parts[0].block.id, first.id)
            XCTAssertEqual(plan.parts[0].block.focusRule, true)
            XCTAssertEqual(plan.parts[1].block.id, plan.destinationID)
            XCTAssertEqual(plan.parts[2].block, index.blocks[1])
            let rich = try plan.render(NSAttributedString(string: "Title\nAfter")) { value, _ in NSAttributedString(string: value) }
            XCTAssertEqual(rich.string, "Title\n\nAfter")
        }
        let copy = try TextBlockPlan(index, first: first.id, action: .duplicate)
        XCTAssertNotEqual(first.id, copy.parts[1].block.id)
        XCTAssertEqual(copy.parts[1].block.focusRule, true)
    }

    func testInsertionEdgesAndInvalidCaret() throws {
        let source = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "One\nTwo")
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "😀B\nC")
        note.textBlocks = TextBlockIndex(note.richBodyPlainText).blocks
        let leading = try insert(note, source: source, caret: 0)
        XCTAssertEqual(leading.content.string, "One\nTwo\n😀B\nC")
        XCTAssertEqual(leading.note.textBlocks?[2].id, note.textBlocks?.first?.id)
        XCTAssertEqual(try insert(note, source: source, caret: 2).content.string, "😀\nOne\nTwo\nB\nC")
        XCTAssertEqual(try insert(note, source: source, caret: 3).content.string, "😀B\nOne\nTwo\nC")
        XCTAssertEqual(try insert(note, source: source, caret: 5).content.string, "😀B\nC\nOne\nTwo")
        XCTAssertThrowsError(try insert(note, source: source, caret: 1))
        XCTAssertThrowsError(try insert(note, source: source, caret: 10))
        XCTAssertThrowsError(try insert(note, source: note, caret: 0))
        let combined = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "e\u{301}X")
        XCTAssertThrowsError(try insert(combined, source: source, caret: 1))
        XCTAssertEqual(try insert(combined, source: source, caret: 2).content.string, "e\u{301}\nOne\nTwo\nX")
        var deleted = source
        deleted.deletedAt = Date()
        XCTAssertThrowsError(try insert(note, source: deleted, caret: 0))
    }

    func testGapBeforeFirstChildAndOutsidePagePreservesRunsAndAnchors() throws {
        let text = "Title\r\n\u{1F30A} שלום\nEnd"
        let blocks = [TextBlock(kind: .page), TextBlock(depth: 1), TextBlock()]
        let index = TextBlockIndex(text, saved: blocks)
        let rich = NSMutableAttributedString(string: text)
        rich.addAttribute(key, value: "linked", range: NSRange(location: index.starts[1], length: 2))
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: text)
        note.textBlocks = blocks
        note.tables = [.init(rect: RectD(x: 0, y: 0, width: 240, height: 80),
                             placement: .anchored, anchorCharIndex: index.starts[1] + 2)]
        note.images = [.init(assetFilename: "floating", rect: RectD(x: 8, y: 8, width: 120, height: 90))]
        for row in [1, 2] {
            let plan = try TextBlockPlan(index, first: blocks[row].id, action: .emptyBefore)
            let result = try plan.render(rich) { string, _ in NSAttributedString(string: string) }
            let expected = (text as NSString).replacingCharacters(in: NSRange(location: index.starts[row], length: 0),
                                                                  with: "\n")
            XCTAssertEqual(result.string, expected)
            let saved = try plan.applying(to: note, rendered: result.string)
            var changed = try XCTUnwrap(saved.textBlocks)
            let blank = changed.remove(at: row)
            XCTAssertEqual(blank.id, plan.destinationID)
            XCTAssertEqual(blank.depth, blocks[row].depth)
            XCTAssertEqual(changed, blocks)
            let link = index.starts[1] + (row == 1 ? 1 : 0)
            XCTAssertEqual(result.attribute(key, at: link, effectiveRange: nil) as? String, "linked")
            XCTAssertNil(result.attribute(key, at: index.starts[row], effectiveRange: nil))
            XCTAssertEqual(saved.tables[0].anchorCharIndex, link + 2)
            XCTAssertEqual(saved.images, note.images)
        }
        XCTAssertThrowsError(try TextBlockPlan(index, first: blocks[0].id, through: blocks[2].id, action: .emptyBefore))
    }

    func testReservedSiblingAfterSubtreeIsFilledInPlace() throws {
        let text = "Header\nChild\nEnd"
        let blocks = [TextBlock(kind: .section), TextBlock(depth: 1), TextBlock()]
        let index = TextBlockIndex(text, saved: blocks)
        let plan = try TextBlockPlan(index, first: blocks[0].id, action: .emptySibling)
        let rich = try plan.render(NSAttributedString(string: text)) { string, _ in NSAttributedString(string: string) }
        XCTAssertEqual(rich.string, "Header\nChild\n\nEnd")
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: text)
        note.textBlocks = blocks
        let draft = try plan.applying(to: note, rendered: rich.string)
        let reserved = TextBlockIndex(rich.string, saved: draft.textBlocks)
        XCTAssertEqual(reserved.blocks[2].id, plan.destinationID)
        XCTAssertEqual(reserved.blocks[2].depth, 0)
        var page = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "New\n")
        page.textBlocks = [TextBlock(kind: .page), TextBlock(depth: 1)]
        func fill(_ id: UUID) throws -> TextBlockTemplate {
            try TextBlockTemplate(source: page, body: NSAttributedString(string: page.richBodyPlainText),
                                  destination: draft, rich: rich, index: reserved, caret: reserved.starts[2],
                                  separator: NSAttributedString(string: "\n"), linkKey: key, replacingBlank: id)
        }
        XCTAssertThrowsError(try fill(blocks[2].id))
        let result = try fill(plan.destinationID)
        XCTAssertEqual(result.content.string, "Header\nChild\nNew\n\nEnd")
        XCTAssertEqual(result.first, plan.destinationID)
        XCTAssertEqual(result.note.textBlocks?.last, blocks[2])
        XCTAssertEqual(result.note.textBlocks?[2].kind, .page)
        XCTAssertEqual(result.note.textBlocks?[3].depth, 1)
    }

    func testRichTemplateCopiesOwnIdentitiesAndAnchors() throws {
        var source = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Page\nLink")
        source.isContentTemplate = true
        source.textBlocks = [TextBlock(kind: .page), TextBlock(depth: 1)]
        let block = try XCTUnwrap(source.textBlocks?.first)
        let rich = NSMutableAttributedString(string: source.richBodyPlainText)
        let link = TextBlockAddress(noteID: source.id, blockID: block.id)
        rich.addAttribute(key, value: link.url, range: NSRange(location: 5, length: 4))
        let rect = RectD(x: 0, y: 0, width: 200, height: 100)
        var table = VeritasTableObject(rect: rect, placement: .anchored, anchorCharIndex: 5)
        table.cells[3].text = "=A1"
        table.cells[3].isFormula = true
        source.tables = [table]
        let shared = CollectionReference(collectionID: UUID(), viewID: UUID(), placement: .init(.text(5)))
        try source.setCollectionReferences([shared])
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "AB")
        note.images = [.init(assetFilename: "a.jpg", rect: rect, placement: .anchored, anchorCharIndex: 1)]
        let decoded = try JSONDecoder().decode(VeritasDocument.self, from: JSONEncoder().encode(source))
        XCTAssertEqual(decoded.isContentTemplate, true)
        let inserted = try insert(note, source: decoded, caret: 1, body: rich)
        let result = inserted.note
        XCTAssertNil(result.isContentTemplate)
        XCTAssertEqual(inserted.content.string, "A\nPage\nLink\nB")
        XCTAssertEqual(result.textBlocks?.map(\.depth), [0, 0, 1, 0])
        XCTAssertNotEqual(inserted.first, block.id)
        XCTAssertNotEqual(try insert(note, source: source, caret: 1).first, inserted.first)
        let target = try XCTUnwrap(inserted.content.attribute(key, at: 7, effectiveRange: nil) as? URL)
        XCTAssertEqual(TextBlockAddress(url: target), TextBlockAddress(noteID: note.id, blockID: inserted.first))
        XCTAssertEqual(result.images[0].anchorCharIndex, 12)
        XCTAssertNotEqual(result.tables.first?.id, table.id)
        XCTAssertEqual(result.tables.first?.anchorCharIndex, 7)
        XCTAssertNotEqual(result.tables.first?.cells.last?.id, table.cells[3].id)
        XCTAssertEqual(result.tables.first?.cells.last?.text, "=A1")
        XCTAssertEqual(result.tables.first?.cells.last?.isFormula, true)
        XCTAssertNotEqual(result.collectionReferences.first?.id, shared.id)
        XCTAssertEqual(result.collectionReferences.first?.collectionID, shared.collectionID)
        XCTAssertEqual(result.collectionReferences.first?.placement?.textIndex, 7)
    }
}
