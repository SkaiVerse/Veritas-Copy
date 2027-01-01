import XCTest
import UIKit
import DocumentModel
@testable import Veritas

final class DocsPlanningTests: XCTestCase {
    func testOptionalInsertionTimePreservesCivilDestinationAndClassicDateSearch() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        guard case .insertLink(let label, let url) = DocsDayLink.command(date, includeTime: true),
              case .insertLink(let plain, let dateURL) = DocsDayLink.command(date) else { return XCTFail() }
        XCTAssertEqual(url, dateURL)
        XCTAssertEqual(DocsDayLink.day(url), TextNoteDay(date))
        XCTAssertEqual(label, date.formatted(date: .abbreviated, time: .shortened))
        XCTAssertEqual(plain, date.formatted(date: .abbreviated, time: .omitted))
        XCTAssertTrue(TextDocSlashOption.filtered(query: "/time", timedDates: true).contains { $0.kind == .date })
        XCTAssertFalse(TextDocSlashOption.filtered(query: "/time").contains { $0.kind == .date })
    }

    @MainActor
    func testCalendarLegacySourceJumpResolvesInMemoryAndRejectsChangedMarker() async throws {
        let note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "- [ ] Old")
        let row = try XCTUnwrap(TextTaskRow.rows(in: note).first)
        XCTAssertNil(row.blockID)
        var copy = note
        let address = try DocsTaskWorkspace.locate(row, in: &copy)
        XCTAssertEqual(copy.textBlocks?.first?.id, address.blockID)
        XCTAssertNil(note.textBlocks)
        var changed = note
        changed.richBodyPlainText = "- [x] Old"
        XCTAssertThrowsError(try DocsTaskWorkspace.locate(row, in: &changed))
    }

    func testDailyPreviewSkipsNestedParagraphsAcrossAllBlockSeparators() throws {
        for separator in ["\n", "\r", "\r\n", "\u{2029}"] {
            var note = dated(TextNoteDay(Date()))
            note.richBodyPlainText = ["Root 🌊", "Private\u{2028}Still private", "", "End"].joined(separator: separator)
            note.textBlocks = [TextBlock(kind: .page), TextBlock(depth: 1), TextBlock(depth: 1), TextBlock()]
            let card = NoteCardSummary(from: note)
            let preview = try XCTUnwrap(DocsDailyPreview(note, card: card))
            XCTAssertEqual(preview.excerpt, "Root 🌊 · End", separator.debugDescription)
        }
    }

    func testDailyPreviewUsesOnlyBoundedRootTextAndTheMatchingDay() throws {
        let day = TextNoteDay(Date())
        var note = dated(day)
        note.richBodyPlainText = "Heading\nNested private\n" + String(repeating: "z", count: 500)
        note.textBlocks = [TextBlock(kind: .page), TextBlock(depth: 1), TextBlock()]
        let card = NoteCardSummary(from: note)
        let preview = try XCTUnwrap(DocsDailyPreview(note, card: card))
        XCTAssertFalse(preview.excerpt.contains("Nested private"))
        XCTAssertEqual(preview.excerpt.count, 120)
        note.dailyDate = day.adding(days: 1)
        XCTAssertNil(DocsDailyPreview(note, card: card))
    }

    @MainActor
    func testCalendarReschedulePreservesRTFAndOtherDatesOrRejectsWholeSet() async throws {
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "○ One\n- [ ] Two\n☑ Done")
        let rich = NSAttributedString(string: note.richBodyPlainText, attributes: [.font: UIFont.boldSystemFont(ofSize: 17)])
        note = try TextBlockRTF.saving(rich, into: note)
        note.textBlocks = [TextBlock(), TextBlock(), TextBlock()]
        let original = Date(timeIntervalSince1970: 1_800_000_000)
        note.textBlocks?[0].task = .init(priority: .high, scheduled: original, due: original, reminder: original)
        let rows = try TextTaskRow.checkedRows(in: note)
        let target = try XCTUnwrap(TextNoteDay(original).adding(days: 2))
        let open = rows.filter { !$0.completed }
        XCTAssertEqual(open.count, 2)
        let next = try DocsTaskWorkspace.reschedule(open, to: target, in: note)
        XCTAssertEqual(next.richBodyRTFData, note.richBodyRTFData)
        XCTAssertEqual(next.richBodyPlainText, note.richBodyPlainText)
        XCTAssertEqual(next.textBlocks?[0].task?.due, original)
        XCTAssertEqual(next.textBlocks?[0].task?.reminder, original)
        XCTAssertEqual(next.textBlocks?[0].task?.priority, .high)
        XCTAssertEqual(next.textBlocks?[1].task?.scheduled, target.date())
        XCTAssertThrowsError(try DocsTaskWorkspace.reschedule(open, to: target, in: next))
        XCTAssertThrowsError(try DocsTaskWorkspace.reschedule(rows, to: target, in: note))
        XCTAssertThrowsError(try DocsTaskWorkspace.reschedule(open + open, to: target, in: note))
    }

    @MainActor
    func testCalendarChangesOneTaskDateAndRejectsAnOldPopover() async throws {
        let scheduled = Date(timeIntervalSince1970: 1_800_000_000)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "○ Read\n○ Read")
        note.textBlocks = [TextBlock(), TextBlock()]
        note.textBlocks?[1].task = .init(priority: .high, scheduled: scheduled, reminder: scheduled)
        let row = try XCTUnwrap(TextTaskRow.rows(in: note).last)
        let details = DocsTaskTiming.assigning(nil, to: .schedule, in: row.details)
        let next = try DocsTaskWorkspace.retime(row, details: details, in: note)
        let changed = try XCTUnwrap(TextTaskRow.rows(in: next).last)
        XCTAssertEqual(changed.blockID, row.blockID)
        XCTAssertEqual(changed.details.reminder, scheduled)
        XCTAssertNil(changed.details.scheduled)
        XCTAssertEqual(changed.details.priority, .high)
        XCTAssertEqual(next.richBodyPlainText, note.richBodyPlainText)
        XCTAssertThrowsError(try DocsTaskWorkspace.retime(row, details: row.details, in: next))
    }

    func testTodayCarriesUnfinishedOnceWithoutReplacingScheduledDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let today = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 3, day: 9, hour: 12)))
        let previous = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: today))
        let day = TextNoteDay(today, zone: calendar.timeZone)
        var doc = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "○ Old\n○ Due now\n☑ Done")
        doc.textBlocks = [TextBlock(), TextBlock(), TextBlock()]
        for i in 0...2 { doc.textBlocks?[i].task = .init(scheduled: previous) }
        doc.textBlocks?[1].task?.due = today
        let rows = TextTaskRow.rows(in: doc)
        let carried = DocsPlannedTask.carried(to: day, rows: rows + rows, now: today, calendar: calendar)
        XCTAssertEqual(carried.map(\.row.title), ["Old"])
        XCTAssertEqual(carried.first?.row.details.scheduled, previous)
        XCTAssertEqual(carried.first?.badges, ["Scheduled 2026-03-08"])
        XCTAssertEqual(DocsPlannedTask.on(day, rows: rows, zone: calendar.timeZone).map(\.row.title), ["Due now"])
        let tomorrow = try XCTUnwrap(day.adding(days: 1, zone: calendar.timeZone))
        XCTAssertTrue(DocsPlannedTask.carried(to: tomorrow, rows: rows, now: today, calendar: calendar).isEmpty)
    }

    func testCalendarStartPreferenceKeepsSystemZoneAndRestoresDefault() throws {
        var system = Calendar(identifier: .gregorian)
        system.timeZone = try XCTUnwrap(TimeZone(identifier: "Pacific/Kiritimati"))
        system.firstWeekday = 1
        for weekday in [0, -1, 8] {
            XCTAssertEqual(DocsCalendarWeek.calendar(startingOn: weekday, system: system), system)
        }
        for weekday in 1...7 {
            let calendar = DocsCalendarWeek.calendar(startingOn: weekday, system: system)
            XCTAssertEqual(calendar.timeZone, system.timeZone)
            XCTAssertEqual(calendar.firstWeekday, weekday)
        }
        XCTAssertEqual(system.firstWeekday, 1)
    }

    func testWeekHandlesSkippedDayAndCountsByCivilOwnerOnce() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "Pacific/Apia"))
        cal.firstWeekday = 2
        let date = try XCTUnwrap(cal.date(from: DateComponents(year: 2011, month: 12, day: 29, hour: 12)))
        let day = TextNoteDay(date, zone: cal.timeZone)
        var note = dated(day)
        note.richBodyPlainText = "○ Open\n☑ Done\n☑ Undated"
        note.textBlocks = [TextBlock(), TextBlock(), TextBlock()]
        note.textBlocks?[0].task = .init(scheduled: date, due: date, reminder: date)
        note.textBlocks?[1].task = .init(scheduled: date)
        let rows = TextTaskRow.rows(in: note)
        let week = DocsCalendarWeek(containing: day, rows: rows + rows, calendar: cal)
        XCTAssertEqual(week.days.map(\.key), ["2011-12-26", "2011-12-27", "2011-12-28",
                                             "2011-12-29", "2011-12-31", "2012-01-01"])
        XCTAssertEqual(week.pending[day]?.map(\.title), ["Open"])
        XCTAssertEqual(week.completed[day]?.map(\.title), ["Done"])
        XCTAssertEqual(DocsPlannedTask.allCompleted(rows: rows).count, 2)
        cal.firstWeekday = 1
        let sunday = DocsCalendarWeek(containing: day, rows: [], calendar: cal)
        XCTAssertEqual(sunday.days.first?.key, "2011-12-25")
        XCTAssertEqual(sunday.days.last?.key, "2011-12-31")
        XCTAssertEqual(sunday.days.count, 6)
        let after = try XCTUnwrap(week.days.last)
        cal.firstWeekday = 2
        XCTAssertEqual(DocsCalendarWeek(containing: after, rows: [], calendar: cal).days, week.days)
        cal.firstWeekday = 6 // The missing Friday starts this civil week.
        let friday = DocsCalendarWeek(containing: after, rows: [], calendar: cal)
        XCTAssertEqual(friday.days.first?.key, "2011-12-31")
        XCTAssertEqual(friday.days.last?.key, "2012-01-05")
        XCTAssertEqual(friday.days.count, 6)
    }

    @MainActor
    func testTaskTitlesKeepInlineRunsAndRejectStaleRichText() async throws {
        let text = "○ Read 🔬 today"
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: text)
        let rich = NSMutableAttributedString(string: text)
        rich.addAttribute(.font, value: UIFont.boldSystemFont(ofSize: 22), range: (text as NSString).range(of: "Read"))
        rich.addAttribute(.backgroundColor, value: UIColor.yellow, range: (text as NSString).range(of: "today"))
        note = try TextBlockRTF.saving(rich, into: note)
        let rows = TextTaskRow.rows(in: note)
        let row = try XCTUnwrap(rows.first)
        let title = try XCTUnwrap(DocsTaskTitles.project(note, rows: rows)[row.id])
        XCTAssertEqual(String(title.characters), "Read 🔬 today")
        XCTAssertTrue(title.runs.contains { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        note.richBodyPlainText = "○ Different"
        XCTAssertTrue(DocsTaskTitles.project(note, rows: TextTaskRow.rows(in: note)).isEmpty)
    }

    @MainActor
    func testFirstInboxSaveCalendarAndAtomicMoveUseOnlyOneManagedOwner() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        try store.saveManifest(.init())
        let id = UUID()
        let day = TextNoteDay(Date())
        let target = DocsDayTaskDestination.inbox(id)
        XCTAssertFalse(target.requiresTemplateLookup)
        XCTAssertThrowsError(try DocsTaskDestinationResolver.validate(target, day: day, summaries: []))
        XCTAssertEqual(try DocsTaskDestinationResolver.validate(target, day: day, summaries: [], inboxID: id), .doc(id, nil))
        XCTAssertNil(try store.readTaskInbox())
        var notified: ManagedTaskInbox?
        XCTAssertThrowsError(try DocsTaskWorkspace.edit(owners: [id], cards: [], store: store,
            inboxID: id, didPublishInbox: { notified = $0 }) { _ in throw TextBlockError.cannotSave })
        XCTAssertNil(notified)
        XCTAssertNil(try store.readTaskInbox())
        _ = try DocsTaskWorkspace.edit(owners: [id], cards: [], store: store,
            inboxID: id, didPublishInbox: { notified = $0 }) { source in
            try DocsTaskMutation.appendTask(title: "Write", details: .init(scheduled: day.date()),
                to: source, snapshot: DocsCapture.snapshot(source)).note
        }
        let inbox = try XCTUnwrap(store.readTaskInbox())
        XCTAssertEqual(inbox.revision, notified?.revision)
        XCTAssertTrue(try store.restoreSnapshot(for: []).manifest.summaries.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.noteURL(for: id).path))
        let row = try XCTUnwrap(TextTaskRow.checkedRows(in: inbox.owner).first)
        let doc = VeritasDocument(title: "Inbox", layoutMode: .textDocument)
        let group = DocsTaskGroup(id: doc.id, title: doc.title, day: nil, rows: [])
        var transfer = DocsTaskTransfer(row: row, destination: group, inboxID: id)
        XCTAssertThrowsError(try DocsTaskWorkspace.edit(owners: [id, doc.id], cards: [], store: store,
            creating: doc, inboxID: id) { source in
            if source.id == doc.id { throw TextBlockError.cannotSave }
            return try transfer.stage(source)
        })
        XCTAssertEqual(try store.readTaskInbox(), inbox)
        _ = try DocsTaskWorkspace.edit(owners: [id, doc.id], cards: [], store: store,
            creating: doc, inboxID: id) { try transfer.stage($0) }
        let reopened = VeritasLibraryStore(rootDirectory: root)
        let catalog = try reopened.restoreSnapshot(for: []).manifest
        XCTAssertEqual(catalog.summaries.map(\.id), [doc.id])
        XCTAssertEqual(catalog.taskInbox?.owner.id, id)
        XCTAssertEqual(catalog.taskInbox?.owner.richBodyPlainText, "")
        XCTAssertEqual(try reopened.loadDocument(id: doc.id).textBlocks?.first?.id, row.blockID)
    }

    @MainActor
    func testExplicitMoveToNewDocChecksBothDiskAndCatalog() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let source = dated(TextNoteDay(Date()))
        let newDoc = VeritasDocument(title: "Fresh", layoutMode: .textDocument)
        let cards = [NoteCardSummary(from: source)]
        try store.saveDocument(source)
        try store.saveManifest(.init(summaries: cards))
        let row = try XCTUnwrap(TextTaskRow.rows(in: store.loadDocument(id: source.id)).first)
        let target = DocsTaskGroup(id: newDoc.id, title: newDoc.title, day: nil, rows: [])
        var move = DocsTaskTransfer(row: row, destination: target)
        let ids = [source.id, newDoc.id]
        XCTAssertThrowsError(try DocsTaskWorkspace.edit(owners: ids, cards: cards, store: store, creating: newDoc) { note in
            if note.id == newDoc.id { throw TextBlockError.cannotSave }
            return try move.stage(note)
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.noteURL(for: newDoc.id).path))
        XCTAssertEqual(try store.loadDocument(id: source.id).richBodyPlainText, source.richBodyPlainText)
        _ = try DocsTaskWorkspace.edit(owners: ids, cards: cards, store: store, creating: newDoc) { try move.stage($0) }
        XCTAssertEqual(try store.loadDocument(id: newDoc.id).textBlocks?.first?.id, row.blockID)
        XCTAssertThrowsError(try store.taskEditSnapshot(for: ids, creating: newDoc.id))
        try store.saveManifest(.init(summaries: cards))
        XCTAssertThrowsError(try store.taskEditSnapshot(for: ids, creating: newDoc.id))
    }

    @MainActor
    func testManagedInboxPrependsRichTaskAndRoundTripsWithoutMovingExistingAnchors() throws {
        let title = "☑ Send 🧪"
        var inbox = VeritasDocument(title: "Inbox", layoutMode: .textDocument, richBodyPlainText: title)
        let date = Date(timeIntervalSince1970: 12345)
        let event = TextTaskCompletion(at: date)
        var task = TextBlock()
        task.task = .init(priority: .high, scheduled: date, due: date, reminder: date)
        task.taskCompletion = event
        inbox.textBlocks = [task]
        let rich = NSAttributedString(string: title, attributes: [.font: UIFont.boldSystemFont(ofSize: 18)])
        inbox = try TextBlockRTF.saving(rich, into: inbox)
        let row = try XCTUnwrap(TextTaskRow.checkedRows(in: inbox).first)
        var doc = VeritasDocument(title: "Inbox", layoutMode: .textDocument, richBodyPlainText: "Page\nBody")
        let original = [TextBlock(kind: .page), TextBlock(depth: 1)]
        doc.textBlocks = original
        doc.images = [.init(assetFilename: "image.png", rect: RectD(x: 0, y: 0, width: 100, height: 80),
                            pageIndex: 0, textWrapMode: .breakText, placement: .anchored, anchorCharIndex: 0)]
        doc.tables = [.init(rect: RectD(x: 0, y: 0, width: 300, height: 80),
                            placement: .anchored, anchorCharIndex: 5)]
        try doc.setCollectionReferences([.init(collectionID: UUID(), viewID: UUID(), placement: .init(.text(6)))])
        let target = DocsTaskGroup(id: doc.id, title: doc.title, day: nil, rows: [])
        var transfer = DocsTaskTransfer(row: row, destination: target, inboxID: inbox.id)
        let emptied = try transfer.stage(inbox)
        XCTAssertTrue(emptied.richBodyPlainText.isEmpty)
        let result = try transfer.stage(doc)
        XCTAssertEqual(result.richBodyPlainText, title + "\nPage\nBody")
        XCTAssertEqual(result.textBlocks, [task] + original)
        let offset = title.utf16.count + 1
        XCTAssertEqual(result.images.first?.anchorCharIndex, offset)
        XCTAssertEqual(result.tables.first?.anchorCharIndex, offset + 5)
        XCTAssertEqual(result.collectionReferences.first?.position(in: result).textIndex, offset + 6)
        let body = try DocsCapture.snapshot(result)
        let font = try XCTUnwrap(body.rich.attribute(.font, at: 2, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
        let arrived = try XCTUnwrap(TextTaskRow.checkedRows(in: result).first)
        XCTAssertEqual(arrived.completion, event)
        XCTAssertEqual(arrived.details, row.details)
        XCTAssertNil(arrived.pageID)
        let duplicate = try DocsTaskWorkspace.duplicate(arrived, in: result)
        XCTAssertEqual(try TextTaskRow.checkedRows(in: duplicate).compactMap(\.completion), [event])

        let destination = DocsTaskGroup(id: inbox.id, title: inbox.title, day: nil, rows: [])
        var back = DocsTaskTransfer(row: arrived, destination: destination, inboxID: inbox.id)
        let restored = try back.stage(result)
        XCTAssertEqual(restored.textBlocks, original)
        XCTAssertEqual(restored.images.first?.anchorCharIndex, 0)
        XCTAssertEqual(restored.tables.first?.anchorCharIndex, 5)
        XCTAssertEqual(restored.collectionReferences, doc.collectionReferences)
        let returned = try back.stage(emptied)
        XCTAssertEqual(returned.richBodyPlainText, title)
        XCTAssertEqual(returned.textBlocks, [task])
    }

    @MainActor
    func testMoveIntoPopulatedInboxRejectsCompletionCollisionAndPreservesRootTask() throws {
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Group\n☑ Review")
        var task = TextBlock(depth: 1)
        task.taskCompletion = TextTaskCompletion(at: Date())
        note.textBlocks = [TextBlock(kind: .page), task]
        let row = try XCTUnwrap(TextTaskRow.checkedRows(in: note).first)
        var inbox = VeritasDocument(title: "Inbox", layoutMode: .textDocument, richBodyPlainText: "☑ Review")
        var existing = TextBlock()
        existing.taskCompletion = task.taskCompletion
        inbox.textBlocks = [existing]
        let target = DocsTaskGroup(id: inbox.id, title: inbox.title, day: nil, rows: [])
        var transfer = DocsTaskTransfer(row: row, destination: target, inboxID: inbox.id)
        _ = try transfer.stage(note)
        XCTAssertThrowsError(try transfer.stage(inbox))
        existing.taskCompletion = nil
        inbox.textBlocks = [existing]
        let result = try transfer.stage(inbox)
        XCTAssertEqual(result.textBlocks, [existing, task.movedToDocumentRoot()])
        XCTAssertEqual(result.richBodyPlainText, "☑ Review\n☑ Review")
    }

    @MainActor
    func testTaskTransferKeepsReminderAndRejectsWrongOwnerOrRepeatedBlock() async throws {
        let source = dated(TextNoteDay(Date()))
        var original = source
        original.textBlocks?[0].task = .init(priority: .low, reminder: Date())
        let destination = dated(TextNoteDay(Date()))
        let row = try XCTUnwrap(TextTaskRow.rows(in: original).first)
        let group = try XCTUnwrap(DocsTaskGroup.grouped(TextTaskRow.rows(in: destination)).first)
        var transfer = DocsTaskTransfer(row: row, destination: group)
        XCTAssertThrowsError(try transfer.stage(destination))
        let removed = try transfer.stage(original)
        XCTAssertTrue(TextTaskRow.rows(in: removed).isEmpty)
        let moved = try transfer.stage(destination)
        let arrived = try XCTUnwrap(TextTaskRow.rows(in: moved).last)
        XCTAssertEqual(arrived.noteID, destination.id)
        XCTAssertEqual(arrived.blockID, row.blockID)
        XCTAssertEqual(arrived.details, row.details)
        XCTAssertThrowsError(try transfer.stage(moved))
    }

    @MainActor
    func testLibraryDuplicateKeepsNestedOwnerAndLeavesOnlyOriginalAlert() async throws {
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Page\n○ Review\nOther")
        let page = TextBlock(kind: .page)
        var task = TextBlock(depth: 1)
        task.task = .init(priority: .high, scheduled: Date(), reminder: Date())
        note.textBlocks = [page, task, TextBlock()]
        let row = try XCTUnwrap(TextTaskRow.rows(in: note).first)
        let result = try DocsTaskWorkspace.duplicate(row, in: note)
        XCTAssertEqual(result.richBodyPlainText, "Page\n○ Review\n○ Review\nOther")
        let projected = try TextTaskRow.checkedRows(in: result)
        XCTAssertEqual(projected.map(\.pageID), [page.id, page.id])
        XCTAssertNotEqual(projected.first?.blockID, projected.last?.blockID)
        XCTAssertEqual(projected.compactMap(TextBlockReminder.init).map(\.address.blockID), [task.id])
        XCTAssertEqual(projected.last?.details, TextBlockTask())
    }

    @MainActor
    func testTaskBatchRejectsLastStaleOwnerAndKeepsLegacyAnchors() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var first = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "- [ ] A\n- [ ] B\nTail")
        first.images = [.init(assetFilename: "fixture.jpg", rect: RectD(x: 0, y: 0, width: 50, height: 50),
                              pageIndex: 0, textWrapMode: .breakText, placement: .anchored, anchorCharIndex: 16)]
        var second = dated(TextNoteDay(Date()))
        let cards = [first, second].map { NoteCardSummary(from: $0) }
        try store.saveDocument(first)
        try store.saveDocument(second)
        try store.saveManifest(.init(summaries: cards))
        let a = TextTaskRow.rows(in: try store.loadDocument(id: first.id))
        let b = TextTaskRow.rows(in: try store.loadDocument(id: second.id))
        second.richBodyPlainText = "○ Changed"
        try store.saveDocument(second)
        XCTAssertThrowsError(try DocsTaskWorkspace.edit(owners: [first.id, second.id], cards: cards, store: store) { doc in
            try TextTaskDraft.setting(true, rows: doc.id == first.id ? a : b, in: doc)
        })
        let original = try store.loadDocument(id: first.id)
        XCTAssertEqual(original.richBodyPlainText, first.richBodyPlainText)
        let done = try TextTaskDraft.setting(true, rows: a, in: original)
        XCTAssertEqual(done.richBodyPlainText, "☑ A\n☑ B\nTail")
        XCTAssertEqual(done.images.first?.anchorCharIndex, 8)
        XCTAssertThrowsError(try TextTaskDraft.setting(true, rows: a + a, in: original))
    }

    func testPinnedTaskGroupsStayUniqueAndRespectTwentyWithoutEviction() throws {
        let ids = (0..<21).map { _ in UUID() }
        var pins = DocsTaskPins("invalid")
        for id in ids { pins.toggle(id) }
        XCTAssertEqual(pins.ids, Array(ids.prefix(20)))
        pins = DocsTaskPins(pins.encoded)
        pins.toggle(ids[1])
        pins.toggle(ids[20])
        XCTAssertEqual(pins.ids.last, ids[20])
        let groups = ids.map { DocsTaskGroup(id: $0, title: "Same", day: nil, rows: []) }
        let sorted = pins.ordered([groups[1], groups[2]], includeEmptyFrom: groups)
        XCTAssertEqual(sorted.map(\.id), pins.ids + [ids[1]])
        XCTAssertEqual(pins.ordered([groups[1]], includeEmptyFrom: []).map(\.id), [ids[1]])
    }

    func testTaskDestinationIndexKeepsEmptyDocsButNeverTemplates() throws {
        let empty = VeritasDocument(title: "List", layoutMode: .textDocument, richBodyPlainText: "No tasks")
        let daily = dated(TextNoteDay(Date()))
        var template = dated(TextNoteDay(Date()))
        template.isContentTemplate = true
        let all = [empty, daily, template]
        let scan = try DocsTaskScan.scan(all.map { NoteCardSummary(from: $0) }, previous: .init(), live: [:]) { id in
            try XCTUnwrap(all.first { $0.id == id })
        }
        XCTAssertEqual(Set(scan.destinations.map(\.id)), [daily.id, empty.id])
        XCTAssertEqual(scan.rows.map(\.noteID), [daily.id])
    }

    func testDateOnlyTaskControlsUseTheWholeLocalDayAcrossBothDSTChanges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        for (month, day) in [(3, 8), (11, 1)] {
            let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: day,
                                                                      hour: 14, minute: 17)))
            let interval = try XCTUnwrap(calendar.dateInterval(of: .day, for: now))
            let due = try XCTUnwrap(DocsTaskTiming.initialDate(for: .deadline, now: now, calendar: calendar))
            let scheduled = try XCTUnwrap(DocsTaskTiming.initialDate(for: .schedule, now: now, calendar: calendar))
            XCTAssertEqual(due, interval.end.addingTimeInterval(-1))
            XCTAssertEqual(calendar.component(.hour, from: scheduled), 12)
            XCTAssertEqual(calendar.component(.minute, from: scheduled), 0)
            XCTAssertEqual(DocsTaskTiming.date(interval.start, for: .deadline, calendar: calendar), due)
            XCTAssertEqual(DocsTaskTiming.initialDate(for: .reminder, now: now, calendar: calendar),
                           now.addingTimeInterval(3600))
            XCTAssertEqual(DocsTaskTiming.date(now, for: .reminder, calendar: calendar), now)
        }
    }

    func testTaskPopoverUsesCalendarWeekAndIndependentDayBoundaries() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let day = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 3, day: 8)))
        let start = try XCTUnwrap(DocsTaskTiming.date(day, for: .schedule, calendar: cal))
        let end = try XCTUnwrap(DocsTaskTiming.date(day, for: .deadline, calendar: cal))
        let next = try XCTUnwrap(DocsTaskTiming.nextWeek(from: day, calendar: cal))
        XCTAssertEqual(cal.component(.hour, from: start), 12)
        XCTAssertEqual(end.addingTimeInterval(1), next)
        XCTAssertEqual(next.timeIntervalSince(day), 23 * 3600)
        let original = TextBlockTask(priority: .low, scheduled: start, due: end, reminder: next)
        let cleared = DocsTaskTiming.assigning(nil, to: .deadline, in: original)
        XCTAssertEqual(cleared, TextBlockTask(priority: .low, scheduled: start, reminder: next))
    }

    @MainActor
    func testCreateInExistingTaskGroupReturnsOnlyNewRootAddress() async throws {
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Page\n○ Same")
        let child = TextBlock(depth: 1)
        note.textBlocks = [TextBlock(kind: .page), child]
        let result = try DocsTaskMutation.appendTask(title: "Same", details: .init(priority: .high),
                                                     to: note, snapshot: DocsCapture.snapshot(note))
        let tasks = try TextTaskRow.checkedRows(in: result.note)
        XCTAssertEqual(tasks.compactMap(\.blockID), [child.id, result.blockID])
        XCTAssertNil(tasks.last?.pageID)
        XCTAssertEqual(tasks.last?.details.priority, .high)
        XCTAssertEqual(tasks.last?.noteID, note.id)
    }

    @MainActor
    func testTaskSessionSelectsExactLegacyRowAndTruncatesDatesOnlyOnCommit() async throws {
        var source = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "○ One\n○ Two")
        let row = try XCTUnwrap(TextTaskRow.rows(in: source).first)
        let session = try DocsTaskSession(row: row, source: source)
        var draft = TextTaskDraft(session.snapshot, recognizeLegacy: true)
        draft.editedTitle = "Changed"
        draft.details.scheduled = Date(timeIntervalSince1970: 123.5)
        draft.details.due = Date(timeIntervalSince1970: 300.75)
        draft.details.reminder = Date(timeIntervalSince1970: 200.25)
        let saved = try session.applying(draft, remove: false, to: source)
        XCTAssertNil(source.textBlocks)
        XCTAssertEqual(saved.richBodyPlainText, "○ Changed\n○ Two")
        let changed = try XCTUnwrap(TextTaskRow.rows(in: saved).first)
        XCTAssertEqual(changed.details.scheduled?.timeIntervalSince1970, 123)
        XCTAssertEqual(changed.details.due?.timeIntervalSince1970, 300)
        XCTAssertEqual(changed.details.reminder?.timeIntervalSince1970, 200)
        XCTAssertEqual(draft.details.reminder?.timeIntervalSince1970, 200.25)
        source.richBodyPlainText = "○ New\n○ Two"
        XCTAssertThrowsError(try session.applying(draft, remove: false, to: source))
    }

    @MainActor
    func testLibraryCheckboxPublishesAndReopensOnlyTheSelectedTask() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Page\n○ Same\n○ Same")
        let block = TextBlock(depth: 1)
        note.textBlocks = [TextBlock(kind: .page), TextBlock(depth: 1), block]
        note.textBlocks?[2].task = .init(priority: .high, scheduled: Date(), reminder: Date())
        try store.saveDocument(note)
        let cards = [NoteCardSummary(from: note)]
        try store.saveManifest(.init(summaries: cards))
        let before = try XCTUnwrap(TextTaskRow.rows(in: store.loadDocument(id: note.id)).last)
        _ = try DocsTaskWorkspace.edit(owners: [note.id], cards: cards, store: store) {
            try DocsTaskWorkspace.toggle(before, in: $0)
        }
        let checked = try store.loadDocument(id: note.id)
        XCTAssertEqual(checked.richBodyPlainText, "Page\n○ Same\n☑ Same")
        XCTAssertThrowsError(try DocsTaskWorkspace.toggle(before, in: checked))
        let done = try XCTUnwrap(TextTaskRow.rows(in: checked).last)
        XCTAssertEqual(done.details, before.details)
        let next = try store.taskEditSnapshot(for: [note.id]).manifest
        _ = try DocsTaskWorkspace.edit(owners: [note.id], cards: next.summaries, store: store) {
            try DocsTaskWorkspace.toggle(done, in: $0)
        }
        let reopened = try store.loadDocument(id: note.id)
        XCTAssertEqual(reopened.richBodyPlainText, note.richBodyPlainText)
        XCTAssertEqual(reopened.textBlocks?.last?.id, block.id)
    }

    @MainActor
    func testWorkspaceRejectsMissingCatalogAndCompetingOwnerBeforePublishing() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let note = dated(TextNoteDay(Date()))
        let card = NoteCardSummary(from: note)
        try store.saveDocument(note)
        XCTAssertThrowsError(try store.taskEditSnapshot(for: [note.id]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("manifest.json").path))
        try store.saveManifest(.init(summaries: [card, card]))
        XCTAssertThrowsError(try store.taskEditSnapshot(for: [note.id]))
        try store.saveManifest(.init(summaries: [card]))
        let row = try XCTUnwrap(TextTaskRow.rows(in: store.loadDocument(id: note.id)).first)
        XCTAssertThrowsError(try DocsTaskWorkspace.edit(owners: [note.id], cards: [card], store: store) { source in
            var current = source
            _ = try DocsTaskWorkspace.locate(row, in: &current)
            current.richBodyPlainText = "○ Newer"
            try store.saveDocument(current)
            return source
        })
        var latest = try store.loadDocument(id: note.id)
        XCTAssertEqual(latest.richBodyPlainText, "○ Newer")
        XCTAssertThrowsError(try DocsTaskWorkspace.locate(row, in: &latest))
        store.scheduleSaveDocument(latest, debounce: 60)
        XCTAssertThrowsError(try store.taskEditSnapshot(for: [note.id]))
        try store.flushPendingSavesOrThrow(for: note.id)
    }

    func testTaskGroupsKeepDistinctOwnersAndSourceOrder() throws {
        let day = TextNoteDay(Date())
        var first = dated(day)
        first.richBodyPlainText = "○ One\n○ Two"
        first.textBlocks = [TextBlock(), TextBlock()]
        let second = dated(day)
        let groups = DocsTaskGroup.grouped(TextTaskRow.rows(in: first) + TextTaskRow.rows(in: second))
        XCTAssertEqual(groups.map(\.id), [first.id, second.id])
        XCTAssertEqual(groups.map(\.day), [day, day])
        XCTAssertEqual(groups.first?.rows.map(\.title), ["One", "Two"])
        XCTAssertEqual(groups.last?.rows.map(\.title), ["First"])
        XCTAssertTrue(DocsTaskGroup.grouped([]).isEmpty)
    }

    @MainActor
    func testVisibleInspectorAndLibraryTasksShareIDsAndSkipBlankLines() async throws {
        let body = "○   \n☐ A\n\t- [ ] B\n  - [X] C\n✓ D\n☑ E\n○ F\nPlain"
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: body)
        var blocks = TextBlockIndex(body).blocks
        blocks[2].task = .init(priority: .high)
        blocks[7].task = .init(priority: .high)
        note.textBlocks = blocks
        let rows = TextTaskRow.rows(in: note)
        let items = DocsInspectorProjection.tasks(document: note, snapshot: try DocsCapture.snapshot(note))
        XCTAssertEqual(rows.map(\.title), ["A", "B", "C", "D", "E", "F"])
        XCTAssertEqual(rows.compactMap(\.blockID), items.map(\.id))
        XCTAssertEqual(rows.map(\.completed), [false, false, true, true, true, false])
        XCTAssertEqual(rows.map(\.completed), items.map(\.isCompleted))
        var index = TextBlockIndex(body, saved: blocks)
        index.removeDetachedTasks(in: body)
        XCTAssertEqual(index.blocks[2].task?.priority, .high)
        XCTAssertNil(index.blocks[7].task)
    }

    @MainActor
    func testLegacyToggleKeepsFormattedTitleAndFollowingAnchor() async throws {
        let text = "  - [X] Check 🔬\nNext"
        let block = TextBlock()
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: text)
        note.textBlocks = [block, TextBlock()]
        let start = (text as NSString).range(of: "Next").location
        note.images = [.init(assetFilename: "fixture.jpg", rect: RectD(x: 0, y: 0, width: 50, height: 50),
                             pageIndex: 0, textWrapMode: .breakText, placement: .anchored, anchorCharIndex: start)]
        let rich = NSMutableAttributedString(string: text)
        rich.addAttribute(.link, value: try XCTUnwrap(URL(string: "https://example.com")),
                          range: (text as NSString).range(of: "Check"))
        let snapshot = TextBlockSnapshot(noteID: note.id, index: TextBlockIndex(text, saved: note.textBlocks),
                                         rich: rich, caret: 0)
        let result = try DocsTaskMutation.toggleTaskCompletion(blockID: block.id, in: note, snapshot: snapshot)
        XCTAssertEqual(result.richBodyPlainText, "○   Check 🔬\nNext")
        XCTAssertEqual(result.images.first?.anchorCharIndex, start - 4)
        XCTAssertEqual(result.textBlocks?.first?.id, block.id)
        let reopened = try DocsCapture.snapshot(result)
        XCTAssertNotNil(reopened.rich.attribute(.link, at: 4, effectiveRange: nil))
    }

    func testReminderProjectionUsesIdenticalOwnersWithoutIncludingUnscheduledOrCompleted() throws {
        var note = dated(TextNoteDay(Date()))
        note.textBlocks?[0].task = TextBlockTask(reminder: Date())
        var done = dated(TextNoteDay(Date()))
        done.richBodyPlainText = "☑ First"
        done.textBlocks?[0].task = TextBlockTask(reminder: Date())
        let plain = dated(TextNoteDay(Date()))
        let docs = [note, done, plain]
        let cards = docs.map { NoteCardSummary(from: $0) }
        func load(_ id: UUID) throws -> VeritasDocument { try XCTUnwrap(docs.first { $0.id == id }) }
        let list = try DocsTaskScan.scan(cards, previous: .init(), live: [:], load: load)
        let alerts = try DocsTaskScan.scan(cards, previous: .init(), live: [:], remindersOnly: true, load: load)
        XCTAssertEqual(list.remindersByOwner, alerts.remindersByOwner)
        XCTAssertEqual(Set(alerts.remindersByOwner.keys), [note.id])
        XCTAssertNil(alerts.entries[plain.id])
    }

    // TK-10, TK-14, TK-15, TK-17, TK-27. No notifications or live Library writes.
    func testManagedInboxScanDoesNotUseAnOrdinaryDocumentOrCachedRows() throws {
        var hidden = VeritasDocument(title: "Inbox", layoutMode: .textDocument, richBodyPlainText: "○ Private")
        hidden.textBlocks = TextBlockIndex(hidden.richBodyPlainText).blocks
        hidden.textBlocks?[0].task = TextBlockTask(reminder: Date(timeIntervalSince1970: 2_000_000_000))
        let inbox = try ManagedTaskInbox(owner: hidden)
        let regular = VeritasDocument(title: "Inbox", layoutMode: .textDocument, richBodyPlainText: "○ Ordinary")
        let cards = [NoteCardSummary(from: regular)]
        let list = try DocsTaskScan.scan(cards, previous: .init(), live: [:], includeTitles: true,
                                         readInbox: { inbox }) { id in
            XCTAssertEqual(id, regular.id)
            return regular
        }
        XCTAssertEqual(list.inboxID, hidden.id)
        XCTAssertFalse(list.inboxUnavailable)
        XCTAssertEqual(list.destinations.map(\.id), [regular.id])
        XCTAssertEqual(Set(list.rows.map(\.noteID)), Set([regular.id, hidden.id]))
        let alerts = try DocsTaskScan.scan([], previous: .init(), live: [:], remindersOnly: true,
                                           readInbox: { inbox }) { _ in XCTFail(); return regular }
        XCTAssertEqual(list.remindersByOwner, alerts.remindersByOwner)
        XCTAssertEqual(alerts.remindersByOwner[hidden.id]?.first?.address.noteID, hidden.id)
        hidden.richBodyPlainText = "☑ Private"
        let latest = try ManagedTaskInbox(owner: hidden)
        let updated = try DocsTaskScan.scan(cards, previous: list, live: [:],
                                            readInbox: { latest }) { _ in XCTFail(); return regular }
        XCTAssertTrue(updated.remindersByOwner.isEmpty)
        XCTAssertEqual(updated.entries[hidden.id]?.rows.first?.completed, true)
        let failed = try DocsTaskScan.scan(cards, previous: list, live: [:],
                                           readInbox: { throw DocsPlanningError.changed }) { _ in XCTFail(); return regular }
        XCTAssertNil(failed.inboxID)
        XCTAssertTrue(failed.inboxUnavailable)
        XCTAssertEqual(failed.failed, 1)
        XCTAssertEqual(failed.rows.map(\.noteID), [regular.id])
        let duplicate = try DocsTaskScan.scan([NoteCardSummary(from: hidden)], previous: list, live: [:],
                                              readInbox: { latest }) { _ in XCTFail(); return hidden }
        XCTAssertTrue(duplicate.inboxUnavailable)
        XCTAssertEqual(duplicate.failed, 1)
        XCTAssertTrue(duplicate.rows.isEmpty)
        XCTAssertThrowsError(try DocsTaskScan.scan([], previous: list, live: [:],
                                                   readInbox: { throw CancellationError() }) { _ in XCTFail(); return hidden })
    }

    func testTaskScanSeparatesMissingOwnerFromHealthyEmptyAndPartialResults() throws {
        let note = dated(TextNoteDay(Date()))
        let other = dated(TextNoteDay(Date()))
        let card = NoteCardSummary(from: note)
        let missing = try DocsTaskScan.scan([card], previous: .init(), live: [:]) { _ in other }
        XCTAssertTrue(missing.unavailable)
        XCTAssertTrue(missing.rows.isEmpty)
        let partial = try DocsTaskScan.scan([card, card, NoteCardSummary(from: other)], previous: missing,
                                            live: [other.id: note]) { _ in note }
        XCTAssertFalse(partial.unavailable)
        XCTAssertEqual(partial.failed, 1)
        XCTAssertEqual(partial.rows.map(\.noteID), [note.id])
        XCTAssertFalse(DocsTaskScan().unavailable)
    }

    private func dated(_ day: TextNoteDay) -> VeritasDocument {
        var note = VeritasDocument(title: "Restored", layoutMode: .textDocument, richBodyPlainText: "○ First")
        note.dailyDate = day
        note.textBlocks = [TextBlock()]
        return note
    }

    func testDuplicateDayRequiresSelectedIdentityEvenAfterRestoreOrTrash() throws {
        let day = TextNoteDay(Date())
        let first = dated(day), second = dated(day)
        let a = NoteCardSummary(from: first), b = NoteCardSummary(from: second)
        let index = DailyNoteIndex([a, a, b])
        XCTAssertThrowsError(try DocsDailyPlan.choice(day, id: nil, in: index))
        XCTAssertThrowsError(try DocsDailyPlan.choice(day, id: UUID(), in: index))
        XCTAssertEqual(try DocsDailyPlan.choice(day, id: second.id, in: index), b)
        XCTAssertThrowsError(try DocsDailyPlan.choice(day, id: second.id, in: DailyNoteIndex([a])))
        XCTAssertThrowsError(try DocsDailyPlan.choice(day, id: nil, in: DailyNoteIndex([b])))
        XCTAssertNil(try DocsDailyPlan.choice(day, id: nil, in: DailyNoteIndex([])))
    }

    func testIndependentCivilDaysAndCombinedBadgesKeepOneTask() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let monday = try JSONDecoder().decode(TextNoteDay.self, from: Data("\"2026-03-02\"".utf8))
        let tuesday = try XCTUnwrap(monday.adding(days: 1, zone: zone))
        let friday = try XCTUnwrap(monday.adding(days: 4, zone: zone))
        var note = dated(monday)
        var block = TextBlock()
        block.task = .init(scheduled: monday.date(in: zone), due: friday.date(in: zone), reminder: tuesday.date(in: zone))
        note.textBlocks = [block]
        let rows = TextTaskRow.rows(in: note)
        for (day, badges) in [(monday, ["Daily", "Scheduled"]), (tuesday, ["Reminder"]), (friday, ["Due"])] {
            let items = DocsPlannedTask.on(day, rows: rows + rows, zone: zone)
            XCTAssertEqual(items.count, 1)
            XCTAssertEqual(items.first?.badges, badges)
            XCTAssertEqual(items.first?.row.blockID, block.id)
        }
        block.task = .init(scheduled: monday.date(in: zone), due: monday.date(in: zone), reminder: monday.date(in: zone))
        note.textBlocks = [block]
        XCTAssertEqual(DocsPlannedTask.on(monday, rows: TextTaskRow.rows(in: note), zone: zone).first?.badges,
                       ["Daily", "Scheduled", "Due", "Reminder"])
        note.richBodyPlainText = "☑ First"
        XCTAssertTrue(DocsPlannedTask.on(monday, rows: TextTaskRow.rows(in: note), zone: zone).isEmpty)
    }

    func testIncrementalScanRetriesFailuresAndNeverReusesRetiredLiveBody() throws {
        let day = TextNoteDay(Date())
        let a = dated(day), b = dated(day)
        let board = VeritasDocument(layoutMode: .whiteboard)
        let cards = [a, b, a, board].map { NoteCardSummary(from: $0) }
        let partial = try DocsTaskScan.scan(cards, previous: .init(), live: [:]) { id in
            if id == a.id { return a }
            throw CocoaError(.fileReadNoSuchFile)
        }
        XCTAssertEqual(partial.failed, 1)
        XCTAssertEqual(partial.reads, 2)
        let retry = try DocsTaskScan.scan(cards, previous: partial, live: [:]) { id in
            XCTAssertEqual(id, b.id)
            return b
        }
        XCTAssertEqual(retry.reads, 1)
        XCTAssertEqual(retry.failed, 0)
        var live = a
        live.richBodyPlainText = "○ Changed"
        let mounted = try DocsTaskScan.scan(cards, previous: retry, live: [a.id: live]) { _ in XCTFail(); return b }
        XCTAssertEqual(mounted.entries[a.id]?.rows.first?.title, "Changed")
        let reopened = try DocsTaskScan.scan([cards[0]], previous: mounted, live: [:]) { _ in a }
        XCTAssertEqual(reopened.reads, 1)
        XCTAssertEqual(reopened.entries[a.id]?.rows.first?.title, "First")
        XCTAssertNil(reopened.entries[b.id])
    }

    @MainActor
    func testChildCaptureKeepsSiblingAnchorsStylesAndTrailingBlank() async throws {
        let parent = TextBlock(kind: .page), child = TextBlock(depth: 1), next = TextBlock(kind: .page)
        let body = "A\nChild\nB"
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: body)
        note.textBlocks = [parent, child, next]
        note.images = [.init(assetFilename: "test.jpg", rect: RectD(x: 0, y: 0, width: 50, height: 50),
                             pageIndex: 0, textWrapMode: .breakText, placement: .anchored, anchorCharIndex: 8)]
        let snapshot = try DocsCapture.snapshot(note)
        let payload = DocsCapture(text: "One\nTwo")
        XCTAssertThrowsError(try payload.append(to: note, snapshot: snapshot, page: UUID()))
        let result = try payload.append(to: note, snapshot: snapshot, page: parent.id)
        XCTAssertEqual(result.note.richBodyPlainText, "A\nChild\nOne\nTwo\nB")
        XCTAssertEqual(result.note.textBlocks?.map(\.depth), [0, 1, 1, 1, 0])
        XCTAssertEqual(result.note.textBlocks?.last?.id, next.id)
        XCTAssertEqual(result.note.images.first?.anchorCharIndex, 16)
        let blank = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Intro\n")
        let task = try DocsTaskMutation.appendTask(title: "Call", details: .init(priority: .high),
                                                  to: blank, snapshot: DocsCapture.snapshot(blank))
        XCTAssertEqual(task.note.richBodyPlainText, "Intro\n\n○ Call")
        XCTAssertEqual(TextTaskRow.rows(in: task.note).first?.details.priority, .high)
    }

    @MainActor
    func testWebLinkRoundTripAndInvalidCaptureGuards() async throws {
        let note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Intro")
        let snapshot = try DocsCapture.snapshot(note)
        let draft = DocsCapture(kind: .link, text: "https://example.org/path")
        let result = try draft.append(to: note, snapshot: snapshot, page: nil)
        let loaded = try DocsCapture.snapshot(result.note)
        XCTAssertNotNil(loaded.rich.attribute(.link, at: 6, effectiveRange: nil))
        XCTAssertThrowsError(try DocsCapture(kind: .link, text: "file:///test").append(to: note, snapshot: snapshot, page: nil))
        XCTAssertThrowsError(try DocsCapture(kind: .image).append(to: note, snapshot: snapshot, page: nil))
        var corrupt = note
        corrupt.textBlocks = [TextBlock(), TextBlock()]
        XCTAssertThrowsError(try DocsCapture.snapshot(corrupt))
        var board = note
        board.layoutMode = .whiteboard
        XCTAssertThrowsError(try draft.append(to: board, snapshot: snapshot, page: nil))
    }

    @MainActor
    func testMovingMiddleTaskPreservesBothNeighborsAndDetails() async throws {
        var source = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Before\n○ Move\nAfter")
        var task = TextBlock()
        task.task = .init(priority: .high)
        source.textBlocks = [TextBlock(), task, TextBlock()]
        let result = try DocsTaskMutation.extractBlock(blockID: task.id, from: source, snapshot: DocsCapture.snapshot(source))
        XCTAssertEqual(result.sourceAfterRemoval.richBodyPlainText, "Before\nAfter")
        XCTAssertEqual(result.taskDetails.priority, .high)
        XCTAssertEqual(result.sourceAfterRemoval.textBlocks?.last?.id, source.textBlocks?.last?.id)
    }

    @MainActor
    func testCivilLinkSurvivesRTFAndDSTWithoutRewritingProse() async throws {
        let day = try JSONDecoder().decode(TextNoteDay.self, from: Data("\"2026-03-08\"".utf8))
        let zone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        XCTAssertEqual(day.adding(days: 1, zone: zone)?.key, "2026-03-09")
        let body = NSMutableAttributedString(string: "March 8 / March 8")
        body.addAttribute(.link, value: DocsDayLink.url(day), range: NSRange(location: 10, length: 7))
        let note = try TextBlockRTF.saving(body, into: VeritasDocument(layoutMode: .textDocument))
        let rich = try DocsCapture.snapshot(note).rich
        XCTAssertNil(rich.attribute(.link, at: 0, effectiveRange: nil))
        let value = rich.attribute(.link, at: 10, effectiveRange: nil)
        let link = try XCTUnwrap((value as? URL) ?? (value as? String).flatMap(URL.init(string:)))
        XCTAssertEqual(DocsDayLink.day(link), day)
        XCTAssertNil(DocsDayLink.day(try XCTUnwrap(URL(string: "https://daily/2026-03-08"))))
        XCTAssertEqual(note.richBodyPlainText, body.string)
    }

    @MainActor
    func testPhotoCaptureDeduplicatesAndAnchorsOnChildLine() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let page = TextBlock(kind: .page)
        var note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "Page")
        note.textBlocks = [page]
        try store.saveDocument(note)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 30, height: 20)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 30, height: 20))
        }
        let draft = DocsCapture(kind: .image, photo: image)
        let snap = try DocsCapture.snapshot(note)
        let first = try draft.append(to: note, snapshot: snap, page: page.id, store: store)
        let second = try draft.append(to: note, snapshot: snap, page: page.id, store: store)
        let asset = try XCTUnwrap(first.note.images.first)
        XCTAssertTrue(asset.isAnchored)
        XCTAssertEqual(asset.anchorCharIndex, 5)
        XCTAssertEqual(first.note.textBlocks?.last?.depth, 1)
        XCTAssertEqual(second.note.images.first?.assetFilename, asset.assetFilename)
        XCTAssertTrue(try store.loadDocument(id: note.id).images.isEmpty)
    }

    @MainActor
    func testDefaultTemplateBlankOverrideAndMissingSource() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let day = TextNoteDay(Date())
        let template = try await DocsDailyPlan.template(TextTemplatePreset.revision.rawValue, store: store)
        let note = try DailyNoteWorkflow.make(day: day, subject: nil, paper: .white, narrow: false, template: template)
        XCTAssertEqual(note.dailyDate, day)
        XCTAssertTrue(note.richBodyPlainText.contains("Revision"))
        let blank = try await DocsDailyPlan.template("", store: store)
        XCTAssertNil(blank)
        do {
            _ = try await DocsDailyPlan.template(UUID().uuidString, store: store)
            XCTFail("Missing template must not silently create a blank note")
        } catch { XCTAssertTrue(error is DocsPlanningError) }
    }
}
