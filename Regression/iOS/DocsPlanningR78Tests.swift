import XCTest
import DocumentModel
@testable import Veritas

final class DocsPlanningR78Tests: XCTestCase {
    func testR78SameTitleTasksOrderDeterministicallyAcrossInputPermutations() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let day = try JSONDecoder().decode(TextNoteDay.self, from: Data("\"2026-06-15\"".utf8))
        let anchor = try XCTUnwrap(day.date(in: zone))

        var docAlpha = VeritasDocument(title: "Alpha", layoutMode: .textDocument, richBodyPlainText: "○ Pay rent\n○ Pay rent")
        var a1 = TextBlock()
        a1.task = .init(scheduled: anchor)
        var a2 = TextBlock()
        a2.task = .init(due: anchor)
        docAlpha.textBlocks = [a1, a2]

        var docBeta = VeritasDocument(title: "Beta", layoutMode: .textDocument, richBodyPlainText: "○ Pay rent")
        var b1 = TextBlock()
        b1.task = .init(reminder: anchor)
        docBeta.textBlocks = [b1]

        let forward = TextTaskRow.rows(in: docAlpha) + TextTaskRow.rows(in: docBeta)
        let reversed = Array(forward.reversed())

        let sortedForward = DocsPlannedTask.ordered(on: day, rows: forward, zone: zone)
        let sortedReversed = DocsPlannedTask.ordered(on: day, rows: reversed, zone: zone)

        XCTAssertEqual(sortedForward.count, 3)
        XCTAssertEqual(sortedForward.map(\.id), sortedReversed.map(\.id))
        XCTAssertEqual(sortedForward.map(\.row.blockID), [a1.id, a2.id, b1.id])
        XCTAssertEqual(sortedForward.map(\.badges), [["Scheduled"], ["Due"], ["Reminder"]])
    }

    func testR78LiveEditOverridesStaleScanAndPreservesCivilDayBadges() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let monday = try JSONDecoder().decode(TextNoteDay.self, from: Data("\"2026-03-09\"".utf8))
        let tuesday = try XCTUnwrap(monday.adding(days: 1, zone: zone))
        let friday = try XCTUnwrap(monday.adding(days: 4, zone: zone))

        var note = VeritasDocument(title: "Sprint", layoutMode: .textDocument, richBodyPlainText: "○ Review")
        note.dailyDate = monday
        var block = TextBlock()
        block.task = .init(scheduled: monday.date(in: zone), due: friday.date(in: zone), reminder: tuesday.date(in: zone))
        note.textBlocks = [block]

        let card = NoteCardSummary(from: note)
        let cached = try DocsTaskScan.scan([card], previous: .init(), live: [:]) { _ in note }
        var live = note
        live.richBodyPlainText = "☑ Review"
        let updated = try DocsTaskScan.scan([card], previous: cached, live: [note.id: live]) { _ in
            XCTFail("Open pane must use live snapshot instead of disk read")
            return note
        }

        XCTAssertEqual(DocsPlannedTask.ordered(on: monday, rows: cached.entries[note.id]?.rows ?? [], zone: zone).map(\.badges),
                       [["Daily", "Scheduled"]])
        XCTAssertTrue(DocsPlannedTask.ordered(on: monday, rows: updated.entries[note.id]?.rows ?? [], zone: zone).isEmpty)
        XCTAssertTrue(DocsPlannedTask.ordered(on: tuesday, rows: updated.entries[note.id]?.rows ?? [], zone: zone).isEmpty)
        XCTAssertTrue(DocsPlannedTask.ordered(on: friday, rows: updated.entries[note.id]?.rows ?? [], zone: zone).isEmpty)
    }

    @MainActor
    func testR78ExtractBlockAndCaptureRejectStaleOrInvalidInputs() throws {
        let first = TextBlock()
        let task = TextBlock()
        let tail = TextBlock()
        var doc = VeritasDocument(title: "Source", layoutMode: .textDocument, richBodyPlainText: "Before\n○ Move\nAfter")
        doc.textBlocks = [first, task, tail]
        let snap = try DocsCapture.snapshot(doc)

        var mutated = doc
        mutated.textBlocks = [first, tail]
        XCTAssertThrowsError(try DocsTaskMutation.extractBlock(blockID: task.id, from: mutated, snapshot: snap))
        XCTAssertEqual(doc.richBodyPlainText, "Before\n○ Move\nAfter")
        XCTAssertThrowsError(try DocsCapture(kind: .link, text: "javascript:alert(1)").append(to: doc, snapshot: snap, page: nil))
        XCTAssertThrowsError(try DocsCapture(kind: .task, text: "Valid").append(to: doc, snapshot: snap, page: UUID()))
    }
}
