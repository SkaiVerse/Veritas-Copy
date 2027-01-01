import XCTest
import DocumentModel
@testable import Veritas

final class GeminiPlanningTests: XCTestCase {
    @MainActor
    func testF02TaskCountAndUnreadableNoteLabelsHandleSingularAndPlural() {
        XCTAssertEqual(TextTaskList.taskCountLabel(0), "0 tasks")
        XCTAssertEqual(TextTaskList.taskCountLabel(1), "1 task")
        XCTAssertEqual(TextTaskList.taskCountLabel(4), "4 tasks")

        XCTAssertEqual(TextTaskList.unreadableNoteWarning(1), "1 note could not be read. Try Refresh.")
        XCTAssertEqual(TextTaskList.unreadableNoteWarning(3), "3 notes could not be read. Try Refresh.")
    }

    @MainActor
    func testF02InboxFallbackRejectsReadFailureAndOrdinaryDocumentCollision() {
        let ordinary = UUID()
        let dedicated = UUID()

        let conflict = DocsTaskListInbox(fallback: ordinary, registered: nil, readFailed: false, ordinaryIDs: [ordinary])
        XCTAssertNil(conflict.id)
        XCTAssertTrue(conflict.unavailable)

        let failed = DocsTaskListInbox(fallback: dedicated, registered: dedicated, readFailed: true, ordinaryIDs: [ordinary])
        XCTAssertNil(failed.id)
        XCTAssertTrue(failed.unavailable)

        let valid = DocsTaskListInbox(fallback: nil, registered: dedicated, readFailed: false, ordinaryIDs: [ordinary])
        XCTAssertEqual(valid.id, dedicated)
        XCTAssertFalse(valid.unavailable)
        XCTAssertFalse(valid.canOpenDocument(dedicated))
        XCTAssertTrue(valid.canOpenDocument(ordinary))
    }

    @MainActor
    func testF02InboxDisambiguationAndCompactRowStacking() {
        XCTAssertEqual(DocsTaskListInbox.sourceDisambiguation(title: "Inbox", isInbox: true), "Private Inbox")
        XCTAssertEqual(DocsTaskListInbox.sourceDisambiguation(title: "Inbox", isInbox: false), "Document")
        XCTAssertEqual(DocsTaskListInbox.sourceDisambiguation(title: "  inbox  ", isInbox: false), "Document")
        XCTAssertEqual(DocsTaskListInbox.sourceDisambiguation(title: "Roadmap", isInbox: false), "")

        XCTAssertTrue(TextTaskList.stacksRowActions(compact: true, accessible: false))
        XCTAssertTrue(TextTaskList.stacksRowActions(compact: false, accessible: true))
        XCTAssertFalse(TextTaskList.stacksRowActions(compact: false, accessible: false))
    }

    @MainActor
    func testF03CalendarLabelsHandleSingularAndPluralCounts() {
        XCTAssertEqual(DocsCalendarView.unreadableDocsLabel(1), "Partial results · 1 unreadable Doc · Retry")
        XCTAssertEqual(DocsCalendarView.unreadableDocsLabel(5), "Partial results · 5 unreadable Docs · Retry")
        XCTAssertEqual(DocsCalendarView.noteCountLabel(0), "0 notes")
        XCTAssertEqual(DocsCalendarView.noteCountLabel(1), "1 note")
        XCTAssertEqual(DocsCalendarView.noteCountLabel(2), "2 notes")
    }

    @MainActor
    func testF03CalendarEmptyTitlesInboxDisambiguationAndNotice() throws {
        var cal = Calendar(identifier: .gregorian)
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        cal.timeZone = utc
        let date = try XCTUnwrap(cal.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 12)))
        let day = TextNoteDay(date, zone: utc)

        XCTAssertEqual(DocsCalendarView.dailyDisplayTitle("", day: day), "Daily Note · 2027-01-01")
        XCTAssertEqual(DocsCalendarView.dailyDisplayTitle("   ", day: day), "Daily Note · 2027-01-01")
        XCTAssertEqual(DocsCalendarView.dailyDisplayTitle("Friday Log", day: day), "Friday Log")

        XCTAssertEqual(DocsCalendarView.sourceSubtitle(origin: "Inbox", dailyDate: nil, isInbox: true), "Private Inbox")
        XCTAssertEqual(DocsCalendarView.sourceSubtitle(origin: "Inbox", dailyDate: nil, isInbox: false), "Origin: Inbox · Document")
        XCTAssertEqual(DocsCalendarView.sourceSubtitle(origin: "Plan", dailyDate: day, isInbox: false), "Origin: Plan · Daily Note 2027-01-01")

        XCTAssertEqual(DocsCalendarView.savedTaskNotice(title: "Inbox", isInbox: true), "Saved in Private Inbox without creating a Daily Note.")
        XCTAssertEqual(DocsCalendarView.savedTaskNotice(title: "Inbox", isInbox: false), "Saved in Document “Inbox” without creating a Daily Note.")
        XCTAssertEqual(DocsCalendarView.savedTaskNotice(title: "", isInbox: false), "Saved in Document without creating a Daily Note.")
        XCTAssertEqual(DocsCalendarView.savedTaskNotice(title: "Roadmap", isInbox: false), "Saved in Roadmap without creating a Daily Note.")
    }

    @MainActor
    func testG01QuickOpenLabelsAndRailDockingThreshold() {
        XCTAssertEqual(DocsQuickOpen.skippedDocsLabel(1), "Couldn’t read 1 Doc. Retry")
        XCTAssertEqual(DocsQuickOpen.skippedDocsLabel(4), "Couldn’t read 4 Docs. Retry")
        XCTAssertEqual(DocsQuickOpen.skippedDocsLabel(1, verb: "check"), "Couldn’t check 1 Doc. Retry")
        XCTAssertEqual(DocsQuickOpen.skippedDocsLabel(2, verb: "check"), "Couldn’t check 2 Docs. Retry")
        XCTAssertEqual(DocsQuickOpen.matchingSourcesLabel(1), "1 matching source")
        XCTAssertEqual(DocsQuickOpen.matchingSourcesLabel(3), "3 matching sources")

        let below = DocsRailLayout(paneWidth: 779)
        XCTAssertFalse(below.docked)
        XCTAssertEqual(below.inset, 0)

        let atThreshold = DocsRailLayout(paneWidth: 780)
        XCTAssertTrue(atThreshold.docked)
        XCTAssertEqual(atThreshold.width, 276)
        XCTAssertEqual(atThreshold.inset, 276)

        let narrow = DocsRailLayout(paneWidth: 280)
        XCTAssertFalse(narrow.docked)
        XCTAssertEqual(narrow.width, 236)
    }

    @MainActor
    func testG01IncompleteEmptyLabelAndDuplicateSplitDisambiguation() throws {
        XCTAssertEqual(DocsQuickOpen.emptyResultsLabel(skipped: 0), "No matching destinations")
        XCTAssertEqual(DocsQuickOpen.emptyResultsLabel(skipped: 2), "No matches in the read destinations")

        let a = UUID()
        let b = UUID()
        let c = UUID()
        let d = UUID()
        let dupes = DocsRailLayout.duplicateTitleIDs(in: [
            (id: a, title: "Notes"),
            (id: b, title: "Notes"),
            (id: c, title: ""),
            (id: d, title: "   ")
        ])
        XCTAssertEqual(dupes, Set([a, b, c, d]))
        let unique = DocsRailLayout.duplicateTitleIDs(in: [(id: a, title: "Alpha"), (id: b, title: "Beta")])
        XCTAssertTrue(unique.isEmpty)

        XCTAssertNil(DocsRailLayout.splitRowSubtitle(id: a, dailyDate: nil, duplicate: false))
        XCTAssertEqual(DocsRailLayout.splitRowSubtitle(id: a, dailyDate: nil, duplicate: true), String(a.uuidString.prefix(6)))

        var cal = Calendar(identifier: .gregorian)
        let utc = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        cal.timeZone = utc
        let day = TextNoteDay(try XCTUnwrap(cal.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 12))), zone: utc)
        XCTAssertEqual(DocsRailLayout.splitRowSubtitle(id: a, dailyDate: day, duplicate: true), "Daily Note 2027-01-01 · \(a.uuidString.prefix(6))")
    }
}
