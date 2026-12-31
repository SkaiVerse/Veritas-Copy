import XCTest
import UIKit
import DocumentModel
@testable import Veritas

@MainActor
final class DocsTasksAndDailyTests: XCTestCase {
    func testInboxDestinationPrecedesPinsAndDistinguishesOrdinaryNamesakes() throws {
        let owner = UUID()
        let inbox = DocsTaskListInbox(fallback: owner)
        let ordinary = DocsTaskGroup(id: UUID(), title: "Inbox", day: nil, rows: [])
        XCTAssertEqual(inbox.destination?.id, owner)
        XCTAssertFalse(inbox.canOpenDocument(owner))
        XCTAssertTrue(inbox.canOpenDocument(ordinary.id))
        XCTAssertEqual(inbox.groups([ordinary], includeEmpty: true).map(\.id), [owner, ordinary.id])
        XCTAssertEqual(inbox.groups([ordinary], includeEmpty: false).map(\.id), [ordinary.id])

        var note = VeritasDocument(id: owner, title: "Inbox", layoutMode: .textDocument,
                                   richBodyPlainText: "○ Collect")
        note.textBlocks = [TextBlock()]
        let rows = try TextTaskRow.checkedRows(in: note)
        let groups = inbox.groups([ordinary] + DocsTaskGroup.grouped(rows), includeEmpty: false)
        XCTAssertEqual(groups.map(\.id), [owner, ordinary.id])
        XCTAssertEqual(groups.first?.rows.first?.title, "Collect")
        XCTAssertEqual(groups.last?.rows.count, 0)
    }

    func testInboxDestinationSuppressesFallbackAfterReadFailureOrPublicCollision() {
        let owner = UUID()
        let provisional = UUID()
        XCTAssertNil(DocsTaskListInbox().destination)
        let loaded = DocsTaskListInbox(fallback: provisional, registered: owner)
        XCTAssertEqual(loaded.destination?.id, owner)
        XCTAssertFalse(loaded.unavailable)
        for disabled in [DocsTaskListInbox(fallback: provisional, readFailed: true),
                         DocsTaskListInbox(fallback: owner, ordinaryIDs: [owner]),
                         DocsTaskListInbox(fallback: provisional, registered: owner, ordinaryIDs: [owner])] {
            XCTAssertTrue(disabled.unavailable)
            XCTAssertNil(disabled.destination)
            XCTAssertTrue(disabled.groups([], includeEmpty: true).isEmpty)
        }
    }

    @MainActor
    func testDailyMoveGuardsPlacementsAndPreservesAnEmptyOwner() throws {
        let block = TextBlock()
        var note = VeritasDocument(title: "Source", layoutMode: .textDocument, richBodyPlainText: "Move")
        note.textBlocks = [block]
        let snap = makeSnapshot(text: "Move", blocks: [block], noteID: note.id)
        note.docsFiles = [DocsFileAttachment(assetFilename: "a.pdf", displayName: "A.pdf",
                                             fileExtension: "pdf", byteCount: 1, blockID: block.id)]
        XCTAssertThrowsError(try DocsTaskMutation.extractBlock(blockID: block.id, from: note, snapshot: snap))
        note.docsFiles = nil
        note.docsSketches = [DocsSketchObject(drawingFilename: "a.pkdrawing", blockID: block.id)]
        XCTAssertThrowsError(try DocsTaskMutation.extractBlock(blockID: block.id, from: note, snapshot: snap))
        note.docsSketches = nil
        note.docsLinkCards = [DocsRichLinkCard(urlString: "https://example.invalid", blockID: block.id)]
        XCTAssertThrowsError(try DocsTaskMutation.extractBlock(blockID: block.id, from: note, snapshot: snap))
        var destination = VeritasDocument(title: "Day", layoutMode: .textDocument)
        let owner = TextBlock()
        destination.textBlocks = [owner]
        destination.docsSketches = [DocsSketchObject(drawingFilename: "b.pkdrawing", blockID: owner.id)]
        let result = try DocsTaskMutation.appendingMovedItem(title: "Move", taskDetails: nil,
            completed: false, isTask: false, moving: block, to: destination)
        XCTAssertEqual(result.textBlocks?.map(\.id), [owner.id, block.id])
        XCTAssertEqual(result.docsSketches?.first?.blockID, owner.id)
        XCTAssertEqual(result.richBodyPlainText, "\nMove")
    }

    private func makeSnapshot(text: String, blocks: [TextBlock], noteID: UUID = UUID()) -> TextBlockSnapshot {
        let rich = NSAttributedString(string: text, attributes: [
            .font: UIFont.systemFont(ofSize: 15.5)
        ])
        let index = TextBlockIndex(rich.string, saved: blocks)
        return TextBlockSnapshot(noteID: noteID, index: index, rich: rich, caret: 0)
    }

    func testInspectorRecognizesNativeCircleTasksAndDistinctDates() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let sched = now.addingTimeInterval(86_400)
        let pastDue = now.addingTimeInterval(-3_600)
        let rem = now.addingTimeInterval(7_200)

        let page = TextBlock(kind: .page, depth: 0)
        var openTask = TextBlock(kind: .paragraph, depth: 1)
        openTask.task = TextBlockTask(priority: .high, scheduled: sched, due: pastDue, reminder: rem)
        let doneTask = TextBlock(kind: .paragraph, depth: 1)
        let emptyNativeTask = TextBlock(kind: .paragraph, depth: 1)

        let plain = "Sprint\n○ Ship 8M.3\n☑ Verify CI\n○   "
        var doc = VeritasDocument(title: "Work", layoutMode: .textDocument, richBodyPlainText: plain)
        doc.textBlocks = [page, openTask, doneTask, emptyNativeTask]
        let snap = makeSnapshot(text: plain, blocks: [page, openTask, doneTask, emptyNativeTask], noteID: doc.id)

        let items = DocsInspectorProjection.tasks(document: doc, snapshot: snap, now: now)
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].title, "Ship 8M.3")
        XCTAssertFalse(items[0].isCompleted)
        XCTAssertEqual(items[0].ancestorLabel, "Sprint")
        XCTAssertEqual(items[0].priority, .high)
        XCTAssertNotNil(items[0].scheduledLabel)
        XCTAssertNotNil(items[0].dueLabel)
        XCTAssertNotNil(items[0].reminderLabel)
        XCTAssertTrue(items[0].hasReminder)
        XCTAssertTrue(items[0].isOverdue)

        XCTAssertEqual(items[1].title, "Verify CI")
        XCTAssertTrue(items[1].isCompleted)
        XCTAssertFalse(items[1].isOverdue)
    }

    func testToggleTaskCompletionMirrorsStateAndPreservesBlockID() throws {
        let sched = Date(timeIntervalSince1970: 1_800_050_000)
        var taskBlock = TextBlock(kind: .paragraph, depth: 0)
        taskBlock.task = TextBlockTask(priority: .high, scheduled: sched)
        let tailBlock = TextBlock(kind: .paragraph, depth: 0)
        let plain = "○ Draft notes\nBody paragraph"
        var doc = VeritasDocument(title: "Daily", layoutMode: .textDocument, richBodyPlainText: plain)
        doc.textBlocks = [taskBlock, tailBlock]
        let snap = makeSnapshot(text: plain, blocks: [taskBlock, tailBlock], noteID: doc.id)

        let toggled = try DocsTaskMutation.toggleTaskCompletion(blockID: taskBlock.id, in: doc, snapshot: snap)
        XCTAssertEqual(toggled.textBlocks?.first?.id, taskBlock.id)
        XCTAssertEqual(toggled.textBlocks?.first?.task?.scheduled, sched)
        XCTAssertEqual(toggled.textBlocks?.first?.task?.priority, .high)
        XCTAssertTrue(toggled.richBodyPlainText.hasPrefix("☑ Draft notes"))

        let toggledSnap = makeSnapshot(
            text: toggled.richBodyPlainText,
            blocks: toggled.textBlocks ?? [],
            noteID: toggled.id
        )
        let reopened = try DocsTaskMutation.toggleTaskCompletion(blockID: taskBlock.id, in: toggled, snapshot: toggledSnap)
        XCTAssertTrue(reopened.richBodyPlainText.hasPrefix("○ Draft notes"))
        XCTAssertEqual(reopened.textBlocks?.first?.id, taskBlock.id)
    }

    func testAppendTaskAndEditedTitlePreserveDetails() throws {
        let firstBlock = TextBlock(kind: .paragraph, depth: 0)
        let plain = "Intro"
        var doc = VeritasDocument(title: "Doc", layoutMode: .textDocument, richBodyPlainText: plain)
        doc.textBlocks = [firstBlock]
        let snap = makeSnapshot(text: plain, blocks: [firstBlock], noteID: doc.id)

        let due = Date(timeIntervalSince1970: 1_800_100_000)
        let reminder = Date(timeIntervalSince1970: 1_800_090_000)
        let appended = try DocsTaskMutation.appendTask(
            title: "Call Alex",
            details: TextBlockTask(priority: .low, scheduled: nil, due: due, reminder: reminder),
            to: doc,
            snapshot: snap
        )
        XCTAssertEqual(appended.note.textBlocks?.count, 2)
        XCTAssertEqual(appended.note.textBlocks?.last?.id, appended.blockID)
        XCTAssertEqual(appended.note.textBlocks?.last?.task?.due, due)
        XCTAssertEqual(appended.note.textBlocks?.last?.task?.reminder, reminder)
        XCTAssertTrue(appended.note.richBodyPlainText.contains("○ Call Alex"))

        let appendedSnap = makeSnapshot(
            text: appended.note.richBodyPlainText,
            blocks: appended.note.textBlocks ?? [],
            noteID: appended.note.id
        )
        let lastRowSnap = TextBlockSnapshot(
            noteID: appendedSnap.noteID,
            index: appendedSnap.index,
            rich: appendedSnap.rich,
            caret: appendedSnap.index.starts[1]
        )
        var draft = TextTaskDraft(lastRowSnap)
        draft.editedTitle = "Email Alex"
        let renamed = try draft.applying(to: appended.note, snapshot: lastRowSnap, remove: false)
        XCTAssertTrue(renamed.richBodyPlainText.contains("○ Email Alex"))
        XCTAssertEqual(renamed.textBlocks?.last?.id, appended.blockID)
        XCTAssertEqual(renamed.textBlocks?.last?.task?.due, due)
    }

    func testRelativeDayHeaderAndMoveToDailyExtraction() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12))!
        let today = TextNoteDay(now, zone: cal.timeZone)
        let tomorrow = TextNoteDay(cal.date(byAdding: .day, value: 1, to: now)!, zone: cal.timeZone)
        let yesterday = TextNoteDay(cal.date(byAdding: .day, value: -1, to: now)!, zone: cal.timeZone)

        XCTAssertEqual(DocsTaskMutation.formatRelativeDayHeader(today, now: now, calendar: cal).prefix, "Today")
        XCTAssertEqual(DocsTaskMutation.formatRelativeDayHeader(tomorrow, now: now, calendar: cal).prefix, "Tomorrow")
        XCTAssertEqual(DocsTaskMutation.formatRelativeDayHeader(yesterday, now: now, calendar: cal).prefix, "Yesterday")
        XCTAssertEqual(DocsTaskMutation.formatRelativeDayHeader(today, now: now, calendar: cal).pillDate, "25 Dec 2026")

        let b1 = TextBlock(kind: .paragraph, depth: 0)
        var b2 = TextBlock(kind: .paragraph, depth: 0)
        b2.task = TextBlockTask(priority: .high)
        var source = VeritasDocument(title: "Source", layoutMode: .textDocument, richBodyPlainText: "Keep\n○ Move me")
        source.textBlocks = [b1, b2]
        let snap = makeSnapshot(text: source.richBodyPlainText, blocks: [b1, b2], noteID: source.id)

        let extracted = try DocsTaskMutation.extractBlock(blockID: b2.id, from: source, snapshot: snap)
        XCTAssertEqual(extracted.plainTitle, "Move me")
        XCTAssertEqual(extracted.taskDetails.priority, .high)
        XCTAssertEqual(extracted.sourceAfterRemoval.richBodyPlainText.trimmingCharacters(in: .whitespacesAndNewlines), "Keep")

        var dest = VeritasDocument(title: tomorrow.key, layoutMode: .textDocument, richBodyPlainText: "")
        dest.dailyDate = tomorrow
        dest = try DocsTaskMutation.appendingMovedItem(
            title: extracted.plainTitle,
            taskDetails: extracted.taskDetails,
            completed: extracted.completed,
            isTask: true,
            moving: b2,
            to: dest
        )
        XCTAssertTrue(dest.richBodyPlainText.contains("○ Move me"))
        XCTAssertEqual(dest.textBlocks?.first?.task?.priority, .high)
        XCTAssertEqual(dest.textBlocks?.first?.id, b2.id)
        XCTAssertThrowsError(try DocsTaskMutation.appendingMovedItem(title: "Move me", taskDetails: b2.task,
                                                                    completed: false, isTask: true, moving: b2, to: dest))
        let peer = try DocsTaskMutation.appendingMovedItem(title: "Move me", taskDetails: nil,
                                                          completed: false, isTask: true, moving: TextBlock(depth: 2), to: dest)
        XCTAssertEqual(peer.textBlocks?.count, 2)
        XCTAssertEqual(peer.textBlocks?.last?.depth, 0)
        XCTAssertEqual(dest.dailyDate, tomorrow)
    }

    func testCivilDateWindowCoversDSTAndLeapDayDeterministically() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        let leap = cal.date(from: DateComponents(year: 2028, month: 2, day: 28, hour: 12))!
        let window = DocsTaskMutation.civilDateWindow(around: leap, pastDays: 1, futureDays: 2, calendar: cal)
        XCTAssertEqual(window.map(\.key), ["2028-02-27", "2028-02-28", "2028-02-29", "2028-03-01"])
    }

    // 8P.7 / R13 / A04: Tasks created inside a child page stay inside that page's subtree.
    @MainActor
    func testAppendTaskIntoChildPagePreservesSubtreeDepthAndAnchors() throws {
        let rootIntro = TextBlock(kind: .paragraph, depth: 0)
        let pageA = TextBlock(kind: .page, depth: 0)
        let aChild = TextBlock(kind: .paragraph, depth: 1)
        let pageB = TextBlock(kind: .page, depth: 0)
        let text = "Intro\nPage A\nExisting A item\nPage B"
        var doc = VeritasDocument(title: "Root", layoutMode: .textDocument, richBodyPlainText: text)
        doc.textBlocks = [rootIntro, pageA, aChild, pageB]
        let snap = makeSnapshot(text: text, blocks: doc.textBlocks!, noteID: doc.id)

        let res = try DocsTaskMutation.appendTask(
            title: "Child Task",
            details: TextBlockTask(priority: .high),
            to: doc,
            snapshot: snap,
            parentPageID: pageA.id
        )
        let updatedLines = res.note.richBodyPlainText.components(separatedBy: "\n")
        XCTAssertEqual(updatedLines, ["Intro", "Page A", "Existing A item", "○ Child Task", "Page B"])
        XCTAssertEqual(res.note.textBlocks?[3].id, res.blockID)
        XCTAssertEqual(res.note.textBlocks?[3].depth, 1)
        XCTAssertEqual(res.note.textBlocks?[3].task?.priority, .high)
    }
}
