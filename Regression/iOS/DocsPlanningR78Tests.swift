import XCTest
import UIKit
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

    func testPhase8DayTaskDestinationResolvesWithoutTemplateLookupOrImplicitDaily() throws {
        let day = try JSONDecoder().decode(TextNoteDay.self, from: Data("\"2026-06-15\"".utf8))
        let otherDay = try XCTUnwrap(day.adding(days: 1))

        let projectDoc = VeritasDocument(title: "Project Plan", layoutMode: .textDocument)
        var dailyA = VeritasDocument(title: "Daily A", layoutMode: .textDocument)
        dailyA.dailyDate = day
        var dailyB = VeritasDocument(title: "Daily B", layoutMode: .textDocument)
        dailyB.dailyDate = day
        var board = VeritasDocument(title: "Board", layoutMode: .whiteboard)
        board.layoutMode = .whiteboard

        let projectCard = NoteCardSummary(from: projectDoc)
        let dailyACard = NoteCardSummary(from: dailyA)
        let dailyBCard = NoteCardSummary(from: dailyB)
        let boardCard = NoteCardSummary(from: board)

        let docs = DocsTaskDestinationResolver.availableDocs(in: [projectCard, dailyACard, boardCard])
        XCTAssertEqual(docs.map(\.id), [projectDoc.id])

        // Empty day with existing doc chooses .existingDoc — never creates a Daily Note or loads a template.
        let onEmptyDay = DocsTaskDestinationResolver.defaultDestination(dailyMatches: [], docs: docs)
        XCTAssertEqual(onEmptyDay, .existingDoc(projectDoc.id))
        XCTAssertFalse(onEmptyDay?.requiresTemplateLookup ?? true)
        XCTAssertEqual(try DocsTaskDestinationResolver.validate(.existingDoc(projectDoc.id), day: day, summaries: [projectCard]),
                       .doc(projectDoc.id, nil))

        // Single existing Daily Note keeps deliberate insertion without template lookup.
        let onSingleDaily = DocsTaskDestinationResolver.defaultDestination(dailyMatches: [dailyACard], docs: docs)
        XCTAssertEqual(onSingleDaily, .existingDaily(dailyACard.id))
        XCTAssertFalse(onSingleDaily?.requiresTemplateLookup ?? true)

        // Duplicate Daily Notes with no regular docs never implicitly pick the first note.
        XCTAssertNil(DocsTaskDestinationResolver.defaultDestination(dailyMatches: [dailyACard, dailyBCard], docs: []))
        // Empty day with no docs never auto-selects .newDaily.
        XCTAssertNil(DocsTaskDestinationResolver.defaultDestination(dailyMatches: [], docs: []))

        // Only explicit .newDaily requires template lookup and refuses conflicting existing Daily Notes.
        XCTAssertTrue(DocsDayTaskDestination.newDaily(day).requiresTemplateLookup)
        XCTAssertEqual(try DocsTaskDestinationResolver.validate(.newDaily(day), day: day, summaries: [projectCard]),
                       .daily(day, nil))
        XCTAssertThrowsError(try DocsTaskDestinationResolver.validate(.newDaily(day), day: day, summaries: [dailyACard]))
        XCTAssertThrowsError(try DocsTaskDestinationResolver.validate(.newDaily(otherDay), day: day, summaries: [projectCard]))
        XCTAssertThrowsError(try DocsTaskDestinationResolver.validate(.existingDoc(dailyACard.id), day: day, summaries: [dailyACard]))
    }

    func testPhase8CompletedTasksShareDayRuleAndIncludeUnscheduled() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let friday = try JSONDecoder().decode(TextNoteDay.self, from: Data("\"2026-03-06\"".utf8))
        let thursday = try XCTUnwrap(friday.adding(days: -1, zone: zone))
        let anchor = try XCTUnwrap(friday.date(in: zone))

        var note = VeritasDocument(title: "Groceries", layoutMode: .textDocument,
                                   richBodyPlainText: "○ Buy apples\n☑ Buy milk\n☑ Unscheduled done")
        var b0 = TextBlock()
        b0.task = .init(scheduled: anchor)
        var b1 = TextBlock()
        b1.task = .init(scheduled: anchor, due: anchor)
        let b2 = TextBlock()
        note.textBlocks = [b0, b1, b2]
        let rows = TextTaskRow.rows(in: note)

        let openFriday = DocsPlannedTask.ordered(on: friday, rows: rows, zone: zone)
        let doneFriday = DocsPlannedTask.completed(on: friday, rows: rows + rows, zone: zone)
        XCTAssertEqual(openFriday.map(\.row.title), ["Buy apples"])
        XCTAssertEqual(doneFriday.map(\.row.title), ["Buy milk"])
        XCTAssertEqual(doneFriday.first?.badges, ["Scheduled", "Due"])
        // Yesterday and empty days return empty completed lists without crashing or hiding unscheduled recovery.
        XCTAssertTrue(DocsPlannedTask.completed(on: thursday, rows: rows, zone: zone).isEmpty)

        let allDone = DocsPlannedTask.allCompleted(rows: rows + rows)
        XCTAssertEqual(allDone.map(\.row.title), ["Buy milk", "Unscheduled done"])
        // Owner Test 25. Daily, due and reminder cannot substitute for a schedule.
        note.dailyDate = thursday
        b1.task = .init(scheduled: anchor, due: thursday.date(in: zone), reminder: thursday.date(in: zone))
        note.textBlocks = [b0, b1, b2]
        let reloaded = TextTaskRow.rows(in: note)
        XCTAssertTrue(DocsPlannedTask.completed(on: thursday, rows: reloaded, zone: zone).isEmpty)
        XCTAssertEqual(DocsPlannedTask.completed(on: friday, rows: reloaded, zone: zone).count, 1)
        XCTAssertEqual(DocsPlannedTask.allCompleted(rows: reloaded).count, 2)
        XCTAssertEqual(allDone.last?.badges, ["Unscheduled"])
    }

    @MainActor
    func testPhase8DailyTaskCountMatchesCompletedAndOpenPartitions() {
        let text = "Intro\n○ Open one\n☑ Done unscheduled\n○   "
        var doc = VeritasDocument(title: "Day", layoutMode: .textDocument, richBodyPlainText: text)
        doc.textBlocks = [TextBlock(), TextBlock(), TextBlock(), TextBlock()]
        let rich = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: 15.5)])
        let snap = TextBlockSnapshot(noteID: doc.id, index: TextBlockIndex(rich.string, saved: doc.textBlocks), rich: rich, caret: 0)
        let items = DocsInspectorProjection.tasks(document: doc, snapshot: snap)
        let openItems = items.filter { !$0.isCompleted }
        let doneItems = items.filter(\.isCompleted)
        XCTAssertEqual(openItems.count, 1)
        XCTAssertEqual(doneItems.count, 1)
        XCTAssertEqual(openItems.count + doneItems.count, items.count)
    }
}
