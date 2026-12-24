import XCTest
import DocumentModel

final class TextBlockIntegrationTests: XCTestCase {
    func testDailyTasksAndExplicitDatesShareOneFilter() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: -28800))
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let other = day.addingTimeInterval(-86400)
        var daily = VeritasDocument(title: "Renamed", layoutMode: .textDocument, richBodyPlainText: "○ One\n☑ Done")
        daily.dailyDate = TextNoteDay(day, zone: calendar.timeZone)
        daily.textBlocks = [TextBlock(), TextBlock()]
        var normal = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "○ Two\n○ Three\n○ Four")
        normal.textBlocks = [TextBlock(), TextBlock(), TextBlock()]
        normal.textBlocks?[0].task = .init(scheduled: day, due: day, reminder: day)
        normal.textBlocks?[1].task = .init(reminder: day)
        normal.textBlocks?[2].task = .init(due: other)
        let rows = [daily, normal].flatMap { TextTaskRow.rows(in: $0) }
        let selected = TextTaskRow.select(rows, filter: .onDate, order: .note, now: other,
                                          calendar: calendar, selectedDate: day)
        XCTAssertEqual(Set(selected.map(\.title)), ["One", "Two", "Three"])
        XCTAssertEqual(selected.count, 3)
        XCTAssertEqual(TextTaskRow.select(rows, filter: .today, order: .due, now: other,
                                          calendar: calendar, selectedDate: day).map(\.title), ["Four"])
        XCTAssertEqual(rows.compactMap(TextBlockReminder.init).count, 2)
        daily.isContentTemplate = true
        XCTAssertTrue(TextTaskRow.rows(in: daily).isEmpty)
    }

    func testLegacyChecklistAndCopy() throws {
        let note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "○ Review")
        var old = try JSONSerialization.jsonObject(with: JSONEncoder().encode(note)) as! [String: Any]
        for key in ["textBlocks", "dailyDate", "isContentTemplate", "richBodyRTFData"] { old.removeValue(forKey: key) }
        var loaded = try JSONDecoder().decode(VeritasDocument.self, from: JSONSerialization.data(withJSONObject: old))
        let row = try XCTUnwrap(TextTaskRow.rows(in: loaded).first)
        XCTAssertNil(row.blockID)
        let address = try row.resolve(in: &loaded)
        XCTAssertEqual(address.blockID, loaded.textBlocks?.first?.id)
        loaded.dailyDate = TextNoteDay(Date())
        loaded.renewIdentityForCopy()
        XCTAssertNil(loaded.dailyDate)
        XCTAssertThrowsError(try row.resolve(in: &loaded))
        XCTAssertEqual(loaded.richBodyPlainText, note.richBodyPlainText)
    }
}
