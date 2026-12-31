import XCTest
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
    func testF03CalendarLabelsHandleSingularAndPluralCounts() {
        XCTAssertEqual(DocsCalendarView.unreadableDocsLabel(1), "Partial results · 1 unreadable Doc · Retry")
        XCTAssertEqual(DocsCalendarView.unreadableDocsLabel(5), "Partial results · 5 unreadable Docs · Retry")
        XCTAssertEqual(DocsCalendarView.noteCountLabel(0), "0 notes")
        XCTAssertEqual(DocsCalendarView.noteCountLabel(1), "1 note")
        XCTAssertEqual(DocsCalendarView.noteCountLabel(2), "2 notes")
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
}
