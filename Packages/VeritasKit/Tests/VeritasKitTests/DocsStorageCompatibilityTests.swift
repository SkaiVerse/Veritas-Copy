import Foundation
import XCTest
@testable import DocumentModel

/// Frozen fields from 9d71ffe, deliberately independent of future production types.
/// These fixtures describe the downgrade hazard, never a writer for user data.
final class DocsStorageCompatibilityTests: XCTestCase {
    private struct LegacyTask: Codable {
        enum Priority: String, Codable { case normal, low, high }
        let priority: Priority
        let scheduled: Date?
        let due: Date?
        let reminder: Date?
    }

    private struct LegacyManifest: Codable {
        var dividers: [LibraryDivider]
        var subjects: [LibrarySubject]
        var summaries: [NoteCardSummary]
        var settings: VeritasSettings
    }

    func testFrozenTaskWriterLosesUnrecognizedMetadataEvenWithVersion() throws {
        let data = Data(#"{"priority":"high","scheduled":100,"due":200,"reminder":300,"schemaVersion":2,"seriesID":"sample","completedAt":400,"description":"details"}"#.utf8)
        let old = try JSONDecoder().decode(LegacyTask.self, from: data)
        let result = try JSONEncoder().encode(old)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: result) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), Set(["priority", "scheduled", "due", "reminder"]))
        let current = try JSONDecoder().decode(TextBlockTask.self, from: result)
        XCTAssertEqual(current.priority, .high)
        XCTAssertEqual(current.scheduled, Date(timeIntervalSinceReferenceDate: 100))
        XCTAssertEqual(current.due, Date(timeIntervalSinceReferenceDate: 200))
        XCTAssertEqual(current.reminder, Date(timeIntervalSinceReferenceDate: 300))
    }

    func testFrozenManifestWriterDropsNewOwnerRegistration() throws {
        let ordinary = VeritasDocument(title: "Inbox", layoutMode: .textDocument)
        let base = LegacyManifest(dividers: [], subjects: [], summaries: [NoteCardSummary(from: ordinary)],
                                  settings: VeritasSettings())
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(base)) as? [String: Any])
        raw["managedInbox"] = ["id": UUID().uuidString, "role": "inbox"]
        let future = try JSONSerialization.data(withJSONObject: raw)
        let reopened = try JSONDecoder().decode(LegacyManifest.self, from: future)
        let saved = try JSONEncoder().encode(reopened)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        XCTAssertNil(fields["managedInbox"])
        XCTAssertEqual(reopened.summaries.map(\.id), [ordinary.id])
    }

    func testRecoveryFindsAnOrdinaryInboxEvenWithoutAnIndexedCard() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = VeritasLibraryStore(rootDirectory: root)
        let ordinary = VeritasDocument(title: "Inbox", layoutMode: .textDocument, richBodyPlainText: "○ Example")
        try store.saveDocument(ordinary)
        let url = store.noteURL(for: ordinary.id)
        let original = try Data(contentsOf: url)
        let catalog = root.appendingPathComponent("manifest.json")
        let damaged = Data("{".utf8)
        try damaged.write(to: catalog)
        let recovered = store.loadManifestOrBootstrap()
        XCTAssertEqual(recovered.summaries.map(\.id), [ordinary.id])
        XCTAssertEqual(recovered.summaries.first?.title, "Inbox")
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertEqual(try Data(contentsOf: catalog), damaged)
    }
}
