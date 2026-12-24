import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class TextTaskEditorTests: XCTestCase {
    @MainActor
    func testTaskDetailsPreserveLinkAdjustAnchorsAndReopen() throws {
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Book\nMore")
        let link = TextBlockAddress(noteID: note.id, blockID: UUID())
        let rich = NSMutableAttributedString(string: note.richBodyPlainText)
        rich.addAttribute(.link, value: link.url, range: NSRange(location: 0, length: 4))
        let index = TextBlockIndex(rich.string)
        note.textBlocks = index.blocks
        note.tables = [.init(rect: RectD(x: 0, y: 0, width: 300, height: 80), placement: .anchored, anchorCharIndex: 5)]
        let target = TextBlockSnapshot(noteID: note.id, index: index, rich: rich, caret: 1)
        var draft = TextTaskDraft(target)
        draft.completed = true
        draft.details.due = Date()
        let completed = try draft.applying(to: note, snapshot: target)
        XCTAssertEqual(completed.richBodyPlainText, "☑ Book\nMore")
        XCTAssertEqual(completed.tables[0].anchorCharIndex, 7)
        XCTAssertEqual(completed.textBlocks?.first?.id, index.blocks[0].id)
        XCTAssertEqual(completed.textBlocks?.first?.task?.due, draft.details.due)
        let body = try NSAttributedString(data: XCTUnwrap(completed.richBodyRTFData),
                                          options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        XCTAssertNotNil(body.attribute(.link, at: 2, effectiveRange: nil))
        XCTAssertNotNil(body.attribute(.strikethroughStyle, at: 2, effectiveRange: nil))
        let checked = TextBlockSnapshot(noteID: note.id, index: TextBlockIndex(body.string, saved: completed.textBlocks),
                                        rich: body, caret: 0)
        var reopen = TextTaskDraft(checked)
        reopen.completed = false
        let opened = try reopen.applying(to: completed, snapshot: checked)
        XCTAssertFalse(try XCTUnwrap(TextTaskRow.rows(in: opened).first).completed)
        let removed = try reopen.applying(to: completed, snapshot: checked, remove: true)
        XCTAssertEqual(removed.richBodyPlainText, note.richBodyPlainText)
        XCTAssertEqual(removed.tables, note.tables)
        XCTAssertNil(removed.textBlocks?.first?.task)
    }
}
