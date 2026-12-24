import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class TextBlockEditorTests: XCTestCase {
    // BL-07, BL-12. Page boundaries and heading ranks constrain a fold.
    @MainActor
    func testFoldingAndPageBoundaries() throws {
        let text = "A\nB\nC\nD\nE\nF\nG\nH"
        let blocks = [TextBlock(), TextBlock(), TextBlock(), TextBlock(), TextBlock(kind: .page),
                      TextBlock(kind: .section, depth: 1), TextBlock(depth: 2), TextBlock()]
        let index = TextBlockIndex(text, saved: blocks)
        let rich = NSMutableAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 15)])
        for (i, size) in [(0, 26), (1, 22), (3, 26)] {
            rich.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: CGFloat(size)), range: index.range(i))
        }
        let snapshot = TextBlockSnapshot(noteID: UUID(), index: index, rich: rich, caret: 12)
        XCTAssertEqual(snapshot.caret, 6)
        XCTAssertEqual(snapshot.rows(page: nil, folded: []), [0, 1, 2, 3, 4, 7])
        XCTAssertEqual(snapshot.rows(page: nil, folded: [blocks[0].id]), [0, 3, 4, 7])
        XCTAssertEqual(snapshot.rows(page: nil, folded: [blocks[1].id]), [0, 1, 3, 4, 7])
        XCTAssertEqual(snapshot.rows(page: 4, folded: []), [5, 6])
        XCTAssertEqual(snapshot.rows(page: 4, folded: [blocks[5].id]), [5])
        XCTAssertEqual(snapshot.rich.string, text)
    }

    // BL-08, BL-11. Exercise the actual editor serializer and UIKit's RTF reader.
    @MainActor
    func testMovedLinkAndDividerSurviveRTF() throws {
        let divider = VeritasDividerAttachment(isDark: false, width: 320)
        let rich = NSMutableAttributedString(attributedString: NSAttributedString(attachment: divider))
        rich.append(NSAttributedString(string: "\nGo", attributes: [.font: UIFont.boldSystemFont(ofSize: 18)]))
        let index = TextBlockIndex(rich.string)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "---\nGo")
        note.textBlocks = index.blocks
        let address = TextBlockAddress(noteID: note.id, blockID: index.blocks[0].id)
        rich.addAttribute(.link, value: address.url, range: index.range(1))
        let move = try TextBlockPlan(index, first: index.blocks[1].id, action: .up)
        let moved = try TextBlockRTF.applying(move, rich: rich, to: note, foreground: .black)
        XCTAssertEqual(moved.richBodyPlainText, "Go\n---")
        XCTAssertEqual(moved.textBlocks?.last?.id, address.blockID)
        let restored = try NSAttributedString(data: XCTUnwrap(moved.richBodyRTFData),
                                              options: [.documentType: NSAttributedString.DocumentType.rtf],
                                              documentAttributes: nil)
        XCTAssertTrue(restored.string.contains(VeritasDividerAttachment.tokenString))
        let value = restored.attribute(.link, at: 0, effectiveRange: nil)
        let url = (value as? URL) ?? (value as? String).flatMap(URL.init(string:))
        XCTAssertEqual(try TextBlockAddress(url: XCTUnwrap(url)), address)
        let font = try XCTUnwrap(restored.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
        XCTAssertThrowsError(try TextBlockRTF.applying(move, rich: rich, to: moved, foreground: .black))
    }

    // BL-09, BL-10. Same body, different structure. History remains note-local.
    @MainActor
    func testSavedTextHistoryOwnsHierarchy() throws {
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "A\nB")
        let emptyBytes = veritasEstimatedUndoBytes(note)
        let blocks = [TextBlock(kind: .page), TextBlock(depth: 1)]
        note.textBlocks = blocks
        XCTAssertEqual(veritasEstimatedUndoBytes(note) - emptyBytes, 2 * MemoryLayout<TextBlock>.stride)
        let snapshot = TextDocUndoSnapshot(attributedText: NSAttributedString(string: "A\nB"),
                                           selectedRange: NSRange(location: 2, length: 0),
                                           typingAttributes: [:], textBlocks: blocks)
        let bus = SplitPaneCommandBus()
        bus.saveTextDocUndo(for: note.id, history: .init(docUndoStack: [note], docUndoTimeline: [.text, .document],
                                                        textUndoStack: [snapshot]))
        let history = try XCTUnwrap(bus.restoreTextDocUndo(for: note.id))
        XCTAssertEqual(history.textUndoStack.first?.textBlocks, blocks)
        XCTAssertEqual(history.docUndoStack.first?.textBlocks, blocks)
        XCTAssertNil(bus.restoreTextDocUndo(for: UUID()))
    }
}
