import XCTest
import DocumentModel

final class TextBlockTaskTests: XCTestCase {
    func testLogbookUsesActualCivilCompletionAndKeepsUnknownDatesLast() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let first = try XCTUnwrap(cal.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 1)))
        let later = first.addingTimeInterval(3600)
        let next = try XCTUnwrap(cal.date(byAdding: .day, value: 1, to: first))
        var note = VeritasDocument(layoutMode: .textDocument,
                                   richBodyPlainText: "☑ Before\n☑ Unknown\n☑ After\n☑ Tomorrow\n○ Pending")
        var blocks = TextBlockIndex(note.richBodyPlainText).blocks
        for i in blocks.indices { blocks[i].task = TextBlockTask(scheduled: next, due: next, reminder: first) }
        blocks[0].taskCompletion = TextTaskCompletion(at: first)
        blocks[2].taskCompletion = TextTaskCompletion(at: later)
        blocks[3].taskCompletion = TextTaskCompletion(at: next)
        blocks[4].taskCompletion = TextTaskCompletion(at: next)
        note.textBlocks = blocks
        let data = try JSONEncoder().encode(note)
        let restored = try JSONDecoder().decode(VeritasDocument.self, from: data)
        let rows = try TextTaskRow.checkedRows(in: restored)
        XCTAssertNil(rows.last?.completion)
        let sorted = TextTaskRow.select(rows, filter: .logbook, order: .due)
        let days = TextTaskRow.logbookDays(sorted, calendar: cal)
        XCTAssertEqual(days.map(\.id), [cal.startOfDay(for: next), cal.startOfDay(for: first), nil])
        XCTAssertEqual(days.map { $0.rows.map(\.title) }, [["Tomorrow"], ["After", "Before"], ["Unknown"]])
        XCTAssertEqual(sorted.first?.completion, blocks[3].taskCompletion)
        XCTAssertNil(sorted.last?.completion)
        XCTAssertEqual(TextTaskRow.select(rows, filter: .logbook, order: .priority, query: "After").count, 1)
    }

    func testInlineCompletionSnapshotsAndDetachedMarker() throws {
        var index = TextBlockIndex("○ One\n○ Two")
        let before = index
        let instant = Date(timeIntervalSince1970: 1700000000.88)
        index.setTaskChecked(true, atLineStart: index.starts[1], now: instant)
        let checked = index
        let event = try XCTUnwrap(checked.blocks[1].taskCompletion)
        XCTAssertEqual(event.date.timeIntervalSince1970, 1700000000)
        XCTAssertNil(before.blocks[1].taskCompletion)
        XCTAssertNil(index.blocks[0].taskCompletion)
        index.removeDetachedTasks(in: "○ One\n☑ Two")
        XCTAssertEqual(index.blocks, checked.blocks)
        index.setTaskChecked(false, atLineStart: index.starts[1])
        XCTAssertEqual(index.blocks, before.blocks)
        index = checked
        index.removeDetachedTasks(in: "○ One\n○ Two")
        XCTAssertEqual(index.blocks, before.blocks)
        index = checked
        index.removeDetachedTasks(in: "○ One\n- Two")
        XCTAssertEqual(index.blocks, before.blocks)
        index.setTaskChecked(true, atLineStart: index.starts[1], now: instant)
        XCTAssertNotEqual(index.blocks[1].taskCompletion?.id, event.id)
    }

    func testTaskOriginsFollowNestedPageAndExitSection() throws {
        var note = VeritasDocument(title: "Lab", layoutMode: .textDocument,
                                   richBodyPlainText: "🔬\r\nWeek 1\n○ Review\nWeek 2\n○ Review\n○ Review")
        let blocks = [TextBlock(kind: .page), TextBlock(kind: .section, depth: 1), TextBlock(depth: 2),
                      TextBlock(kind: .page, depth: 1), TextBlock(depth: 2), TextBlock()]
        note.textBlocks = blocks
        let rows = TextTaskRow.rows(in: note)
        XCTAssertEqual(rows.map(\.pageID), [blocks[0].id, blocks[3].id, nil])
        XCTAssertEqual(rows.map(\.origin), ["Lab › 🔬 › Week 1", "Lab › 🔬 › Week 2", "Lab"])
        XCTAssertEqual(TextTaskRow.select(rows, filter: .open, order: .note, query: "Week 2").map(\.blockID),
                       [blocks[4].id])
        let second = try XCTUnwrap(rows.dropFirst().first)
        note.richBodyPlainText = note.richBodyPlainText.replacingOccurrences(of: "Week 2", with: "Week 3")
        XCTAssertEqual(try second.resolve(in: &note).blockID, blocks[4].id)
        note.textBlocks?[4] = blocks[2]
        XCTAssertTrue(TextTaskRow.rows(in: note).isEmpty)
        XCTAssertThrowsError(try second.resolve(in: &note))
    }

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

    // 8P.7 / R11-R13: Isolated date predicates + DST/leap/year-end civil-day arithmetic.
    func testSeparatedPlanningFiltersAndCivilDayArithmetic() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York") ?? TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2028, month: 2, day: 28, hour: 12))!
        let yesterday = cal.date(byAdding: .day, value: -1, to: now)!
        let tomorrow = cal.date(byAdding: .day, value: 1, to: now)!

        let todayDay = TextNoteDay(now, zone: cal.timeZone)
        XCTAssertEqual(todayDay.adding(days: 1, zone: cal.timeZone)?.key, "2028-02-29")
        XCTAssertEqual(todayDay.adding(days: 2, zone: cal.timeZone)?.key, "2028-03-01")
        XCTAssertEqual(TextNoteDay(cal.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 12))!, zone: cal.timeZone)
            .adding(days: 1, zone: cal.timeZone)?.key, "2027-01-01")

        let text = "○ SchedToday\n○ Rollover\n○ Upcoming\n○ DueOnly\n○ RemindOnly"
        var note = VeritasDocument(title: "Plan", layoutMode: .textDocument, richBodyPlainText: text)
        var blocks = TextBlockIndex(text).blocks
        blocks[0].task = .init(scheduled: now)
        blocks[1].task = .init(scheduled: yesterday)
        blocks[2].task = .init(scheduled: tomorrow)
        blocks[3].task = .init(due: tomorrow)
        blocks[4].task = .init(reminder: now)
        note.textBlocks = blocks
        let rows = TextTaskRow.rows(in: note)

        XCTAssertEqual(TextTaskRow.select(rows, filter: .scheduledToday, order: .scheduled, now: now, calendar: cal).map(\.title), ["SchedToday"])
        XCTAssertEqual(TextTaskRow.select(rows, filter: .rollover, order: .scheduled, now: now, calendar: cal).map(\.title), ["Rollover"])
        XCTAssertEqual(TextTaskRow.select(rows, filter: .upcoming, order: .scheduled, now: now, calendar: cal).map(\.title), ["Upcoming"])
        XCTAssertEqual(TextTaskRow.select(rows, filter: .dueOnly, order: .due, now: now, calendar: cal).map(\.title), ["DueOnly"])
        XCTAssertEqual(TextTaskRow.select(rows, filter: .reminderOnly, order: .reminder, now: now, calendar: cal).map(\.title), ["RemindOnly"])
        // Rollover task keeps original schedule & is not falsely marked overdue.
        XCTAssertTrue(TextTaskRow.select(rows, filter: .overdue, order: .due, now: now, calendar: cal).isEmpty)
    }

    // Phase 08 D03.4: 48-slot reminder cap, address deduplication, completed exclusion and non-Veritas preservation.
    func testReminderPendingCapsAt48DeduplicatesByAddressAndExcludesCompleted() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var note = VeritasDocument(title: "Queue", layoutMode: .textDocument, richBodyPlainText: "")
        var lines: [String] = []
        var blocks: [TextBlock] = []
        for idx in 0..<55 {
            lines.append("○ Task \(idx)")
            var block = TextBlock()
            block.task = .init(reminder: now.addingTimeInterval(Double(idx + 1) * 60))
            blocks.append(block)
        }
        lines.append("☑ Done reminder")
        var doneBlock = TextBlock()
        doneBlock.task = .init(reminder: now.addingTimeInterval(15))
        blocks.append(doneBlock)
        lines.append("○ Past reminder")
        var pastBlock = TextBlock()
        pastBlock.task = .init(reminder: now.addingTimeInterval(-60))
        blocks.append(pastBlock)

        note.richBodyPlainText = lines.joined(separator: "\n")
        note.textBlocks = blocks
        let rows = TextTaskRow.rows(in: note)
        let alarms = rows.compactMap(TextBlockReminder.init)
        XCTAssertEqual(alarms.count, 56) // completed row excluded; past row still produced before pending()

        // Duplicate one address with a later timestamp and confirm only the earliest fires.
        let duplicateLater = try XCTUnwrap(TextTaskRow.rows(in: {
            var copy = note
            copy.textBlocks?[0].task?.reminder = now.addingTimeInterval(50_000)
            return copy
        }()).compactMap(TextBlockReminder.init).first)
        let pending = TextBlockReminder.pending(alarms + [duplicateLater], now: now)
        XCTAssertEqual(pending.count, 48)
        XCTAssertEqual(Set(pending.map(\.address)).count, 48)
        XCTAssertEqual(pending.first?.time, Date(timeIntervalSince1970: floor(now.addingTimeInterval(60).timeIntervalSince1970)))
        XCTAssertFalse(pending.contains(where: { $0.address.blockID == doneBlock.id }))
        XCTAssertFalse(pending.contains(where: { $0.address.blockID == pastBlock.id }))

        let staleID = TextBlockReminder.prefix + UUID().uuidString + "." + UUID().uuidString + ".1"
        let externalID = "other.system.notification"
        let obsolete = TextBlockReminder.obsolete([pending[0].id, staleID, externalID], keeping: pending)
        XCTAssertEqual(obsolete, [staleID])
    }

    // Phase 08 D03.3: Completed filter and count share one inclusion rule including unscheduled rows.
    func testCompletedFilterAndCountAgreeIncludingUnscheduledTasks() {
        var note = VeritasDocument(title: "Mixed", layoutMode: .textDocument, richBodyPlainText: "○ Open\n☑ Unscheduled Done\n☑ Scheduled Done")
        var blocks = TextBlockIndex(note.richBodyPlainText).blocks
        blocks[2].task = .init(scheduled: Date(timeIntervalSince1970: 1_800_000_000))
        note.textBlocks = blocks
        let rows = TextTaskRow.rows(in: note)
        let openRows = TextTaskRow.select(rows, filter: .open, order: .note)
        let completedRows = TextTaskRow.select(rows, filter: .completed, order: .note)
        XCTAssertEqual(openRows.map(\.title), ["Open"])
        XCTAssertEqual(completedRows.map(\.title), ["Unscheduled Done", "Scheduled Done"])
        XCTAssertTrue(Set(openRows.map(\.id)).isDisjoint(with: Set(completedRows.map(\.id))))
    }
}
