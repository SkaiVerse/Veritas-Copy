import XCTest
import UserNotifications
import DocumentModel
@testable import Veritas

final class TextTaskAlertTests: XCTestCase {
    // No system prompt, scheduled alert or production library access.
    @MainActor
    func testPrivateLocalCalendarRequest() throws {
        var note = VeritasDocument(title: "Private title", layoutMode: .textDocument, richBodyPlainText: "○ Private body")
        var block = TextBlock()
        block.task = TextBlockTask(reminder: Date().addingTimeInterval(86400))
        note.textBlocks = [block]
        let alarm = try XCTUnwrap(TextTaskRow.rows(in: note).compactMap(TextBlockReminder.init).first)
        let request = TextTaskAlerts.request(alarm)
        XCTAssertEqual(request.identifier, alarm.id)
        XCTAssertFalse(request.content.title.contains("Private"))
        XCTAssertFalse(request.content.body.contains("Private"))
        XCTAssertTrue(request.content.userInfo.isEmpty)
        let trigger = try XCTUnwrap(request.trigger as? UNCalendarNotificationTrigger)
        XCTAssertFalse(trigger.repeats)
        XCTAssertEqual(trigger.nextTriggerDate(), alarm.time)
    }

    func testLibraryProjectionSkipsDeletedAndUnreadableNotes() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = VeritasLibraryStore(rootDirectory: root)
        defer { try? FileManager.default.removeItem(at: root) }
        let note = VeritasDocument(layoutMode: .textDocument, richBodyPlainText: "○ Active")
        try store.saveDocument(note)
        let active = NoteCardSummary(from: note)
        var deleted = NoteCardSummary(from: VeritasDocument(layoutMode: .textDocument))
        deleted.deletedAt = Date()
        let missing = NoteCardSummary(from: VeritasDocument(layoutMode: .textDocument))
        let result = await TextNoteLibrary.scan(store, summaries: [active, active, deleted, missing]) {
            TextTaskRow.rows(in: $0)
        }
        XCTAssertEqual(result.0.map(\.title), ["Active"])
        XCTAssertEqual(result.1, 1)
    }
}
