import XCTest
import DocumentModel
@testable import Veritas

final class CodexAlertProtectionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_900_000_000)

    func testUnreadableOwnerKeepsQueuedAndDeliveredOnColdLaunch() throws {
        var good = VeritasDocument(title: "A", layoutMode: .textDocument, richBodyPlainText: "○ First")
        good.textBlocks = TextBlockIndex(good.richBodyPlainText).blocks
        good.textBlocks?[0].task = TextBlockTask(reminder: now.addingTimeInterval(600))
        let bad = VeritasDocument(title: "B", layoutMode: .textDocument, richBodyPlainText: "○ Second")
        let result = try DocsTaskScan.scan([good, bad].map { NoteCardSummary(from: $0) },
                                          previous: .init(), live: [:], remindersOnly: true) { id in
            guard id == good.id else { throw CocoaError(.fileReadNoSuchFile) }
            return good
        }
        XCTAssertEqual(result.failedOwnerIDs, [bad.id])
        let valid = try XCTUnwrap(result.remindersByOwner[good.id]?.first)
        let queued = TextBlockReminder.prefix + bad.id.uuidString + "." + UUID().uuidString + ".1900000010.0"
        let deleted = TextBlockReminder.prefix + UUID().uuidString + "." + UUID().uuidString + ".1900000010.0"
        let ids = [queued, deleted, "unrelated"]
        let plan = DocsAlertPlan(reminders: [valid], now: now, pending: ids, delivered: ids,
                                 unreadable: result.failedOwnerIDs, limit: 2)
        XCTAssertEqual(plan.desired, [valid])
        XCTAssertEqual(plan.removePending, [deleted])
        XCTAssertEqual(plan.removeDelivered, [deleted])
        let full = DocsAlertPlan(reminders: [valid], now: now, pending: ids, delivered: [],
                                 unreadable: [bad.id], limit: 1)
        XCTAssertTrue(full.desired.isEmpty)
        let resolved = DocsAlertPlan(reminders: [], now: now, pending: ids, delivered: ids, unreadable: [])
        XCTAssertEqual(resolved.removePending, [queued, deleted])
        XCTAssertEqual(resolved.removeDelivered, [queued, deleted])
    }

    func testMismatchedOwnerIsUnreadableButValidTemplateIsNot() throws {
        let a = VeritasDocument(title: "A", layoutMode: .textDocument)
        var template = VeritasDocument(title: "B", layoutMode: .textDocument)
        template.isContentTemplate = true
        let result = try DocsTaskScan.scan([a, template].map { NoteCardSummary(from: $0) },
                                          previous: .init(), live: [:]) { _ in template }
        XCTAssertEqual(result.failedOwnerIDs, [a.id])
        XCTAssertEqual(result.failed, 1)
        XCTAssertFalse(result.inboxUnavailable)
    }
}
