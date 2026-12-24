import XCTest
import DocumentModel

final class TextBlockTaskTests: XCTestCase {
    func testLegacyRowsAndStaleNavigation() throws {
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "○ Same\r\n☑ Same\nBody")
        let rows = TextTaskRow.rows(in: note)
        XCTAssertEqual(rows.map(\.completed), [false, true])
        XCTAssertNil(rows[0].blockID)
        var changed = note
        changed.richBodyPlainText = "New\n" + note.richBodyPlainText
        XCTAssertThrowsError(try rows[0].resolve(in: &changed))
        let address = try rows[1].resolve(in: &note)
        XCTAssertEqual(note.textBlocks?[1].id, address.blockID)
        let saved = TextTaskRow.rows(in: note)[1]
        note.textBlocks?.swapAt(0, 1)
        note.richBodyPlainText = "☑ Same\n○ Same\nBody"
        XCTAssertEqual(try saved.resolve(in: &note), address)
        note.isContentTemplate = true
        XCTAssertTrue(TextTaskRow.rows(in: note).isEmpty)
        note.isContentTemplate = nil
        note.deletedAt = Date()
        XCTAssertThrowsError(try saved.resolve(in: &note))
    }

    func testOfflineFiltersAndIdentity() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var note = VeritasDocument(title: "Course", layoutMode: .textDocument, richBodyPlainText: "○ Lab\n○ Exam\n☑ Done")
        var blocks = TextBlockIndex(note.richBodyPlainText).blocks
        blocks[0].task = .init(due: now.addingTimeInterval(-60), reminder: now)
        blocks[1].task = .init(priority: .high, scheduled: now.addingTimeInterval(86400))
        blocks[2].task = blocks[0].task
        note.textBlocks = blocks
        let decoded = try JSONDecoder().decode(VeritasDocument.self, from: JSONEncoder().encode(note))
        let rows = TextTaskRow.rows(in: decoded)
        XCTAssertEqual(rows[0].details, blocks[0].task)
        XCTAssertEqual(TextTaskRow.select(rows, filter: .open, order: .priority).map(\.title), ["Exam", "Lab"])
        XCTAssertEqual(TextTaskRow.select(rows, filter: .overdue, order: .due, now: now), [rows[0]])
        XCTAssertEqual(TextTaskRow.select(rows, filter: .today, order: .due, now: now), [rows[0]])
        XCTAssertEqual(TextTaskRow.select(rows, filter: .reminders, order: .reminder), [rows[0]])
        XCTAssertEqual(TextTaskRow.select(rows, filter: .scheduled, order: .scheduled), [rows[1]])
        XCTAssertEqual(TextTaskRow.select(rows, filter: .all, order: .note, query: "course"), rows)
        XCTAssertEqual(TextTaskRow.select(rows, filter: .completed, order: .due), [rows[2]])
        var index = TextBlockIndex(note.richBodyPlainText, saved: blocks)
        index.replace(NSRange(location: 0, length: 2), with: "")
        index.removeDetachedTasks(in: "Lab\n○ Exam\n☑ Done")
        XCTAssertNil(index.blocks[0].task)
        XCTAssertEqual(index.blocks[1], blocks[1])
        let plan = try TextBlockPlan(index, first: blocks[1].id, action: .duplicate)
        XCTAssertEqual(plan.parts[1].block.task, blocks[1].task)
        XCTAssertNil(plan.parts[2].block.task?.scheduled)
    }
}
