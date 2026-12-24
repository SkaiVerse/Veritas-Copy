import XCTest
import DocumentModel

final class TextBlockReminderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func task(after seconds: Double) -> VeritasDocument {
        var note = VeritasDocument(title: "Private title", layoutMode: .textDocument, richBodyPlainText: "○ Private task")
        var block = TextBlock()
        block.task = .init(reminder: now.addingTimeInterval(seconds))
        note.textBlocks = [block]
        return note
    }

    func testReminderIdentityAcrossSaveMoveCompletionAndReschedule() throws {
        var note = task(after: 90.7)
        func alarms(_ source: VeritasDocument) -> [TextBlockReminder] {
            TextTaskRow.rows(in: source).compactMap(TextBlockReminder.init)
        }
        let original = try XCTUnwrap(alarms(note).first)
        XCTAssertFalse(original.id.contains("Private"))
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(alarms(try decoder.decode(VeritasDocument.self, from: encoder.encode(note))), [original])
        var copy = note
        copy.renewIdentityForCopy()
        XCTAssertNotEqual(alarms(copy).first?.id, original.id)
        note.richBodyPlainText = "Title\n☑ Private task"
        note.textBlocks?.insert(TextBlock(), at: 0)
        XCTAssertTrue(alarms(note).isEmpty)
        note.richBodyPlainText = "Title\n○ Renamed"
        XCTAssertEqual(alarms(note), [original])
        note.textBlocks?[1].task?.reminder = now.addingTimeInterval(120)
        let changed = try XCTUnwrap(alarms(note).first)
        XCTAssertNotEqual(changed.id, original.id)
        let ids = [changed.id, "other-app-request", original.id]
        XCTAssertEqual(TextBlockReminder.obsolete(ids, keeping: [changed]), [original.id])
        XCTAssertEqual(TextBlockReminder.obsolete(ids, keeping: []), [changed.id, original.id])
        note.isContentTemplate = true
        XCTAssertTrue(alarms(note).isEmpty)
        note.isContentTemplate = nil
        note.deletedAt = now
        XCTAssertTrue(alarms(note).isEmpty)
    }

    func testBoundedQueueAndPastDates() throws {
        let all = (-2...60).reversed().flatMap { seconds in
            TextTaskRow.rows(in: task(after: Double(seconds))).compactMap(TextBlockReminder.init)
        }
        let queue = TextBlockReminder.pending(all + all, now: now)
        XCTAssertEqual(queue.count, 48)
        XCTAssertEqual(queue.first?.time, now.addingTimeInterval(1))
        XCTAssertEqual(queue.last?.time, now.addingTimeInterval(48))
        XCTAssertEqual(TextBlockReminder.pending(all, now: now.addingTimeInterval(59)).count, 1)
        XCTAssertTrue(TextBlockReminder.pending(all, now: now, limit: 0).isEmpty)
    }
}
