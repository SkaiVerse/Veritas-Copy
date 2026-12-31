import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class TextTaskEditorTests: XCTestCase {
    @MainActor
    func testBatchLogbookEventsMoveButDoNotDuplicateOrChangeWhenRetimed() throws {
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "○ Same\n- [ ] Same\n☑ Old")
        note.textBlocks = TextBlockIndex(note.richBodyPlainText).blocks
        let date = Date(timeIntervalSince1970: 12345)
        let open = TextTaskRow.rows(in: note).filter { !$0.completed }
        let checked = try TextTaskDraft.setting(true, rows: open, in: note, now: date)
        let rows = try TextTaskRow.checkedRows(in: checked)
        let first = try XCTUnwrap(rows.first)
        let event = try XCTUnwrap(first.completion)
        XCTAssertEqual(rows.compactMap { $0.completion?.date }, [date, date])
        XCTAssertEqual(Set(rows.compactMap { $0.completion?.id }).count, 2)
        let legacy = try XCTUnwrap(rows.last)
        XCTAssertNil(legacy.completion)
        let retimed = try DocsTaskWorkspace.retime(first, details: .init(priority: .high), in: checked)
        XCTAssertEqual(TextTaskRow.rows(in: retimed).first?.completion, event)
        let changedLegacy = try DocsTaskWorkspace.retime(legacy, details: .init(due: date), in: checked)
        XCTAssertNil(TextTaskRow.rows(in: changedLegacy).last?.completion)
        let duplicated = try DocsTaskWorkspace.duplicate(first, in: checked)
        XCTAssertEqual(TextTaskRow.rows(in: duplicated).compactMap(\.completion).count, 2)
        let other = VeritasDocument(title: "Other", layoutMode: .textDocument)
        let group = DocsTaskGroup(id: other.id, title: other.title, day: nil, rows: [])
        var transfer = DocsTaskTransfer(row: first, destination: group)
        _ = try transfer.stage(checked)
        let moved = try transfer.stage(other)
        XCTAssertEqual(TextTaskRow.rows(in: moved).first?.completion, event)
        let reopened = try DocsTaskWorkspace.toggle(first, in: checked)
        XCTAssertNil(TextTaskRow.rows(in: reopened).first?.completion)
        XCTAssertThrowsError(try DocsTaskWorkspace.toggle(first, in: reopened))
    }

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
        XCTAssertNotNil(completed.textBlocks?.first?.taskCompletion)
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
        XCTAssertNil(opened.textBlocks?.first?.taskCompletion)
        XCTAssertNil(removed.textBlocks?.first?.taskCompletion)
    }
}
